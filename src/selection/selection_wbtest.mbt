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
  apply_reorder(arr, [(0, 6), (6, 0), (1, 2), (2, 1)])
  assert_eq(arr, [6, 40, 20, 41, 42, 5, 1])
  apply_reorder(arr, [])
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
    spec.applied_single = Some("a")
    let ind0 = spec.register_indicator(rt, "a")
    assert_true(physical_equal(spec.item_to_indicator.get("a").unwrap(), ind0))
    assert_true(spec.item_to_extra is None)
    assert_true(physical_equal(spec.applied_single_indicator.unwrap(), ind0))
    assert_true(spec.applied_single_extra is None)

    let ind1 = spec.register_indicator(rt, "a")
    assert_true(physical_equal(spec.item_to_indicator.get("a").unwrap(), ind0))
    assert_eq(spec.item_to_extra.unwrap().get("a").unwrap().length(), 1)
    assert_true(physical_equal(spec.applied_single_indicator.unwrap(), ind0))
    assert_eq(spec.applied_single_extra.unwrap().length(), 1)
    assert_true(ind0.peek())
    assert_true(ind1.peek())

    // Removing primary ind0 must promote ind1 to primary, clean item_to_extra, and update cache.
    spec.unregister_and_dispose("a", ind0)
    assert_false(ind0.is_alive())
    assert_true(ind1.is_alive())
    assert_true(physical_equal(spec.item_to_indicator.get("a").unwrap(), ind1))
    assert_true(spec.item_to_extra is None)
    assert_true(physical_equal(spec.applied_single_indicator.unwrap(), ind1))
    assert_true(spec.applied_single_extra is None)

    // Sole-writer reconcile_single flips remaining alive indicator.
    spec.reconcile_single(Some("b"))
    assert_false(ind1.peek())
    assert_true(spec.applied_single_indicator is None)
    spec.reconcile_single(Some("a"))
    assert_true(ind1.peek())
    assert_true(physical_equal(spec.applied_single_indicator.unwrap(), ind1))

    // Removing last copy deletes the map entry and clears cache cleanly.
    spec.unregister_and_dispose("a", ind1)
    assert_false(ind1.is_alive())
    assert_false(spec.item_to_indicator.contains("a"))
    assert_true(spec.applied_single_indicator is None)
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

///|
test "wb: SelectionSpecState 3-way duplicates, primary promotion, extra removal, and cache invariants" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let sel = @core.Atom::new(rt, Some("a"))
    let spec = SelectionSpecState::new(
      rt,
      SelectionSource::Single(sel),
      true,
      "wb-dup3",
    )
    spec.applied_single = Some("a")
    let a0 = spec.register_indicator(rt, "a")
    let b0 = spec.register_indicator(rt, "b")
    let a1 = spec.register_indicator(rt, "a")
    let a2 = spec.register_indicator(rt, "a")

    assert_true(a0.peek())
    assert_true(a1.peek())
    assert_true(a2.peek())
    assert_false(b0.peek())
    assert_true(physical_equal(spec.applied_single_indicator.unwrap(), a0))
    assert_eq(spec.applied_single_extra.unwrap().length(), 2)

    // Remove unique key "b" while "a" still has duplicates in item_to_extra.
    spec.unregister_and_dispose("b", b0)
    assert_false(b0.is_alive())
    assert_false(spec.item_to_indicator.contains("b"))
    assert_true(spec.item_to_extra is Some(_))

    // Remove an extra copy (a1) while 2 copies remain (a0 primary, a2 extra).
    spec.unregister_and_dispose("a", a1)
    assert_false(a1.is_alive())
    assert_true(physical_equal(spec.applied_single_indicator.unwrap(), a0))
    assert_eq(spec.applied_single_extra.unwrap().length(), 1)
    assert_true(physical_equal(spec.applied_single_extra.unwrap()[0], a2))

    // Add a3 so a0 is primary and [a2, a3] are extras, then remove primary a0.
    let a3 = spec.register_indicator(rt, "a")
    assert_true(a3.peek())
    assert_eq(spec.applied_single_extra.unwrap().length(), 2)
    spec.unregister_and_dispose("a", a0)
    assert_false(a0.is_alive())
    // Promoted primary is a3, remaining extra is [a2].
    assert_true(physical_equal(spec.applied_single_indicator.unwrap(), a3))
    assert_eq(spec.applied_single_extra.unwrap().length(), 1)
    assert_true(physical_equal(spec.applied_single_extra.unwrap()[0], a2))

    // Reconcile away to absent value clears both a3 and a2 via cached handles.
    spec.reconcile_single(Some("missing"))
    assert_false(a2.peek())
    assert_false(a3.peek())
    assert_true(spec.applied_single_indicator is None)
    assert_true(spec.applied_single_extra is None)

    // Reconcile back to "a" restores both cached primary and extra.
    spec.reconcile_single(Some("a"))
    assert_true(a2.peek())
    assert_true(a3.peek())
    assert_true(physical_equal(spec.applied_single_indicator.unwrap(), a3))
    assert_eq(spec.applied_single_extra.unwrap().length(), 1)

    // Remove last extra a2: item_to_extra collapses back to None.
    spec.unregister_and_dispose("a", a2)
    assert_false(a2.is_alive())
    assert_true(spec.item_to_extra is None)
    assert_true(spec.applied_single_extra is None)
    assert_true(physical_equal(spec.applied_single_indicator.unwrap(), a3))

    // dispose_all_slots cleans everything cleanly.
    spec.slot_indicators.push(a3)
    spec.dispose_all_slots()
    assert_false(a3.is_alive())
    assert_true(spec.item_to_indicator.is_empty())
    assert_true(spec.item_to_extra is None)
    assert_true(spec.applied_single_indicator is None)
    assert_true(spec.applied_single_extra is None)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: apply_reorder_info handles Swap/Reposition in-place even with empty lazy moves" {
  // 1. Swap limit=1 with empty moves
  let a1 : Array[Int32] = [0, 1, 2, 3, 4, 5]
  let swap1 = @patch.ReorderInfo::from_moves(
    @patch.ReorderKind::Swap,
    [],
    start=1,
    new_start=4,
    limit=1,
  )
  apply_reorder_info(a1, swap1)
  assert_eq(a1, [0, 4, 2, 3, 1, 5])

  // 2. Swap limit=2 with empty moves
  let a2 : Array[Int32] = [0, 1, 2, 3, 4, 5]
  let swap2 = @patch.ReorderInfo::from_moves(
    @patch.ReorderKind::Swap,
    [],
    start=0,
    new_start=4,
    limit=2,
  )
  apply_reorder_info(a2, swap2)
  assert_eq(a2, [4, 5, 2, 3, 0, 1])

  // 3. Reposition forward limit=1 (head to tail) with empty moves
  let a3 : Array[Int32] = [0, 1, 2, 3, 4, 5]
  let rep_fwd1 = @patch.ReorderInfo::from_moves(
    @patch.ReorderKind::Reposition,
    [],
    start=0,
    new_start=5,
    limit=1,
  )
  apply_reorder_info(a3, rep_fwd1)
  assert_eq(a3, [1, 2, 3, 4, 5, 0])

  // 4. Reposition backward limit=1 (tail to head) with empty moves
  let rep_bwd1 = @patch.ReorderInfo::from_moves(
    @patch.ReorderKind::Reposition,
    [],
    start=5,
    new_start=0,
    limit=1,
  )
  apply_reorder_info(a3, rep_bwd1)
  assert_eq(a3, [0, 1, 2, 3, 4, 5])

  // 5. Reposition forward limit=2 (overlapping) with empty moves
  let a5 : Array[Int32] = [0, 1, 2, 3, 4]
  let rep_fwd_ov = @patch.ReorderInfo::from_moves(
    @patch.ReorderKind::Reposition,
    [],
    start=1,
    new_start=2,
    limit=2,
  )
  apply_reorder_info(a5, rep_fwd_ov)
  assert_eq(a5, [0, 3, 1, 2, 4])

  // 6. Reposition backward limit=2 (overlapping) with empty moves
  let a6 : Array[Int32] = [0, 1, 2, 3, 4]
  let rep_bwd_ov = @patch.ReorderInfo::from_moves(
    @patch.ReorderKind::Reposition,
    [],
    start=2,
    new_start=1,
    limit=2,
  )
  apply_reorder_info(a6, rep_bwd_ov)
  assert_eq(a6, [0, 2, 3, 1, 4])

  // 7. Reposition forward & backward limit=3 (non-overlapping) with empty moves
  let a7 : Array[Int32] = [0, 1, 2, 3, 4, 5, 6, 7]
  apply_reorder_info(
    a7,
    @patch.ReorderInfo::from_moves(
      @patch.ReorderKind::Reposition,
      [],
      start=1,
      new_start=5,
      limit=3,
    ),
  )
  assert_eq(a7, [0, 4, 5, 6, 7, 1, 2, 3])
  apply_reorder_info(
    a7,
    @patch.ReorderInfo::from_moves(
      @patch.ReorderKind::Reposition,
      [],
      start=5,
      new_start=1,
      limit=3,
    ),
  )
  assert_eq(a7, [0, 1, 2, 3, 4, 5, 6, 7])

  // 8. No-op start == new_start with empty moves
  apply_reorder_info(
    a7,
    @patch.ReorderInfo::from_moves(
      @patch.ReorderKind::Swap,
      [],
      start=2,
      new_start=2,
      limit=2,
    ),
  )
  apply_reorder_info(
    a7,
    @patch.ReorderInfo::from_moves(
      @patch.ReorderKind::Reposition,
      [],
      start=2,
      new_start=2,
      limit=2,
    ),
  )
  assert_eq(a7, [0, 1, 2, 3, 4, 5, 6, 7])

  // 9. Sort / Reorder and missing-metadata fallback use info.moves
  let a9 : Array[Int32] = [30, 10, 20]
  apply_reorder_info(
    a9,
    @patch.ReorderInfo::from_moves(@patch.ReorderKind::Sort, [
      (1, 0),
      (2, 1),
      (0, 2),
    ]),
  )
  assert_eq(a9, [10, 20, 30])
  apply_reorder_info(
    a9,
    @patch.ReorderInfo::from_moves(@patch.ReorderKind::Swap, [(0, 2), (2, 0)]),
  )
  assert_eq(a9, [30, 20, 10])
}

///|
test "wb: 1000-row create/replace/append/toggle/reorder/clear lifecycle has zero retained leaks" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let rows_a : Array[Int32] = Array(capacity=1000)
    let rows_b : Array[Int32] = Array(capacity=1000)
    for i = 0; i < 1000; i = i + 1 {
      rows_a.push(i)
      rows_b.push(i + 1000)
    }
    let source = @list.RxList::new(rt, rows_a)
    let selected : @core.Atom[Int32?] = @core.Atom::new(rt, Some(500))
    let view = create_single_selection(source, selected, auto_reset=true)
    let baseline_atoms = rt.diagnostics().active_atoms

    // Toggle across rows, append 1000, splice back, reorder, replace, clear
    for i = 0; i < 20; i = i + 1 {
      selected.set(Some(i * 47 % 1000))
    }
    assert_eq(rt.diagnostics().active_atoms, baseline_atoms)

    source.push_all(rows_b)
    assert_eq(rt.diagnostics().active_atoms, baseline_atoms + 1000)
    ignore(source.splice(1000, 1000))
    assert_eq(rt.diagnostics().active_atoms, baseline_atoms)

    source.swap(1, 998)
    source.reposition(0, 999)
    source.reposition(0, 500, limit=100)
    assert_eq(rt.diagnostics().active_atoms, baseline_atoms)

    source.replace_data(rows_b)
    assert_eq(selected.peek(), None)
    assert_eq(rt.diagnostics().active_atoms, baseline_atoms)

    selected.set(Some(1500))
    source.clear()
    assert_eq(selected.peek(), None)
    assert_eq(view.peek_length(), 0)
    assert_eq(rt.diagnostics().active_atoms, baseline_atoms - 1000)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}
