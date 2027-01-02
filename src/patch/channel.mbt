///|
priv struct PatchSub[P] {
  token : Int32
  mut alive : Bool
  deliver : (P) -> Unit
}

///|
fn[P] dead_patch_sub() -> PatchSub[P] {
  { token: -1, alive: false, deliver: fn(_p) { () }, }
}

///|
fn[P] remove_patch_sub(subs : Array[PatchSub[P]], token : Int32) -> Unit {
  for i = 0; i < subs.length(); i = i + 1 {
    if subs[i].token == token {
      subs[i].alive = false
      let last = subs.length() - 1
      if i == last {
        subs[i] = dead_patch_sub()
        ignore(subs.pop())
      } else {
        ignore(subs.remove(i))
      }
      if subs.is_empty() ||
        (subs.capacity() > 64 && subs.length() * 4 <= subs.capacity()) {
        subs.shrink_to_fit()
      } else if subs.length() < subs.capacity() {
        subs.release_unused(placeholder=dead_patch_sub())
      }
      return
    }
  }
}

///|
fn[P] clear_patch_subs(subs : Array[PatchSub[P]]) -> Unit {
  let dead = dead_patch_sub()
  for i = 0; i < subs.length(); i = i + 1 {
    subs[i].alive = false
    subs[i] = dead
  }
  subs.clear()
  subs.shrink_to_fit()
}

///|
/// Lazy-allocated pending patch queue with adaptive initial capacity.
///
/// - When the previous wave delivered a single patch (the common unbatched
///   case, `hint_cap == 1`), the first patch allocates an exact 1-element
///   literal `[patch]` directly so delivery transfers ownership to the
///   subscriber with zero copying, zero blits, and zero over-allocation.
/// - When a wave delivers multiple patches (e.g. inside `Runtime::batch`),
///   `hint_cap` adapts to the recent batch size (capped at 256) so subsequent
///   batched waves allocate one exact-sized buffer up front with zero
///   reallocations and zero `copy()` blits on flush.
priv struct PendingPatches[P] {
  mut buf : Array[P]?
  mut hint_cap : Int32
}

///|
fn[P] PendingPatches::new() -> PendingPatches[P] {
  { buf: None, hint_cap: 1, }
}

///|
fn[P] PendingPatches::push(self : PendingPatches[P], patch : P) -> Unit {
  match self.buf {
    None =>
      if self.hint_cap <= 1 {
        self.buf = Some([patch])
      } else {
        let arr : Array[P] = Array(capacity=self.hint_cap)
        arr.push(patch)
        self.buf = Some(arr)
      }
    Some(arr) => arr.push(patch)
  }
}

///|
fn[P] PendingPatches::clear(self : PendingPatches[P]) -> Unit {
  self.buf = None
  self.hint_cap = 1
}

///|
fn[P] PendingPatches::is_empty(self : PendingPatches[P]) -> Bool {
  self.buf is None
}

///|
/// Typed, cycle-free patch broadcast channel backed by a `@core.SignalId`
/// custom signal in `@core.Runtime`.
///
/// Subscribers attach leaf delivery closures (never capturing `Runtime` or
/// downstream computed handles) and detach deterministically when their
/// owning `OwnerScope` or `PatchSubscription` is disposed.
pub struct PatchChannel[P] {
  priv rt : @core.Runtime
  priv own_scope : @core.OwnerScope
  priv signal_id : @core.SignalId
  priv subs : Array[PatchSub[P]]
  priv alive : Ref[Bool]
  priv mut next_token : Int32
}

///|
/// Handle returned by `PatchChannel::on_patch`, supporting explicit early
/// disposal in addition to automatic parent `OwnerScope` disposal.
pub struct PatchSubscription {
  priv scope : @core.OwnerScope?
}

///|
/// Returns `true` if this subscription is still active.
pub fn PatchSubscription::is_alive(self : PatchSubscription) -> Bool {
  match self.scope {
    Some(s) => s.is_alive()
    None => false
  }
}

///|
/// Idempotently disposes this subscription, immediately removing its delivery
/// callback from the upstream `PatchChannel` and freeing its Arena resources.
pub fn PatchSubscription::dispose(self : PatchSubscription) -> Unit {
  match self.scope {
    Some(s) => s.dispose()
    None => ()
  }
}

///|
/// Creates a new `PatchChannel[P]` backed by its own `OwnerScope` (attached to
/// the currently active non-paused `OwnerScope`, or detached under
/// `without_owner` / `pause_collect_child`).
pub fn[P] PatchChannel::new(rt : @core.Runtime) -> PatchChannel[P] {
  let own_scope = rt.create_scope()
  let signal_id = own_scope.with_scope(fn() { rt.create_custom_signal() })
  let subs : Array[PatchSub[P]] = []
  let alive = Ref(true)
  own_scope.on_cleanup(fn() {
    alive.val = false
    clear_patch_subs(subs)
  })
  { rt, own_scope, signal_id, subs, alive, next_token: 0, }
}

///|
/// Internal low-level subscription helper returning a unique removal token.
fn[P] PatchChannel::subscribe_raw(
  self : PatchChannel[P],
  deliver : (P) -> Unit,
) -> Int32 {
  self.next_token += 1
  let token = self.next_token
  self.subs.push({ token, alive: true, deliver, })
  token
}

///|
/// Emits a single structured `patch` to all current subscribers and notifies
/// the backing custom signal (participating in any active `Runtime::batch`).
/// Safe no-op if this channel has been disposed.
pub fn[P] PatchChannel::emit(self : PatchChannel[P], patch : P) -> Unit {
  if !self.is_alive() {
    return
  }
  let len = self.subs.length()
  if len == 0 {
    if self.rt.has_subscribers(self.signal_id) {
      self.rt.notify_signal(self.signal_id)
    }
    return
  }
  if len == 1 {
    let sub = self.subs[0]
    if sub.alive {
      (sub.deliver)(patch)
    }
  } else {
    let snapshot = self.subs.copy()
    for i = 0; i < snapshot.length(); i = i + 1 {
      let sub = snapshot[i]
      if sub.alive {
        (sub.deliver)(patch)
      }
    }
  }
  self.rt.notify_signal(self.signal_id)
}

///|
/// Emits a sequence of patches in order inside a single `Runtime::batch`,
/// coalescing downstream notifications into one flush. Safe no-op when
/// disposed or when `patches` is empty.
pub fn[P] PatchChannel::emit_batch(
  self : PatchChannel[P],
  patches : Array[P],
) -> Unit {
  if !self.is_alive() || patches.is_empty() {
    return
  }
  self.rt.enter_batch()
  for i = 0; i < patches.length(); i = i + 1 {
    self.emit(patches[i])
  }
  self.rt.exit_batch()
}

///|
/// Subscribes `handler` to receive coalesced arrays of patches emitted on this
/// channel. Attached to the caller's active `OwnerScope` (if any) and also
/// individually disposable via the returned `PatchSubscription`.
///
/// Ownership of each delivered `Array[P]` transfers directly to `handler`
/// (never reused or mutated by subsequent emissions), so callers may safely
/// retain the received array reference across notifications without defensive
/// copying.
///
/// Allocates no Arena slots when called on an already-disposed channel.
pub fn[P] PatchChannel::on_patch(
  self : PatchChannel[P],
  scheduler? : &@core.Scheduler,
  handler : (Array[P]) -> Unit,
) -> PatchSubscription {
  if !self.is_alive() {
    return { scope: None, }
  }
  let sub_scope = self.rt.create_scope()
  sub_scope.with_scope(fn() {
    let pending : PendingPatches[P] = PendingPatches::new()
    let token = self.subscribe_raw(fn(p) { pending.push(p) })
    let subs = self.subs
    sub_scope.on_cleanup(fn() {
      remove_patch_sub(subs, token)
      pending.clear()
    })
    let eff_id = self.rt.create_manual_effect(scheduler?, fn() {
      match pending.buf {
        None => ()
        Some(batch) => {
          pending.buf = None
          let len = batch.length()
          pending.hint_cap = if len > 256 { 256 } else { len }
          handler(batch)
        }
      }
    })
    self.rt.manual_track(eff_id, self.signal_id)
  })
  { scope: Some(sub_scope), }
}

///|
/// Returns the underlying `@core.SignalId` backing this channel.
pub fn[P] PatchChannel::signal_id(self : PatchChannel[P]) -> @core.SignalId {
  self.signal_id
}

///|
/// Returns the `@core.Runtime` owning this channel.
pub fn[P] PatchChannel::runtime(self : PatchChannel[P]) -> @core.Runtime {
  self.rt
}

///|
/// Returns `true` if this channel's own scope and backing signal are still alive.
pub fn[P] PatchChannel::is_alive(self : PatchChannel[P]) -> Bool {
  self.alive.val
}

///|
/// Returns the number of currently active raw subscribers on this channel.
pub fn[P] PatchChannel::subscriber_count(self : PatchChannel[P]) -> Int32 {
  self.subs.length()
}

///|
/// Idempotently disposes this channel, disposing its own scope (which
/// detaches from any parent scope, releases its backing signal, and clears all
/// subscriber delivery closures).
pub fn[P] PatchChannel::dispose(self : PatchChannel[P]) -> Unit {
  self.own_scope.dispose()
}
