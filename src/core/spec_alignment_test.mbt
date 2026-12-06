///|
struct SpecAlignItem {
  key : Int32
  meta : String
}

///|
/// Section 1: `atom.spec.ts` synchronous core alignment tests
test "spec-align(atom): external reads skip tracking, peek/raw never track, duplicate reads dedupe" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  let value = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let str_atom = root.with_scope(fn() { @core.Atom::new(rt, "a") })
  let bool_atom = root.with_scope(fn() { @core.Atom::new(rt, true) })
  let opt_atom : @core.Atom[Int32?] = root.with_scope(fn() {
    @core.Atom::new(rt, None)
  })

  // External reads skip tracking and create 0 edges
  assert_false(rt.is_tracking())
  assert_eq(value.get(), 1)
  assert_eq(value.peek(), 1)
  assert_eq(value.raw(), 1)
  assert_eq(str_atom.get(), "a")
  assert_eq(str_atom.raw(), "a")
  assert_eq(bool_atom.get(), true)
  assert_eq(opt_atom.get(), None)
  assert_eq(rt.diagnostics().active_edges, 0)

  // Primitive atom updates value and raw consistently
  str_atom.set("b")
  assert_eq(str_atom.get(), "b")
  assert_eq(str_atom.peek(), "b")
  assert_eq(str_atom.raw(), "b")
  opt_atom.set(Some(7))
  assert_eq(opt_atom.get(), Some(7))
  assert_eq(opt_atom.raw(), Some(7))

  // Inside autorun: duplicate reads of `value` create only 1 edge, while
  // peek()/raw() of `str_atom`/`bool_atom` create 0 edges.
  let seen : Array[Int32] = []
  let stop = @core.autorun(rt, fn() {
    let v1 = value.get()
    let v2 = value.get()
    ignore(str_atom.peek())
    ignore(bool_atom.raw())
    seen.push(v1 + v2)
  })
  assert_eq(seen, [2])
  assert_eq(rt.diagnostics().active_edges, 1)

  // Writes to peeked/raw atoms trigger 0 runs
  str_atom.set("c")
  bool_atom.set(false)
  assert_eq(seen, [2])

  // Equality short-circuiting on set & update
  value.set(2)
  value.set(2)
  value.update(fn(v) { v })
  value.set(3)
  assert_eq(seen, [2, 4, 6])

  // Stop releases edge immediately; subsequent writes trigger 0 runs
  stop.dispose()
  assert_eq(rt.diagnostics().active_edges, 0)
  value.set(4)
  assert_eq(seen, [2, 4, 6])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "spec-align(atom): multi-subscriber fan-out, selective stop, and diagnostics accounting" {
  let rt = @core.Runtime::new()
  let value = @core.Atom::new(rt, 1)
  let first_seen : Array[Int32] = []
  let second_seen : Array[Int32] = []
  let third_seen : Array[Int32] = []

  let stop_first = @core.autorun(rt, fn() { first_seen.push(value.get()) })
  let d1 = rt.diagnostics()
  assert_eq(d1.active_atoms, 1)
  assert_eq(d1.active_effects, 1)
  assert_eq(d1.active_edges, 1)
  assert_eq(d1.active_scopes, 1)

  let stop_second = @core.autorun(rt, fn() { second_seen.push(value.get()) })
  let stop_third = @core.autorun(rt, fn() { third_seen.push(value.get()) })
  assert_eq(rt.diagnostics().active_effects, 3)
  assert_eq(rt.diagnostics().active_edges, 3)

  value.set(2)
  assert_eq(first_seen, [1, 2])
  assert_eq(second_seen, [1, 2])
  assert_eq(third_seen, [1, 2])

  stop_second.dispose()
  assert_eq(rt.diagnostics().active_effects, 2)
  assert_eq(rt.diagnostics().active_edges, 2)

  value.set(3)
  assert_eq(first_seen, [1, 2, 3])
  assert_eq(second_seen, [1, 2])
  assert_eq(third_seen, [1, 2, 3])

  stop_first.dispose()
  stop_third.dispose()
  let after_stops = rt.diagnostics()
  assert_eq(after_stops.active_effects, 0)
  assert_eq(after_stops.active_edges, 0)
  assert_eq(after_stops.active_scopes, 0)
  assert_eq(after_stops.active_atoms, 1)

  value.set(4)
  assert_eq(first_seen, [1, 2, 3])
  assert_eq(third_seen, [1, 2, 3])

  value.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "spec-align(atom): manual track on Atom with batched triggers, custom eq, fixed, from_lazy, and disposed reads" {
  let rt = @core.Runtime::new()
  let value = @core.Atom::new(rt, 1)
  let seen : Array[Int32] = []

  // Manual effect subscribed directly to Atom via manual_track (aligns with atom.spec.ts)
  let eff_id = rt.create_manual_effect(fn() { seen.push(value.raw()) })
  rt.manual_track(eff_id, value.id().unwrap())
  seen.push(value.raw())
  assert_eq(seen, [1])
  assert_eq(rt.diagnostics().active_edges, 1)

  @core.batch(rt, fn() {
    value.set(2)
    value.set(3)
  })
  assert_eq(seen, [1, 3])

  rt.dispose_effect(eff_id)
  value.set(4)
  assert_eq(seen, [1, 3])
  assert_eq(rt.diagnostics().active_edges, 0)

  // Custom eq short-circuits update() too; fixed & from_lazy inside tracking
  let custom = @core.Atom::new_with_eq(rt, { key: 1, meta: "a", }, fn(
    x : SpecAlignItem,
    y : SpecAlignItem,
  ) {
    x.key == y.key
  })
  let fixed_atom = @core.Atom::fixed(100)
  let lazy_atom = @core.Atom::from_lazy(fn() { value.get() * 10 })
  let custom_runs = Ref(0)
  let h = @core.autorun(rt, fn() {
    custom_runs.val += 1
    ignore(custom.get())
    ignore(fixed_atom.get())
    ignore(lazy_atom.get())
  })
  assert_eq(custom_runs.val, 1)
  // Edges: custom + value (tracked through from_lazy), fixed adds 0
  assert_eq(rt.diagnostics().active_edges, 2)

  // update() returning equal key short-circuits
  custom.update(fn(x) { { key: x.key, meta: "b", } })
  assert_eq(custom_runs.val, 1)
  assert_eq(custom.raw().meta, "a")

  // value mutation triggers via from_lazy
  value.set(5)
  assert_eq(custom_runs.val, 2)

  // Disposed Atom read inside tracking creates 0 edges and returns last value
  value.dispose()
  let dead_read = Ref(0)
  let h_dead = @core.autorun(rt, fn() { dead_read.val = value.get() })
  assert_eq(dead_read.val, 5)
  // Only `custom -> h` edge remains
  assert_eq(rt.diagnostics().active_edges, 1)
  value.set(99)
  assert_eq(dead_read.val, 5)

  h_dead.dispose()
  h.dispose()
  custom.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
/// Section 2: `computed.spec.ts` synchronous core alignment tests
test "spec-align(computed): unsubscribed batch, nested batch, and throwing batch flush immediately" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. Single batch coalesces multiple atom updates for unsubscribed Computed
    let num1 = @core.Atom::new(rt, 1)
    let num2 = @core.Atom::new(rt, 2)
    let sum_runs = Ref(0)
    let sum = @core.Computed::new(rt, fn() {
      sum_runs.val += 1
      num1.get() + num2.get()
    })
    assert_eq(sum.get(), 3)
    assert_eq(sum_runs.val, 1)

    @core.batch(rt, fn() {
      num1.set(2)
      num2.set(3)
    })
    // Immediately recomputed on batch exit even with 0 autorun subscribers
    assert_eq(sum_runs.val, 2)
    assert_eq(sum.peek(), 5)
    assert_eq(sum.get(), 5)

    // 2. Nested batches flush only at outermost boundary (check sum.get() inside)
    let a = @core.Atom::new(rt, 1)
    let b = @core.Atom::new(rt, 2)
    let nested_runs = Ref(0)
    let nested_sum = @core.Computed::new(rt, fn() {
      nested_runs.val += 1
      a.get() + b.get()
    })
    assert_eq(nested_runs.val, 1)

    @core.batch(rt, () => {
      a.set(2)
      @core.batch(rt, fn() { b.set(3) })
      assert_eq(nested_sum.get(), 3)
      assert_eq(nested_runs.val, 1)
    })
    assert_eq(nested_runs.val, 2)
    assert_eq(nested_sum.get(), 5)

    // 3. Throwing batch still flushes unsubscribed Computed
    let x = @core.Atom::new(rt, 1)
    let dbl_runs = Ref(0)
    let doubled = @core.Computed::new(rt, fn() {
      dbl_runs.val += 1
      x.get() * 2
    })
    let threw = try {
      let _ : Unit = @core.batch(rt, fn() raise {
        x.set(2)
        fail("boom")
      })
      false
    } catch {
      _ => true
    }
    assert_true(threw)
    assert_false(rt.in_batch())
    assert_eq(dbl_runs.val, 2)
    assert_eq(doubled.peek(), 4)
    assert_eq(doubled.get(), 4)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "spec-align(computed): idempotent destroy across handle & runtime APIs, nested inner autorun/computed, and side-effect cleanup" {
  let rt = @core.Runtime::new()

  // 1. Destroy cleanup fires strictly once regardless of handle vs runtime API order
  let eff_clean1 = Ref(0)
  let eh1 = @core.autorun(rt, fn() {
    rt.on_cleanup(fn() { eff_clean1.val += 1 })
  })
  eh1.dispose()
  rt.dispose_effect(eh1.id())
  eh1.dispose()
  assert_eq(eff_clean1.val, 1)

  let eff_clean2 = Ref(0)
  let eh2 = @core.autorun(rt, fn() {
    rt.on_cleanup(fn() { eff_clean2.val += 1 })
  })
  rt.dispose_effect(eh2.id())
  eh2.dispose()
  rt.dispose_effect(eh2.id())
  assert_eq(eff_clean2.val, 1)

  let comp_clean1 = Ref(0)
  let c1 = @core.Computed::new_with_options(rt, eq=fn(x, y) { x == y }, fn(
    ctx,
  ) {
    ctx.on_cleanup(fn() { comp_clean1.val += 1 })
    1
  })
  c1.dispose()
  rt.dispose_signal(c1.id())
  c1.dispose()
  assert_eq(comp_clean1.val, 1)

  let comp_clean2 = Ref(0)
  let c2 = @core.Computed::new_with_options(rt, eq=fn(x, y) { x == y }, fn(
    ctx,
  ) {
    ctx.on_cleanup(fn() { comp_clean2.val += 1 })
    2
  })
  rt.dispose_signal(c2.id())
  c2.dispose()
  rt.dispose_signal(c2.id())
  assert_eq(comp_clean2.val, 1)

  // 2. Aligns with computed.spec.ts "should destroy inner computed"
  let inner_runs = Ref(0)
  let a = @core.Atom::new(rt, 0)
  let b = @core.Atom::new(rt, 0)
  let stop = @core.autorun(rt, fn() {
    ignore(a.get())
    ignore(
      @core.autorun(rt, fn() {
        ignore(b.get())
        inner_runs.val += 1
      }),
    )
  })
  assert_eq(inner_runs.val, 1)
  b.set(1)
  assert_eq(inner_runs.val, 2)
  a.set(1)
  assert_eq(inner_runs.val, 3)
  b.set(2)
  assert_eq(inner_runs.val, 4)
  stop.dispose()
  b.set(2)
  b.set(3)
  assert_eq(inner_runs.val, 4)
  assert_eq(rt.diagnostics().active_effects, 0)
  assert_eq(rt.diagnostics().active_edges, 0)

  // 3. Aligns with computed.spec.ts "should call cleanup method" (both autorun & Computed)
  let destroy_called = Ref(0)
  let run_atom = @core.Atom::new(rt, 1)
  let stop_ar = @core.autorun_with_options(rt, fn(ctx) {
    ignore(run_atom.get())
    ctx.on_cleanup(fn() { destroy_called.val += 1 })
  })
  assert_eq(destroy_called.val, 0)
  run_atom.set(2)
  assert_eq(destroy_called.val, 1)
  stop_ar.dispose()
  assert_eq(destroy_called.val, 2)

  let comp_destroy_called = Ref(0)
  let side_comp = @core.Computed::new_with_options(rt, eq=fn(x, y) { x == y }, fn(
    ctx,
  ) {
    let v = run_atom.get()
    ctx.on_cleanup(fn() { comp_destroy_called.val += 1 })
    v * 10
  })
  assert_eq(comp_destroy_called.val, 0)
  run_atom.set(3)
  assert_eq(comp_destroy_called.val, 1)
  assert_eq(side_comp.get(), 30)
  side_comp.dispose()
  assert_eq(comp_destroy_called.val, 2)

  a.dispose()
  b.dispose()
  run_atom.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "spec-align(computed): 3-node cycle A -> B -> C -> A, peek/raw untracked, and upstream disposal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. 3-node indirect cycle A -> B -> C -> A via try_get recovers cleanly
    let flag = @core.Atom::new(rt, false)
    let a_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let b_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let c_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let caught : Array[@core.SignalId] = []

    let ca = @core.Computed::new(rt, fn() {
      if flag.get() {
        b_ref.val.unwrap().get()
      } else {
        1
      }
    })
    let cb = @core.Computed::new(rt, fn() {
      if flag.get() {
        c_ref.val.unwrap().get()
      } else {
        2
      }
    })
    let cc = @core.Computed::new(rt, fn() {
      if flag.get() {
        a_ref.val.unwrap().try_get() catch {
          @core.CoreError::CyclicDependency(id) => {
            caught.push(id)
            -99
          }
        }
      } else {
        3
      }
    })
    a_ref.val = Some(ca)
    b_ref.val = Some(cb)
    c_ref.val = Some(cc)

    flag.set(true)
    assert_eq(caught, [ca.id()])
    assert_eq(cc.get(), -99)
    assert_eq(cb.get(), -99)
    assert_eq(ca.get(), -99)

    // 2. Computed::peek() and raw() inside downstream Computed/autorun add 0 edges
    let src = @core.Atom::new(rt, 10)
    let up = @core.Computed::new(rt, fn() { src.get() + 1 })
    let edges_before = rt.diagnostics().active_edges
    let down_runs = Ref(0)
    let down = @core.Computed::new(rt, fn() {
      down_runs.val += 1
      up.peek() + up.raw()
    })
    assert_eq(down.get(), 22)
    assert_eq(rt.diagnostics().active_edges, edges_before)
    src.set(20)
    assert_eq(up.get(), 21)
    assert_eq(down_runs.val, 1)
    assert_eq(down.get(), 22)

    // 3. Disposing upstream Computed detaches edges from surviving downstream cleanly
    let dep_runs = Ref(0)
    let tracked_down = @core.Computed::new(rt, fn() {
      dep_runs.val += 1
      up.get() * 2
    })
    assert_eq(tracked_down.get(), 42)
    let edges_with_up = rt.diagnostics().active_edges
    up.dispose()
    assert_false(up.is_alive())
    assert_true(tracked_down.is_alive())
    // Both `src -> up` and `up -> tracked_down` removed (2 edges)
    assert_eq(rt.diagnostics().active_edges, edges_with_up - 2)
    src.set(30)
    assert_eq(dep_runs.val, 1)
    assert_eq(tracked_down.get(), 42)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
/// Section 3: `common.spec.ts` synchronous core alignment tests
test "spec-align(common): autorun with Option atomComputed and container-owned lazy derived Computed" {
  let rt = @core.Runtime::new()

  // 1. Aligns with common.spec.ts "autorun with atomComputed"
  let atom1 : @core.Atom[Int32?] = @core.Atom::new(rt, None)
  let computed1 = @core.Computed::new(rt, fn() { atom1.get() })
  let history : Array[Int32?] = []
  let h1 = @core.autorun(rt, fn() { history.push(computed1.get()) })
  assert_eq(history, [None])
  atom1.set(Some(1))
  assert_eq(history, [None, Some(1)])
  h1.dispose()
  computed1.dispose()
  atom1.dispose()

  // 2. Architectural core equivalent of common.spec.ts "autorun should not destroy length":
  //    a container owns its own `OwnerScope` and lazily initializes derived Computed views
  //    under `container_scope.with_scope(...)` when first read inside a caller's autorun.
  let container_scope = rt.create_scope()
  let count_atom = container_scope.with_scope(fn() { @core.Atom::new(rt, 0) })
  let derived_len : Ref[@core.Computed[Int32]?] = Ref(None)
  let get_length = fn() -> Int32 {
    match derived_len.val {
      Some(c) => c.get()
      None => {
        let c = container_scope.with_scope(fn() {
          @core.Computed::new(rt, fn() { count_atom.get() })
        })
        derived_len.val = Some(c)
        c.get()
      }
    }
  }

  let len_history : Array[Int32] = []
  let ar = @core.autorun(rt, fn() { len_history.push(get_length()) })
  assert_eq(len_history, [0])
  assert_true(derived_len.val.unwrap().is_alive())

  count_atom.set(1)
  assert_eq(len_history, [0, 1])
  assert_true(derived_len.val.unwrap().is_alive())

  count_atom.set(2)
  assert_eq(len_history, [0, 1, 2])
  assert_true(derived_len.val.unwrap().is_alive())

  // Disposing caller autorun must NOT destroy container-owned derived Computed
  ar.dispose()
  assert_true(derived_len.val.unwrap().is_alive())
  count_atom.set(3)
  assert_eq(derived_len.val.unwrap().get(), 3)

  // Disposing container_scope cleans up everything with zero residue
  container_scope.dispose()
  assert_false(derived_len.val.unwrap().is_alive())
  assert_true(rt.diagnostics().is_clean())
}

///|
test "spec-align(common): once_with_options(QueueScheduler) drives multi-step state transition from Run 1" {
  // Deterministic core equivalent of common.spec.ts "once has default scheduler":
  // on Run 1, `once` reads `pending` (true) and mutates `status` to "processing";
  // it must be scheduled onto `q` so Run 2 subscribes to `processing`, and Run 3
  // observes `processing == false` after `status.set("done")` and self-disposes.
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()
  let stopped = Ref(false)
  let runs = Ref(0)

  let mut status_opt : @core.Atom[String]? = None
  let mut pending_opt : @core.Computed[Bool]? = None
  let mut processing_opt : @core.Computed[Bool]? = None
  let mut once_h_opt : @core.EffectHandle? = None

  root.with_scope(fn() {
    let status = @core.Atom::new(rt, "pending")
    let pending = @core.Computed::new(rt, fn() { status.get() == "pending" })
    let processing = @core.Computed::new(rt, fn() {
      status.get() == "processing"
    })
    status_opt = Some(status)
    pending_opt = Some(pending)
    processing_opt = Some(processing)

    let h = @core.once_with_options(rt, scheduler=q, fn(_ctx) {
      runs.val += 1
      if pending.get() {
        status.set("processing")
        false
      } else if !processing.get() {
        stopped.val = true
        true
      } else {
        false
      }
    })
    once_h_opt = Some(h)
  })

  let status = status_opt.unwrap()
  let pending = pending_opt.unwrap()
  let processing = processing_opt.unwrap()
  let once_h = once_h_opt.unwrap()

  // After initial run: status transitioned to "processing", `once` queued for Run 2
  assert_eq(runs.val, 1)
  assert_false(pending.raw())
  assert_true(processing.raw())
  assert_false(stopped.val)
  assert_eq(q.pending_count(), 1)

  // Flush Run 2: sees pending == false, processing == true -> subscribes to processing
  q.flush()
  assert_eq(runs.val, 2)
  assert_false(stopped.val)
  assert_true(once_h.is_alive())
  assert_eq(q.pending_count(), 0)

  // External transition to "done" schedules Run 3
  status.set("done")
  assert_false(pending.raw())
  assert_false(processing.raw())
  assert_false(stopped.val)
  assert_eq(q.pending_count(), 1)

  // Flush Run 3: sees processing == false -> sets stopped = true and self-disposes
  q.flush()
  assert_eq(runs.val, 3)
  assert_true(stopped.val)
  assert_false(once_h.is_alive())
  assert_eq(rt.diagnostics().active_effects, 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "spec-align(common): sync autorun mutating newly-read atom on Run 1 converges cleanly" {
  let rt = @core.Runtime::new()
  let a = @core.Atom::new(rt, 0)
  let log : Array[Int32] = []

  let h = @core.autorun(rt, fn() {
    let v = a.get()
    log.push(v)
    if v == 0 {
      a.set(1)
    }
  })
  assert_eq(log, [0, 1])
  assert_eq(a.raw(), 1)

  // Triggering again on Run 2 behaves identically
  a.set(0)
  assert_eq(log, [0, 1, 0, 1])

  h.dispose()
  a.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic on_change rejects atom from another runtime" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let a2 = @core.Atom::new(rt2, 1)
  ignore(@core.on_change(rt1, a2, fn(_, _) { () }))
}
