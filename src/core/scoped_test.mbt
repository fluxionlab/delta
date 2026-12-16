///|
priv struct CycleComponent {
  id : Int32
  mut hits : Int32
  on_event : @core.ScopedCallback[Int32, Int32]
  on_click : @core.ScopedAction
  peer : @core.ScopedCell[CycleComponent]
}

///|
test "ScopedCell basic lifecycle: new, empty, get, set, clear, reuse, and dispose" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()

  let explicit = @core.ScopedCell::new(rt, 10, owner=scope)
  let ambient = scope.with_scope(() => @core.ScopedCell::new(rt, "hello"))
  let empty_cell : @core.ScopedCell[Int32] = @core.ScopedCell::empty(
    rt,
    owner=scope,
  )

  assert_true(explicit.is_alive())
  assert_true(ambient.is_alive())
  assert_true(empty_cell.is_alive())
  assert_eq(explicit.get(), Some(10))
  assert_eq(ambient.get(), Some("hello"))
  assert_eq(empty_cell.get(), None)

  // Repeated set overwrites value cleanly.
  assert_true(explicit.set(20))
  assert_true(explicit.set(30))
  assert_eq(explicit.get(), Some(30))
  assert_true(empty_cell.set(99))
  assert_eq(empty_cell.get(), Some(99))

  // Manual clear is idempotent and preserves liveness for future set().
  explicit.clear()
  explicit.clear()
  assert_true(explicit.is_alive())
  assert_eq(explicit.get(), None)
  assert_true(explicit.set(42))
  assert_eq(explicit.get(), Some(42))

  // Scope disposal clears all bound cells and rejects subsequent writes.
  scope.dispose()
  scope.dispose()
  assert_false(explicit.is_alive())
  assert_false(ambient.is_alive())
  assert_false(empty_cell.is_alive())
  assert_eq(explicit.get(), None)
  assert_eq(ambient.get(), None)
  assert_eq(empty_cell.get(), None)
  assert_false(explicit.set(1))
  assert_false(ambient.set("world"))
  assert_false(empty_cell.set(2))
  explicit.clear()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "ScopedCallback and ScopedAction lifecycle: new, empty, set, clear, call/run, and dispose" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()

  let cb = @core.ScopedCallback::new(rt, fn(x : Int32) { x * 2 }, owner=scope)
  let empty_cb : @core.ScopedCallback[Int32, Int32] = scope.with_scope(() => {
    @core.ScopedCallback::empty(rt)
  })
  let mut count = 0
  let act = @core.ScopedAction::new(rt, fn() { count += 1 }, owner=scope)
  let empty_act = scope.with_scope(() => @core.ScopedAction::empty(rt))

  assert_true(cb.is_alive())
  assert_true(empty_cb.is_alive())
  assert_true(act.is_alive())
  assert_true(empty_act.is_alive())

  assert_eq(cb.call(5), Some(10))
  assert_eq(empty_cb.call(5), None)
  assert_true(act.run())
  assert_eq(count, 1)
  assert_false(empty_act.run())

  assert_true(empty_cb.set(fn(x : Int32) { x + 7 }))
  assert_eq(empty_cb.call(5), Some(12))
  assert_true(empty_act.set(fn() { count += 10 }))
  assert_true(empty_act.run())
  assert_eq(count, 11)

  // Manual clear is idempotent and allows later re-set while scope is alive.
  cb.clear()
  cb.clear()
  act.clear()
  act.clear()
  assert_true(cb.is_alive())
  assert_true(act.is_alive())
  assert_eq(cb.call(5), None)
  assert_false(act.run())
  assert_true(cb.set(fn(x : Int32) { x * 3 }))
  assert_true(act.set(fn() { count += 100 }))
  assert_eq(cb.call(5), Some(15))
  assert_true(act.run())
  assert_eq(count, 111)

  scope.dispose()
  assert_false(cb.is_alive())
  assert_false(empty_cb.is_alive())
  assert_false(act.is_alive())
  assert_false(empty_act.is_alive())
  assert_eq(cb.call(5), None)
  assert_eq(empty_cb.call(5), None)
  assert_false(act.run())
  assert_false(empty_act.run())
  assert_false(cb.set(fn(x : Int32) { x }))
  assert_false(act.set(fn() { count += 1 }))
  assert_eq(count, 111)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "bidirectional Component <-> Callback/Peer cycle breaks completely on scope.dispose()" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()

  let comp_a : CycleComponent = {
    id: 1,
    hits: 0,
    on_event: @core.ScopedCallback::empty(rt, owner=scope),
    on_click: @core.ScopedAction::empty(rt, owner=scope),
    peer: @core.ScopedCell::empty(rt, owner=scope),
  }
  let comp_b : CycleComponent = {
    id: 2,
    hits: 0,
    on_event: @core.ScopedCallback::empty(rt, owner=scope),
    on_click: @core.ScopedAction::empty(rt, owner=scope),
    peer: @core.ScopedCell::empty(rt, owner=scope),
  }

  // Construct mutual peer cycle AND component <-> callback closure cycles.
  let self_a = @core.ScopedCell::new(rt, comp_a, owner=scope)
  let self_b = @core.ScopedCell::new(rt, comp_b, owner=scope)
  assert_true(comp_a.peer.set(comp_b))
  assert_true(comp_b.peer.set(comp_a))
  assert_true(
    comp_a.on_event.set(fn(delta : Int32) {
      match self_a.get() {
        Some(c) => {
          c.hits += delta
          match c.peer.get() {
            Some(p) => c.hits + p.id
            None => c.hits
          }
        }
        None => -1
      }
    }),
  )
  assert_true(
    comp_a.on_click.set(fn() {
      match self_a.get() {
        Some(c) => c.hits += 1
        None => ()
      }
    }),
  )
  assert_true(
    comp_b.on_event.set(fn(delta : Int32) {
      match self_b.get() {
        Some(c) => {
          c.hits += delta
          c.hits
        }
        None => -1
      }
    }),
  )
  assert_true(
    comp_b.on_click.set(fn() {
      match self_b.get() {
        Some(c) => c.hits += 2
        None => ()
      }
    }),
  )

  assert_eq(comp_a.on_event.call(10), Some(12))
  assert_true(comp_a.on_click.run())
  assert_eq(comp_a.hits, 11)
  assert_eq(comp_b.on_event.call(3), Some(3))
  assert_true(comp_b.on_click.run())
  assert_eq(comp_b.hits, 5)
  assert_eq(comp_a.peer.get().unwrap().id, 2)
  assert_eq(comp_b.peer.get().unwrap().id, 1)

  // Disposing the owning scope must clear every cycle edge automatically.
  scope.dispose()
  assert_false(self_a.is_alive())
  assert_false(self_b.is_alive())
  assert_true(self_a.get() is None)
  assert_true(self_b.get() is None)
  assert_true(comp_a.peer.get() is None)
  assert_true(comp_b.peer.get() is None)
  assert_eq(comp_a.on_event.call(1), None)
  assert_eq(comp_b.on_event.call(1), None)
  assert_false(comp_a.on_click.run())
  assert_false(comp_b.on_click.run())
  assert_false(comp_a.peer.set(comp_b))
  assert_false(comp_a.on_event.set(fn(x) { x }))
  assert_false(comp_a.on_click.set(fn() { () }))
  assert_true(rt.diagnostics().is_clean())
}

///|
test "strict owner validation rejects missing, foreign, disposed, and recycled owners without fallback" {
  let rt = @core.Runtime::new()
  let empty_diag = rt.diagnostics()

  // No active scope: all three primitives (new & empty) reject without allocation.
  let c0 = @core.ScopedCell::new(rt, 1)
  let ce0 : @core.ScopedCell[Int32] = @core.ScopedCell::empty(rt)
  let cb0 = @core.ScopedCallback::new(rt, fn(x : Int32) { x })
  let cbe0 : @core.ScopedCallback[Int32, Int32] = @core.ScopedCallback::empty(
    rt,
  )
  let a0 = @core.ScopedAction::new(rt, fn() { () })
  let ae0 = @core.ScopedAction::empty(rt)
  assert_false(c0.is_alive())
  assert_false(ce0.is_alive())
  assert_false(cb0.is_alive())
  assert_false(cbe0.is_alive())
  assert_false(a0.is_alive())
  assert_false(ae0.is_alive())
  assert_eq(c0.get(), None)
  assert_false(c0.set(2))
  assert_false(ce0.set(2))
  assert_eq(cb0.call(1), None)
  assert_false(cb0.set(fn(x) { x }))
  assert_false(cbe0.set(fn(x) { x }))
  assert_false(a0.run())
  assert_false(a0.set(fn() { () }))
  assert_false(ae0.set(fn() { () }))
  assert_eq(rt.diagnostics(), empty_diag)

  let ambient = rt.create_scope()
  let other = @core.Runtime::new()
  let foreign = other.create_scope()
  assert_eq(foreign.id(), ambient.id())
  let other_before = other.diagnostics()

  let dead = rt.create_scope()
  dead.dispose()

  ambient.with_scope(() => {
    let before = rt.diagnostics()

    // Explicit foreign or dead owner inside live ambient scope must NOT fall back.
    let c_f = @core.ScopedCell::new(rt, 1, owner=foreign)
    let cb_f = @core.ScopedCallback::new(
      rt,
      fn(x : Int32) { x + 1 },
      owner=foreign,
    )
    let a_f = @core.ScopedAction::new(rt, fn() { () }, owner=foreign)
    let c_d = @core.ScopedCell::new(rt, 1, owner=dead)
    let cb_d = @core.ScopedCallback::new(
      rt,
      fn(x : Int32) { x + 1 },
      owner=dead,
    )
    let a_d = @core.ScopedAction::new(rt, fn() { () }, owner=dead)
    assert_false(c_f.is_alive())
    assert_false(cb_f.is_alive())
    assert_false(a_f.is_alive())
    assert_false(c_d.is_alive())
    assert_false(cb_d.is_alive())
    assert_false(a_d.is_alive())
    assert_eq(c_f.get(), None)
    assert_eq(cb_f.call(1), None)
    assert_false(a_f.run())
    assert_eq(c_d.get(), None)
    assert_eq(cb_d.call(1), None)
    assert_false(a_d.run())
    assert_eq(rt.diagnostics(), before)
    assert_eq(other.diagnostics(), other_before)

    // Recycled slot (same index, bumped generation) must still reject stale `dead`.
    let replacement = rt.create_detached_scope()
    assert_eq(replacement.id().index(), dead.id().index())
    assert_true(replacement.id().gen() != dead.id().gen())
    let reused_diag = rt.diagnostics()

    let c_stale = @core.ScopedCell::new(rt, 5, owner=dead)
    let ce_stale : @core.ScopedCell[Int32] = @core.ScopedCell::empty(
      rt,
      owner=dead,
    )
    let cb_stale = @core.ScopedCallback::new(
      rt,
      fn(x : Int32) { x },
      owner=dead,
    )
    let cbe_stale : @core.ScopedCallback[Int32, Int32] = @core.ScopedCallback::empty(
      rt,
      owner=dead,
    )
    let a_stale = @core.ScopedAction::new(rt, fn() { () }, owner=dead)
    let ae_stale = @core.ScopedAction::empty(rt, owner=dead)
    assert_false(c_stale.is_alive())
    assert_false(ce_stale.is_alive())
    assert_false(cb_stale.is_alive())
    assert_false(cbe_stale.is_alive())
    assert_false(a_stale.is_alive())
    assert_false(ae_stale.is_alive())
    assert_false(c_stale.set(6))
    assert_false(ce_stale.set(6))
    assert_false(cb_stale.set(fn(x) { x }))
    assert_false(cbe_stale.set(fn(x) { x }))
    assert_false(a_stale.set(fn() { () }))
    assert_false(ae_stale.set(fn() { () }))

    let ce_f : @core.ScopedCell[Int32] = @core.ScopedCell::empty(
      rt,
      owner=foreign,
    )
    let cbe_f : @core.ScopedCallback[Int32, Int32] = @core.ScopedCallback::empty(
      rt,
      owner=foreign,
    )
    let ae_f = @core.ScopedAction::empty(rt, owner=foreign)
    assert_false(ce_f.is_alive())
    assert_false(cbe_f.is_alive())
    assert_false(ae_f.is_alive())
    assert_false(ce_f.set(1))
    assert_false(cbe_f.set(fn(x) { x }))
    assert_false(ae_f.set(fn() { () }))

    dead.with_scope(() => {
      assert_false(@core.ScopedCell::new(rt, 7).is_alive())
      assert_false(
        @core.ScopedCallback::new(rt, fn(x : Int32) { x }).is_alive(),
      )
      assert_false(@core.ScopedAction::new(rt, fn() { () }).is_alive())
    })

    assert_eq(rt.diagnostics(), reused_diag)
    assert_true(rt.is_scope_empty(replacement.id()))
    assert_true(rt.is_scope_empty(ambient.id()))
    assert_true(other.is_scope_empty(foreign.id()))
    replacement.dispose()
  })

  ambient.dispose()
  foreign.dispose()
  assert_true(rt.diagnostics().is_clean())
  assert_true(other.diagnostics().is_clean())
}

///|
test "pause_collect_child, without_owner, lazy scopes, and lazy effect reruns" {
  let rt = @core.Runtime::new()
  let owner = rt.create_scope()

  // 1) Nested pause_collect_child still attaches; without_owner rejects omitted owner
  //    but still allows explicit live owner.
  let (paused_cell, paused_cb, paused_act, explicit_in_without) = owner.with_scope(() => {
      rt.pause_collect_child()
      rt.pause_collect_child()
      let pc = @core.ScopedCell::new(rt, 10)
      let pcb = @core.ScopedCallback::new(rt, fn(x : Int32) { x + 1 })
      let mut ran = 0
      let pact = @core.ScopedAction::new(rt, fn() { ran += 1 })
      assert_true(pc.is_alive())
      assert_true(pcb.is_alive())
      assert_true(pact.is_alive())
      assert_true(pact.run())
      assert_eq(ran, 1)

      let explicit = rt.without_owner(() => {
        let before = rt.diagnostics()
        assert_false(@core.ScopedCell::new(rt, 1).is_alive())
        assert_false(
          @core.ScopedCallback::new(rt, fn(x : Int32) { x }).is_alive(),
        )
        assert_false(@core.ScopedAction::new(rt, fn() { () }).is_alive())
        assert_eq(rt.diagnostics(), before)
        @core.ScopedCell::new(rt, 77, owner~)
      })
      rt.resume_collect_child()
      rt.resume_collect_child()
      (pc, pcb, pact, explicit)
    },
  )
  assert_eq(explicit_in_without.get(), Some(77))
  owner.dispose()
  assert_false(paused_cell.is_alive())
  assert_false(paused_cb.is_alive())
  assert_false(paused_act.is_alive())
  assert_false(explicit_in_without.is_alive())
  assert_eq(paused_cell.get(), None)
  assert_eq(paused_cb.call(1), None)
  assert_false(paused_act.run())
  assert_eq(explicit_in_without.get(), None)
  assert_true(rt.diagnostics().is_clean())

  // 2) Lazy scope: explicit owner (valid or invalid) does NOT materialize lazy scope;
  //    omitted owner (even under pause_collect_child) DOES materialize it.
  let explicit_owner = rt.create_scope()
  let dead = rt.create_scope()
  dead.dispose()
  rt.enter_lazy_scope()
  let c_exp = @core.ScopedCell::new(rt, 1, owner=explicit_owner)
  assert_true(c_exp.is_alive())
  let before_dead = rt.diagnostics()
  assert_false(@core.ScopedCell::new(rt, 2, owner=dead).is_alive())
  assert_eq(rt.diagnostics(), before_dead)
  assert_true(rt.exit_lazy_scope() is None)
  explicit_owner.dispose()
  assert_false(c_exp.is_alive())

  rt.enter_lazy_scope()
  rt.pause_collect_child()
  let lazy_cell = @core.ScopedCell::new(rt, 123)
  let lazy_cb = @core.ScopedCallback::new(rt, fn(x : Int32) { x * 2 })
  let lazy_act = @core.ScopedAction::new(rt, fn() { () })
  rt.resume_collect_child()
  let materialized = rt.exit_lazy_scope().unwrap()
  assert_eq(lazy_cell.get(), Some(123))
  assert_eq(lazy_cb.call(3), Some(6))
  assert_true(lazy_act.run())
  materialized.dispose()
  assert_false(lazy_cell.is_alive())
  assert_false(lazy_cb.is_alive())
  assert_false(lazy_act.is_alive())
  assert_true(rt.diagnostics().is_clean())

  // 3) Lazy effect reruns: previous iteration's cells die on rerun; self-disposing
  //    effect rejects new bindings cleanly.
  let tick = @core.Atom::new(rt, 0)
  let mut effect : @core.EffectHandle? = None
  let cells : Array[@core.ScopedCell[Int32]] = []
  let cbs : Array[@core.ScopedCallback[Int32, Int32]] = []
  let acts : Array[@core.ScopedAction] = []
  effect = Some(
    rt.attach_probed_autorun_plain([tick.id().unwrap()], () => {
      let cur = tick.get()
      if cur == 2 {
        effect.unwrap().dispose()
      }
      cells.push(@core.ScopedCell::new(rt, cur))
      cbs.push(@core.ScopedCallback::new(rt, fn(x) { x + cur }))
      acts.push(@core.ScopedAction::new(rt, fn() { () }))
    }),
  )
  tick.set(1)
  assert_eq(cells.length(), 1)
  assert_true(cells[0].is_alive())
  assert_eq(cells[0].get(), Some(1))
  assert_eq(cbs[0].call(10), Some(11))
  assert_true(acts[0].run())

  tick.set(2)
  assert_eq(cells.length(), 2)
  assert_false(cells[0].is_alive())
  assert_eq(cells[0].get(), None)
  assert_false(cbs[0].is_alive())
  assert_eq(cbs[0].call(10), None)
  assert_false(acts[0].is_alive())
  assert_false(acts[0].run())
  assert_false(cells[1].is_alive())
  assert_eq(cells[1].get(), None)
  assert_false(cells[1].set(99))
  assert_false(cbs[1].is_alive())
  assert_false(acts[1].is_alive())

  tick.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 4) Standard autorun reruns: each rerun disposes previous iteration's primitives
  //    and rejects creating new ones inside rerun cleanup.
  let root = rt.create_scope()
  let count = root.with_scope(() => @core.Atom::new(rt, 1))
  let run_cells : Array[@core.ScopedCell[Int32]] = []
  let mut cleanup_rejected_ok = false
  let _eff = root.with_scope(() => {
    @core.autorun(rt, () => {
      let v = count.get()
      run_cells.push(@core.ScopedCell::new(rt, v))
      rt.on_cleanup(() => {
        if !@core.ScopedCell::new(rt, 999).is_alive() {
          cleanup_rejected_ok = true
        }
      })
    })
  })
  assert_eq(run_cells.length(), 1)
  assert_true(run_cells[0].is_alive())
  assert_eq(run_cells[0].get(), Some(1))
  count.set(2)
  assert_eq(run_cells.length(), 2)
  assert_false(run_cells[0].is_alive())
  assert_eq(run_cells[0].get(), None)
  assert_true(run_cells[1].is_alive())
  assert_eq(run_cells[1].get(), Some(2))
  assert_true(cleanup_rejected_ok)
  root.dispose()
  assert_false(run_cells[1].is_alive())
  assert_eq(run_cells[1].get(), None)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "DISPOSING parent cleanup and sibling child teardown reject new/set/get/call/run" {
  let rt = @core.Runtime::new()
  let parent = rt.create_scope()
  let child1 = parent.with_scope(() => rt.create_scope())
  let child2 = parent.with_scope(() => rt.create_scope())

  let p_cell = @core.ScopedCell::new(rt, 1, owner=parent)
  let p_cb = @core.ScopedCallback::new(
    rt,
    fn(x : Int32) { x + 1 },
    owner=parent,
  )
  let p_act = @core.ScopedAction::new(rt, fn() { () }, owner=parent)
  let c1_cell = @core.ScopedCell::new(rt, 2, owner=child1)
  let c1_cb = @core.ScopedCallback::new(
    rt,
    fn(x : Int32) { x + 2 },
    owner=child1,
  )
  let c1_act = @core.ScopedAction::new(rt, fn() { () }, owner=child1)

  let log : Array[String] = []
  let failures : Array[String] = []
  child2.on_cleanup(() => {
    log.push("child2")
    if c1_cell.is_alive() || c1_cb.is_alive() || c1_act.is_alive() {
      failures.push("child2: child1 primitives must not be alive")
    }
    if c1_cell.get() != None || c1_cell.set(99) {
      failures.push("child2: child1 cell get/set must fail")
    }
    if c1_cb.call(5) != None || c1_cb.set(fn(x) { x }) {
      failures.push("child2: child1 cb call/set must fail")
    }
    if c1_act.run() || c1_act.set(fn() { () }) {
      failures.push("child2: child1 act run/set must fail")
    }
    if @core.ScopedCell::new(rt, 3, owner=child1).is_alive() ||
      @core.ScopedCell::new(rt, 3, owner=parent).is_alive() ||
      @core.ScopedCell::new(rt, 3).is_alive() ||
      @core.ScopedCallback::new(rt, fn(x : Int32) { x }, owner=child1).is_alive() ||
      @core.ScopedAction::new(rt, fn() { () }, owner=child1).is_alive() {
      failures.push("child2: new bindings during teardown must fail")
    }
    child1.with_scope(() => {
      if @core.ScopedCell::new(rt, 4).is_alive() ||
        @core.ScopedCallback::new(rt, fn(x : Int32) { x }).is_alive() ||
        @core.ScopedAction::new(rt, fn() { () }).is_alive() {
        failures.push("child2: child1.with_scope bindings must fail")
      }
    })
  })

  child1.on_cleanup(() => {
    log.push("child1")
    if p_cell.is_alive() ||
      p_cell.get() != None ||
      p_cell.set(88) ||
      p_cb.call(1) != None ||
      p_act.run() {
      failures.push("child1: parent primitives must be rejected")
    }
  })

  parent.on_cleanup(() => {
    log.push("parent")
    if p_cell.is_alive() || p_cb.is_alive() || p_act.is_alive() {
      failures.push("parent: own primitives must not be alive")
    }
    if @core.ScopedCell::new(rt, 5, owner=parent).is_alive() ||
      @core.ScopedCell::new(rt, 5).is_alive() ||
      @core.ScopedCallback::new(rt, fn(x : Int32) { x }, owner=parent).is_alive() ||
      @core.ScopedAction::new(rt, fn() { () }, owner=parent).is_alive() {
      failures.push("parent: new bindings during parent cleanup must fail")
    }
  })

  parent.dispose()
  assert_eq(log, ["child2", "child1", "parent"])
  assert_eq(failures, [])
  assert_true(rt.diagnostics().is_clean())
}

///|
test "ScopedCallback and ScopedAction reentrancy: self-clear, self-set, and self-dispose" {
  let rt = @core.Runtime::new()

  // 1) Reentrant clear() during call() / run()
  let s_clear = rt.create_scope()
  let cb_clear : @core.ScopedCallback[Int32, Int32] = @core.ScopedCallback::empty(
    rt,
    owner=s_clear,
  )
  assert_true(
    cb_clear.set(fn(x : Int32) {
      cb_clear.clear()
      x + 1
    }),
  )
  assert_eq(cb_clear.call(10), Some(11))
  assert_eq(cb_clear.call(10), None)
  assert_true(cb_clear.is_alive())
  assert_true(cb_clear.set(fn(x : Int32) { x + 2 }))
  assert_eq(cb_clear.call(10), Some(12))

  let mut act_hits = 0
  let act_clear = @core.ScopedAction::empty(rt, owner=s_clear)
  assert_true(
    act_clear.set(fn() {
      act_clear.clear()
      act_hits += 1
    }),
  )
  assert_true(act_clear.run())
  assert_eq(act_hits, 1)
  assert_false(act_clear.run())
  assert_true(act_clear.is_alive())
  assert_true(act_clear.set(fn() { act_hits += 10 }))
  assert_true(act_clear.run())
  assert_eq(act_hits, 11)
  s_clear.dispose()

  // 2) Reentrant set() during call() / run()
  let s_set = rt.create_scope()
  let cb_set : @core.ScopedCallback[Int32, Int32] = @core.ScopedCallback::empty(
    rt,
    owner=s_set,
  )
  let mut cb_reentrant_set_ok = false
  assert_true(
    cb_set.set(fn(x : Int32) {
      cb_reentrant_set_ok = cb_set.set(fn(y : Int32) { y * 10 })
      x + 1
    }),
  )
  assert_eq(cb_set.call(3), Some(4))
  assert_true(cb_reentrant_set_ok)
  assert_eq(cb_set.call(3), Some(30))

  let log : Array[String] = []
  let act_set = @core.ScopedAction::empty(rt, owner=s_set)
  let mut act_reentrant_set_ok = false
  assert_true(
    act_set.set(fn() {
      log.push("first")
      act_reentrant_set_ok = act_set.set(fn() { log.push("second") })
    }),
  )
  assert_true(act_set.run())
  assert_true(act_reentrant_set_ok)
  assert_true(act_set.run())
  assert_eq(log, ["first", "second"])
  s_set.dispose()

  // 3) Reentrant scope.dispose() during call() / run() + nested re-invocation & set
  let s_disp_cb = rt.create_scope()
  let cb_disp : @core.ScopedCallback[Int32, Int32] = @core.ScopedCallback::empty(
    rt,
    owner=s_disp_cb,
  )
  let mut nested_cb_res : Int32? = Some(-1)
  let mut cb_reset_ok = true
  assert_true(
    cb_disp.set(fn(x : Int32) {
      s_disp_cb.dispose()
      nested_cb_res = cb_disp.call(x + 1)
      cb_reset_ok = cb_disp.set(fn(y : Int32) { y })
      x * 2
    }),
  )
  assert_eq(cb_disp.call(7), Some(14))
  assert_eq(nested_cb_res, None)
  assert_false(cb_reset_ok)
  assert_false(cb_disp.is_alive())
  assert_eq(cb_disp.call(7), None)

  let s_disp_act = rt.create_scope()
  let act_disp = @core.ScopedAction::empty(rt, owner=s_disp_act)
  let mut nested_act_ok = true
  let mut act_reset_ok = true
  assert_true(
    act_disp.set(fn() {
      s_disp_act.dispose()
      nested_act_ok = act_disp.run()
      act_reset_ok = act_disp.set(fn() { () })
    }),
  )
  assert_true(act_disp.run())
  assert_false(nested_act_ok)
  assert_false(act_reset_ok)
  assert_false(act_disp.is_alive())
  assert_false(act_disp.run())

  assert_true(rt.diagnostics().is_clean())
}
