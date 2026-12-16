///|
/// Hierarchical ownership scope handle backed by a `ScopeId` slot in `Runtime`.
///
/// Disposing an `OwnerScope` deterministically detaches from its parent,
/// recursively disposes all child scopes (reverse order), runs registered
/// `on_cleanup` callbacks in LIFO order, and disposes all owned effects and
/// signals.
pub struct OwnerScope {
  priv rt : Runtime
  priv idx : Int32
  priv gen : Int32
}

///|
/// Creates a new `OwnerScope`, attached to the currently active owner scope
/// unless detached or child collection is paused.
pub fn Runtime::create_scope(self : Runtime) -> OwnerScope {
  let parent_idx = self.active_owner_scope_idx()
  let parent_gen = if parent_idx >= 0 { self.scopes[parent_idx].gen } else { 0 }
  let idx = self.alloc_scope_idx(parent_idx, parent_gen)
  { rt: self, idx, gen: self.scopes[idx].gen, }
}

///|
fn Runtime::resolve_active_scope_idx(
  self : Runtime,
  owner : OwnerScope?,
) -> Int32 {
  match owner {
    Some(parent) =>
      if physical_equal(self, parent.rt) &&
        self.is_scope_active_raw(parent.idx, parent.gen) {
        parent.idx
      } else {
        -1
      }
    None => self.current_scope_idx()
  }
}

///|
/// Creates a child of `owner`, or of the current scope when `owner` is omitted.
/// Returns `None` without allocating a child if the parent is missing, foreign,
/// stale, disposed, or disposing. An explicit owner never falls back to the
/// current scope. Only the omitted-owner form materializes a lazy parent.
///
/// Like `on_cleanup`, this requests ownership even during `pause_collect_child`,
/// when `create_scope` would create a detached scope. The child can be disposed
/// early or left for the parent to dispose.
pub fn Runtime::try_create_child_scope(
  self : Runtime,
  owner? : OwnerScope,
) -> OwnerScope? {
  let parent_idx = self.resolve_active_scope_idx(owner)
  if parent_idx < 0 {
    return None
  }
  let idx = self.alloc_scope_idx(parent_idx, self.scopes[parent_idx].gen)
  Some({ rt: self, idx, gen: self.scopes[idx].gen, })
}

///|
/// Creates a new detached root `OwnerScope` with no parent, regardless of the
/// currently active owner scope.
pub fn Runtime::create_detached_scope(self : Runtime) -> OwnerScope {
  let idx = self.alloc_scope_idx(-1, 0)
  { rt: self, idx, gen: self.scopes[idx].gen, }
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
  self.push_scope_frame_raw(scope.idx, scope.gen)
  defer self.pop_scope_frame()
  f()
}

///|
/// Runs `f` with no active owner scope so created scopes, atoms, and signals
/// are detached (unowned), restoring the previous scope stack frame on exit.
pub fn[T] Runtime::without_owner(
  self : Runtime,
  f : () -> T raise?,
) -> T raise? {
  self.push_scope_frame_raw(-1, 0)
  defer self.pop_scope_frame()
  f()
}

///|
/// Pauses automatic child collection on the current scope frame (nestable).
/// While paused, `create_scope` and new signals/effects are detached from the
/// current scope. Explicit requests via `try_create_child_scope` and `on_cleanup`
/// still attach. Nested `with_scope` frames collect their own children normally.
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
  let sidx = self.current_scope_idx()
  if sidx >= 0 {
    self.scopes[sidx].push_cleanup(cb)
  }
}

///|
/// Returns the underlying generational `ScopeId`.
pub fn OwnerScope::id(self : OwnerScope) -> ScopeId {
  { index: self.idx, gen: self.gen, }
}

///|
/// Returns `true` if this scope is still alive in its `Runtime`.
pub fn OwnerScope::is_alive(self : OwnerScope) -> Bool {
  self.rt.is_scope_alive_raw(self.idx, self.gen)
}

///|
/// Registers a cleanup callback on this scope to execute in LIFO order upon
/// `dispose`. Safe no-op if this scope has already been disposed or is
/// currently disposing.
pub fn OwnerScope::on_cleanup(self : OwnerScope, cb : () -> Unit) -> Unit {
  if self.rt.is_scope_active_raw(self.idx, self.gen) {
    self.rt.scopes[self.idx].push_cleanup(cb)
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
  self.rt.dispose_scope_raw(self.idx, self.gen)
}
