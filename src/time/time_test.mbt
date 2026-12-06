///|
/// External custom `Clock` implementation to verify `pub(open) trait Clock`
/// and `TimerId::new`/`raw` work cleanly from outside `fluxionlab/delta/time`.
priv struct CustomManualClock {
  mut now : Double
  mut next_id : Int64
  timeouts : Array[(Int64, Double, () -> Unit)]
  mut cancelled_count : Int32
}

///|
fn CustomManualClock::new(initial_ms : Double) -> CustomManualClock {
  { now: initial_ms, next_id: 100L, timeouts: [], cancelled_count: 0, }
}

///|
fn CustomManualClock::fire_next(self : CustomManualClock) -> Bool {
  if self.timeouts.is_empty() {
    return false
  }
  let (_, due, cb) = self.timeouts.remove(0)
  self.now = due
  cb()
  true
}

///|
impl @time.Clock for CustomManualClock with fn now_ms(self) -> Double {
  self.now
}

///|
impl @time.Clock for CustomManualClock with fn set_timeout(
  self,
  delay_ms,
  callback,
) -> @time.TimerId {
  let id = self.next_id
  self.next_id = self.next_id + 1L
  self.timeouts.push((id, self.now + delay_ms, callback))
  @time.TimerId::new(id)
}

///|
impl @time.Clock for CustomManualClock with fn set_interval(
  self,
  interval_ms,
  callback,
) -> @time.TimerId {
  let id = self.next_id
  self.next_id = self.next_id + 1L
  self.timeouts.push((id, self.now + interval_ms, callback))
  @time.TimerId::new(id)
}

///|
impl @time.Clock for CustomManualClock with fn cancel_timer(self, id) -> Unit {
  let raw = id.raw()
  for i = 0; i < self.timeouts.length(); i = i + 1 {
    if self.timeouts[i].0 == raw {
      ignore(self.timeouts.remove(i))
      self.cancelled_count = self.cancelled_count + 1
      return
    }
  }
}

///|
test "clock: TimerId value semantics and external custom Clock impl drive RxTime" {
  let a = @time.TimerId::new(42L)
  let b = @time.TimerId::new(42L)
  let c = @time.TimerId::new(43L)
  assert_eq(a, b)
  assert_true(a != c)
  assert_eq(a.raw(), 42L)

  let rt = @core.Runtime::new()
  let custom = CustomManualClock::new(1000.0)
  let scope = rt.create_scope()
  let expired = scope.with_scope(fn() {
    let t = @time.RxTime::new(rt, custom)
    t.gt(1050.0)
  })
  assert_false(expired.get())
  assert_eq(custom.timeouts.length(), 1)
  // Custom clock fires the scheduled boundary timeout
  assert_true(custom.fire_next())
  assert_eq(custom.now, 1052.0)
  assert_true(expired.get())
  assert_eq(custom.timeouts.length(), 0)
  // Schedule another and verify dispose cancels via Clock::cancel_timer
  let _ = scope.with_scope(fn() {
    let t2 = @time.RxTime::new(rt, custom)
    t2.gt(2000.0)
  })
  assert_eq(custom.timeouts.length(), 1)
  scope.dispose()
  assert_eq(custom.timeouts.length(), 0)
  assert_eq(custom.cancelled_count, 1)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "virtual_clock: ordering, same-timestamp FIFO, negative clamp, and cancel idempotency" {
  let clock = @time.VirtualClock::new(initial_ms=100.0)
  assert_eq(clock.now_ms(), 100.0)
  assert_eq(clock.pending_count(), 0)
  assert_eq(clock.next_due_ms(), None)

  let log : Array[(String, Double, Int32)] = []
  let _ = clock.set_timeout(50.0, fn() {
    log.push(("t50-a", clock.now_ms(), clock.pending_count()))
  })
  let cancelled_id = clock.set_timeout(20.0, fn() {
    log.push(("cancelled", clock.now_ms(), clock.pending_count()))
  })
  let _ = clock.set_timeout(10.0, fn() {
    log.push(("t10", clock.now_ms(), clock.pending_count()))
  })
  let _ = clock.set_timeout(50.0, fn() {
    log.push(("t50-b", clock.now_ms(), clock.pending_count()))
  })
  let _ = clock.set_timeout(-25.0, fn() {
    log.push(("neg-clamped", clock.now_ms(), clock.pending_count()))
  })

  assert_eq(clock.pending_count(), 5)
  assert_eq(clock.next_due_ms(), Some(100.0))

  // Idempotent cancel (twice) + unknown id cancel
  clock.cancel_timer(cancelled_id)
  clock.cancel_timer(cancelled_id)
  clock.cancel_timer(@time.TimerId::new(99999L))
  assert_eq(clock.pending_count(), 4)

  // advance_by(0.0) triggers due_ms == now (clamped negative timeout)
  clock.advance_by(0.0)
  assert_eq(log.length(), 1)
  assert_eq(log[0], ("neg-clamped", 100.0, 3))
  assert_eq(clock.next_due_ms(), Some(110.0))

  // Advance past all remaining timers in a single jump
  clock.advance_to(200.0)
  assert_eq(clock.now_ms(), 200.0)
  assert_eq(clock.pending_count(), 0)
  assert_eq(clock.next_due_ms(), None)
  assert_eq(log, [
    ("neg-clamped", 100.0, 3),
    ("t10", 110.0, 2),
    ("t50-a", 150.0, 1),
    ("t50-b", 150.0, 0),
  ])
}

///|
test "virtual_clock: periodic interval rescheduling and re-entrant register/cancel" {
  let clock = @time.VirtualClock::new()
  let ticks : Array[(String, Double)] = []
  let interval_ref : Ref[@time.TimerId?] = Ref(None)
  let late_ref : Ref[@time.TimerId?] = Ref(None)

  let interval_id = clock.set_interval(10.0, fn() {
    let now = clock.now_ms()
    ticks.push(("tick", now))
    if now == 20.0 {
      // Cancel another future timer from inside callback
      match late_ref.val {
        Some(tid) => clock.cancel_timer(tid)
        None => ()
      }
      // Schedule a new one-shot due at 25.0 (still within advance_to(50.0))
      let _ = clock.set_timeout(5.0, fn() {
        ticks.push(("reentrant-oneshot", clock.now_ms()))
      })
    }
    if now == 30.0 {
      // Cancel self from inside periodic callback
      match interval_ref.val {
        Some(tid) => clock.cancel_timer(tid)
        None => ()
      }
    }
  })
  interval_ref.val = Some(interval_id)
  late_ref.val = Some(
    clock.set_timeout(35.0, fn() {
      ticks.push(("should-not-run", clock.now_ms()))
    }),
  )

  clock.advance_to(50.0)
  assert_eq(clock.now_ms(), 50.0)
  assert_eq(clock.pending_count(), 0)
  assert_eq(ticks, [
    ("tick", 10.0),
    ("tick", 20.0),
    ("reentrant-oneshot", 25.0),
    ("tick", 30.0),
  ])
}

///|
test "panic virtual_clock: new rejects NaN" {
  ignore(@time.VirtualClock::new(initial_ms=0.0 / 0.0))
}

///|
test "panic virtual_clock: new rejects Inf" {
  ignore(@time.VirtualClock::new(initial_ms=1.0 / 0.0))
}

///|
test "panic virtual_clock: set_timeout rejects NaN" {
  let clock = @time.VirtualClock::new()
  ignore(clock.set_timeout(0.0 / 0.0, fn() { () }))
}

///|
test "panic virtual_clock: set_timeout rejects due_ms overflow" {
  let clock = @time.VirtualClock::new(initial_ms=1.0e308)
  ignore(clock.set_timeout(1.0e308, fn() { () }))
}

///|
test "panic virtual_clock: set_interval rejects zero interval" {
  let clock = @time.VirtualClock::new()
  ignore(clock.set_interval(0.0, fn() { () }))
}

///|
test "panic virtual_clock: set_interval rejects negative interval" {
  let clock = @time.VirtualClock::new()
  ignore(clock.set_interval(-10.0, fn() { () }))
}

///|
test "panic virtual_clock: set_interval rejects stalled sub-ulp interval" {
  let clock = @time.VirtualClock::new(initial_ms=1.0e20)
  ignore(clock.set_interval(1.0, fn() { () }))
}

///|
test "panic virtual_clock: advance_by rejects negative delta" {
  let clock = @time.VirtualClock::new()
  clock.advance_by(-1.0)
}

///|
test "panic virtual_clock: advance_to rejects backward target" {
  let clock = @time.VirtualClock::new(initial_ms=100.0)
  clock.advance_to(99.0)
}

///|
test "panic virtual_clock: re-entrant advance_by inside callback aborts" {
  let clock = @time.VirtualClock::new()
  let _ = clock.set_timeout(10.0, fn() { clock.advance_by(5.0) })
  clock.advance_by(10.0)
}

///|
test "rx_time spec parity: basic (data0 rxTime.spec.ts #1)" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=1000.0)
  let root = rt.create_scope()
  let is_100_later = root.with_scope(fn() {
    let now = clock.now_ms()
    let time = @time.RxTime::new(rt, clock)
    time.gt(now + 100.0)
  })
  assert_false(is_100_later.get())
  assert_eq(clock.pending_count(), 1)
  // Micro-offset +2.0ms check: at +101ms not yet flipped, at +102ms flipped
  clock.advance_by(101.0)
  assert_false(is_100_later.get())
  assert_eq(clock.pending_count(), 1)
  clock.advance_by(4.0)
  assert_true(is_100_later.get())
  assert_eq(clock.pending_count(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time spec parity: basic operations (data0 rxTime.spec.ts #2)" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=5000.0)
  let root = rt.create_scope()
  let expired = root.with_scope(fn() {
    let created_at = clock.now_ms()
    let time = @time.RxTime::new(rt, clock)
    time.sub(created_at).gt(100.0)
  })
  assert_false(expired.get())
  clock.advance_by(105.0)
  assert_true(expired.get())
  assert_eq(clock.pending_count(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time spec parity: operations with RxTime as operation value (data0 rxTime.spec.ts #3)" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=2000.0)
  let root = rt.create_scope()
  let is_before = root.with_scope(fn() {
    let time = @time.RxTime::new(rt, clock)
    let now = clock.now_ms()
    time
    .mul(3.0)
    .sub_time(@time.RxTime::new(rt, clock))
    .lt_time(@time.RxTime::new(rt, clock).add(100.0).add(now))
  })
  assert_true(is_before.get())
  assert_eq(clock.pending_count(), 1)
  clock.advance_by(105.0)
  assert_false(is_before.get())
  assert_eq(clock.pending_count(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time spec parity: operation with atom value (data0 rxTime.spec.ts #4)" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=3000.0)
  let root = rt.create_scope()
  let (limit, expired) = root.with_scope(fn() {
    let created_at = clock.now_ms()
    let time = @time.RxTime::new(rt, clock)
    let lim = @core.Atom::new(rt, 100.0)
    let exp = time.sub(created_at).gt_atom(lim)
    (lim, exp)
  })
  assert_false(expired.get())
  assert_eq(clock.pending_count(), 1)
  // Immediate flip to true + cancel old timer (zero pending timers)
  limit.set(-1.0)
  assert_true(expired.get())
  assert_eq(clock.pending_count(), 0)
  // Immediate flip back to false + reschedule single boundary timer
  limit.set(100.0)
  assert_false(expired.get())
  assert_eq(clock.pending_count(), 1)
  clock.advance_by(105.0)
  assert_true(expired.get())
  assert_eq(clock.pending_count(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time: simplify linear algebra, nested RxTime snapshot, self-add, and recursive Atom tracking" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=0.0)
  let root = rt.create_scope()
  root.with_scope(fn() raise {
    let a = @core.Atom::new(rt, 10.0)
    let b = @core.Atom::new(rt, 2.0)

    // Base: (t + 10) * 2 - 4 = 2t + 16
    let inner = @time.RxTime::new(rt, clock).add_atom(a).mul_atom(b).sub(4.0)
    assert_eq(inner.simplify(), (2.0, 16.0))

    // Snapshot isolation: mutating inner after add_time does NOT affect outer
    let outer = @time.RxTime::new(rt, clock).add_time(inner).div(3.0)
    ignore(inner.add(999.0))
    // outer = (1t + (2t + 16)) / 3 = 1t + 16/3
    let (oc, ok) = outer.simplify()
    assert_eq(oc, 1.0)
    assert_eq(ok, 16.0 / 3.0)

    // Self-addition: t.add_time(t) => 2 * (1t + 5) = 2t + 10 (no cycle or recursion blowup)
    let self_t = @time.RxTime::new(rt, clock).add(5.0)
    ignore(self_t.add_time(self_t))
    assert_eq(self_t.simplify(), (2.0, 10.0))

    // Computed tracking simplify() automatically tracks nested Atom[Double]
    let computed_k = @core.Computed::new(rt, fn() {
      let (_, k) = outer.simplify()
      k
    })
    assert_eq(computed_k.get(), 16.0 / 3.0)
    a.set(25.0)
    // inner snapshot = (t + 25) * 2 - 4 = 2t + 46 -> outer k = 46 / 3
    assert_eq(computed_k.get(), 46.0 / 3.0)
    b.set(4.0)
    // inner snapshot = (t + 25) * 4 - 4 = 4t + 96 -> outer = (5t + 96) / 3
    assert_eq(computed_k.get(), 32.0)
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time: negative slope, t_flip == now, past t_flip, zero slope, div-by-zero recovery, and zero polling" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=1000.0)
  let root = rt.create_scope()

  // 1. Negative slope gt: -t + 1100 > 0 => true until t = 1102, then false
  let neg_events : Array[Bool] = []
  let neg_gt = root.with_scope(fn() {
    let res = @time.RxTime::new(rt, clock).mul(-1.0).add(1100.0).gt(0.0)
    ignore(@core.autorun(rt, fn() { neg_events.push(res.get()) }))
    res
  })
  assert_true(neg_gt.get())
  assert_eq(neg_events, [true])
  assert_eq(clock.pending_count(), 1)

  // 2. t_flip == now boundary: time.gt(1000.0) starts false, flips true at 1002.0
  let eq_now_gt = root.with_scope(fn() {
    @time.RxTime::new(rt, clock).gt(1000.0)
  })
  assert_false(eq_now_gt.get())
  assert_eq(clock.pending_count(), 2)

  // 3. Past flip: time.gt(950.0) => immediately true, 0 extra timers
  let past_gt = root.with_scope(fn() { @time.RxTime::new(rt, clock).gt(950.0) })
  assert_true(past_gt.get())
  assert_eq(clock.pending_count(), 2)

  // 4. Zero slope: (t - t) + 10 > 0 => always true, 0 extra timers
  let zero_slope = root.with_scope(fn() {
    @time.RxTime::new(rt, clock)
    .sub_time(@time.RxTime::new(rt, clock))
    .add(10.0)
    .gt(0.0)
  })
  assert_true(zero_slope.get())
  assert_eq(clock.pending_count(), 2)

  // 5. Div by zero atom => non-finite, 0 extra timers, then recovers when atom becomes non-zero
  let (denom, div_res) = root.with_scope(fn() {
    let d = @core.Atom::new(rt, 0.0)
    let r = @time.RxTime::new(rt, clock).sub(1050.0).div_atom(d).gt(0.0)
    (d, r)
  })
  assert_false(div_res.get())
  assert_eq(clock.pending_count(), 2)

  // Advance to 1002.0: eq_now_gt flips true; neg_gt untouched (zero polling!)
  clock.advance_to(1002.0)
  assert_true(eq_now_gt.get())
  assert_true(neg_gt.get())
  assert_eq(neg_events, [true])
  assert_eq(clock.pending_count(), 1)

  // Recover denom from 0.0 to 2.0 => (t - 1050) / 2 > 0 => flip at 1050, due at 1052
  denom.set(2.0)
  assert_false(div_res.get())
  assert_eq(clock.pending_count(), 2)

  // Advance to 1052.0: div_res flips true
  clock.advance_to(1052.0)
  assert_true(div_res.get())
  assert_eq(clock.pending_count(), 1)

  // Advance to 1102.0: neg_gt flips false (only 2 total autorun observations -> zero polling)
  clock.advance_to(1102.0)
  assert_false(neg_gt.get())
  assert_eq(neg_events, [true, false])
  assert_eq(clock.pending_count(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time: dynamic slope Atom flips sign, zeroes out, and reschedules cleanly" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=100.0)
  let root = rt.create_scope()
  let (slope, res) = root.with_scope(fn() {
    let s = @core.Atom::new(rt, 1.0)
    // (t - 200) * s > 0
    let r = @time.RxTime::new(rt, clock).sub(200.0).mul_atom(s).gt(0.0)
    (s, r)
  })
  assert_false(res.get())
  assert_eq(clock.pending_count(), 1)

  // Flip slope negative => (100 - 200) * -1 = +100 > 0 (immediately true, still flips at 200)
  slope.set(-1.0)
  assert_true(res.get())
  assert_eq(clock.pending_count(), 1)

  // Zero slope => 0 > 0 is false, no timer scheduled
  slope.set(0.0)
  assert_false(res.get())
  assert_eq(clock.pending_count(), 0)

  // Restore positive slope => reschedules single timer at 202.0
  slope.set(2.0)
  assert_false(res.get())
  assert_eq(clock.pending_count(), 1)
  clock.advance_to(202.0)
  assert_true(res.get())
  assert_eq(clock.pending_count(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time: eq exact hit, +2ms exit, floating-point residual, t_flip == now, and re-entrant atom update (N-02)" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=1000.0)
  let root = rt.create_scope()

  // 1. Future exact hit observed across single jump [false, true, false]
  let observed : Array[(Bool, Double)] = []
  let eq_future = root.with_scope(fn() {
    let r = @time.RxTime::new(rt, clock).eq(1100.0)
    ignore(@core.autorun(rt, fn() { observed.push((r.get(), clock.now_ms())) }))
    r
  })
  assert_false(eq_future.get())
  assert_eq(clock.pending_count(), 1)
  clock.advance_to(1100.0)
  assert_true(eq_future.get())
  assert_eq(clock.pending_count(), 1) // exit timer scheduled for 1102.0
  clock.advance_to(1102.0)
  assert_false(eq_future.get())
  assert_eq(clock.pending_count(), 0)
  assert_eq(observed, [(false, 1000.0), (true, 1100.0), (false, 1102.0)])

  // 2. Initial hit (t_flip == now): starts true, exits to false after +2.0ms
  let eq_now = root.with_scope(fn() {
    @time.RxTime::new(rt, clock).eq(clock.now_ms())
  })
  assert_true(eq_now.get())
  assert_eq(clock.pending_count(), 1)
  clock.advance_by(2.0)
  assert_false(eq_now.get())
  assert_eq(clock.pending_count(), 0)

  // 3. Past eq & zero-slope eq register 0 timers
  let eq_past = root.with_scope(fn() { @time.RxTime::new(rt, clock).eq(500.0) })
  let eq_const_true = root.with_scope(fn() {
    @time.RxTime::new(rt, clock).eq_time(@time.RxTime::new(rt, clock))
  })
  assert_false(eq_past.get())
  assert_true(eq_const_true.get())
  assert_eq(clock.pending_count(), 0)

  // 4. Floating-point residual: 7 * t - 100 == 0 at t = 100/7 (where 7*(100/7) - 100 != 0 in IEEE 754)
  let clock2 = @time.VirtualClock::new(initial_ms=0.0)
  let fp_log : Array[Bool] = []
  let eq_fp = root.with_scope(fn() {
    let r = @time.RxTime::new(rt, clock2).mul(7.0).eq(100.0)
    ignore(@core.autorun(rt, fn() { fp_log.push(r.get()) }))
    r
  })
  assert_false(eq_fp.get())
  clock2.advance_to(20.0)
  assert_false(eq_fp.get())
  assert_eq(fp_log, [false, true, false])
  assert_eq(clock2.pending_count(), 0)

  // 5. N-02: eq hit callback triggers downstream autorun that mutates upstream Atom to past
  //    (no timer needed in new epoch -> hit callback must NOT register stale +2ms exit timer!)
  let clock3 = @time.VirtualClock::new(initial_ms=0.0)
  let _ = root.with_scope(fn() {
    let target = @core.Atom::new(rt, 50.0)
    let r = @time.RxTime::new(rt, clock3).eq_atom(target)
    ignore(@core.autorun(rt, fn() { if r.get() { target.set(10.0) } }))
    r
  })
  assert_eq(clock3.pending_count(), 1)
  clock3.advance_to(50.0)
  assert_eq(clock3.pending_count(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time: subscribe periodic updates, re-entrant dispose inside tick, and scope cleanup" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=1000.0)
  let root = rt.create_scope()
  let seen : Array[Double] = []
  let (rx, ts) = root.with_scope(fn() {
    let time = @time.RxTime::new(rt, clock)
    let atom_ts = time.subscribe(50.0)
    ignore(
      @core.autorun(rt, fn() {
        let v = atom_ts.get()
        seen.push(v)
        if v >= 1150.0 {
          time.dispose()
        }
      }),
    )
    (time, atom_ts)
  })
  assert_eq(ts.get(), 1000.0)
  assert_eq(clock.pending_count(), 1)
  clock.advance_by(500.0)
  assert_eq(seen, [1000.0, 1050.0, 1100.0, 1150.0])
  assert_false(rx.is_alive())
  assert_eq(clock.pending_count(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time: pause_collect_child and without_owner detach lifecycle from parent scope" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=100.0)
  let parent = rt.create_scope()

  let (rx_paused, res_paused, rx_unowned, res_unowned) = parent.with_scope(fn() {
    rt.pause_collect_child()
    let t1 = @time.RxTime::new(rt, clock)
    let r1 = t1.gt(150.0)
    rt.resume_collect_child()

    let (t2, r2) = rt.without_owner(fn() {
      let t = @time.RxTime::new(rt, clock)
      let r = t.gt(160.0)
      (t, r)
    })
    (t1, r1, t2, r2)
  })

  assert_eq(clock.pending_count(), 2)
  // Disposing parent scope MUST NOT kill detached RxTime instances
  parent.dispose()
  assert_true(rx_paused.is_alive())
  assert_true(rx_unowned.is_alive())
  assert_eq(clock.pending_count(), 2)

  // Both still flip when clock advances
  clock.advance_to(170.0)
  assert_true(res_paused.get())
  assert_true(res_unowned.get())
  assert_eq(clock.pending_count(), 0)

  // Explicit dispose releases every owned scope, atom, and effect cleanly
  rx_paused.dispose()
  rx_unowned.destroy()
  assert_false(rx_paused.is_alive())
  assert_false(rx_unowned.is_alive())
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time: custom resolve compare self-disposing leaks zero timers or Arena nodes" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=0.0)
  let root = rt.create_scope()
  let rx = @time.RxTime::new(rt, clock)
  let _ = root.with_scope(fn() {
    rx
    .sub(100.0)
    .resolve(fn(v) {
      rx.dispose()
      v > 0.0
    })
  })
  assert_false(rx.is_alive())
  assert_eq(clock.pending_count(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rx_time: explicit dispose on long-lived parent scope releases all RxTime nodes immediately" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=0.0)
  let long_lived = rt.create_scope()
  let rx = long_lived.with_scope(fn() {
    let t = @time.RxTime::new(rt, clock)
    ignore(t.gt(500.0))
    t
  })
  assert_eq(clock.pending_count(), 1)
  rx.dispose()
  assert_eq(clock.pending_count(), 0)
  let mid_diag = rt.diagnostics()
  // Only `long_lived` itself remains active; zero atoms/effects/edges/child scopes leaked
  assert_eq(mid_diag.active_scopes, 1)
  assert_eq(mid_diag.active_atoms, 0)
  assert_eq(mid_diag.active_effects, 0)
  assert_eq(mid_diag.active_edges, 0)
  long_lived.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic rx_time: add after gt aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  ignore(t.gt(100.0))
  ignore(t.add(1.0))
}

///|
test "panic rx_time: sub after resolve aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  ignore(t.resolve(fn(v) { v > 0.0 }))
  ignore(t.sub(1.0))
}

///|
test "panic rx_time: mul after eq aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  ignore(t.eq(100.0))
  ignore(t.mul(2.0))
}

///|
test "panic rx_time: div after subscribe aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  ignore(t.subscribe(50.0))
  ignore(t.div(2.0))
}

///|
test "panic rx_time: second resolve aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  ignore(t.gt(100.0))
  ignore(t.lt(200.0))
}

///|
test "panic rx_time: second subscribe aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  ignore(t.subscribe(10.0))
  ignore(t.subscribe(20.0))
}

///|
test "panic rx_time: subscribe rejects non-positive interval" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  ignore(t.subscribe(0.0))
}

///|
test "panic rx_time: add after dispose aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  t.dispose()
  ignore(t.add(1.0))
}

///|
test "panic rx_time: resolve after dispose aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  t.dispose()
  ignore(t.gt(100.0))
}

///|
test "rx_time: gt_time, lt_atom, sub_atom, Atom::fixed, eq hit self-dispose, and batch multi-atom update" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=100.0)
  let root = rt.create_scope()

  // 1. gt_time + sub_atom + Atom::fixed
  let (gt_res, lt_res) = root.with_scope(fn() {
    let base = @core.Atom::fixed(100.0)
    let limit = @core.Atom::new(rt, 50.0)
    // (2t - 100) > (t + 50) => t - 150 > 0 (flips at 152)
    let r1 = @time.RxTime::new(rt, clock)
      .mul(2.0)
      .sub_atom(base)
      .gt_time(@time.RxTime::new(rt, clock).add(50.0))
    // (t - 100) < limit (50) => t - 150 < 0 (flips false at 152)
    let r2 = @time.RxTime::new(rt, clock).sub(100.0).lt_atom(limit)
    (r1, r2)
  })
  assert_false(gt_res.get())
  assert_true(lt_res.get())
  assert_eq(clock.pending_count(), 2)
  clock.advance_to(152.0)
  assert_true(gt_res.get())
  assert_false(lt_res.get())
  assert_eq(clock.pending_count(), 0)

  // 2. eq hit callback triggers downstream autorun that disposes RxTime -> 0 leaked exit timer
  let clock_eq = @time.VirtualClock::new(initial_ms=0.1)
  let eq_rx = root.with_scope(fn() {
    let rx = @time.RxTime::new(rt, clock_eq)
    // 7 * t - 100000 == 0 across exponent gap from 0.1
    let r = rx.mul(7.0).eq(100000.0)
    ignore(@core.autorun(rt, fn() { if r.get() { rx.dispose() } }))
    rx
  })
  assert_eq(clock_eq.pending_count(), 1)
  clock_eq.advance_to(20000.0)
  assert_false(eq_rx.is_alive())
  assert_eq(clock_eq.pending_count(), 0)

  // 3. batch updating multiple Atoms triggers a single timer reschedule (zero leaks)
  let clock_b = @time.VirtualClock::new(initial_ms=0.0)
  let (a1, a2, b_res) = root.with_scope(fn() {
    let x = @core.Atom::new(rt, 100.0)
    let y = @core.Atom::new(rt, 200.0)
    let r = @time.RxTime::new(rt, clock_b).sub_atom(x).sub_atom(y).gt(0.0)
    (x, y, r)
  })
  assert_false(b_res.get())
  assert_eq(clock_b.pending_count(), 1)
  assert_eq(clock_b.next_due_ms(), Some(302.0))
  rt.batch(fn() {
    a1.set(40.0)
    a2.set(60.0)
  })
  assert_false(b_res.get())
  assert_eq(clock_b.pending_count(), 1)
  assert_eq(clock_b.next_due_ms(), Some(102.0))
  clock_b.advance_to(102.0)
  assert_true(b_res.get())
  assert_eq(clock_b.pending_count(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
