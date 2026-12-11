///|
test "Selector::from_option & create_selector: O(1) notifications on 1055-node tree and cleanup on collapse" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let selected = root.with_scope(fn() { @core.Atom::new(rt, (None : Int32?)) })
  let is_selected = root.with_scope(fn() {
    @selection.create_selector(rt, selected)
  })
  let total_nodes : Int32 = 1055
  let mut effect_runs : Int32 = 0
  let states : Array[Bool] = Array::make(total_nodes, false)
  let node_scopes : Array[@core.OwnerScope] = []
  root.with_scope(fn() {
    for i = 0; i < total_nodes; i = i + 1 {
      let sc = rt.create_scope()
      node_scopes.push(sc)
      sc.with_scope(fn() {
        ignore(
          @core.autorun(rt, fn() {
            effect_runs += 1
            states[i] = is_selected(i)
          }),
        )
      })
    }
  })
  assert_eq(effect_runs, total_nodes)

  // Select node 42 -> ONLY 1 node effect runs (NOT 1,055)!
  effect_runs = 0
  selected.set(Some(42))
  assert_eq(effect_runs, 1)
  assert_true(states[42])
  assert_false(states[0])

  // Switch selection 42 -> 900 -> ONLY 2 node effects run!
  effect_runs = 0
  selected.set(Some(900))
  assert_eq(effect_runs, 2)
  assert_false(states[42])
  assert_true(states[900])

  // Same-batch round-trip 900 -> 100 -> 900 -> 0 node effects run!
  effect_runs = 0
  rt.batch(fn() {
    selected.set(Some(100))
    selected.set(Some(900))
  })
  assert_eq(effect_runs, 0)
  assert_true(states[900])

  // Clear selection 900 -> None -> ONLY 1 node effect runs!
  effect_runs = 0
  selected.set(None)
  assert_eq(effect_runs, 1)
  assert_false(states[900])

  // Collapse 500 tree nodes -> per-key signals are disposed immediately!
  let sigs_before = rt.diagnostics().active_custom_signals
  for i = 555; i < total_nodes; i = i + 1 {
    node_scopes[i].dispose()
  }
  let sigs_after = rt.diagnostics().active_custom_signals
  assert_eq(sigs_before - sigs_after, 500)

  // Selecting a collapsed node notifies 0 live effects
  effect_runs = 0
  selected.set(Some(800))
  assert_eq(effect_runs, 0)

  // Selecting a surviving node still works in O(1)
  selected.set(Some(7))
  assert_eq(effect_runs, 1)
  assert_true(states[7])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "Selector ref-counting for shared keys, value selector, fixed/lazy atoms, peek, and QueueScheduler" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 1. Multiple subscribers on same key share one per-key signal with ref-counting
  let tab = root.with_scope(fn() { @core.Atom::new(rt, "home") })
  let sel = root.with_scope(fn() { @selection.Selector::new(rt, tab) })
  // Untracked peek allocates 0 signals
  let base_custom = rt.diagnostics().active_custom_signals
  assert_true(sel.peek("home"))
  assert_false(sel.peek("settings"))
  assert_eq(rt.diagnostics().active_custom_signals, base_custom)

  let mut runs1 : Int32 = 0
  let mut runs2 : Int32 = 0
  let mut runs_other : Int32 = 0
  let s1 = root.with_scope(fn() { rt.create_scope() })
  let s2 = root.with_scope(fn() { rt.create_scope() })
  s1.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        ignore(sel.is_selected("home"))
        runs1 += 1
      }),
    )
  })
  s2.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        ignore(sel.is_selected("home"))
        runs2 += 1
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        ignore(sel.is_selected("other"))
        runs_other += 1
      }),
    )
  })
  // Only 2 per-key signals created ("home" shared by 2 effects + "other")
  assert_eq(rt.diagnostics().active_custom_signals, base_custom + 2)
  runs1 = 0
  runs2 = 0
  runs_other = 0
  tab.set("about")
  assert_eq(runs1, 1)
  assert_eq(runs2, 1)
  assert_eq(runs_other, 0)

  // Dispose s1 -> "home" signal stays alive for s2!
  s1.dispose()
  assert_eq(rt.diagnostics().active_custom_signals, base_custom + 2)
  runs2 = 0
  tab.set("home")
  assert_eq(runs2, 1)

  // Dispose s2 -> both per-key signals disposed!
  s2.dispose()
  assert_eq(rt.diagnostics().active_custom_signals, base_custom)

  // 2. Fixed & Lazy atoms
  let fixed_fn = root.with_scope(fn() {
    @selection.create_selector(rt, @core.Atom::fixed(Some(5)))
  })
  assert_true(fixed_fn(5))
  assert_false(fixed_fn(6))
  let dyn_atom = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let lazy_fn = root.with_scope(fn() {
    @selection.create_value_selector(
      rt,
      @core.Atom::from_lazy(fn() { dyn_atom.get() }),
    )
  })
  let mut lazy_res = false
  root.with_scope(fn() {
    ignore(@core.autorun(rt, fn() { lazy_res = lazy_fn(2) }))
  })
  assert_false(lazy_res)
  dyn_atom.set(2)
  assert_true(lazy_res)

  // 3. QueueScheduler defers notifications and keeps snapshot consistent until flush
  let q = @core.QueueScheduler::new()
  let q_atom = root.with_scope(fn() { @core.Atom::new(rt, (Some(1) : Int32?)) })
  let q_sel = root.with_scope(fn() {
    @selection.Selector::from_option(rt, q_atom, scheduler=q)
  })
  let mut q_runs1 : Int32 = 0
  let mut q_runs2 : Int32 = 0
  let mut val1 = false
  let mut val2 = false
  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        q_runs1 += 1
        val1 = q_sel.is_selected(1)
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        q_runs2 += 1
        val2 = q_sel.is_selected(2)
      }),
    )
  })
  assert_true(val1)
  assert_false(val2)
  q_runs1 = 0
  q_runs2 = 0
  q_atom.set(Some(2))
  // Still sees old snapshot before flush!
  assert_eq(q_runs1, 0)
  assert_eq(q_runs2, 0)
  assert_true(q_sel.peek(1))
  assert_false(q_sel.peek(2))
  q.flush()
  assert_eq(q_runs1, 1)
  assert_eq(q_runs2, 1)
  assert_false(val1)
  assert_true(val2)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "Selector::from_multi & create_multi_selector: O(|Delta|) multi-key updates and batch coalescing" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let set = root.with_scope(fn() { @set.RxSet::new(rt, [1, 3]) })
  let is_sel = root.with_scope(fn() {
    @selection.create_multi_selector(rt, set)
  })
  let counts : Array[Int32] = Array::make(10, 0)
  let vals : Array[Bool] = Array::make(10, false)
  root.with_scope(fn() {
    for i = 0; i < 10; i = i + 1 {
      ignore(
        @core.autorun(rt, fn() {
          counts[i] += 1
          vals[i] = is_sel(i)
        }),
      )
    }
  })
  assert_true(vals[1])
  assert_false(vals[2])
  assert_true(vals[3])
  for i = 0; i < 10; i = i + 1 {
    counts[i] = 0
  }

  // Add 5 -> ONLY key 5 notified
  ignore(set.add(5))
  assert_eq(counts[5], 1)
  assert_true(vals[5])
  for i = 0; i < 10; i = i + 1 {
    if i != 5 {
      assert_eq(counts[i], 0)
    }
  }

  // Same-batch round-trip add(7) + delete(7) + delete(1) -> ONLY key 1 notified!
  counts[5] = 0
  rt.batch(fn() {
    ignore(set.add(7))
    ignore(set.delete(7))
    ignore(set.delete(1))
  })
  assert_eq(counts[7], 0)
  assert_eq(counts[1], 1)
  assert_false(vals[1])

  // Replace [3, 5] -> [5, 8]: ONLY keys 3 and 8 notified (5 unchanged)!
  counts[1] = 0
  set.replace([5, 8])
  assert_eq(counts[3], 1)
  assert_eq(counts[8], 1)
  assert_eq(counts[5], 0)
  assert_false(vals[3])
  assert_true(vals[5])
  assert_true(vals[8])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
