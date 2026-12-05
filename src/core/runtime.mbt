///|
priv enum SignalKind {
  Atom
  Custom
}

///|
priv struct ScopeSlot {
  mut alive : Bool
  mut gen : Int32
  mut parent : ScopeId?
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
  subscribers : Array[SubscriberId]
}

///|
priv struct ScopeFrame {
  scope : ScopeId?
  mut paused : Int32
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
  priv effect_alive : Array[Bool]
  priv effect_gen : Array[Int32]
  priv effect_owner : Array[ScopeId?]
  priv effect_deps : Array[Array[SignalId]]
  priv effect_on_notify : Array[(() -> Unit)?]
  priv free_effects : Array[Int32]
  priv scope_stack : Array[ScopeFrame]
  priv tracking_stack : Array[SubscriberId]
  priv batch_depth : Int32
  priv mut active_scopes : Int32
  priv mut active_atoms : Int32
  priv active_computeds : Int32
  priv mut active_custom_signals : Int32
  priv mut active_effects : Int32
  priv mut active_edges : Int32
  priv mut created_scopes : Int32
  priv mut created_atoms : Int32
  priv created_computeds : Int32
  priv mut created_custom_signals : Int32
  priv created_effects : Int32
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
    effect_alive: [],
    effect_gen: [],
    effect_owner: [],
    effect_deps: [],
    effect_on_notify: [],
    free_effects: [],
    scope_stack: [],
    tracking_stack: [],
    batch_depth: 0,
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
  if id.index < 0 || id.index >= self.effect_alive.length() {
    return false
  }
  self.effect_alive[id.index] && self.effect_gen[id.index] == id.gen
}

///|
/// Returns `true` while executing inside an active `batch` session.
pub fn Runtime::in_batch(self : Runtime) -> Bool {
  self.batch_depth > 0
}

///|
/// Returns `true` while executing inside an active dependency tracking frame.
pub fn Runtime::is_tracking(self : Runtime) -> Bool {
  self.tracking_stack.length() > 0
}

///|
/// Returns the currently active live `ScopeId` on the scope stack, if any.
pub fn Runtime::current_scope(self : Runtime) -> ScopeId? {
  let len = self.scope_stack.length()
  if len == 0 {
    return None
  }
  match self.scope_stack[len - 1].scope {
    Some(id) => if self.is_scope_alive(id) { Some(id) } else { None }
    None => None
  }
}

///|
/// Returns the live scope that should collect newly created children, or `None`
/// if there is no active scope or child collection is currently paused.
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
    Some(id) => if self.is_scope_alive(id) { Some(id) } else { None }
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
    Some(pid) => if self.is_scope_alive(pid) { Some(pid) } else { None }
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
/// Idempotently disposes the scope identified by `id` along with all nested
/// child scopes, `on_cleanup` callbacks (LIFO), owned effects, and owned
/// signals. Safe no-op on already-disposed or stale handles.
pub fn Runtime::dispose_scope(self : Runtime, id : ScopeId) -> Unit {
  if !self.is_scope_alive(id) {
    return
  }
  let slot = self.scopes[id.index]
  slot.alive = false
  slot.gen += 1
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

  // 2. Recursively dispose child scopes in reverse order.
  while slot.children.length() > 0 {
    match slot.children.pop() {
      Some(child_id) => self.dispose_scope(child_id)
      None => break
    }
  }

  // 3. Execute on_cleanup callbacks in LIFO order and release closure refs.
  while slot.cleanups.length() > 0 {
    match slot.cleanups.pop() {
      Some(cb) => cb()
      None => break
    }
  }

  // 4. Dispose owned effects and signals in reverse order.
  while slot.owned_effects.length() > 0 {
    match slot.owned_effects.pop() {
      Some(eff_id) => self.dispose_effect_internal(eff_id)
      None => break
    }
  }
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
      slot.subscribers.clear()
      { index: idx, gen: slot.gen, }
    }
    None => {
      let idx = self.signals.length()
      let gen = 1
      self.signals.push({ alive: true, gen, kind, owner, subscribers: [], })
      { index: idx, gen, }
    }
  }
  match kind {
    Atom => {
      self.active_atoms += 1
      self.created_atoms += 1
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
/// Idempotently disposes a signal slot (Atom or custom signal), removing all
/// attached dependency edges and updating `RetainedDiagnostics`. Safe no-op on
/// stale or already-disposed handles.
pub fn Runtime::dispose_signal(self : Runtime, id : SignalId) -> Unit {
  if !self.is_signal_alive(id) {
    return
  }
  let slot = self.signals[id.index]
  slot.alive = false
  slot.gen += 1
  match slot.kind {
    Atom => self.active_atoms -= 1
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
  // Remove all edges attached to this signal (single-writer symmetry).
  while slot.subscribers.length() > 0 {
    match slot.subscribers.pop() {
      Some(sub_id) => {
        self.active_edges -= 1
        match sub_id.to_effect_id() {
          Some(eff_id) =>
            if self.is_effect_alive(eff_id) {
              ignore(remove_first(self.effect_deps[eff_id.index], id))
            }
          None => ()
        }
      }
      None => break
    }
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
  let sub = self.tracking_stack[len - 1]
  ignore(self.add_edge(id, sub))
}

///|
/// Notifies all live subscribers currently attached to `id`. Safe no-op on
/// stale or disposed signal handles.
pub fn Runtime::notify_signal(self : Runtime, id : SignalId) -> Unit {
  if !self.is_signal_alive(id) {
    return
  }
  let subs = self.signals[id.index].subscribers
  if subs.length() == 0 {
    return
  }
  let snapshot = subs.copy()
  for i = 0; i < snapshot.length(); i = i + 1 {
    match snapshot[i].to_effect_id() {
      Some(eff_id) =>
        if self.is_effect_alive(eff_id) {
          match self.effect_on_notify[eff_id.index] {
            Some(cb) => cb()
            None => ()
          }
        }
      None => ()
    }
  }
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
      self.effect_deps[eff_id.index].push(sig_id)
      self.active_edges += 1
      self.created_edges += 1
      true
    }
    None => false
  }
}

///|
/// Internal helper for disposing an effect slot, clearing its closure and all
/// dependency edges, incrementing generation, and recycling its slot.
fn Runtime::dispose_effect_internal(self : Runtime, id : EffectId) -> Unit {
  if !self.is_effect_alive(id) {
    return
  }
  let idx = id.index
  self.effect_alive[idx] = false
  self.effect_gen[idx] += 1
  self.effect_on_notify[idx] = None
  self.active_effects -= 1
  match self.effect_owner[idx] {
    Some(scope_id) => {
      self.effect_owner[idx] = None
      if self.is_scope_alive(scope_id) {
        ignore(remove_first(self.scopes[scope_id.index].owned_effects, id))
      }
    }
    None => ()
  }
  let sub_id = SubscriberId::from_effect(id)
  let deps = self.effect_deps[idx]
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
  self.free_effects.push(idx)
}
