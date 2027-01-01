///|
test "wb: ScopedCell/ScopedCallback/ScopedAction register single cleanup and physically clear state on dispose" {
  let rt = Runtime::new()
  let scope = rt.create_scope()

  let cell = ScopedCell::new(rt, 10, owner=scope)
  let empty_cell : ScopedCell[Int32] = ScopedCell::empty(rt, owner=scope)
  let cb = ScopedCallback::new(rt, fn(x : Int32) { x + 1 }, owner=scope)
  let empty_cb : ScopedCallback[Int32, Int32] = ScopedCallback::empty(
    rt,
    owner=scope,
  )
  let mut ticks = 0
  let act = ScopedAction::new(rt, fn() { ticks += 1 }, owner=scope)
  let empty_act = ScopedAction::empty(rt, owner=scope)

  let slot = rt.scopes[scope.idx]
  assert_eq(slot.cleanups.unwrap().length(), 6)
  assert_eq(slot.item_count, 6)

  // Repeated set, clear, and re-set must never append additional cleanups.
  for i = 0; i < 10; i = i + 1 {
    assert_true(cell.set(i))
    assert_true(empty_cell.set(i * 2))
    let delta = i
    assert_true(cb.set(fn(x : Int32) { x + delta }))
    assert_true(empty_cb.set(fn(x : Int32) { x - delta }))
    assert_true(act.set(fn() { ticks += delta }))
    assert_true(empty_act.set(fn() { ticks += 1 }))
  }
  cell.clear()
  empty_cell.clear()
  cb.clear()
  empty_cb.clear()
  act.clear()
  empty_act.clear()
  assert_true(cell.state.val is None)
  assert_true(empty_cell.state.val is None)
  assert_true(cb.cell.state.val is None)
  assert_true(empty_cb.cell.state.val is None)
  assert_true(act.cell.state.val is None)
  assert_true(empty_act.cell.state.val is None)
  assert_true(cell.set(77))
  assert_true(empty_cell.set(88))
  assert_true(cb.set(fn(x : Int32) { x * 3 }))
  assert_true(empty_cb.set(fn(x : Int32) { x * 4 }))
  assert_true(act.set(fn() { ticks += 10 }))
  assert_true(empty_act.set(fn() { ticks += 20 }))

  assert_eq(slot.cleanups.unwrap().length(), 6)
  assert_eq(slot.item_count, 6)
  assert_eq(cell.state.val, Some(77))
  assert_eq(empty_cell.state.val, Some(88))
  assert_true(cb.cell.state.val is Some(_))
  assert_true(empty_cb.cell.state.val is Some(_))
  assert_true(act.cell.state.val is Some(_))
  assert_true(empty_act.cell.state.val is Some(_))

  // Disposing the scope must physically clear all six internal state boxes
  // BEFORE any post-dispose get()/call()/run() is invoked.
  scope.dispose()
  assert_true(cell.state.val is None)
  assert_true(empty_cell.state.val is None)
  assert_true(cb.cell.state.val is None)
  assert_true(empty_cb.cell.state.val is None)
  assert_true(act.cell.state.val is None)
  assert_true(empty_act.cell.state.val is None)

  // Post-dispose set() must return false and never retain values in state.val.
  assert_false(cell.set(999))
  assert_false(empty_cell.set(999))
  assert_false(cb.set(fn(x : Int32) { x }))
  assert_false(empty_cb.set(fn(x : Int32) { x }))
  assert_false(act.set(fn() { ticks += 1 }))
  assert_false(empty_act.set(fn() { ticks += 1 }))
  assert_true(cell.state.val is None)
  assert_true(empty_cell.state.val is None)
  assert_true(cb.cell.state.val is None)
  assert_true(empty_cb.cell.state.val is None)
  assert_true(act.cell.state.val is None)
  assert_true(empty_act.cell.state.val is None)
  assert_eq(ticks, 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: rejected bindings leave scope slots untouched and retain no initial values" {
  let rt = Runtime::new()
  let ambient = rt.create_scope()
  let other = Runtime::new()
  let foreign = other.create_scope()
  let dead = rt.create_scope()
  dead.dispose()
  let replacement = rt.create_detached_scope()
  assert_eq(replacement.idx, dead.idx)
  assert_true(replacement.gen != dead.gen)

  let other_before = other.diagnostics()
  ambient.with_scope(() => {
    let before = rt.diagnostics()
    let c_foreign = ScopedCell::new(rt, 1, owner=foreign)
    let c_dead = ScopedCell::new(rt, 2, owner=dead)
    let c_empty_dead : ScopedCell[Int32] = ScopedCell::empty(rt, owner=dead)
    let cb_foreign = ScopedCallback::new(rt, fn(x : Int32) { x }, owner=foreign)
    let cb_dead = ScopedCallback::new(rt, fn(x : Int32) { x }, owner=dead)
    let act_foreign = ScopedAction::new(rt, fn() { () }, owner=foreign)
    let act_dead = ScopedAction::new(rt, fn() { () }, owner=dead)
    let c_no_owner = rt.without_owner(() => ScopedCell::new(rt, 3))

    assert_eq(c_foreign.scope_idx, -1)
    assert_eq(c_dead.scope_idx, -1)
    assert_eq(c_empty_dead.scope_idx, -1)
    assert_eq(cb_foreign.cell.scope_idx, -1)
    assert_eq(cb_dead.cell.scope_idx, -1)
    assert_eq(act_foreign.cell.scope_idx, -1)
    assert_eq(act_dead.cell.scope_idx, -1)
    assert_eq(c_no_owner.scope_idx, -1)

    assert_true(c_foreign.state.val is None)
    assert_true(c_dead.state.val is None)
    assert_true(c_empty_dead.state.val is None)
    assert_true(cb_foreign.cell.state.val is None)
    assert_true(cb_dead.cell.state.val is None)
    assert_true(act_foreign.cell.state.val is None)
    assert_true(act_dead.cell.state.val is None)
    assert_true(c_no_owner.state.val is None)

    assert_true(rt.scopes[ambient.idx].cleanups is None)
    assert_true(rt.scopes[replacement.idx].cleanups is None)
    assert_true(other.scopes[foreign.idx].cleanups is None)
    assert_true(rt.is_scope_empty(ambient.id()))
    assert_true(rt.is_scope_empty(replacement.id()))
    assert_true(other.is_scope_empty(foreign.id()))
    assert_eq(rt.diagnostics(), before)
    assert_eq(other.diagnostics(), other_before)
  })

  replacement.dispose()
  ambient.dispose()
  foreign.dispose()
  assert_true(rt.diagnostics().is_clean())
  assert_true(other.diagnostics().is_clean())
}

///|
test "wb: pre-marked DISPOSING sibling subtree and same-scope LIFO cleanup window strictly reject and clear" {
  let rt = Runtime::new()
  let parent = rt.create_scope()
  let child1 = parent.with_scope(() => rt.create_scope())
  let child2 = parent.with_scope(() => rt.create_scope())

  let cell1 = ScopedCell::new(rt, 42, owner=child1)
  let cb1 = ScopedCallback::new(rt, fn(x : Int32) { x + 10 }, owner=child1)
  let act1 = ScopedAction::new(rt, fn() { () }, owner=child1)

  let sibling_failures : Array[String] = []
  let mut saw_sibling_disposing = false
  child2.on_cleanup(() => {
    // At this moment child2 is being disposed before child1 (reverse order).
    // child1 is still marked ALIVE with matching gen, AND has SCOPE_FLAG_DISPOSING
    // pre-marked by mark_subtree_disposing_raw while its own cleanups have NOT run yet.
    let c1_slot = rt.scopes[child1.idx]
    if !c1_slot.is_alive() {
      sibling_failures.push(
        "child1 should still be alive before its own teardown",
      )
    }
    if (c1_slot.flags & SCOPE_FLAG_DISPOSING) == 0 {
      sibling_failures.push("child1 should have SCOPE_FLAG_DISPOSING set")
    }
    if c1_slot.gen != child1.gen {
      sibling_failures.push("child1 gen mismatch")
    }
    if cell1.state.val is None ||
      cb1.cell.state.val is None ||
      act1.cell.state.val is None {
      sibling_failures.push(
        "child1 states should still be populated before access",
      )
    }
    let cleanups_before = c1_slot.cleanups.unwrap().length()
    if cleanups_before != 3 {
      sibling_failures.push("unexpected child1 cleanup count")
    }

    // Existing primitives bound to DISPOSING child1 must report dead, refuse reads/writes,
    // and immediately clear their internal state boxes.
    if cell1.is_alive() || cb1.is_alive() || act1.is_alive() {
      sibling_failures.push("disposing child1 primitives must not be alive")
    }
    if !(cell1.get() is None) || !(cell1.state.val is None) {
      sibling_failures.push("cell1.get() must return None and clear state")
    }
    if cell1.set(100) || !(cell1.state.val is None) {
      sibling_failures.push(
        "cell1.set() must return false and not retain value",
      )
    }
    if !(cb1.call(1) is None) || !(cb1.cell.state.val is None) {
      sibling_failures.push("cb1.call() must return None and clear state")
    }
    if cb1.set(fn(x : Int32) { x }) || !(cb1.cell.state.val is None) {
      sibling_failures.push(
        "cb1.set() must return false and not retain closure",
      )
    }
    if act1.run() || !(act1.cell.state.val is None) {
      sibling_failures.push("act1.run() must return false and clear state")
    }
    if act1.set(fn() { () }) || !(act1.cell.state.val is None) {
      sibling_failures.push(
        "act1.set() must return false and not retain closure",
      )
    }

    // New bindings with explicit DISPOSING owner=child1 or child1.with_scope()
    // must be rejected without mutating child1's cleanup list or retaining values.
    let rejected_c = ScopedCell::new(rt, 7, owner=child1)
    let rejected_ce : ScopedCell[Int32] = ScopedCell::empty(rt, owner=child1)
    let rejected_cb = ScopedCallback::new(rt, fn(x : Int32) { x }, owner=child1)
    let rejected_act = ScopedAction::new(rt, fn() { () }, owner=child1)
    let rejected_ambient = child1.with_scope(() => ScopedCell::new(rt, 9))
    if rejected_c.scope_idx != -1 ||
      rejected_ce.scope_idx != -1 ||
      rejected_cb.cell.scope_idx != -1 ||
      rejected_act.cell.scope_idx != -1 ||
      rejected_ambient.scope_idx != -1 {
      sibling_failures.push(
        "new bindings on disposing child1 must have scope_idx == -1",
      )
    }
    if !(rejected_c.state.val is None) ||
      !(rejected_cb.cell.state.val is None) ||
      !(rejected_act.cell.state.val is None) ||
      !(rejected_ambient.state.val is None) {
      sibling_failures.push("rejected bindings must not retain initial value")
    }
    if c1_slot.cleanups.unwrap().length() != cleanups_before {
      sibling_failures.push(
        "rejected bindings must not append cleanups to child1",
      )
    }
    saw_sibling_disposing = true
  })

  parent.dispose()
  assert_true(saw_sibling_disposing)
  assert_eq(sibling_failures, [])
  assert_true(cell1.state.val is None)
  assert_true(cb1.cell.state.val is None)
  assert_true(act1.cell.state.val is None)
  assert_true(rt.diagnostics().is_clean())

  // Same-scope LIFO cleanup window: a cleanup registered AFTER ScopedCell/Callback/Action
  // runs BEFORE their own cleanups while slot.flags == 0 and gen has incremented.
  let scope = rt.create_scope()
  let sc = ScopedCell::new(rt, 55, owner=scope)
  let scb = ScopedCallback::new(rt, fn(x : Int32) { x * 2 }, owner=scope)
  let sact = ScopedAction::new(rt, fn() { () }, owner=scope)
  let lifo_failures : Array[String] = []
  let mut saw_same_scope_lifo = false
  scope.on_cleanup(() => {
    if sc.state.val is None ||
      scb.cell.state.val is None ||
      sact.cell.state.val is None {
      lifo_failures.push(
        "same-scope LIFO states should still be populated before access",
      )
    }
    if sc.is_alive() || scb.is_alive() || sact.is_alive() {
      lifo_failures.push("same-scope LIFO primitives must not be alive")
    }
    if !(sc.get() is None) || !(sc.state.val is None) {
      lifo_failures.push("sc.get() must return None and clear state")
    }
    if sc.set(99) || !(sc.state.val is None) {
      lifo_failures.push("sc.set() must return false and not retain value")
    }
    if !(scb.call(2) is None) || !(scb.cell.state.val is None) {
      lifo_failures.push("scb.call() must return None and clear state")
    }
    if sact.run() || !(sact.cell.state.val is None) {
      lifo_failures.push("sact.run() must return false and clear state")
    }
    let rej = ScopedCell::new(rt, 123, owner=scope)
    if rej.scope_idx != -1 || !(rej.state.val is None) {
      lifo_failures.push("same-scope LIFO new binding must be rejected")
    }
    saw_same_scope_lifo = true
  })
  scope.dispose()
  assert_true(saw_same_scope_lifo)
  assert_eq(lifo_failures, [])
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: callback reentrancy self-dispose followed by set leaves internal state physically None" {
  let rt = Runtime::new()
  let s1 = rt.create_scope()
  let cb : ScopedCallback[Int32, Int32] = ScopedCallback::empty(rt, owner=s1)
  let mut cb_set_after_dispose = true
  assert_true(
    cb.set(fn(x : Int32) {
      s1.dispose()
      cb_set_after_dispose = cb.set(fn(y : Int32) { y + 1 })
      x + 5
    }),
  )
  assert_eq(cb.call(10), Some(15))
  assert_false(cb_set_after_dispose)
  assert_false(cb.is_alive())
  assert_true(cb.cell.state.val is None)

  let s2 = rt.create_scope()
  let act = ScopedAction::empty(rt, owner=s2)
  let mut act_set_after_dispose = true
  assert_true(
    act.set(fn() {
      s2.dispose()
      act_set_after_dispose = act.set(fn() { () })
    }),
  )
  assert_true(act.run())
  assert_false(act_set_after_dispose)
  assert_false(act.is_alive())
  assert_true(act.cell.state.val is None)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: QueueScheduler flush and clear scrub unused backing slots and bound peak capacity" {
  let sched = QueueScheduler::new()
  let ran : Ref[Int32] = Ref(0)
  for _i = 0; _i < 120; _i = _i + 1 {
    Scheduler::schedule(sched, fn() { ran.val += 1 })
  }
  assert_true(sched.queue.capacity() >= 120)
  sched.flush()
  assert_eq(ran.val, 120)
  assert_eq(sched.pending_count(), 0)
  assert_eq(sched.queue.capacity(), 0)

  for _i = 0; _i < 10; _i = _i + 1 {
    Scheduler::schedule(sched, fn() { ran.val += 1 })
  }
  assert_true(sched.queue.capacity() >= 10)
  sched.clear()
  assert_eq(sched.pending_count(), 0)
  assert_eq(sched.queue.capacity(), 0)
}
