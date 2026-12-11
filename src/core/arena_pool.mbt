///|
/// Bounded recycling of freed Arena slots.
///
/// Disposed slots go onto the per-kind free lists (`free_scopes`,
/// `free_signals`, `free_effects`) and are reused by the next allocation, so
/// steady create/dispose churn never allocates new slot objects. To keep a
/// large release from pinning the peak forever, a free list may grow to at most
/// twice `max(POOL_MIN_SLOTS, live / 4)`; beyond that, the next quiescent point
/// cuts it back to `max(POOL_MIN_SLOTS, live / 4)`:
///
/// - the highest surplus free indices move to `released_*` and their slot
///   objects are replaced by the runtime's shared, never-alive tombstone slot,
///   dropping each object and its adjacency buffers;
/// - trailing tombstones are then truncated off the Arena.
///
/// To avoid repeated O(|free|) trims while `live` is falling during sequential
/// disposal (e.g. `items.each(x => x.dispose())` outside a `batch`), each pool
/// records a monotonic `*_retrim_free` hysteresis floor after trimming (`4 *
/// keep`, minimum `4 * POOL_MIN_SLOTS`), resetting it to `0` once allocations
/// exhaust the recycled pool.
///
/// Trimming only runs at quiescent points (see `Runtime::is_quiescent`), never
/// inside a flush, batch, disposal, or tracking frame.
///
/// Generations survive the release in one `*_gen_floor` per kind: the floor is
/// raised to the (already bumped, never issued) generation of every released
/// slot, and every slot object created from scratch starts at the floor. A
/// stale `{ index, gen }` handle therefore keeps failing the generation check
/// after its index is released, truncated, or allocated again.
const POOL_MIN_SLOTS : Int32 = 64

///|
const TRIM_FLAG_SCOPES : Int32 = 1

///|
const TRIM_FLAG_SIGNALS : Int32 = 2

///|
const TRIM_FLAG_EFFECTS : Int32 = 4

///|
/// Spilled adjacency buffers of a live slot whose edges collapse back to the
/// inline edge, and emptied scope child/cleanup/ownership lists (of live or
/// freed scopes), above this entry count are dropped; smaller ones are kept for
/// reuse by the same slot. Freed signal and effect slots drop all of their
/// buffers; see `Runtime::recycle_signal_slot`.
const ADJ_KEEP_CAP : Int32 = 16

///|
/// Generation of the shared tombstone slots. Live generations start at `1`,
/// so no issued handle ever matches a tombstone.
const TOMBSTONE_GEN : Int32 = 0

///|
/// Returns `list` if its buffer is small enough to keep for reuse, `None`
/// otherwise (see `ADJ_KEEP_CAP`).
fn[T] keep_small_list(list : Array[T]?) -> Array[T]? {
  match list {
    Some(arr) => if arr.capacity() > ADJ_KEEP_CAP { None } else { list }
    None => None
  }
}

///|
/// Stride-2 `Int32` variant of `keep_small_list`.
fn keep_small_list_i32(list : Array[Int32]?) -> Array[Int32]? {
  match list {
    Some(arr) => if arr.capacity() > ADJ_KEEP_CAP * 2 { None } else { list }
    None => None
  }
}

///|
/// Called after an entry was removed from a live scope's stride-2 `Int32`
/// child or ownership list: returns `None` once empty and too large to keep,
/// and otherwise moves the survivors into an exact-size buffer once at most a
/// quarter of a large buffer is used.
fn release_owner_list_i32(
  arr : Array[Int32],
  list : Array[Int32]?,
) -> Array[Int32]? {
  let len = arr.length()
  let cap = arr.capacity()
  if len == 0 {
    if cap > ADJ_KEEP_CAP * 2 {
      None
    } else {
      list
    }
  } else {
    if cap > 128 && len * 4 <= cap {
      arr.shrink_to_fit()
    }
    list
  }
}

///|
/// Builds the shared tombstone slots. The `alloc_*` paths keep building new
/// slots inline instead of calling these: moving the slot literals out of
/// them measurably slowed create/dispose-heavy benchmarks (selection) on the
/// JS backend.
fn new_scope_tombstone() -> ScopeSlot {
  {
    flags: 0,
    gen: TOMBSTONE_GEN,
    parent_idx: -1,
    parent_gen: 0,
    parent_pos: -1,
    eval_owner_idx: -1,
    eval_owner_gen: 0,
    depth: 0,
    item_count: 0,
    sig0_idx: -1,
    sig0_gen: 0,
    eff0_idx: -1,
    eff0_gen: 0,
    children: None,
    cleanups: None,
    owned_signals: None,
    owned_effects: None,
  }
}

///|
fn new_signal_tombstone() -> SignalSlot {
  {
    flags: SIG_KIND_CUSTOM_BITS,
    gen: TOMBSTONE_GEN,
    owner_idx: -1,
    owner_pos: -1,
    sub_len: 0,
    sub0_index: -1,
    sub0_gen: 0,
    sub0_dep_pos: 0,
    sub_buf: None,
    comp_sub_count: 0,
    last_notify_seq: 0,
    dep_mark: 0,
    comp: None,
  }
}

///|
fn new_effect_tombstone() -> EffectSlot {
  {
    flags: 0,
    gen: TOMBSTONE_GEN,
    owner_idx: -1,
    owner_pos: -1,
    owner_depth: -1,
    dep_len: 0,
    dep0_index: -1,
    dep0_gen: 0,
    dep0_sub_pos: 0,
    dep_buf: None,
    eval_scope_idx: -1,
    eval_scope_gen: 0,
    on_notify: None,
    scheduler: None,
    scheduled_epoch: 0,
    creation_seq: 0,
    last_eval_seq: 0,
  }
}

///|
/// Drops the spilled subscriber buffer of a live signal that just collapsed
/// back to its inline edge, when it is too large to keep.
fn SignalSlot::drop_large_spilled_subs(self : SignalSlot) -> Unit {
  match self.sub_buf {
    Some(arr) => if arr.capacity() > ADJ_KEEP_CAP * 3 { self.sub_buf = None }
    None => ()
  }
}

///|
/// Dependency-side counterpart of `drop_large_spilled_subs` for a live
/// `Computed` whose dependency count dropped to at most one.
fn ComputedData::drop_large_spilled_deps(self : ComputedData) -> Unit {
  match self.dep_buf {
    Some(arr) => if arr.capacity() > ADJ_KEEP_CAP * 3 { self.dep_buf = None }
    None => ()
  }
}

///|
/// Effect counterpart of `ComputedData::drop_large_spilled_deps`.
fn EffectSlot::drop_large_spilled_deps(self : EffectSlot) -> Unit {
  match self.dep_buf {
    Some(arr) => if arr.capacity() > ADJ_KEEP_CAP * 3 { self.dep_buf = None }
    None => ()
  }
}

///|
fn pool_limit(live : Int32) -> Int32 {
  let q = live >> 2
  if q > POOL_MIN_SLOTS {
    q
  } else {
    POOL_MIN_SLOTS
  }
}

///|
/// Returns `true` once `free_len` recycled slots exceed twice the pool limit
/// for `live` live slots (`2 * max(POOL_MIN_SLOTS, live / 4)`) and also meet
/// the monotonic `retrim_free` hysteresis floor from the previous trim.
fn pool_over_limit(free_len : Int32, live : Int32, retrim_free : Int32) -> Bool {
  free_len > 2 * POOL_MIN_SLOTS && free_len > live && free_len >= retrim_free
}

///|
fn next_retrim_floor(keep : Int32) -> Int32 {
  let f = keep << 2
  if f > 256 {
    f
  } else {
    256
  }
}

///|
fn Runtime::live_signal_count(self : Runtime) -> Int32 {
  self.active_atoms + self.active_computeds + self.active_custom_signals
}

///|
/// Pushes a fully torn-down scope slot onto `free_scopes`. Its child, cleanup
/// and ownership lists are empty (and `Int32` ID arrays hold zero object
/// references), while `cleanups` had every vacated slot scrubbed with
/// `noop_cleanup`. Buffers up to `ADJ_KEEP_CAP` entries are kept for reuse;
/// larger ones are dropped.
fn Runtime::recycle_scope_slot(
  self : Runtime,
  idx : Int32,
  slot : ScopeSlot,
) -> Unit {
  slot.children = keep_small_list_i32(slot.children)
  slot.cleanups = keep_small_list(slot.cleanups)
  slot.owned_signals = keep_small_list_i32(slot.owned_signals)
  slot.owned_effects = keep_small_list_i32(slot.owned_effects)
  self.free_scopes.push(idx)
  let free_len = self.free_scopes.length()
  if pool_over_limit(free_len, self.active_scopes, self.scope_retrim_free) ||
    (
      !self.released_scopes.is_empty() &&
      (self.active_scopes == 0 || idx == self.scopes.length() - 1)
    ) {
    self.trim_pending_mask = self.trim_pending_mask | TRIM_FLAG_SCOPES
  }
}

///|
fn Runtime::check_signal_pool_trim(self : Runtime) -> Unit {
  let free_len = self.free_signals.length()
  let live = self.live_signal_count()
  if pool_over_limit(free_len, live, self.signal_retrim_free) ||
    (live == 0 && !self.released_signals.is_empty()) {
    self.trim_pending_mask = self.trim_pending_mask | TRIM_FLAG_SIGNALS
  }
}

///|
/// Pushes a fully torn-down signal slot onto `free_signals`, dropping its
/// spilled subscriber buffer and `ComputedData` (if any).
fn Runtime::recycle_signal_slot(
  self : Runtime,
  idx : Int32,
  slot : SignalSlot,
) -> Unit {
  if slot.sub_buf is Some(_) {
    slot.sub_buf = None
  }
  if slot.comp is Some(_) {
    slot.comp = None
  }
  self.free_signals.push(idx)
  let free_len = self.free_signals.length()
  let live = self.live_signal_count()
  if pool_over_limit(free_len, live, self.signal_retrim_free) ||
    (
      !self.released_signals.is_empty() &&
      (live == 0 || idx == self.signals.length() - 1)
    ) {
    self.trim_pending_mask = self.trim_pending_mask | TRIM_FLAG_SIGNALS
  }
}

///|
/// Pushes a fully torn-down effect slot onto `free_effects`, dropping its
/// dependency buffer.
fn Runtime::recycle_effect_slot(
  self : Runtime,
  idx : Int32,
  slot : EffectSlot,
) -> Unit {
  if slot.dep_buf is Some(_) {
    slot.dep_buf = None
  }
  self.free_effects.push(idx)
  let free_len = self.free_effects.length()
  if pool_over_limit(free_len, self.active_effects, self.effect_retrim_free) ||
    (
      !self.released_effects.is_empty() &&
      (self.active_effects == 0 || idx == self.effects.length() - 1)
    ) {
    self.trim_pending_mask = self.trim_pending_mask | TRIM_FLAG_EFFECTS
  }
}

///|
/// Returns `true` when no propagation wave, batch, disposal, tracking frame or
/// computed evaluation is in progress, i.e. no internal queue or stack frame
/// can still hold a raw index of a freed slot. Only then may freed slot
/// objects be released and the Arena truncated.
fn Runtime::is_quiescent(self : Runtime) -> Bool {
  self.batch_depth == 0 &&
  !self.flushing &&
  self.dispose_depth == 0 &&
  self.tracking_stack.is_empty() &&
  self.eval_stack.is_empty()
}

///|
fn shrink_queue_i32(arr : Array[Int32]) -> Unit {
  if arr.is_empty() && arr.capacity() > 256 {
    arr.shrink_to_fit()
  }
}

///|
/// Shrinks empty Runtime scratch queues and caps frame/tracking pools so a past
/// large propagation wave does not pin oversized buffers forever.
fn Runtime::trim_scratch_buffers(self : Runtime) -> Unit {
  shrink_queue_i32(self.pending_dirty_roots)
  shrink_queue_i32(self.wave_roots)
  shrink_queue_i32(self.active_ready_queue)
  shrink_queue_i32(self.active_scheduled_queue)
  shrink_queue_i32(self.active_wave_effects)
  shrink_queue_i32(self.active_wave_effect_gens)
  shrink_queue_i32(self.wave_computeds)
  shrink_queue_i32(self.mark_queue)
  shrink_queue_i32(self.dirty_effects_buf)
  shrink_queue_i32(self.dirty_effect_gens_buf)
  shrink_queue_i32(self.chain_idx_buf)
  shrink_queue_i32(self.chain_gen_buf)
  if self.eval_stack.is_empty() && self.eval_stack.capacity() > 64 {
    self.eval_stack.shrink_to_fit()
  }
  if self.scope_frame_pool.length() > 32 {
    self.scope_frame_pool.truncate(32)
    self.scope_frame_pool.shrink_to_fit()
  }
  if self.probe_entry_pool.length() > 32 {
    self.probe_entry_pool.truncate(32)
    self.probe_entry_pool.shrink_to_fit()
  }
  if self.fast_entry_pool.length() > 32 {
    self.fast_entry_pool.truncate(32)
    self.fast_entry_pool.shrink_to_fit()
  }
  for i = 0; i < self.fast_entry_pool.length(); i = i + 1 {
    match self.fast_entry_pool[i] {
      Fast(st) => if st.new_deps_buf.capacity() > 128 { st.new_deps_buf = [] }
      _ => ()
    }
  }
}

///|
/// Trims every pending over-limit free list if the runtime is quiescent.
/// Otherwise the pending bitmask stays set for the next quiescent point (end
/// of an outermost dispose, batch, flush or scheduled run).
fn Runtime::maybe_trim(self : Runtime) -> Unit {
  let mask = self.trim_pending_mask
  if mask == 0 || !self.is_quiescent() {
    return
  }
  self.trim_pending_mask = 0
  let mut trimmed = false
  if (mask & TRIM_FLAG_SCOPES) != 0 && self.trim_pool_kind(POOL_KIND_SCOPE) {
    trimmed = true
  }
  if (mask & TRIM_FLAG_SIGNALS) != 0 && self.trim_pool_kind(POOL_KIND_SIGNAL) {
    trimmed = true
  }
  if (mask & TRIM_FLAG_EFFECTS) != 0 && self.trim_pool_kind(POOL_KIND_EFFECT) {
    trimmed = true
  }
  if trimmed {
    self.trim_scratch_buffers()
  }
}

///|
/// Releases capacity an Arena bookkeeping array no longer needs after a trim.
fn[T] shrink_sparse(arr : Array[T]) -> Unit {
  if arr.capacity() > 64 && arr.length() * 4 <= arr.capacity() {
    arr.shrink_to_fit()
  }
}

///|
fn shrink_sparse_i32(arr : Array[Int32]) -> Unit {
  if arr.capacity() > 64 && arr.length() * 4 <= arr.capacity() {
    arr.shrink_to_fit()
  }
}

///|
fn compact_released_below(released : Array[Int32], limit : Int32) -> Unit {
  if released.is_empty() {
    return
  }
  let mut w = 0
  for i = 0; i < released.length(); i = i + 1 {
    let r = released[i]
    if r < limit {
      released[w] = r
      w += 1
    }
  }
  if w < released.length() {
    released.truncate(w)
  }
}

///|
fn reset_free_desc(free : Array[Int32], keep : Int32) -> Unit {
  free.clear()
  for idx = keep - 1; idx >= 0; idx = idx - 1 {
    free.push(idx)
  }
  shrink_sparse_i32(free)
}

///|
/// In-place median-of-3 quickselect partitioning `arr` so `arr[0 ..< k]` holds
/// the `k` lowest values and `arr[k ..< arr.length()]` holds the remaining
/// highest values. Strictly $O(|arr|)$ average with zero heap allocations.
fn partition_keep_lowest(arr : Array[Int32], k : Int32) -> Unit {
  let n = arr.length()
  if k <= 0 || k >= n {
    return
  }
  let mut lo : Int32 = 0
  let mut hi : Int32 = n - 1
  while lo < hi {
    if hi - lo <= 16 {
      for i = lo + 1; i <= hi; i = i + 1 {
        let key = arr[i]
        let mut j = i - 1
        while j >= lo && arr[j] > key {
          arr[j + 1] = arr[j]
          j -= 1
        }
        arr[j + 1] = key
      }
      return
    }
    let mid = lo + ((hi - lo) >> 1)
    let a = arr[lo]
    let b = arr[mid]
    let c = arr[hi]
    let pivot = if a <= b {
      if b <= c {
        b
      } else if a <= c {
        c
      } else {
        a
      }
    } else if a <= c {
      a
    } else if b <= c {
      c
    } else {
      b
    }
    let mut i = lo
    let mut j = hi
    while i <= j {
      while arr[i] < pivot {
        i += 1
      }
      while arr[j] > pivot {
        j -= 1
      }
      if i <= j {
        let t = arr[i]
        arr[i] = arr[j]
        arr[j] = t
        i += 1
        j -= 1
      }
    }
    if k <= j {
      hi = j
    } else if k >= i {
      lo = i
    } else {
      return
    }
  }
}

///|
/// Non-generic partition step shared by all three slot pools: ensures
/// `free[0 ..< keep]` holds the `keep` lowest indices and `free[keep ..< n]`
/// holds the surplus highest indices, with O(|free|) fast paths for monotonic
/// ascending or descending free lists.
fn prepare_free_partition(free : Array[Int32], keep : Int32) -> Unit {
  let free_len = free.length()
  let mut mono_asc = true
  let mut mono_desc = true
  let mut prev = free[0]
  for i = 1; i < free_len; i = i + 1 {
    let cur = free[i]
    if cur <= prev {
      mono_asc = false
    }
    if cur >= prev {
      mono_desc = false
    }
    if !mono_asc && !mono_desc {
      break
    }
    prev = cur
  }
  if mono_asc {
    return
  }
  if mono_desc {
    let mut l = 0
    let mut r = free_len - 1
    while l < r {
      let t = free[l]
      free[l] = free[r]
      free[r] = t
      l += 1
      r -= 1
    }
    return
  }
  partition_keep_lowest(free, keep)
}

///|
/// Non-generic post-truncation bookkeeping shared by all three slot pools:
/// compacts `released` below `new_len`, appends any remaining tombstoned
/// indices `< new_len` from `free[keep ..< free_len]`, truncates `free` to
/// `keep`, and shrinks sparse bookkeeping buffers.
fn finish_free_and_released(
  free : Array[Int32],
  released : Array[Int32],
  keep : Int32,
  new_len : Int32,
  truncated : Bool,
) -> Unit {
  if truncated {
    compact_released_below(released, new_len)
  }
  let free_len = free.length()
  for i = keep; i < free_len; i = i + 1 {
    let idx = free[i]
    if idx < new_len {
      released.push(idx)
    }
  }
  free.truncate(keep)
  shrink_sparse_i32(free)
  shrink_sparse_i32(released)
}

///|
/// Searches `free` from the back for `target` and swap-removes it if found,
/// returning `true`.
fn pop_free_index(free : Array[Int32], target : Int32) -> Bool {
  let mut i = free.length() - 1
  while i >= 0 {
    if free[i] == target {
      let last_f = free.length() - 1
      if i != last_f {
        free[i] = free[last_f]
      }
      ignore(free.pop())
      return true
    }
    i -= 1
  }
  false
}

///|
const POOL_KIND_SCOPE : Int32 = 0

///|
const POOL_KIND_SIGNAL : Int32 = 1

///|
const POOL_KIND_EFFECT : Int32 = 2

///|
fn Runtime::tombstone_slot_at(
  self : Runtime,
  kind : Int32,
  idx : Int32,
) -> Int32 {
  if kind == POOL_KIND_SCOPE {
    let g = self.scopes[idx].gen
    self.scopes[idx] = self.scope_tombstone
    g
  } else if kind == POOL_KIND_SIGNAL {
    let g = self.signals[idx].gen
    self.signals[idx] = self.signal_tombstone
    g
  } else {
    let g = self.effects[idx].gen
    self.effects[idx] = self.effect_tombstone
    g
  }
}

///|
fn Runtime::is_slot_tombstone(
  self : Runtime,
  kind : Int32,
  idx : Int32,
) -> Bool {
  if kind == POOL_KIND_SCOPE {
    physical_equal(self.scopes[idx], self.scope_tombstone)
  } else if kind == POOL_KIND_SIGNAL {
    physical_equal(self.signals[idx], self.signal_tombstone)
  } else {
    physical_equal(self.effects[idx], self.effect_tombstone)
  }
}

///|
fn Runtime::truncate_and_shrink_arena(
  self : Runtime,
  kind : Int32,
  len : Int32,
  clear_all : Bool,
) -> Unit {
  if kind == POOL_KIND_SCOPE {
    if clear_all {
      self.scopes.clear()
      self.scopes.shrink_to_fit()
    } else {
      if len < self.scopes.length() {
        self.scopes.truncate(len)
      }
      shrink_sparse(self.scopes)
    }
  } else if kind == POOL_KIND_SIGNAL {
    if clear_all {
      self.signals.clear()
      self.signals.shrink_to_fit()
    } else {
      if len < self.signals.length() {
        self.signals.truncate(len)
      }
      shrink_sparse(self.signals)
    }
  } else if clear_all {
    self.effects.clear()
    self.effects.shrink_to_fit()
  } else {
    if len < self.effects.length() {
      self.effects.truncate(len)
    }
    shrink_sparse(self.effects)
  }
}

///|
/// Non-generic pool trimmer shared by `scopes`, `signals`, and `effects`:
/// cuts `free` back to its `keep` lowest indices in $O(|free|)$ time,
/// tombstones surplus slots while folding their generations into `gen_floor`,
/// and truncates trailing tombstones off the Arena.
fn Runtime::trim_pool_kind(self : Runtime, kind : Int32) -> Bool {
  let (arena_len, free, released, live, retrim_free, gen_floor) = if kind ==
    POOL_KIND_SCOPE {
    (
      self.scopes.length(),
      self.free_scopes,
      self.released_scopes,
      self.active_scopes,
      self.scope_retrim_free,
      self.scope_gen_floor,
    )
  } else if kind == POOL_KIND_SIGNAL {
    (
      self.signals.length(),
      self.free_signals,
      self.released_signals,
      self.live_signal_count(),
      self.signal_retrim_free,
      self.signal_gen_floor,
    )
  } else {
    (
      self.effects.length(),
      self.free_effects,
      self.released_effects,
      self.active_effects,
      self.effect_retrim_free,
      self.effect_gen_floor,
    )
  }
  let free_len = free.length()
  let over = pool_over_limit(free_len, live, retrim_free)
  let tail_collapse = !released.is_empty() && (live == 0 || free_len > 0)
  if !over && !tail_collapse {
    return false
  }
  let keep = pool_limit(live)
  let mut floor = gen_floor
  let mut did_trim = false
  if live == 0 && !released.is_empty() {
    for i = 0; i < free_len; i = i + 1 {
      let g = self.tombstone_slot_at(kind, free[i])
      if g > floor {
        floor = g
      }
    }
    self.truncate_and_shrink_arena(kind, 0, true)
    free.clear()
    shrink_sparse_i32(free)
    released.clear()
    shrink_sparse_i32(released)
    did_trim = true
  } else if free_len <= keep {
    if !released.is_empty() && free_len > 0 {
      let mut len = arena_len
      while len > 0 {
        if self.is_slot_tombstone(kind, len - 1) {
          len -= 1
        } else if len > keep && pop_free_index(free, len - 1) {
          let g = self.tombstone_slot_at(kind, len - 1)
          if g > floor {
            floor = g
          }
          len -= 1
        } else {
          break
        }
      }
      if len < arena_len {
        self.truncate_and_shrink_arena(kind, len, false)
        compact_released_below(released, len)
        shrink_sparse_i32(free)
        shrink_sparse_i32(released)
        did_trim = true
      }
    }
  } else if live == 0 && released.is_empty() && free_len == arena_len {
    for idx = keep; idx < arena_len; idx = idx + 1 {
      let g = self.tombstone_slot_at(kind, idx)
      if g > floor {
        floor = g
      }
    }
    self.truncate_and_shrink_arena(kind, keep, false)
    reset_free_desc(free, keep)
    did_trim = true
  } else {
    prepare_free_partition(free, keep)
    if kind == POOL_KIND_SCOPE {
      let arena = self.scopes
      let tomb = self.scope_tombstone
      for i = keep; i < free_len; i = i + 1 {
        let idx = free[i]
        let g = arena[idx].gen
        if g > floor {
          floor = g
        }
        arena[idx] = tomb
      }
    } else if kind == POOL_KIND_SIGNAL {
      let arena = self.signals
      let tomb = self.signal_tombstone
      for i = keep; i < free_len; i = i + 1 {
        let idx = free[i]
        let g = arena[idx].gen
        if g > floor {
          floor = g
        }
        arena[idx] = tomb
      }
    } else {
      let arena = self.effects
      let tomb = self.effect_tombstone
      for i = keep; i < free_len; i = i + 1 {
        let idx = free[i]
        let g = arena[idx].gen
        if g > floor {
          floor = g
        }
        arena[idx] = tomb
      }
    }
    let mut len = arena_len
    if kind == POOL_KIND_SCOPE {
      let arena = self.scopes
      let tomb = self.scope_tombstone
      while len > 0 && physical_equal(arena[len - 1], tomb) {
        len -= 1
      }
    } else if kind == POOL_KIND_SIGNAL {
      let arena = self.signals
      let tomb = self.signal_tombstone
      while len > 0 && physical_equal(arena[len - 1], tomb) {
        len -= 1
      }
    } else {
      let arena = self.effects
      let tomb = self.effect_tombstone
      while len > 0 && physical_equal(arena[len - 1], tomb) {
        len -= 1
      }
    }
    let truncated = len < arena_len
    self.truncate_and_shrink_arena(kind, len, false)
    finish_free_and_released(free, released, keep, len, truncated)
    did_trim = true
  }
  if did_trim {
    let next_retrim = if live == 0 {
      0
    } else if over {
      next_retrim_floor(keep)
    } else {
      retrim_free
    }
    if kind == POOL_KIND_SCOPE {
      self.scope_gen_floor = floor
      self.scope_retrim_free = next_retrim
    } else if kind == POOL_KIND_SIGNAL {
      self.signal_gen_floor = floor
      self.signal_retrim_free = next_retrim
    } else {
      self.effect_gen_floor = floor
      self.effect_retrim_free = next_retrim
    }
  }
  did_trim
}

///|
/// Stores a freshly created scope slot at a released index if one exists,
/// otherwise appends it, returning its index. Resets `scope_retrim_free`
/// because the recycled pool was just drained.
fn Runtime::place_new_scope_slot(self : Runtime, slot : ScopeSlot) -> Int32 {
  self.scope_retrim_free = 0
  match self.released_scopes.pop() {
    Some(idx) => {
      self.scopes[idx] = slot
      idx
    }
    None => {
      let idx = self.scopes.length()
      self.scopes.push(slot)
      idx
    }
  }
}

///|
/// Signal counterpart of `place_new_scope_slot`.
fn Runtime::place_new_signal_slot(self : Runtime, slot : SignalSlot) -> Int32 {
  self.signal_retrim_free = 0
  match self.released_signals.pop() {
    Some(idx) => {
      self.signals[idx] = slot
      idx
    }
    None => {
      let idx = self.signals.length()
      self.signals.push(slot)
      idx
    }
  }
}

///|
/// Effect counterpart of `place_new_scope_slot`.
fn Runtime::place_new_effect_slot(self : Runtime, slot : EffectSlot) -> Int32 {
  self.effect_retrim_free = 0
  match self.released_effects.pop() {
    Some(idx) => {
      self.effects[idx] = slot
      idx
    }
    None => {
      let idx = self.effects.length()
      self.effects.push(slot)
      idx
    }
  }
}
