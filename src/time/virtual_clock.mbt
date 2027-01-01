///|
fn is_finite_double(value : Double) -> Bool {
  !value.is_nan() && !value.is_inf()
}

///|
priv struct TimerEntry {
  id : Int64
  mut due_ms : Double
  mut seq : Int64
  interval_ms : Double?
  callback : () -> Unit
}

///|
/// Pure in-memory deterministic `Clock` implementation for testing and
/// host-independent reactive time execution.
///
/// Timers fire in strict `(due_ms ASC, registration_seq ASC)` order as time is
/// advanced via `advance_by` or `advance_to`. Callbacks may re-entrantly
/// register or cancel timers; re-entrant calls to `advance_by`/`advance_to`
/// inside a timer callback abort deterministically.
pub struct VirtualClock {
  priv mut now : Double
  priv mut next_id : Int64
  priv mut next_seq : Int64
  priv mut advancing : Bool
  priv timers : Array[TimerEntry]
}

///|
/// Creates a `VirtualClock` initialized at `initial_ms` (default `0.0`).
/// Aborts if `initial_ms` is `NaN` or infinite.
pub fn VirtualClock::new(initial_ms~ : Double = 0.0) -> VirtualClock {
  if !is_finite_double(initial_ms) {
    abort("VirtualClock::new: initial_ms must be finite")
  }
  { now: initial_ms, next_id: 1L, next_seq: 1L, advancing: false, timers: [], }
}

///|
/// Returns the current logical timestamp in milliseconds.
pub fn VirtualClock::now_ms(self : VirtualClock) -> Double {
  self.now
}

///|
/// Returns the number of currently scheduled (pending) timers.
pub fn VirtualClock::pending_count(self : VirtualClock) -> Int32 {
  self.timers.length()
}

///|
/// Returns the earliest due timestamp among currently scheduled timers, or
/// `None` if no timers are pending.
pub fn VirtualClock::next_due_ms(self : VirtualClock) -> Double? {
  if self.timers.is_empty() {
    return None
  }
  let mut min_due = self.timers[0].due_ms
  for i = 1; i < self.timers.length(); i = i + 1 {
    let candidate = self.timers[i].due_ms
    if candidate < min_due {
      min_due = candidate
    }
  }
  Some(min_due)
}

///|
/// Schedules a one-shot timer on this `VirtualClock`.
/// Finite negative delays are clamped to `0.0`; `NaN`, infinite delays, or
/// overflowing `now_ms + delay` abort deterministically.
pub fn VirtualClock::set_timeout(
  self : VirtualClock,
  delay_ms : Double,
  callback : () -> Unit,
) -> TimerId {
  if !is_finite_double(delay_ms) {
    abort("VirtualClock::set_timeout: delay_ms must be finite")
  }
  let eff_delay = if delay_ms < 0.0 { 0.0 } else { delay_ms }
  let due_ms = self.now + eff_delay
  if !is_finite_double(due_ms) {
    abort("VirtualClock::set_timeout: due_ms overflowed")
  }
  let id = self.next_id
  self.next_id = self.next_id + 1L
  let seq = self.next_seq
  self.next_seq = self.next_seq + 1L
  self.timers.push({ id, due_ms, seq, interval_ms: None, callback, })
  TimerId::new(id)
}

///|
/// Schedules a periodic interval timer on this `VirtualClock`.
/// Aborts if `interval_ms` is non-finite, `<= 0.0`, overflows `due_ms`, or is
/// too small relative to `now_ms` to advance `due_ms`.
pub fn VirtualClock::set_interval(
  self : VirtualClock,
  interval_ms : Double,
  callback : () -> Unit,
) -> TimerId {
  if !is_finite_double(interval_ms) || interval_ms <= 0.0 {
    abort("VirtualClock::set_interval: interval_ms must be finite and > 0")
  }
  let due_ms = self.now + interval_ms
  if !is_finite_double(due_ms) {
    abort("VirtualClock::set_interval: due_ms overflowed")
  }
  if due_ms <= self.now {
    abort(
      "VirtualClock::set_interval: interval_ms too small to advance beyond now_ms",
    )
  }
  let id = self.next_id
  self.next_id = self.next_id + 1L
  let seq = self.next_seq
  self.next_seq = self.next_seq + 1L
  self.timers.push({
    id,
    due_ms,
    seq,
    interval_ms: Some(interval_ms),
    callback,
  })
  TimerId::new(id)
}

///|
fn noop_timer_callback() -> Unit {
  ()
}

///|
fn pop_timer_released(timers : Array[TimerEntry]) -> Unit {
  ignore(timers.pop())
  let len = timers.length()
  let cap = timers.capacity()
  if len == 0 || (cap > 64 && len * 4 <= cap) {
    timers.shrink_to_fit()
  } else {
    timers.release_unused(placeholder={
      id: 0L,
      due_ms: 0.0,
      seq: 0L,
      interval_ms: None,
      callback: noop_timer_callback,
    })
  }
}

///|
/// Idempotently cancels the timer identified by `id`, if it is still pending.
pub fn VirtualClock::cancel_timer(self : VirtualClock, id : TimerId) -> Unit {
  let raw_id = id.raw()
  for i = 0; i < self.timers.length(); i = i + 1 {
    if self.timers[i].id == raw_id {
      let last_idx = self.timers.length() - 1
      if i != last_idx {
        self.timers[i] = self.timers[last_idx]
      }
      pop_timer_released(self.timers)
      return
    }
  }
}

///|
/// Advances the clock by `delta_ms` milliseconds, executing all due timers in
/// deterministic `(due_ms ASC, seq ASC)` order.
/// Aborts on `NaN`, infinite, negative `delta_ms`, overflowing target time, or
/// re-entrant invocation inside a timer callback.
pub fn VirtualClock::advance_by(self : VirtualClock, delta_ms : Double) -> Unit {
  if self.advancing {
    abort("VirtualClock::advance_by: re-entrant advance is not allowed")
  }
  if !is_finite_double(delta_ms) || delta_ms < 0.0 {
    abort("VirtualClock::advance_by: delta_ms must be finite and >= 0")
  }
  let target_ms = self.now + delta_ms
  if !is_finite_double(target_ms) {
    abort("VirtualClock::advance_by: target_ms overflowed")
  }
  self.advance_to(target_ms)
}

///|
/// Advances the clock to `target_ms` milliseconds, executing all timers with
/// `due_ms <= target_ms` in deterministic `(due_ms ASC, seq ASC)` order.
/// Aborts on `NaN`, infinite, `target_ms < now_ms`, or re-entrant invocation
/// inside a timer callback.
pub fn VirtualClock::advance_to(
  self : VirtualClock,
  target_ms : Double,
) -> Unit {
  if self.advancing {
    abort("VirtualClock::advance_to: re-entrant advance is not allowed")
  }
  if !is_finite_double(target_ms) {
    abort("VirtualClock::advance_to: target_ms must be finite")
  }
  if target_ms < self.now {
    abort("VirtualClock::advance_to: target_ms cannot be earlier than now_ms")
  }
  self.advancing = true
  defer {
    self.advancing = false
  }
  while true {
    let mut best_idx = -1
    for i = 0; i < self.timers.length(); i = i + 1 {
      let cand = self.timers[i]
      if cand.due_ms <= target_ms {
        if best_idx < 0 {
          best_idx = i
        } else {
          let best = self.timers[best_idx]
          if cand.due_ms < best.due_ms ||
            (cand.due_ms == best.due_ms && cand.seq < best.seq) {
            best_idx = i
          }
        }
      }
    }
    if best_idx < 0 {
      break
    }
    let entry = self.timers[best_idx]
    if entry.due_ms > self.now {
      self.now = entry.due_ms
    }
    match entry.interval_ms {
      None => {
        let last_idx = self.timers.length() - 1
        if best_idx != last_idx {
          self.timers[best_idx] = self.timers[last_idx]
        }
        pop_timer_released(self.timers)
        (entry.callback)()
      }
      Some(step) => {
        let next_due = entry.due_ms + step
        if !is_finite_double(next_due) || next_due <= entry.due_ms {
          let last_idx = self.timers.length() - 1
          if best_idx != last_idx {
            self.timers[best_idx] = self.timers[last_idx]
          }
          pop_timer_released(self.timers)
          abort(
            "VirtualClock::advance_to: periodic timer due_ms overflowed or stalled",
          )
        }
        entry.due_ms = next_due
        entry.seq = self.next_seq
        self.next_seq = self.next_seq + 1L
        (entry.callback)()
      }
    }
  }
  self.now = target_ms
}

///|
pub impl Clock for VirtualClock with fn now_ms(self) -> Double {
  VirtualClock::now_ms(self)
}

///|
pub impl Clock for VirtualClock with fn set_timeout(self, delay_ms, callback) -> TimerId {
  VirtualClock::set_timeout(self, delay_ms, callback)
}

///|
pub impl Clock for VirtualClock with fn set_interval(
  self,
  interval_ms,
  callback,
) -> TimerId {
  VirtualClock::set_interval(self, interval_ms, callback)
}

///|
pub impl Clock for VirtualClock with fn cancel_timer(self, id) -> Unit {
  VirtualClock::cancel_timer(self, id)
}
