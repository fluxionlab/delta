///|
struct TaggedRecord {
  id : Int32
  tag : String
}

///|
struct RecordingScheduler {
  log : Array[String]
  tasks : Array[() -> Unit]
}

///|
impl @core.Scheduler for RecordingScheduler with fn schedule(self, task) {
  self.log.push("scheduled")
  self.tasks.push(task)
}

///|
test "computed basic sync evaluation, chaining, peek/raw, and custom signal trigger" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let runs_sum = Ref(0)
  let runs_doubled = Ref(0)
  let custom_val = Ref(5)
  let runs_custom = Ref(0)

  root.with_scope(() => {
    let a = @core.Atom::new(rt, 1)
    let b = @core.Atom::new(rt, 2)
    let sum = @core.Computed::new(rt, fn() {
      runs_sum.val += 1
      a.get() + b.get()
    })
    let doubled = @core.Computed::new(rt, fn() {
      runs_doubled.val += 1
      sum.get() * 2
    })

    // Sync initial evaluation on construction
    assert_eq(runs_sum.val, 1)
    assert_eq(runs_doubled.val, 1)
    assert_eq(sum.get(), 3)
    assert_eq(sum.peek(), 3)
    assert_eq(sum.raw(), 3)
    assert_eq(doubled.get(), 6)
    assert_eq(rt.diagnostics().active_computeds, 2)
    assert_eq(rt.diagnostics().created_computeds, 2)

    // Updating a propagates through chain once
    a.set(3)
    assert_eq(sum.get(), 5)
    assert_eq(doubled.get(), 10)
    assert_eq(runs_sum.val, 2)
    assert_eq(runs_doubled.val, 2)

    // Setting equal value short-circuits completely
    a.set(3)
    assert_eq(runs_sum.val, 2)
    assert_eq(runs_doubled.val, 2)

    // Updating b propagates through chain once
    b.set(4)
    assert_eq(sum.get(), 7)
    assert_eq(doubled.get(), 14)
    assert_eq(runs_sum.val, 3)
    assert_eq(runs_doubled.val, 3)

    // Custom signal drives dependent Computed via track_signal / notify_signal
    let sig = rt.create_custom_signal()
    let from_custom = @core.Computed::new(rt, fn() {
      runs_custom.val += 1
      rt.track_signal(sig)
      custom_val.val * 3
    })
    assert_eq(from_custom.get(), 15)
    assert_eq(runs_custom.val, 1)

    custom_val.val = 8
    rt.notify_signal(sig)
    assert_eq(from_custom.get(), 24)
    assert_eq(runs_custom.val, 2)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "computed dynamic branch pruning drops active_edges and stops old dep triggers" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let runs = Ref(0)

  root.with_scope(() => {
    let flag = @core.Atom::new(rt, true)
    let a = @core.Atom::new(rt, 10)
    let b = @core.Atom::new(rt, 20)
    let c = @core.Atom::new(rt, 30)

    let derived = @core.Computed::new(rt, fn() {
      runs.val += 1
      if flag.get() {
        a.get() + b.get()
      } else {
        c.get()
      }
    })

    assert_eq(derived.get(), 30)
    assert_eq(runs.val, 1)
    // Edges: flag, a, b -> 3
    assert_eq(rt.diagnostics().active_edges, 3)

    // Unread `c` does not trigger
    c.set(31)
    assert_eq(runs.val, 1)

    // Switch branch: edges drop from 3 to 2 (flag, c)
    flag.set(false)
    assert_eq(derived.get(), 31)
    assert_eq(runs.val, 2)
    assert_eq(rt.diagnostics().active_edges, 2)

    // Old deps `a` and `b` trigger 0 recomputations
    a.set(99)
    b.set(88)
    assert_eq(runs.val, 2)
    assert_eq(derived.get(), 31)

    // New dep `c` triggers normally
    c.set(50)
    assert_eq(derived.get(), 50)
    assert_eq(runs.val, 3)

    // Switch back: edges grow from 2 back to 3 (flag, a, b)
    flag.set(true)
    assert_eq(derived.get(), 187)
    assert_eq(runs.val, 4)
    assert_eq(rt.diagnostics().active_edges, 3)

    // Now `c` is pruned and triggers 0 recomputations
    c.set(999)
    assert_eq(runs.val, 4)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "computed glitch-free static diamond and deep multi-layer diamond" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. Classic diamond: a -> {b, c} -> d
    let a = @core.Atom::new(rt, 1)
    let b_runs = Ref(0)
    let c_runs = Ref(0)
    let d_runs = Ref(0)
    let observed_d : Array[(Int32, Int32)] = []

    let b = @core.Computed::new(rt, fn() {
      b_runs.val += 1
      a.get() * 2
    })
    let c = @core.Computed::new(rt, fn() {
      c_runs.val += 1
      a.get() * 10
    })
    let d = @core.Computed::new(rt, fn() {
      d_runs.val += 1
      let bv = b.get()
      let cv = c.get()
      observed_d.push((bv, cv))
      bv + cv
    })

    assert_eq(d.get(), 12)
    assert_eq(b_runs.val, 1)
    assert_eq(c_runs.val, 1)
    assert_eq(d_runs.val, 1)

    a.set(2)
    assert_eq(d.get(), 24)
    assert_eq(b_runs.val, 2)
    assert_eq(c_runs.val, 2)
    assert_eq(d_runs.val, 2)
    // Never observed torn (4, 10) or (2, 20)
    assert_eq(observed_d, [(2, 10), (4, 20)])

    // 2. Deep 4-layer asymmetric diamond with skip edges:
    //    src -> l1a, src -> l1b, src -> top (skip!)
    //    l1a -> l2a, l1a -> l2b, l1b -> l2b
    //    l2a -> l3, l2b -> l3
    //    {src, l1a, l2b, l3} -> top
    let src = @core.Atom::new(rt, 1)
    let l1a_runs = Ref(0)
    let l1b_runs = Ref(0)
    let l2a_runs = Ref(0)
    let l2b_runs = Ref(0)
    let l3_runs = Ref(0)
    let top_runs = Ref(0)
    let torn_detected = Ref(false)

    let l1a = @core.Computed::new(rt, fn() {
      l1a_runs.val += 1
      src.get() + 1
    })
    let l1b = @core.Computed::new(rt, fn() {
      l1b_runs.val += 1
      src.get() + 2
    })
    let l2a = @core.Computed::new(rt, fn() {
      l2a_runs.val += 1
      l1a.get() * 2
    })
    let l2b = @core.Computed::new(rt, fn() {
      l2b_runs.val += 1
      l1a.get() + l1b.get()
    })
    let l3 = @core.Computed::new(rt, fn() {
      l3_runs.val += 1
      l2a.get() + l2b.get()
    })
    let top = @core.Computed::new(rt, fn() {
      top_runs.val += 1
      let s = src.get()
      let v1a = l1a.get()
      let v2b = l2b.get()
      let v3 = l3.get()
      // Verify consistency invariant across all layers
      if v1a != s + 1 || v2b != 2 * s + 3 || v3 != 4 * s + 5 {
        torn_detected.val = true
      }
      s + v1a + v2b + v3
    })

    assert_eq(top.get(), 1 + 2 + 5 + 9)
    assert_false(torn_detected.val)

    for step = 2; step <= 5; step = step + 1 {
      src.set(step)
      assert_false(torn_detected.val)
      assert_eq(top.get(), step + (step + 1) + (2 * step + 3) + (4 * step + 5))
      assert_eq(l1a_runs.val, step)
      assert_eq(l1b_runs.val, step)
      assert_eq(l2a_runs.val, step)
      assert_eq(l2b_runs.val, step)
      assert_eq(l3_runs.val, step)
      assert_eq(top_runs.val, step)
    }
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "computed dynamic rewiring diamond pulls dirty/check upstream glitch-free" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // Case A: c is subscribed to `a` BEFORE `x -> b -> d`, so `c` pops first in
    // the Kahn ready queue and dynamically reads `d` (which is `Check` behind
    // `b` (`Check`) behind `x` (`Dirty`)).
    let a = @core.Atom::new(rt, 0)
    let x_runs = Ref(0)
    let b_runs = Ref(0)
    let d_runs = Ref(0)
    let c_runs = Ref(0)
    let d_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let b_ref : Ref[@core.Computed[Int32]?] = Ref(None)

    // Created FIRST so `c` precedes `x` in `a.subscribers`
    let c = @core.Computed::new(rt, fn() {
      c_runs.val += 1
      let av = a.get()
      if av > 0 {
        let dv = d_ref.val.unwrap().get()
        let bv = b_ref.val.unwrap().get()
        av + bv + dv
      } else {
        0
      }
    })
    let x = @core.Computed::new(rt, fn() {
      x_runs.val += 1
      a.get() + 1
    })
    let b = @core.Computed::new(rt, fn() {
      b_runs.val += 1
      x.get() * 10
    })
    let d = @core.Computed::new(rt, fn() {
      d_runs.val += 1
      b.get() + 1
    })
    b_ref.val = Some(b)
    d_ref.val = Some(d)

    assert_eq(c.get(), 0)
    assert_eq(x_runs.val, 1)
    assert_eq(b_runs.val, 1)
    assert_eq(d_runs.val, 1)
    assert_eq(c_runs.val, 1)

    // a = 1 -> x = 2, b = 20, d = 21, c = 1 + 20 + 21 = 42.
    // Every single node must evaluate EXACTLY once (runs == 2) with zero glitch!
    a.set(1)
    assert_eq(x.get(), 2)
    assert_eq(b.get(), 20)
    assert_eq(d.get(), 21)
    assert_eq(c.get(), 42)
    assert_eq(x_runs.val, 2)
    assert_eq(b_runs.val, 2)
    assert_eq(d_runs.val, 2)
    assert_eq(c_runs.val, 2)

    // Subsequent update now has static edges: still 1 eval per node
    a.set(2)
    assert_eq(c.get(), 2 + 30 + 31)
    assert_eq(x_runs.val, 3)
    assert_eq(b_runs.val, 3)
    assert_eq(d_runs.val, 3)
    assert_eq(c_runs.val, 3)

    // Case B: Dependency direction reversal on branch flip (NO false cycle!).
    // When flag == false: `second` reads `first`.
    // When flag == true:  `first` reads `second` while `second` returns 42.
    let flag = @core.Atom::new(rt, false)
    let second_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let first = @core.Computed::new(rt, fn() {
      if flag.get() {
        second_ref.val.unwrap().get() + 1
      } else {
        10
      }
    })
    let second = @core.Computed::new(rt, fn() {
      if flag.get() {
        42
      } else {
        first.get() * 2
      }
    })
    second_ref.val = Some(second)

    assert_eq(first.get(), 10)
    assert_eq(second.get(), 20)

    flag.set(true)
    assert_eq(second.get(), 42)
    assert_eq(first.get(), 43)

    flag.set(false)
    assert_eq(first.get(), 10)
    assert_eq(second.get(), 20)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "computed early cutoff with default Eq, custom eq, and diamond skip" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. Diamond early cutoff with built-in Eq
    let a = @core.Atom::new(rt, 1)
    let parity_runs = Ref(0)
    let sign_runs = Ref(0)
    let joined_runs = Ref(0)
    let leaf_runs = Ref(0)

    let parity = @core.Computed::new(rt, fn() {
      parity_runs.val += 1
      a.get() % 2
    })
    let sign = @core.Computed::new(rt, fn() {
      sign_runs.val += 1
      a.get() > 0
    })
    let joined = @core.Computed::new(rt, fn() {
      joined_runs.val += 1
      (parity.get(), sign.get())
    })
    let leaf = @core.Computed::new(rt, fn() {
      leaf_runs.val += 1
      let (p, s) = joined.get()
      if s {
        p + 10
      } else {
        p
      }
    })

    assert_eq(leaf.get(), 11)
    assert_eq(joined_runs.val, 1)
    assert_eq(leaf_runs.val, 1)

    // 1 -> 3: both parity (1) and sign (true) unchanged -> joined & leaf skipped!
    a.set(3)
    assert_eq(parity_runs.val, 2)
    assert_eq(sign_runs.val, 2)
    assert_eq(joined_runs.val, 1)
    assert_eq(leaf_runs.val, 1)
    assert_eq(leaf.get(), 11)

    // 3 -> 4: parity changes (1 -> 0), sign unchanged -> joined & leaf run once
    a.set(4)
    assert_eq(parity_runs.val, 3)
    assert_eq(sign_runs.val, 3)
    assert_eq(joined_runs.val, 2)
    assert_eq(leaf_runs.val, 2)
    assert_eq(leaf.get(), 10)

    // 2. Custom eq early cutoff via Computed::new_with_eq
    let raw_id = @core.Atom::new(rt, 1)
    let raw_tag = @core.Atom::new(rt, "v1")
    let rec_runs = Ref(0)
    let downstream_runs = Ref(0)

    let rec = @core.Computed::new_with_eq(
      rt,
      fn() {
        rec_runs.val += 1
        { id: raw_id.get(), tag: raw_tag.get(), }
      },
      fn(x, y) { x.id == y.id },
    )
    let downstream = @core.Computed::new(rt, fn() {
      downstream_runs.val += 1
      rec.get().id * 100
    })

    assert_eq(downstream.get(), 100)
    assert_eq(rec_runs.val, 1)
    assert_eq(downstream_runs.val, 1)

    // Changing only tag: custom eq treats record as equal -> downstream runs 0 times
    raw_tag.set("v2")
    assert_eq(rec_runs.val, 2)
    assert_eq(downstream_runs.val, 1)
    assert_eq(rec.peek().tag, "v1")

    // Changing id: custom eq sees inequality -> downstream updates once
    raw_id.set(2)
    assert_eq(rec_runs.val, 3)
    assert_eq(downstream_runs.val, 2)
    assert_eq(rec.peek().tag, "v2")
    assert_eq(downstream.get(), 200)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "computed on_cleanup LIFO, nested child scope disposal, and idempotent dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let events : Array[String] = []
  let inner_runs = Ref(0)

  root.with_scope(() => {
    let outer_atom = @core.Atom::new(rt, 1)
    let inner_atom = @core.Atom::new(rt, 10)
    let mut detached_from_pause : @core.Atom[Int32]? = None
    let scope_matched = Ref(false)

    let outer = @core.Computed::new_with_options(rt, eq=fn(x, y) { x == y }, fn(
      ctx,
    ) {
      let ov = outer_atom.get()
      ctx.on_cleanup(fn() { events.push("ctx-cleanup-1-\{ov}") })
      rt.on_cleanup(fn() { events.push("rt-cleanup-2-\{ov}") })
      scope_matched.val = rt.current_scope() == Some(ctx.scope_id())

      // Nested child computed created inside outer's eval_scope must be
      // disposed automatically before every recompute and on outer dispose
      let inner = @core.Computed::new(rt, fn() {
        inner_runs.val += 1
        let iv = inner_atom.get()
        rt.on_cleanup(fn() { events.push("inner-cleanup-\{ov}-\{iv}") })
        ov * 100 + iv
      })

      // Verify TrackContext pause/resume child collection on round 1
      if ov == 1 && detached_from_pause is None {
        ctx.pause_collect_child()
        detached_from_pause = Some(@core.Atom::new(rt, 777))
        ctx.resume_collect_child()
      }

      inner.get()
    })

    assert_eq(outer.get(), 110)
    assert_true(scope_matched.val)
    assert_eq(inner_runs.val, 1)
    assert_eq(events, [])

    // Updating inner_atom recomputes inner (runs inner cleanup) and updates outer
    //Wait: outer reads inner.get(), so inner changing also triggers outer!
    inner_atom.set(20)
    assert_eq(outer.get(), 120)
    // Verify LIFO cleanup ran for previous outer & inner
    assert_true(events.length() >= 3)

    events.clear()
    let runs_before = inner_runs.val
    outer_atom.set(2)
    assert_eq(outer.get(), 220)
    assert_eq(inner_runs.val, runs_before + 1)
    // Child scope (inner) disposed before outer's LIFO cleanups
    assert_eq(events, [
      "inner-cleanup-1-20", "rt-cleanup-2-1", "ctx-cleanup-1-1",
    ])

    // Explicit idempotent dispose of outer cleans up inner + outer once
    events.clear()
    outer.dispose()
    outer.dispose()
    assert_false(outer.is_alive())
    assert_eq(events, [
      "inner-cleanup-2-20", "rt-cleanup-2-2", "ctx-cleanup-1-2",
    ])

    // Further writes to inner_atom / outer_atom trigger 0 runs
    let runs_after_dispose = inner_runs.val
    inner_atom.set(30)
    outer_atom.set(3)
    assert_eq(inner_runs.val, runs_after_dispose)

    // Atom created while child collection was paused survived outer.dispose()
    let detached = detached_from_pause.unwrap()
    assert_true(detached.is_alive())
    detached.dispose()
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "computed direct and indirect cycle detection via try_get recovers cleanly" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. Direct self-cycle via try_get
    let flag1 = @core.Atom::new(rt, false)
    let self_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let direct_caught : Array[@core.SignalId] = []

    let self_c = @core.Computed::new(rt, fn() {
      if flag1.get() {
        self_ref.val.unwrap().try_get() catch {
          @core.CoreError::CyclicDependency(id) => {
            direct_caught.push(id)
            -10
          }
        }
      } else {
        1
      }
    })
    self_ref.val = Some(self_c)
    assert_eq(self_c.get(), 1)

    flag1.set(true)
    assert_eq(self_c.get(), -10)
    assert_eq(direct_caught, [self_c.id()])

    // 2. Indirect cycle A -> B -> A via Check dep pre-pull in try_get
    let flag2 = @core.Atom::new(rt, false)
    let b_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let indirect_caught_a : Array[@core.SignalId] = []

    let ca = @core.Computed::new(rt, fn() {
      if flag2.get() {
        b_ref.val.unwrap().try_get() catch {
          @core.CoreError::CyclicDependency(id) => {
            indirect_caught_a.push(id)
            -20
          }
        }
      } else {
        5
      }
    })
    // cb depends ONLY on ca (so when flag2 changes, cb is `Check` behind ca)
    let cb = @core.Computed::new(rt, fn() { ca.get() + 1 })
    b_ref.val = Some(cb)
    assert_eq(ca.get(), 5)
    assert_eq(cb.get(), 6)

    flag2.set(true)
    assert_eq(indirect_caught_a, [ca.id()])
    assert_eq(ca.get(), -20)
    assert_eq(cb.get(), -19)

    // 3. Indirect dynamic cycle A -> B -> A where B catches A.try_get()
    let flag3 = @core.Atom::new(rt, false)
    let a3_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let b3_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let indirect_caught_b : Array[@core.SignalId] = []

    let a3 = @core.Computed::new(rt, fn() {
      if flag3.get() {
        b3_ref.val.unwrap().get()
      } else {
        10
      }
    })
    let b3 = @core.Computed::new(rt, fn() {
      if flag3.get() {
        a3_ref.val.unwrap().try_get() catch {
          @core.CoreError::CyclicDependency(id) => {
            indirect_caught_b.push(id)
            -30
          }
        }
      } else {
        20
      }
    })
    a3_ref.val = Some(a3)
    b3_ref.val = Some(b3)

    flag3.set(true)
    assert_eq(indirect_caught_b, [a3.id()])
    assert_eq(b3.get(), -30)
    assert_eq(a3.get(), -30)

    // Verify normal computation continues unaffected after all cycle recoveries
    let ok_atom = @core.Atom::new(rt, 3)
    let ok_comp = @core.Computed::new(rt, fn() { ok_atom.get() * 4 })
    assert_eq(ok_comp.get(), 12)
    ok_atom.set(5)
    assert_eq(ok_comp.get(), 20)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic computed direct self-cycle via get aborts" {
  let rt = @core.Runtime::new()
  let flag = @core.Atom::new(rt, false)
  let c_ref : Ref[@core.Computed[Int32]?] = Ref(None)
  let c = @core.Computed::new(rt, fn() {
    if flag.get() {
      c_ref.val.unwrap().get()
    } else {
      0
    }
  })
  c_ref.val = Some(c)
  flag.set(true)
}

///|
test "panic computed indirect cycle A -> B -> A via get aborts" {
  let rt = @core.Runtime::new()
  let flag = @core.Atom::new(rt, false)
  let a_ref : Ref[@core.Computed[Int32]?] = Ref(None)
  let b_ref : Ref[@core.Computed[Int32]?] = Ref(None)
  let a = @core.Computed::new(rt, fn() {
    if flag.get() {
      b_ref.val.unwrap().get()
    } else {
      1
    }
  })
  let b = @core.Computed::new(rt, fn() {
    if flag.get() {
      a_ref.val.unwrap().get()
    } else {
      2
    }
  })
  a_ref.val = Some(a)
  b_ref.val = Some(b)
  flag.set(true)
}

///|
test "computed with QueueScheduler defers, coalesces, propagates, skips disposed, and clears" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    let q = @core.QueueScheduler::new()
    let a = @core.Atom::new(rt, 1)
    let b = @core.Atom::new(rt, 2)
    let sched_runs = Ref(0)
    let downstream_runs = Ref(0)

    let deferred = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        sched_runs.val += 1
        a.get() + b.get()
      },
    )
    let downstream = @core.Computed::new(rt, fn() {
      downstream_runs.val += 1
      deferred.get() * 10
    })

    // Initial evaluation runs synchronously
    assert_eq(deferred.get(), 3)
    assert_eq(downstream.get(), 30)
    assert_eq(sched_runs.val, 1)
    assert_eq(downstream_runs.val, 1)
    assert_eq(q.pending_count(), 0)

    // Multiple upstream writes coalesce into 1 pending task; value stays old until flush
    a.set(2)
    b.set(3)
    a.set(10)
    assert_eq(q.pending_count(), 1)
    assert_eq(deferred.get(), 3)
    assert_eq(downstream.get(), 30)
    assert_eq(sched_runs.val, 1)
    assert_eq(downstream_runs.val, 1)

    // Explicit flush executes once and propagates synchronously to downstream
    q.flush()
    assert_eq(q.pending_count(), 0)
    assert_eq(deferred.get(), 13)
    assert_eq(downstream.get(), 130)
    assert_eq(sched_runs.val, 2)
    assert_eq(downstream_runs.val, 2)

    // Early cutoff before QueueScheduler: sync intermediate unchanged => 0 enqueued tasks
    let parity = @core.Computed::new(rt, fn() { a.get() % 2 })
    let after_parity_runs = Ref(0)
    let after_parity = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        after_parity_runs.val += 1
        parity.get() + 100
      },
    )
    assert_eq(after_parity.get(), 100)
    assert_eq(after_parity_runs.val, 1)

    // a: 10 -> 12 (parity stays 0): after_parity NOT enqueued!
    // (deferred IS enqueued because deferred depends directly on a)
    a.set(12)
    q.flush()
    assert_eq(deferred.get(), 15)
    assert_eq(after_parity_runs.val, 1)

    // Cascading QueueScheduler computeds both resolve in a single flush()
    let c2_runs = Ref(0)
    let c2 = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        c2_runs.val += 1
        deferred.get() + 1
      },
    )
    assert_eq(c2.get(), 16)
    assert_eq(c2_runs.val, 1)

    b.set(5)
    assert_eq(q.pending_count(), 1)
    q.flush()
    assert_eq(q.pending_count(), 0)
    assert_eq(deferred.get(), 17)
    assert_eq(c2.get(), 18)
    assert_eq(c2_runs.val, 2)

    // Disposing a scheduled computed (and recycling its slot) before flush safely skips task
    let doomed_runs = Ref(0)
    let doomed = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        doomed_runs.val += 1
        b.get() * 2
      },
    )
    assert_eq(doomed.get(), 10)
    assert_eq(doomed_runs.val, 1)

    b.set(6)
    assert_true(q.pending_count() >= 1)
    doomed.dispose()
    // Recycle doomed's slot immediately before flushing stale task
    let replacement_runs = Ref(0)
    let replacement = @core.Computed::new(rt, fn() {
      replacement_runs.val += 1
      a.get()
    })
    assert_eq(replacement.get(), 12)
    assert_eq(replacement_runs.val, 1)

    q.flush()
    assert_eq(doomed_runs.val, 1)
    assert_eq(replacement.get(), 12)
    assert_eq(replacement_runs.val, 1)

    // QueueScheduler::clear discards pending tasks without running them
    let clear_runs = Ref(0)
    let q2 = @core.QueueScheduler::new()
    let clear_c = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q2,
      fn(_ctx) {
        clear_runs.val += 1
        a.get() + 50
      },
    )
    assert_eq(clear_c.get(), 62)
    assert_eq(clear_runs.val, 1)
    a.set(20)
    assert_eq(q2.pending_count(), 1)
    q2.clear()
    assert_eq(q2.pending_count(), 0)
    q2.flush()
    assert_eq(clear_runs.val, 1)
    assert_eq(clear_c.get(), 62)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "computed with SyncScheduler and custom Scheduler trait implementation" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. Built-in SyncScheduler updates immediately and propagates downstream
    let sync = @core.SyncScheduler::new()
    let a = @core.Atom::new(rt, 2)
    let s_runs = Ref(0)
    let d_runs = Ref(0)

    let sc = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=sync,
      fn(_ctx) {
        s_runs.val += 1
        a.get() * 3
      },
    )
    let dc = @core.Computed::new(rt, fn() {
      d_runs.val += 1
      sc.get() + 1
    })

    assert_eq(sc.get(), 6)
    assert_eq(dc.get(), 7)
    assert_eq(s_runs.val, 1)
    assert_eq(d_runs.val, 1)

    a.set(4)
    assert_eq(sc.get(), 12)
    assert_eq(dc.get(), 13)
    assert_eq(s_runs.val, 2)
    assert_eq(d_runs.val, 2)

    // 2. External user-defined Scheduler trait implementation
    let custom_sched : RecordingScheduler = { log: [], tasks: [], }
    let c_runs = Ref(0)
    let cc = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=custom_sched,
      fn(_ctx) {
        c_runs.val += 1
        a.get() + 100
      },
    )
    assert_eq(cc.get(), 104)
    assert_eq(c_runs.val, 1)
    assert_eq(custom_sched.log, [])

    a.set(5)
    assert_eq(custom_sched.log, ["scheduled"])
    assert_eq(c_runs.val, 1)
    assert_eq(cc.get(), 104)

    custom_sched.tasks[0]()
    assert_eq(c_runs.val, 2)
    assert_eq(cc.get(), 105)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "computed mid-wave intermediate disposal never starves live downstream (DEF-01)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. Sibling disposes mid in same wave
    let a = @core.Atom::new(rt, 1)
    let mid_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let leaf_runs = Ref(0)

    let killer = @core.Computed::new(rt, fn() {
      let v = a.get()
      if v == 2 {
        match mid_ref.val {
          Some(m) => m.dispose()
          None => ()
        }
      }
      v
    })
    let mid = @core.Computed::new(rt, fn() { a.get() * 10 })
    mid_ref.val = Some(mid)
    let leaf = @core.Computed::new(rt, fn() {
      leaf_runs.val += 1
      let av = a.get()
      if mid.is_alive() {
        av + mid.get()
      } else {
        av
      }
    })

    assert_eq(killer.get(), 1)
    assert_eq(leaf.get(), 11)
    assert_eq(leaf_runs.val, 1)

    a.set(2)
    assert_false(mid.is_alive())
    assert_eq(leaf_runs.val, 2)
    assert_eq(leaf.get(), 2)

    // 2. Mid self-disposes in on_cleanup while leaf also depends on source
    let b = @core.Atom::new(rt, 1)
    let mid2_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let leaf2_runs = Ref(0)

    let mid2 = @core.Computed::new(rt, fn() {
      let v = b.get()
      rt.on_cleanup(fn() {
        match mid2_ref.val {
          Some(m) => m.dispose()
          None => ()
        }
      })
      v * 10
    })
    mid2_ref.val = Some(mid2)
    let leaf2 = @core.Computed::new(rt, fn() {
      leaf2_runs.val += 1
      let bv = b.get()
      if mid2.is_alive() {
        bv + mid2.get()
      } else {
        bv
      }
    })

    assert_eq(leaf2.get(), 11)
    assert_eq(leaf2_runs.val, 1)

    b.set(2)
    assert_false(mid2.is_alive())
    assert_eq(leaf2_runs.val, 2)
    assert_eq(leaf2.get(), 2)

    // 3. Mid self-disposes inside its own getter body while live leaf depends on both
    let d = @core.Atom::new(rt, 1)
    let mid3_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let leaf3_runs = Ref(0)

    let mid3 = @core.Computed::new(rt, fn() {
      let v = d.get()
      if v == 2 {
        match mid3_ref.val {
          Some(m) => m.dispose()
          None => ()
        }
      }
      v * 10
    })
    mid3_ref.val = Some(mid3)
    let leaf3 = @core.Computed::new(rt, fn() {
      leaf3_runs.val += 1
      let dv = d.get()
      if mid3.is_alive() {
        dv + mid3.get()
      } else {
        dv * 5
      }
    })

    assert_eq(leaf3.get(), 11)
    assert_eq(leaf3_runs.val, 1)

    d.set(2)
    assert_false(mid3.is_alive())
    assert_eq(leaf3_runs.val, 2)
    assert_eq(leaf3.get(), 10)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "QueueScheduler clear allows re-scheduling single, shared, and flush-cleared computeds (DEF-02)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    let q = @core.QueueScheduler::new()
    let a = @core.Atom::new(rt, 10)
    let c1_runs = Ref(0)
    let c2_runs = Ref(0)

    let c1 = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        c1_runs.val += 1
        a.get() + 50
      },
    )
    let c2 = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        c2_runs.val += 1
        a.get() * 2
      },
    )

    assert_eq(c1.get(), 60)
    assert_eq(c2.get(), 20)
    assert_eq(q.pending_count(), 0)

    // Multiple writes coalesce (1 task per computed = 2 total)
    a.set(20)
    a.set(25)
    assert_eq(q.pending_count(), 2)

    // Clear discards both tasks
    q.clear()
    assert_eq(q.pending_count(), 0)
    q.flush()
    assert_eq(c1_runs.val, 1)
    assert_eq(c2_runs.val, 1)
    assert_eq(c1.get(), 60)
    assert_eq(c2.get(), 20)

    // Subsequent write MUST re-enqueue both computeds!
    a.set(30)
    assert_eq(q.pending_count(), 2)
    // Another write before flush still coalesces to 2
    a.set(35)
    assert_eq(q.pending_count(), 2)

    q.flush()
    assert_eq(q.pending_count(), 0)
    assert_eq(c1_runs.val, 2)
    assert_eq(c2_runs.val, 2)
    assert_eq(c1.get(), 85)
    assert_eq(c2.get(), 70)

    // Calling clear() inside a task during flush() cancels remaining tasks AND
    // still lets them re-enqueue on subsequent writes!
    let q3 = @core.QueueScheduler::new()
    let s = @core.Atom::new(rt, 1)
    let second_runs = Ref(0)
    let first = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q3,
      fn(_ctx) {
        let v = s.get()
        if v == 2 {
          q3.clear()
        }
        v
      },
    )
    let second = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q3,
      fn(_ctx) {
        second_runs.val += 1
        s.get() * 10
      },
    )
    assert_eq(first.get(), 1)
    assert_eq(second.get(), 10)
    assert_eq(second_runs.val, 1)

    s.set(2)
    assert_eq(q3.pending_count(), 2)
    q3.flush()
    assert_eq(first.get(), 2)
    // second was cancelled by q3.clear() inside first
    assert_eq(second_runs.val, 1)
    assert_eq(second.get(), 10)

    // Next update re-enqueues second properly
    s.set(3)
    assert_eq(q3.pending_count(), 2)
    q3.flush()
    assert_eq(first.get(), 3)
    assert_eq(second_runs.val, 2)
    assert_eq(second.get(), 30)

    // Early cutoff before QueueScheduler still enqueues 0 tasks even after clear
    let q4 = @core.QueueScheduler::new()
    let p_src = @core.Atom::new(rt, 1)
    let parity = @core.Computed::new(rt, fn() { p_src.get() % 2 })
    let after_p_runs = Ref(0)
    let after_p = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q4,
      fn(_ctx) {
        after_p_runs.val += 1
        parity.get() + 10
      },
    )
    assert_eq(after_p.get(), 11)
    p_src.set(2)
    assert_eq(q4.pending_count(), 1)
    q4.clear()
    // 2 -> 4 keeps parity == 0 (unchanged), so 0 tasks enqueued
    p_src.set(4)
    assert_eq(q4.pending_count(), 0)
    // 4 -> 5 changes parity to 1, re-enqueues 1 task
    p_src.set(5)
    assert_eq(q4.pending_count(), 1)
    q4.flush()
    assert_eq(after_p_runs.val, 2)
    assert_eq(after_p.get(), 11)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "computed acyclic dynamic direction reversal handles [x, b], [b, x], and dirty old deps (DEF-03)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. c is Check with dep order [x, b]; x changes -> c turns Dirty and drops b
    let flag1 = @core.Atom::new(rt, false)
    let c1_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let a1 = @core.Computed::new(rt, fn() {
      if flag1.get() {
        c1_ref.val.unwrap().get() + 1
      } else {
        10
      }
    })
    let b1 = @core.Computed::new(rt, fn() { a1.get() + 1 })
    let x1 = @core.Computed::new(rt, fn() { if flag1.get() { 2 } else { 1 } })
    let c1 = @core.Computed::new(rt, fn() {
      if x1.get() == 1 {
        b1.get()
      } else {
        99
      }
    })
    c1_ref.val = Some(c1)

    assert_eq(c1.get(), 11)
    flag1.set(true)
    assert_eq(c1.get(), 99)
    assert_eq(a1.get(), 100)
    assert_eq(b1.get(), 101)

    // 2. c is Check with reverse dep order [b, x]; x changes -> c turns Dirty and drops b!
    let flag2 = @core.Atom::new(rt, false)
    let c2_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let a2 = @core.Computed::new(rt, fn() {
      if flag2.get() {
        c2_ref.val.unwrap().get() + 1
      } else {
        10
      }
    })
    let b2 = @core.Computed::new(rt, fn() { a2.get() + 1 })
    let x2 = @core.Computed::new(rt, fn() { if flag2.get() { 2 } else { 1 } })
    // On initial eval (flag2 == false), read b2 BEFORE x2 so c2.deps = [b2, x2].
    // When flag2 == true, x2 becomes 2, so c2 returns 99 without reading b2!
    let c2_first_run = Ref(true)
    let c2 = @core.Computed::new(rt, fn() {
      if c2_first_run.val {
        c2_first_run.val = false
        let bv = b2.get()
        let xv = x2.get()
        bv + xv
      } else if x2.get() == 1 {
        b2.get()
      } else {
        99
      }
    })
    c2_ref.val = Some(c2)

    assert_eq(c2.get(), 12)
    flag2.set(true)
    assert_eq(c2.get(), 99)
    assert_eq(a2.get(), 100)
    assert_eq(b2.get(), 101)

    // 3. c is initially Dirty with old dep b (depending on a on eval_stack), new branch skips b
    let flag3 = @core.Atom::new(rt, false)
    let c3_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let a3 = @core.Computed::new(rt, fn() {
      if flag3.get() {
        c3_ref.val.unwrap().get() + 1
      } else {
        5
      }
    })
    let b3 = @core.Computed::new(rt, fn() { a3.get() * 2 })
    let c3 = @core.Computed::new(rt, fn() {
      if flag3.get() {
        77
      } else {
        b3.get()
      }
    })
    c3_ref.val = Some(c3)

    assert_eq(c3.get(), 10)
    flag3.set(true)
    assert_eq(c3.get(), 77)
    assert_eq(a3.get(), 78)
    assert_eq(b3.get(), 156)

    // 4. True indirect cycle a -> c -> b -> a (when x does NOT change) MUST still raise CyclicDependency
    let flag4 = @core.Atom::new(rt, false)
    let c4_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let caught4 : Array[@core.SignalId] = []
    let a4 = @core.Computed::new(rt, fn() {
      if flag4.get() {
        c4_ref.val.unwrap().try_get() catch {
          @core.CoreError::CyclicDependency(id) => {
            caught4.push(id)
            -44
          }
        }
      } else {
        10
      }
    })
    let b4 = @core.Computed::new(rt, fn() { a4.get() + 1 })
    // x4 always returns 1 (unchanged!), so c4 stays Check and truly cycles back to a4!
    let x4 = @core.Computed::new(rt, fn() {
      ignore(flag4.get())
      1
    })
    let c4 = @core.Computed::new(rt, fn() {
      if x4.get() == 1 {
        b4.get()
      } else {
        99
      }
    })
    c4_ref.val = Some(c4)

    assert_eq(c4.get(), 11)
    flag4.set(true)
    assert_eq(caught4, [a4.id()])
    assert_eq(a4.get(), -44)
    assert_eq(b4.get(), -43)
    assert_eq(c4.get(), -43)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "QueueScheduler and custom Scheduler re-dirtying during flush converges to latest value (DEF-04)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. QueueScheduler getter writes own upstream Atom (without clear)
    let q = @core.QueueScheduler::new()
    let a = @core.Atom::new(rt, 1)
    let a_runs = Ref(0)
    let ca = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        a_runs.val += 1
        let v = a.get()
        if v == 2 {
          a.set(3)
        }
        v * 10
      },
    )
    assert_eq(ca.get(), 10)
    assert_eq(a_runs.val, 1)

    a.set(2)
    assert_eq(q.pending_count(), 1)
    q.flush()
    assert_eq(q.pending_count(), 0)
    assert_eq(ca.get(), 30)
    assert_eq(a_runs.val, 3)

    // 2. QueueScheduler flush callback calls clear() then re-triggers shared upstream
    let q2 = @core.QueueScheduler::new()
    let s = @core.Atom::new(rt, 1)
    let c1_runs = Ref(0)
    let c2_runs = Ref(0)
    let c1 = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q2,
      fn(_ctx) {
        c1_runs.val += 1
        let v = s.get()
        if v == 2 {
          q2.clear()
          s.set(3)
        }
        v
      },
    )
    let c2 = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q2,
      fn(_ctx) {
        c2_runs.val += 1
        s.get() * 10
      },
    )
    assert_eq(c1.get(), 1)
    assert_eq(c2.get(), 10)

    s.set(2)
    q2.flush()
    assert_eq(q2.pending_count(), 0)
    assert_eq(c1.get(), 3)
    assert_eq(c2.get(), 30)
    assert_eq(c2_runs.val, 2)

    // 3. QueueScheduler on_cleanup writes own upstream Atom during flush
    let q3 = @core.QueueScheduler::new()
    let b = @core.Atom::new(rt, 1)
    let cb_runs = Ref(0)
    let cb = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q3,
      fn(ctx) {
        cb_runs.val += 1
        let v = b.get()
        ctx.on_cleanup(fn() { if v == 1 { b.set(3) } })
        v * 10
      },
    )
    assert_eq(cb.get(), 10)
    assert_eq(cb_runs.val, 1)
    b.set(2)
    q3.flush()
    assert_eq(q3.pending_count(), 0)
    assert_eq(cb.get(), 30)
    // No redundant recompute beyond observing the updated value 3
    assert_eq(cb_runs.val, 2)

    // 4. External user-defined Scheduler implementation (RecordingScheduler)
    let ext_sched : RecordingScheduler = { log: [], tasks: [], }
    let e = @core.Atom::new(rt, 1)
    let e_runs = Ref(0)
    let ce = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=ext_sched,
      fn(_ctx) {
        e_runs.val += 1
        let v = e.get()
        if v == 2 {
          e.set(3)
        }
        v * 100
      },
    )
    assert_eq(ce.get(), 100)
    e.set(2)
    assert_eq(ext_sched.tasks.length(), 1)
    // Drain external scheduler queue in FIFO order
    let mut idx = 0
    while idx < ext_sched.tasks.length() {
      let task = ext_sched.tasks[idx]
      idx += 1
      task()
    }
    assert_eq(ce.get(), 300)
    assert_eq(e_runs.val, 3)

    // 5. Control: self-disposal during flush must NOT re-evaluate or propagate
    let q5 = @core.QueueScheduler::new()
    let d = @core.Atom::new(rt, 1)
    let self_ref : Ref[@core.Computed[Int32]?] = Ref(None)
    let d_runs = Ref(0)
    let downstream_runs = Ref(0)
    let cd = @core.Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q5,
      fn(_ctx) {
        d_runs.val += 1
        let v = d.get()
        if v == 2 {
          match self_ref.val {
            Some(sc) => sc.dispose()
            None => ()
          }
          d.set(3)
        }
        v * 10
      },
    )
    self_ref.val = Some(cd)
    let downstream = @core.Computed::new(rt, fn() {
      downstream_runs.val += 1
      cd.get() + 1
    })
    assert_eq(downstream.get(), 11)
    assert_eq(downstream_runs.val, 1)
    d.set(2)
    q5.flush()
    assert_false(cd.is_alive())
    assert_eq(q5.pending_count(), 0)
    assert_eq(d_runs.val, 2)
    assert_eq(downstream_runs.val, 1)
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "OwnerScope dispose never resurrects Computed when cleanups mutate external Atom (DEF-05)" {
  let rt = @core.Runtime::new()
  let ext = @core.Atom::new(rt, 1)

  // 1. Single Computed on_cleanup writes external Atom
  let s1 = rt.create_scope()
  let runs1 = Ref(0)
  let cleanups1 = Ref(0)
  let c1 = s1.with_scope(fn() {
    @core.Computed::new(rt, fn() {
      runs1.val += 1
      let v = ext.get()
      rt.on_cleanup(fn() {
        cleanups1.val += 1
        ext.set(0)
      })
      v + 1
    })
  })
  assert_eq(c1.get(), 2)
  s1.dispose()
  assert_false(c1.is_alive())
  assert_eq(runs1.val, 1)
  assert_eq(cleanups1.val, 1)
  assert_eq(ext.get(), 0)

  // 2. Sibling Computeds + scope.on_cleanup cross-mutating external Atom
  ext.set(10)
  let s2 = rt.create_scope()
  let r_a = Ref(0)
  let cl_a = Ref(0)
  let r_b = Ref(0)
  let cl_b = Ref(0)
  s2.with_scope(fn() {
    s2.on_cleanup(fn() { ext.set(999) })
    ignore(
      @core.Computed::new(rt, fn() {
        r_a.val += 1
        let v = ext.get()
        rt.on_cleanup(fn() {
          cl_a.val += 1
          ext.set(111)
        })
        v * 2
      }),
    )
    ignore(
      @core.Computed::new(rt, fn() {
        r_b.val += 1
        let v = ext.get()
        rt.on_cleanup(fn() {
          cl_b.val += 1
          ext.set(222)
        })
        v * 3
      }),
    )
  })
  s2.dispose()
  assert_eq(r_a.val, 1)
  assert_eq(cl_a.val, 1)
  assert_eq(r_b.val, 1)
  assert_eq(cl_b.val, 1)
  assert_eq(ext.get(), 999)

  // 3. Standalone (unowned) Computed dispose whose on_cleanup writes external Atom
  ext.set(5)
  let r_free = Ref(0)
  let cl_free = Ref(0)
  let c_free = @core.Computed::new(rt, fn() {
    r_free.val += 1
    let v = ext.get()
    rt.on_cleanup(fn() {
      cl_free.val += 1
      ext.set(42)
    })
    v + 10
  })
  assert_eq(c_free.get(), 15)
  c_free.dispose()
  assert_false(c_free.is_alive())
  assert_eq(r_free.val, 1)
  assert_eq(cl_free.val, 1)
  assert_eq(ext.get(), 42)

  // 4. Nested scope outer -> inner + outer recompute cleanup mutating external Atom
  let trigger = @core.Atom::new(rt, 1)
  ext.set(7)
  let s_outer = rt.create_scope()
  let inner_runs = Ref(0)
  let inner_cleanups = Ref(0)
  let sibling_inner_runs = Ref(0)
  s_outer.with_scope(fn() {
    ignore(
      @core.Computed::new(rt, fn() {
        let t = trigger.get()
        let child1 = @core.Computed::new(rt, fn() {
          inner_runs.val += 1
          let v = ext.get()
          rt.on_cleanup(fn() {
            inner_cleanups.val += 1
            ext.set(100 + t)
          })
          v + t
        })
        let child2 = @core.Computed::new(rt, fn() {
          sibling_inner_runs.val += 1
          let v = ext.get()
          rt.on_cleanup(fn() { ext.set(200 + t) })
          v * t
        })
        child1.get() + child2.get()
      }),
    )
  })
  assert_eq(inner_runs.val, 1)
  assert_eq(sibling_inner_runs.val, 1)
  // Recomputing outer disposes old child1 & child2 without resurrecting either
  trigger.set(2)
  assert_eq(inner_runs.val, 2)
  assert_eq(inner_cleanups.val, 1)
  assert_eq(sibling_inner_runs.val, 2)
  // Disposing outer scope disposes current child1 & child2 without resurrecting either
  s_outer.dispose()
  assert_eq(inner_runs.val, 2)
  assert_eq(inner_cleanups.val, 2)
  assert_eq(sibling_inner_runs.val, 2)

  trigger.dispose()
  ext.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic computed on_cleanup calling self.get() aborts on cycle" {
  let rt = @core.Runtime::new()
  let a = @core.Atom::new(rt, 1)
  let c_ref : Ref[@core.Computed[Int32]?] = Ref(None)
  let c = @core.Computed::new(rt, fn() {
    let v = a.get()
    rt.on_cleanup(fn() {
      match c_ref.val {
        Some(comp) => ignore(comp.get())
        None => ()
      }
    })
    v * 10
  })
  c_ref.val = Some(c)
  a.set(2)
}
