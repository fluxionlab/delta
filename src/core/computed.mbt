///|
/// Context passed into option-configured `Computed` (and effect) evaluators,
/// exposing cleanup registration and child scope collection controls bound to
/// the current evaluation scope.
pub struct TrackContext {
  priv rt : Runtime
  priv eval_scope : ScopeId
}

///|
/// Registers a cleanup callback on this evaluation's scope. Executed in LIFO
/// order right before the next recomputation or upon disposal.
pub fn TrackContext::on_cleanup(self : TrackContext, cb : () -> Unit) -> Unit {
  if self.rt.is_scope_active(self.eval_scope) {
    self.rt.scopes[self.eval_scope.index].push_cleanup(cb)
  }
}

///|
/// Pauses automatic child collection on the current scope stack frame.
pub fn TrackContext::pause_collect_child(self : TrackContext) -> Unit {
  self.rt.pause_collect_child()
}

///|
/// Resumes automatic child collection on the current scope stack frame.
pub fn TrackContext::resume_collect_child(self : TrackContext) -> Unit {
  self.rt.resume_collect_child()
}

///|
/// Returns the generational `ScopeId` of this evaluation's scope.
pub fn TrackContext::scope_id(self : TrackContext) -> ScopeId {
  self.eval_scope
}

///|
/// Derived reactive value backed by a generational `SignalId` slot in
/// `Runtime`, with automatic dependency tracking, dynamic branch pruning,
/// glitch-free Kahn topological propagation, early cutoff, cycle detection,
/// and deterministic `OwnerScope` cleanup.
pub struct Computed[T] {
  priv rt : Runtime
  priv idx : Int32
  priv gen : Int32
  priv cell : Ref[T]
}

///|
/// Creates a `Computed[T]` using `Eq::equal` for early-cutoff comparison.
/// Synchronously evaluates `getter` once to establish initial value and
/// dependencies, and attaches to the currently active `OwnerScope`, if any.
pub fn[T : Eq] Computed::new(rt : Runtime, getter : () -> T) -> Computed[T] {
  Computed::new_with_eq(rt, getter, fn(a, b) { a == b })
}

///|
/// Creates a `Computed[T]` using a custom equality predicate `eq` for early
/// cutoff. Synchronously evaluates `getter` once and attaches to the active
/// `OwnerScope`, if any.
pub fn[T] Computed::new_with_eq(
  rt : Runtime,
  getter : () -> T,
  eq : (T, T) -> Bool,
) -> Computed[T] {
  let idx = rt.alloc_signal_idx(KIND_COMPUTED)
  let gen = rt.signals[idx].gen
  let initial = rt.eval_computed_initial_plain_raw(idx, gen, getter)
  let cell = Ref(initial)
  if rt.is_signal_alive_raw(idx, gen) {
    match rt.signals[idx].comp {
      Some(c) =>
        c.eval_fn = Some(fn() {
          let next = getter()
          if !rt.is_signal_alive_raw(idx, gen) {
            return false
          }
          if eq(cell.val, next) {
            false
          } else {
            cell.val = next
            true
          }
        })
      None => ()
    }
  }
  { rt, idx, gen, cell, }
}

///|
/// Creates a `Computed[T]` with a custom equality predicate `eq`, optional
/// custom `scheduler`, and `TrackContext` passed to `getter`.
pub fn[T] Computed::new_with_options(
  rt : Runtime,
  eq~ : (T, T) -> Bool,
  scheduler? : &Scheduler,
  getter : (TrackContext) -> T,
) -> Computed[T] {
  let idx = rt.alloc_signal_idx(KIND_COMPUTED)
  let gen = rt.signals[idx].gen
  match rt.signals[idx].comp {
    Some(c) => c.scheduler = scheduler
    None => ()
  }
  let initial = rt.eval_computed_initial_raw(idx, gen, getter)
  let cell = Ref(initial)
  if rt.is_signal_alive_raw(idx, gen) {
    match rt.signals[idx].comp {
      Some(c) =>
        c.eval_fn = Some(fn() {
          if c.eval_scope_idx < 0 {
            return false
          }
          let eval_scope : ScopeId = {
            index: c.eval_scope_idx,
            gen: c.eval_scope_gen,
          }
          let next = getter({ rt, eval_scope, })
          if !rt.is_signal_alive_raw(idx, gen) {
            return false
          }
          if eq(cell.val, next) {
            false
          } else {
            cell.val = next
            true
          }
        })
      None => ()
    }
  }
  { rt, idx, gen, cell, }
}

///|
/// Reads the current value, pulling upstream if needed during a synchronous
/// wave and recording a dependency edge when called inside a tracking frame.
/// Raises `CoreError::CyclicDependency` if a direct or indirect dependency
/// cycle is detected.
pub fn[T] Computed::try_get(self : Computed[T]) -> T raise CoreError {
  self.rt.prepare_computed_read_raw(self.idx, self.gen)
  self.cell.val
}

///|
/// Reads the current value with dependency tracking and on-demand pull.
/// Aborts if a direct or indirect dependency cycle is detected.
pub fn[T] Computed::get(self : Computed[T]) -> T {
  self.rt.prepare_computed_read_abort_raw(self.idx, self.gen)
  self.cell.val
}

///|
/// Reads the cached value without tracking any dependency edge or triggering
/// recomputation.
pub fn[T] Computed::peek(self : Computed[T]) -> T {
  self.cell.val
}

///|
/// Untracked cached read alias matching `data0`'s `.raw` semantics.
pub fn[T] Computed::raw(self : Computed[T]) -> T {
  self.peek()
}

///|
/// Returns the generational Arena `SignalId` backing this `Computed`.
pub fn[T] Computed::id(self : Computed[T]) -> SignalId {
  { index: self.idx, gen: self.gen, }
}

///|
/// Returns `true` if this `Computed`'s Arena slot is still alive.
pub fn[T] Computed::is_alive(self : Computed[T]) -> Bool {
  self.rt.is_signal_alive_raw(self.idx, self.gen)
}

///|
/// Idempotently disposes this `Computed`, executing its LIFO `on_cleanup`
/// callbacks, disposing its evaluation scope, clearing closures, and detaching
/// all incoming and outgoing dependency edges.
pub fn[T] Computed::dispose(self : Computed[T]) -> Unit {
  self.rt.dispose_signal_raw(self.idx, self.gen)
}
