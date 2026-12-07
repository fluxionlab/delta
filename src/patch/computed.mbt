///|
/// Tracking context passed to `PatchableComputed`'s `compute` and
/// `apply_patch` callbacks.
///
/// All channel subscriptions, auxiliary fallback/patch-mapping effects, and
/// `on_cleanup` callbacks registered through this context attach to the
/// current evaluation scope (`depth = own_scope.depth + 1`), ensuring they
/// sort strictly before the main driver effect (`depth = own_scope.depth + 2`)
/// and are deterministically torn down before every full recomputation or
/// upon disposal.
pub struct PatchTrackContext[P] {
  priv rt : @core.Runtime
  priv eval_scope : @core.OwnerScope
  priv main_effect_id : @core.EffectId
  priv trigger_sig : @core.SignalId
  priv pending : PendingPatches[P]
  priv needs_full : Ref[Bool]
}

///|
/// Subscribes to an upstream `PatchChannel[U]`, mapping incoming patches via
/// `map_patch` into this computation's patch type `P`.
pub fn[P, U] PatchTrackContext::track_channel(
  self : PatchTrackContext[P],
  ch : PatchChannel[U],
  map_patch : (U) -> P,
) -> Unit {
  if !physical_equal(self.rt, ch.rt) {
    abort("PatchChannel belongs to a different Runtime")
  }
  if !self.eval_scope.is_alive() ||
    !self.rt.is_effect_alive(self.main_effect_id) ||
    !ch.is_alive() {
    return
  }
  let pending = self.pending
  let needs_full = self.needs_full
  let token = ch.subscribe_raw(fn(u) {
    if !needs_full.val {
      pending.push(map_patch(u))
    }
  })
  let subs = ch.subs
  self.eval_scope.on_cleanup(fn() { remove_patch_sub(subs, token) })
  self.rt.manual_track(self.main_effect_id, ch.signal_id)
}

///|
/// Subscribes to an upstream `PatchChannel[P]` of the same patch type `P`.
pub fn[P] PatchTrackContext::track_channel_same(
  self : PatchTrackContext[P],
  ch : PatchChannel[P],
) -> Unit {
  self.track_channel(ch, fn(p) { p })
}

///|
/// Subscribes to a non-patch `@core.SignalId` such that any change marks this
/// computation for a full recomputation (skipping stale `apply_patch` runs in
/// the same `batch`).
pub fn[P] PatchTrackContext::track_signal_fallback(
  self : PatchTrackContext[P],
  sig : @core.SignalId,
) -> Unit {
  if !self.eval_scope.is_alive() ||
    !self.rt.is_effect_alive(self.main_effect_id) ||
    !self.rt.is_signal_alive(sig) {
    return
  }
  let rt = self.rt
  let trigger_sig = self.trigger_sig
  let needs_full = self.needs_full
  let pending = self.pending
  self.eval_scope.with_scope(fn() {
    let fb_eff = rt.create_manual_effect(fn() {
      needs_full.val = true
      pending.clear()
      rt.notify_signal(trigger_sig)
    })
    rt.manual_track(fb_eff, sig)
  })
}

///|
/// Subscribes to a `@core.Atom[V]` as a fallback dependency. Safe no-op for
/// `Fixed`, `Lazy`, or disposed atoms.
pub fn[P, V] PatchTrackContext::track_atom_fallback(
  self : PatchTrackContext[P],
  atom : @core.Atom[V],
) -> Unit {
  match atom.id() {
    Some(sig) => self.track_signal_fallback(sig)
    None => ()
  }
}

///|
/// Subscribes to a `@core.Computed[V]` as a fallback dependency.
pub fn[P, V] PatchTrackContext::track_computed_fallback(
  self : PatchTrackContext[P],
  comp : @core.Computed[V],
) -> Unit {
  self.track_signal_fallback(comp.id())
}

///|
/// Subscribes to a `@core.SignalId` and translates its notifications into a
/// structured patch via `make_patch` (executed untracked), coalescing with
/// concurrent `PatchChannel` updates in the same `batch`.
pub fn[P] PatchTrackContext::track_signal_with(
  self : PatchTrackContext[P],
  sig : @core.SignalId,
  make_patch : () -> P,
) -> Unit {
  if !self.eval_scope.is_alive() ||
    !self.rt.is_effect_alive(self.main_effect_id) ||
    !self.rt.is_signal_alive(sig) {
    return
  }
  let rt = self.rt
  let trigger_sig = self.trigger_sig
  let needs_full = self.needs_full
  let pending = self.pending
  self.eval_scope.with_scope(fn() {
    let eff = rt.create_manual_effect(fn() {
      if needs_full.val {
        return
      }
      rt.enter_untrack()
      let p = make_patch()
      rt.exit_untrack()
      if !needs_full.val {
        pending.push(p)
        rt.notify_signal(trigger_sig)
      }
    })
    rt.manual_track(eff, sig)
  })
}

///|
/// Subscribes to a `@core.Atom[V]` and translates its notifications into a
/// structured patch via `make_patch`. Safe no-op for `Fixed`/`Lazy`/disposed
/// atoms.
pub fn[P, V] PatchTrackContext::track_atom_with(
  self : PatchTrackContext[P],
  atom : @core.Atom[V],
  make_patch : () -> P,
) -> Unit {
  match atom.id() {
    Some(sig) => self.track_signal_with(sig, make_patch)
    None => ()
  }
}

///|
/// Subscribes to a `@core.Computed[V]` and translates its notifications into a
/// structured patch via `make_patch`.
pub fn[P, V] PatchTrackContext::track_computed_with(
  self : PatchTrackContext[P],
  comp : @core.Computed[V],
  make_patch : () -> P,
) -> Unit {
  self.track_signal_with(comp.id(), make_patch)
}

///|
/// Registers a cleanup callback on the current evaluation scope. Executes in
/// LIFO order before the next full recomputation or upon disposal.
pub fn[P] PatchTrackContext::on_cleanup(
  self : PatchTrackContext[P],
  cb : () -> Unit,
) -> Unit {
  self.eval_scope.on_cleanup(cb)
}

///|
/// Returns the current evaluation `OwnerScope` (allowing callers to attach
/// per-item child scopes or nested derived nodes).
pub fn[P] PatchTrackContext::scope(
  self : PatchTrackContext[P],
) -> @core.OwnerScope {
  self.eval_scope
}

///|
/// Returns the `@core.Runtime` owning this computation.
pub fn[P] PatchTrackContext::runtime(
  self : PatchTrackContext[P],
) -> @core.Runtime {
  self.rt
}

///|
priv struct PatchState[T, P] {
  mut value : T?
  mut phase : PatchPhase
  mut eval_scope : @core.OwnerScope?
  mut cached_ctx : PatchTrackContext[P]?
  pending : PendingPatches[P]
  needs_full : Ref[Bool]
}

///|
/// Two-phase incremental derived computation (`FullRecompute` -> `Patch`).
///
/// Builds its initial value and dependency graph via `compute(ctx)`, then
/// transitions to `Patch` phase where batched upstream patches are delivered
/// in order to `apply_patch(ctx, current, patches)`. Returning
/// `PatchOutcome::FallbackFullRecompute`, triggering a fallback dependency, or
/// calling `force_recompute()` tears down the current evaluation scope, clears
/// stale dependencies, and rebuilds cleanly via `compute(ctx)`.
pub struct PatchableComputed[T, P] {
  priv rt : @core.Runtime
  priv own_scope : @core.OwnerScope
  priv output_sig : @core.SignalId
  priv trigger_sig : @core.SignalId
  priv state : PatchState[T, P]
}

///|
/// Creates a `PatchableComputed[T, P]` attached to the currently active
/// `OwnerScope` (if any), synchronously running `compute(ctx)` once to build
/// the initial value and transition to `PatchPhase::Patch`.
pub fn[T, P] PatchableComputed::new(
  rt : @core.Runtime,
  compute~ : (PatchTrackContext[P]) -> T,
  apply_patch~ : (PatchTrackContext[P], T, Array[P]) -> PatchOutcome[T],
  on_replace? : (T, T) -> Unit,
  scheduler? : &@core.Scheduler,
) -> PatchableComputed[T, P] {
  let own_scope = rt.create_scope()
  let own_scope_id = own_scope.id()
  let state : PatchState[T, P] = {
    value: None,
    phase: FullRecompute,
    eval_scope: None,
    cached_ctx: None,
    pending: PendingPatches::new(),
    needs_full: Ref(false),
  }
  own_scope.on_cleanup(fn() {
    state.eval_scope = None
    state.cached_ctx = None
    state.pending.clear()
    state.needs_full.val = false
  })
  let output_sig = own_scope.with_scope(fn() { rt.create_custom_signal() })
  let trigger_sig = own_scope.with_scope(fn() { rt.create_custom_signal() })
  // Depth hierarchy:
  //   own_scope (d+1)
  //     ├── eval_scope (d+2)        <-- fallback & patch-mapping helper effects
  //     └── driver_scope (d+2)
  //           └── driver_inner (d+3) <-- main_effect (always runs after eval_scope helpers)
  let driver_inner = own_scope.with_scope(fn() {
    let driver_scope = rt.create_scope()
    driver_scope.with_scope(fn() { rt.create_scope() })
  })
  let main_effect_ref : Ref[@core.EffectId?] = Ref(None)
  let run_full = fn(is_initial : Bool) -> Unit {
    let main_effect_id = match main_effect_ref.val {
      Some(eid) => eid
      None => return
    }
    if !rt.is_scope_alive(own_scope_id) || !rt.is_effect_alive(main_effect_id) {
      return
    }
    state.phase = FullRecompute
    // Block stale patch pushes while old_eval_scope cleanups execute.
    state.needs_full.val = true
    state.pending.clear()
    let old_eval = state.eval_scope
    state.eval_scope = None
    match old_eval {
      Some(es) => es.dispose()
      None => ()
    }
    // A cleanup callback inside old_eval may have disposed this computation.
    if !rt.is_scope_alive(own_scope_id) || !rt.is_effect_alive(main_effect_id) {
      state.pending.clear()
      state.needs_full.val = false
      return
    }
    rt.clear_effect_deps(main_effect_id)
    rt.manual_track(main_effect_id, trigger_sig)
    state.pending.clear()
    state.needs_full.val = false
    let new_eval = own_scope.with_scope(fn() { rt.create_scope() })
    state.eval_scope = Some(new_eval)
    let ctx : PatchTrackContext[P] = {
      rt,
      eval_scope: new_eval,
      main_effect_id,
      trigger_sig,
      pending: state.pending,
      needs_full: state.needs_full,
    }
    state.cached_ctx = Some(ctx)
    rt.enter_untrack()
    rt.enter_scope(new_eval)
    let next = compute(ctx)
    rt.exit_scope()
    rt.exit_untrack()
    if !rt.is_scope_alive(own_scope_id) {
      // Preserve initial value if compute disposed self on initial construction
      // so peek()/get() remains total.
      if state.value is None {
        state.value = Some(next)
      }
      return
    }
    let prev = state.value
    state.value = Some(next)
    state.phase = Patch
    if !is_initial {
      match (on_replace, prev) {
        (Some(cb), Some(old_val)) => rt.untrack(fn() { cb(old_val, next) })
        _ => ()
      }
      if rt.is_signal_alive(output_sig) {
        rt.notify_signal(output_sig)
      }
    } else if (!state.pending.is_empty() || state.needs_full.val) &&
      rt.is_scope_alive(own_scope_id) {
      rt.notify_signal(trigger_sig)
    }
  }
  let main_effect_id = driver_inner.with_scope(fn() {
    rt.create_manual_effect(scheduler?, fn() {
      let eid = match main_effect_ref.val {
        Some(id) => id
        None => return
      }
      if !rt.is_scope_alive(own_scope_id) || !rt.is_effect_alive(eid) {
        return
      }
      let cur_val = match state.value {
        Some(v) => v
        None => return
      }
      // Short-circuit residual wave notifications when nothing is pending.
      if !state.needs_full.val && state.pending.is_empty() {
        return
      }
      if state.needs_full.val || state.phase == FullRecompute {
        run_full(false)
        return
      }
      let cur_eval = match state.eval_scope {
        Some(es) =>
          if es.is_alive() {
            es
          } else {
            run_full(false)
            return
          }
        None => {
          run_full(false)
          return
        }
      }
      let patches = match state.pending.buf {
        None => return
        Some(ps) => {
          state.pending.buf = None
          let len = ps.length()
          state.pending.hint_cap = if len > 256 { 256 } else { len }
          ps
        }
      }
      let ctx = match state.cached_ctx {
        Some(c) => c
        None => {
          let c : PatchTrackContext[P] = {
            rt,
            eval_scope: cur_eval,
            main_effect_id: eid,
            trigger_sig,
            pending: state.pending,
            needs_full: state.needs_full,
          }
          state.cached_ctx = Some(c)
          c
        }
      }
      rt.enter_untrack()
      rt.enter_scope(cur_eval)
      let outcome = apply_patch(ctx, cur_val, patches)
      rt.exit_scope()
      rt.exit_untrack()
      if !rt.is_scope_alive(own_scope_id) {
        return
      }
      match outcome {
        Applied(next) => {
          state.value = Some(next)
          if rt.has_subscribers(output_sig) {
            rt.notify_signal(output_sig)
          }
        }
        Unchanged => ()
        FallbackFullRecompute => run_full(false)
      }
    })
  })
  main_effect_ref.val = Some(main_effect_id)
  run_full(true)
  { rt, own_scope, output_sig, trigger_sig, state, }
}

///|
/// Reads the current value, recording a dependency edge on `output_sig` when
/// called inside an active tracking frame.
pub fn[T, P] PatchableComputed::get(self : PatchableComputed[T, P]) -> T {
  if self.rt.is_signal_alive(self.output_sig) && self.rt.is_tracking() {
    self.rt.track_signal(self.output_sig)
  }
  self.peek()
}

///|
/// Reads the current cached value without tracking any dependency.
pub fn[T, P] PatchableComputed::peek(self : PatchableComputed[T, P]) -> T {
  match self.state.value {
    Some(v) => v
    None => abort("PatchableComputed is uninitialized")
  }
}

///|
/// Untracked read alias matching `Atom::raw` / `Computed::raw`.
pub fn[T, P] PatchableComputed::raw(self : PatchableComputed[T, P]) -> T {
  self.peek()
}

///|
/// Returns the current phase (`FullRecompute` or `Patch`).
pub fn[T, P] PatchableComputed::phase(
  self : PatchableComputed[T, P],
) -> PatchPhase {
  self.state.phase
}

///|
/// Returns the output `@core.SignalId` notified whenever this computation's
/// value changes (via `Applied` or full recomputation).
pub fn[T, P] PatchableComputed::signal_id(
  self : PatchableComputed[T, P],
) -> @core.SignalId {
  self.output_sig
}

///|
/// Returns the `OwnerScope` owning this `PatchableComputed`.
pub fn[T, P] PatchableComputed::scope(
  self : PatchableComputed[T, P],
) -> @core.OwnerScope {
  self.own_scope
}

///|
/// Returns the `@core.Runtime` owning this `PatchableComputed`.
pub fn[T, P] PatchableComputed::runtime(
  self : PatchableComputed[T, P],
) -> @core.Runtime {
  self.rt
}

///|
/// Returns `true` if this `PatchableComputed` is still alive.
pub fn[T, P] PatchableComputed::is_alive(
  self : PatchableComputed[T, P],
) -> Bool {
  self.own_scope.is_alive()
}

///|
/// Discards any queued patches and schedules a full recomputation (executes
/// synchronously when outside a `batch` and using the default sync scheduler,
/// or coalesces inside an active `batch` / custom `Scheduler`). Safe no-op
/// when already disposed.
pub fn[T, P] PatchableComputed::force_recompute(
  self : PatchableComputed[T, P],
) -> Unit {
  if !self.is_alive() {
    return
  }
  self.state.needs_full.val = true
  self.state.pending.clear()
  self.rt.notify_signal(self.trigger_sig)
}

///|
/// Idempotently disposes this `PatchableComputed`, tearing down its
/// `eval_scope`, channel subscriptions, auxiliary effects, driver effect, and
/// signals.
pub fn[T, P] PatchableComputed::dispose(self : PatchableComputed[T, P]) -> Unit {
  self.own_scope.dispose()
}
