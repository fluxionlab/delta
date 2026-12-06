///|
test "wb: compute_flip_time handles valid, zero-slope, non-finite, and negative-zero" {
  assert_eq(compute_flip_time(1.0, -100.0), Some(100.0))
  assert_eq(compute_flip_time(-2.0, 200.0), Some(100.0))
  assert_eq(compute_flip_time(1.0, 0.0), Some(0.0))
  assert_eq(compute_flip_time(0.0, 10.0), None)
  assert_eq(compute_flip_time(0.0, 0.0), None)
  let nan = 0.0 / 0.0
  let pos_inf = 1.0 / 0.0
  let neg_inf = -1.0 / 0.0
  assert_eq(compute_flip_time(nan, 1.0), None)
  assert_eq(compute_flip_time(1.0, nan), None)
  assert_eq(compute_flip_time(pos_inf, 1.0), None)
  assert_eq(compute_flip_time(1.0, neg_inf), None)
  // Overflowing quotient: -1e308 / 1e-308 -> Inf -> None
  assert_eq(compute_flip_time(1.0e-308, 1.0e308), None)
}

///|
test "wb: VirtualClock internal monotonic IDs, advancing flag, and swap-remove cancel" {
  let clock = VirtualClock::new(initial_ms=10.0)
  let fired : Array[Int32] = []
  let t1 = clock.set_timeout(5.0, fn() { fired.push(1) })
  let t2 = clock.set_timeout(5.0, fn() { fired.push(2) })
  let t3 = clock.set_timeout(5.0, fn() { fired.push(3) })
  assert_eq(t1.raw(), 1L)
  assert_eq(t2.raw(), 2L)
  assert_eq(t3.raw(), 3L)
  assert_eq(clock.timers.length(), 3)
  assert_false(clock.advancing)
  // Cancel middle entry (exercises swap-remove with last entry) while preserving seq FIFO
  clock.cancel_timer(t2)
  assert_eq(clock.timers.length(), 2)
  clock.advance_by(5.0)
  assert_eq(fired, [1, 3])
  assert_eq(clock.timers.length(), 0)
  assert_false(clock.advancing)
  // IDs remain strictly monotonic even after all timers clear
  let t4 = clock.set_timeout(1.0, fn() { () })
  assert_eq(t4.raw(), 4L)
  clock.cancel_timer(t4)
  assert_eq(clock.timers.length(), 0)
}

///|
test "wb: RxTime state transitions Unresolved -> Disposed allocate zero Arena slots" {
  let rt = @core.Runtime::new()
  let clock = VirtualClock::new(initial_ms=100.0)
  let t = RxTime::new(rt, clock)
  assert_true(t.is_alive())
  assert_false(t.is_resolved())
  match t.state {
    Unresolved => ()
    _ => fail("expected Unresolved state")
  }
  t.dispose()
  // Idempotent second dispose
  t.destroy()
  assert_false(t.is_alive())
  assert_false(t.is_resolved())
  match t.state {
    Disposed => ()
    _ => fail("expected Disposed state")
  }
  let diag = rt.diagnostics()
  assert_true(diag.is_clean())
  assert_eq(diag.created_scopes, 0)
  assert_eq(diag.created_atoms, 0)
  assert_eq(diag.created_effects, 0)
}

///|
test "wb: RxTime TimerStateBox tracks run_epoch, timer_id, and alive across updates and dispose" {
  let rt = @core.Runtime::new()
  let clock = VirtualClock::new(initial_ms=1000.0)
  let root = rt.create_scope()
  let (rx, limit, expired) = root.with_scope(fn() {
    let lim = @core.Atom::new(rt, 100.0)
    let time = RxTime::new(rt, clock)
    let res = time.sub(1000.0).gt_atom(lim)
    (time, lim, res)
  })
  assert_true(rx.is_resolved())
  assert_true(rx.is_alive())
  assert_false(expired.get())
  match rx.state {
    Resolved(_, box) => {
      assert_true(box.alive)
      assert_eq(box.run_epoch, 1L)
      assert_true(box.timer_id is Some(_))
    }
    _ => fail("expected Resolved state")
  }
  // Mutate atom to past -> autorun increments run_epoch and clears timer_id
  limit.set(-10.0)
  assert_true(expired.get())
  assert_eq(clock.pending_count(), 0)
  match rx.state {
    Resolved(_, box) => {
      assert_true(box.alive)
      assert_eq(box.run_epoch, 2L)
      assert_true(box.timer_id is None)
    }
    _ => fail("expected Resolved state")
  }
  // Mutate atom back to future -> new timer registered, epoch = 3
  limit.set(50.0)
  assert_false(expired.get())
  assert_eq(clock.pending_count(), 1)
  match rx.state {
    Resolved(_, box) => {
      assert_eq(box.run_epoch, 3L)
      assert_true(box.timer_id is Some(_))
    }
    _ => fail("expected Resolved state")
  }
  // Dispose parent scope -> box.alive becomes false, timer_id cleared, zero leaks
  root.dispose()
  assert_true(rx.is_resolved())
  assert_false(rx.is_alive())
  assert_eq(clock.pending_count(), 0)
  match rx.state {
    Resolved(own_scope, box) => {
      assert_false(box.alive)
      assert_false(own_scope.is_alive())
      assert_true(box.timer_id is None)
    }
    _ => fail("expected Resolved state")
  }
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: subscribe keeps timer_id active across periodic ticks until dispose (N-01)" {
  let rt = @core.Runtime::new()
  let clock = VirtualClock::new(initial_ms=500.0)
  let root = rt.create_scope()
  let (rx, ts) = root.with_scope(fn() {
    let time = RxTime::new(rt, clock)
    let atom_ts = time.subscribe(25.0)
    (time, atom_ts)
  })
  assert_eq(ts.get(), 500.0)
  clock.advance_by(75.0)
  assert_eq(ts.get(), 575.0)
  assert_eq(clock.pending_count(), 1)
  match rx.state {
    Resolved(_, box) => {
      assert_true(box.alive)
      assert_true(box.timer_id is Some(_))
    }
    _ => fail("expected Resolved state")
  }
  rx.dispose()
  assert_false(rx.is_alive())
  assert_eq(clock.pending_count(), 0)
  match rx.state {
    Resolved(_, box) => {
      assert_false(box.alive)
      assert_true(box.timer_id is None)
    }
    _ => fail("expected Resolved state")
  }
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
