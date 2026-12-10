// Issue #10 (part 3): operator buffers must not keep removed user items
// reachable. A cleared or disposed operator releases its buffers (capacity 0),
// removals from the end overwrite the vacated slots, and capacity stays
// bounded relative to what is still live.

///|
priv struct WbRow {
  id : Int32
}

///|
fn wb_rows(n : Int32) -> Array[WbRow] {
  Array::makei(n, fn(i) { { id: i, } })
}

///|
test "wb: release helpers scrub vacated slots and bound capacity" {
  let rows = wb_rows(10)
  let arr = rows.copy()
  // A view created before the call sees the buffer slots past the new length.
  let view = arr[:]
  truncate_released(arr, 6)
  assert_eq(arr.length(), 6)
  for i = 6; i < 10; i = i + 1 {
    assert_true(physical_equal(view[i], rows[0]))
  }
  let popped = pop_released(arr)
  assert_true(popped is Some(r) && physical_equal(r, rows[5]))
  assert_true(physical_equal(view[5], rows[0]))
  // Truncating to empty releases the buffer, so the first element goes too.
  truncate_released(arr, 0)
  assert_eq(arr.length(), 0)
  assert_eq(arr.capacity(), 0)
  let one = [rows[3]]
  assert_true(pop_released(one) is Some(_))
  assert_eq(one.capacity(), 0)
  assert_true(pop_released(one) is None)

  // Sparse buffers shrink; dense ones keep their capacity for reuse.
  let big = wb_rows(1000)
  truncate_released(big, 400)
  assert_true(big.capacity() >= 1000)
  truncate_released(big, 250)
  assert_eq(big.capacity(), 250)

  // A shrinking splice scrubs the slots it vacates.
  let s = rows.copy()
  let sview = s[:]
  splice_array(s, 2, 5, [])
  assert_eq(s.length(), 5)
  for i = 5; i < 10; i = i + 1 {
    assert_true(physical_equal(sview[i], rows[0]))
  }
  splice_array(s, 0, 5, [])
  assert_eq(s.capacity(), 0)

  // A refilled buffer drops the previous contents past its new length.
  let refill = rows.copy()
  let rview = refill[:]
  refill.clear()
  refill.push(rows[7])
  release_stale_tail(refill)
  for i = 1; i < 10; i = i + 1 {
    assert_true(physical_equal(rview[i], rows[7]))
  }
  let cleared = rows.copy()
  clear_and_release(cleared)
  assert_eq(cleared.capacity(), 0)
}

///|
test "wb: filter releases its slot buffer on clear, splice-to-empty, and dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rows = wb_rows(1000)
  let src = root.with_scope(fn() { @list.RxList::new(rt, rows) })
  let slots : Array[FilterSlot[WbRow]] = []
  let out = root.with_scope(fn() {
    filter_with_slots(src, None, fn(r) { r.id % 2 == 0 }, slots)
  })
  assert_eq(out.peek_length(), 500)
  assert_eq(slots.length(), 1000)

  // Tail pop fast path: the vacated slot no longer refers to the removed slot.
  let view = slots[:]
  ignore(src.pop())
  assert_eq(slots.length(), 999)
  assert_true(physical_equal(view[999], view[0]))

  src.clear()
  assert_eq(out.peek_length(), 0)
  assert_eq(slots.length(), 0)
  assert_eq(slots.capacity(), 0)

  src.push_all(rows)
  assert_eq(out.peek_length(), 500)
  ignore(src.splice(0, 1000))
  assert_eq(out.peek_length(), 0)
  assert_eq(slots.capacity(), 0)

  src.push_all(rows)
  assert_eq(slots.length(), 1000)
  out.dispose()
  assert_eq(slots.capacity(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: map releases its slot buffer on clear and dispose and scrubs tail pops" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rows = wb_rows(1000)
  let src = root.with_scope(fn() { @list.RxList::new(rt, rows) })
  // A pure mapper keeps no per-item slots at all.
  let pure_slots : Array[MapSlot[WbRow, Int32]] = []
  let pure = root.with_scope(fn() {
    map_impl(src, false, false, None, None, None, pure_slots, fn(
      r,
      _idx,
      _ctx,
    ) {
      r.id * 2
    })
  })
  assert_eq(pure.peek_length(), 1000)
  assert_eq(pure_slots.capacity(), 0)
  pure.dispose()
  // An `on_cleanup` hook forces one slot per item.
  let slots : Array[MapSlot[WbRow, Int32]] = []
  let out = root.with_scope(fn() {
    map_impl(src, false, false, Some(fn(_v) { () }), None, None, slots, fn(
      r,
      _idx,
      _ctx,
    ) {
      r.id * 2
    })
  })
  assert_eq(out.peek_length(), 1000)
  assert_eq(slots.length(), 1000)

  let view = slots[:]
  ignore(src.pop())
  assert_eq(out.peek_length(), 999)
  assert_true(physical_equal(view[999], view[0]))

  src.clear()
  assert_eq(out.peek_length(), 0)
  assert_eq(slots.capacity(), 0)

  // Head shifts down to empty release the buffer as well.
  src.push_all(wb_rows(3))
  ignore(src.shift())
  ignore(src.shift())
  ignore(src.shift())
  assert_eq(out.peek_length(), 0)
  assert_eq(slots.capacity(), 0)

  src.push_all(rows)
  out.dispose()
  assert_eq(slots.capacity(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: find releases its mirror and candidate slots on clear and bounds them on replace" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rows = wb_rows(1000)
  let src = root.with_scope(fn() { @list.RxList::new(rt, rows) })
  let mirror : Array[WbRow] = []
  let slots : Array[CandSlot[WbRow]?] = []
  // Nothing matches, so every element is a watched candidate.
  let fi = root.with_scope(fn() {
    find_engine(
      src,
      fn(r) { r.id < 0 },
      fn(i, _) { i },
      fn(a, b) { a == b },
      false,
      mirror~,
      slots~,
    )
  })
  assert_eq(fi.peek(), -1)
  assert_eq(mirror.length(), 1000)
  assert_eq(slots.length(), 1000)

  src.clear()
  assert_eq(fi.peek(), -1)
  assert_eq(mirror.capacity(), 0)
  assert_eq(slots.capacity(), 0)

  src.push_all(rows)
  src.replace_data(wb_rows(10))
  assert_eq(mirror.length(), 10)
  assert_true(mirror.capacity() <= 64)
  assert_true(slots.capacity() <= 64)

  fi.dispose()
  root.dispose()
  assert_eq(mirror.capacity(), 0)
  assert_eq(slots.capacity(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: slice and to_sorted release their tables on clear and bound them on replace" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rows = wb_rows(1000)
  let src = root.with_scope(fn() { @list.RxList::new(rt, rows) })
  let mirror : Array[WbRow] = []
  let sliced = root.with_scope(fn() {
    slice_with_mirror(src, 10, Some(20), None, mirror)
  })
  let by_source : Array[SortEntry[WbRow]] = []
  let blocks : SortedBlocks[WbRow] = SortedBlocks::new()
  let sorted = root.with_scope(fn() {
    to_sorted_with_tables(
      src,
      None,
      fn(a, b) { b.id - a.id },
      by_source,
      blocks,
    )
  })
  assert_eq(sliced.peek_length(), 10)
  assert_eq(sorted.peek_length(), 1000)
  assert_eq(mirror.length(), 1000)
  assert_eq(by_source.length(), 1000)

  // Tail pop: by_source scrubs the vacated slot.
  let view = by_source[:]
  ignore(src.pop())
  assert_eq(sorted.peek_length(), 999)
  assert_true(physical_equal(view[999], view[0]))

  src.clear()
  assert_eq(sliced.peek_length(), 0)
  assert_eq(sorted.peek_length(), 0)
  assert_eq(mirror.capacity(), 0)
  assert_eq(by_source.capacity(), 0)
  assert_eq(blocks.blocks.capacity(), 0)

  src.push_all(rows)
  src.replace_data(wb_rows(12))
  assert_eq(sliced.peek_length(), 2)
  assert_eq(sorted.peek_length(), 12)
  assert_true(mirror.capacity() <= 64)
  assert_true(by_source.capacity() <= 64)

  // Removing every entry one by one empties and drops all sorted blocks.
  for i = 0; i < 12; i = i + 1 {
    ignore(src.shift())
  }
  assert_eq(sorted.peek_length(), 0)
  assert_eq(blocks.blocks.capacity(), 0)

  root.dispose()
  assert_eq(mirror.capacity(), 0)
  assert_eq(by_source.capacity(), 0)
  assert_true(rt.diagnostics().is_clean())
}
