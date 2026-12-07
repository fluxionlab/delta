///|
const MAX_FLUSH_WAVES : Int32 = 10000

///|
const KIND_ATOM : Int32 = 0

///|
const KIND_COMPUTED : Int32 = 1

///|
const KIND_CUSTOM : Int32 = 2

///|
const STATE_CLEAN : Int32 = 0

///|
const STATE_CHECK : Int32 = 1

///|
const STATE_DIRTY : Int32 = 2

///|
priv struct ScopeSlot {
  mut alive : Bool
  mut gen : Int32
  mut parent : ScopeId?
  mut parent_pos : Int32
  mut eval_owner : SubscriberId?
  mut disposing : Bool
  mut depth : Int32
  mut item_count : Int32
  mut children : Array[ScopeId]?
  mut cleanups : Array[() -> Unit]?
  mut owned_signals : Array[SignalId]?
  mut owned_effects : Array[EffectId]?
}

///|
fn ScopeSlot::has_children(self : ScopeSlot) -> Bool {
  match self.children {
    Some(arr) => arr.length() > 0
    None => false
  }
}

///|
fn ScopeSlot::has_owned_signals(self : ScopeSlot) -> Bool {
  match self.owned_signals {
    Some(arr) => arr.length() > 0
    None => false
  }
}

///|
fn ScopeSlot::has_owned_effects(self : ScopeSlot) -> Bool {
  match self.owned_effects {
    Some(arr) => arr.length() > 0
    None => false
  }
}

///|
fn ScopeSlot::is_empty(self : ScopeSlot) -> Bool {
  self.item_count == 0
}

///|
fn ScopeSlot::push_child(self : ScopeSlot, child_id : ScopeId) -> Int32 {
  self.item_count += 1
  match self.children {
    Some(arr) => {
      let pos = arr.length()
      arr.push(child_id)
      pos
    }
    None => {
      self.children = Some([child_id])
      0
    }
  }
}

///|
fn ScopeSlot::push_cleanup(self : ScopeSlot, cb : () -> Unit) -> Unit {
  self.item_count += 1
  match self.cleanups {
    Some(arr) => arr.push(cb)
    None => self.cleanups = Some([cb])
  }
}

///|
fn ScopeSlot::push_owned_signal(self : ScopeSlot, sig_id : SignalId) -> Int32 {
  self.item_count += 1
  match self.owned_signals {
    Some(arr) => {
      let pos = arr.length()
      arr.push(sig_id)
      pos
    }
    None => {
      self.owned_signals = Some([sig_id])
      0
    }
  }
}

///|
fn ScopeSlot::push_owned_effect(self : ScopeSlot, eff_id : EffectId) -> Int32 {
  self.item_count += 1
  match self.owned_effects {
    Some(arr) => {
      let pos = arr.length()
      arr.push(eff_id)
      pos
    }
    None => {
      self.owned_effects = Some([eff_id])
      0
    }
  }
}

///|
priv struct SignalSlot {
  mut alive : Bool
  mut gen : Int32
  mut kind : Int32
  mut owner : ScopeId?
  mut owner_pos : Int32
  mut disposing : Bool
  subscribers : Array[SubscriberId]
  sub_dep_pos : Array[Int32]
  mut comp_sub_count : Int32
  deps : Array[SignalId]
  dep_sub_pos : Array[Int32]
  mut eval_scope : ScopeId?
  mut eval_fn : (() -> Bool)?
  mut scheduler : &Scheduler?
  mut state : Int32
  mut in_wave : Bool
  mut wave_done : Bool
  mut dirty_in_degree : Int32
  wave_children : Array[SignalId]
  mut wave_child_mark : Int32
  mut dirty_queued : Bool
  mut dep_mark : Int32
  mut in_eval_stack : Int32
  mut scheduled : Bool
  mut scheduled_epoch : Int32
  mut last_notify_seq : Int32
  mut last_eval_seq : Int32
  mut evaluating : Bool
  mut pending_rerun : Bool
}

///|
fn SignalSlot::is_currently_scheduled(self : SignalSlot) -> Bool {
  if !self.scheduled {
    return false
  }
  match self.scheduler {
    Some(sched) => self.scheduled_epoch == sched.epoch()
    None => false
  }
}

///|
priv struct EffectSlot {
  mut alive : Bool
  mut gen : Int32
  mut owner : ScopeId?
  mut owner_pos : Int32
  mut owner_depth : Int32
  mut disposing : Bool
  deps : Array[SignalId]
  dep_sub_pos : Array[Int32]
  mut eval_scope : ScopeId?
  mut on_notify : (() -> Unit)?
  mut scheduler : &Scheduler?
  mut dirty : Bool
  mut in_wave : Bool
  mut scheduled : Bool
  mut scheduled_epoch : Int32
  mut creation_seq : Int32
  mut pending_dispose : Bool
  mut last_eval_seq : Int32
  mut running : Bool
  mut pending_rerun : Bool
}

///|
fn EffectSlot::is_currently_scheduled(self : EffectSlot) -> Bool {
  if !self.scheduled {
    return false
  }
  match self.scheduler {
    Some(sched) => self.scheduled_epoch == sched.epoch()
    None => false
  }
}

///|
let empty_signal_ids : Array[SignalId] = []

///|
let noop_cleanup : () -> Unit = fn() { () }

///|
priv struct ScopeFrame {
  mut scope : ScopeId?
  mut paused : Int32
}

///|
priv struct FastTrackState {
  mut sub_kind : Int32
  mut sub_index : Int32
  mut sub_gen : Int32
  mut old_deps : Array[SignalId]
  mut match_pos : Int32
  mut new_deps : Array[SignalId]?
  mut dep_epoch : Int32
}

///|
priv enum TrackingEntry {
  Untracked
  Fast(FastTrackState)
  Probe(Array[SignalId])
}

///|
/// Cycle-free Arena-backed reactive runtime.
///
/// All reactive graph nodes (`ScopeSlot`, `SignalSlot`, `EffectSlot`) and
/// dependency edges are stored in generational SlotMap arrays addressed solely
/// by `#valtype` integer handles (`ScopeId`, `SignalId`, `EffectId`,
/// `SubscriberId`). Disposing any node deterministically clears closures and
/// adjacency arrays, increments the slot generation, and recycles the index.
pub struct Runtime {
  priv scopes : Array[ScopeSlot]
  priv free_scopes : Array[Int32]
  priv signals : Array[SignalSlot]
  priv free_signals : Array[Int32]
  priv effects : Array[EffectSlot]
  priv free_effects : Array[Int32]
  priv scope_stack : Array[ScopeFrame]
  priv tracking_stack : Array[TrackingEntry]
  priv eval_stack : Array[SignalId]
  priv mut pending_dirty_roots : Array[Int32]
  priv active_ready_queue : Array[SignalId]
  priv active_scheduled_queue : Array[SignalId]
  priv mut active_wave_effects : Array[Int32]
  priv mut active_wave_effect_gens : Array[Int32]
  priv mut wave_roots : Array[Int32]
  priv wave_computeds : Array[SignalId]
  priv mark_queue : Array[SignalId]
  priv mut dirty_effects_buf : Array[Int32]
  priv mut dirty_effect_gens_buf : Array[Int32]
  priv fast_entry_pool : Array[TrackingEntry]
  priv scope_frame_pool : Array[ScopeFrame]
  priv chain_idx_buf : Array[Int32]
  priv chain_gen_buf : Array[Int32]
  priv mut dep_epoch : Int32
  priv mut wave_mark_epoch : Int32
  priv mut flushing : Bool
  priv mut batch_depth : Int32
  priv mut tx_seq : Int32
  priv mut next_effect_seq : Int32
  priv mut active_scopes : Int32
  priv mut active_atoms : Int32
  priv mut active_computeds : Int32
  priv mut active_custom_signals : Int32
  priv mut active_effects : Int32
  priv mut active_edges : Int32
  priv mut created_scopes : Int32
  priv mut created_atoms : Int32
  priv mut created_computeds : Int32
  priv mut created_custom_signals : Int32
  priv mut created_effects : Int32
  priv mut created_edges : Int32
}

///|
/// Creates a fresh empty `Runtime` with all live diagnostic counters at `0`.
pub fn Runtime::new() -> Runtime {
  {
    scopes: [],
    free_scopes: [],
    signals: [],
    free_signals: [],
    effects: [],
    free_effects: [],
    scope_stack: [],
    tracking_stack: [],
    eval_stack: [],
    pending_dirty_roots: [],
    active_ready_queue: [],
    active_scheduled_queue: [],
    active_wave_effects: [],
    active_wave_effect_gens: [],
    wave_roots: [],
    wave_computeds: [],
    mark_queue: [],
    dirty_effects_buf: [],
    dirty_effect_gens_buf: [],
    fast_entry_pool: [],
    scope_frame_pool: [],
    chain_idx_buf: [],
    chain_gen_buf: [],
    dep_epoch: 0,
    wave_mark_epoch: 0,
    flushing: false,
    batch_depth: 0,
    tx_seq: 0,
    next_effect_seq: 0,
    active_scopes: 0,
    active_atoms: 0,
    active_computeds: 0,
    active_custom_signals: 0,
    active_effects: 0,
    active_edges: 0,
    created_scopes: 0,
    created_atoms: 0,
    created_computeds: 0,
    created_custom_signals: 0,
    created_effects: 0,
    created_edges: 0,
  }
}

///|
/// Returns a point-in-time `RetainedDiagnostics` snapshot in O(1).
pub fn Runtime::diagnostics(self : Runtime) -> RetainedDiagnostics {
  {
    active_scopes: self.active_scopes,
    active_atoms: self.active_atoms,
    active_computeds: self.active_computeds,
    active_custom_signals: self.active_custom_signals,
    active_effects: self.active_effects,
    active_edges: self.active_edges,
    created_scopes: self.created_scopes,
    created_atoms: self.created_atoms,
    created_computeds: self.created_computeds,
    created_custom_signals: self.created_custom_signals,
    created_effects: self.created_effects,
    created_edges: self.created_edges,
  }
}

///|
/// Returns `true` if `id` refers to a live `ScopeSlot` of matching generation.
pub fn Runtime::is_scope_alive(self : Runtime, id : ScopeId) -> Bool {
  if id.index < 0 || id.index >= self.scopes.length() {
    return false
  }
  let slot = self.scopes[id.index]
  slot.alive && slot.gen == id.gen
}

///|
/// Returns `true` if `id` refers to a live `SignalSlot` of matching generation.
pub fn Runtime::is_signal_alive(self : Runtime, id : SignalId) -> Bool {
  if id.index < 0 || id.index >= self.signals.length() {
    return false
  }
  let slot = self.signals[id.index]
  slot.alive && slot.gen == id.gen
}

///|
/// Returns `true` if `id` refers to a live `EffectSlot` of matching generation.
pub fn Runtime::is_effect_alive(self : Runtime, id : EffectId) -> Bool {
  if id.index < 0 || id.index >= self.effects.length() {
    return false
  }
  let slot = self.effects[id.index]
  slot.alive && slot.gen == id.gen
}

///|
/// Returns `true` if `id` refers to a live `ScopeSlot` that is not currently
/// being torn down as part of a disposing scope subtree.
fn Runtime::is_scope_active(self : Runtime, id : ScopeId) -> Bool {
  self.is_scope_alive(id) && !self.scopes[id.index].disposing
}

///|
/// Returns `true` if `id` refers to a live `SignalSlot` that is not currently
/// being torn down as part of a disposing scope subtree.
fn Runtime::is_signal_active(self : Runtime, id : SignalId) -> Bool {
  self.is_signal_alive(id) && !self.signals[id.index].disposing
}

///|
/// Returns `true` if `id` refers to a live `EffectSlot` that is not currently
/// being torn down as part of a disposing scope subtree.
fn Runtime::is_effect_active(self : Runtime, id : EffectId) -> Bool {
  self.is_effect_alive(id) && !self.effects[id.index].disposing
}

///|
/// Returns `true` while executing inside an active `batch` session.
pub fn Runtime::in_batch(self : Runtime) -> Bool {
  self.batch_depth > 0
}

///|
/// Returns `true` while executing inside an active dependency tracking frame
/// (and not paused by `untrack`).
pub fn Runtime::is_tracking(self : Runtime) -> Bool {
  let len = self.tracking_stack.length()
  if len == 0 {
    return false
  }
  match self.tracking_stack[len - 1] {
    Fast(_) | Probe(_) => true
    Untracked => false
  }
}

///|
/// Returns `true` if `id` is a live signal with at least one current subscriber.
pub fn Runtime::has_subscribers(self : Runtime, id : SignalId) -> Bool {
  let idx = id.index
  if idx < 0 || idx >= self.signals.length() {
    return false
  }
  let slot = self.signals[idx]
  slot.alive && slot.gen == id.gen && slot.subscribers.length() > 0
}

///|
/// Returns `true` if `id` refers to a live scope with no child scopes, owned
/// signals, owned effects, or cleanup callbacks.
pub fn Runtime::is_scope_empty(self : Runtime, id : ScopeId) -> Bool {
  let idx = id.index
  if idx < 0 || idx >= self.scopes.length() {
    return true
  }
  let sc = self.scopes[idx]
  !sc.alive || sc.gen != id.gen || sc.is_empty()
}

///|
/// Low-level zero-closure batch entry; must be paired with `exit_batch`.
pub fn Runtime::enter_batch(self : Runtime) -> Unit {
  self.batch_depth += 1
}

///|
/// Low-level zero-closure batch exit; flushes when outermost batch closes.
pub fn Runtime::exit_batch(self : Runtime) -> Unit {
  self.batch_depth -= 1
  if self.batch_depth == 0 &&
    !self.flushing &&
    self.pending_dirty_roots.length() > 0 {
    self.flush()
  }
}

///|
/// Low-level zero-closure untrack entry; must be paired with `exit_untrack`.
pub fn Runtime::enter_untrack(self : Runtime) -> Unit {
  self.tracking_stack.push(Untracked)
}

///|
/// Low-level zero-closure untrack exit.
pub fn Runtime::exit_untrack(self : Runtime) -> Unit {
  ignore(self.tracking_stack.pop())
}

///|
/// Low-level zero-closure scope push; must be paired with `exit_scope`.
pub fn Runtime::enter_scope(self : Runtime, scope : OwnerScope) -> Unit {
  if !physical_equal(self, scope.rt) {
    abort("OwnerScope belongs to a different Runtime")
  }
  self.push_scope_frame(Some(scope.id))
}

///|
/// Low-level zero-closure scope pop.
pub fn Runtime::exit_scope(self : Runtime) -> Unit {
  self.pop_scope_frame()
}

///|
/// Low-level zero-closure detached-owner push; must be paired with
/// `exit_without_owner`.
pub fn Runtime::enter_without_owner(self : Runtime) -> Unit {
  self.push_scope_frame(None)
}

///|
/// Low-level zero-closure detached-owner pop.
pub fn Runtime::exit_without_owner(self : Runtime) -> Unit {
  self.pop_scope_frame()
}

///|
/// Low-level dependency probe: pushes a probe frame onto `tracking_stack`.
/// Must be paired with `exit_dep_probe`.
pub fn Runtime::enter_dep_probe(self : Runtime, out : Array[SignalId]) -> Unit {
  self.tracking_stack.push(Probe(out))
}

///|
/// Low-level dependency probe exit.
pub fn Runtime::exit_dep_probe(self : Runtime) -> Unit {
  ignore(self.tracking_stack.pop())
}

///|
pub fn Runtime::attach_probed_autorun_plain(
  self : Runtime,
  scheduler? : &Scheduler,
  initial_eval_scope? : OwnerScope,
  initial_deps : Array[SignalId],
  on_rerun : () -> Unit,
) -> EffectHandle {
  let id = self.alloc_effect(scheduler, None)
  self.effects[id.index].on_notify = Some(fn() {
    self.run_tracked_autorun(id, on_rerun)
  })
  let sub_id = SubscriberId::from_effect(id)
  match initial_eval_scope {
    Some(sc) =>
      if self.is_scope_alive(sc.id) {
        let sslot = self.scopes[sc.id.index]
        self.detach_scope_from_parent(sslot)
        sslot.eval_owner = Some(sub_id)
        let owner_depth = self.effects[id.index].owner_depth
        sslot.depth = if owner_depth >= 0 { owner_depth + 1 } else { 0 }
        self.effects[id.index].eval_scope = Some(sc.id)
      }
    None => ()
  }
  for i = 0; i < initial_deps.length(); i = i + 1 {
    ignore(self.add_edge(initial_deps[i], sub_id))
  }
  { rt: self, id, }
}

///|
/// Creates a tracked `autorun` effect seeded with an already-collected list of
/// initial dependencies `initial_deps` without re-running `on_rerun` immediately.
/// If `initial_eval_scope` is provided, transfers it from a normal child scope
/// into the new effect's single-owner `eval_scope` so any `on_cleanup` or child
/// resources registered during the initial probe run clean up identically to a
/// regular `autorun` on the next re-run.
pub fn Runtime::attach_probed_autorun(
  self : Runtime,
  scheduler? : &Scheduler,
  initial_eval_scope? : OwnerScope,
  initial_deps : Array[SignalId],
  on_rerun : (TrackContext) -> Unit,
) -> EffectHandle {
  let id = self.alloc_effect(scheduler, None)
  let body = fn(ctx : TrackContext) -> Bool {
    on_rerun(ctx)
    false
  }
  self.effects[id.index].on_notify = Some(fn() {
    self.run_tracked_effect(id, body)
  })
  let sub_id = SubscriberId::from_effect(id)
  match initial_eval_scope {
    Some(sc) =>
      if self.is_scope_alive(sc.id) {
        let sslot = self.scopes[sc.id.index]
        self.detach_scope_from_parent(sslot)
        sslot.eval_owner = Some(sub_id)
        let owner_depth = self.effects[id.index].owner_depth
        sslot.depth = if owner_depth >= 0 { owner_depth + 1 } else { 0 }
        self.effects[id.index].eval_scope = Some(sc.id)
      }
    None => ()
  }
  for i = 0; i < initial_deps.length(); i = i + 1 {
    ignore(self.add_edge(initial_deps[i], sub_id))
  }
  { rt: self, id, }
}

///|
fn Runtime::push_scope_frame(self : Runtime, scope : ScopeId?) -> Unit {
  match self.scope_frame_pool.pop() {
    Some(f) => {
      f.scope = scope
      f.paused = 0
      self.scope_stack.push(f)
    }
    None => self.scope_stack.push({ scope, paused: 0, })
  }
}

///|
fn Runtime::pop_scope_frame(self : Runtime) -> Unit {
  match self.scope_stack.pop() {
    Some(f) => {
      f.scope = None
      f.paused = 0
      self.scope_frame_pool.push(f)
    }
    None => ()
  }
}

///|
fn Runtime::next_dep_epoch(self : Runtime) -> Int32 {
  let next = self.dep_epoch + 1
  if next <= 0 {
    for i = 0; i < self.signals.length(); i = i + 1 {
      self.signals[i].dep_mark = 0
    }
    self.dep_epoch = 1
    1
  } else {
    self.dep_epoch = next
    next
  }
}

///|
fn Runtime::next_wave_mark_epoch(self : Runtime) -> Int32 {
  let next = self.wave_mark_epoch + 1
  if next <= 0 {
    for i = 0; i < self.signals.length(); i = i + 1 {
      self.signals[i].wave_child_mark = 0
    }
    self.wave_mark_epoch = 1
    1
  } else {
    self.wave_mark_epoch = next
    next
  }
}

///|
fn Runtime::push_fast_track(
  self : Runtime,
  sub_kind : Int32,
  sub_index : Int32,
  sub_gen : Int32,
  old_deps : Array[SignalId],
) -> FastTrackState {
  match self.fast_entry_pool.pop() {
    Some(entry) =>
      match entry {
        Fast(st) => {
          st.sub_kind = sub_kind
          st.sub_index = sub_index
          st.sub_gen = sub_gen
          st.old_deps = old_deps
          st.match_pos = 0
          st.new_deps = None
          st.dep_epoch = 0
          self.tracking_stack.push(entry)
          st
        }
        _ => {
          let st : FastTrackState = {
            sub_kind,
            sub_index,
            sub_gen,
            old_deps,
            match_pos: 0,
            new_deps: None,
            dep_epoch: 0,
          }
          self.tracking_stack.push(Fast(st))
          st
        }
      }
    None => {
      let st : FastTrackState = {
        sub_kind,
        sub_index,
        sub_gen,
        old_deps,
        match_pos: 0,
        new_deps: None,
        dep_epoch: 0,
      }
      self.tracking_stack.push(Fast(st))
      st
    }
  }
}

///|
fn Runtime::pop_and_finish_fast_track(
  self : Runtime,
  st : FastTrackState,
  commit : Bool,
) -> Unit {
  let popped = self.tracking_stack.pop()
  if commit {
    match st.new_deps {
      None =>
        if st.match_pos != st.old_deps.length() {
          self.commit_fast_track(st)
        }
      Some(_) => self.commit_fast_track(st)
    }
  }
  st.new_deps = None
  st.old_deps = empty_signal_ids
  match popped {
    Some(entry) => self.fast_entry_pool.push(entry)
    None => ()
  }
}

///|
/// Runs `f` with dependency tracking temporarily paused (nestable and
/// error-safe via `defer`). Nested `Computed`/`autorun` created inside `f`
/// still push their own active tracking frames normally.
pub fn[T] Runtime::untrack(self : Runtime, f : () -> T raise?) -> T raise? {
  self.tracking_stack.push(Untracked)
  defer ignore(self.tracking_stack.pop())
  f()
}

///|
/// Unified cross-context isolation boundary (DEF-07): decouples both
/// `tracking_stack` (via `Untracked`) and `scope_stack` (via `scope: None`)
/// from any enclosing caller context while executing propagation waves,
/// deferred scheduler callbacks, teardown cleanups, or on-demand upstream
/// pulls. Restores both stacks deterministically via `defer` even on error.
fn[T] Runtime::with_isolated_context(
  self : Runtime,
  f : () -> T raise?,
) -> T raise? {
  let tlen = self.tracking_stack.length()
  let need_track_iso = tlen > 0 && !(self.tracking_stack[tlen - 1] is Untracked)
  let slen = self.scope_stack.length()
  let need_scope_iso = slen > 0 && self.scope_stack[slen - 1].scope is Some(_)
  if need_track_iso {
    self.tracking_stack.push(Untracked)
  }
  if need_scope_iso {
    self.push_scope_frame(None)
  }
  defer {
    if need_scope_iso {
      self.pop_scope_frame()
    }
    if need_track_iso {
      ignore(self.tracking_stack.pop())
    }
  }
  f()
}

///|
/// Runs `f` inside a transaction batch (arbitrarily nestable and error-safe
/// via `defer`), coalescing all signal updates until the outermost `batch`
/// exits and then flushing pending updates even if `f` raises.
pub fn[T] Runtime::batch(self : Runtime, f : () -> T raise?) -> T raise? {
  self.batch_depth += 1
  defer {
    self.batch_depth -= 1
    if self.batch_depth == 0 &&
      !self.flushing &&
      self.pending_dirty_roots.length() > 0 {
      self.flush()
    }
  }
  f()
}

///|
/// Returns the currently active live (non-disposing) `ScopeId` on the scope
/// stack, if any.
pub fn Runtime::current_scope(self : Runtime) -> ScopeId? {
  let len = self.scope_stack.length()
  if len == 0 {
    return None
  }
  match self.scope_stack[len - 1].scope {
    Some(id) => if self.is_scope_active(id) { Some(id) } else { None }
    None => None
  }
}

///|
/// Returns the active (live, non-disposing) scope that should collect newly
/// created children, or `None` if there is no active scope or child collection
/// is currently paused.
fn Runtime::active_owner_scope(self : Runtime) -> ScopeId? {
  let len = self.scope_stack.length()
  if len == 0 {
    return None
  }
  let frame = self.scope_stack[len - 1]
  if frame.paused > 0 {
    return None
  }
  match frame.scope {
    Some(id) => if self.is_scope_active(id) { Some(id) } else { None }
    None => None
  }
}

///|
fn[T : Eq] array_contains(arr : Array[T], target : T) -> Bool {
  for i = 0; i < arr.length(); i = i + 1 {
    if arr[i] == target {
      return true
    }
  }
  false
}

///|
fn Runtime::alloc_scope(self : Runtime, parent : ScopeId?) -> ScopeId {
  let mut resolved_parent : ScopeId? = None
  let mut parent_slot : ScopeSlot? = None
  let mut depth : Int32 = 0
  match parent {
    Some(pid) => {
      let pidx = pid.index
      if pidx >= 0 && pidx < self.scopes.length() {
        let pslot = self.scopes[pidx]
        if pslot.alive && !pslot.disposing && pslot.gen == pid.gen {
          resolved_parent = Some(pid)
          parent_slot = Some(pslot)
          depth = pslot.depth + 1
        }
      }
    }
    None => ()
  }
  let (id, slot) : (ScopeId, ScopeSlot) = match self.free_scopes.pop() {
    Some(idx) => {
      let s = self.scopes[idx]
      s.alive = true
      s.parent = resolved_parent
      s.parent_pos = -1
      s.eval_owner = None
      s.disposing = false
      s.depth = depth
      s.item_count = 0
      ({ index: idx, gen: s.gen, }, s)
    }
    None => {
      let idx = self.scopes.length()
      let gen = 1
      let s : ScopeSlot = {
        alive: true,
        gen,
        parent: resolved_parent,
        parent_pos: -1,
        eval_owner: None,
        disposing: false,
        depth,
        item_count: 0,
        children: None,
        cleanups: None,
        owned_signals: None,
        owned_effects: None,
      }
      self.scopes.push(s)
      ({ index: idx, gen, }, s)
    }
  }
  self.active_scopes += 1
  self.created_scopes += 1
  match parent_slot {
    Some(pslot) => slot.parent_pos = pslot.push_child(id)
    None => ()
  }
  id
}

///|
/// Allocates an internal evaluation scope exclusively owned by a `Computed`
/// signal or an `Effect` (`eval_owner`). Never attached to any
/// `OwnerScope::children` list so ownership and disposal have a single
/// structural writer.
fn Runtime::alloc_eval_scope(
  self : Runtime,
  eval_owner : SubscriberId,
  owner_scope : ScopeId?,
) -> ScopeId {
  let depth = match owner_scope {
    Some(pid) =>
      if self.is_scope_active(pid) {
        self.scopes[pid.index].depth + 1
      } else {
        0
      }
    None => 0
  }
  let id : ScopeId = match self.free_scopes.pop() {
    Some(idx) => {
      let slot = self.scopes[idx]
      slot.alive = true
      slot.parent = None
      slot.parent_pos = -1
      slot.eval_owner = Some(eval_owner)
      slot.disposing = false
      slot.depth = depth
      slot.item_count = 0
      { index: idx, gen: slot.gen, }
    }
    None => {
      let idx = self.scopes.length()
      let gen = 1
      self.scopes.push({
        alive: true,
        gen,
        parent: None,
        parent_pos: -1,
        eval_owner: Some(eval_owner),
        disposing: false,
        depth,
        item_count: 0,
        children: None,
        cleanups: None,
        owned_signals: None,
        owned_effects: None,
      })
      { index: idx, gen, }
    }
  }
  self.active_scopes += 1
  self.created_scopes += 1
  id
}

///|
/// Recursively marks an entire disposing scope subtree (descendant scopes,
/// owned effects + their `eval_scope` subtrees, owned `Computed` signals +
/// their `eval_scope` subtrees) as `disposing = true` BEFORE any user cleanup
/// callback runs, preventing any cleanup mutation of external signals from
/// resurrecting nodes in teardown.
fn Runtime::mark_subtree_disposing(self : Runtime, id : ScopeId) -> Unit {
  let idx = id.index
  if idx < 0 || idx >= self.scopes.length() {
    return
  }
  let slot = self.scopes[idx]
  if !slot.alive || slot.gen != id.gen || slot.disposing {
    return
  }
  slot.disposing = true
  if slot.item_count == 0 {
    return
  }
  match slot.children {
    Some(children) =>
      for i = 0; i < children.length(); i = i + 1 {
        self.mark_subtree_disposing(children[i])
      }
    None => ()
  }
  match slot.owned_effects {
    Some(oeffs) => {
      let effects = self.effects
      let eff_len = effects.length()
      for i = 0; i < oeffs.length(); i = i + 1 {
        let eff_id = oeffs[i]
        let eidx = eff_id.index
        if eidx >= 0 && eidx < eff_len {
          let eff_slot = effects[eidx]
          if eff_slot.alive && eff_slot.gen == eff_id.gen {
            eff_slot.disposing = true
            match eff_slot.eval_scope {
              Some(esid) => self.mark_subtree_disposing(esid)
              None => ()
            }
          }
        }
      }
    }
    None => ()
  }
  match slot.owned_signals {
    Some(osigs) => {
      let signals = self.signals
      let sig_len = signals.length()
      for i = 0; i < osigs.length(); i = i + 1 {
        let sig_id = osigs[i]
        let sidx = sig_id.index
        if sidx >= 0 && sidx < sig_len {
          let sig_slot = signals[sidx]
          if sig_slot.alive &&
            sig_slot.gen == sig_id.gen &&
            sig_slot.kind == KIND_COMPUTED {
            sig_slot.disposing = true
            match sig_slot.eval_scope {
              Some(esid) => self.mark_subtree_disposing(esid)
              None => ()
            }
          }
        }
      }
    }
    None => ()
  }
}

///|
fn Runtime::clear_eval_owner_link(
  self : Runtime,
  id : ScopeId,
  slot : ScopeSlot,
) -> Unit {
  match slot.eval_owner {
    Some(owner_sub) => {
      slot.eval_owner = None
      if owner_sub.kind == SUBSCRIBER_KIND_COMPUTED {
        let sig_id : SignalId = { index: owner_sub.index, gen: owner_sub.gen, }
        if self.is_signal_alive(sig_id) &&
          self.signals[sig_id.index].eval_scope == Some(id) {
          self.signals[sig_id.index].eval_scope = None
        }
      } else {
        let eff_id : EffectId = { index: owner_sub.index, gen: owner_sub.gen, }
        if self.is_effect_alive(eff_id) &&
          self.effects[eff_id.index].eval_scope == Some(id) {
          self.effects[eff_id.index].eval_scope = None
        }
      }
    }
    None => ()
  }
}

///|
fn Runtime::detach_scope_from_parent(self : Runtime, slot : ScopeSlot) -> Unit {
  let pos = slot.parent_pos
  slot.parent_pos = -1
  match slot.parent {
    Some(pid) => {
      slot.parent = None
      if self.is_scope_alive(pid) {
        let pslot = self.scopes[pid.index]
        match pslot.children {
          Some(pchildren) =>
            if pos >= 0 && pos < pchildren.length() {
              let last_idx = pchildren.length() - 1
              if pos != last_idx {
                let moved = pchildren[last_idx]
                pchildren[pos] = moved
                self.scopes[moved.index].parent_pos = pos
              }
              ignore(pchildren.pop())
              pslot.item_count -= 1
            }
          None => ()
        }
      }
    }
    None => ()
  }
}

///|
/// Fast-path disposal for a live scope with zero children, cleanups, owned
/// signals, and owned effects. Runs zero user callbacks and therefore requires
/// no tracking/scope stack isolation frame.
fn Runtime::dispose_empty_scope_slot(
  self : Runtime,
  id : ScopeId,
  slot : ScopeSlot,
) -> Unit {
  slot.alive = false
  slot.gen += 1
  slot.disposing = false
  if slot.eval_owner is Some(_) {
    self.clear_eval_owner_link(id, slot)
  }
  self.active_scopes -= 1
  if slot.parent is Some(_) {
    self.detach_scope_from_parent(slot)
  } else {
    slot.parent_pos = -1
  }
  slot.depth = 0
  slot.item_count = 0
  self.free_scopes.push(id.index)
}

///|
/// Idempotently disposes the scope identified by `id` along with all nested
/// child scopes, owned effects & computed evaluation scopes, `on_cleanup`
/// callbacks (LIFO), and remaining owned signals. Pre-disarms the entire
/// disposing subtree before executing any user cleanup callback so mutations
/// to external signals can never resurrect disposing nodes.
pub fn Runtime::dispose_scope(self : Runtime, id : ScopeId) -> Unit {
  let idx = id.index
  if idx < 0 || idx >= self.scopes.length() {
    return
  }
  let slot = self.scopes[idx]
  if !slot.alive || slot.gen != id.gen {
    return
  }
  if slot.is_empty() {
    self.dispose_empty_scope_slot(id, slot)
    return
  }
  let tlen = self.tracking_stack.length()
  let need_track_iso = tlen > 0 && !(self.tracking_stack[tlen - 1] is Untracked)
  let slen = self.scope_stack.length()
  let need_scope_iso = slen > 0 && self.scope_stack[slen - 1].scope is Some(_)
  if need_track_iso {
    self.tracking_stack.push(Untracked)
  }
  if need_scope_iso {
    self.push_scope_frame(None)
  }
  self.dispose_scope_isolated(id)
  if need_scope_iso {
    self.pop_scope_frame()
  }
  if need_track_iso {
    ignore(self.tracking_stack.pop())
  }
}

///|
fn Runtime::dispose_scope_isolated(self : Runtime, id : ScopeId) -> Unit {
  let idx = id.index
  if idx < 0 || idx >= self.scopes.length() {
    return
  }
  let slot = self.scopes[idx]
  if !slot.alive || slot.gen != id.gen {
    return
  }
  if slot.is_empty() {
    self.dispose_empty_scope_slot(id, slot)
    return
  }
  if !slot.disposing {
    // Leaf fast path: if only cleanups exist (no structural children), skip
    // recursive mark_subtree_disposing.
    if !slot.has_children() &&
      !slot.has_owned_effects() &&
      !slot.has_owned_signals() {
      slot.disposing = true
    } else {
      self.mark_subtree_disposing(id)
    }
  }
  slot.alive = false
  slot.gen += 1
  slot.disposing = false
  if slot.eval_owner is Some(_) {
    self.clear_eval_owner_link(id, slot)
  }
  self.active_scopes -= 1

  // 1. Detach from parent scope in O(1).
  if slot.parent is Some(_) {
    self.detach_scope_from_parent(slot)
  } else {
    slot.parent_pos = -1
  }

  // 2. Recursively dispose user child scopes in reverse order (D-02).
  match slot.children {
    Some(children) =>
      while children.length() > 0 {
        match children.pop() {
          Some(child_id) => {
            let cidx = child_id.index
            if cidx >= 0 && cidx < self.scopes.length() {
              let cslot = self.scopes[cidx]
              if cslot.alive && cslot.gen == child_id.gen {
                cslot.parent = None
                cslot.parent_pos = -1
                if cslot.is_empty() {
                  cslot.alive = false
                  cslot.gen += 1
                  cslot.disposing = false
                  if cslot.eval_owner is Some(_) {
                    self.clear_eval_owner_link(child_id, cslot)
                  }
                  cslot.depth = 0
                  self.active_scopes -= 1
                  self.free_scopes.push(cidx)
                } else {
                  self.dispose_scope_isolated(child_id)
                }
              }
            }
          }
          None => break
        }
      }
    None => ()
  }

  // 3. Dispose owned effects and owned Computed signals (inner-before-outer,
  //    each Effect / Computed solely owns & disposes its eval_scope) before
  //    this scope's own cleanups.
  match slot.owned_effects {
    Some(oeffs) =>
      while oeffs.length() > 0 {
        match oeffs.pop() {
          Some(eff_id) => {
            if self.is_effect_alive(eff_id) {
              self.effects[eff_id.index].owner_pos = -1
            }
            self.dispose_effect(eff_id)
          }
          None => break
        }
      }
    None => ()
  }
  match slot.owned_signals {
    Some(osigs) =>
      if osigs.length() > 0 {
        let signals = self.signals
        let sig_len = signals.length()
        let mut has_computed = false
        for i = 0; i < osigs.length(); i = i + 1 {
          let sig_id = osigs[i]
          let sidx = sig_id.index
          if sidx >= 0 && sidx < sig_len {
            let s = signals[sidx]
            if s.alive && s.gen == sig_id.gen && s.kind == KIND_COMPUTED {
              has_computed = true
              break
            }
          }
        }
        if has_computed {
          let owned_computeds : Array[SignalId] = []
          let mut sig_idx = osigs.length() - 1
          while sig_idx >= 0 {
            let sig_id = osigs[sig_idx]
            let sidx = sig_id.index
            if sidx >= 0 && sidx < sig_len {
              let s = signals[sidx]
              if s.alive && s.gen == sig_id.gen && s.kind == KIND_COMPUTED {
                owned_computeds.push(sig_id)
              }
            }
            sig_idx -= 1
          }
          for j = 0; j < owned_computeds.length(); j = j + 1 {
            self.dispose_signal(owned_computeds[j])
          }
        }
      }
    None => ()
  }

  // 4. Execute on_cleanup callbacks in LIFO order and release closure refs
  //    from the backing buffer so retained empty arrays never hold user state.
  match slot.cleanups {
    Some(cleanups) =>
      while cleanups.length() > 0 {
        let last = cleanups.length() - 1
        let cb = cleanups[last]
        cleanups[last] = noop_cleanup
        ignore(cleanups.pop())
        cb()
      }
    None => ()
  }

  // 5. Dispose remaining owned signals (Atom / Custom) in reverse order.
  match slot.owned_signals {
    Some(osigs) => {
      let signals = self.signals
      while osigs.length() > 0 {
        match osigs.pop() {
          Some(sig_id) => {
            let sidx = sig_id.index
            if sidx >= 0 && sidx < signals.length() {
              let s = signals[sidx]
              if s.alive && s.gen == sig_id.gen {
                s.owner_pos = -1
                self.dispose_signal(sig_id)
              }
            }
          }
          None => break
        }
      }
    }
    None => ()
  }

  slot.depth = 0
  slot.item_count = 0
  self.free_scopes.push(id.index)
}

///|
fn Runtime::alloc_signal(self : Runtime, kind : Int32) -> SignalId {
  let owner = self.active_owner_scope()
  let mut idx : Int32 = 0
  let slot = match self.free_signals.pop() {
    Some(free_idx) => {
      idx = free_idx
      let s = self.signals[free_idx]
      s.alive = true
      s.kind = kind
      s.owner = owner
      s.owner_pos = -1
      s.disposing = false
      s.wave_child_mark = 0
      s.dep_mark = 0
      s.in_eval_stack = 0
      s
    }
    None => {
      idx = self.signals.length()
      let s : SignalSlot = {
        alive: true,
        gen: 1,
        kind,
        owner,
        owner_pos: -1,
        disposing: false,
        subscribers: [],
        sub_dep_pos: [],
        comp_sub_count: 0,
        deps: [],
        dep_sub_pos: [],
        eval_scope: None,
        eval_fn: None,
        scheduler: None,
        state: STATE_CLEAN,
        in_wave: false,
        wave_done: false,
        dirty_in_degree: 0,
        wave_children: [],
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
      self.signals.push(s)
      s
    }
  }
  let id : SignalId = { index: idx, gen: slot.gen, }
  if kind == KIND_ATOM {
    self.active_atoms += 1
    self.created_atoms += 1
  } else if kind == KIND_COMPUTED {
    self.active_computeds += 1
    self.created_computeds += 1
  } else {
    self.active_custom_signals += 1
    self.created_custom_signals += 1
  }
  match owner {
    Some(scope_id) =>
      slot.owner_pos = self.scopes[scope_id.index].push_owned_signal(id)
    None => ()
  }
  id
}

///|
/// Creates a custom signal slot in the Arena, attached to the active
/// `OwnerScope` (unless detached/paused). Counted under `active_custom_signals`
/// in `RetainedDiagnostics`.
pub fn Runtime::create_custom_signal(self : Runtime) -> SignalId {
  self.alloc_signal(KIND_CUSTOM)
}

///|
/// O(1) swap-remove of subscriber entry at `sub_pos` on `sig_slot`,
/// updating the swapped subscriber's back-index (`dep_sub_pos`).
fn Runtime::unlink_sig_sub_at(
  self : Runtime,
  sig_slot : SignalSlot,
  sub_pos : Int32,
) -> Unit {
  let subs = sig_slot.subscribers
  let sub_dep_pos = sig_slot.sub_dep_pos
  let last_idx = subs.length() - 1
  if sub_pos < 0 || sub_pos > last_idx {
    return
  }
  let removed = subs[sub_pos]
  if removed.kind == SUBSCRIBER_KIND_COMPUTED {
    sig_slot.comp_sub_count -= 1
  }
  if sub_pos != last_idx {
    let moved = subs[last_idx]
    let moved_dep_pos = sub_dep_pos[last_idx]
    subs[sub_pos] = moved
    sub_dep_pos[sub_pos] = moved_dep_pos
    if moved.kind == SUBSCRIBER_KIND_COMPUTED {
      let mslot = self.signals[moved.index]
      if mslot.alive &&
        mslot.gen == moved.gen &&
        moved_dep_pos < mslot.dep_sub_pos.length() {
        mslot.dep_sub_pos[moved_dep_pos] = sub_pos
      }
    } else {
      let mslot = self.effects[moved.index]
      if mslot.alive &&
        mslot.gen == moved.gen &&
        moved_dep_pos < mslot.dep_sub_pos.length() {
        mslot.dep_sub_pos[moved_dep_pos] = sub_pos
      }
    }
  }
  ignore(subs.pop())
  ignore(sub_dep_pos.pop())
}

///|
/// O(1) swap-remove of dependency entry at `dep_pos` on a Computed `SignalSlot`,
/// updating the swapped upstream signal's back-index (`sub_dep_pos`).
fn Runtime::unlink_comp_dep_at(
  self : Runtime,
  comp_slot : SignalSlot,
  dep_pos : Int32,
) -> Unit {
  let deps = comp_slot.deps
  let dep_sub_pos = comp_slot.dep_sub_pos
  let last_idx = deps.length() - 1
  if dep_pos < 0 || dep_pos > last_idx {
    return
  }
  if dep_pos != last_idx {
    let moved = deps[last_idx]
    let moved_sub_pos = dep_sub_pos[last_idx]
    deps[dep_pos] = moved
    dep_sub_pos[dep_pos] = moved_sub_pos
    let mslot = self.signals[moved.index]
    if mslot.alive &&
      mslot.gen == moved.gen &&
      moved_sub_pos < mslot.sub_dep_pos.length() {
      mslot.sub_dep_pos[moved_sub_pos] = dep_pos
    }
  }
  ignore(deps.pop())
  ignore(dep_sub_pos.pop())
}

///|
/// O(1) swap-remove of dependency entry at `dep_pos` on an `EffectSlot`,
/// updating the swapped upstream signal's back-index (`sub_dep_pos`).
fn Runtime::unlink_eff_dep_at(
  self : Runtime,
  eff_slot : EffectSlot,
  dep_pos : Int32,
) -> Unit {
  let deps = eff_slot.deps
  let dep_sub_pos = eff_slot.dep_sub_pos
  let last_idx = deps.length() - 1
  if dep_pos < 0 || dep_pos > last_idx {
    return
  }
  if dep_pos != last_idx {
    let moved = deps[last_idx]
    let moved_sub_pos = dep_sub_pos[last_idx]
    deps[dep_pos] = moved
    dep_sub_pos[dep_pos] = moved_sub_pos
    let mslot = self.signals[moved.index]
    if mslot.alive &&
      mslot.gen == moved.gen &&
      moved_sub_pos < mslot.sub_dep_pos.length() {
      mslot.sub_dep_pos[moved_sub_pos] = dep_pos
    }
  }
  ignore(deps.pop())
  ignore(dep_sub_pos.pop())
}

///|
/// Idempotently disposes a signal slot (Atom, Computed, or custom signal),
/// clearing closures, removing all attached dependency edges, disposing any
/// computed evaluation scope, and updating `RetainedDiagnostics`. Safe no-op
/// on stale or already-disposed handles.
pub fn Runtime::dispose_signal(self : Runtime, id : SignalId) -> Unit {
  let idx = id.index
  if idx < 0 || idx >= self.signals.length() {
    return
  }
  let slot = self.signals[idx]
  if !slot.alive || slot.gen != id.gen {
    return
  }
  let old_kind = slot.kind
  let old_eval_scope = slot.eval_scope
  let pending_wave_children : Array[SignalId]? = if slot.wave_children.length() >
    0 {
    let res = if slot.in_wave && !slot.wave_done {
      Some(slot.wave_children.copy())
    } else {
      None
    }
    slot.wave_children.clear()
    res
  } else {
    None
  }
  slot.alive = false
  slot.gen += 1
  slot.disposing = false
  slot.eval_fn = None
  slot.scheduler = None
  slot.eval_scope = None
  slot.state = STATE_CLEAN
  slot.in_wave = false
  slot.wave_done = false
  slot.dirty_in_degree = 0
  slot.dirty_queued = false
  slot.scheduled = false
  slot.scheduled_epoch = 0
  slot.last_notify_seq = 0
  slot.last_eval_seq = 0
  slot.evaluating = false
  slot.pending_rerun = false
  slot.comp_sub_count = 0
  if old_kind == KIND_ATOM {
    self.active_atoms -= 1
  } else if old_kind == KIND_COMPUTED {
    self.active_computeds -= 1
  } else {
    self.active_custom_signals -= 1
  }
  let pos = slot.owner_pos
  slot.owner_pos = -1
  match slot.owner {
    Some(scope_id) => {
      slot.owner = None
      if pos >= 0 && self.is_scope_alive(scope_id) {
        let oslot = self.scopes[scope_id.index]
        match oslot.owned_signals {
          Some(osigs) =>
            if pos < osigs.length() {
              let last_idx = osigs.length() - 1
              if pos != last_idx {
                let moved = osigs[last_idx]
                osigs[pos] = moved
                self.signals[moved.index].owner_pos = pos
              }
              ignore(osigs.pop())
              oslot.item_count -= 1
            }
          None => ()
        }
      }
    }
    None => ()
  }
  // 1. Remove all outgoing edges in O(1) each.
  while slot.subscribers.length() > 0 {
    let sub_id = slot.subscribers.pop().unwrap()
    let dep_pos = slot.sub_dep_pos.pop().unwrap()
    self.active_edges -= 1
    if sub_id.kind == SUBSCRIBER_KIND_COMPUTED {
      let cslot = self.signals[sub_id.index]
      if cslot.alive && cslot.gen == sub_id.gen {
        self.unlink_comp_dep_at(cslot, dep_pos)
      }
    } else {
      let eslot = self.effects[sub_id.index]
      if eslot.alive && eslot.gen == sub_id.gen {
        self.unlink_eff_dep_at(eslot, dep_pos)
      }
    }
  }
  // 2. Remove all incoming dependency edges in O(1) each.
  while slot.deps.length() > 0 {
    let dep_id = slot.deps.pop().unwrap()
    let sub_pos = slot.dep_sub_pos.pop().unwrap()
    self.active_edges -= 1
    let dslot = self.signals[dep_id.index]
    if dslot.alive && dslot.gen == dep_id.gen {
      self.unlink_sig_sub_at(dslot, sub_pos)
    }
  }
  // 3. Dispose computed evaluation scope BEFORE recycling slot index to
  //    prevent re-entrant allocation during cleanup from aliasing this slot.
  match old_eval_scope {
    Some(scope_id) => self.dispose_scope(scope_id)
    None => ()
  }
  // 4. Release any pending wave children so surviving downstream nodes in an
  //    active Kahn propagation wave never starve waiting on this disposed node.
  match pending_wave_children {
    Some(children) => self.release_wave_children(children, false)
    None => ()
  }
  self.free_signals.push(id.index)
}

///|
/// Fast internal signal tracking avoiding `SignalId` boxing when called from
/// `Atom::get` and `Computed::try_get`.
fn Runtime::track_signal_raw(
  self : Runtime,
  sig_idx : Int32,
  sig_gen : Int32,
) -> Unit {
  let len = self.tracking_stack.length()
  if len == 0 {
    return
  }
  if sig_idx < 0 || sig_idx >= self.signals.length() {
    return
  }
  let sig_slot = self.signals[sig_idx]
  if !sig_slot.alive || sig_slot.gen != sig_gen {
    return
  }
  match self.tracking_stack[len - 1] {
    Fast(st) =>
      match st.new_deps {
        None => {
          let pos = st.match_pos
          let old = st.old_deps
          if pos < old.length() {
            let cur = old[pos]
            if cur.index == sig_idx && cur.gen == sig_gen {
              st.match_pos = pos + 1
              return
            }
          }
          // Duplicate read of the immediately previous matched dep?
          if pos > 0 {
            let prev = old[pos - 1]
            if prev.index == sig_idx && prev.gen == sig_gen {
              return
            }
          }
          // Spill matched prefix into `new_deps` and transition to slow tracking.
          let epoch = self.next_dep_epoch()
          let nd : Array[SignalId] = Array(capacity=pos + 4)
          for k = 0; k < pos; k = k + 1 {
            let d = old[k]
            self.signals[d.index].dep_mark = epoch
            nd.push(d)
          }
          st.new_deps = Some(nd)
          st.dep_epoch = epoch
          if sig_slot.dep_mark != epoch {
            sig_slot.dep_mark = epoch
            let sig_id : SignalId = { index: sig_idx, gen: sig_gen, }
            nd.push(sig_id)
            if st.sub_kind == SUBSCRIBER_KIND_EFFECT {
              ignore(
                self.add_edge(sig_id, {
                  kind: SUBSCRIBER_KIND_EFFECT,
                  index: st.sub_index,
                  gen: st.sub_gen,
                }),
              )
            }
          }
        }
        Some(nd) => {
          // If a nested evaluation bumped `self.dep_epoch`, refresh stamps on `nd`.
          let epoch = if self.dep_epoch != st.dep_epoch {
            let e = self.next_dep_epoch()
            for k = 0; k < nd.length(); k = k + 1 {
              self.signals[nd[k].index].dep_mark = e
            }
            st.dep_epoch = e
            e
          } else {
            st.dep_epoch
          }
          if sig_slot.dep_mark != epoch {
            sig_slot.dep_mark = epoch
            let sig_id : SignalId = { index: sig_idx, gen: sig_gen, }
            nd.push(sig_id)
            if st.sub_kind == SUBSCRIBER_KIND_EFFECT {
              ignore(
                self.add_edge(sig_id, {
                  kind: SUBSCRIBER_KIND_EFFECT,
                  index: st.sub_index,
                  gen: st.sub_gen,
                }),
              )
            }
          }
        }
      }
    Probe(out) => {
      let sig_id : SignalId = { index: sig_idx, gen: sig_gen, }
      if !array_contains(out, sig_id) {
        out.push(sig_id)
      }
    }
    Untracked => ()
  }
}

///|
/// Records a dependency edge from `id` to the active tracking subscriber, if
/// currently inside a tracking frame and `id` is alive. Fast no-op outside
/// tracking contexts.
pub fn Runtime::track_signal(self : Runtime, id : SignalId) -> Unit {
  if self.tracking_stack.length() == 0 {
    return
  }
  self.track_signal_raw(id.index, id.gen)
}

///|
/// Commits dependency changes for a `FastTrackState` in O(1) on unchanged deps,
/// or O(|old| + |new|) when deps changed.
fn Runtime::commit_fast_track(self : Runtime, st : FastTrackState) -> Unit {
  if st.sub_kind == SUBSCRIBER_KIND_COMPUTED {
    let cslot = self.signals[st.sub_index]
    if cslot.alive && !cslot.disposing && cslot.gen == st.sub_gen {
      match st.new_deps {
        None => {
          let pos = st.match_pos
          let old = cslot.deps
          while old.length() > pos {
            let dep_id = old.pop().unwrap()
            let sub_pos = cslot.dep_sub_pos.pop().unwrap()
            self.active_edges -= 1
            let dslot = self.signals[dep_id.index]
            if dslot.alive && dslot.gen == dep_id.gen {
              self.unlink_sig_sub_at(dslot, sub_pos)
            }
          }
        }
        Some(nd) => {
          let keep_epoch = self.next_dep_epoch()
          for k = 0; k < nd.length(); k = k + 1 {
            let d = nd[k]
            if d.index >= 0 && d.index < self.signals.length() {
              self.signals[d.index].dep_mark = keep_epoch
            }
          }
          let old = cslot.deps
          let mut i = old.length() - 1
          while i >= 0 {
            let d = old[i]
            if self.signals[d.index].dep_mark != keep_epoch {
              let sub_pos = cslot.dep_sub_pos[i]
              self.unlink_comp_dep_at(cslot, i)
              self.active_edges -= 1
              let dslot = self.signals[d.index]
              if dslot.alive && dslot.gen == d.gen {
                self.unlink_sig_sub_at(dslot, sub_pos)
              }
            }
            i -= 1
          }
          let have_epoch = self.next_dep_epoch()
          for k = 0; k < old.length(); k = k + 1 {
            self.signals[old[k].index].dep_mark = have_epoch
          }
          let sub_id : SubscriberId = {
            kind: SUBSCRIBER_KIND_COMPUTED,
            index: st.sub_index,
            gen: st.sub_gen,
          }
          for k = 0; k < nd.length(); k = k + 1 {
            let dep_id = nd[k]
            if dep_id.index == st.sub_index && dep_id.gen == st.sub_gen {
              continue
            }
            let dslot = self.signals[dep_id.index]
            if dslot.alive &&
              dslot.gen == dep_id.gen &&
              dslot.dep_mark != have_epoch {
              dslot.dep_mark = have_epoch
              self.add_edge_unchecked(dslot, dep_id, cslot, sub_id)
            }
          }
        }
      }
    }
  } else {
    let eslot = self.effects[st.sub_index]
    if eslot.alive &&
      !eslot.disposing &&
      eslot.gen == st.sub_gen &&
      !eslot.pending_dispose {
      match st.new_deps {
        None => {
          let pos = st.match_pos
          let old = eslot.deps
          while old.length() > pos {
            let dep_id = old.pop().unwrap()
            let sub_pos = eslot.dep_sub_pos.pop().unwrap()
            self.active_edges -= 1
            let dslot = self.signals[dep_id.index]
            if dslot.alive && dslot.gen == dep_id.gen {
              self.unlink_sig_sub_at(dslot, sub_pos)
            }
          }
        }
        Some(nd) => {
          let keep_epoch = self.next_dep_epoch()
          for k = 0; k < nd.length(); k = k + 1 {
            let d = nd[k]
            if d.index >= 0 && d.index < self.signals.length() {
              self.signals[d.index].dep_mark = keep_epoch
            }
          }
          let old = eslot.deps
          let mut i = old.length() - 1
          while i >= 0 {
            let d = old[i]
            if self.signals[d.index].dep_mark != keep_epoch {
              let sub_pos = eslot.dep_sub_pos[i]
              self.unlink_eff_dep_at(eslot, i)
              self.active_edges -= 1
              let dslot = self.signals[d.index]
              if dslot.alive && dslot.gen == d.gen {
                self.unlink_sig_sub_at(dslot, sub_pos)
              }
            }
            i -= 1
          }
          let have_epoch = self.next_dep_epoch()
          for k = 0; k < old.length(); k = k + 1 {
            self.signals[old[k].index].dep_mark = have_epoch
          }
          let sub_id : SubscriberId = {
            kind: SUBSCRIBER_KIND_EFFECT,
            index: st.sub_index,
            gen: st.sub_gen,
          }
          for k = 0; k < nd.length(); k = k + 1 {
            let dep_id = nd[k]
            let dslot = self.signals[dep_id.index]
            if dslot.alive &&
              dslot.gen == dep_id.gen &&
              dslot.dep_mark != have_epoch {
              dslot.dep_mark = have_epoch
              self.add_eff_edge_unchecked(dslot, dep_id, eslot, sub_id)
            }
          }
        }
      }
    }
  }
}

///|
fn Runtime::has_active_subscriber_subs(
  self : Runtime,
  subs : Array[SubscriberId],
) -> Bool {
  let signals = self.signals
  let effects = self.effects
  for i = 0; i < subs.length(); i = i + 1 {
    let sub = subs[i]
    if sub.kind == SUBSCRIBER_KIND_COMPUTED {
      let cslot = signals[sub.index]
      if cslot.alive && !cslot.disposing && cslot.gen == sub.gen {
        return true
      }
    } else {
      let eslot = effects[sub.index]
      if eslot.alive && !eslot.disposing && eslot.gen == sub.gen {
        return true
      }
    }
  }
  false
}

///|
fn Runtime::notify_signal_slot(
  self : Runtime,
  idx : Int32,
  slot : SignalSlot,
) -> Unit {
  let subs = slot.subscribers
  let slen = subs.length()
  if slen == 0 {
    return
  }
  // Fast path outside batch & flush: direct dispatch for sync effects only or
  // linear sync computed chain with zero wave/BFS/copy overhead.
  if self.batch_depth == 0 && !self.flushing {
    if slen == 1 {
      let sub = subs[0]
      if sub.kind == SUBSCRIBER_KIND_EFFECT {
        let eslot = self.effects[sub.index]
        if !eslot.alive || eslot.disposing || eslot.gen != sub.gen {
          return
        }
        if eslot.scheduler is None && !eslot.running {
          self.tx_seq += 1
          slot.last_notify_seq = self.tx_seq
          let tlen = self.tracking_stack.length()
          let need_track_iso = tlen > 0 &&
            !(self.tracking_stack[tlen - 1] is Untracked)
          let slen_s = self.scope_stack.length()
          let need_scope_iso = slen_s > 0 &&
            self.scope_stack[slen_s - 1].scope is Some(_)
          if need_track_iso {
            self.tracking_stack.push(Untracked)
          }
          if need_scope_iso {
            self.push_scope_frame(None)
          }
          self.flushing = true
          match eslot.on_notify {
            Some(cb) => run_effect_guarded_active(sub.gen, eslot, cb)
            None => eslot.dirty = false
          }
          if self.pending_dirty_roots.length() > 0 {
            self.flush_isolated_loop()
          }
          self.flushing = false
          if need_scope_iso {
            self.pop_scope_frame()
          }
          if need_track_iso {
            ignore(self.tracking_stack.pop())
          }
          return
        }
      } else {
        let cslot = self.signals[sub.index]
        if !cslot.alive || cslot.disposing || cslot.gen != sub.gen {
          return
        }
        if cslot.scheduler is None && !cslot.evaluating {
          // Pre-scan to verify a pure acyclic linear sync computed chain
          // (optionally terminating in a single sync effect) and mark
          // downstream nodes `Check` so mid-eval `try_get()` sees exact
          // Kahn wave semantics (including indirect cycle detection).
          let chain_idx = self.chain_idx_buf
          let chain_gen = self.chain_gen_buf
          chain_idx.clear()
          chain_gen.clear()
          let cmark = self.next_wave_mark_epoch()
          let mut scan_idx = sub.index
          let mut scan_gen = sub.gen
          let mut tail_eff_idx : Int32 = -1
          let mut tail_eff_gen : Int32 = 0
          let mut pure_chain = true
          let signals = self.signals
          let effects = self.effects
          while true {
            let cs = signals[scan_idx]
            if !cs.alive ||
              cs.disposing ||
              cs.gen != scan_gen ||
              cs.evaluating ||
              cs.scheduler is Some(_) ||
              cs.wave_child_mark == cmark {
              pure_chain = false
              break
            }
            cs.wave_child_mark = cmark
            chain_idx.push(scan_idx)
            chain_gen.push(scan_gen)
            let nsubs = cs.subscribers
            let nlen = nsubs.length()
            if nlen == 0 {
              break
            }
            if nlen == 1 {
              let nsub = nsubs[0]
              if nsub.kind == SUBSCRIBER_KIND_COMPUTED {
                scan_idx = nsub.index
                scan_gen = nsub.gen
                continue
              } else {
                let es = effects[nsub.index]
                if es.alive &&
                  !es.disposing &&
                  es.gen == nsub.gen &&
                  es.scheduler is None &&
                  !es.running {
                  tail_eff_idx = nsub.index
                  tail_eff_gen = nsub.gen
                  break
                } else {
                  pure_chain = false
                  break
                }
              }
            }
            pure_chain = false
            break
          }
          if pure_chain {
            self.tx_seq += 1
            slot.last_notify_seq = self.tx_seq
            let clen = chain_idx.length()
            signals[chain_idx[0]].state = STATE_DIRTY
            for k = 1; k < clen; k = k + 1 {
              let s = signals[chain_idx[k]]
              if s.state == STATE_CLEAN {
                s.state = STATE_CHECK
              }
            }
            let tlen = self.tracking_stack.length()
            let need_track_iso = tlen > 0 &&
              !(self.tracking_stack[tlen - 1] is Untracked)
            let slen_s = self.scope_stack.length()
            let need_scope_iso = slen_s > 0 &&
              self.scope_stack[slen_s - 1].scope is Some(_)
            if need_track_iso {
              self.tracking_stack.push(Untracked)
            }
            if need_scope_iso {
              self.push_scope_frame(None)
            }
            self.flushing = true
            let mut propagated = true
            let mut k = 0
            while k < clen {
              let cidx = chain_idx[k]
              let cgen = chain_gen[k]
              let cs = signals[cidx]
              if !cs.alive || cs.disposing || cs.gen != cgen {
                propagated = false
                break
              }
              if cs.state == STATE_CLEAN {
                k += 1
                continue
              }
              let changed = if cs.state == STATE_DIRTY {
                self.eval_computed_raw(cidx, cgen)
              } else {
                false
              }
              if cs.alive && cs.gen == cgen {
                cs.state = STATE_CLEAN
              }
              if !changed || !cs.alive || cs.disposing || cs.gen != cgen {
                propagated = false
                break
              }
              if k + 1 < clen {
                let nidx = chain_idx[k + 1]
                let ns = signals[nidx]
                if ns.alive && ns.gen == chain_gen[k + 1] {
                  ns.state = STATE_DIRTY
                }
              }
              k += 1
            }
            for r = k; r < clen; r = r + 1 {
              let cidx = chain_idx[r]
              let cs = signals[cidx]
              if cs.alive && cs.gen == chain_gen[r] {
                cs.state = STATE_CLEAN
              }
            }
            chain_idx.clear()
            chain_gen.clear()
            if propagated && tail_eff_idx >= 0 {
              let es = effects[tail_eff_idx]
              if es.alive &&
                !es.disposing &&
                es.gen == tail_eff_gen &&
                !es.running {
                match es.on_notify {
                  Some(cb) => run_effect_guarded_active(tail_eff_gen, es, cb)
                  None => es.dirty = false
                }
              }
            }
            if self.pending_dirty_roots.length() > 0 {
              self.flush_isolated_loop()
            }
            self.flushing = false
            if need_scope_iso {
              self.pop_scope_frame()
            }
            if need_track_iso {
              ignore(self.tracking_stack.pop())
            }
            return
          } else {
            chain_idx.clear()
            chain_gen.clear()
          }
        }
      }
    } else if slot.comp_sub_count == 0 {
      // Multi-effect fast path (slen > 1): check if all active subscribers are
      // sync effects already in ascending `(owner_depth, creation_seq)` order,
      // copying raw indices into reusable `chain_idx_buf`/`chain_gen_buf`
      // (zero EffectId alloc).
      let eidxs = self.chain_idx_buf
      let egens = self.chain_gen_buf
      eidxs.clear()
      egens.clear()
      let effects = self.effects
      let mut all_ordered_sync = true
      let mut prev_depth : Int32 = -2147483648
      let mut prev_seq : Int32 = -2147483648
      for j = 0; j < slen; j = j + 1 {
        let sub = subs[j]
        let es = effects[sub.index]
        if !es.alive || es.disposing || es.gen != sub.gen {
          continue
        }
        if es.scheduler is Some(_) || es.running {
          all_ordered_sync = false
          break
        }
        let d = es.owner_depth
        let sq = es.creation_seq
        if d < prev_depth || (d == prev_depth && sq < prev_seq) {
          all_ordered_sync = false
          break
        }
        prev_depth = d
        prev_seq = sq
        eidxs.push(sub.index)
        egens.push(sub.gen)
      }
      if all_ordered_sync {
        let elen = eidxs.length()
        if elen == 0 {
          return
        }
        self.tx_seq += 1
        slot.last_notify_seq = self.tx_seq
        let tlen = self.tracking_stack.length()
        let need_track_iso = tlen > 0 &&
          !(self.tracking_stack[tlen - 1] is Untracked)
        let slen_s = self.scope_stack.length()
        let need_scope_iso = slen_s > 0 &&
          self.scope_stack[slen_s - 1].scope is Some(_)
        if need_track_iso {
          self.tracking_stack.push(Untracked)
        }
        if need_scope_iso {
          self.push_scope_frame(None)
        }
        self.flushing = true
        for k = 0; k < elen; k = k + 1 {
          let eidx = eidxs[k]
          let egen = egens[k]
          let es = effects[eidx]
          if es.alive && !es.disposing && es.gen == egen && !es.running {
            match es.on_notify {
              Some(cb) => run_effect_guarded_active(egen, es, cb)
              None => es.dirty = false
            }
          }
        }
        eidxs.clear()
        egens.clear()
        if self.pending_dirty_roots.length() > 0 {
          self.flush_isolated_loop()
        }
        self.flushing = false
        if need_scope_iso {
          self.pop_scope_frame()
        }
        if need_track_iso {
          ignore(self.tracking_stack.pop())
        }
        return
      }
      eidxs.clear()
      egens.clear()
    }
  }
  let has_active = if slen == 1 {
    let sub = subs[0]
    if sub.kind == SUBSCRIBER_KIND_EFFECT {
      let es = self.effects[sub.index]
      es.alive && !es.disposing && es.gen == sub.gen
    } else {
      let cs = self.signals[sub.index]
      cs.alive && !cs.disposing && cs.gen == sub.gen
    }
  } else {
    self.has_active_subscriber_subs(subs)
  }
  if !has_active {
    return
  }
  self.tx_seq += 1
  slot.last_notify_seq = self.tx_seq
  if !slot.dirty_queued {
    slot.dirty_queued = true
    self.pending_dirty_roots.push(idx)
  }
  if self.batch_depth > 0 || self.flushing {
    return
  }
  self.flush()
}

///|
fn Runtime::notify_signal_raw(self : Runtime, idx : Int32, gen : Int32) -> Unit {
  if idx < 0 || idx >= self.signals.length() {
    return
  }
  let slot = self.signals[idx]
  if !slot.alive || slot.gen != gen {
    return
  }
  if slot.subscribers.length() == 0 {
    return
  }
  self.notify_signal_slot(idx, slot)
}

///|
/// Notifies all live subscribers currently attached to `id` via glitch-free
/// topological propagation (deferred if inside a `batch` or active flush wave).
/// Safe no-op on stale or disposed signal handles.
pub fn Runtime::notify_signal(self : Runtime, id : SignalId) -> Unit {
  self.notify_signal_raw(id.index, id.gen)
}

///|
fn Runtime::add_edge_unchecked(
  self : Runtime,
  sig_slot : SignalSlot,
  sig_id : SignalId,
  comp_slot : SignalSlot,
  sub_id : SubscriberId,
) -> Unit {
  let sub_pos = sig_slot.subscribers.length()
  let dep_pos = comp_slot.deps.length()
  sig_slot.subscribers.push(sub_id)
  sig_slot.sub_dep_pos.push(dep_pos)
  sig_slot.comp_sub_count += 1
  comp_slot.deps.push(sig_id)
  comp_slot.dep_sub_pos.push(sub_pos)
  self.active_edges += 1
  self.created_edges += 1
}

///|
fn Runtime::add_eff_edge_unchecked(
  self : Runtime,
  sig_slot : SignalSlot,
  sig_id : SignalId,
  eff_slot : EffectSlot,
  sub_id : SubscriberId,
) -> Unit {
  let sub_pos = sig_slot.subscribers.length()
  let dep_pos = eff_slot.deps.length()
  sig_slot.subscribers.push(sub_id)
  sig_slot.sub_dep_pos.push(dep_pos)
  eff_slot.deps.push(sig_id)
  eff_slot.dep_sub_pos.push(sub_pos)
  self.active_edges += 1
  self.created_edges += 1
}

///|
/// Single-writer edge insertion maintaining bidirectional adjacency symmetry
/// and O(1) diagnostic edge counting. Returns `true` if a new edge was added.
fn Runtime::add_edge(
  self : Runtime,
  sig_id : SignalId,
  sub_id : SubscriberId,
) -> Bool {
  if !self.is_signal_alive(sig_id) {
    return false
  }
  let sig_slot = self.signals[sig_id.index]
  if sub_id.kind == SUBSCRIBER_KIND_COMPUTED {
    let comp_id : SignalId = { index: sub_id.index, gen: sub_id.gen, }
    if comp_id == sig_id || !self.is_signal_alive(comp_id) {
      return false
    }
    let comp_slot = self.signals[comp_id.index]
    let deps = comp_slot.deps
    for i = 0; i < deps.length(); i = i + 1 {
      let d = deps[i]
      if d.index == sig_id.index && d.gen == sig_id.gen {
        return false
      }
    }
    self.add_edge_unchecked(sig_slot, sig_id, comp_slot, sub_id)
    true
  } else {
    let eff_id : EffectId = { index: sub_id.index, gen: sub_id.gen, }
    if !self.is_effect_alive(eff_id) {
      return false
    }
    let eff_slot = self.effects[eff_id.index]
    let deps = eff_slot.deps
    for i = 0; i < deps.length(); i = i + 1 {
      let d = deps[i]
      if d.index == sig_id.index && d.gen == sig_id.gen {
        return false
      }
    }
    self.add_eff_edge_unchecked(sig_slot, sig_id, eff_slot, sub_id)
    true
  }
}

///|
/// Runs the initial evaluation for a newly allocated `Computed` signal slot
/// inside a dedicated child evaluation scope and dependency tracking frame.
fn[T] Runtime::eval_computed_initial_plain(
  self : Runtime,
  id : SignalId,
  getter : () -> T,
) -> T {
  let sub_id = SubscriberId::from_computed(id)
  let slot = self.signals[id.index]
  let owner = slot.owner
  let eval_scope = self.alloc_eval_scope(sub_id, owner)
  slot.eval_scope = Some(eval_scope)
  slot.evaluating = true
  slot.in_eval_stack += 1
  slot.last_eval_seq = self.tx_seq
  self.eval_stack.push(id)
  self.push_scope_frame(Some(eval_scope))
  let st = self.push_fast_track(
    SUBSCRIBER_KIND_COMPUTED,
    id.index,
    id.gen,
    slot.deps,
  )
  let result = getter()
  self.pop_and_finish_fast_track(st, true)
  self.pop_scope_frame()
  ignore(self.eval_stack.pop())
  if self.is_signal_alive(id) {
    self.signals[id.index].evaluating = false
    self.signals[id.index].in_eval_stack -= 1
  }
  result
}

///|
fn[T] Runtime::eval_computed_initial(
  self : Runtime,
  id : SignalId,
  getter : (TrackContext) -> T,
) -> T {
  let sub_id = SubscriberId::from_computed(id)
  let slot = self.signals[id.index]
  let owner = slot.owner
  let eval_scope = self.alloc_eval_scope(sub_id, owner)
  slot.eval_scope = Some(eval_scope)
  slot.evaluating = true
  slot.in_eval_stack += 1
  slot.last_eval_seq = self.tx_seq
  self.eval_stack.push(id)
  self.push_scope_frame(Some(eval_scope))
  let st = self.push_fast_track(
    SUBSCRIBER_KIND_COMPUTED,
    id.index,
    id.gen,
    slot.deps,
  )
  let result = getter({ rt: self, eval_scope, })
  self.pop_and_finish_fast_track(st, true)
  self.pop_scope_frame()
  ignore(self.eval_stack.pop())
  if self.is_signal_alive(id) {
    self.signals[id.index].evaluating = false
    self.signals[id.index].in_eval_stack -= 1
  }
  result
}

///|
fn Runtime::eval_computed_raw(self : Runtime, idx : Int32, gen : Int32) -> Bool {
  if idx < 0 || idx >= self.signals.length() {
    return false
  }
  let slot = self.signals[idx]
  if !slot.alive || slot.disposing || slot.gen != gen || slot.evaluating {
    return false
  }
  slot.evaluating = true
  slot.in_eval_stack += 1
  let mut reused_scope : ScopeId? = None
  match slot.eval_scope {
    Some(sid) =>
      if self.is_scope_active(sid) {
        if self.scopes[sid.index].is_empty() {
          reused_scope = Some(sid)
        } else {
          slot.eval_scope = None
          self.dispose_scope(sid)
        }
      } else {
        slot.eval_scope = None
        self.dispose_scope(sid)
      }
    None => ()
  }
  if !slot.alive || slot.disposing || slot.gen != gen {
    if slot.alive && slot.gen == gen {
      slot.evaluating = false
      slot.in_eval_stack -= 1
    }
    return false
  }
  if slot.scheduler is Some(_) {
    slot.state = STATE_CLEAN
    slot.pending_rerun = false
  }
  let eval_fn = match slot.eval_fn {
    Some(f) => f
    None => {
      slot.evaluating = false
      slot.in_eval_stack -= 1
      return false
    }
  }
  let new_eval_scope = match reused_scope {
    Some(sid) => sid
    None => {
      let sub_id : SubscriberId = {
        kind: SUBSCRIBER_KIND_COMPUTED,
        index: idx,
        gen,
      }
      let sid = self.alloc_eval_scope(sub_id, slot.owner)
      slot.eval_scope = Some(sid)
      sid
    }
  }
  slot.last_eval_seq = self.tx_seq
  self.push_scope_frame(Some(new_eval_scope))
  let st = self.push_fast_track(SUBSCRIBER_KIND_COMPUTED, idx, gen, slot.deps)
  let result = eval_fn()
  self.pop_and_finish_fast_track(st, true)
  self.pop_scope_frame()
  if slot.alive && slot.gen == gen {
    slot.evaluating = false
    slot.in_eval_stack -= 1
  }
  result
}

///|
fn Runtime::eval_computed(self : Runtime, id : SignalId) -> Bool {
  self.eval_computed_raw(id.index, id.gen)
}

///|
/// Enqueues a custom-scheduled `Computed` if it is not already queued under
/// its scheduler's current epoch.
fn Runtime::enqueue_scheduled(self : Runtime, id : SignalId) -> Unit {
  if !self.is_signal_active(id) {
    return
  }
  let slot = self.signals[id.index]
  match slot.scheduler {
    Some(sched) =>
      if !slot.is_currently_scheduled() {
        slot.scheduled = true
        slot.scheduled_epoch = sched.epoch()
        self.active_scheduled_queue.push(id)
      }
    None => ()
  }
}

///|
/// Releases recorded wave children for a completed or mid-wave-disposed
/// synchronous `Computed`, balancing Mark-phase `dirty_in_degree` 1-to-1.
fn Runtime::release_one_wave_child(
  self : Runtime,
  child_id : SignalId,
  changed : Bool,
) -> Unit {
  if !self.is_signal_active(child_id) {
    return
  }
  let child = self.signals[child_id.index]
  match child.scheduler {
    Some(_) =>
      if changed {
        child.state = STATE_DIRTY
        self.enqueue_scheduled(child_id)
      }
    None =>
      if child.in_wave && !child.wave_done {
        if changed {
          child.state = STATE_DIRTY
        }
        child.dirty_in_degree -= 1
        if child.dirty_in_degree <= 0 {
          self.active_ready_queue.push(child_id)
        }
      }
  }
}

///|
fn Runtime::release_wave_children(
  self : Runtime,
  children : Array[SignalId],
  changed : Bool,
) -> Unit {
  for i = 0; i < children.length(); i = i + 1 {
    self.release_one_wave_child(children[i], changed)
  }
}

///|
fn Runtime::pull_computed_deps(self : Runtime, id : SignalId) -> SignalId? {
  let deps_snapshot = self.signals[id.index].deps.copy()
  let mut blocked_by_cycle : SignalId? = None
  self.signals[id.index].in_eval_stack += 1
  self.eval_stack.push(id)
  defer {
    ignore(self.eval_stack.pop())
    if self.is_signal_alive(id) {
      self.signals[id.index].in_eval_stack -= 1
    }
  }
  for i = 0; i < deps_snapshot.length(); i = i + 1 {
    if !self.is_signal_alive(id) || self.signals[id.index].state != STATE_CHECK {
      break
    }
    let dep_id = deps_snapshot[i]
    if self.is_signal_alive(dep_id) {
      let dslot = self.signals[dep_id.index]
      if dslot.kind == KIND_COMPUTED && dslot.scheduler is None {
        if dslot.in_eval_stack > 0 {
          if blocked_by_cycle is None {
            blocked_by_cycle = Some(dep_id)
          }
        } else if dslot.state != STATE_CLEAN {
          self.ensure_computed_fresh(dep_id) catch {
            CoreError::CyclicDependency(cyc_id) =>
              if blocked_by_cycle is None {
                blocked_by_cycle = Some(cyc_id)
              }
          }
        }
      }
    }
  }
  blocked_by_cycle
}

///|
/// On-demand pull ensuring a synchronous `Computed` signal is up to date when
/// dynamically read mid-wave, while detecting direct and indirect cycles.
fn Runtime::ensure_computed_fresh(
  self : Runtime,
  id : SignalId,
) -> Unit raise CoreError {
  if !self.is_signal_active(id) {
    return
  }
  let slot = self.signals[id.index]
  if slot.kind != KIND_COMPUTED ||
    slot.scheduler is Some(_) ||
    slot.state == STATE_CLEAN {
    return
  }
  if slot.in_eval_stack > 0 {
    raise CoreError::CyclicDependency(id)
  }
  self.with_isolated_context(fn() raise CoreError {
    if slot.state == STATE_CHECK {
      let blocked_by_cycle = self.pull_computed_deps(id)
      if !self.is_signal_alive(id) {
        return
      }
      if self.signals[id.index].state == STATE_CHECK {
        match blocked_by_cycle {
          Some(cyc_id) => raise CoreError::CyclicDependency(cyc_id)
          None => ()
        }
      }
    }
    self.process_wave_computed(id)
  })
}

///|
/// Processes one synchronous `Computed` node in the current topological wave:
/// evaluates if `Dirty` (or skips on early cutoff if still `Check`), marks
/// `Clean` and `wave_done`, and propagates change/in-degree decrements to its
/// wave children and attached effects.
fn Runtime::process_wave_computed(self : Runtime, id : SignalId) -> Unit {
  if !self.is_signal_active(id) {
    return
  }
  let slot = self.signals[id.index]
  if slot.wave_done || slot.evaluating {
    return
  }
  let changed = if slot.state == STATE_DIRTY {
    self.eval_computed_raw(id.index, id.gen)
  } else {
    false
  }
  if !self.is_signal_active(id) {
    // Disposed during eval_computed: dispose_signal already released wave_children.
    return
  }
  slot.state = STATE_CLEAN
  slot.wave_done = true
  // Propagate to recorded wave children (1-to-1 with Mark phase in-degree increments).
  let wlen = slot.wave_children.length()
  if wlen == 1 {
    let child_id = slot.wave_children[0]
    slot.wave_children.clear()
    self.release_one_wave_child(child_id, changed)
  } else if wlen > 1 {
    let children = slot.wave_children.copy()
    slot.wave_children.clear()
    self.release_wave_children(children, changed)
  }
  if changed && self.is_signal_active(id) {
    let subs = self.signals[id.index].subscribers
    if subs.length() > slot.comp_sub_count {
      for i = 0; i < subs.length(); i = i + 1 {
        let sub = subs[i]
        if sub.kind == SUBSCRIBER_KIND_EFFECT {
          let eslot = self.effects[sub.index]
          if eslot.alive && !eslot.disposing && eslot.gen == sub.gen {
            eslot.dirty = true
            if !eslot.in_wave {
              eslot.in_wave = true
              self.active_wave_effects.push(sub.index)
              self.active_wave_effect_gens.push(sub.gen)
            }
          }
        }
      }
    }
  }
}

///|
/// Executes a scheduled `Computed` when its custom `Scheduler` flushes.
/// Safely skips if disposed or already clean; guards against same-node
/// re-entry (even from an unguarded external `Scheduler`) by recording
/// `pending_rerun` and converging sequentially once the outer frame exits.
fn Runtime::run_scheduled_computed(self : Runtime, id : SignalId) -> Unit {
  self.with_isolated_context(fn() {
    if !self.is_signal_active(id) {
      return
    }
    let slot = self.signals[id.index]
    slot.scheduled = false
    if slot.evaluating {
      if slot.state != STATE_CLEAN {
        slot.pending_rerun = true
      }
      return
    }
    if slot.state == STATE_CLEAN {
      return
    }
    let mut any_changed = false
    let mut iters : Int32 = 0
    while self.is_signal_active(id) {
      let cur = self.signals[id.index]
      if iters == 0 {
        if cur.state == STATE_CLEAN {
          break
        }
      } else if !cur.pending_rerun {
        break
      }
      iters += 1
      if iters > MAX_FLUSH_WAVES {
        cur.state = STATE_CLEAN
        cur.pending_rerun = false
        abort("Computed exceeded maximum re-entrant evaluation limit")
      }
      cur.state = STATE_CLEAN
      cur.pending_rerun = false
      let changed = self.eval_computed(id)
      if changed {
        any_changed = true
      }
    }
    if any_changed &&
      self.is_signal_active(id) &&
      self.signals[id.index].subscribers.length() > 0 {
      self.notify_signal(id)
    }
  })
}

///|
/// Executes an effect callback under single-frame re-entry protection on an
/// already-resolved `EffectSlot`, hoisting slot lookup and eliminating
/// redundant liveness checks and `EffectId` allocations on the non-reentrant
/// common path.
fn run_effect_guarded_active(
  gen : Int32,
  slot : EffectSlot,
  cb : () -> Unit,
) -> Unit {
  if slot.running {
    slot.dirty = false
    slot.pending_rerun = true
    return
  }
  slot.running = true
  slot.dirty = false
  slot.pending_rerun = false
  cb()
  if !slot.alive || slot.gen != gen {
    return
  }
  if slot.pending_rerun && !slot.disposing {
    let mut iters : Int32 = 1
    while slot.alive && !slot.disposing && slot.gen == gen && slot.pending_rerun {
      iters += 1
      if iters > MAX_FLUSH_WAVES {
        slot.dirty = false
        slot.pending_rerun = false
        slot.running = false
        abort("Effect exceeded maximum re-entrant execution limit")
      }
      slot.dirty = false
      slot.pending_rerun = false
      cb()
    }
    if !slot.alive || slot.gen != gen {
      return
    }
  }
  slot.running = false
  slot.pending_rerun = false
}

///|
fn run_effect_guarded_slot(
  gen : Int32,
  slot : EffectSlot,
  cb : () -> Unit,
) -> Unit {
  if !slot.alive || slot.disposing || slot.gen != gen {
    return
  }
  run_effect_guarded_active(gen, slot, cb)
}

///|
/// Executes an effect callback under single-frame re-entry protection so no
/// `Effect` can concurrently/nestedly enter two active execution frames or
/// overwrite its single-owner `eval_scope`.
fn Runtime::run_effect_guarded(
  self : Runtime,
  id : EffectId,
  cb : () -> Unit,
) -> Unit {
  let idx = id.index
  if idx < 0 || idx >= self.effects.length() {
    return
  }
  run_effect_guarded_slot(id.gen, self.effects[idx], cb)
}

///|
/// Executes a custom-scheduled `Effect` when its `Scheduler` flushes.
/// Safely skips if disposed or already clean; guards against same-node
/// re-entry (even from an unguarded external `Scheduler`) by recording
/// `pending_rerun` and converging sequentially once the outer frame exits.
fn Runtime::run_scheduled_effect(self : Runtime, id : EffectId) -> Unit {
  self.with_isolated_context(fn() {
    let idx = id.index
    if idx < 0 || idx >= self.effects.length() {
      return
    }
    let slot = self.effects[idx]
    let gen = id.gen
    if !slot.alive || slot.disposing || slot.gen != gen {
      return
    }
    slot.scheduled = false
    if slot.running {
      if slot.dirty {
        slot.pending_rerun = true
      }
      return
    }
    if !slot.dirty {
      return
    }
    let mut iters : Int32 = 0
    while slot.alive && !slot.disposing && slot.gen == gen {
      if iters == 0 {
        if !slot.dirty {
          break
        }
      } else if !slot.pending_rerun {
        break
      }
      iters += 1
      if iters > MAX_FLUSH_WAVES {
        slot.dirty = false
        slot.pending_rerun = false
        abort("Effect exceeded maximum re-entrant execution limit")
      }
      slot.dirty = false
      slot.pending_rerun = false
      match slot.on_notify {
        Some(cb) => run_effect_guarded_slot(gen, slot, cb)
        None => break
      }
    }
  })
}

///|
fn Runtime::sort_wave_effects(
  self : Runtime,
  idxs : Array[Int32],
  gens : Array[Int32],
  len : Int32,
) -> Unit {
  let effects = self.effects
  if len <= 32 {
    for i = 1; i < len; i = i + 1 {
      let key_idx = idxs[i]
      let key_gen = gens[i]
      let key_slot = effects[key_idx]
      let key_depth = key_slot.owner_depth
      let key_seq = key_slot.creation_seq
      let mut j = i - 1
      while j >= 0 {
        let j_idx = idxs[j]
        let j_slot = effects[j_idx]
        let jd = j_slot.owner_depth
        if jd > key_depth || (jd == key_depth && j_slot.creation_seq > key_seq) {
          idxs[j + 1] = j_idx
          gens[j + 1] = gens[j]
          j -= 1
        } else {
          break
        }
      }
      idxs[j + 1] = key_idx
      gens[j + 1] = key_gen
    }
    return
  }
  // Zero-alloc iterative heapsort for large out-of-order waves (O(N log N) worst case).
  let mut start = (len - 2) / 2
  while start >= 0 {
    let mut root = start
    while true {
      let left = root * 2 + 1
      if left >= len {
        break
      }
      let mut swap_pos = root
      let mut swap_slot = effects[idxs[swap_pos]]
      let left_slot = effects[idxs[left]]
      if left_slot.owner_depth > swap_slot.owner_depth ||
        (
          left_slot.owner_depth == swap_slot.owner_depth &&
          left_slot.creation_seq > swap_slot.creation_seq
        ) {
        swap_pos = left
        swap_slot = left_slot
      }
      let right = left + 1
      if right < len {
        let right_slot = effects[idxs[right]]
        if right_slot.owner_depth > swap_slot.owner_depth ||
          (
            right_slot.owner_depth == swap_slot.owner_depth &&
            right_slot.creation_seq > swap_slot.creation_seq
          ) {
          swap_pos = right
        }
      }
      if swap_pos == root {
        break
      }
      let tmp_i = idxs[root]
      let tmp_g = gens[root]
      idxs[root] = idxs[swap_pos]
      gens[root] = gens[swap_pos]
      idxs[swap_pos] = tmp_i
      gens[swap_pos] = tmp_g
      root = swap_pos
    }
    start -= 1
  }
  let mut end = len - 1
  while end > 0 {
    let tmp_i = idxs[end]
    let tmp_g = gens[end]
    idxs[end] = idxs[0]
    gens[end] = gens[0]
    idxs[0] = tmp_i
    gens[0] = tmp_g
    let mut root = 0
    while true {
      let left = root * 2 + 1
      if left >= end {
        break
      }
      let mut swap_pos = root
      let mut swap_slot = effects[idxs[swap_pos]]
      let left_slot = effects[idxs[left]]
      if left_slot.owner_depth > swap_slot.owner_depth ||
        (
          left_slot.owner_depth == swap_slot.owner_depth &&
          left_slot.creation_seq > swap_slot.creation_seq
        ) {
        swap_pos = left
        swap_slot = left_slot
      }
      let right = left + 1
      if right < end {
        let right_slot = effects[idxs[right]]
        if right_slot.owner_depth > swap_slot.owner_depth ||
          (
            right_slot.owner_depth == swap_slot.owner_depth &&
            right_slot.creation_seq > swap_slot.creation_seq
          ) {
          swap_pos = right
        }
      }
      if swap_pos == root {
        break
      }
      let ti = idxs[root]
      let tg = gens[root]
      idxs[root] = idxs[swap_pos]
      gens[root] = gens[swap_pos]
      idxs[swap_pos] = ti
      gens[swap_pos] = tg
      root = swap_pos
    }
    end -= 1
  }
}

///|
/// Three-phase glitch-free propagation flush:
/// 1. Mark reachable wave subgraph, compute `dirty_in_degree`, stop at
///    custom-scheduled computeds.
/// 2. Kahn topological evaluation with on-demand pull and early cutoff.
/// 3. Schedule custom-scheduled computeds and flush dirty effects ordered by
///    `(owner_scope_depth ASC, creation_seq ASC)`.
fn Runtime::flush(self : Runtime) -> Unit {
  if self.flushing {
    return
  }
  let tlen = self.tracking_stack.length()
  let need_track_iso = tlen > 0 && !(self.tracking_stack[tlen - 1] is Untracked)
  let slen = self.scope_stack.length()
  let need_scope_iso = slen > 0 && self.scope_stack[slen - 1].scope is Some(_)
  if need_track_iso {
    self.tracking_stack.push(Untracked)
  }
  if need_scope_iso {
    self.push_scope_frame(None)
  }
  self.flushing = true
  self.flush_isolated_loop()
  self.flushing = false
  if need_scope_iso {
    self.pop_scope_frame()
  }
  if need_track_iso {
    ignore(self.tracking_stack.pop())
  }
}

///|
fn Runtime::flush_isolated_loop(self : Runtime) -> Unit {
  let mut waves : Int32 = 0
  let signals = self.signals
  let effects = self.effects
  let wave_computeds = self.wave_computeds
  let mark_queue = self.mark_queue
  while self.pending_dirty_roots.length() > 0 {
    waves += 1
    if waves > MAX_FLUSH_WAVES {
      let pending = self.pending_dirty_roots
      for k = 0; k < pending.length(); k = k + 1 {
        let ridx = pending[k]
        if ridx >= 0 && ridx < signals.length() {
          signals[ridx].dirty_queued = false
        }
      }
      pending.clear()
      self.flushing = false
      abort("Runtime::flush exceeded maximum propagation wave limit")
    }

    // O(1) ping-pong swap between pending_dirty_roots and wave_roots.
    let roots = self.pending_dirty_roots
    self.pending_dirty_roots = self.wave_roots
    self.wave_roots = roots
    if self.pending_dirty_roots.length() > 0 {
      self.pending_dirty_roots.clear()
    }

    let wave_eff_idxs = self.active_wave_effects
    let wave_eff_gens = self.active_wave_effect_gens
    if wave_eff_idxs.length() > 0 {
      wave_eff_idxs.clear()
      wave_eff_gens.clear()
    }
    let mut eff_need_sort = false
    let mut prev_depth : Int32 = -2147483648
    let mut prev_seq : Int32 = -2147483648

    // Phase 1: Mark direct subscribers of dirty roots.
    let rlen = roots.length()
    for i = 0; i < rlen; i = i + 1 {
      let ridx = roots[i]
      let root_slot = signals[ridx]
      if !root_slot.dirty_queued {
        continue
      }
      root_slot.dirty_queued = false
      if !root_slot.alive {
        continue
      }
      let root_seq = root_slot.last_notify_seq
      let subs = root_slot.subscribers
      let slen = subs.length()
      if root_slot.comp_sub_count == 0 && slen == 1 {
        let sub = subs[0]
        let eidx = sub.index
        let eslot = effects[eidx]
        if eslot.alive && !eslot.disposing && eslot.gen == sub.gen {
          if root_seq > eslot.last_eval_seq {
            eslot.dirty = true
            if !eslot.in_wave {
              eslot.in_wave = true
              let d = eslot.owner_depth
              let sq = eslot.creation_seq
              if d < prev_depth || (d == prev_depth && sq < prev_seq) {
                eff_need_sort = true
              }
              prev_depth = d
              prev_seq = sq
              wave_eff_idxs.push(eidx)
              wave_eff_gens.push(sub.gen)
            }
          }
        }
      } else {
        for j = 0; j < slen; j = j + 1 {
          let sub = subs[j]
          if sub.kind == SUBSCRIBER_KIND_COMPUTED {
            let cslot = signals[sub.index]
            if !cslot.alive || cslot.disposing || cslot.gen != sub.gen {
              continue
            }
            if root_seq <= cslot.last_eval_seq {
              continue
            }
            let cid : SignalId = { index: sub.index, gen: sub.gen, }
            cslot.state = STATE_DIRTY
            match cslot.scheduler {
              Some(_) => self.enqueue_scheduled(cid)
              None =>
                if !cslot.in_wave {
                  cslot.in_wave = true
                  cslot.wave_done = false
                  cslot.dirty_in_degree = 0
                  cslot.wave_children.clear()
                  wave_computeds.push(cid)
                  mark_queue.push(cid)
                }
            }
          } else {
            let eidx = sub.index
            let eslot = effects[eidx]
            if eslot.alive && !eslot.disposing && eslot.gen == sub.gen {
              if root_seq <= eslot.last_eval_seq {
                continue
              }
              eslot.dirty = true
              if !eslot.in_wave {
                eslot.in_wave = true
                let d = eslot.owner_depth
                let sq = eslot.creation_seq
                if d < prev_depth || (d == prev_depth && sq < prev_seq) {
                  eff_need_sort = true
                }
                prev_depth = d
                prev_seq = sq
                wave_eff_idxs.push(eidx)
                wave_eff_gens.push(sub.gen)
              }
            }
          }
        }
      }
    }
    roots.clear()

    // Phase 1b & Phase 2: only needed if any synchronous computeds are in wave.
    if mark_queue.length() > 0 {
      let pre_phase2_eff_len = wave_eff_idxs.length()
      let mut mark_head = 0
      while mark_head < mark_queue.length() {
        let uid = mark_queue[mark_head]
        mark_head += 1
        let uslot = signals[uid.index]
        if uslot.comp_sub_count == 0 {
          continue
        }
        let subs = uslot.subscribers
        let wmark = self.next_wave_mark_epoch()
        for j = 0; j < subs.length(); j = j + 1 {
          let sub = subs[j]
          if sub.kind == SUBSCRIBER_KIND_COMPUTED {
            let vslot = signals[sub.index]
            if !vslot.alive || vslot.disposing || vslot.gen != sub.gen {
              continue
            }
            let vid : SignalId = { index: sub.index, gen: sub.gen, }
            if vslot.wave_child_mark != wmark {
              vslot.wave_child_mark = wmark
              uslot.wave_children.push(vid)
            }
            match vslot.scheduler {
              Some(_) => ()
              None =>
                if !vslot.in_wave {
                  vslot.in_wave = true
                  vslot.wave_done = false
                  vslot.dirty_in_degree = 1
                  vslot.wave_children.clear()
                  if vslot.state == STATE_CLEAN {
                    vslot.state = STATE_CHECK
                  }
                  wave_computeds.push(vid)
                  mark_queue.push(vid)
                } else {
                  vslot.dirty_in_degree += 1
                }
            }
          }
        }
      }

      // Phase 2: Kahn topological evaluation wave.
      for i = 0; i < wave_computeds.length(); i = i + 1 {
        let cid = wave_computeds[i]
        let cslot = signals[cid.index]
        if cslot.alive &&
          !cslot.disposing &&
          cslot.gen == cid.gen &&
          cslot.dirty_in_degree == 0 {
          self.active_ready_queue.push(cid)
        }
      }
      let mut ready_head = 0
      while ready_head < self.active_ready_queue.length() {
        let cid = self.active_ready_queue[ready_head]
        ready_head += 1
        self.process_wave_computed(cid)
      }

      // Reset all transient wave flags before invoking custom schedulers or effects.
      for i = 0; i < wave_computeds.length(); i = i + 1 {
        let cid = wave_computeds[i]
        let s = signals[cid.index]
        if s.alive && s.gen == cid.gen {
          s.in_wave = false
          s.wave_done = false
          s.dirty_in_degree = 0
          s.wave_children.clear()
          s.state = STATE_CLEAN
        }
      }
      wave_computeds.clear()
      mark_queue.clear()
      self.active_ready_queue.clear()

      let post_phase2_eff_len = self.active_wave_effects.length()
      if post_phase2_eff_len > pre_phase2_eff_len && !eff_need_sort {
        let cur_idxs = self.active_wave_effects
        let cur_gens = self.active_wave_effect_gens
        for i = pre_phase2_eff_len; i < post_phase2_eff_len; i = i + 1 {
          let eidx = cur_idxs[i]
          let eslot = effects[eidx]
          if eslot.alive &&
            !eslot.disposing &&
            eslot.gen == cur_gens[i] &&
            eslot.dirty {
            let d = eslot.owner_depth
            let sq = eslot.creation_seq
            if d < prev_depth || (d == prev_depth && sq < prev_seq) {
              eff_need_sort = true
              break
            }
            prev_depth = d
            prev_seq = sq
          }
        }
      }
    }

    // Phase 2b: Dispatch custom-scheduled computeds.
    if self.active_scheduled_queue.length() > 0 {
      let to_schedule = self.active_scheduled_queue.copy()
      self.active_scheduled_queue.clear()
      for i = 0; i < to_schedule.length(); i = i + 1 {
        let cid = to_schedule[i]
        if !self.is_signal_active(cid) {
          continue
        }
        match signals[cid.index].scheduler {
          Some(sched) =>
            sched.schedule(fn() { self.run_scheduled_computed(cid) })
          None => ()
        }
      }
    }

    // Phase 3: Flush dirty effects ordered by `(scope_depth ASC, creation_seq ASC)`.
    let cur_eff_idxs = self.active_wave_effects
    let cur_eff_gens = self.active_wave_effect_gens
    let wave_eff_len = cur_eff_idxs.length()
    if wave_eff_len == 1 {
      let eidx = cur_eff_idxs[0]
      let egen = cur_eff_gens[0]
      cur_eff_idxs.clear()
      cur_eff_gens.clear()
      let slot = effects[eidx]
      if slot.gen == egen {
        slot.in_wave = false
        if slot.alive && !slot.disposing && slot.dirty {
          match slot.scheduler {
            Some(sched) =>
              if !slot.is_currently_scheduled() {
                slot.scheduled = true
                slot.scheduled_epoch = sched.epoch()
                let eid : EffectId = { index: eidx, gen: egen, }
                sched.schedule(fn() { self.run_scheduled_effect(eid) })
              }
            None =>
              match slot.on_notify {
                Some(cb) => run_effect_guarded_active(egen, slot, cb)
                None => slot.dirty = false
              }
          }
        }
      }
    } else if wave_eff_len > 1 {
      // O(1) swap active_wave_effects <-> dirty_effects_buf so no copy is
      // needed and self.active_wave_effects is clean before callbacks run.
      let run_idxs = cur_eff_idxs
      let run_gens = cur_eff_gens
      self.active_wave_effects = self.dirty_effects_buf
      self.active_wave_effect_gens = self.dirty_effect_gens_buf
      self.dirty_effects_buf = run_idxs
      self.dirty_effect_gens_buf = run_gens
      if self.active_wave_effects.length() > 0 {
        self.active_wave_effects.clear()
        self.active_wave_effect_gens.clear()
      }
      if eff_need_sort {
        self.sort_wave_effects(run_idxs, run_gens, wave_eff_len)
      }
      for i = 0; i < wave_eff_len; i = i + 1 {
        let eidx = run_idxs[i]
        let egen = run_gens[i]
        let slot = effects[eidx]
        if slot.gen != egen {
          continue
        }
        slot.in_wave = false
        if !slot.alive || slot.disposing || !slot.dirty {
          continue
        }
        match slot.scheduler {
          Some(sched) =>
            if !slot.is_currently_scheduled() {
              slot.scheduled = true
              slot.scheduled_epoch = sched.epoch()
              let eid : EffectId = { index: eidx, gen: egen, }
              sched.schedule(fn() { self.run_scheduled_effect(eid) })
            }
          None =>
            match slot.on_notify {
              Some(cb) => run_effect_guarded_active(egen, slot, cb)
              None => slot.dirty = false
            }
        }
      }
      run_idxs.clear()
      run_gens.clear()
    }
  }
}

///|
/// Allocates a new `EffectSlot` attached to the currently active owner scope
/// (unless detached/paused).
fn Runtime::alloc_effect(
  self : Runtime,
  scheduler : &Scheduler?,
  on_notify : (() -> Unit)?,
) -> EffectId {
  let owner = self.active_owner_scope()
  let owner_depth = match owner {
    Some(scope_id) => self.scopes[scope_id.index].depth
    None => -1
  }
  self.next_effect_seq += 1
  let seq = self.next_effect_seq
  let eval_seq = self.tx_seq
  let id : EffectId = match self.free_effects.pop() {
    Some(idx) => {
      let slot = self.effects[idx]
      slot.alive = true
      slot.owner = owner
      slot.owner_pos = -1
      slot.owner_depth = owner_depth
      slot.disposing = false
      slot.deps.clear()
      slot.dep_sub_pos.clear()
      slot.eval_scope = None
      slot.on_notify = on_notify
      slot.scheduler = scheduler
      slot.dirty = false
      slot.in_wave = false
      slot.scheduled = false
      slot.scheduled_epoch = 0
      slot.creation_seq = seq
      slot.pending_dispose = false
      slot.last_eval_seq = eval_seq
      slot.running = false
      slot.pending_rerun = false
      { index: idx, gen: slot.gen, }
    }
    None => {
      let idx = self.effects.length()
      let gen = 1
      self.effects.push({
        alive: true,
        gen,
        owner,
        owner_pos: -1,
        owner_depth,
        disposing: false,
        deps: [],
        dep_sub_pos: [],
        eval_scope: None,
        on_notify,
        scheduler,
        dirty: false,
        in_wave: false,
        scheduled: false,
        scheduled_epoch: 0,
        creation_seq: seq,
        pending_dispose: false,
        last_eval_seq: eval_seq,
        running: false,
        pending_rerun: false,
      })
      { index: idx, gen, }
    }
  }
  self.active_effects += 1
  self.created_effects += 1
  match owner {
    Some(scope_id) =>
      self.effects[id.index].owner_pos = self.scopes[scope_id.index].push_owned_effect(
        id,
      )
    None => ()
  }
  id
}

///|
fn Runtime::run_tracked_autorun(
  self : Runtime,
  id : EffectId,
  body : () -> Unit,
) -> Unit {
  let idx = id.index
  if idx < 0 || idx >= self.effects.length() {
    return
  }
  let slot = self.effects[idx]
  if !slot.alive || slot.disposing || slot.gen != id.gen {
    return
  }
  let mut reused_scope : ScopeId? = None
  match slot.eval_scope {
    Some(sid) =>
      if self.is_scope_active(sid) {
        if self.scopes[sid.index].is_empty() {
          reused_scope = Some(sid)
        } else {
          slot.eval_scope = None
          self.dispose_scope(sid)
        }
      } else {
        slot.eval_scope = None
        self.dispose_scope(sid)
      }
    None => ()
  }
  if !slot.alive || slot.disposing || slot.gen != id.gen {
    return
  }
  slot.dirty = false
  slot.pending_rerun = false
  let new_eval_scope = match reused_scope {
    Some(sid) => sid
    None => {
      let sub_id = SubscriberId::from_effect(id)
      let sid = self.alloc_eval_scope(sub_id, slot.owner)
      slot.eval_scope = Some(sid)
      sid
    }
  }
  slot.last_eval_seq = self.tx_seq
  self.push_scope_frame(Some(new_eval_scope))
  let st = self.push_fast_track(SUBSCRIBER_KIND_EFFECT, idx, id.gen, slot.deps)
  body()
  let do_commit = slot.alive && slot.gen == id.gen && !slot.pending_dispose
  self.pop_and_finish_fast_track(st, do_commit)
  self.pop_scope_frame()
}

///|
/// Executes one tracked run of an auto-tracking effect (`autorun` or `once`),
/// reusing an empty `eval_scope` when possible and using zero-alloc fast-path
/// dependency tracking.
fn Runtime::run_tracked_effect(
  self : Runtime,
  id : EffectId,
  body : (TrackContext) -> Bool,
) -> Unit {
  if !self.is_effect_active(id) {
    return
  }
  let slot = self.effects[id.index]
  let mut reused_scope : ScopeId? = None
  match slot.eval_scope {
    Some(sid) =>
      if self.is_scope_active(sid) {
        if self.scopes[sid.index].is_empty() {
          reused_scope = Some(sid)
        } else {
          slot.eval_scope = None
          self.dispose_scope(sid)
        }
      } else {
        slot.eval_scope = None
        self.dispose_scope(sid)
      }
    None => ()
  }
  if !self.is_effect_active(id) {
    return
  }
  slot.dirty = false
  slot.pending_rerun = false
  let new_eval_scope = match reused_scope {
    Some(sid) => sid
    None => {
      let sub_id = SubscriberId::from_effect(id)
      let sid = self.alloc_eval_scope(sub_id, slot.owner)
      slot.eval_scope = Some(sid)
      sid
    }
  }
  slot.last_eval_seq = self.tx_seq
  self.push_scope_frame(Some(new_eval_scope))
  let st = self.push_fast_track(
    SUBSCRIBER_KIND_EFFECT,
    id.index,
    id.gen,
    slot.deps,
  )
  let should_dispose = body({ rt: self, eval_scope: new_eval_scope, })
  if should_dispose && self.is_effect_alive(id) {
    self.effects[id.index].pending_dispose = true
  }
  let do_commit = self.is_effect_alive(id) &&
    !self.effects[id.index].pending_dispose
  self.pop_and_finish_fast_track(st, do_commit)
  self.pop_scope_frame()
  if self.is_effect_alive(id) && self.effects[id.index].pending_dispose {
    self.dispose_effect(id)
  }
}

///|
/// Creates a low-level manually tracked effect (for downstream packages such
/// as `src/patch` and `src/list`) without automatic dependency collection or
/// an internal evaluation scope. Attached to the active `OwnerScope` unless
/// detached/paused.
pub fn Runtime::create_manual_effect(
  self : Runtime,
  scheduler? : &Scheduler,
  on_notify : () -> Unit,
) -> EffectId {
  self.alloc_effect(scheduler, Some(on_notify))
}

///|
/// Manually subscribes `effect_id` to `signal_id`, maintaining bidirectional
/// Arena edges and `RetainedDiagnostics` counts. Safe no-op on stale,
/// disposed, or disposing handles.
pub fn Runtime::manual_track(
  self : Runtime,
  effect_id : EffectId,
  signal_id : SignalId,
) -> Unit {
  if !self.is_effect_active(effect_id) || !self.is_signal_alive(signal_id) {
    return
  }
  ignore(self.add_edge(signal_id, SubscriberId::from_effect(effect_id)))
}

///|
/// Removes all dependency edges currently attached to `effect_id`, updating
/// both signal subscriber lists and `RetainedDiagnostics::active_edges`. Safe
/// no-op on stale or disposed handles.
pub fn Runtime::clear_effect_deps(self : Runtime, effect_id : EffectId) -> Unit {
  if !self.is_effect_alive(effect_id) {
    return
  }
  let slot = self.effects[effect_id.index]
  let deps = slot.deps
  let dep_sub_pos = slot.dep_sub_pos
  while deps.length() > 0 {
    let sig_id = deps.pop().unwrap()
    let sub_pos = dep_sub_pos.pop().unwrap()
    self.active_edges -= 1
    let sslot = self.signals[sig_id.index]
    if sslot.alive && sslot.gen == sig_id.gen {
      self.unlink_sig_sub_at(sslot, sub_pos)
    }
  }
}

///|
/// Idempotently disposes an effect slot, clearing closures and dependency
/// edges, disposing its single-owner evaluation scope (if any), incrementing
/// generation, and recycling its slot index.
pub fn Runtime::dispose_effect(self : Runtime, id : EffectId) -> Unit {
  if !self.is_effect_alive(id) {
    return
  }
  let idx = id.index
  let slot = self.effects[idx]
  let old_eval_scope = slot.eval_scope
  slot.alive = false
  slot.gen += 1
  slot.disposing = false
  slot.eval_scope = None
  slot.on_notify = None
  slot.scheduler = None
  slot.dirty = false
  slot.in_wave = false
  slot.scheduled = false
  slot.scheduled_epoch = 0
  slot.creation_seq = 0
  slot.pending_dispose = false
  slot.last_eval_seq = 0
  slot.running = false
  slot.pending_rerun = false
  slot.owner_depth = -1
  self.active_effects -= 1
  let pos = slot.owner_pos
  slot.owner_pos = -1
  match slot.owner {
    Some(scope_id) => {
      slot.owner = None
      if self.is_scope_alive(scope_id) {
        let oslot = self.scopes[scope_id.index]
        match oslot.owned_effects {
          Some(oeffs) =>
            if pos >= 0 && pos < oeffs.length() {
              let last_idx = oeffs.length() - 1
              if pos != last_idx {
                let moved = oeffs[last_idx]
                oeffs[pos] = moved
                self.effects[moved.index].owner_pos = pos
              }
              ignore(oeffs.pop())
              oslot.item_count -= 1
            }
          None => ()
        }
      }
    }
    None => ()
  }
  let deps = slot.deps
  let dep_sub_pos = slot.dep_sub_pos
  while deps.length() > 0 {
    let sig_id = deps.pop().unwrap()
    let sub_pos = dep_sub_pos.pop().unwrap()
    self.active_edges -= 1
    let sslot = self.signals[sig_id.index]
    if sslot.alive && sslot.gen == sig_id.gen {
      self.unlink_sig_sub_at(sslot, sub_pos)
    }
  }
  // Dispose evaluation scope BEFORE recycling slot index so re-entrant
  // allocations inside cleanups can never alias this slot.
  match old_eval_scope {
    Some(scope_id) => self.dispose_scope(scope_id)
    None => ()
  }
  self.free_effects.push(idx)
}
