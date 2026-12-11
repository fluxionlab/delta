///|
/// Handle to a reactive effect (`autorun`, `once`, or `on_change`) backed by a
/// generational `EffectId` slot in `Runtime`.
pub struct EffectHandle {
  priv rt : Runtime
  priv idx : Int32
  priv gen : Int32
}

///|
/// Returns the underlying generational `EffectId`.
pub fn EffectHandle::id(self : EffectHandle) -> EffectId {
  { index: self.idx, gen: self.gen, }
}

///|
/// Returns `true` if this effect is still alive in its `Runtime`.
pub fn EffectHandle::is_alive(self : EffectHandle) -> Bool {
  self.rt.is_effect_alive_raw(self.idx, self.gen)
}

///|
/// Idempotently disposes this effect, running its LIFO `on_cleanup` callbacks,
/// disposing its internal evaluation scope (if any), clearing closures, and
/// detaching all dependency edges.
pub fn EffectHandle::dispose(self : EffectHandle) -> Unit {
  self.rt.dispose_effect_raw(self.idx, self.gen)
}

///|
/// Creates a reactive side effect that runs `f` immediately, automatically
/// tracks all signals read during execution, and re-runs whenever any tracked
/// dependency changes.
///
/// Each run executes inside a dedicated single-owner evaluation scope whose
/// child scopes, nested effects/computeds, and LIFO `on_cleanup` callbacks are
/// disposed before the next re-run or upon disposal. Attached to the currently
/// active `OwnerScope`, if any.
pub fn autorun(rt : Runtime, f : () -> Unit) -> EffectHandle {
  let idx = rt.alloc_effect_idx(None, Some(f))
  let slot = rt.effects[idx]
  let gen = slot.gen
  slot.set_notify_kind(EFFECT_NOTIFY_AUTORUN)
  rt.run_effect_guarded_slot(idx, gen, slot, f)
  { rt, idx, gen, }
}

///|
/// Creates a reactive side effect with an optional custom `scheduler` and
/// `TrackContext` passed to `f`. Runs immediately once on creation; subsequent
/// dirty re-runs are dispatched through `scheduler` when provided.
pub fn autorun_with_options(
  rt : Runtime,
  scheduler? : &Scheduler,
  f : (TrackContext) -> Unit,
) -> EffectHandle {
  let idx = rt.alloc_effect_idx(scheduler, None)
  let slot = rt.effects[idx]
  let gen = slot.gen
  let body = fn(ctx : TrackContext) -> Bool {
    f(ctx)
    false
  }
  let run_cb = fn() { rt.run_tracked_effect_raw(idx, gen, body) }
  slot.on_notify = Some(run_cb)
  rt.run_effect_guarded_slot(idx, gen, slot, run_cb)
  { rt, idx, gen, }
}

///|
/// Creates a one-shot reactive effect that runs `f` immediately and re-runs on
/// dependency changes until `f` returns `true`, at which point it synchronously
/// disposes itself and releases all dependency edges immediately upon exiting
/// its tracking and evaluation scope frames.
///
/// Can also be stopped early via `EffectHandle::dispose`.
pub fn once(rt : Runtime, f : () -> Bool) -> EffectHandle {
  once_with_options(rt, fn(_ctx) { f() })
}

///|
/// Creates a one-shot reactive effect with an optional custom `scheduler` and
/// `TrackContext` passed to `f`. Synchronously disposes itself once `f` returns
/// `true`, and can also be disposed early via `EffectHandle::dispose`.
pub fn once_with_options(
  rt : Runtime,
  scheduler? : &Scheduler,
  f : (TrackContext) -> Bool,
) -> EffectHandle {
  let idx = rt.alloc_effect_idx(scheduler, None)
  let slot = rt.effects[idx]
  let gen = slot.gen
  let run_cb = fn() { rt.run_tracked_effect_raw(idx, gen, f) }
  slot.on_notify = Some(run_cb)
  rt.run_effect_guarded_slot(idx, gen, slot, run_cb)
  { rt, idx, gen, }
}

///|
/// Subscribes `handler(old_value, new_value)` to changes of `atom` without
/// triggering an initial invocation.
///
/// Multiple writes inside a `batch` are coalesced into a single notification
/// comparing the pre-batch snapshot against the final value; writing back a
/// value equal to the snapshot triggers 0 notifications. Attached to the
/// currently active `OwnerScope`, if any. For `Fixed`, `Lazy`, or disposed
/// atoms, allocates no Arena slot and returns an inactive `EffectHandle`.
pub fn[T] on_change(
  rt : Runtime,
  atom : Atom[T],
  handler : (T, T) -> Unit,
) -> EffectHandle {
  match atom.repr {
    Mutable(rt=atom_rt, idx=sig_idx, gen=sig_gen, val=initial, eq~) as m => {
      if !physical_equal(rt, atom_rt) {
        abort("Atom belongs to a different Runtime")
      }
      if !rt.is_signal_alive_raw(sig_idx, sig_gen) {
        return { rt, idx: -1, gen: 0, }
      }
      let prev = Ref(initial)
      let eff_idx = rt.create_manual_effect_for_signal_raw(
        None,
        sig_idx,
        sig_gen,
        fn() {
          if !rt.is_signal_alive_raw(sig_idx, sig_gen) {
            return
          }
          let next = m.val
          let old = prev.val
          if eq(old, next) {
            return
          }
          prev.val = next
          handler(old, next)
        },
      )
      { rt, idx: eff_idx, gen: rt.effects[eff_idx].gen, }
    }
    Fixed(_) | Lazy(_) => { rt, idx: -1, gen: 0, }
  }
}

///|
/// Runs `f` with dependency tracking temporarily paused (nestable and
/// error-safe via `defer`). Nested `Computed`/`autorun` created inside `f`
/// still track their own dependencies normally.
pub fn[T] untrack(rt : Runtime, f : () -> T raise?) -> T raise? {
  rt.untrack(f)
}

///|
/// Runs `f` inside a transaction batch (arbitrarily nestable and error-safe
/// via `defer`), coalescing all signal updates until the outermost `batch`
/// exits and flushing pending updates even if `f` raises.
pub fn[T] batch(rt : Runtime, f : () -> T raise?) -> T raise? {
  rt.batch(f)
}
