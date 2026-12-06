///|
/// Counting `Clock` wrapper delegating to `VirtualClock` for explicit
/// invocation-count assertions (e.g., verifying `batch` triggers exactly one
/// timer cancellation and reschedule).
priv struct CountingClock {
  inner : @time.VirtualClock
  mut set_timeout_calls : Int32
  mut set_interval_calls : Int32
  mut cancel_calls : Int32
}

///|
fn CountingClock::new(initial_ms~ : Double = 0.0) -> CountingClock {
  {
    inner: @time.VirtualClock::new(initial_ms~),
    set_timeout_calls: 0,
    set_interval_calls: 0,
    cancel_calls: 0,
  }
}

///|
impl @time.Clock for CountingClock with fn now_ms(self) -> Double {
  self.inner.now_ms()
}

///|
impl @time.Clock for CountingClock with fn set_timeout(self, delay_ms, callback) -> @time.TimerId {
  self.set_timeout_calls = self.set_timeout_calls + 1
  self.inner.set_timeout(delay_ms, callback)
}

///|
impl @time.Clock for CountingClock with fn set_interval(
  self,
  interval_ms,
  callback,
) -> @time.TimerId {
  self.set_interval_calls = self.set_interval_calls + 1
  self.inner.set_interval(interval_ms, callback)
}

///|
impl @time.Clock for CountingClock with fn cancel_timer(self, id) -> Unit {
  self.cancel_calls = self.cancel_calls + 1
  self.inner.cancel_timer(id)
}

///|
test "edge virtual_clock: 0-delay callback chained 0-delay timers fire in strict FIFO within advance_by(0.0)" {
  let clock = @time.VirtualClock::new(initial_ms=42.0)
  let order : Array[String] = []
  let _ = clock.set_timeout(0.0, fn() {
    order.push("A")
    let _ = clock.set_timeout(0.0, fn() {
      order.push("C")
      let _ = clock.set_timeout(0.0, fn() { order.push("E") })
    })
    let _ = clock.set_timeout(0.0, fn() { order.push("D") })
  })
  let _ = clock.set_timeout(0.0, fn() { order.push("B") })

  clock.advance_by(0.0)
  assert_eq(clock.now_ms(), 42.0)
  assert_eq(clock.pending_count(), 0)
  assert_eq(order, ["A", "B", "C", "D", "E"])
}

///|
test "edge virtual_clock: same-timestamp FIFO across periodic reschedule and same-tick cancellation" {
  let clock = @time.VirtualClock::new(initial_ms=0.0)
  let log : Array[(String, Double)] = []
  let periodic_ref : Ref[@time.TimerId?] = Ref(None)
  let victim_ref : Ref[@time.TimerId?] = Ref(None)

  // Periodic registered first: fires at 10 (rescheduled to 20 with new seq > S1/S2)
  periodic_ref.val = Some(
    clock.set_interval(10.0, fn() {
      let now = clock.now_ms()
      log.push(("periodic", now))
      if now == 20.0 {
        match periodic_ref.val {
          Some(tid) => clock.cancel_timer(tid)
          None => ()
        }
      }
    }),
  )
  let _ = clock.set_timeout(20.0, fn() {
    log.push(("s1", clock.now_ms()))
    // Cancel s2 scheduled at the exact same timestamp (20.0) with higher seq
    match victim_ref.val {
      Some(tid) => clock.cancel_timer(tid)
      None => ()
    }
  })
  victim_ref.val = Some(
    clock.set_timeout(20.0, fn() { log.push(("s2-cancelled", clock.now_ms())) }),
  )
  let _ = clock.set_timeout(20.0, fn() { log.push(("s3", clock.now_ms())) })

  clock.advance_to(30.0)
  assert_eq(clock.pending_count(), 0)
  assert_eq(log, [
    ("periodic", 10.0),
    ("s1", 20.0),
    ("s3", 20.0),
    ("periodic", 20.0),
  ])
}

///|
test "edge virtual_clock: negative initial_ms crossing 0.0 and re-entrant register/cancel" {
  let clock = @time.VirtualClock::new(initial_ms=-100.0)
  let events : Array[(String, Double)] = []
  let cancel_target : Ref[@time.TimerId?] = Ref(None)
  let interval_ref : Ref[@time.TimerId?] = Ref(None)

  let _ = clock.set_timeout(50.0, fn() {
    // Fires at -50.0: cancel timer at -30.0, add 0-delay (-50.0) and +10ms (-40.0)
    events.push(("at-neg50", clock.now_ms()))
    match cancel_target.val {
      Some(tid) => clock.cancel_timer(tid)
      None => ()
    }
    let _ = clock.set_timeout(0.0, fn() {
      events.push(("reentrant-0", clock.now_ms()))
    })
    let _ = clock.set_timeout(10.0, fn() {
      events.push(("reentrant-neg40", clock.now_ms()))
    })
  })
  cancel_target.val = Some(
    clock.set_timeout(70.0, fn() {
      events.push(("should-be-cancelled", clock.now_ms()))
    }),
  )
  let _ = clock.set_timeout(100.0, fn() {
    events.push(("at-0", clock.now_ms()))
  })
  interval_ref.val = Some(
    clock.set_interval(50.0, fn() {
      let now = clock.now_ms()
      events.push(("interval", now))
      if now >= 50.0 {
        match interval_ref.val {
          Some(tid) => clock.cancel_timer(tid)
          None => ()
        }
      }
    }),
  )

  clock.advance_to(60.0)
  assert_eq(clock.now_ms(), 60.0)
  assert_eq(clock.pending_count(), 0)
  assert_eq(events, [
    ("at-neg50", -50.0),
    ("interval", -50.0),
    ("reentrant-0", -50.0),
    ("reentrant-neg40", -40.0),
    ("at-0", 0.0),
    ("interval", 0.0),
    ("interval", 50.0),
  ])
}

///|
test "panic virtual_clock: new rejects -Inf" {
  ignore(@time.VirtualClock::new(initial_ms=-1.0 / 0.0))
}

///|
test "panic virtual_clock: set_timeout rejects +Inf" {
  let clock = @time.VirtualClock::new()
  ignore(clock.set_timeout(1.0 / 0.0, fn() { () }))
}

///|
test "panic virtual_clock: set_timeout rejects -Inf" {
  let clock = @time.VirtualClock::new()
  ignore(clock.set_timeout(-1.0 / 0.0, fn() { () }))
}

///|
test "panic virtual_clock: set_interval rejects NaN" {
  let clock = @time.VirtualClock::new()
  ignore(clock.set_interval(0.0 / 0.0, fn() { () }))
}

///|
test "panic virtual_clock: set_interval rejects +Inf" {
  let clock = @time.VirtualClock::new()
  ignore(clock.set_interval(1.0 / 0.0, fn() { () }))
}

///|
test "panic virtual_clock: set_interval rejects -Inf" {
  let clock = @time.VirtualClock::new()
  ignore(clock.set_interval(-1.0 / 0.0, fn() { () }))
}

///|
test "panic virtual_clock: set_interval rejects due_ms overflow" {
  let clock = @time.VirtualClock::new(initial_ms=1.0e308)
  ignore(clock.set_interval(1.0e308, fn() { () }))
}

///|
test "panic virtual_clock: advance_by rejects NaN" {
  let clock = @time.VirtualClock::new()
  clock.advance_by(0.0 / 0.0)
}

///|
test "panic virtual_clock: advance_by rejects +Inf" {
  let clock = @time.VirtualClock::new()
  clock.advance_by(1.0 / 0.0)
}

///|
test "panic virtual_clock: advance_by rejects -Inf" {
  let clock = @time.VirtualClock::new()
  clock.advance_by(-1.0 / 0.0)
}

///|
test "panic virtual_clock: advance_by rejects target_ms overflow" {
  let clock = @time.VirtualClock::new(initial_ms=1.0e308)
  clock.advance_by(1.0e308)
}

///|
test "panic virtual_clock: advance_to rejects NaN" {
  let clock = @time.VirtualClock::new()
  clock.advance_to(0.0 / 0.0)
}

///|
test "panic virtual_clock: advance_to rejects +Inf" {
  let clock = @time.VirtualClock::new()
  clock.advance_to(1.0 / 0.0)
}

///|
test "panic virtual_clock: advance_to rejects -Inf" {
  let clock = @time.VirtualClock::new()
  clock.advance_to(-1.0 / 0.0)
}

///|
test "panic virtual_clock: re-entrant advance_to inside callback aborts" {
  let clock = @time.VirtualClock::new()
  let _ = clock.set_timeout(10.0, fn() { clock.advance_to(20.0) })
  clock.advance_to(10.0)
}

///|
test "panic virtual_clock: periodic timer stalls at 2^53 precision boundary during advance_to" {
  // 2^53 - 2 = 9007199254740990.0: first due = 2^53 - 1, second due = 2^53,
  // third due = 2^53 + 1.0 == 2^53 -> stalled -> must abort cleanly.
  let clock = @time.VirtualClock::new(initial_ms=9007199254740990.0)
  let _ = clock.set_interval(1.0, fn() { () })
  clock.advance_to(9007199254740996.0)
}

///|
test "panic virtual_clock: periodic timer overflows due_ms during advance_to" {
  let clock = @time.VirtualClock::new(initial_ms=1.0e308)
  // initial due_ms = 1.5e308 (finite), next due_ms = 2.0e308 -> +Inf -> abort
  let _ = clock.set_interval(5.0e307, fn() { () })
  clock.advance_to(1.6e308)
}

///|
test "edge rx_time: 3-level nested RxTime with live Atoms, snapshot isolation, and dynamic reschedule" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=100.0)
  let root = rt.create_scope()
  let (a, m, b, d, res) = root.with_scope(fn() {
    let a = @core.Atom::new(rt, 10.0)
    let m = @core.Atom::new(rt, 2.0)
    let b = @core.Atom::new(rt, 50.0)
    let d = @core.Atom::new(rt, 2.0)

    // Level 1: (t + a) * m = 2t + 20
    let t1 = @time.RxTime::new(rt, clock).add_atom(a).mul_atom(m)
    // Level 2: t + t1 - b = 3t - 30
    let t2 = @time.RxTime::new(rt, clock).add_time(t1).sub_atom(b)
    // Mutate t1 AFTER embedding into t2 (must not affect t2 snapshot)
    ignore(t1.add(10000.0))
    // Level 3: (t * 4 - t2) / d = (4t - (3t - 30)) / 2 = (t + 30) / 2
    // Compare > 100 => (t + 30) / 2 - 100 > 0 => t > 170 (flip at 170, due at 172)
    let t3 = @time.RxTime::new(rt, clock).mul(4.0).sub_time(t2).div_atom(d)
    // Mutate t2 AFTER embedding into t3 (must not affect t3 snapshot)
    ignore(t2.sub(5000.0))
    let r = t3.gt(100.0)
    (a, m, b, d, r)
  })
  assert_false(res.get())
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(172.0))

  // Mutate deepest Atom `a` from 10 to 0: t1 = 2t, t2 = 3t - 50, t3 = (t + 50)/2 > 100 => flip at 150, due 152
  a.set(0.0)
  assert_false(res.get())
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(152.0))

  // Mutate `m` from 2 to 3: t1 = 3t, t2 = 4t - 50, 4t - t2 = 50 (zero slope!)
  // 50 / 2 = 25 > 100 => false, 0 pending timers
  m.set(3.0)
  assert_false(res.get())
  assert_eq(clock.pending_count(), 0)

  // Mutate `m` back to 2, `b` to 30, `d` to 1: t3 = t + 30 > 100 => flip at 70 (past at now=100)
  rt.batch(fn() {
    m.set(2.0)
    b.set(30.0)
    d.set(1.0)
  })
  assert_true(res.get())
  assert_eq(clock.pending_count(), 0)

  // Move `b` to -80: t2 = 3t + 80, t3 = t - 80 > 100 => flip at 180, due 182
  b.set(-80.0)
  assert_false(res.get())
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(182.0))

  clock.advance_to(182.0)
  assert_true(res.get())
  assert_eq(clock.pending_count(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "edge rx_time: self-add, self-sub, and self-comparisons gt_time/lt_time/eq_time with live Atom" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=50.0)
  let root = rt.create_scope()

  let (offset, self_gt, self_lt, self_eq, double_gt) = root.with_scope(fn() {
    let off = @core.Atom::new(rt, 10.0)

    let t_sub = @time.RxTime::new(rt, clock).add_atom(off)
    ignore(t_sub.sub_time(t_sub))
    // Simplify (t + off) - (t + off) == (0, 0)
    let (sc, sk) = t_sub.simplify()
    if sc != 0.0 || sk != 0.0 {
      abort("expected zero slope and constant for t.sub_time(t)")
    }

    let t_gt = @time.RxTime::new(rt, clock).add_atom(off)
    let r_gt = t_gt.gt_time(t_gt)

    let t_lt = @time.RxTime::new(rt, clock).add_atom(off)
    let r_lt = t_lt.lt_time(t_lt)

    let t_eq = @time.RxTime::new(rt, clock).add_atom(off)
    let r_eq = t_eq.eq_time(t_eq)

    // Self-add: (t + off) + (t + off) = 2t + 20 > 200 => flip at 90, due at 92
    let t_add = @time.RxTime::new(rt, clock).add_atom(off)
    ignore(t_add.add_time(t_add))
    let r_double = t_add.gt(200.0)

    (off, r_gt, r_lt, r_eq, r_double)
  })

  assert_false(self_gt.get())
  assert_false(self_lt.get())
  assert_true(self_eq.get())
  assert_false(double_gt.get())
  // Only double_gt registers a timer; self-comparisons have slope 0 => 0 timers
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(92.0))

  // Mutate shared Atom: self-comparisons remain constant with 0 timers; double_gt shifts
  offset.set(20.0)
  assert_false(self_gt.get())
  assert_false(self_lt.get())
  assert_true(self_eq.get())
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(82.0))

  clock.advance_to(82.0)
  assert_true(double_gt.get())
  assert_eq(clock.pending_count(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "edge rx_time: NaN, Inf, div-by-zero, and overflowing delay leak zero timers and recover" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=100.0)
  let root = rt.create_scope()
  let nan = 0.0 / 0.0
  let pos_inf = 1.0 / 0.0
  let neg_inf = -1.0 / 0.0

  // Static degenerate operands register 0 timers
  let (r_div0, r_nan, r_pinf, r_ninf, r_divinf) = root.with_scope(fn() {
    let a = @time.RxTime::new(rt, clock).div(0.0).gt(0.0)
    let b = @time.RxTime::new(rt, clock).add(nan).gt(0.0)
    let c = @time.RxTime::new(rt, clock).sub(pos_inf).lt(0.0)
    let d = @time.RxTime::new(rt, clock).mul(neg_inf).eq(0.0)
    let e = @time.RxTime::new(rt, clock).div(pos_inf).gt(0.0)
    (a, b, c, d, e)
  })
  assert_false(r_nan.get())
  assert_true(r_pinf.get())
  assert_false(r_ninf.get())
  assert_false(r_divinf.get())
  ignore(r_div0.get())
  assert_eq(clock.pending_count(), 0)

  // Dynamic Atom cycling through valid -> NaN -> +Inf -> -Inf -> 0 -> valid
  let (param, dyn_res) = root.with_scope(fn() {
    let p = @core.Atom::new(rt, 2.0)
    // (t - 200) / p > 0
    let r = @time.RxTime::new(rt, clock).sub(200.0).div_atom(p).gt(0.0)
    (p, r)
  })
  assert_false(dyn_res.get())
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(202.0))

  param.set(nan)
  assert_false(dyn_res.get())
  assert_eq(clock.pending_count(), 0)

  param.set(pos_inf)
  assert_false(dyn_res.get())
  assert_eq(clock.pending_count(), 0)

  param.set(neg_inf)
  assert_false(dyn_res.get())
  assert_eq(clock.pending_count(), 0)

  param.set(0.0)
  assert_eq(clock.pending_count(), 0)

  // Recover to -2.0: (100 - 200) / -2 = +50 > 0 (true), flips false at 202.0
  param.set(-2.0)
  assert_true(dyn_res.get())
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(202.0))
  clock.advance_to(202.0)
  assert_false(dyn_res.get())
  assert_eq(clock.pending_count(), 0)

  // Overflowing flip delay (now = -1e308, flip = +1e308 => delay = +Inf): must not abort or leak
  let huge_clock = @time.VirtualClock::new(initial_ms=-1.0e308)
  let huge_res = root.with_scope(fn() {
    @time.RxTime::new(rt, huge_clock).gt(1.0e308)
  })
  assert_false(huge_res.get())
  assert_eq(huge_clock.pending_count(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "edge rx_time: negative initial_ms crossing 0.0 for gt, lt, eq, and subscribe" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=-50.0)
  let root = rt.create_scope()
  let eq_log : Array[(Bool, Double)] = []
  let sub_log : Array[Double] = []

  let (gt0, lt_neg10, eq0, sub) = root.with_scope(fn() {
    let g = @time.RxTime::new(rt, clock).gt(0.0)
    let l = @time.RxTime::new(rt, clock).lt(-10.0)
    let e = @time.RxTime::new(rt, clock).eq(0.0)
    let s = @time.RxTime::new(rt, clock).subscribe(25.0)
    ignore(@core.autorun(rt, fn() { eq_log.push((e.get(), clock.now_ms())) }))
    ignore(@core.autorun(rt, fn() { sub_log.push(s.get()) }))
    (g, l, e, s)
  })

  assert_false(gt0.get())
  assert_true(lt_neg10.get())
  assert_false(eq0.get())
  assert_eq(sub.get(), -50.0)
  assert_eq(clock.pending_count(), 4)

  clock.advance_to(-8.0)
  assert_false(lt_neg10.get())
  assert_false(gt0.get())

  clock.advance_to(0.0)
  assert_true(eq0.get())
  assert_false(gt0.get())

  clock.advance_to(25.0)
  assert_true(gt0.get())
  assert_false(eq0.get())
  assert_eq(eq_log, [(false, -50.0), (true, 0.0), (false, 2.0)])
  assert_eq(sub_log, [-50.0, -25.0, 0.0, 25.0])
  assert_eq(clock.pending_count(), 1) // only subscribe remains

  root.dispose()
  assert_eq(clock.pending_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "edge rx_time: outer autorun rerun automatically disposes inner RxTime timers and scopes" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=0.0)
  let root = rt.create_scope()
  let mode = root.with_scope(fn() { @core.Atom::new(rt, 0) })
  let observed : Array[String] = []

  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        let m = mode.get()
        if m == 0 {
          let r = @time.RxTime::new(rt, clock).gt(50.0)
          ignore(
            @core.autorun(rt, fn() { if r.get() { observed.push("gt-fired") } }),
          )
        } else if m == 1 {
          let r = @time.RxTime::new(rt, clock).eq(80.0)
          ignore(
            @core.autorun(rt, fn() { if r.get() { observed.push("eq-hit") } }),
          )
        } else if m == 2 {
          let s = @time.RxTime::new(rt, clock).subscribe(20.0)
          ignore(
            @core.autorun(rt, fn() {
              if s.get() > 100.0 {
                observed.push("sub-tick")
              }
            }),
          )
        }
      }),
    )
  })

  // Mode 0: gt(50) pending
  assert_eq(clock.pending_count(), 1)
  // Switch to Mode 1 before gt(50) fires -> gt(50) timer MUST be cancelled!
  mode.set(1)
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(80.0))

  // Advance past 52.0 (old gt timer must NOT fire) to 80.0 (eq hits)
  clock.advance_to(80.0)
  assert_eq(observed, ["eq-hit"])
  assert_eq(clock.pending_count(), 1) // eq exit timer at 82.0

  // Switch to Mode 2 -> eq exit timer cancelled, subscribe(20) scheduled at 100.0
  mode.set(2)
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(100.0))

  clock.advance_to(120.0)
  assert_eq(observed, ["eq-hit", "sub-tick"])
  assert_eq(clock.pending_count(), 1)

  // Switch to Mode 3 (none) -> subscribe timer cancelled immediately
  mode.set(3)
  assert_eq(clock.pending_count(), 0)

  clock.advance_to(300.0)
  assert_eq(observed, ["eq-hit", "sub-tick"])

  root.dispose()
  assert_eq(clock.pending_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "edge rx_time: synchronous self-dispose and parent-scope dispose inside gt/lt/eq/subscribe callbacks" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=0.0)

  // A. gt flip disposes self + child scope
  let s_gt = rt.create_scope()
  let rx_gt = s_gt.with_scope(fn() {
    let rx = @time.RxTime::new(rt, clock)
    let r = rx.gt(10.0)
    ignore(
      @core.autorun(rt, fn() {
        if r.get() {
          rx.dispose()
          s_gt.dispose()
        }
      }),
    )
    rx
  })

  // B. lt flip disposes parent scope
  let s_lt = rt.create_scope()
  let rx_lt = s_lt.with_scope(fn() {
    let rx = @time.RxTime::new(rt, clock)
    let r = rx.lt(20.0)
    ignore(@core.autorun(rt, fn() { if !r.get() { s_lt.dispose() } }))
    rx
  })

  // C. eq hit disposes parent scope -> must NOT schedule leaked +2ms exit timer
  let s_eq_hit = rt.create_scope()
  let rx_eq_hit = s_eq_hit.with_scope(fn() {
    let rx = @time.RxTime::new(rt, clock)
    let r = rx.eq(30.0)
    ignore(@core.autorun(rt, fn() { if r.get() { s_eq_hit.dispose() } }))
    rx
  })

  // D. eq exit disposes self + parent scope
  let s_eq_exit = rt.create_scope()
  let saw_eq_exit_hit = Ref(false)
  let rx_eq_exit = s_eq_exit.with_scope(fn() {
    let rx = @time.RxTime::new(rt, clock)
    let r = rx.eq(40.0)
    ignore(
      @core.autorun(rt, fn() {
        if r.get() {
          saw_eq_exit_hit.val = true
        } else if saw_eq_exit_hit.val {
          rx.dispose()
          s_eq_exit.dispose()
        }
      }),
    )
    rx
  })

  // E. subscribe tick disposes parent scope
  let s_sub = rt.create_scope()
  let rx_sub = s_sub.with_scope(fn() {
    let rx = @time.RxTime::new(rt, clock)
    let ts = rx.subscribe(15.0)
    ignore(@core.autorun(rt, fn() { if ts.get() >= 45.0 { s_sub.dispose() } }))
    rx
  })

  assert_eq(clock.pending_count(), 5)
  clock.advance_to(100.0)

  assert_false(rx_gt.is_alive())
  assert_false(rx_lt.is_alive())
  assert_false(rx_eq_hit.is_alive())
  assert_false(rx_eq_exit.is_alive())
  assert_false(rx_sub.is_alive())
  assert_true(saw_eq_exit_hit.val)
  assert_eq(clock.pending_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "edge rx_time: eq dynamic Atom hitting t_flip == now with re-entrant Atom mutation to past and future" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=100.0)
  let root = rt.create_scope()

  // Case 1: dynamic Atom set to now (t_flip == now), downstream immediately moves Atom to past
  let hits_past : Array[Double] = []
  let (target1, eq1) = root.with_scope(fn() {
    let tgt = @core.Atom::new(rt, 200.0)
    let r = @time.RxTime::new(rt, clock).eq_atom(tgt)
    ignore(
      @core.autorun(rt, fn() {
        if r.get() {
          hits_past.push(clock.now_ms())
          tgt.set(50.0) // move to past synchronously
        }
      }),
    )
    (tgt, r)
  })
  assert_false(eq1.get())
  assert_eq(clock.pending_count(), 1)
  target1.set(100.0) // t_flip == now!
  assert_eq(hits_past, [100.0])
  assert_false(eq1.get())
  // Old epoch MUST NOT schedule a leaked +2ms exit timer
  assert_eq(clock.pending_count(), 0)

  // Case 2: eq hit at future t=150 triggers downstream moving target to future t=250
  let hits_future : Array[Double] = []
  let (target2, eq2) = root.with_scope(fn() {
    let tgt = @core.Atom::new(rt, 150.0)
    let r = @time.RxTime::new(rt, clock).eq_atom(tgt)
    ignore(
      @core.autorun(rt, fn() {
        if r.get() {
          hits_future.push(clock.now_ms())
          if clock.now_ms() == 150.0 {
            tgt.set(250.0)
          }
        }
      }),
    )
    (tgt, r)
  })
  assert_false(eq2.get())
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(150.0))

  clock.advance_to(150.0)
  assert_eq(hits_future, [150.0])
  assert_false(eq2.get())
  // New epoch scheduled hit at 250.0, NOT a stale exit timer at 152.0
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(250.0))

  clock.advance_to(250.0)
  assert_eq(hits_future, [150.0, 250.0])
  assert_true(eq2.get())
  assert_eq(clock.pending_count(), 1)
  assert_eq(clock.next_due_ms(), Some(252.0))

  clock.advance_to(252.0)
  assert_false(eq2.get())
  assert_eq(clock.pending_count(), 0)
  ignore(target2)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "edge rx_time: batch multi-Atom update triggers exactly 1 recompute and 1 timer reschedule" {
  let rt = @core.Runtime::new()
  let cc = CountingClock::new(initial_ms=100.0)
  let root = rt.create_scope()
  let compare_calls = Ref(0)

  let (off1, off2, slope, res) = root.with_scope(fn() {
    let a = @core.Atom::new(rt, 50.0)
    let b = @core.Atom::new(rt, 150.0)
    let s = @core.Atom::new(rt, 1.0)
    // ((t - a) - b) * s > 0 => (t - 200) * 1 > 0 -> flip at 200, due at 202
    let r = @time.RxTime::new(rt, cc)
      .sub_atom(a)
      .sub_atom(b)
      .mul_atom(s)
      .resolve(fn(v) {
        compare_calls.val = compare_calls.val + 1
        v > 0.0
      })
    (a, b, s, r)
  })

  assert_false(res.get())
  assert_eq(compare_calls.val, 1)
  assert_eq(cc.set_timeout_calls, 1)
  assert_eq(cc.cancel_calls, 0)
  assert_eq(cc.inner.pending_count(), 1)
  assert_eq(cc.inner.next_due_ms(), Some(202.0))

  // Batch update ALL 3 Atoms simultaneously: must recompute & reschedule EXACTLY ONCE
  rt.batch(fn() {
    off1.set(20.0)
    off2.set(130.0)
    slope.set(2.0)
  })
  // (t - 150) * 2 > 0 => flip at 150, due at 152
  assert_false(res.get())
  assert_eq(compare_calls.val, 2)
  assert_eq(cc.cancel_calls, 1)
  assert_eq(cc.set_timeout_calls, 2)
  assert_eq(cc.inner.pending_count(), 1)
  assert_eq(cc.inner.next_due_ms(), Some(152.0))

  // Batch update moving flip to past: 1 recompute, 1 cancel, 0 new timers
  rt.batch(fn() {
    off1.set(10.0)
    off2.set(20.0)
    slope.set(3.0)
  })
  assert_true(res.get())
  assert_eq(compare_calls.val, 3)
  assert_eq(cc.cancel_calls, 2)
  assert_eq(cc.set_timeout_calls, 2)
  assert_eq(cc.inner.pending_count(), 0)

  // Batch update moving flip back to future (t = 180) and advancing to fire
  rt.batch(fn() {
    off1.set(80.0)
    off2.set(100.0)
    slope.set(1.0)
  })
  assert_false(res.get())
  assert_eq(compare_calls.val, 4)
  assert_eq(cc.set_timeout_calls, 3)
  assert_eq(cc.inner.pending_count(), 1)

  cc.inner.advance_to(182.0)
  assert_true(res.get())
  assert_eq(compare_calls.val, 5)
  assert_eq(cc.inner.pending_count(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic rx_time: add_atom after resolved aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let a = @core.Atom::new(rt, 1.0)
  let t = @time.RxTime::new(rt, clock)
  ignore(t.gt(10.0))
  ignore(t.add_atom(a))
}

///|
test "panic rx_time: add_time after resolved aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  let other = @time.RxTime::new(rt, clock)
  ignore(t.gt(10.0))
  ignore(t.add_time(other))
}

///|
test "panic rx_time: sub_atom after resolved aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let a = @core.Atom::new(rt, 1.0)
  let t = @time.RxTime::new(rt, clock)
  ignore(t.lt(10.0))
  ignore(t.sub_atom(a))
}

///|
test "panic rx_time: sub_time after resolved aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  let other = @time.RxTime::new(rt, clock)
  ignore(t.lt(10.0))
  ignore(t.sub_time(other))
}

///|
test "panic rx_time: mul_atom after resolved aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let a = @core.Atom::new(rt, 2.0)
  let t = @time.RxTime::new(rt, clock)
  ignore(t.eq(10.0))
  ignore(t.mul_atom(a))
}

///|
test "panic rx_time: div_atom after resolved aborts" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let a = @core.Atom::new(rt, 2.0)
  let t = @time.RxTime::new(rt, clock)
  ignore(t.subscribe(10.0))
  ignore(t.div_atom(a))
}

///|
test "panic rx_time: subscribe rejects NaN" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  ignore(t.subscribe(0.0 / 0.0))
}

///|
test "panic rx_time: subscribe rejects +Inf" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  ignore(t.subscribe(1.0 / 0.0))
}

///|
test "panic rx_time: subscribe rejects negative interval" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new()
  let t = @time.RxTime::new(rt, clock)
  ignore(t.subscribe(-5.0))
}

///|
test "stress rx_time: 120 dynamic RxTime nodes across nested scopes, mixed operators, and staged disposal leave zero leaks" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=1000.0)
  let root = rt.create_scope()

  // Shared reactive parameters mutated mid-flight
  let (shift_atom, scale_atom) = root.with_scope(fn() {
    (@core.Atom::new(rt, 0.0), @core.Atom::new(rt, 1.0))
  })

  // 10 nested group scopes (each holding 10 RxTime instances = 100 scoped nodes)
  let groups : Array[@core.OwnerScope] = []
  let group_rxs : Array[Array[@time.RxTime]] = []
  let gt_results : Array[@core.Atom[Bool]] = []
  let lt_results : Array[@core.Atom[Bool]] = []
  let eq_hits = Ref(0)
  let sub_ticks = Ref(0)

  for g = 0; g < 10; g = g + 1 {
    let parent_group = root.with_scope(fn() { rt.create_scope() })
    let child_group = parent_group.with_scope(fn() { rt.create_scope() })
    groups.push(parent_group)
    let rxs : Array[@time.RxTime] = []
    for k = 0; k < 10; k = k + 1 {
      let idx = g * 10 + k
      let offset = (idx + 1).to_double() * 5.0
      let target_scope = if k % 2 == 0 { parent_group } else { child_group }
      let rx = target_scope.with_scope(fn() {
        let t = @time.RxTime::new(rt, clock)
        let kind = idx % 4
        if kind == 0 {
          // gt with dynamic shift_atom
          let res = t.sub(1000.0).sub_atom(shift_atom).gt(offset)
          gt_results.push(res)
        } else if kind == 1 {
          // lt with negative slope & dynamic scale_atom
          let res = t
            .sub(1000.0 + offset)
            .mul_atom(scale_atom)
            .mul(-1.0)
            .lt(0.0)
          lt_results.push(res)
        } else if kind == 2 {
          // eq hitting at 1000 + offset + shift_atom
          let res = t.sub(1000.0 + offset).eq_atom(shift_atom)
          ignore(
            @core.autorun(rt, fn() {
              if res.get() {
                eq_hits.val = eq_hits.val + 1
              }
            }),
          )
        } else {
          // periodic subscribe
          let interval = (k + 1).to_double() * 10.0
          let ts = t.subscribe(interval)
          ignore(
            @core.autorun(rt, fn() {
              if ts.get() > 1000.0 {
                sub_ticks.val = sub_ticks.val + 1
              }
            }),
          )
        }
        t
      })
      rxs.push(rx)
    }
    group_rxs.push(rxs)
  }

  // Plus 10 detached via pause_collect_child and 10 detached via without_owner => 120 total RxTime nodes
  let detached_rxs : Array[@time.RxTime] = []
  let detached_res : Array[@core.Atom[Bool]] = []
  root.with_scope(fn() {
    for i = 0; i < 10; i = i + 1 {
      rt.pause_collect_child()
      let t = @time.RxTime::new(rt, clock)
      let res = t.gt(1100.0 + i.to_double() * 15.0)
      rt.resume_collect_child()
      detached_rxs.push(t)
      detached_res.push(res)
    }
    for i = 0; i < 10; i = i + 1 {
      let (t, res) = rt.without_owner(fn() {
        let tx = @time.RxTime::new(rt, clock)
        let r = tx.lt(1200.0 + i.to_double() * 15.0)
        (tx, r)
      })
      detached_rxs.push(t)
      detached_res.push(res)
    }
  })

  // Confirm all 120 RxTime instances are alive and scheduled
  assert_eq(clock.pending_count(), 120)

  // Stage 1: advance to 1120.0 -> early gt/lt/eq/subscribe fire
  clock.advance_to(1120.0)
  assert_true(eq_hits.val > 0)
  assert_true(sub_ticks.val > 0)

  // Stage 2: dispose 3 groups via scope & explicitly dispose 2 items in group 3
  groups[0].dispose()
  groups[1].dispose()
  groups[2].dispose()
  group_rxs[3][0].dispose()
  group_rxs[3][1].destroy()
  assert_false(group_rxs[0][0].is_alive())
  assert_false(group_rxs[3][0].is_alive())
  assert_false(group_rxs[3][1].is_alive())
  assert_true(group_rxs[3][2].is_alive())

  // Stage 3: mutate shared Atoms inside batch (shifting future timers & zeroing scale momentarily)
  rt.batch(fn() {
    shift_atom.set(50.0)
    scale_atom.set(0.0)
  })
  clock.advance_to(1300.0)

  // Restore negative/positive slope and advance further
  scale_atom.set(2.0)
  clock.advance_to(1600.0)
  // All still-alive gt/lt nodes (groups 3..9, indices 8..24) must have flipped to true
  for i = 8; i < gt_results.length(); i = i + 1 {
    assert_true(gt_results[i].get())
  }
  for i = 8; i < lt_results.length(); i = i + 1 {
    assert_true(lt_results[i].get())
  }

  // Stage 4: dispose root (kills all 100 scoped RxTime nodes, leaves 20 detached alive)
  root.dispose()
  for g = 0; g < 10; g = g + 1 {
    for k = 0; k < 10; k = k + 1 {
      assert_false(group_rxs[g][k].is_alive())
    }
  }
  for i = 0; i < detached_rxs.length(); i = i + 1 {
    assert_true(detached_rxs[i].is_alive())
  }
  // Detached nodes already flipped past 1600 -> 0 pending timers, verify final values
  for i = 0; i < 10; i = i + 1 {
    assert_true(detached_res[i].get())
    assert_false(detached_res[10 + i].get())
  }
  assert_eq(clock.pending_count(), 0)

  // Stage 5: explicitly dispose all 20 detached nodes -> strict zero Arena residue
  for i = 0; i < detached_rxs.length(); i = i + 1 {
    if i % 2 == 0 {
      detached_rxs[i].dispose()
    } else {
      detached_rxs[i].destroy()
    }
    assert_false(detached_rxs[i].is_alive())
  }

  assert_eq(clock.pending_count(), 0)
  assert_eq(clock.next_due_ms(), None)
  let diag = rt.diagnostics()
  assert_true(diag.is_clean())
  assert_eq(diag.active_scopes, 0)
  assert_eq(diag.active_atoms, 0)
  assert_eq(diag.active_computeds, 0)
  assert_eq(diag.active_custom_signals, 0)
  assert_eq(diag.active_effects, 0)
  assert_eq(diag.active_edges, 0)
  assert_true(diag.created_scopes >= 120)
}

///|
test "stress rx_time: 100 rapid create-resolve-dispose churn cycles maintain zero timer and Arena residue" {
  let rt = @core.Runtime::new()
  let clock = @time.VirtualClock::new(initial_ms=0.0)

  for i = 0; i < 100; i = i + 1 {
    let scope = rt.create_scope()
    let rx = scope.with_scope(fn() {
      let base = clock.now_ms()
      let limit = @core.Atom::new(rt, 25.0)
      let t = @time.RxTime::new(rt, clock)
      let kind = i % 4
      if kind == 0 {
        ignore(t.sub(base).gt_atom(limit))
      } else if kind == 1 {
        ignore(t.sub(base).lt_atom(limit))
      } else if kind == 2 {
        ignore(t.sub(base).eq_atom(limit))
      } else {
        ignore(t.subscribe(10.0))
      }
      limit.set(15.0)
      t
    })
    clock.advance_by(5.0)
    if i % 2 == 0 {
      rx.dispose()
      scope.dispose()
    } else {
      scope.dispose()
    }
    assert_false(rx.is_alive())
    assert_eq(clock.pending_count(), 0)
    assert_true(rt.diagnostics().is_clean())
  }
}
