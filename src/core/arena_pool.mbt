///|
/// Bounded recycling of freed Arena slots.
///
/// Disposed slots go onto the per-kind free lists (`free_scopes`,
/// `free_signals`, `free_effects`) and are reused by the next allocation, so
/// steady create/dispose churn never allocates new slot objects. To keep a
/// large release from pinning the peak forever, a free list may grow to at most
/// twice `max(POOL_MIN_SLOTS, live slots of that kind)`; beyond that, the next
/// quiescent point cuts it back to `max(POOL_MIN_SLOTS, live)`:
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
const POOL_MIN_SLOTS : Int32 = 1024

///|
/// Spilled adjacency buffers of a live slot whose edges collapse back to the
/// inline edge, and emptied scope child/cleanup/ownership lists (of live or
/// freed scopes), above this capacity are dropped; smaller ones are kept for
/// reuse by the same slot. Freed signal and effect slots drop all of their
/// buffers; see `Runtime::recycle_signal_slot`.
const ADJ_KEEP_CAP : Int32 = 16

///|
/// Generation of the shared tombstone slots. Live generations start at `1`,
/// so no issued handle ever matches a tombstone.
const TOMBSTONE_GEN : Int32 = 0

///|
/// Placeholders written into the slot a scope's child, ownership or cleanup
/// list vacates on every removal (cleanups use `noop_cleanup`), so a kept
/// list buffer holds no stale ids or closures.
let stale_scope_id : ScopeId = { index: -1, gen: 0, }

///|
let stale_signal_id : SignalId = { index: -1, gen: 0, }

///|
let stale_effect_id : EffectId = { index: -1, gen: 0, }

///|
/// `Array::pop` for a scope's child or ownership list that leaves
/// `placeholder` in the vacated slot (see `stale_scope_id`).
fn[T] pop_id_scrubbed(list : Array[T], placeholder : T) -> T? {
  let len = list.length()
  if len == 0 {
    return None
  }
  let id = list[len - 1]
  list[len - 1] = placeholder
  list.truncate(len - 1)
  Some(id)
}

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
/// Builds the shared tombstone slots. The `alloc_*` paths keep building new
/// slots inline instead of calling these: moving the slot literals out of
/// them measurably slowed create/dispose-heavy benchmarks (selection) on the
/// JS backend.
fn new_scope_slot(
  gen : Int32,
  parent : ScopeId?,
  eval_owner : SubscriberId?,
  depth : Int32,
) -> ScopeSlot {
  {
    alive: true,
    gen,
    parent,
    parent_pos: -1,
    eval_owner,
    disposing: false,
    depth,
    item_count: 0,
    children: None,
    cleanups: None,
    owned_signals: None,
    owned_effects: None,
  }
}

///|
fn new_signal_slot(gen : Int32, kind : Int32, owner : ScopeId?) -> SignalSlot {
  {
    alive: true,
    gen,
    kind,
    owner,
    owner_pos: -1,
    disposing: false,
    sub_len: 0,
    sub0_kind: 0,
    sub0_index: -1,
    sub0_gen: 0,
    sub0_dep_pos: 0,
    subscribers: None,
    sub_dep_pos: None,
    comp_sub_count: 0,
    dep_len: 0,
    dep0_index: -1,
    dep0_gen: 0,
    dep0_sub_pos: 0,
    deps: None,
    dep_sub_pos: None,
    eval_scope: None,
    eval_fn: None,
    scheduler: None,
    state: STATE_CLEAN,
    in_wave: false,
    wave_done: false,
    dirty_in_degree: 0,
    wave_children: None,
    wave_child_mark: 0,
    dirty_queued: false,
    dep_mark: 0,
    in_eval_stack: 0,
    scheduled: false,
    scheduled_epoch: 0,
    last_notify_seq: 0,
    last_eval_seq: 0,
    evaluating: false,
    pending_rerun: false,
  }
}

///|
fn new_effect_slot(
  gen : Int32,
  owner : ScopeId?,
  owner_depth : Int32,
  on_notify : (() -> Unit)?,
  scheduler : &Scheduler?,
  creation_seq : Int32,
  last_eval_seq : Int32,
) -> EffectSlot {
  {
    alive: true,
    gen,
    owner,
    owner_pos: -1,
    owner_depth,
    disposing: false,
    dep_len: 0,
    dep0_index: -1,
    dep0_gen: 0,
    dep0_sub_pos: 0,
    deps: None,
    dep_sub_pos: None,
    eval_scope: None,
    on_notify,
    notify_kind: EFFECT_NOTIFY_MANUAL,
    scheduler,
    dirty: false,
    in_wave: false,
    scheduled: false,
    scheduled_epoch: 0,
    creation_seq,
    pending_dispose: false,
    last_eval_seq,
    running: false,
    pending_rerun: false,
  }
}

///|
fn new_scope_tombstone() -> ScopeSlot {
  let s = new_scope_slot(TOMBSTONE_GEN, None, None, 0)
  s.alive = false
  s
}

///|
fn new_signal_tombstone() -> SignalSlot {
  let s = new_signal_slot(TOMBSTONE_GEN, KIND_CUSTOM, None)
  s.alive = false
  s
}

///|
fn new_effect_tombstone() -> EffectSlot {
  let s = new_effect_slot(TOMBSTONE_GEN, None, -1, None, None, 0, 0)
  s.alive = false
  s
}

///|
/// Drops the spilled subscriber buffers of a live signal that just collapsed
/// back to its inline edge, when they are too large to keep. Their capacity
/// otherwise keeps every stale `SubscriberId` of a past fan-out reachable.
fn SignalSlot::drop_large_spilled_subs(self : SignalSlot) -> Unit {
  match self.subscribers {
    Some(arr) =>
      if arr.capacity() > ADJ_KEEP_CAP {
        self.subscribers = None
        self.sub_dep_pos = None
      }
    None => ()
  }
}

///|
/// Dependency-side counterpart of `drop_large_spilled_subs` for a live
/// `Computed` whose dependency count dropped to at most one.
fn SignalSlot::drop_large_spilled_deps(self : SignalSlot) -> Unit {
  match self.deps {
    Some(arr) =>
      if arr.capacity() > ADJ_KEEP_CAP {
        self.deps = None
        self.dep_sub_pos = None
      }
    None => ()
  }
}

///|
/// Effect counterpart of `SignalSlot::drop_large_spilled_deps`.
fn EffectSlot::drop_large_spilled_deps(self : EffectSlot) -> Unit {
  match self.deps {
    Some(arr) =>
      if arr.capacity() > ADJ_KEEP_CAP {
        self.deps = None
        self.dep_sub_pos = None
      }
    None => ()
  }
}

///|
/// Called after an entry was removed from a live scope's child or ownership
/// list (the caller overwrote the vacated slot with a placeholder): returns
/// `None` (drop the list) once it is empty and too large to keep, and
/// otherwise moves the survivors into an exact-size buffer once at most a
/// quarter of the capacity is used, so a list that once held a large fan-out
/// does not keep that capacity.
fn[T] release_owner_list(arr : Array[T], list : Array[T]?) -> Array[T]? {
  let len = arr.length()
  let cap = arr.capacity()
  if len == 0 {
    if cap > ADJ_KEEP_CAP {
      None
    } else {
      list
    }
  } else {
    if cap > 64 && len * 4 <= cap {
      arr.shrink_to_fit()
    }
    list
  }
}

///|
fn pool_limit(live : Int32) -> Int32 {
  if live > POOL_MIN_SLOTS {
    live
  } else {
    POOL_MIN_SLOTS
  }
}

///|
/// Returns `true` once `free_len` recycled slots exceed twice the pool limit
/// for `live` live slots, i.e. a trim would release at least half of them.
fn pool_over_limit(free_len : Int32, live : Int32) -> Bool {
  free_len > 2 * POOL_MIN_SLOTS && free_len > 2 * live
}

///|
fn Runtime::live_signal_count(self : Runtime) -> Int32 {
  self.active_atoms + self.active_computeds + self.active_custom_signals
}

///|
/// Pushes a fully torn-down scope slot onto `free_scopes`. Its child, cleanup
/// and ownership lists are empty, and every removal from them overwrote the
/// vacated slot with a placeholder, so their buffers hold no stale ids or
/// cleanup closures. Buffers up to `ADJ_KEEP_CAP` are kept for the slot's next
/// use (re-allocating them on every reuse measurably slowed facet's table
/// search); larger ones are dropped.
fn Runtime::recycle_scope_slot(
  self : Runtime,
  idx : Int32,
  slot : ScopeSlot,
) -> Unit {
  slot.children = keep_small_list(slot.children)
  slot.cleanups = keep_small_list(slot.cleanups)
  slot.owned_signals = keep_small_list(slot.owned_signals)
  slot.owned_effects = keep_small_list(slot.owned_effects)
  self.free_scopes.push(idx)
  let free_len = self.free_scopes.length()
  if free_len > 2 * POOL_MIN_SLOTS && free_len > 2 * self.active_scopes {
    self.trim_pending = true
  }
}

///|
/// Pushes a fully torn-down signal slot onto `free_signals`, dropping its
/// subscriber, dependency and wave-child buffers: they were emptied by
/// `pop`/`clear`, which leave the former entries in their capacity, so a
/// pooled slot keeps no stale ids, and a reused one allocates on demand.
fn Runtime::recycle_signal_slot(
  self : Runtime,
  idx : Int32,
  slot : SignalSlot,
) -> Unit {
  if slot.subscribers is Some(_) {
    slot.subscribers = None
    slot.sub_dep_pos = None
  }
  if slot.deps is Some(_) {
    slot.deps = None
    slot.dep_sub_pos = None
  }
  if slot.wave_children is Some(_) {
    slot.wave_children = None
  }
  self.free_signals.push(idx)
  let free_len = self.free_signals.length()
  if free_len > 2 * POOL_MIN_SLOTS && free_len > 2 * self.live_signal_count() {
    self.trim_pending = true
  }
}

///|
/// Pushes a fully torn-down effect slot onto `free_effects`, dropping its
/// dependency buffers (see `recycle_signal_slot`).
fn Runtime::recycle_effect_slot(
  self : Runtime,
  idx : Int32,
  slot : EffectSlot,
) -> Unit {
  if slot.deps is Some(_) {
    slot.deps = None
    slot.dep_sub_pos = None
  }
  self.free_effects.push(idx)
  let free_len = self.free_effects.length()
  if free_len > 2 * POOL_MIN_SLOTS && free_len > 2 * self.active_effects {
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
}

///|
/// Releases capacity an Arena bookkeeping array no longer needs after a trim.
fn[T] shrink_sparse(arr : Array[T]) -> Unit {
  if arr.capacity() > 64 && arr.length() * 4 <= arr.capacity() {
    arr.shrink_to_fit()
  }
}

///|
/// Cuts the pooled free list `free` of `arena` back to its `keep` lowest
/// indices. Every other free index gets `tomb` as its Arena entry (dropping
/// the slot object) after folding its generation into the returned floor.
/// Trailing tombstones are then truncated off the Arena, and both index lists
/// are rebuilt in descending order so allocation pops the lowest index first,
/// keeping live slots packed toward the front for later truncation.
///
/// One descending pass over the Arena does all of this: it meets the highest
/// free indices first (released while any remain to release; the rest are
/// kept), and the trailing tombstone run before any other entry.
///
/// O(arena length); runs only when the free list exceeds twice `keep`, so
/// each run releases at least `keep` slot objects.
fn[S] trim_slot_pool(
  arena : Array[S],
  free : Array[Int32],
  released : Array[Int32],
  keep : Int32,
  tomb : S,
  gen_of : (S) -> Int32,
  gen_floor : Int32,
) -> Int32 {
  let n = arena.length()
  let is_free : FixedArray[Bool] = FixedArray::make(n, false)
  for i = 0; i < free.length(); i = i + 1 {
    is_free[free[i]] = true
  }
  let mut to_release = free.length() - keep
  let mut floor = gen_floor
  free.clear()
  released.clear()
  // Arena length after truncation: one past the highest entry that is not a
  // tombstone. `len == idx + 1` while every entry above `idx` is one.
  let mut len = n
  for idx = n - 1; idx >= 0; idx = idx - 1 {
    let mut is_tomb = false
    if is_free[idx] {
      if to_release > 0 {
        let gen = gen_of(arena[idx])
        if gen > floor {
          floor = gen
        }
        arena[idx] = tomb
        to_release -= 1
        is_tomb = true
      } else {
        free.push(idx)
      }
    } else if physical_equal(arena[idx], tomb) {
      is_tomb = true
    }
    if is_tomb {
      if len == idx + 1 {
        len = idx
      } else {
        released.push(idx)
      }
    }
  }
  if len < n {
    arena.truncate(len)
  }
  shrink_sparse(arena)
  shrink_sparse(free)
  shrink_sparse(released)
  floor
}

///|
fn Runtime::trim_scope_pool(self : Runtime) -> Unit {
  let live = self.active_scopes
  if pool_over_limit(self.free_scopes.length(), live) {
    self.scope_gen_floor = trim_slot_pool(
      self.scopes,
      self.free_scopes,
      self.released_scopes,
      pool_limit(live),
      self.scope_tombstone,
      fn(s) { s.gen },
      self.scope_gen_floor,
    )
  }
}

///|
fn Runtime::trim_signal_pool(self : Runtime) -> Unit {
  let live = self.live_signal_count()
  if pool_over_limit(self.free_signals.length(), live) {
    self.signal_gen_floor = trim_slot_pool(
      self.signals,
      self.free_signals,
      self.released_signals,
      pool_limit(live),
      self.signal_tombstone,
      fn(s) { s.gen },
      self.signal_gen_floor,
    )
  }
}

///|
fn Runtime::trim_effect_pool(self : Runtime) -> Unit {
  let live = self.active_effects
  if pool_over_limit(self.free_effects.length(), live) {
    self.effect_gen_floor = trim_slot_pool(
      self.effects,
      self.free_effects,
      self.released_effects,
      pool_limit(live),
      self.effect_tombstone,
      fn(s) { s.gen },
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
