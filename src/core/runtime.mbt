///|
const MAX_FLUSH_WAVES : Int32 = 10000

///|
#derive(Eq)
priv enum SignalKind {
  Atom
  Computed
  Custom
}

///|
#derive(Eq)
priv enum ComputeState {
  Clean
  Check
  Dirty
}

///|
priv struct ScopeSlot {
  mut alive : Bool
  mut gen : Int32
  mut parent : ScopeId?
  mut eval_owner : SubscriberId?
  mut disposing : Bool
  mut depth : Int32
  children : Array[ScopeId]
  cleanups : Array[() -> Unit]
  owned_signals : Array[SignalId]
  owned_effects : Array[EffectId]
}

///|
priv struct SignalSlot {
  mut alive : Bool
  mut gen : Int32
  mut kind : SignalKind
  mut owner : ScopeId?
  mut disposing : Bool
  subscribers : Array[SubscriberId]
  deps : Array[SignalId]
  mut eval_scope : ScopeId?
  mut eval_fn : (() -> Bool)?
  mut scheduler : &Scheduler?
  mut state : ComputeState
  mut in_wave : Bool
  mut wave_done : Bool
  mut dirty_in_degree : Int32
  wave_children : Array[SignalId]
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
  mut disposing : Bool
  deps : Array[SignalId]
  mut eval_scope : ScopeId?
  mut on_notify : (() -> Unit)?
  mut scheduler : &Scheduler?
  mut dirty : Bool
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
priv struct ScopeFrame {
  scope : ScopeId?
  mut paused : Int32
}

///|
priv enum TrackingEntry {
  Active(SubscriberId, Array[SignalId]?)
  Untracked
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
  priv pending_dirty_roots : Array[SignalId]
  priv active_ready_queue : Array[SignalId]
  priv active_scheduled_queue : Array[SignalId]
  priv active_wave_effects : Array[EffectId]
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
    Active(_, _) => true
    Untracked => false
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
  self.tracking_stack.push(Untracked)
  defer ignore(self.tracking_stack.pop())
  self.scope_stack.push({ scope: None, paused: 0, })
  defer ignore(self.scope_stack.pop())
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
fn[T : Eq] remove_first(arr : Array[T], target : T) -> Bool {
  for i = 0; i < arr.length(); i = i + 1 {
    if arr[i] == target {
      ignore(arr.remove(i))
      return true
    }
  }
  false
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
  let resolved_parent = match parent {
    Some(pid) => if self.is_scope_active(pid) { Some(pid) } else { None }
    None => None
  }
  let depth = match resolved_parent {
    Some(pid) => self.scopes[pid.index].depth + 1
    None => 0
  }
  let id : ScopeId = match self.free_scopes.pop() {
    Some(idx) => {
      let slot = self.scopes[idx]
      slot.alive = true
      slot.parent = resolved_parent
      slot.eval_owner = None
      slot.disposing = false
      slot.depth = depth
      slot.children.clear()
      slot.cleanups.clear()
      slot.owned_signals.clear()
      slot.owned_effects.clear()
      { index: idx, gen: slot.gen, }
    }
    None => {
      let idx = self.scopes.length()
      let gen = 1
      self.scopes.push({
        alive: true,
        gen,
        parent: resolved_parent,
        eval_owner: None,
        disposing: false,
        depth,
        children: [],
        cleanups: [],
        owned_signals: [],
        owned_effects: [],
      })
      { index: idx, gen, }
    }
  }
  self.active_scopes += 1
  self.created_scopes += 1
  match resolved_parent {
    Some(pid) => self.scopes[pid.index].children.push(id)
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
      slot.eval_owner = Some(eval_owner)
      slot.disposing = false
      slot.depth = depth
      slot.children.clear()
      slot.cleanups.clear()
      slot.owned_signals.clear()
      slot.owned_effects.clear()
      { index: idx, gen: slot.gen, }
    }
    None => {
      let idx = self.scopes.length()
      let gen = 1
      self.scopes.push({
        alive: true,
        gen,
        parent: None,
        eval_owner: Some(eval_owner),
        disposing: false,
        depth,
        children: [],
        cleanups: [],
        owned_signals: [],
        owned_effects: [],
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
  if !self.is_scope_alive(id) {
    return
  }
  let slot = self.scopes[id.index]
  if slot.disposing {
    return
  }
  slot.disposing = true
  for i = 0; i < slot.children.length(); i = i + 1 {
    self.mark_subtree_disposing(slot.children[i])
  }
  for i = 0; i < slot.owned_effects.length(); i = i + 1 {
    let eff_id = slot.owned_effects[i]
    if self.is_effect_alive(eff_id) {
      let eff_slot = self.effects[eff_id.index]
      eff_slot.disposing = true
      match eff_slot.eval_scope {
        Some(esid) => self.mark_subtree_disposing(esid)
        None => ()
      }
    }
  }
  for i = 0; i < slot.owned_signals.length(); i = i + 1 {
    let sig_id = slot.owned_signals[i]
    if self.is_signal_alive(sig_id) {
      let sig_slot = self.signals[sig_id.index]
      if sig_slot.kind == Computed {
        sig_slot.disposing = true
        match sig_slot.eval_scope {
          Some(esid) => self.mark_subtree_disposing(esid)
          None => ()
        }
      }
    }
  }
}

///|
/// Idempotently disposes the scope identified by `id` along with all nested
/// child scopes, owned effects & computed evaluation scopes, `on_cleanup`
/// callbacks (LIFO), and remaining owned signals. Pre-disarms the entire
/// disposing subtree before executing any user cleanup callback so mutations
/// to external signals can never resurrect disposing nodes.
pub fn Runtime::dispose_scope(self : Runtime, id : ScopeId) -> Unit {
  if !self.is_scope_alive(id) {
    return
  }
  self.with_isolated_context(fn() { self.dispose_scope_isolated(id) })
}

///|
fn Runtime::dispose_scope_isolated(self : Runtime, id : ScopeId) -> Unit {
  if !self.is_scope_alive(id) {
    return
  }
  if !self.scopes[id.index].disposing {
    self.mark_subtree_disposing(id)
  }
  let slot = self.scopes[id.index]
  slot.alive = false
  slot.gen += 1
  slot.disposing = false
  match slot.eval_owner {
    Some(owner_sub) => {
      slot.eval_owner = None
      match owner_sub.to_computed_id() {
        Some(sig_id) =>
          if self.is_signal_alive(sig_id) &&
            self.signals[sig_id.index].eval_scope == Some(id) {
            self.signals[sig_id.index].eval_scope = None
          }
        None =>
          match owner_sub.to_effect_id() {
            Some(eff_id) =>
              if self.is_effect_alive(eff_id) &&
                self.effects[eff_id.index].eval_scope == Some(id) {
                self.effects[eff_id.index].eval_scope = None
              }
            None => ()
          }
      }
    }
    None => ()
  }
  self.active_scopes -= 1

  // 1. Detach from parent scope first.
  match slot.parent {
    Some(pid) => {
      slot.parent = None
      if self.is_scope_alive(pid) {
        ignore(remove_first(self.scopes[pid.index].children, id))
      }
    }
    None => ()
  }

  // 2. Recursively dispose user child scopes in reverse order (D-02).
  while slot.children.length() > 0 {
    match slot.children.pop() {
      Some(child_id) => self.dispose_scope(child_id)
      None => break
    }
  }

  // 3. Dispose owned effects and owned Computed signals (inner-before-outer,
  //    each Effect / Computed solely owns & disposes its eval_scope) before
  //    this scope's own cleanups.
  while slot.owned_effects.length() > 0 {
    match slot.owned_effects.pop() {
      Some(eff_id) => self.dispose_effect(eff_id)
      None => break
    }
  }
  let owned_computeds : Array[SignalId] = []
  let mut idx = slot.owned_signals.length() - 1
  while idx >= 0 {
    let sig_id = slot.owned_signals[idx]
    if self.is_signal_alive(sig_id) &&
      self.signals[sig_id.index].kind == Computed {
      owned_computeds.push(sig_id)
    }
    idx -= 1
  }
  for j = 0; j < owned_computeds.length(); j = j + 1 {
    self.dispose_signal(owned_computeds[j])
  }

  // 4. Execute on_cleanup callbacks in LIFO order and release closure refs.
  while slot.cleanups.length() > 0 {
    match slot.cleanups.pop() {
      Some(cb) => cb()
      None => break
    }
  }

  // 5. Dispose remaining owned signals (Atom / Custom) in reverse order.
  while slot.owned_signals.length() > 0 {
    match slot.owned_signals.pop() {
      Some(sig_id) => self.dispose_signal(sig_id)
      None => break
    }
  }

  slot.depth = 0
  self.free_scopes.push(id.index)
}

///|
fn Runtime::alloc_signal(self : Runtime, kind : SignalKind) -> SignalId {
  let owner = self.active_owner_scope()
  let id : SignalId = match self.free_signals.pop() {
    Some(idx) => {
      let slot = self.signals[idx]
      slot.alive = true
      slot.kind = kind
      slot.owner = owner
      slot.disposing = false
      slot.subscribers.clear()
      slot.deps.clear()
      slot.eval_scope = None
      slot.eval_fn = None
      slot.scheduler = None
      slot.state = Clean
      slot.in_wave = false
      slot.wave_done = false
      slot.dirty_in_degree = 0
      slot.wave_children.clear()
      slot.scheduled = false
      slot.scheduled_epoch = 0
      slot.last_notify_seq = 0
      slot.last_eval_seq = 0
      slot.evaluating = false
      slot.pending_rerun = false
      { index: idx, gen: slot.gen, }
    }
    None => {
      let idx = self.signals.length()
      let gen = 1
      self.signals.push({
        alive: true,
        gen,
        kind,
        owner,
        disposing: false,
        subscribers: [],
        deps: [],
        eval_scope: None,
        eval_fn: None,
        scheduler: None,
        state: Clean,
        in_wave: false,
        wave_done: false,
        dirty_in_degree: 0,
        wave_children: [],
        scheduled: false,
        scheduled_epoch: 0,
        last_notify_seq: 0,
        last_eval_seq: 0,
        evaluating: false,
        pending_rerun: false,
      })
      { index: idx, gen, }
    }
  }
  match kind {
    Atom => {
      self.active_atoms += 1
      self.created_atoms += 1
    }
    Computed => {
      self.active_computeds += 1
      self.created_computeds += 1
    }
    Custom => {
      self.active_custom_signals += 1
      self.created_custom_signals += 1
    }
  }
  match owner {
    Some(scope_id) => self.scopes[scope_id.index].owned_signals.push(id)
    None => ()
  }
  id
}

///|
/// Creates a custom signal slot in the Arena, attached to the active
/// `OwnerScope` (unless detached/paused). Counted under `active_custom_signals`
/// in `RetainedDiagnostics`.
pub fn Runtime::create_custom_signal(self : Runtime) -> SignalId {
  self.alloc_signal(Custom)
}

///|
/// Idempotently disposes a signal slot (Atom, Computed, or custom signal),
/// clearing closures, removing all attached dependency edges, disposing any
/// computed evaluation scope, and updating `RetainedDiagnostics`. Safe no-op
/// on stale or already-disposed handles.
pub fn Runtime::dispose_signal(self : Runtime, id : SignalId) -> Unit {
  if !self.is_signal_alive(id) {
    return
  }
  let slot = self.signals[id.index]
  let old_kind = slot.kind
  let old_eval_scope = slot.eval_scope
  let pending_wave_children = if slot.in_wave && !slot.wave_done {
    let c = slot.wave_children.copy()
    slot.wave_children.clear()
    c
  } else {
    slot.wave_children.clear()
    []
  }
  slot.alive = false
  slot.gen += 1
  slot.disposing = false
  slot.eval_fn = None
  slot.scheduler = None
  slot.eval_scope = None
  slot.state = Clean
  slot.in_wave = false
  slot.wave_done = false
  slot.dirty_in_degree = 0
  slot.scheduled = false
  slot.scheduled_epoch = 0
  slot.last_notify_seq = 0
  slot.last_eval_seq = 0
  slot.evaluating = false
  slot.pending_rerun = false
  match old_kind {
    Atom => self.active_atoms -= 1
    Computed => self.active_computeds -= 1
    Custom => self.active_custom_signals -= 1
  }
  match slot.owner {
    Some(scope_id) => {
      slot.owner = None
      if self.is_scope_alive(scope_id) {
        ignore(remove_first(self.scopes[scope_id.index].owned_signals, id))
      }
    }
    None => ()
  }
  // 1. Remove all outgoing edges attached to this signal (single-writer symmetry).
  while slot.subscribers.length() > 0 {
    match slot.subscribers.pop() {
      Some(sub_id) => {
        self.active_edges -= 1
        match sub_id.to_computed_id() {
          Some(comp_id) =>
            if self.is_signal_alive(comp_id) {
              ignore(remove_first(self.signals[comp_id.index].deps, id))
            }
          None =>
            match sub_id.to_effect_id() {
              Some(eff_id) =>
                if self.is_effect_alive(eff_id) {
                  ignore(remove_first(self.effects[eff_id.index].deps, id))
                }
              None => ()
            }
        }
      }
      None => break
    }
  }
  // 2. Remove all incoming dependency edges (for Computed signals).
  let self_sub = SubscriberId::from_computed(id)
  while slot.deps.length() > 0 {
    match slot.deps.pop() {
      Some(dep_id) => {
        self.active_edges -= 1
        if self.is_signal_alive(dep_id) {
          ignore(remove_first(self.signals[dep_id.index].subscribers, self_sub))
        }
      }
      None => break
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
  if pending_wave_children.length() > 0 {
    self.release_wave_children(pending_wave_children, false)
  }
  self.free_signals.push(id.index)
}

///|
/// Records a dependency edge from `id` to the active tracking subscriber, if
/// currently inside a tracking frame and `id` is alive. Fast no-op outside
/// tracking contexts.
pub fn Runtime::track_signal(self : Runtime, id : SignalId) -> Unit {
  let len = self.tracking_stack.length()
  if len == 0 {
    return
  }
  if !self.is_signal_alive(id) {
    return
  }
  match self.tracking_stack[len - 1] {
    Active(subscriber, collected) =>
      match collected {
        Some(deps) =>
          if !array_contains(deps, id) {
            deps.push(id)
            if subscriber.to_effect_id() is Some(_) {
              ignore(self.add_edge(id, subscriber))
            }
          }
        None => ignore(self.add_edge(id, subscriber))
      }
    Untracked => ()
  }
}

///|
fn Runtime::has_active_subscriber(self : Runtime, id : SignalId) -> Bool {
  let subs = self.signals[id.index].subscribers
  for i = 0; i < subs.length(); i = i + 1 {
    let sub = subs[i]
    match sub.to_computed_id() {
      Some(cid) => if self.is_signal_active(cid) { return true }
      None =>
        match sub.to_effect_id() {
          Some(eid) => if self.is_effect_active(eid) { return true }
          None => ()
        }
    }
  }
  false
}

///|
/// Notifies all live subscribers currently attached to `id` via glitch-free
/// topological propagation (deferred if inside a `batch` or active flush wave).
/// Safe no-op on stale or disposed signal handles.
pub fn Runtime::notify_signal(self : Runtime, id : SignalId) -> Unit {
  if !self.is_signal_alive(id) {
    return
  }
  if !self.has_active_subscriber(id) {
    return
  }
  self.tx_seq += 1
  self.signals[id.index].last_notify_seq = self.tx_seq
  if !array_contains(self.pending_dirty_roots, id) {
    self.pending_dirty_roots.push(id)
  }
  if self.batch_depth > 0 || self.flushing {
    return
  }
  self.flush()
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
  match sub_id.to_computed_id() {
    Some(comp_id) => {
      if comp_id == sig_id || !self.is_signal_alive(comp_id) {
        return false
      }
      let sig_slot = self.signals[sig_id.index]
      if array_contains(sig_slot.subscribers, sub_id) {
        return false
      }
      sig_slot.subscribers.push(sub_id)
      self.signals[comp_id.index].deps.push(sig_id)
      self.active_edges += 1
      self.created_edges += 1
      true
    }
    None =>
      match sub_id.to_effect_id() {
        Some(eff_id) => {
          if !self.is_effect_alive(eff_id) {
            return false
          }
          let sig_slot = self.signals[sig_id.index]
          if array_contains(sig_slot.subscribers, sub_id) {
            return false
          }
          sig_slot.subscribers.push(sub_id)
          self.effects[eff_id.index].deps.push(sig_id)
          self.active_edges += 1
          self.created_edges += 1
          true
        }
        None => false
      }
  }
}

///|
/// Single-writer edge removal maintaining bidirectional adjacency symmetry
/// and O(1) diagnostic edge counting. Returns `true` if an edge was removed.
fn Runtime::remove_edge(
  self : Runtime,
  sig_id : SignalId,
  sub_id : SubscriberId,
) -> Bool {
  if !self.is_signal_alive(sig_id) {
    return false
  }
  match sub_id.to_computed_id() {
    Some(comp_id) => {
      if !self.is_signal_alive(comp_id) {
        return false
      }
      let removed_sub = remove_first(
        self.signals[sig_id.index].subscribers,
        sub_id,
      )
      let removed_dep = remove_first(self.signals[comp_id.index].deps, sig_id)
      if removed_sub || removed_dep {
        self.active_edges -= 1
        true
      } else {
        false
      }
    }
    None =>
      match sub_id.to_effect_id() {
        Some(eff_id) => {
          if !self.is_effect_alive(eff_id) {
            return false
          }
          let removed_sub = remove_first(
            self.signals[sig_id.index].subscribers,
            sub_id,
          )
          let removed_dep = remove_first(
            self.effects[eff_id.index].deps,
            sig_id,
          )
          if removed_sub || removed_dep {
            self.active_edges -= 1
            true
          } else {
            false
          }
        }
        None => false
      }
  }
}

///|
/// Reconciles `id`'s dependency edges against `new_deps`, immediately pruning
/// stale edges and adding newly read dependencies.
fn Runtime::commit_computed_deps(
  self : Runtime,
  id : SignalId,
  new_deps : Array[SignalId],
) -> Unit {
  if !self.is_signal_active(id) {
    return
  }
  let sub_id = SubscriberId::from_computed(id)
  let old_deps = self.signals[id.index].deps.copy()
  for i = 0; i < old_deps.length(); i = i + 1 {
    let dep_id = old_deps[i]
    if !array_contains(new_deps, dep_id) {
      ignore(self.remove_edge(dep_id, sub_id))
    }
  }
  for i = 0; i < new_deps.length(); i = i + 1 {
    ignore(self.add_edge(new_deps[i], sub_id))
  }
}

///|
/// Reconciles an effect's dependency edges against `new_deps`, immediately
/// pruning stale edges and adding newly read dependencies.
fn Runtime::commit_effect_deps(
  self : Runtime,
  id : EffectId,
  new_deps : Array[SignalId],
) -> Unit {
  if !self.is_effect_active(id) {
    return
  }
  let sub_id = SubscriberId::from_effect(id)
  let old_deps = self.effects[id.index].deps.copy()
  for i = 0; i < old_deps.length(); i = i + 1 {
    let dep_id = old_deps[i]
    if !array_contains(new_deps, dep_id) {
      ignore(self.remove_edge(dep_id, sub_id))
    }
  }
  for i = 0; i < new_deps.length(); i = i + 1 {
    ignore(self.add_edge(new_deps[i], sub_id))
  }
}

///|
/// Runs the initial evaluation for a newly allocated `Computed` signal slot
/// inside a dedicated child evaluation scope and dependency tracking frame.
fn[T] Runtime::eval_computed_initial(
  self : Runtime,
  id : SignalId,
  getter : (TrackContext) -> T,
) -> T {
  let sub_id = SubscriberId::from_computed(id)
  let owner = self.signals[id.index].owner
  let eval_scope = self.alloc_eval_scope(sub_id, owner)
  self.signals[id.index].eval_scope = Some(eval_scope)
  self.signals[id.index].evaluating = true
  defer (if self.is_signal_alive(id) {
    self.signals[id.index].evaluating = false
  })
  self.signals[id.index].last_eval_seq = self.tx_seq
  let new_deps : Array[SignalId] = []
  self.eval_stack.push(id)
  defer ignore(self.eval_stack.pop())
  self.scope_stack.push({ scope: Some(eval_scope), paused: 0, })
  defer ignore(self.scope_stack.pop())
  self.tracking_stack.push(Active(sub_id, Some(new_deps)))
  defer {
    ignore(self.tracking_stack.pop())
    self.commit_computed_deps(id, new_deps)
  }
  getter({ rt: self, eval_scope, })
}

///|
/// Re-evaluates a live `Computed` signal, cleaning up its previous evaluation
/// scope (LIFO `on_cleanup` + child scopes/signals/effects), allocating a fresh
/// evaluation scope, re-tracking dependencies, and pruning stale edges.
/// Returns `true` iff the computed remained alive and its value changed.
///
/// Marks `slot.evaluating = true` and pushes `id` onto `eval_stack` BEFORE
/// disposing `old_eval_scope` so cleanup-phase self-reads, downstream pulls,
/// or unguarded external scheduler callbacks can never re-enter `eval_computed`
/// or overwrite/leak `eval_scope`.
fn Runtime::eval_computed(self : Runtime, id : SignalId) -> Bool {
  if !self.is_signal_active(id) {
    return false
  }
  let slot = self.signals[id.index]
  if slot.evaluating {
    return false
  }
  slot.evaluating = true
  defer (if self.is_signal_alive(id) {
    self.signals[id.index].evaluating = false
  })
  self.eval_stack.push(id)
  defer ignore(self.eval_stack.pop())
  let old_eval_scope = slot.eval_scope
  slot.eval_scope = None
  match old_eval_scope {
    Some(sid) => self.dispose_scope(sid)
    None => ()
  }
  // Cleanup callback may have disposed this computed or its owner scope.
  if !self.is_signal_active(id) {
    return false
  }
  // If a scheduled computed's on_cleanup mutated its own upstream (or
  // triggered a re-entrant scheduler callback), the immediately following
  // eval_fn() already reads the latest upstream values.
  if slot.scheduler is Some(_) {
    slot.state = Clean
    slot.pending_rerun = false
  }
  let eval_fn = match slot.eval_fn {
    Some(f) => f
    None => return false
  }
  let sub_id = SubscriberId::from_computed(id)
  let new_eval_scope = self.alloc_eval_scope(sub_id, slot.owner)
  slot.eval_scope = Some(new_eval_scope)
  slot.last_eval_seq = self.tx_seq
  let new_deps : Array[SignalId] = []
  self.scope_stack.push({ scope: Some(new_eval_scope), paused: 0, })
  defer ignore(self.scope_stack.pop())
  self.tracking_stack.push(Active(sub_id, Some(new_deps)))
  defer {
    ignore(self.tracking_stack.pop())
    self.commit_computed_deps(id, new_deps)
  }
  eval_fn()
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
fn Runtime::release_wave_children(
  self : Runtime,
  children : Array[SignalId],
  changed : Bool,
) -> Unit {
  for i = 0; i < children.length(); i = i + 1 {
    let child_id = children[i]
    if !self.is_signal_active(child_id) {
      continue
    }
    let child = self.signals[child_id.index]
    match child.scheduler {
      Some(_) =>
        if changed {
          child.state = Dirty
          self.enqueue_scheduled(child_id)
        }
      None =>
        if child.in_wave && !child.wave_done {
          if changed {
            child.state = Dirty
          }
          child.dirty_in_degree -= 1
          if child.dirty_in_degree <= 0 {
            self.active_ready_queue.push(child_id)
          }
        }
    }
  }
}

///|
/// Pre-pulls upstream sync computed dependencies while `id` remains in `Check`
/// state to determine whether any upstream actually changed (preserving early
/// cutoff). Stops immediately once `id` transitions to `Dirty` so stale old
/// branch dependencies are never pulled unnecessarily. Catches cyclic errors on
/// individual deps while checking remaining deps in case another dep switches
/// `id` to `Dirty`.
fn Runtime::pull_computed_deps(self : Runtime, id : SignalId) -> SignalId? {
  let deps_snapshot = self.signals[id.index].deps.copy()
  let mut blocked_by_cycle : SignalId? = None
  self.eval_stack.push(id)
  defer ignore(self.eval_stack.pop())
  for i = 0; i < deps_snapshot.length(); i = i + 1 {
    if !self.is_signal_alive(id) || self.signals[id.index].state != Check {
      break
    }
    let dep_id = deps_snapshot[i]
    if self.is_signal_alive(dep_id) {
      let dslot = self.signals[dep_id.index]
      if dslot.kind == Computed && dslot.scheduler is None {
        if array_contains(self.eval_stack, dep_id) {
          if blocked_by_cycle is None {
            blocked_by_cycle = Some(dep_id)
          }
        } else if dslot.state != Clean {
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
  if slot.kind != Computed || slot.scheduler is Some(_) || slot.state == Clean {
    return
  }
  if array_contains(self.eval_stack, id) {
    raise CoreError::CyclicDependency(id)
  }
  self.with_isolated_context(fn() raise CoreError {
    if slot.state == Check {
      let blocked_by_cycle = self.pull_computed_deps(id)
      if !self.is_signal_alive(id) {
        return
      }
      if self.signals[id.index].state == Check {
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
  let changed = if slot.state == Dirty { self.eval_computed(id) } else { false }
  if !self.is_signal_active(id) {
    // Disposed during eval_computed: dispose_signal already released wave_children.
    return
  }
  slot.state = Clean
  slot.wave_done = true
  // Propagate to recorded wave children (1-to-1 with Mark phase in-degree increments).
  let children = slot.wave_children.copy()
  slot.wave_children.clear()
  self.release_wave_children(children, changed)
  if changed && self.is_signal_active(id) {
    let subs = self.signals[id.index].subscribers
    for i = 0; i < subs.length(); i = i + 1 {
      match subs[i].to_effect_id() {
        Some(eid) =>
          if self.is_effect_active(eid) {
            self.effects[eid.index].dirty = true
            if !array_contains(self.active_wave_effects, eid) {
              self.active_wave_effects.push(eid)
            }
          }
        None => ()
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
      if slot.state != Clean {
        slot.pending_rerun = true
      }
      return
    }
    if slot.state == Clean {
      return
    }
    let mut any_changed = false
    let mut iters : Int32 = 0
    while self.is_signal_active(id) {
      let cur = self.signals[id.index]
      if iters == 0 {
        if cur.state == Clean {
          break
        }
      } else if !cur.pending_rerun {
        break
      }
      iters += 1
      if iters > MAX_FLUSH_WAVES {
        cur.state = Clean
        cur.pending_rerun = false
        abort("Computed exceeded maximum re-entrant evaluation limit")
      }
      cur.state = Clean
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
/// Executes an effect callback under single-frame re-entry protection so no
/// `Effect` can concurrently/nestedly enter two active execution frames or
/// overwrite its single-owner `eval_scope`.
fn Runtime::run_effect_guarded(
  self : Runtime,
  id : EffectId,
  cb : () -> Unit,
) -> Unit {
  if !self.is_effect_active(id) {
    return
  }
  let slot = self.effects[id.index]
  if slot.running {
    slot.pending_rerun = true
    return
  }
  slot.running = true
  defer (if self.is_effect_alive(id) {
    self.effects[id.index].running = false
    self.effects[id.index].pending_rerun = false
  })
  let mut iters : Int32 = 0
  while self.is_effect_active(id) {
    let cur = self.effects[id.index]
    if iters > 0 && !cur.pending_rerun {
      break
    }
    iters += 1
    if iters > MAX_FLUSH_WAVES {
      cur.dirty = false
      cur.pending_rerun = false
      abort("Effect exceeded maximum re-entrant execution limit")
    }
    cur.dirty = false
    cur.pending_rerun = false
    cb()
  }
}

///|
/// Executes a custom-scheduled `Effect` when its `Scheduler` flushes.
/// Safely skips if disposed or already clean; guards against same-node
/// re-entry (even from an unguarded external `Scheduler`) by recording
/// `pending_rerun` and converging sequentially once the outer frame exits.
fn Runtime::run_scheduled_effect(self : Runtime, id : EffectId) -> Unit {
  self.with_isolated_context(fn() {
    if !self.is_effect_active(id) {
      return
    }
    let slot = self.effects[id.index]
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
    while self.is_effect_active(id) {
      let cur = self.effects[id.index]
      if iters == 0 {
        if !cur.dirty {
          break
        }
      } else if !cur.pending_rerun {
        break
      }
      iters += 1
      if iters > MAX_FLUSH_WAVES {
        cur.dirty = false
        cur.pending_rerun = false
        abort("Effect exceeded maximum re-entrant execution limit")
      }
      cur.dirty = false
      cur.pending_rerun = false
      match cur.on_notify {
        Some(cb) => self.run_effect_guarded(id, cb)
        None => break
      }
    }
  })
}

///|
/// Returns the sort depth of an effect's owner scope: `-1` for unowned
/// top-level effects and `scopes[sid].depth` (`>= 0`) for owned effects,
/// guaranteeing every nested inner effect inside an outer effect's `eval_scope`
/// strictly sorts after its enclosing outer effect.
fn Runtime::effect_owner_depth(self : Runtime, id : EffectId) -> Int32 {
  match self.effects[id.index].owner {
    Some(sid) =>
      if self.is_scope_alive(sid) {
        self.scopes[sid.index].depth
      } else {
        -1
      }
    None => -1
  }
}

///|
fn Runtime::effect_order_gt(self : Runtime, a : EffectId, b : EffectId) -> Bool {
  let da = self.effect_owner_depth(a)
  let db = self.effect_owner_depth(b)
  if da != db {
    da > db
  } else {
    self.effects[a.index].creation_seq > self.effects[b.index].creation_seq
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
  self.with_isolated_context(fn() { self.flush_isolated() })
}

///|
fn Runtime::flush_isolated(self : Runtime) -> Unit {
  self.flushing = true
  defer {
    self.flushing = false
  }
  let mut waves : Int32 = 0
  while self.pending_dirty_roots.length() > 0 {
    waves += 1
    if waves > MAX_FLUSH_WAVES {
      self.pending_dirty_roots.clear()
      abort("Runtime::flush exceeded maximum propagation wave limit")
    }
    let roots = self.pending_dirty_roots.copy()
    self.pending_dirty_roots.clear()

    let wave_computeds : Array[SignalId] = []
    let mark_queue : Array[SignalId] = []
    self.active_ready_queue.clear()
    self.active_scheduled_queue.clear()
    self.active_wave_effects.clear()

    // Phase 1: Mark direct subscribers of dirty roots.
    for i = 0; i < roots.length(); i = i + 1 {
      let root_id = roots[i]
      if !self.is_signal_alive(root_id) {
        continue
      }
      let root_slot = self.signals[root_id.index]
      let root_seq = root_slot.last_notify_seq
      let subs = root_slot.subscribers
      for j = 0; j < subs.length(); j = j + 1 {
        let sub = subs[j]
        match sub.to_computed_id() {
          Some(cid) => {
            if !self.is_signal_active(cid) {
              continue
            }
            let cslot = self.signals[cid.index]
            if root_seq <= cslot.last_eval_seq {
              continue
            }
            cslot.state = Dirty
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
          }
          None =>
            match sub.to_effect_id() {
              Some(eid) =>
                if self.is_effect_active(eid) {
                  let eslot = self.effects[eid.index]
                  if root_seq <= eslot.last_eval_seq {
                    continue
                  }
                  eslot.dirty = true
                  if !array_contains(self.active_wave_effects, eid) {
                    self.active_wave_effects.push(eid)
                  }
                }
              None => ()
            }
        }
      }
    }

    // Phase 1b: Expand synchronous computed wave and compute `dirty_in_degree`.
    let mut mark_head = 0
    while mark_head < mark_queue.length() {
      let uid = mark_queue[mark_head]
      mark_head += 1
      let uslot = self.signals[uid.index]
      let subs = uslot.subscribers
      for j = 0; j < subs.length(); j = j + 1 {
        let sub = subs[j]
        match sub.to_computed_id() {
          Some(vid) => {
            if !self.is_signal_active(vid) {
              continue
            }
            let vslot = self.signals[vid.index]
            if !array_contains(uslot.wave_children, vid) {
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
                  if vslot.state == Clean {
                    vslot.state = Check
                  }
                  wave_computeds.push(vid)
                  mark_queue.push(vid)
                } else {
                  vslot.dirty_in_degree += 1
                }
            }
          }
          None => ()
        }
      }
    }

    // Phase 2: Kahn topological evaluation wave.
    for i = 0; i < wave_computeds.length(); i = i + 1 {
      let cid = wave_computeds[i]
      if self.is_signal_active(cid) &&
        self.signals[cid.index].dirty_in_degree == 0 {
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
      if self.is_signal_alive(cid) {
        let s = self.signals[cid.index]
        s.in_wave = false
        s.wave_done = false
        s.dirty_in_degree = 0
        s.wave_children.clear()
        s.state = Clean
      }
    }
    self.active_ready_queue.clear()

    // Phase 2b: Dispatch custom-scheduled computeds.
    let to_schedule = self.active_scheduled_queue.copy()
    self.active_scheduled_queue.clear()
    for i = 0; i < to_schedule.length(); i = i + 1 {
      let cid = to_schedule[i]
      if !self.is_signal_active(cid) {
        continue
      }
      match self.signals[cid.index].scheduler {
        Some(sched) => sched.schedule(fn() { self.run_scheduled_computed(cid) })
        None => ()
      }
    }

    // Phase 3: Flush dirty effects ordered by `(scope_depth ASC, creation_seq ASC)`.
    let dirty_effects : Array[EffectId] = []
    for i = 0; i < self.active_wave_effects.length(); i = i + 1 {
      let eid = self.active_wave_effects[i]
      if self.is_effect_active(eid) && self.effects[eid.index].dirty {
        dirty_effects.push(eid)
      }
    }
    self.active_wave_effects.clear()
    // Stable insertion sort by `(effect_owner_depth ASC, creation_seq ASC)`.
    for i = 1; i < dirty_effects.length(); i = i + 1 {
      let key = dirty_effects[i]
      let mut j = i - 1
      while j >= 0 && self.effect_order_gt(dirty_effects[j], key) {
        dirty_effects[j + 1] = dirty_effects[j]
        j -= 1
      }
      dirty_effects[j + 1] = key
    }
    for i = 0; i < dirty_effects.length(); i = i + 1 {
      let eid = dirty_effects[i]
      if !self.is_effect_active(eid) {
        continue
      }
      let slot = self.effects[eid.index]
      if !slot.dirty {
        continue
      }
      match slot.scheduler {
        Some(sched) =>
          if !slot.is_currently_scheduled() {
            slot.scheduled = true
            slot.scheduled_epoch = sched.epoch()
            sched.schedule(fn() { self.run_scheduled_effect(eid) })
          }
        None => {
          slot.dirty = false
          match slot.on_notify {
            Some(cb) => self.run_effect_guarded(eid, cb)
            None => ()
          }
        }
      }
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
  self.next_effect_seq += 1
  let seq = self.next_effect_seq
  let eval_seq = self.tx_seq
  let id : EffectId = match self.free_effects.pop() {
    Some(idx) => {
      let slot = self.effects[idx]
      slot.alive = true
      slot.owner = owner
      slot.disposing = false
      slot.deps.clear()
      slot.eval_scope = None
      slot.on_notify = on_notify
      slot.scheduler = scheduler
      slot.dirty = false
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
        disposing: false,
        deps: [],
        eval_scope: None,
        on_notify,
        scheduler,
        dirty: false,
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
    Some(scope_id) => self.scopes[scope_id.index].owned_effects.push(id)
    None => ()
  }
  id
}

///|
/// Executes one tracked run of an auto-tracking effect (`autorun` or `once`),
/// disposing its previous single-owner `eval_scope` (LIFO cleanups + child
/// scopes/computeds/effects), allocating a fresh single-owner `eval_scope`,
/// collecting dependencies, and synchronously disposing the effect after
/// leaving its tracking and scope frames when `body` returns `true` (`once`).
fn Runtime::run_tracked_effect(
  self : Runtime,
  id : EffectId,
  body : (TrackContext) -> Bool,
) -> Unit {
  if !self.is_effect_active(id) {
    return
  }
  let slot = self.effects[id.index]
  let old_eval_scope = slot.eval_scope
  slot.eval_scope = None
  match old_eval_scope {
    Some(sid) => self.dispose_scope(sid)
    None => ()
  }
  // Previous cleanup callback may have disposed this effect or its owner scope.
  if !self.is_effect_active(id) {
    return
  }
  // If on_cleanup mutated this effect's own upstream (or triggered a re-entrant
  // flush/scheduler callback), the immediately following body() already reads
  // the latest upstream values.
  slot.dirty = false
  slot.pending_rerun = false
  let sub_id = SubscriberId::from_effect(id)
  let new_eval_scope = self.alloc_eval_scope(sub_id, slot.owner)
  slot.eval_scope = Some(new_eval_scope)
  slot.last_eval_seq = self.tx_seq
  let new_deps : Array[SignalId] = []
  // Outermost defer: synchronously dispose after both tracking & scope frames
  // have popped when `once` signals completion (`pending_dispose == true`).
  defer (if self.is_effect_alive(id) && self.effects[id.index].pending_dispose {
    self.dispose_effect(id)
  })
  self.scope_stack.push({ scope: Some(new_eval_scope), paused: 0, })
  defer ignore(self.scope_stack.pop())
  self.tracking_stack.push(Active(sub_id, Some(new_deps)))
  defer {
    ignore(self.tracking_stack.pop())
    if self.is_effect_alive(id) && !self.effects[id.index].pending_dispose {
      self.commit_effect_deps(id, new_deps)
    }
  }
  let should_dispose = body({ rt: self, eval_scope: new_eval_scope, })
  if should_dispose && self.is_effect_alive(id) {
    self.effects[id.index].pending_dispose = true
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
  let sub_id = SubscriberId::from_effect(effect_id)
  let deps = self.effects[effect_id.index].deps
  while deps.length() > 0 {
    match deps.pop() {
      Some(sig_id) => {
        self.active_edges -= 1
        if self.is_signal_alive(sig_id) {
          ignore(remove_first(self.signals[sig_id.index].subscribers, sub_id))
        }
      }
      None => break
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
  slot.scheduled = false
  slot.scheduled_epoch = 0
  slot.creation_seq = 0
  slot.pending_dispose = false
  slot.last_eval_seq = 0
  slot.running = false
  slot.pending_rerun = false
  self.active_effects -= 1
  match slot.owner {
    Some(scope_id) => {
      slot.owner = None
      if self.is_scope_alive(scope_id) {
        ignore(remove_first(self.scopes[scope_id.index].owned_effects, id))
      }
    }
    None => ()
  }
  let sub_id = SubscriberId::from_effect(id)
  let deps = slot.deps
  while deps.length() > 0 {
    match deps.pop() {
      Some(sig_id) => {
        self.active_edges -= 1
        if self.is_signal_alive(sig_id) {
          ignore(remove_first(self.signals[sig_id.index].subscribers, sub_id))
        }
      }
      None => break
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
