///|
/// Hierarchical ownership scope handle backed by a `ScopeId` slot in `Runtime`.
///
/// Disposing an `OwnerScope` deterministically detaches from its parent,
/// recursively disposes all child scopes (reverse order), runs registered
/// `on_cleanup` callbacks in LIFO order, and disposes all owned effects and
/// signals.
pub struct OwnerScope {
  priv rt : Runtime
  priv id : ScopeId
}

///|
/// Creates a new `OwnerScope`, attached to the currently active owner scope
/// unless detached or child collection is paused.
pub fn Runtime::create_scope(self : Runtime) -> OwnerScope {
  let parent = self.active_owner_scope()
  let id = self.alloc_scope(parent)
  { rt: self, id, }
}

///|
/// Creates a new detached root `OwnerScope` with no parent, regardless of the
/// currently active owner scope.
pub fn Runtime::create_detached_scope(self : Runtime) -> OwnerScope {
  let id = self.alloc_scope(None)
  { rt: self, id, }
}

///|
/// Runs `f` with `scope` bound as the active owner scope, restoring the
/// previous scope stack frame on exit (including when `f` raises).
pub fn[T] Runtime::with_scope(
  self : Runtime,
  scope : OwnerScope,
  f : () -> T raise?,
) -> T raise? {
  if !physical_equal(self, scope.rt) {
    abort("OwnerScope belongs to a different Runtime")
  }
  self.scope_stack.push({ scope: Some(scope.id), paused: 0, })
  defer ignore(self.scope_stack.pop())
  f()
}

///|
/// Runs `f` with no active owner scope so created scopes, atoms, and signals
/// are detached (unowned), restoring the previous scope stack frame on exit.
pub fn[T] Runtime::without_owner(
  self : Runtime,
  f : () -> T raise?,
) -> T raise? {
  self.scope_stack.push({ scope: None, paused: 0, })
  defer ignore(self.scope_stack.pop())
  f()
}

///|
/// Pauses automatic child collection on the current scope frame (nestable).
/// While paused, newly created scopes/signals/effects are detached from the
/// current scope, while nested `with_scope` frames still collect their own
/// children normally.
pub fn Runtime::pause_collect_child(self : Runtime) -> Unit {
  let len = self.scope_stack.length()
  if len > 0 {
    self.scope_stack[len - 1].paused += 1
  }
}

///|
/// Resumes automatic child collection on the current scope frame. Safe no-op
/// if not currently paused.
pub fn Runtime::resume_collect_child(self : Runtime) -> Unit {
  let len = self.scope_stack.length()
  if len > 0 && self.scope_stack[len - 1].paused > 0 {
    self.scope_stack[len - 1].paused -= 1
  }
}

///|
/// Registers a cleanup callback on the currently active live `OwnerScope`.
/// Safe no-op if there is no active live scope.
pub fn Runtime::on_cleanup(self : Runtime, cb : () -> Unit) -> Unit {
  match self.current_scope() {
    Some(scope_id) => self.scopes[scope_id.index].cleanups.push(cb)
    None => ()
  }
}

///|
/// Returns the underlying generational `ScopeId`.
pub fn OwnerScope::id(self : OwnerScope) -> ScopeId {
  self.id
}

///|
/// Returns `true` if this scope is still alive in its `Runtime`.
pub fn OwnerScope::is_alive(self : OwnerScope) -> Bool {
  self.rt.is_scope_alive(self.id)
}

///|
/// Registers a cleanup callback on this scope to execute in LIFO order upon
/// `dispose`. Safe no-op if this scope has already been disposed or is
/// currently disposing.
pub fn OwnerScope::on_cleanup(self : OwnerScope, cb : () -> Unit) -> Unit {
  if self.rt.is_scope_active(self.id) {
    self.rt.scopes[self.id.index].cleanups.push(cb)
  }
}

///|
/// Runs `f` with `self` bound as the active owner scope.
pub fn[T] OwnerScope::with_scope(
  self : OwnerScope,
  f : () -> T raise?,
) -> T raise? {
  self.rt.with_scope(self, f)
}

///|
/// Idempotently disposes this scope and all owned descendants, cleanups,
/// effects, and signals.
pub fn OwnerScope::dispose(self : OwnerScope) -> Unit {
  self.rt.dispose_scope(self.id)
}
