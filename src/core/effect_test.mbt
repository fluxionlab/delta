///|
priv suberror EffectTestErr {
  Boom
}

///|
struct CustomTag {
  version : Int32
  note : String
}

///|
struct ExternalEffectScheduler {
  tasks : Array[() -> Unit]
}

///|
impl @core.Scheduler for ExternalEffectScheduler with fn schedule(self, task) {
  self.tasks.push(task)
}

///|
test "autorun tracks atoms/computeds, prunes stale branches, and runs LIFO cleanups" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let history : Array[Int32] = []
  let cleanups : Array[String] = []

  let mut flag_opt : @core.Atom[Bool]? = None
  let mut a_opt : @core.Atom[Int32]? = None
  let mut b_opt : @core.Atom[Int32]? = None
  let mut h_opt : @core.EffectHandle? = None

  root.with_scope(fn() {
    let flag = @core.Atom::new(rt, true)
    let a = @core.Atom::new(rt, 10)
    let b = @core.Atom::new(rt, 200)
    let doubled_a = @core.Computed::new(rt, fn() { a.get() * 2 })
    flag_opt = Some(flag)
    a_opt = Some(a)
    b_opt = Some(b)

    let h = @core.autorun(rt, fn() {
      let val = if flag.get() { doubled_a.get() } else { b.get() }
      history.push(val)
      rt.on_cleanup(fn() { cleanups.push("c1:" + val.to_string()) })
      rt.on_cleanup(fn() { cleanups.push("c2:" + val.to_string()) })
    })
    h_opt = Some(h)
  })

  let flag = flag_opt.unwrap()
  let a = a_opt.unwrap()
  let b = b_opt.unwrap()
  let h = h_opt.unwrap()

  assert_true(h.is_alive())
  assert_eq(history, [20])
  assert_eq(cleanups, [])
  // Edges: a -> doubled_a, flag -> autorun, doubled_a -> autorun
  assert_eq(rt.diagnostics().active_edges, 3)

  // Updating unused branch `b` triggers 0 runs
  b.set(201)
  assert_eq(history, [20])

  // Updating active branch `a` runs LIFO cleanups then re-runs
  a.set(15)
  assert_eq(history, [20, 30])
  assert_eq(cleanups, ["c2:20", "c1:20"])

  // Switch branch to `b`: stale edge doubled_a -> autorun pruned
  flag.set(false)
  assert_eq(history, [20, 30, 201])
  assert_eq(cleanups, ["c2:20", "c1:20", "c2:30", "c1:30"])
  // Edges: a -> doubled_a, flag -> autorun, b -> autorun
  assert_eq(rt.diagnostics().active_edges, 3)

  // Updating `a` now updates `doubled_a` but triggers 0 autorun re-runs
  a.set(99)
  assert_eq(history, [20, 30, 201])

  // Updating `b` triggers autorun
  b.set(300)
  assert_eq(history, [20, 30, 201, 300])

  // Idempotent manual dispose runs final LIFO cleanups and releases edges
  h.dispose()
  assert_false(h.is_alive())
  assert_eq(cleanups, [
    "c2:20", "c1:20", "c2:30", "c1:30", "c2:201", "c1:201", "c2:300", "c1:300",
  ])
  h.dispose()
  assert_eq(cleanups.length(), 8)
  b.set(400)
  assert_eq(history, [20, 30, 201, 300])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "nested autorun disposes old inner scope first with 0 zombie executions" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let shared = @core.Atom::new(rt, 1)
  let leaf_atom = @core.Atom::new(rt, 10)
  let log : Array[String] = []

  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        let ov = shared.get()
        log.push("outer:" + ov.to_string())
        rt.on_cleanup(fn() { log.push("outer-clean:" + ov.to_string()) })

        ignore(
          @core.autorun(rt, fn() {
            let iv = shared.get()
            let lv = leaf_atom.get()
            log.push(
              "inner:" +
              ov.to_string() +
              ":" +
              iv.to_string() +
              ":" +
              lv.to_string(),
            )
            rt.on_cleanup(fn() {
              log.push("inner-clean:" + ov.to_string() + ":" + lv.to_string())
            })
          }),
        )
      }),
    )
  })

  assert_eq(log, ["outer:1", "inner:1:1:10"])
  log.clear()

  // Updating leaf_atom only re-runs inner autorun
  leaf_atom.set(20)
  assert_eq(log, ["inner-clean:1:10", "inner:1:1:20"])
  log.clear()

  // Updating shared triggers outer first -> disposes old inner (with cleanup)
  // before outer's own cleanup -> creates new inner; 0 zombie inner runs!
  shared.set(2)
  assert_eq(log, [
    "inner-clean:1:20", "outer-clean:1", "outer:2", "inner:2:2:20",
  ])
  log.clear()

  // Same-depth sibling effects run in deterministic creation order
  let trigger = @core.Atom::new(rt, 0)
  let sib_log : Array[String] = []
  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        ignore(trigger.get())
        sib_log.push("first")
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        ignore(trigger.get())
        sib_log.push("second")
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        ignore(trigger.get())
        sib_log.push("third")
      }),
    )
  })
  sib_log.clear()
  trigger.set(1)
  assert_eq(sib_log, ["first", "second", "third"])

  root.dispose()
  shared.dispose()
  leaf_atom.dispose()
  trigger.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "autorun uncontrolled child via pause_collect_child and without_owner" {
  // Aligns with data0 common.spec.ts "autorun with uncontrolled child"
  let rt = @core.Runtime::new()
  let atom1 = @core.Atom::new(rt, 0)
  let outer_atom = @core.Atom::new(rt, 0)
  let history : Array[Int32] = []
  let inner_handles : Array[@core.EffectHandle] = []

  let outer_h = @core.autorun_with_options(rt, fn(ctx) {
    ignore(outer_atom.get())
    ctx.pause_collect_child()
    inner_handles.push(@core.autorun(rt, fn() { history.push(atom1.get()) }))
    ctx.resume_collect_child()
  })

  assert_eq(history, [0])
  // Outer re-runs: previous inner autorun is NOT disposed, now 2 exist
  outer_atom.set(2)
  assert_eq(history, [0, 0])

  atom1.set(1)
  assert_eq(history, [0, 0, 1, 1])

  outer_atom.set(3)
  atom1.set(2)
  assert_eq(history, [0, 0, 1, 1, 1, 2, 2, 2])

  // Also test without_owner detachment inside autorun
  let detached_hits = Ref(0)
  let mut detached_h : @core.EffectHandle? = None
  let outer_h2 = @core.autorun(rt, fn() {
    ignore(outer_atom.get())
    if detached_h is None {
      rt.without_owner(fn() {
        detached_h = Some(
          @core.autorun(rt, fn() {
            ignore(atom1.get())
            detached_hits.val += 1
          }),
        )
      })
    }
  })
  assert_eq(detached_hits.val, 1)
  outer_h2.dispose()
  // Detached child survives outer disposal
  atom1.set(3)
  assert_eq(detached_hits.val, 2)

  // Manual disposal cleans up all uncontrolled children
  for i = 0; i < inner_handles.length(); i = i + 1 {
    inner_handles[i].dispose()
  }
  detached_h.unwrap().dispose()
  outer_h.dispose()
  atom1.set(4)
  assert_eq(history, [0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3])
  assert_eq(detached_hits.val, 2)

  atom1.dispose()
  outer_atom.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "autorun_with_options supports SyncScheduler, QueueScheduler, and external Scheduler" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let a = @core.Atom::new(rt, 1)
  let q = @core.QueueScheduler::new()
  let sync_s = @core.SyncScheduler::new()
  let ext_s : ExternalEffectScheduler = { tasks: [], }

  let q_log : Array[Int32] = []
  let sync_log : Array[Int32] = []
  let ext_log : Array[Int32] = []

  root.with_scope(fn() {
    ignore(
      @core.autorun_with_options(rt, scheduler=q, fn(_ctx) {
        q_log.push(a.get())
      }),
    )
    ignore(
      @core.autorun_with_options(rt, scheduler=sync_s, fn(_ctx) {
        sync_log.push(a.get())
      }),
    )
    ignore(
      @core.autorun_with_options(rt, scheduler=ext_s, fn(_ctx) {
        ext_log.push(a.get())
      }),
    )
  })

  // Initial runs are immediate
  assert_eq(q_log, [1])
  assert_eq(sync_log, [1])
  assert_eq(ext_log, [1])

  // Multiple writes coalesce in QueueScheduler & external scheduler
  a.set(2)
  a.set(3)
  assert_eq(sync_log, [1, 2, 3])
  assert_eq(q_log, [1])
  assert_eq(q.pending_count(), 1)
  assert_eq(ext_log, [1])
  assert_eq(ext_s.tasks.length(), 1)

  // Flush QueueScheduler -> runs once with latest value 3
  q.flush()
  assert_eq(q_log, [1, 3])
  assert_eq(q.pending_count(), 0)

  // Clear QueueScheduler after dirtying, then write again -> cleanly re-enqueues
  a.set(4)
  assert_eq(q.pending_count(), 1)
  q.clear()
  assert_eq(q.pending_count(), 0)
  a.set(5)
  assert_eq(q.pending_count(), 1)
  q.flush()
  assert_eq(q_log, [1, 3, 5])

  // Drain external scheduler manually
  for i = 0; i < ext_s.tasks.length(); i = i + 1 {
    ext_s.tasks[i]()
  }
  ext_s.tasks.clear()
  assert_eq(ext_log, [1, 5])

  root.dispose()
  a.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "once synchronously self-disposes on true and supports early manual dispose" {
  let rt = @core.Runtime::new()
  let a = @core.Atom::new(rt, 0)

  // 1. Returns true after several updates (aligns with data0 common.spec.ts)
  let seen : Array[Int32] = []
  let cleanups = Ref(0)
  let h1 = @core.once(rt, fn() {
    let v = a.get()
    seen.push(v)
    rt.on_cleanup(fn() { cleanups.val += 1 })
    v > 5
  })
  assert_true(h1.is_alive())
  assert_eq(seen, [0])
  assert_eq(rt.diagnostics().active_effects, 1)
  assert_eq(rt.diagnostics().active_edges, 1)

  a.set(1)
  a.set(2)
  assert_true(h1.is_alive())
  assert_eq(seen, [0, 1, 2])
  assert_eq(cleanups.val, 2)

  // Reaching > 5 returns true -> synchronously disposes & frees all deps
  a.set(6)
  assert_false(h1.is_alive())
  assert_eq(seen, [0, 1, 2, 6])
  assert_eq(cleanups.val, 4)
  assert_eq(rt.diagnostics().active_effects, 0)
  assert_eq(rt.diagnostics().active_edges, 0)

  // Further updates trigger 0 runs
  a.set(7)
  assert_eq(seen, [0, 1, 2, 6])
  // Idempotent dispose on already self-disposed handle
  h1.dispose()

  // 2. Returns true immediately on initial run -> 0 retained effects/edges/scopes
  let immediate_cleanups = Ref(0)
  let h2 = @core.once(rt, fn() {
    let v = a.get()
    rt.on_cleanup(fn() { immediate_cleanups.val += 1 })
    v == 7
  })
  assert_false(h2.is_alive())
  assert_eq(immediate_cleanups.val, 1)
  assert_eq(rt.diagnostics().active_effects, 0)
  assert_eq(rt.diagnostics().active_edges, 0)
  assert_eq(rt.diagnostics().active_scopes, 0)

  // 3. Manual early dispose before condition becomes true
  let early_runs = Ref(0)
  let h3 = @core.once(rt, fn() {
    early_runs.val += 1
    a.get() > 100
  })
  assert_true(h3.is_alive())
  assert_eq(early_runs.val, 1)
  h3.dispose()
  assert_false(h3.is_alive())
  a.set(200)
  assert_eq(early_runs.val, 1)

  // 4. once_with_options with QueueScheduler
  let q = @core.QueueScheduler::new()
  let q_seen : Array[Int32] = []
  let h4 = @core.once_with_options(rt, scheduler=q, fn(_ctx) {
    let v = a.get()
    q_seen.push(v)
    v >= 300
  })
  assert_true(h4.is_alive())
  assert_eq(q_seen, [200])
  a.set(300)
  assert_true(h4.is_alive())
  assert_eq(q_seen, [200])
  q.flush()
  assert_false(h4.is_alive())
  assert_eq(q_seen, [200, 300])
  a.set(400)
  q.flush()
  assert_eq(q_seen, [200, 300])

  a.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "on_change notifies (old, new), coalesces batches, short-circuits write-back, and handles fixed/lazy" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let a = @core.Atom::new(rt, 0)
  let events : Array[(Int32, Int32)] = []

  let mut h_opt : @core.EffectHandle? = None
  root.with_scope(fn() {
    h_opt = Some(
      @core.on_change(rt, a, fn(old_v, new_v) { events.push((old_v, new_v)) }),
    )
  })
  let h = h_opt.unwrap()
  assert_true(h.is_alive())
  // No initial callback on creation
  assert_eq(events, [])

  // Regular updates
  a.set(1)
  a.set(2)
  assert_eq(events, [(0, 1), (1, 2)])

  // Equality short-circuit
  a.set(2)
  assert_eq(events, [(0, 1), (1, 2)])

  // Batch coalescing: compares pre-batch snapshot (2) vs final value (5)
  @core.batch(rt, fn() {
    a.set(3)
    a.set(4)
    a.set(5)
  })
  assert_eq(events, [(0, 1), (1, 2), (2, 5)])

  // Batch write-back to original snapshot (5 -> 10 -> 20 -> 5): 0 triggers (N-03)
  @core.batch(rt, fn() {
    a.set(10)
    a.set(20)
    a.set(5)
  })
  assert_eq(events, [(0, 1), (1, 2), (2, 5)])

  // Custom equality predicate on non-Eq struct works without Eq bound
  let tag_atom = @core.Atom::new_with_eq(rt, { version: 1, note: "a", }, fn(
    x : CustomTag,
    y : CustomTag,
  ) {
    x.version == y.version
  })
  let tag_events : Array[(Int32, String, Int32, String)] = []
  let tag_h = @core.on_change(rt, tag_atom, fn(old_t, new_t) {
    tag_events.push((old_t.version, old_t.note, new_t.version, new_t.note))
  })
  // Same version -> short-circuited
  tag_atom.set({ version: 1, note: "b", })
  assert_eq(tag_events, [])
  // Write-back to same version in batch -> 0 triggers
  @core.batch(rt, fn() {
    tag_atom.set({ version: 2, note: "c", })
    tag_atom.set({ version: 1, note: "d", })
  })
  assert_eq(tag_events, [])
  tag_atom.set({ version: 3, note: "e", })
  assert_eq(tag_events, [(1, "a", 3, "e")])
  tag_h.dispose()
  tag_atom.dispose()

  // Re-entrant write inside on_change handler sees updated prev snapshot
  let chain = @core.Atom::new(rt, 0)
  let chain_log : Array[(Int32, Int32)] = []
  let chain_h = @core.on_change(rt, chain, fn(old_v, new_v) {
    chain_log.push((old_v, new_v))
    if new_v == 1 {
      chain.set(2)
    }
  })
  chain.set(1)
  assert_eq(chain_log, [(0, 1), (1, 2)])
  chain_h.dispose()
  chain.dispose()

  // Scope disposal stops on_change cleanly
  root.dispose()
  assert_false(h.is_alive())
  a.set(99)
  assert_eq(events, [(0, 1), (1, 2), (2, 5)])

  // Fixed, from_lazy, and disposed Atom boundaries allocate no Arena slots
  let fixed_h = @core.on_change(rt, @core.Atom::fixed(10), fn(_, _) { () })
  let lazy_h = @core.on_change(rt, @core.Atom::from_lazy(fn() { 42 }), fn(
    _,
    _,
  ) {
    ()
  })
  a.dispose()
  let dead_h = @core.on_change(rt, a, fn(_, _) { () })
  assert_false(fixed_h.is_alive())
  assert_false(lazy_h.is_alive())
  assert_false(dead_h.is_alive())
  fixed_h.dispose()
  lazy_h.dispose()
  dead_h.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "untrack supports nesting, inner tracking, and error recovery" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let a = @core.Atom::new(rt, 1)
  let b = @core.Atom::new(rt, 10)
  let c = @core.Atom::new(rt, 100)
  let d = @core.Atom::new(rt, 1000)

  let outer_runs = Ref(0)
  let inner_comp_runs = Ref(0)
  let inner_eff_runs = Ref(0)
  let tracking_trace : Array[String] = []
  let mut inner_comp_opt : @core.Computed[Int32]? = None

  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        outer_runs.val += 1
        tracking_trace.push("outer_start:" + rt.is_tracking().to_string())
        let _ = a.get()

        // Nested untrack pauses outer tracking and restores cleanly on exit
        let sum = @core.untrack(rt, fn() {
          tracking_trace.push("untrack1:" + rt.is_tracking().to_string())
          let bv = b.get()
          let nested_v = @core.untrack(rt, fn() {
            tracking_trace.push("untrack2:" + rt.is_tracking().to_string())
            // Error inside untrack still restores tracking stack via defer
            let caught = try {
              let _ : Int32 = @core.untrack(rt, fn() raise EffectTestErr {
                ignore(b.get())
                raise EffectTestErr::Boom
              })
              false
            } catch {
              EffectTestErr::Boom => true
            }
            tracking_trace.push("caught:" + caught.to_string())
            tracking_trace.push("after_err:" + rt.is_tracking().to_string())
            bv + 1
          })
          tracking_trace.push("after_untrack2:" + rt.is_tracking().to_string())

          // Computed & autorun created INSIDE untrack still track their own deps!
          if inner_comp_opt is None {
            rt.without_owner(fn() {
              inner_comp_opt = Some(
                @core.Computed::new(rt, fn() {
                  inner_comp_runs.val += 1
                  tracking_trace.push(
                    "inner_comp:" + rt.is_tracking().to_string(),
                  )
                  c.get() * 2
                }),
              )
            })
          }
          ignore(
            @core.autorun(rt, fn() {
              inner_eff_runs.val += 1
              tracking_trace.push("inner_eff:" + rt.is_tracking().to_string())
              ignore(d.get())
            }),
          )
          tracking_trace.push("after_inner:" + rt.is_tracking().to_string())
          nested_v
        })
        tracking_trace.push("outer_end:" + rt.is_tracking().to_string())
        ignore(sum)
      }),
    )
  })

  assert_eq(tracking_trace, [
    "outer_start:true", "untrack1:false", "untrack2:false", "caught:true", "after_err:false",
    "after_untrack2:false", "inner_comp:true", "inner_eff:true", "after_inner:false",
    "outer_end:true",
  ])

  assert_eq(outer_runs.val, 1)
  assert_eq(inner_comp_runs.val, 1)
  assert_eq(inner_eff_runs.val, 1)

  // b was read only inside untrack -> 0 outer runs
  b.set(20)
  assert_eq(outer_runs.val, 1)

  // c is tracked by inner Computed created inside untrack -> recomputes
  c.set(200)
  assert_eq(inner_comp_opt.unwrap().peek(), 400)
  assert_eq(inner_comp_runs.val, 2)
  assert_eq(outer_runs.val, 1)

  // d is tracked by inner autorun created inside untrack -> re-runs
  d.set(2000)
  assert_eq(inner_eff_runs.val, 2)
  assert_eq(outer_runs.val, 1)

  // a was tracked by outer autorun -> re-runs outer (and recreates inner autorun)
  a.set(2)
  assert_eq(outer_runs.val, 2)
  assert_eq(inner_eff_runs.val, 3)

  inner_comp_opt.unwrap().dispose()
  root.dispose()
  a.dispose()
  b.dispose()
  c.dispose()
  d.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "batch coalesces nested updates, stays error-safe, and avoids spurious double-runs" {
  let rt = @core.Runtime::new()
  let num1 = @core.Atom::new(rt, 1)
  let num2 = @core.Atom::new(rt, 2)
  let computed_runs = Ref(0)
  let eff_log : Array[Int32] = []

  let sum = @core.Computed::new(rt, fn() {
    computed_runs.val += 1
    num1.get() + num2.get()
  })
  let eff_h = @core.autorun(rt, fn() { eff_log.push(sum.get()) })

  assert_eq(sum.get(), 3)
  assert_eq(computed_runs.val, 1)
  assert_eq(eff_log, [3])
  assert_false(rt.in_batch())

  // 1. Single & nested batch flush only at outermost boundary (data0 computed.spec.ts)
  let ret = @core.batch(rt, () => {
    assert_true(rt.in_batch())
    num1.set(2)
    @core.batch(rt, () => {
      assert_true(rt.in_batch())
      num2.set(3)
    })
    assert_true(rt.in_batch())
    // Still buffered until outer batch exits
    assert_eq(sum.peek(), 3)
    assert_eq(computed_runs.val, 1)
    assert_eq(eff_log, [3])
    42
  })
  assert_eq(ret, 42)
  assert_false(rt.in_batch())
  assert_eq(sum.get(), 5)
  assert_eq(computed_runs.val, 2)
  assert_eq(eff_log, [3, 5])

  // 2. Empty / no-op batch triggers 0 recomputations
  @core.batch(rt, fn() {
    num1.set(2)
    num2.set(3)
  })
  assert_eq(computed_runs.val, 2)
  assert_eq(eff_log, [3, 5])

  // 3. Error thrown inside batch still restores in_batch() == false and flushes
  let caught_outer = try {
    let _ : Unit = @core.batch(rt, fn() raise EffectTestErr {
      num1.set(10)
      raise EffectTestErr::Boom
    })
    false
  } catch {
    EffectTestErr::Boom => true
  }
  assert_true(caught_outer)
  assert_false(rt.in_batch())
  assert_eq(sum.get(), 13)
  assert_eq(computed_runs.val, 3)
  assert_eq(eff_log, [3, 5, 13])

  // 4. Error thrown inside inner batch and caught in outer batch does NOT flush early
  @core.batch(rt, () => {
    num1.set(20)
    let caught_inner = try {
      let _ : Unit = @core.batch(rt, fn() raise EffectTestErr {
        num2.set(30)
        raise EffectTestErr::Boom
      })
      false
    } catch {
      EffectTestErr::Boom => true
    }
    assert_true(caught_inner)
    assert_true(rt.in_batch())
    assert_eq(computed_runs.val, 3)
  })
  assert_false(rt.in_batch())
  assert_eq(sum.get(), 50)
  assert_eq(computed_runs.val, 4)
  assert_eq(eff_log, [3, 5, 13, 50])

  // 5. Creating a new autorun inside batch after an earlier write does not
  //    spuriously double-run on batch exit; a subsequent write DOES trigger it.
  let late_log1 : Array[Int32] = []
  let late_log2 : Array[Int32] = []
  let mut late_h1 : @core.EffectHandle? = None
  let mut late_h2 : @core.EffectHandle? = None
  @core.batch(rt, fn() {
    num1.set(25)
    late_h1 = Some(@core.autorun(rt, fn() { late_log1.push(num1.get()) }))
    num2.set(35)
    late_h2 = Some(@core.autorun(rt, fn() { late_log2.push(num2.get()) }))
    num2.set(40)
  })
  // late_h1 saw 25 on creation and num1 did not change afterward -> 1 run
  assert_eq(late_log1, [25])
  // late_h2 saw 35 on creation, then num2 changed to 40 -> 2 runs
  assert_eq(late_log2, [35, 40])

  late_h1.unwrap().dispose()
  late_h2.unwrap().dispose()
  eff_h.dispose()
  sum.dispose()
  num1.dispose()
  num2.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "Q-02 manual effect public hooks integrate with custom signals, computeds, and OwnerScope" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let custom_hits = Ref(0)
  let comp_hits = Ref(0)

  let mut custom_sig_opt : @core.SignalId? = None
  let mut src_opt : @core.Atom[Int32]? = None
  let mut manual_eff_opt : @core.EffectId? = None

  root.with_scope(fn() {
    let custom_sig = rt.create_custom_signal()
    let src = @core.Atom::new(rt, 1)
    let parity = @core.Computed::new(rt, fn() { src.get() % 2 })
    custom_sig_opt = Some(custom_sig)
    src_opt = Some(src)

    let eff_custom = rt.create_manual_effect(fn() { custom_hits.val += 1 })
    rt.manual_track(eff_custom, custom_sig)
    manual_eff_opt = Some(eff_custom)

    let eff_comp = rt.create_manual_effect(fn() { comp_hits.val += 1 })
    rt.manual_track(eff_comp, parity.id())
  })

  let custom_sig = custom_sig_opt.unwrap()
  let src = src_opt.unwrap()
  let manual_eff = manual_eff_opt.unwrap()

  assert_eq(rt.diagnostics().active_effects, 2)
  assert_eq(rt.diagnostics().active_edges, 3)

  rt.notify_signal(custom_sig)
  assert_eq(custom_hits.val, 1)

  // Early cutoff on parity (1 -> 3): manual effect does NOT fire
  src.set(3)
  assert_eq(comp_hits.val, 0)
  // Parity changes (3 -> 4): manual effect fires once
  src.set(4)
  assert_eq(comp_hits.val, 1)

  // clear_effect_deps unsubscribes without disposing effect
  rt.clear_effect_deps(manual_eff)
  assert_true(rt.is_effect_alive(manual_eff))
  rt.notify_signal(custom_sig)
  assert_eq(custom_hits.val, 1)

  // Re-track then dispose_effect
  rt.manual_track(manual_eff, custom_sig)
  rt.notify_signal(custom_sig)
  assert_eq(custom_hits.val, 2)
  rt.dispose_effect(manual_eff)
  assert_false(rt.is_effect_alive(manual_eff))
  rt.notify_signal(custom_sig)
  assert_eq(custom_hits.val, 2)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "cross-context isolation across flush, nested error batch, dispose, and schedulers" {
  let rt = @core.Runtime::new()
  let a = @core.Atom::new(rt, 1)
  let b = @core.Atom::new(rt, 10)
  let c = @core.Atom::new(rt, 100)
  let d = @core.Atom::new(rt, 1000)
  let q = @core.QueueScheduler::new()
  let ext_s : ExternalEffectScheduler = { tasks: [], }

  let dedicated_scope = rt.create_scope()
  let disposable_scope = rt.create_scope()
  let leaked_cleanup_ran = Ref(false)
  let explicit_scoped_atom : Ref[@core.Atom[Int32]?] = Ref(None)
  let detached_atoms : Array[@core.Atom[Int32]] = []

  // Downstream on_change(b) reads unrelated `c`, creates a detached atom,
  // tries rt.on_cleanup (must NOT attach to caller), AND explicitly binds
  // dedicated_scope.with_scope (which MUST still attach to dedicated_scope).
  let oc_h = @core.on_change(rt, b, fn(_old, _new) {
    ignore(c.get())
    detached_atoms.push(@core.Atom::new(rt, 1))
    rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
    if explicit_scoped_atom.val is None {
      dedicated_scope.with_scope(fn() {
        explicit_scoped_atom.val = Some(@core.Atom::new(rt, 2))
      })
    }
  })

  // Disposable scope whose cleanup reads `d` and tries rt.on_cleanup
  disposable_scope.on_cleanup(fn() {
    ignore(d.get())
    detached_atoms.push(@core.Atom::new(rt, 3))
    rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
  })

  // Scheduled manual effects on QueueScheduler and external Scheduler
  let q_eff = rt.create_manual_effect(scheduler=q, fn() {
    ignore(c.get())
    detached_atoms.push(@core.Atom::new(rt, 4))
    rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
  })
  rt.manual_track(q_eff, b.id().unwrap())

  let ext_eff = rt.create_manual_effect(scheduler=ext_s, fn() {
    ignore(d.get())
    detached_atoms.push(@core.Atom::new(rt, 5))
    rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
  })
  rt.manual_track(ext_eff, b.id().unwrap())

  // Combined caller: active OwnerScope + autorun tracking frame + nested error
  // batch flushing `b` + q.flush() + external scheduler flush + dispose()
  let caller_scope = rt.create_scope()
  let caller_runs = Ref(0)
  let state_trace : Array[Bool] = []
  caller_scope.with_scope(fn() {
    ignore(
      @core.autorun_with_options(rt, fn(ctx) {
        caller_runs.val += 1
        ignore(a.get())
        if caller_runs.val == 1 {
          // Nested batch that throws still flushes `b` cleanly & isolated
          let caught = try {
            let _ : Unit = @core.batch(rt, fn() raise EffectTestErr {
              @core.batch(rt, fn() { b.set(20) })
              raise EffectTestErr::Boom
            })
            false
          } catch {
            EffectTestErr::Boom => true
          }
          state_trace.push(caught)
          state_trace.push(!rt.in_batch())
          state_trace.push(rt.is_tracking())
          state_trace.push(rt.current_scope() == Some(ctx.scope_id()))

          // Flush QueueScheduler and external Scheduler inside active tracking frame
          q.flush()
          for i = 0; i < ext_s.tasks.length(); i = i + 1 {
            ext_s.tasks[i]()
          }
          ext_s.tasks.clear()
          state_trace.push(rt.is_tracking())
          state_trace.push(rt.current_scope() == Some(ctx.scope_id()))

          // Dispose unrelated scope inside active tracking frame
          disposable_scope.dispose()
          state_trace.push(rt.is_tracking())
          state_trace.push(rt.current_scope() == Some(ctx.scope_id()))
        }
      }),
    )
  })

  assert_eq(caller_runs.val, 1)
  assert_eq(state_trace, [true, true, true, true, true, true, true, true])
  assert_false(rt.is_tracking())
  assert_false(rt.in_batch())
  assert_eq(rt.current_scope(), None)

  // Unrelated c and d MUST NOT have leaked as ghost deps on caller autorun
  c.set(101)
  d.set(1001)
  assert_eq(caller_runs.val, 1)

  // Updating `a` still properly triggers caller autorun
  a.set(2)
  assert_eq(caller_runs.val, 2)

  // Disposing caller_scope must NOT kill detached atoms or explicit_scoped_atom
  // and must NOT fire leaked cleanups
  caller_scope.dispose()
  assert_false(leaked_cleanup_ran.val)
  assert_true(explicit_scoped_atom.val.unwrap().is_alive())
  for i = 0; i < detached_atoms.length(); i = i + 1 {
    assert_true(detached_atoms[i].is_alive())
    detached_atoms[i].dispose()
  }

  // Disposing dedicated_scope DOES dispose explicit_scoped_atom
  dedicated_scope.dispose()
  assert_false(explicit_scoped_atom.val.unwrap().is_alive())

  oc_h.dispose()
  rt.dispose_effect(q_eff)
  rt.dispose_effect(ext_eff)
  a.dispose()
  b.dispose()
  c.dispose()
  d.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "QueueScheduler::flush re-entrant call and clear() generation skip" {
  let rt = @core.Runtime::new()
  let a = @core.Atom::new(rt, 1)
  let b = @core.Atom::new(rt, 10)
  let q = @core.QueueScheduler::new()
  let log : Array[String] = []
  let active_depth = Ref(0)
  let max_depth = Ref(0)

  // Re-entrant flush from autorun body + clear() skipping stale sibling task
  let h1 = @core.autorun_with_options(rt, scheduler=q, fn(_ctx) {
    active_depth.val += 1
    if active_depth.val > max_depth.val {
      max_depth.val = active_depth.val
    }
    defer {
      active_depth.val -= 1
    }
    let v = a.get()
    log.push("h1:\{v}")
    if v == 2 {
      q.clear()
      a.set(3)
      q.flush()
    }
  })
  let h2 = @core.autorun_with_options(rt, scheduler=q, fn(_ctx) {
    let v = b.get()
    log.push("h2:\{v}")
  })
  assert_eq(log, ["h1:1", "h2:10"])

  // Batch dirties both h1 and h2; h1 runs first, clears h2's queued task from
  // the old generation, mutates `a` to 3, and calls re-entrant q.flush().
  @core.batch(rt, fn() {
    a.set(2)
    b.set(20)
  })
  q.flush()
  // Re-entrant q.flush() must not nest h1 execution; h2 from cleared generation
  // was skipped, while newly enqueued h1:3 ran sequentially afterward.
  assert_eq(max_depth.val, 1)
  assert_eq(log, ["h1:1", "h2:10", "h1:2", "h1:3"])

  // Subsequent mutation to b re-enqueues h2 cleanly under the new epoch
  b.set(30)
  q.flush()
  assert_eq(log, ["h1:1", "h2:10", "h1:2", "h1:3", "h2:30"])

  // Cross-node re-entrant q.flush() must also be a no-op so h2 never nests inside h1
  let cross_log : Array[String] = []
  let c1 = @core.Atom::new(rt, 1)
  let c2 = @core.Atom::new(rt, 10)
  let h3 = @core.autorun_with_options(rt, scheduler=q, fn(_ctx) {
    let v = c1.get()
    if v == 2 {
      cross_log.push("h3:start")
      c2.set(20)
      q.flush()
      cross_log.push("h3:end")
    }
  })
  let h4 = @core.autorun_with_options(rt, scheduler=q, fn(_ctx) {
    let v = c2.get()
    if v == 20 {
      cross_log.push("h4:20")
    }
  })
  c1.set(2)
  q.flush()
  assert_eq(cross_log, ["h3:start", "h3:end", "h4:20"])

  h3.dispose()
  h4.dispose()
  c1.dispose()
  c2.dispose()
  h1.dispose()
  h2.dispose()
  a.dispose()
  b.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "create_manual_effect_for_signal binds atom/computed/custom, supports scheduler & stale ids" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()
  let log : Array[String] = []

  // Stale / disposed signal: creates live manual effect with 0 edges
  let dead_atom = @core.Atom::new(rt, 0)
  let dead_sig = dead_atom.id().unwrap()
  dead_atom.dispose()
  let stale_eff = rt.create_manual_effect_for_signal(dead_sig, fn() {
    log.push("stale")
  })
  assert_true(rt.is_effect_alive(stale_eff))
  assert_eq(rt.diagnostics().active_edges, 0)
  rt.dispose_effect(stale_eff)

  let mut a_opt : @core.Atom[Int32]? = None
  let mut csig_opt : @core.SignalId? = None
  root.with_scope(fn() {
    let a = @core.Atom::new(rt, 1)
    let csig = rt.create_custom_signal()
    let comp = @core.Computed::new(rt, fn() { a.get() * 10 })
    a_opt = Some(a)
    csig_opt = Some(csig)

    ignore(
      rt.create_manual_effect_for_signal(a.id().unwrap(), fn() {
        log.push("atom:" + a.peek().to_string())
      }),
    )
    ignore(
      rt.create_manual_effect_for_signal(comp.id(), fn() {
        log.push("comp:" + comp.peek().to_string())
      }),
    )
    ignore(
      rt.create_manual_effect_for_signal(scheduler=q, csig, fn() {
        log.push("custom-q")
      }),
    )
  })

  let a = a_opt.unwrap()
  let csig = csig_opt.unwrap()
  // Edges: a->comp, a->atom_eff, comp->comp_eff, csig->custom_eff = 4
  assert_eq(rt.diagnostics().active_edges, 4)

  a.set(2)
  assert_eq(log, ["atom:2", "comp:20"])

  rt.notify_signal(csig)
  assert_eq(q.pending_count(), 1)
  assert_eq(log, ["atom:2", "comp:20"])
  q.flush()
  assert_eq(log, ["atom:2", "comp:20", "custom-q"])

  // Disposing root scope disposes all owned fused manual effects and signals cleanly
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "enter_lazy_scope and attach_probed_autorun_plain handle dedup, LIFO cleanups, and QueueScheduler" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()
  let a = @core.Atom::new(rt, 1)
  let b = @core.Atom::new(rt, 10)
  let events : Array[String] = []

  // 1. enter_lazy_scope with cleanup materializes a detached scope whose ownership
  //    transfers into attach_probed_autorun_plain and runs LIFO on rerun
  let deps : Array[@core.SignalId] = []
  rt.enter_lazy_scope()
  rt.enter_dep_probe(deps)
  let v0 = a.get() + a.get() + b.get()
  rt.on_cleanup(fn() { events.push("init-c1") })
  rt.on_cleanup(fn() { events.push("init-c2") })
  rt.exit_dep_probe()
  let init_scope = rt.exit_lazy_scope()
  assert_eq(v0, 12)
  assert_eq(deps.length(), 2)
  assert_true(init_scope is Some(_))

  // Also test duplicate & stale signal ids in initial_deps
  let dead = @core.Atom::new(rt, 0)
  let dead_id = dead.id().unwrap()
  dead.dispose()
  let noisy_deps = [a.id().unwrap(), dead_id, a.id().unwrap(), b.id().unwrap()]

  let h = root.with_scope(fn() {
    rt.attach_probed_autorun_plain(
      scheduler=q,
      initial_eval_scope?=init_scope,
      noisy_deps,
      fn() {
        let av = a.get()
        events.push("rerun:" + av.to_string())
        if av == 2 {
          rt.on_cleanup(fn() { events.push("run2-c1") })
          rt.on_cleanup(fn() { events.push("run2-c2") })
        }
      },
    )
  })
  // Duplicate `a` and dead signal were deduplicated/ignored -> exactly 2 edges
  assert_eq(rt.diagnostics().active_edges, 2)

  // Trigger scheduled rerun -> runs init cleanups LIFO, prunes `b`, registers run2 cleanups
  a.set(2)
  assert_eq(events, [])
  q.flush()
  assert_eq(events, ["init-c2", "init-c1", "rerun:2"])
  assert_eq(rt.diagnostics().active_edges, 1)

  // `b` was pruned
  b.set(99)
  q.flush()
  assert_eq(events, ["init-c2", "init-c1", "rerun:2"])

  // Second rerun -> runs run2 cleanups LIFO, registers zero cleanups (stays zero-scope)
  a.set(3)
  q.flush()
  assert_eq(events, [
    "init-c2", "init-c1", "rerun:2", "run2-c2", "run2-c1", "rerun:3",
  ])
  assert_true(h.is_alive())

  root.dispose()
  assert_false(h.is_alive())
  a.dispose()
  b.dispose()
  assert_true(rt.diagnostics().is_clean())
}
