// Issue #10 (part 3): group_by must not keep removed user items reachable
// through its slot buffers after a clear, a splice to empty, or disposal.

///|
priv struct WbRow {
  id : Int32
}

///|
fn wb_rows(n : Int32) -> Array[WbRow] {
  Array::makei(n, fn(i) { { id: i, } })
}

///|
test "wb: group_by releases its slot buffer on clear, splice-to-empty, and dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rows = wb_rows(1000)
  let src = root.with_scope(fn() { @list.RxList::new(rt, rows) })
  let all_slots : Array[GroupSlot[WbRow, Int32]] = []
  let groups = root.with_scope(fn() {
    group_by_with_slots(src, None, fn(r) { r.id % 3 }, all_slots)
  })
  assert_eq(groups.peek_size(), 3)
  assert_eq(all_slots.length(), 1000)

  // Tail pop: the vacated slot no longer refers to the removed slot.
  let view = all_slots[:]
  ignore(src.pop())
  assert_eq(all_slots.length(), 999)
  assert_true(physical_equal(view[999], view[0]))

  src.clear()
  assert_eq(groups.peek_size(), 0)
  assert_eq(all_slots.capacity(), 0)

  src.push_all(rows)
  assert_eq(groups.peek_size(), 3)
  ignore(src.splice(0, 1000))
  assert_eq(groups.peek_size(), 0)
  assert_eq(all_slots.capacity(), 0)

  src.push_all(rows)
  groups.dispose()
  assert_eq(all_slots.capacity(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
