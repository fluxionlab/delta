///|
test "wb: selection releases slot_indicators, maps, and scopes on clear and dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  root.with_scope(() => {
    let items : Array[String] = Array::makei(400, fn(i) {
      "item-" + i.to_string()
    })
    let src = @list.RxList::new(rt, items)
    let single = @core.Atom::new(rt, Some("item-10"))
    let multi = @set.RxSet::new(rt, ["item-1", "item-200"])
    let idx_sel = @core.Atom::new(rt, Some(5))

    let s1 = create_single_selection(src, single, auto_reset=true)
    let s2 = create_multi_selection(src, multi, auto_reset=true)
    let s3 = create_selections(src, [
      (SelectionSource::Single(single), false),
      (SelectionSource::Multi(multi), false),
    ])
    let s4 = create_single_index_key_selection(src, idx_sel, auto_reset=true)

    assert_eq(s1.peek_length(), 400)
    assert_eq(s2.peek_length(), 400)
    assert_eq(s3.peek_length(), 400)
    assert_eq(s4.peek_length(), 400)

    src.clear()
    assert_eq(s1.peek_length(), 0)
    assert_eq(s2.peek_length(), 0)
    assert_eq(s3.peek_length(), 0)
    assert_eq(s4.peek_length(), 0)

    // Refill, shrink back to empty via splice, then verify selection still tracks
    src.replace_data(items)
    assert_eq(s1.peek_length(), 400)
    assert_eq(s4.peek_length(), 400)
    ignore(src.splice(0, 400))
    assert_eq(s1.peek_length(), 0)
    assert_eq(s2.peek_length(), 0)
    assert_eq(s3.peek_length(), 0)
    assert_eq(s4.peek_length(), 0)
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: SelectionSpecState drops slot_indicators and map_capacity_hint after dispose_all_slots and clear_state" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let sel = @core.Atom::new(rt, Some("row-0"))
    let spec = SelectionSpecState::new(
      rt,
      SelectionSource::Single(sel),
      false,
      "wb-release",
    )
    let rows = Array::makei(300, fn(i) { "row-" + i.to_string() })
    spec.prepare_bulk_capacity(rows.length())
    ignore(spec.register_and_append_entries(rt, rows))
    assert_eq(spec.slot_indicators.length(), 300)
    assert_true(spec.slot_indicators.capacity() >= 300)
    assert_eq(spec.map_capacity_hint, 300)
    assert_true(spec.slots_scope is Some(_))

    spec.dispose_all_slots()
    assert_eq(spec.slot_indicators.length(), 0)
    assert_eq(spec.slot_indicators.capacity(), 0)
    assert_eq(spec.map_capacity_hint, 4)
    assert_true(spec.item_to_indicator.is_empty())
    assert_true(spec.slots_scope is None)

    // Refill then clear_state drops everything cleanly
    spec.prepare_bulk_capacity(100)
    ignore(
      spec.register_and_append_entries(
        rt,
        Array::makei(100, fn(i) { "r-" + i.to_string() }),
      ),
    )
    assert_eq(spec.slot_indicators.length(), 100)
    spec.clear_state()
    assert_eq(spec.slot_indicators.length(), 0)
    assert_eq(spec.slot_indicators.capacity(), 0)
    assert_true(spec.slots_scope is None)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: selection batch splice shrink and SetAt(0) release unused indicator slots cleanly" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  root.with_scope(() => {
    let src = @list.RxList::new(rt, ["a", "b", "c", "d", "e", "f"])
    let sel = @core.Atom::new(rt, Some("a"))
    let idx_sel = @core.Atom::new(rt, Some(0))
    let s1 = create_single_selection(src, sel, auto_reset=true)
    let s2 = create_single_index_key_selection(src, idx_sel, auto_reset=true)
    // Multi-element shrink (del_len == 2, non-sparse) exercises generic splice_array
    ignore(src.splice(3, 2))
    assert_eq(s1.peek_length(), 4)
    assert_eq(s2.peek_length(), 4)
    // Single delete + SetAt(0) exercises dead_indicator_atom placeholder decoupling
    ignore(src.splice(3, 1))
    src.set(0, "a-replaced")
    assert_eq(s1.peek_length(), 3)
    assert_eq(s2.peek_length(), 3)
    assert_eq(sel.peek(), None)
    assert_false(s1.peek_at(0).unwrap().1.peek())
    assert_true(s2.peek_at(0).unwrap().1.peek())
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
