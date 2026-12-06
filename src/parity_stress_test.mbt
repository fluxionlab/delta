///|
priv struct PipelineTask {
  id : Int32
  group : String
  score : Int32
}

///|
#derive(Eq, Hash, Debug)
priv struct MappedTask {
  id : Int32
  group : String
  weighted : Int32
}

///|
priv struct Lcg {
  mut state : UInt64
}

///|
fn Lcg::new(seed : UInt64) -> Lcg {
  { state: seed, }
}

///|
fn Lcg::next_u32(self : Lcg) -> UInt32 {
  self.state = self.state * 6364136223846793005UL + 1442695040888963407UL
  (self.state >> 32).to_uint()
}

///|
fn Lcg::next_bound(self : Lcg, bound : Int32) -> Int32 {
  if bound <= 0 {
    return 0
  }
  (self.next_u32() % bound.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn assert_diagnostics_strictly_zero(
  rt : @delta.Runtime,
  clock : @delta.VirtualClock,
) -> Unit raise {
  let diag = rt.diagnostics()
  assert_eq(diag.active_scopes, 0)
  assert_eq(diag.active_atoms, 0)
  assert_eq(diag.active_computeds, 0)
  assert_eq(diag.active_effects, 0)
  assert_eq(diag.active_custom_signals, 0)
  assert_eq(diag.active_edges, 0)
  assert_true(diag.is_clean())
  assert_eq(clock.pending_count(), 0)
}

// =============================================================================
// Part 1: Synchronous Parity Regression Suite
//   Audited 1:1 against /Users/camus/Work/axii/data0/__tests__/miscellaneous.spec.ts
//   and /Users/camus/Work/axii/data0/__tests__/coverage.spec.ts (see parity_audit.md).
// =============================================================================

///|
test "parity(miscellaneous.spec.ts): rx_list_computed -> filter -> map, sort_self -> map, and map -> sort_self -> splice" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  scope.with_scope(() => {
    // M-01: chained computed, filter, map, then re-compute, then filter, map
    let data = @delta.atom(rt, [1, 2, 3, 4])
    let list = @delta.rx_list_computed(rt, () => data.get())
    let even = @delta.filter(list, x => x % 2 == 0)
    let doubled = @delta.map(even, x => x * 2)
    assert_eq(even.to_array(), [2, 4])
    assert_eq(doubled.to_array(), [4, 8])

    data.set([1, 2, 3, 4, 5, 6])
    assert_eq(even.to_array(), [2, 4, 6])
    assert_eq(doubled.to_array(), [4, 8, 12])

    // Derived sorted equivalent for read-only rx_list_computed
    let derived_sorted = @delta.chain(
        @delta.rx_list_computed(rt, () => [3, 1, 2, 4, 5]),
      )
      .to_sorted((a, b) => a - b)
      .map(x => x * 2)
      .list()
    assert_eq(derived_sorted.to_array(), [2, 4, 6, 8, 10])

    // M-02: mutable RxList sort_self triggers mapped list reorder with 0 extra mapper calls
    let mut map2_calls = 0
    let list2 = @delta.rx_list(rt, [3, 1, 2, 4, 5])
    let doubled2 = @delta.map(list2, x => {
      map2_calls += 1
      x * 2
    })
    assert_eq(map2_calls, 5)
    list2.sort_self((a, b) => a - b)
    assert_eq(list2.to_array(), [1, 2, 3, 4, 5])
    assert_eq(doubled2.to_array(), [2, 4, 6, 8, 10])
    assert_eq(map2_calls, 5)

    // M-03: RxList#map, then #sort_self(), then #splice()
    let mut map3_calls = 0
    let list3 = @delta.rx_list(rt, [3, 1, 5, 2, 4])
    let doubled3 = @delta.map(list3, v => {
      map3_calls += 1
      v * 2
    })
    assert_eq(map3_calls, 5)
    list3.sort_self((a, b) => a - b)
    ignore(list3.splice(0, 1))
    assert_eq(list3.to_array(), [2, 3, 4, 5])
    assert_eq(doubled3.to_array(), [4, 6, 8, 10])
    assert_eq(map3_calls, 5)
  })

  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic parity(miscellaneous.spec.ts): rx_list_computed is read-only and rejects sort_self" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  let list = scope.with_scope(() => {
    @delta.rx_list_computed(rt, () => [3, 1, 2, 4, 5])
  })
  list.sort_self((a, b) => a - b)
}

///|
test "parity(coverage.spec.ts): Atom fixed/lazy, Computed peek/raw/try_get cycle/force_recompute, manual track, and Diagnostics" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  scope.with_scope(() => {
    // C-05: Atom fixed & lazy
    let fx = @delta.fixed_atom(1)
    assert_eq(fx.get(), 1)
    fx.set(2)
    assert_eq(fx.get(), 1)
    assert_eq(fx.raw(), 1)

    let mut lazy_runs = 0
    let lz = @delta.lazy_atom(() => {
      lazy_runs += 1
      lazy_runs
    })
    assert_eq(lz.get(), 1)
    assert_eq(lz.get(), 2)
    assert_eq(lz.peek(), 3)

    // C-16: Computed basic, force_recompute, QueueScheduler coalescing, PatchableComputed
    let src = @delta.atom(rt, 1)
    let mut comp_runs = 0
    let comp = @delta.computed(rt, () => {
      comp_runs += 1
      src.get() + 1
    })
    assert_eq(comp.get(), 2)
    assert_eq(comp.raw(), 2)
    assert_eq(comp_runs, 1)

    src.set(2)
    assert_eq(comp.get(), 3)
    assert_eq(comp_runs, 2)

    let sched = @delta.QueueScheduler::new()
    let mut scheduled_runs = 0
    let q_comp = @delta.Computed::new_with_options(
      rt,
      eq=(a, b) => a == b,
      scheduler=sched,
      _tc => {
        scheduled_runs += 1
        src.get() * 10
      },
    )
    assert_eq(q_comp.peek(), 20)
    assert_eq(scheduled_runs, 1)
    src.set(3)
    src.set(4)
    assert_eq(scheduled_runs, 1)
    sched.flush()
    assert_eq(scheduled_runs, 2)
    assert_eq(q_comp.peek(), 40)

    let patch_ch : @delta.PatchChannel[Int32] = @delta.PatchChannel::new(rt)
    let mut patch_base = 1
    let mut patch_compute_runs = 0
    let patched = @delta.PatchableComputed::new(
      rt,
      compute=ctx => {
        patch_compute_runs += 1
        ctx.track_channel_same(patch_ch)
        patch_base
      },
      apply_patch=(_ctx, cur, patches) => {
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        @delta.PatchOutcome::Applied(acc)
      },
    )
    assert_eq(patched.get(), 1)
    assert_eq(patch_compute_runs, 1)
    patch_base = 2
    patch_ch.emit(10)
    assert_eq(patched.get(), 11)
    assert_eq(patch_compute_runs, 1)
    // force_recompute re-runs compute phase cleanly
    patched.force_recompute()
    assert_eq(patched.get(), 2)
    assert_eq(patch_compute_runs, 2)

    // C-17: Cyclic dependency guard via try_get recovers cleanly
    let mut cycle_detected = false
    let trigger = @delta.atom(rt, false)
    let self_ref : Ref[@delta.Computed[Int32]?] = Ref(None)
    let cyc = @delta.computed(rt, () => {
      if trigger.get() {
        match self_ref.val {
          Some(c) =>
            c.try_get() catch {
              @delta.CoreError::CyclicDependency(_) => {
                cycle_detected = true
                -1
              }
            }
          None => 0
        }
      } else {
        0
      }
    })
    self_ref.val = Some(cyc)
    trigger.set(true)
    assert_true(cycle_detected)
    assert_eq(cyc.peek(), -1)

    // C-18: Manual custom signal tracking + recursive multi-layer dirty propagation
    let custom_sig = rt.create_custom_signal()
    let mut raw_val = 10
    let parent = @delta.computed(rt, () => {
      rt.track_signal(custom_sig)
      raw_val
    })
    let child = @delta.computed(rt, () => parent.get() * 3)
    assert_eq(child.get(), 30)
    raw_val = 20
    rt.notify_signal(custom_sig)
    assert_eq(child.get(), 60)
    rt.dispose_signal(custom_sig)
  })

  // C-26: Idempotent scope dispose + clean diagnostics
  scope.dispose()
  scope.dispose()
  let diag = rt.diagnostics()
  assert_true(diag.is_clean())
  assert_eq(diag.active_scopes, 0)
  assert_eq(diag.active_atoms, 0)
  assert_eq(diag.active_computeds, 0)
  assert_eq(diag.active_effects, 0)
  assert_eq(diag.active_custom_signals, 0)
  assert_eq(diag.active_edges, 0)
}

///|
test "parity(coverage.spec.ts): RxMap each/replace/keys/values/entries/eq-cutoff/delete-missing" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  scope.with_scope(() => {
    // C-06: RxMap each exposes tracked entries in insertion order
    let map = @delta.rx_map(rt, [("a", 1), ("b", 2)])
    let snapshot = @delta.computed(rt, () => {
      let seen : Array[(String, Int32)] = []
      map.each((k, v) => seen.push((k, v)))
      seen
    })
    assert_eq(snapshot.get(), [("a", 1), ("b", 2)])

    // Map views created inside a transient autorun survive autorun disposal
    let mut keys_ref : @delta.RxList[String]? = None
    let mut vals_ref : @delta.RxList[Int32]? = None
    let mut ents_ref : @delta.RxList[(String, Int32)]? = None
    let transient = @delta.autorun(rt, () => {
      keys_ref = Some(map.keys())
      vals_ref = Some(map.values())
      ents_ref = Some(map.entries())
    })
    transient.dispose()
    let keys = keys_ref.unwrap()
    let values = vals_ref.unwrap()
    let entries = ents_ref.unwrap()

    let mut patch_events = 0
    let sub = map.on_change(_ => patch_events += 1)

    // C-21: replace updates existing keys, adds new keys, removes old keys
    map.replace([("b", 3), ("c", 4)])
    assert_eq(keys.to_array(), ["b", "c"])
    assert_eq(values.to_array(), [3, 4])
    assert_eq(entries.to_array(), [("b", 3), ("c", 4)])
    assert_eq(snapshot.get(), [("b", 3), ("c", 4)])
    assert_eq(patch_events, 1)

    // Equality cutoff on unchanged set
    map.set("b", 3)
    assert_eq(values.to_array(), [3, 4])
    assert_eq(patch_events, 1)

    // Deleting missing key is a no-op
    map.delete("missing")
    assert_eq(keys.to_array(), ["b", "c"])
    assert_eq(patch_events, 1)

    // C-22: replace with entry arrays
    map.replace([("c", 4), ("d", 5)])
    assert_eq(entries.to_array(), [("c", 4), ("d", 5)])
    assert_eq(snapshot.get(), [("c", 4), ("d", 5)])

    sub.dispose()
  })

  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "parity(coverage.spec.ts): RxSet is_superset_of/is_subset_of/is_disjoint_from, each, to_list, and dispose freeze" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  scope.with_scope(() => {
    // C-07: is_superset_of, each, to_list incremental updates
    let base = @delta.rx_set(rt, [1, 2, 3])
    let other = @delta.rx_set(rt, [1, 2])
    let superset = base.is_superset_of(other)
    assert_true(superset.get())

    other.add(4)
    assert_false(superset.get())
    base.add(4)
    assert_true(superset.get())

    let seen : Array[Int32] = []
    base.each(item => seen.push(item))
    assert_eq(seen, [1, 2, 3, 4])

    let list = base.to_list()
    assert_eq(list.to_array(), [1, 2, 3, 4])
    base.delete(2)
    assert_eq(list.to_array(), [1, 3, 4])
    base.add(5)
    assert_eq(list.to_array(), [1, 3, 4, 5])
    base.replace([1, 3, 4, 5])
    assert_eq(list.to_array(), [1, 3, 4, 5])

    // After base.delete(2), other still contains 2 so superset flipped to false
    assert_false(superset.peek())
    superset.dispose()
    // Re-adding 2 would make base a superset again if alive, but disposed stays frozen at false
    base.add(2)
    assert_false(superset.peek())

    // C-25: derived boolean dispose freezes values and immediately releases internal nodes
    let left = @delta.rx_set(rt, [1, 2])
    let right = @delta.rx_set(rt, [2])
    let disjoint = left.is_disjoint_from(right)
    let subset = right.is_subset_of(left)
    assert_false(disjoint.get())
    assert_true(subset.get())

    disjoint.dispose()
    subset.dispose()
    right.delete(2)
    assert_false(disjoint.peek())
    assert_true(subset.peek())
  })

  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "parity(coverage.spec.ts): RxTime simplify, atom operands, eq, subscribe, destroy" {
  let rt = @delta.Runtime::new()
  let clock = @delta.VirtualClock::new(initial_ms=1000.0)
  let scope = rt.create_scope()

  scope.with_scope(() => {
    // C-08: add/mul/div simplify
    let t = @delta.rx_time(rt, clock)
    let (c, k) = t.add(10.0).mul(4.0).div(2.0).simplify()
    assert_eq(c, 2.0)
    assert_eq(k, 20.0)

    // C-23: Atom operands recompute dynamically
    let add_v = @delta.atom(rt, 10.0)
    let sub_v = @delta.atom(rt, 5.0)
    let mul_v = @delta.atom(rt, 2.0)
    let div_v = @delta.atom(rt, 2.0)
    let t_atom = @delta.rx_time(rt, clock)
      .add_atom(add_v)
      .sub_atom(sub_v)
      .mul_atom(mul_v)
      .div_atom(div_v)
    let simplified = @delta.computed(rt, () => t_atom.simplify())
    assert_eq(simplified.get(), (1.0, 5.0))

    @delta.batch(rt, () => {
      add_v.set(20.0)
      sub_v.set(2.0)
      mul_v.set(3.0)
      div_v.set(2.0)
    })
    assert_eq(simplified.get(), (1.5, 27.0))

    // C-08: eq & destroy
    let eq_time = @delta.rx_time(rt, clock)
    let eq_atom = eq_time.eq(1050.0)
    assert_false(eq_atom.peek())
    clock.advance_to(1050.0)
    assert_true(eq_atom.peek())
    clock.advance_to(1052.0)
    assert_false(eq_atom.peek())
    eq_time.destroy()
    assert_eq(clock.pending_count(), 0)

    // C-08: subscribe periodic tick & destroy cancels timer
    let sub_time = @delta.rx_time(rt, clock)
    let tick = sub_time.subscribe(10.0)
    let first = tick.peek()
    assert_eq(first, 1052.0)
    clock.advance_by(25.0)
    assert_true(tick.peek() >= first + 20.0)
    assert_eq(clock.pending_count(), 1)
    sub_time.destroy()
    assert_eq(clock.pending_count(), 0)
    let frozen = tick.peek()
    clock.advance_by(50.0)
    assert_eq(tick.peek(), frozen)
  })

  scope.dispose()
  assert_diagnostics_strictly_zero(rt, clock)
}

///|
test "panic parity(coverage.spec.ts): RxTime add after resolved aborts" {
  let rt = @delta.Runtime::new()
  let clock = @delta.VirtualClock::new(initial_ms=1000.0)
  let resolved = @delta.rx_time(rt, clock)
  ignore(resolved.gt(1100.0))
  ignore(resolved.add(1.0))
}

///|
test "parity(coverage.spec.ts): RxList map_with_index dual on_cleanup on splice, set, and dispose" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  scope.with_scope(() => {
    // C-10: dual cleanup (MapContext::on_cleanup + on_cleanup option) on splice and dispose
    let source = @delta.rx_list(rt, [1, 2, 3])
    let item_cleanups : Array[Int32] = []
    let option_cleanups : Array[Int32] = []
    let mapped = @delta.map_with_index(
      source,
      on_cleanup=v => option_cleanups.push(v),
      (item, idx, ctx) => {
        ctx.on_cleanup(() => item_cleanups.push(item))
        item + idx.get()
      },
    )
    assert_eq(mapped.to_array(), [1, 3, 5])

    ignore(source.splice(1, 1, inserted=[4]))
    assert_eq(mapped.to_array(), [1, 5, 5])
    assert_eq(item_cleanups, [2])
    assert_eq(option_cleanups, [3])

    mapped.dispose()
    assert_eq(item_cleanups.length(), 4)
    assert_true(item_cleanups.contains(1))
    assert_true(item_cleanups.contains(4))
    assert_true(item_cleanups.contains(3))
    assert_eq(option_cleanups.length(), 4)
    assert_eq(rt.diagnostics().active_effects, 0)
    assert_eq(rt.diagnostics().active_computeds, 0)

    // C-11: explicit set runs previous item cleanup immediately
    let source2 = @delta.rx_list(rt, [1, 2])
    let set_cleanups : Array[Int32] = []
    let mapped2 = @delta.map_with_index(source2, (item, _idx, ctx) => {
      ctx.on_cleanup(() => set_cleanups.push(item))
      item * 2
    })
    assert_eq(mapped2.to_array(), [2, 4])
    source2.set(0, 10)
    assert_eq(mapped2.to_array(), [20, 4])
    assert_eq(set_cleanups, [1])
    mapped2.dispose()
    assert_eq(set_cleanups.length(), 3)
  })

  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "parity(coverage.spec.ts): find/every/some dispose freezes values and find_index rechecks earlier set" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  scope.with_scope(() => {
    // C-12: derived atom dispose freezes value and releases inner computations
    let source = @delta.rx_list(rt, [1, 2, 3])
    let found = @delta.find(source, x => x > 1)
    let all_pos = @delta.every(source, x => x > 0)
    let has_two = @delta.some(source, x => x == 2)
    assert_eq(found.peek(), Some(2))
    assert_true(all_pos.peek())
    assert_true(has_two.peek())

    found.dispose()
    all_pos.dispose()
    has_two.dispose()
    ignore(source.splice(0, 3, inserted=[10]))
    assert_eq(found.peek(), Some(2))
    assert_true(all_pos.peek())
    assert_true(has_two.peek())
    assert_eq(rt.diagnostics().active_effects, 0)
    assert_eq(rt.diagnostics().active_computeds, 0)

    // C-13: find_index rechecks earlier explicit set
    let source2 = @delta.rx_list(rt, [1, 5, 10])
    let fi = @delta.find_index(source2, x => x > 8)
    assert_eq(fi.peek(), 2)
    source2.set(1, 9)
    assert_eq(fi.peek(), 1)
    fi.dispose()
    source2.set(0, 100)
    assert_eq(fi.peek(), 1)
  })

  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "parity(coverage.spec.ts): index_key_selection auto_reset, index-0 unshift/shift/clear, and create_selections dispose" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  scope.with_scope(() => {
    // C-14: index selection supports Atom & RxSet with auto_reset on splice, clear, pop
    let source = @delta.rx_list(rt, ["a", "b", "c"])
    let sel_idx : @delta.Atom[Int32?] = @delta.atom(rt, Some(2))
    let atom_sel = @delta.create_single_index_key_selection(
      source,
      sel_idx,
      auto_reset=true,
    )
    assert_eq(atom_sel.peek_array().map(e => e.1.peek()), [false, false, true])
    ignore(source.splice(1, 2))
    assert_eq(sel_idx.peek(), None)
    assert_eq(atom_sel.peek_array().map(e => e.1.peek()), [false])
    atom_sel.dispose()

    let sel_idxs = @delta.rx_set(rt, [0, 1])
    let set_sel = @delta.create_multi_index_key_selection(
      source,
      sel_idxs,
      auto_reset=true,
    )
    assert_eq(set_sel.peek_array().map(e => e.1.peek()), [true])
    source.clear()
    assert_eq(set_sel.peek_length(), 0)
    assert_eq(sel_idxs.peek_size(), 0)
    set_sel.dispose()

    let reset_src = @delta.rx_list(rt, ["x", "y"])
    let reset_idx : @delta.Atom[Int32?] = @delta.atom(rt, Some(1))
    let reset_sel = @delta.create_single_index_key_selection(
      reset_src,
      reset_idx,
      auto_reset=true,
    )
    ignore(reset_src.pop())
    assert_eq(reset_idx.peek(), None)
    assert_eq(reset_sel.peek_array().map(e => e.1.peek()), [false])
    reset_sel.dispose()

    // C-15: create_selections dispose cleans auto_reset effects
    let src_m = @delta.rx_list(rt, ["a", "b"])
    let sel_a : @delta.Atom[String?] = @delta.atom(rt, Some("a"))
    let sel_b = @delta.rx_set(rt, ["b"])
    let sels = @delta.create_selections(src_m, [
      (@delta.SelectionSource::Single(sel_a), true),
      (@delta.SelectionSource::Multi(sel_b), true),
    ])
    assert_eq(sels.peek_array().map(e => (e.1[0].peek(), e.1[1].peek())), [
      (true, false),
      (false, true),
    ])
    sels.dispose()
    src_m.clear()
    assert_eq(sel_a.peek(), Some("a"))
    assert_eq(sel_b.to_array(), ["b"])

    // C-24: index 0 semantics through unshift, shift, and clear
    let head_src = @delta.rx_list(rt, ["a", "b"])
    let head_idx : @delta.Atom[Int32?] = @delta.atom(rt, Some(0))
    let head_sel = @delta.create_single_index_key_selection(
      head_src,
      head_idx,
      auto_reset=true,
    )
    assert_eq(head_sel.peek_array().map(e => (e.0, e.1.peek())), [
      ("a", true),
      ("b", false),
    ])
    head_src.unshift("z")
    assert_eq(head_idx.peek(), Some(0))
    assert_eq(head_sel.peek_array().map(e => (e.0, e.1.peek())), [
      ("z", true),
      ("a", false),
      ("b", false),
    ])
    ignore(head_src.shift())
    assert_eq(head_idx.peek(), Some(0))
    assert_eq(head_sel.peek_array().map(e => (e.0, e.1.peek())), [
      ("a", true),
      ("b", false),
    ])
    head_src.clear()
    assert_eq(head_idx.peek(), None)
    assert_eq(head_sel.peek_length(), 0)
  })

  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "parity(coverage.spec.ts): on_change dispose stops list and atom notifications" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  scope.with_scope(() => {
    // C-26: list on_change dispose stops further notifications
    let list : @delta.RxList[Int32] = @delta.rx_list_empty(rt)
    let mut list_events = 0
    let stop_list = list.on_change(_ => list_events += 1)
    list.push(1)
    assert_eq(list_events, 1)
    stop_list.dispose()
    list.push(2)
    assert_eq(list_events, 1)

    // Atom on_change dispose stops further notifications
    let a = @delta.atom(rt, 10)
    let mut atom_events = 0
    let stop_atom = @delta.on_change(rt, a, (_prev, _next) => atom_events += 1)
    a.set(20)
    assert_eq(atom_events, 1)
    stop_atom.dispose()
    a.set(30)
    assert_eq(atom_events, 1)
  })

  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

// =============================================================================
// Part 2: 9-Subpackage End-to-End Composite Pipeline (R-06, D-06)
//   Strictly via `@delta` only:
//   Atom -> rx_list_computed / RxList -> filter -> map / map_with_index
//        -> group_by -> RxMap -> create_selection (+ RxSet multi-selection)
//        -> RxTime (VirtualClock) + PatchChannel
// =============================================================================

///|
test "e2e: 9-subpackage composite pipeline with O(|Delta|) counts, 0 unrelated selection triggers, RxTime flip, and zero leaks" {
  let rt = @delta.Runtime::new()
  let clock = @delta.VirtualClock::new(initial_ms=1000.0)
  let scope = rt.create_scope()

  scope.with_scope(() => {
    // 1) core: Atoms controlling threshold, weight multiplier, and time grace window
    let min_score = @delta.atom(rt, 50)
    let weight = @delta.atom(rt, 2)
    let grace_ms = @delta.atom(rt, 100.0)

    // 2) list + facade rx_list_computed: 20 initial tasks across 3 groups
    let initial : Array[PipelineTask] = Array(capacity=20)
    for i = 0; i < 20; i = i + 1 {
      let grp = if i % 3 == 0 {
        "alpha"
      } else if i % 3 == 1 {
        "beta"
      } else {
        "gamma"
      }
      // Even indices have score >= 50 (10 active), odd indices < 50 (10 filtered out)
      let score = if i % 2 == 0 { 60 + i } else { 20 + i }
      initial.push({ id: i + 1, group: grp, score, })
    }
    let source = @delta.rx_list(rt, initial)
    let threshold_summary = @delta.rx_list_computed(rt, () => {
      [min_score.get(), weight.get()]
    })
    assert_eq(threshold_summary.peek_array(), [50, 2])

    // 3) patch: observe ListPatch variants flowing out of source
    let mut patch_batches = 0
    let mut saw_reorder_patch = false
    let _patch_sub = source
      .patch_channel()
      .on_patch(ps => {
        patch_batches += 1
        for i = 0; i < ps.length(); i = i + 1 {
          match ps[i] {
            @delta.ListPatch::Reorder(_) => saw_reorder_patch = true
            _ => ()
          }
        }
      })

    // 4) list_ops: filter -> map (with cleanup) -> map_with_index (explicit call counters)
    let mut filter_calls = 0
    let mut map_calls = 0
    let mut map_cleanups = 0
    let mut map_idx_calls = 0

    let filtered = @delta.chain(source)
      .filter(t => {
        filter_calls += 1
        t.score >= min_score.get()
      })
      .list()
    let mapped = @delta.chain(filtered)
      .map(on_cleanup=_ => map_cleanups += 1, t => {
        map_calls += 1
        { id: t.id, group: t.group, weighted: t.score * weight.get(), }
      })
      .list()
    let indexed_view = @delta.chain(mapped)
      .map_with_index((m, idx, _ctx) => {
        map_idx_calls += 1
        (m.id, idx.peek())
      })
      .list()

    assert_eq(filter_calls, 20)
    assert_eq(map_calls, 10)
    assert_eq(map_idx_calls, 10)
    assert_eq(mapped.peek_length(), 10)
    assert_eq(indexed_view.peek_length(), 10)

    // 5) relational + map: group_by -> RxMap[String, RxList[MappedTask]]
    let grouped : @delta.RxMap[String, @delta.RxList[MappedTask]] = @delta.chain(
      mapped,
    ).group_by(m => m.group)
    assert_eq(grouped.peek_size(), 3)
    let alpha_bucket = grouped.peek_get("alpha").unwrap()
    assert_eq(alpha_bucket.peek_length(), 4) // ids 1, 7, 13, 19
    let mapped_ids = @delta.chain(mapped).map(m => m.id).list()
    let active_id_set = @delta.chain(mapped_ids).to_set()
    assert_eq(active_id_set.peek_size(), 10)

    // 6) selection + set: single selection + multi selection + RxSet intersection
    let first_item = mapped.peek_at(0).unwrap()
    let second_item = mapped.peek_at(1).unwrap()
    let third_item = mapped.peek_at(2).unwrap()
    let selected_single : @delta.Atom[MappedTask?] = @delta.atom(
      rt,
      Some(first_item),
    )
    let selected_multi : @delta.RxSet[MappedTask] = @delta.rx_set(rt, [
      first_item, third_item,
    ])
    let single_sel = @delta.chain(mapped).create_single_selection(
      selected_single,
      auto_reset=true,
    )
    let multi_sel = @delta.chain(mapped).create_multi_selection(
      selected_multi,
      auto_reset=true,
    )
    let pinned_ids = @delta.rx_set(rt, [1, 3, 999])
    let active_pinned = pinned_ids.intersection(active_id_set)
    assert_eq(active_pinned.peek_size(), 2) // 1 and 3 are active; 999 is not

    // Attach N_active=10 downstream Computed observers on single_sel & multi_sel
    let n_active = single_sel.peek_length()
    assert_eq(n_active, 10)
    let single_evals : Array[Int32] = Array::make(n_active, 0)
    let multi_evals : Array[Int32] = Array::make(n_active, 0)
    let _single_obs : Array[@delta.Computed[Bool]] = []
    let _multi_obs : Array[@delta.Computed[Bool]] = []
    for i = 0; i < n_active; i = i + 1 {
      let idx = i
      let (_, s_ind) = single_sel.peek_at(i).unwrap()
      let (_, m_ind) = multi_sel.peek_at(i).unwrap()
      _single_obs.push(
        @delta.computed(rt, () => {
          single_evals[idx] = single_evals[idx] + 1
          s_ind.get()
        }),
      )
      _multi_obs.push(
        @delta.computed(rt, () => {
          multi_evals[idx] = multi_evals[idx] + 1
          m_ind.get()
        }),
      )
    }

    // 7) time: RxTime linear inequality (t + grace_ms > 1500.0 => flips at 1400 + 2 = 1402)
    let deadline_time = @delta.rx_time(rt, clock).add_atom(grace_ms)
    let overdue = deadline_time.gt(1500.0)
    assert_false(overdue.peek())
    assert_eq(clock.pending_count(), 1)

    // Composite summary combining selection + RxMap group size + RxSet intersection + RxTime
    let summary = @delta.computed(rt, () => {
      let sel_id = match selected_single.get() {
        Some(m) => m.id
        None => -1
      }
      let alpha_len = match grouped.get("alpha") {
        Some(b) => b.length().get()
        None => 0
      }
      (sel_id, alpha_len, active_pinned.size().get(), overdue.get())
    })
    assert_eq(summary.get(), (1, 4, 2, false))

    // --- Check A: O(1) selection switch -> strictly 2 single observers fire, 8 unrelated = 0 ---
    for i = 0; i < n_active; i = i + 1 {
      single_evals[i] = 0
      multi_evals[i] = 0
    }
    selected_single.set(Some(second_item))
    let mut single_fired = 0
    for i = 0; i < n_active; i = i + 1 {
      if single_evals[i] > 0 {
        assert_eq(single_evals[i], 1)
        single_fired += 1
      }
    }
    assert_eq(single_fired, 2)
    assert_eq(summary.get(), (3, 4, 2, false))

    // Multi-selection toggle 1 item -> strictly 1 multi observer fires, 9 unrelated = 0
    selected_multi.add(second_item)
    let mut multi_fired = 0
    for i = 0; i < n_active; i = i + 1 {
      if multi_evals[i] > 0 {
        assert_eq(multi_evals[i], 1)
        multi_fired += 1
      }
    }
    assert_eq(multi_fired, 1)

    // --- Check B: Single-element push (passing filter) -> strictly O(1) ---
    filter_calls = 0
    map_calls = 0
    map_idx_calls = 0
    source.push({ id: 21, group: "alpha", score: 90, })
    assert_eq(filter_calls, 1)
    assert_eq(map_calls, 1)
    assert_eq(map_idx_calls, 1)
    assert_eq(mapped.peek_length(), 11)
    assert_eq(grouped.peek_get("alpha").unwrap().peek_length(), 5)
    assert_eq(summary.get(), (3, 5, 2, false))

    // --- Check C: Single-element push (filtered out) -> filter=1, map=0, map_idx=0 ---
    filter_calls = 0
    map_calls = 0
    map_idx_calls = 0
    source.push({ id: 22, group: "alpha", score: 10, })
    assert_eq(filter_calls, 1)
    assert_eq(map_calls, 0)
    assert_eq(map_idx_calls, 0)
    assert_eq(mapped.peek_length(), 11)

    // --- Check D: Single-element update (set) -> O(1) + 1 cleanup ---
    filter_calls = 0
    map_calls = 0
    map_cleanups = 0
    map_idx_calls = 0
    source.set(0, { id: 1, group: "beta", score: 88, })
    assert_eq(filter_calls, 1)
    assert_eq(map_calls, 1)
    assert_eq(map_cleanups, 1)
    assert_eq(map_idx_calls, 1)
    // id=1 moved from alpha to beta
    assert_eq(grouped.peek_get("alpha").unwrap().peek_length(), 4)
    assert_eq(summary.get(), (3, 4, 2, false))

    // --- Check E: Reorder (swap) -> 0 filter/map/map_idx recomputations ---
    filter_calls = 0
    map_calls = 0
    map_idx_calls = 0
    source.swap(0, 2)
    assert_true(saw_reorder_patch)
    assert_eq(filter_calls, 0)
    assert_eq(map_calls, 0)
    assert_eq(map_idx_calls, 0)
    assert_true(patch_batches >= 4)

    // --- Check F: Delete currently selected item (id=3, now at index 0 after swap(0, 2)) ---
    filter_calls = 0
    map_calls = 0
    map_cleanups = 0
    ignore(source.splice(0, 1))
    assert_eq(filter_calls, 0)
    assert_eq(map_calls, 0)
    assert_eq(map_cleanups, 1)
    // auto_reset=true must reset selected_single to None and remove from selected_multi
    assert_eq(selected_single.peek(), None)
    assert_false(selected_multi.peek_has(second_item))
    assert_eq(active_pinned.peek_size(), 1) // only id=1 remains active
    assert_eq(summary.get(), (-1, 4, 1, false))

    // --- Check G: VirtualClock critical boundary flip & dynamic grace_ms rescheduling ---
    clock.advance_to(1399.0)
    assert_false(overdue.peek())
    assert_eq(clock.pending_count(), 1)
    // Increase grace_ms to 200 -> 1399 + 200 = 1599 > 1500 immediately!
    grace_ms.set(200.0)
    assert_true(overdue.peek())
    assert_eq(clock.pending_count(), 0)
    assert_eq(summary.get(), (-1, 4, 1, true))
    // Lower grace_ms to 50 -> 1399 + 50 = 1449 < 1500, reschedules flip at 1452.0
    grace_ms.set(50.0)
    assert_false(overdue.peek())
    assert_eq(clock.pending_count(), 1)
    clock.advance_to(1451.0)
    assert_false(overdue.peek())
    clock.advance_to(1452.0)
    assert_true(overdue.peek())
    assert_eq(clock.pending_count(), 0)
    assert_eq(summary.get(), (-1, 4, 1, true))

    // --- Check H: Upstream Atom (`min_score`) change cascades through rx_list_computed,
    //     filter, map, group_by, RxMap, selection (auto_reset), and RxSet intersection ---
    let current_first = mapped.peek_at(0).unwrap()
    selected_single.set(Some(current_first))
    min_score.set(75)
    assert_eq(threshold_summary.peek_array(), [75, 2])
    // Only tasks with score >= 75 remain: id=1 (88, beta), id=17 (i=16, 76, beta), id=19 (i=18, 78, alpha), id=21 (90, alpha)
    assert_eq(mapped.peek_length(), 4)
    assert_eq(grouped.peek_get("alpha").unwrap().peek_length(), 2)
    assert_eq(grouped.peek_get("beta").unwrap().peek_length(), 2)
    assert_true(grouped.peek_get("gamma") is None)
    assert_eq(grouped.peek_size(), 2)
    assert_eq(active_pinned.peek_size(), 1) // id=1 still active
    // Raising min_score to 95 empties all groups and auto-resets selected_single to None
    min_score.set(95)
    assert_eq(mapped.peek_length(), 0)
    assert_eq(grouped.peek_size(), 0)
    assert_eq(selected_single.peek(), None)
    assert_eq(active_pinned.peek_size(), 0)
    assert_eq(summary.get(), (-1, 0, 0, true))
  })

  scope.dispose()
  assert_diagnostics_strictly_zero(rt, clock)
}

// =============================================================================
// Part 3: >= 2,000-Round Deterministic Perceus Zero-Leak Pressure Gate (R-07, D-06)
//   Covers dynamic OwnerScope creation/disposal, randomized list mutations
//   (push/unshift/pop/shift/splice/set/swap/reposition/sort_self/replace_data/clear),
//   cross-collection group_by/index_by/RxMap/RxSet/selection/RxTime (fired AND
//   cancelled-before-due timers), and QueueScheduler (flushed AND disposed-while-pending).
// =============================================================================

///|
test "stress: 2048-round deterministic Perceus zero-leak gate across all 9 subpackages, QueueScheduler, and timer cancellation" {
  let rt = @delta.Runtime::new()
  let clock = @delta.VirtualClock::new(initial_ms=10000.0)
  let rng = Lcg::new(0x5EED_CAFE_1234_5678UL)
  let total_rounds : Int32 = 2048
  let mut total_cleanups : Int32 = 0

  for round = 0; round < total_rounds; round = round + 1 {
    let scope = rt.create_scope()
    let mode = round % 4
    let q_sched = @delta.QueueScheduler::new()
    let mut round_cleanups = 0

    scope.with_scope(() => {
      let base_now = clock.now_ms()
      let cutoff = @delta.atom(rt, rng.next_bound(4))
      let init_len = 3 + rng.next_bound(5)
      let seed_arr : Array[Int32] = Array(capacity=init_len)
      for i = 0; i < init_len; i = i + 1 {
        seed_arr.push(rng.next_bound(12))
      }
      let src = @delta.rx_list(rt, seed_arr)
      let mut next_uid : Int32 = 1
      let uniq_init : Array[(Int32, Int32)] = Array(capacity=init_len)
      for i = 0; i < init_len; i = i + 1 {
        uniq_init.push((next_uid, seed_arr[i]))
        next_uid += 1
      }
      let uniq_src = @delta.rx_list(rt, uniq_init)

      if mode == 0 || mode == 1 {
        // Sync full 9-subpackage graph
        let comp_mirror = @delta.rx_list_computed(rt, () => {
          [cutoff.get(), cutoff.get() + 1]
        })
        let chain_view = @delta.chain(src)
          .filter(x => x >= cutoff.get())
          .map(on_cleanup=_ => round_cleanups += 1, x => x * 2 + 1)
          .list()
        let grouped = @delta.chain(chain_view).group_by(v => v % 3)
        let _keys = grouped.keys()
        let _vals = grouped.values()
        let idx_map = @delta.chain(uniq_src).index_by(p => p.0)
        let as_set = @delta.chain(src).to_set()
        let peer_set = @delta.rx_set(rt, [0, 2, 4, 6])
        let inter = as_set.intersection(peer_set)
        let sub_pred = inter.is_subset_of(as_set)
        let _found_idx = @delta.find_index(src, x => x > 6)
        let _sum = @delta.reduce_to_atom(chain_view, 0, (acc, v, _i) => acc + v)

        let sel_atom : @delta.Atom[Int32?] = @delta.atom(
          rt,
          chain_view.peek_at(0),
        )
        let sel_view = @delta.create_single_selection(
          chain_view,
          sel_atom,
          auto_reset=true,
        )
        let idx_atom : @delta.Atom[Int32?] = @delta.atom(rt, Some(0))
        let idx_sel = @delta.create_single_index_key_selection(
          src,
          idx_atom,
          auto_reset=true,
        )

        let t_offset = @delta.atom(rt, 5.0)
        let due_flag = @delta.rx_time(rt, clock)
          .add_atom(t_offset)
          .gt(base_now + 20.0)
        let sub_tick = @delta.rx_time(rt, clock).subscribe(10.0)
        let _eff = @delta.autorun(rt, () => {
          ignore(sel_view.length().get())
          ignore(idx_sel.length().get())
          ignore(grouped.size().get())
          ignore(idx_map.size().get())
          ignore(sub_pred.get())
          ignore(due_flag.get())
          ignore(sub_tick.get())
          ignore(comp_mirror.length().get())
        })

        // 4 deterministic randomized mutations on src, uniq_src, and atoms
        for step = 0; step < 4; step = step + 1 {
          let op = rng.next_bound(11)
          let len = src.peek_length()
          if op == 0 {
            let v = rng.next_bound(12)
            src.push(v)
            uniq_src.push((next_uid, v))
            next_uid += 1
          } else if op == 1 {
            let v = rng.next_bound(12)
            src.unshift(v)
            uniq_src.unshift((next_uid, v))
            next_uid += 1
          } else if op == 2 && len > 0 {
            ignore(src.pop())
            ignore(uniq_src.pop())
          } else if op == 3 && len > 0 {
            ignore(src.shift())
            ignore(uniq_src.shift())
          } else if op == 4 && len > 0 {
            let pos = rng.next_bound(len)
            let v = rng.next_bound(12)
            src.set(pos, v)
            uniq_src.set(pos, (next_uid, v))
            next_uid += 1
          } else if op == 5 && len >= 2 {
            let a = rng.next_bound(len)
            let b = rng.next_bound(len)
            if a != b {
              src.swap(a, b)
              uniq_src.swap(a, b)
            }
          } else if op == 6 && len >= 2 {
            src.sort_self((a, b) => a - b)
            uniq_src.sort_self((a, b) => a.1 - b.1)
          } else if op == 7 && len >= 1 {
            let start = rng.next_bound(len)
            let del = rng.next_bound(len - start + 1)
            let v = rng.next_bound(12)
            ignore(src.splice(start, del, inserted=[v]))
            ignore(uniq_src.splice(start, del, inserted=[(next_uid, v)]))
            next_uid += 1
          } else if op == 8 {
            cutoff.set(rng.next_bound(6))
          } else if op == 9 {
            let v0 = rng.next_bound(10)
            let v1 = rng.next_bound(10)
            let id0 = next_uid
            let id1 = next_uid + 1
            next_uid += 2
            @delta.batch(rt, () => {
              src.replace_data([v0, v1])
              uniq_src.replace_data([(id0, v0), (id1, v1)])
              sel_atom.set(chain_view.peek_at(0))
            })
          } else {
            src.clear()
            uniq_src.clear()
          }
        }

        if mode == 0 {
          // Advance clock past flip boundary so one-shot timer fires naturally
          // while periodic subscribe timer remains active until scope.dispose()
          clock.advance_to(base_now + 25.0)
          assert_true(due_flag.peek())
        } else {
          // mode == 1: Intentionally do NOT advance past due_flag -> both timers
          // must be cancelled cleanly by scope.dispose()
          t_offset.set(1.0)
          assert_false(due_flag.peek())
          assert_eq(clock.pending_count(), 2)
        }
      } else {
        // mode == 2 or 3: QueueScheduler deferred batching + nested child scope
        let child = rt.create_scope()
        child.with_scope(() => {
          let q_comp = @delta.rx_list_computed(rt, scheduler=q_sched, () => {
            [cutoff.get(), cutoff.get() + 2, cutoff.get() + 4]
          })
          let q_filtered = @delta.filter(src, scheduler=q_sched, x => {
            x >= cutoff.get()
          })
          let q_mapped = @delta.map_with_index(
            q_filtered,
            scheduler=q_sched,
            on_cleanup=_ => round_cleanups += 1,
            (v, idx, ctx) => {
              ctx.on_cleanup(() => ())
              v + idx.get()
            },
          )
          let q_sorted = @delta.to_sorted(q_mapped, scheduler=q_sched, (a, b) => {
            a - b
          })
          let q_grouped = @delta.group_by(q_sorted, scheduler=q_sched, x => {
            x % 2
          })
          let q_multi_set = @delta.rx_set(rt, [1, 3, 5])
          let q_sel = @delta.create_multi_selection(
            q_sorted,
            q_multi_set,
            auto_reset=true,
            scheduler=q_sched,
          )
          let q_time = @delta.rx_time(rt, clock).eq(base_now + 15.0)
          let _q_eff = @delta.autorun_with_options(rt, scheduler=q_sched, _tc => {
            ignore(q_comp.length().get())
            ignore(q_grouped.size().get())
            ignore(q_sel.length().get())
            ignore(q_time.get())
          })

          // Queue multiple mutations across src, cutoff, and q_multi_set
          @delta.batch(rt, () => {
            src.push(rng.next_bound(12))
            if src.peek_length() >= 2 {
              src.reposition(0, 1)
            }
            cutoff.set(rng.next_bound(5))
            q_multi_set.add(rng.next_bound(10))
          })

          if mode == 2 {
            // Flush deferred updates before disposal and fire eq timer
            q_sched.flush()
            clock.advance_to(base_now + 15.0)
            assert_true(q_time.peek())
            clock.advance_to(base_now + 17.0)
            assert_false(q_time.peek())
          } else {
            // mode == 3: Dispose scope WHILE QueueScheduler has pending tasks
            // AND RxTime::eq has an unexpired timer!
            assert_eq(clock.pending_count(), 1)
          }
        })
      }
    })

    // Dispose round scope
    scope.dispose()

    // In mode == 3, flush QueueScheduler AFTER scope.dispose() to prove zero resurrection
    if mode == 3 {
      q_sched.flush()
    }
    total_cleanups += round_cleanups

    // Stage checkpoints every 256 rounds (and on final round)
    if (round + 1) % 256 == 0 || round == total_rounds - 1 {
      assert_diagnostics_strictly_zero(rt, clock)
    }
  }

  // Final strict zero-leak assertion and proof cleanups actually executed
  assert_true(total_cleanups > 0)
  assert_diagnostics_strictly_zero(rt, clock)
}
