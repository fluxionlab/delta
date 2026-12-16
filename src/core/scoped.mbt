///|
priv struct ScopedCellState[T] {
  mut val : T?
}

///|
/// Scope-bound mutable value container that automatically clears its stored
/// value to `None` when its bound `OwnerScope` is disposed.
///
/// Designed to break Perceus reference-counting cycles on the MoonBit Native
/// backend (for example, component structs holding callbacks that capture the
/// component via a `ScopedCell`).
///
/// The registered `on_cleanup` closure captures only an internal value box
/// (`ScopedCellState[T]`) without holding a back-reference to `Runtime` or
/// `ScopedCell[T]`, preventing implicit `Runtime <-> ScopedCell` reference
/// cycles. Subsequent `set` and `clear` calls mutate the value box in place
/// without pushing additional cleanup callbacks (`O(1)` cleanup footprint).
///
/// Lifetime note: each `ScopedCell::new` or `ScopedCell::empty` call registers
/// one cleanup entry on its bound `OwnerScope` that lives until that scope is
/// disposed. Long-lived scopes should reuse a `ScopedCell` in place via `set` /
/// `clear`, while dynamically added/removed items (such as list rows or routed
/// views) should bind per-item child `OwnerScope`s rather than allocating
/// transient cells in an unbounded loop on a never-disposed root scope.
pub struct ScopedCell[T] {
  priv rt : Runtime
  priv scope_idx : Int32
  priv scope_gen : Int32
  priv state : ScopedCellState[T]
}

///|
fn[T] ScopedCell::create(
  rt : Runtime,
  initial : T?,
  owner : OwnerScope?,
) -> ScopedCell[T] {
  let scope_idx = rt.resolve_active_scope_idx(owner)
  if scope_idx < 0 {
    return { rt, scope_idx: -1, scope_gen: 0, state: { val: None, }, }
  }
  let scope_gen = rt.scopes[scope_idx].gen
  let state : ScopedCellState[T] = { val: initial, }
  rt.scopes[scope_idx].push_cleanup(fn() { state.val = None })
  { rt, scope_idx, scope_gen, state, }
}

///|
/// Creates a `ScopedCell[T]` initialized with `value` and bound to `owner`, or
/// to the currently active scope when `owner` is omitted.
///
/// Uses the same strict liveness rules as `Runtime::try_create_child_scope`:
/// an explicit `owner` must belong to `rt` and be active (alive and not
/// `DISPOSING`, with matching generation) and never falls back to the current
/// scope. When no active scope is resolved, returns an inactive empty cell
/// without retaining `value` or registering any cleanup.
pub fn[T] ScopedCell::new(
  rt : Runtime,
  value : T,
  owner? : OwnerScope,
) -> ScopedCell[T] {
  ScopedCell::create(rt, Some(value), owner)
}

///|
/// Creates an initially empty `ScopedCell[T]` bound to `owner`, or to the
/// currently active scope when `owner` is omitted.
///
/// When bound to an active scope, `is_alive()` returns `true` and subsequent
/// `set` calls populate the cell without registering additional cleanups. When
/// no active scope is resolved, returns an inactive cell that rejects `set`.
pub fn[T] ScopedCell::empty(rt : Runtime, owner? : OwnerScope) -> ScopedCell[T] {
  ScopedCell::create(rt, None, owner)
}

///|
/// Returns `true` if the bound `OwnerScope` is still active (alive and not
/// currently disposing).
pub fn[T] ScopedCell::is_alive(self : ScopedCell[T]) -> Bool {
  self.scope_idx >= 0 &&
  self.rt.is_scope_active_raw(self.scope_idx, self.scope_gen)
}

///|
/// Returns the currently stored value if the bound scope is still active, or
/// `None` otherwise (clearing any lingering reference immediately if the bound
/// scope has entered `DISPOSING` or been disposed).
pub fn[T] ScopedCell::get(self : ScopedCell[T]) -> T? {
  if !self.is_alive() {
    self.state.val = None
    return None
  }
  self.state.val
}

///|
/// Replaces the stored value with `value` and returns `true` if the bound scope
/// is still active. Otherwise clears any lingering reference, refuses to retain
/// `value`, and returns `false`.
pub fn[T] ScopedCell::set(self : ScopedCell[T], value : T) -> Bool {
  if !self.is_alive() {
    self.state.val = None
    return false
  }
  self.state.val = Some(value)
  true
}

///|
/// Idempotently clears the stored value to `None`. While the bound scope
/// remains active, `is_alive()` stays `true` and later `set` calls still
/// succeed.
pub fn[T] ScopedCell::clear(self : ScopedCell[T]) -> Unit {
  self.state.val = None
}

///|
/// Scope-bound unary callback container that automatically drops its closure
/// reference when its bound `OwnerScope` is disposed.
///
/// Shares the exact ownership, `DISPOSING` rejection, and single-cleanup
/// guarantees of `ScopedCell` (reuse in place via `set`/`clear` on long-lived
/// scopes, or bind dynamically created items to per-item child `OwnerScope`s).
/// Safe across reentrant `clear`, `set`, and `dispose` calls from within the
/// callback body.
pub struct ScopedCallback[A, R] {
  priv cell : ScopedCell[(A) -> R]
}

///|
/// Creates a `ScopedCallback[A, R]` initialized with `f` and bound to `owner`,
/// or to the currently active scope when `owner` is omitted.
pub fn[A, R] ScopedCallback::new(
  rt : Runtime,
  f : (A) -> R,
  owner? : OwnerScope,
) -> ScopedCallback[A, R] {
  { cell: ScopedCell::new(rt, f, owner?), }
}

///|
/// Creates an initially empty `ScopedCallback[A, R]` bound to `owner`, or to
/// the currently active scope when `owner` is omitted.
pub fn[A, R] ScopedCallback::empty(
  rt : Runtime,
  owner? : OwnerScope,
) -> ScopedCallback[A, R] {
  { cell: ScopedCell::empty(rt, owner?), }
}

///|
/// Replaces the stored callback with `f` and returns `true` if the bound scope
/// is still active; otherwise clears any lingering closure and returns `false`.
pub fn[A, R] ScopedCallback::set(
  self : ScopedCallback[A, R],
  f : (A) -> R,
) -> Bool {
  self.cell.set(f)
}

///|
/// Idempotently clears the stored callback. While the bound scope remains
/// active, `is_alive()` stays `true` and later `set` calls still succeed.
pub fn[A, R] ScopedCallback::clear(self : ScopedCallback[A, R]) -> Unit {
  self.cell.clear()
}

///|
/// Invokes the stored callback with `arg` and returns `Some(result)` if the
/// bound scope is active and a callback is present; otherwise returns `None`.
pub fn[A, R] ScopedCallback::call(self : ScopedCallback[A, R], arg : A) -> R? {
  match self.cell.get() {
    Some(f) => Some(f(arg))
    None => None
  }
}

///|
/// Returns `true` if the bound `OwnerScope` is still active (alive and not
/// currently disposing).
pub fn[A, R] ScopedCallback::is_alive(self : ScopedCallback[A, R]) -> Bool {
  self.cell.is_alive()
}

///|
/// Scope-bound zero-argument action container that automatically drops its
/// closure reference when its bound `OwnerScope` is disposed.
///
/// Convenience wrapper over `ScopedCell[() -> Unit]` (reuse in place via
/// `set`/`clear` on long-lived scopes, or bind dynamically created items to
/// per-item child `OwnerScope`s). Safe across reentrant `clear`, `set`, and
/// `dispose` calls from within the action body.
pub struct ScopedAction {
  priv cell : ScopedCell[() -> Unit]
}

///|
/// Creates a `ScopedAction` initialized with `f` and bound to `owner`, or to
/// the currently active scope when `owner` is omitted.
pub fn ScopedAction::new(
  rt : Runtime,
  f : () -> Unit,
  owner? : OwnerScope,
) -> ScopedAction {
  { cell: ScopedCell::new(rt, f, owner?), }
}

///|
/// Creates an initially empty `ScopedAction` bound to `owner`, or to the
/// currently active scope when `owner` is omitted.
pub fn ScopedAction::empty(rt : Runtime, owner? : OwnerScope) -> ScopedAction {
  { cell: ScopedCell::empty(rt, owner?), }
}

///|
/// Replaces the stored action with `f` and returns `true` if the bound scope is
/// still active; otherwise clears any lingering closure and returns `false`.
pub fn ScopedAction::set(self : ScopedAction, f : () -> Unit) -> Bool {
  self.cell.set(f)
}

///|
/// Idempotently clears the stored action. While the bound scope remains active,
/// `is_alive()` stays `true` and later `set` calls still succeed.
pub fn ScopedAction::clear(self : ScopedAction) -> Unit {
  self.cell.clear()
}

///|
/// Executes the stored action and returns `true` if the bound scope is active
/// and an action is present; otherwise returns `false`.
pub fn ScopedAction::run(self : ScopedAction) -> Bool {
  match self.cell.get() {
    Some(f) => {
      f()
      true
    }
    None => false
  }
}

///|
/// Returns `true` if the bound `OwnerScope` is still active (alive and not
/// currently disposing).
pub fn ScopedAction::is_alive(self : ScopedAction) -> Bool {
  self.cell.is_alive()
}
