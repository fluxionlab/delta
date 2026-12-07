///|
test "wb: splice_array and apply_reorder helpers" {
  let arr : Array[Int32] = [1, 2, 3, 4]
  splice_array(arr, 4, 0, [5, 6])
  assert_eq(arr, [1, 2, 3, 4, 5, 6])
  splice_array(arr, 1, 2, [20])
  assert_eq(arr, [1, 20, 4, 5, 6])
  splice_array(arr, 2, 1, [40, 41, 42])
  assert_eq(arr, [1, 20, 40, 41, 42, 5, 6])
  splice_array(arr, 0, 0, [])
  assert_eq(arr, [1, 20, 40, 41, 42, 5, 6])
  @patch.ReorderInfo::from_moves(Reorder, [(0, 6), (6, 0), (1, 2), (2, 1)]).apply_to_array(
    arr,
  )
  assert_eq(arr, [6, 40, 20, 41, 42, 5, 1])
  @patch.ReorderInfo::from_moves(Reorder, []).apply_to_array(arr)
  assert_eq(arr, [6, 40, 20, 41, 42, 5, 1])
}

///|
test "wb: SelectionSpecState duplicate unregister uses physical identity and cleans empty keys" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let sel = @core.Atom::new(rt, Some("a"))
    let spec = SelectionSpecState::new(
      rt,
      SelectionSource::Single(sel),
      false,
      "wb",
    )
    spec.applied_single.val = Some("a")
    let ind0 = spec.register_indicator(rt, "a")
    let ind1 = spec.register_indicator(rt, "a")
    assert_eq(spec.item_to_indicators.get("a").unwrap().length(), 2)
    assert_true(ind0.peek())
    assert_true(ind1.peek())

    // Removing ind0 must leave ind1 alive and registered.
    spec.unregister_and_dispose("a", ind0)
    assert_false(ind0.is_alive())
    assert_true(ind1.is_alive())
    assert_eq(spec.item_to_indicators.get("a").unwrap().length(), 1)
    assert_true(
      physical_equal(spec.item_to_indicators.get("a").unwrap()[0], ind1),
    )

    // Sole-writer reconcile_single flips remaining alive indicator.
    spec.reconcile_single(Some("b"))
    assert_false(ind1.peek())
    spec.reconcile_single(Some("a"))
    assert_true(ind1.peek())

    // Removing last copy deletes the map entry cleanly.
    spec.unregister_and_dispose("a", ind1)
    assert_false(ind1.is_alive())
    assert_false(spec.item_to_indicators.contains("a"))
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: create_selection disposes removed indicator atoms immediately without growth" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let source = @list.RxList::new(rt, [1, 2, 3])
    let selected = @core.Atom::new(rt, Some(1))
    let sel_list = create_single_selection(source, selected, auto_reset=true)
    let baseline_atoms = rt.diagnostics().active_atoms
    for i = 0; i < 40; i = i + 1 {
      let v = 100 + i
      source.push(v)
      assert_eq(rt.diagnostics().active_atoms, baseline_atoms + 1)
      source.set(3, v + 1000)
      assert_eq(rt.diagnostics().active_atoms, baseline_atoms + 1)
      ignore(source.pop())
      assert_eq(rt.diagnostics().active_atoms, baseline_atoms)
    }
    source.replace_data([10, 20, 30])
    assert_eq(rt.diagnostics().active_atoms, baseline_atoms)
    source.clear()
    assert_eq(rt.diagnostics().active_atoms, baseline_atoms - 3)
    assert_eq(sel_list.peek_length(), 0)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: create_index_key_selection disposes removed indicator atoms immediately without growth" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let source = @list.RxList::new(rt, ["a", "b", "c"])
    let selected = @set.RxSet::new(rt, [0, 2])
    let sel_list = create_multi_index_key_selection(
      source,
      selected,
      auto_reset=true,
    )
    let baseline_atoms = rt.diagnostics().active_atoms
    for i = 0; i < 40; i = i + 1 {
      source.push("x")
      assert_eq(rt.diagnostics().active_atoms, baseline_atoms + 1)
      // SetAt reuses existing indicator atom.
      source.set(3, "y")
      assert_eq(rt.diagnostics().active_atoms, baseline_atoms + 1)
      ignore(source.pop())
      assert_eq(rt.diagnostics().active_atoms, baseline_atoms)
    }
    source.replace_data(["p", "q", "r"])
    assert_eq(rt.diagnostics().active_atoms, baseline_atoms)
    source.clear()
    assert_eq(rt.diagnostics().active_atoms, baseline_atoms - 3)
    assert_eq(sel_list.peek_length(), 0)
    assert_eq(selected.peek_size(), 0)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: force_recompute cleanly resets state and preserves O(1) incremental updates" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let source = @list.RxList::new(rt, [1, 2, 3, 4])
    let single = @core.Atom::new(rt, Some(2))
    let multi = @set.RxSet::new(rt, [1, 4])
    let idx_sel = @core.Atom::new(rt, Some(1))

    let s1 = create_single_selection(source, single, auto_reset=true)
    let s2 = create_selections(source, [
      (SelectionSource::Single(single), false),
      (SelectionSource::Multi(multi), true),
    ])
    let s3 = create_single_index_key_selection(source, idx_sel, auto_reset=true)

    let atoms_before = rt.diagnostics().active_atoms
    s1.force_recompute()
    s2.force_recompute()
    s3.force_recompute()
    assert_eq(rt.diagnostics().active_atoms, atoms_before)

    // Verify all three stay synced and incremental after force_recompute.
    single.set(Some(3))
    let flags1 = s1.peek_array().map(fn(p) { p.1.peek() })
    assert_eq(flags1, [false, false, true, false])

    multi.delete(4)
    let flags2 = s2.peek_array().map(fn(p) { (p.1[0].peek(), p.1[1].peek()) })
    assert_eq(flags2, [
      (false, true),
      (false, false),
      (true, false),
      (false, false),
    ])

    idx_sel.set(Some(3))
    let flags3 = s3.peek_array().map(fn(p) { p.1.peek() })
    assert_eq(flags3, [false, false, false, true])

    // Auto-reset still works after force_recompute.
    ignore(source.pop())
    assert_eq(idx_sel.peek(), None)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}
