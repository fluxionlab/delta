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
    eval_scope: None,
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
/// for `live` live slots (`2 * max(POOL_MIN_SLOTS, live / 4)`).
fn pool_over_limit(free_len : Int32, live : Int32) -> Bool {
  free_len > 2 * POOL_MIN_SLOTS && free_len > live
}

///|
priv trait HasGen {
  fn slot_gen(Self) -> Int32
}

///|
impl HasGen for ScopeSlot with fn slot_gen(self) {
  self.gen
}

///|
impl HasGen for SignalSlot with fn slot_gen(self) {
  self.gen
}

///|
impl HasGen for EffectSlot with fn slot_gen(self) {
  self.gen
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
  if pool_over_limit(free_len, self.active_scopes) ||
    (
      !self.released_scopes.is_empty() &&
      (self.active_scopes == 0 || idx == self.scopes.length() - 1)
    ) {
    self.trim_pending = true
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
  if pool_over_limit(free_len, live) ||
    (
      !self.released_signals.is_empty() &&
      (live == 0 || idx == self.signals.length() - 1)
    ) {
    self.trim_pending = true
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
  if pool_over_limit(free_len, self.active_effects) ||
    (
      !self.released_effects.is_empty() &&
      (self.active_effects == 0 || idx == self.effects.length() - 1)
    ) {
    self.trim_pending = true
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
/// Shrinks empty Runtime scratch queues and caps frame/tracking pools so a past
/// large propagation wave does not pin oversized buffers forever.
fn Runtime::trim_scratch_buffers(self : Runtime) -> Unit {
  let shrink_q = fn(arr : Array[Int32]) -> Unit {
    if arr.is_empty() && arr.capacity() > 256 {
      arr.shrink_to_fit()
    }
  }
  shrink_q(self.pending_dirty_roots)
  shrink_q(self.wave_roots)
  shrink_q(self.active_ready_queue)
  shrink_q(self.active_scheduled_queue)
  shrink_q(self.active_wave_effects)
  shrink_q(self.active_wave_effect_gens)
  shrink_q(self.wave_computeds)
  shrink_q(self.mark_queue)
  shrink_q(self.dirty_effects_buf)
  shrink_q(self.dirty_effect_gens_buf)
  shrink_q(self.chain_idx_buf)
  shrink_q(self.chain_gen_buf)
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
/// Trims every over-limit free list if a trim is pending and the runtime is
/// quiescent. Otherwise the request stays pending for the next quiescent
/// point (end of an outermost dispose, batch, flush or scheduled run).
fn Runtime::maybe_trim(self : Runtime) -> Unit {
  if !self.trim_pending || !self.is_quiescent() {
    return
  }
  self.trim_pending = false
  self.trim_scope_pool()
  self.trim_signal_pool()
  self.trim_effect_pool()
  self.trim_scratch_buffers()
}

///|
/// Releases capacity an Arena bookkeeping array no longer needs after a trim.
fn[T] shrink_sparse(arr : Array[T]) -> Unit {
  if arr.capacity() > 64 && arr.length() * 4 <= arr.capacity() {
    arr.shrink_to_fit()
  }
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
    if arr[lo] > arr[mid] {
      let t = arr[lo]
      arr[lo] = arr[mid]
      arr[mid] = t
    }
    if arr[lo] > arr[hi] {
      let t = arr[lo]
      arr[lo] = arr[hi]
      arr[hi] = t
    }
    if arr[mid] > arr[hi] {
      let t = arr[mid]
      arr[mid] = arr[hi]
      arr[hi] = t
    }
    let pivot = arr[mid]
    arr[mid] = arr[hi - 1]
    arr[hi - 1] = pivot
    let mut i = lo
    let mut j = hi - 1
    while true {
      i += 1
      while arr[i] < pivot {
        i += 1
      }
      j -= 1
      while arr[j] > pivot {
        j -= 1
      }
      if i >= j {
        break
      }
      let t = arr[i]
      arr[i] = arr[j]
      arr[j] = t
    }
    arr[hi - 1] = arr[i]
    arr[i] = pivot
    if i == k {
      return
    } else if i < k {
      lo = i + 1
    } else {
      hi = i - 1
    }
  }
}

///|
/// Cuts the pooled free list `free` of `arena` back to its `keep` lowest
/// indices in $O(|free|)$ time with zero bitmap allocations, independent of
/// `arena.length()`.
///
/// - When `live == 0 && released.is_empty() && free.length() == arena.length()`:
///   directly folds generations above `keep`, tombstones and truncates `[keep ..< n)`,
///   and rebuilds `free` as `[keep - 1 .. 0]`.
/// - General path: partitions `free` in place to keep the `keep` lowest indices,
///   tombstones the remaining highest free indices, truncates trailing tombstones
///   off `arena`, updates `released` in place, and shrinks sparse buffers.
fn[S : HasGen] trim_slot_pool(
  arena : Array[S],
  free : Array[Int32],
  released : Array[Int32],
  keep : Int32,
  live : Int32,
  tomb : S,
  gen_floor : Int32,
) -> Int32 {
  let n = arena.length()
  let free_len = free.length()
  let mut floor = gen_floor
  if live == 0 && !released.is_empty() {
    for i = 0; i < free_len; i = i + 1 {
      let idx = free[i]
      let gen = arena[idx].slot_gen()
      if gen > floor {
        floor = gen
      }
      arena[idx] = tomb
    }
    arena.clear()
    arena.shrink_to_fit()
    free.clear()
    shrink_sparse(free)
    released.clear()
    shrink_sparse(released)
    return floor
  }
  if free_len <= keep {
    if !released.is_empty() && free_len > 0 {
      let mut len = n
      while len > 0 {
        if physical_equal(arena[len - 1], tomb) {
          len -= 1
        } else if len > keep {
          let target = len - 1
          let mut found = -1
          let mut i = free.length() - 1
          while i >= 0 {
            if free[i] == target {
              found = i
              break
            }
            i -= 1
          }
          if found < 0 {
            break
          }
          let gen = arena[target].slot_gen()
          if gen > floor {
            floor = gen
          }
          arena[target] = tomb
          let last_f = free.length() - 1
          if found != last_f {
            free[found] = free[last_f]
          }
          ignore(free.pop())
          len -= 1
        } else {
          break
        }
      }
      if len < n {
        arena.truncate(len)
        let mut w = 0
        for i = 0; i < released.length(); i = i + 1 {
          let r = released[i]
          if r < len {
            released[w] = r
            w += 1
          }
        }
        if w < released.length() {
          released.truncate(w)
        }
        shrink_sparse(arena)
        shrink_sparse(free)
        shrink_sparse(released)
        return floor
      }
    }
    return gen_floor
  }
  if live == 0 && released.is_empty() && free_len == n {
    for idx = keep; idx < n; idx = idx + 1 {
      let gen = arena[idx].slot_gen()
      if gen > floor {
        floor = gen
      }
      arena[idx] = tomb
    }
    arena.truncate(keep)
    shrink_sparse(arena)
    free.clear()
    for idx = keep - 1; idx >= 0; idx = idx - 1 {
      free.push(idx)
    }
    shrink_sparse(free)
    return floor
  }
  let mut mono_asc = true
  let mut mono_desc = true
  let mut prev = free[0]
  for i = 1; i < free_len; i = i + 1 {
    let cur = free[i]
    if cur <= prev {
      mono_asc = false
      if !mono_desc {
        break
      }
    }
    if cur >= prev {
      mono_desc = false
      if !mono_asc {
        break
      }
    }
    prev = cur
  }
  if mono_desc {
    let drop_n = free_len - keep
    for i = 0; i < drop_n; i = i + 1 {
      let idx = free[i]
      let gen = arena[idx].slot_gen()
      if gen > floor {
        floor = gen
      }
      arena[idx] = tomb
    }
    let mut len = n
    while len > 0 && physical_equal(arena[len - 1], tomb) {
      len -= 1
    }
    if len < n {
      arena.truncate(len)
      if !released.is_empty() {
        let mut w = 0
        for i = 0; i < released.length(); i = i + 1 {
          let r = released[i]
          if r < len {
            released[w] = r
            w += 1
          }
        }
        if w < released.length() {
          released.truncate(w)
        }
      }
    }
    for i = 0; i < drop_n; i = i + 1 {
      let idx = free[i]
      if idx < len {
        released.push(idx)
      }
    }
    for i = 0; i < keep; i = i + 1 {
      free[i] = free[drop_n + i]
    }
    free.truncate(keep)
    shrink_sparse(arena)
    shrink_sparse(free)
    shrink_sparse(released)
    return floor
  }
  if mono_asc {
    let first_drop = free[keep]
    if free[free_len - 1] == n - 1 && n - 1 - first_drop == free_len - keep - 1 {
      for idx = first_drop; idx < n; idx = idx + 1 {
        let gen = arena[idx].slot_gen()
        if gen > floor {
          floor = gen
        }
        arena[idx] = tomb
      }
      arena.truncate(first_drop)
      if !released.is_empty() {
        let mut w = 0
        for i = 0; i < released.length(); i = i + 1 {
          let r = released[i]
          if r < first_drop {
            released[w] = r
            w += 1
          }
        }
        if w < released.length() {
          released.truncate(w)
        }
      }
      free.truncate(keep)
      shrink_sparse(arena)
      shrink_sparse(free)
      shrink_sparse(released)
      return floor
    }
  } else {
    partition_keep_lowest(free, keep)
  }
  for i = keep; i < free_len; i = i + 1 {
    let idx = free[i]
    let gen = arena[idx].slot_gen()
    if gen > floor {
      floor = gen
    }
    arena[idx] = tomb
  }
  let mut len = n
  while len > 0 && physical_equal(arena[len - 1], tomb) {
    len -= 1
  }
  if len < n {
    arena.truncate(len)
    if !released.is_empty() {
      let mut w = 0
      for i = 0; i < released.length(); i = i + 1 {
        let r = released[i]
        if r < len {
          released[w] = r
          w += 1
        }
      }
      if w < released.length() {
        released.truncate(w)
      }
    }
  }
  for i = keep; i < free_len; i = i + 1 {
    let idx = free[i]
    if idx < len {
      released.push(idx)
    }
  }
  free.truncate(keep)
  shrink_sparse(arena)
  shrink_sparse(free)
  shrink_sparse(released)
  floor
}

///|
fn Runtime::trim_scope_pool(self : Runtime) -> Unit {
  let live = self.active_scopes
  if pool_over_limit(self.free_scopes.length(), live) ||
    (
      !self.released_scopes.is_empty() &&
      (live == 0 || self.free_scopes.length() > 0)
    ) {
    self.scope_gen_floor = trim_slot_pool(
      self.scopes,
      self.free_scopes,
      self.released_scopes,
      pool_limit(live),
      live,
      self.scope_tombstone,
      self.scope_gen_floor,
    )
  }
}

///|
fn Runtime::trim_signal_pool(self : Runtime) -> Unit {
  let live = self.live_signal_count()
  if pool_over_limit(self.free_signals.length(), live) ||
    (
      !self.released_signals.is_empty() &&
      (live == 0 || self.free_signals.length() > 0)
    ) {
    self.signal_gen_floor = trim_slot_pool(
      self.signals,
      self.free_signals,
      self.released_signals,
      pool_limit(live),
      live,
      self.signal_tombstone,
      self.signal_gen_floor,
    )
  }
}

///|
fn Runtime::trim_effect_pool(self : Runtime) -> Unit {
  let live = self.active_effects
  if pool_over_limit(self.free_effects.length(), live) ||
    (
      !self.released_effects.is_empty() &&
      (live == 0 || self.free_effects.length() > 0)
    ) {
    self.effect_gen_floor = trim_slot_pool(
      self.effects,
      self.free_effects,
      self.released_effects,
      pool_limit(live),
      live,
      self.effect_tombstone,
      self.effect_gen_floor,
    )
  }
}

///|
/// Stores a freshly created scope slot at a released index if one exists,
/// otherwise appends it, returning its index. The caller created `slot` with
/// `gen == scope_gen_floor`.
fn Runtime::place_new_scope_slot(self : Runtime, slot : ScopeSlot) -> Int32 {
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
