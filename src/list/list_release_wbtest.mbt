// Issue #10 (part 3): an RxList, source or derived, must not keep removed
// items reachable from its buffer, with or without patch observers.

///|
priv struct WbItem {
  id : Int32
}

///|
fn wb_items(n : Int32) -> Array[WbItem] {
  Array::makei(n, fn(i) { { id: i, } })
}

///|
test "wb: RxList removals leave no removed item in the data buffer" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let items = wb_items(10)
  assert_eq(items[9].id, 9)
  let list = root.with_scope(fn() { RxList::new(rt, items) })

  // Tail pop: the vacated slot is overwritten.
  let view = list.data[:]
  assert_true(list.pop() is Some(r) && physical_equal(r, items[9]))
  assert_true(physical_equal(view[9], items[0]))
  // Removing the last index through splice and remove_at.
  ignore(list.splice(8, 1))
  assert_true(physical_equal(view[8], items[0]))
  list.remove_at_unchecked(7)
  assert_true(physical_equal(view[7], items[0]))
  // A multi-element delete at the end scrubs every vacated slot.
  ignore(list.splice(4, 3))
  for i = 4; i < 7; i = i + 1 {
    assert_true(physical_equal(view[i], items[0]))
  }
  // A shrinking replace scrubs the slots past the new length.
  ignore(list.splice(1, 3, inserted=[items[5]]))
  assert_eq(list.peek_length(), 2)
  assert_true(physical_equal(view[2], items[0]))
  assert_true(physical_equal(view[3], items[0]))

  // A middle delete scrubs the deleted slots the shifted tail does not reach;
  // the last vacated slot keeps a copy of the survivor that moved down.
  let mlist = root.with_scope(fn() { RxList::new(rt, items) })
  let mview = mlist.data[:]
  ignore(mlist.splice(5, 4))
  assert_true(physical_equal(mview[5], items[9]))
  for i = 6; i < 9; i = i + 1 {
    assert_true(physical_equal(mview[i], items[0]))
  }
  assert_true(physical_equal(mview[9], items[9]))
  // Same with an insertion that shrinks the list.
  mlist.replace_data(items)
  let gview = mlist.data[:]
  ignore(mlist.splice(2, 6, inserted=[items[7]]))
  assert_eq(mlist.peek_length(), 5)
  for i = 5; i < 8; i = i + 1 {
    assert_true(physical_equal(gview[i], items[0]))
  }
  assert_true(physical_equal(gview[8], items[8]))
  assert_true(physical_equal(gview[9], items[9]))

  // When the shifted tail covers every deleted slot, nothing is left to scrub.
  mlist.replace_data(items)
  let dview = mlist.data[:]
  ignore(mlist.splice(1, 3))
  assert_eq(mlist.peek_length(), 7)
  for i = 0; i < 10; i = i + 1 {
    for j = 1; j < 4; j = j + 1 {
      assert_true(!physical_equal(dview[i], items[j]))
    }
  }

  // Clearing, or popping/shifting the last element, drops the buffer.
  list.clear()
  assert_eq(list.data.capacity(), 0)
  list.push(items[3])
  ignore(list.pop())
  assert_eq(list.data.capacity(), 0)
  list.push(items[3])
  ignore(list.shift())
  assert_eq(list.data.capacity(), 0)

  // replace_data without observers overwrites what it no longer covers.
  list.replace_data(items)
  let rview = list.data[:]
  list.replace_data([items[4], items[6]])
  for i = 2; i < 10; i = i + 1 {
    assert_true(physical_equal(rview[i], items[4]))
  }
  list.replace_data([])
  assert_eq(list.data.capacity(), 0)

  // The same holds with a patch observer attached.
  list.push_all(items)
  ignore(root.with_scope(fn() { list.on_change(fn(_patches) { () }) }))
  let pview = list.data[:]
  ignore(list.pop())
  assert_true(physical_equal(pview[9], items[0]))
  list.clear()
  assert_eq(list.data.capacity(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: RxList bounds the unused capacity a shrunk list keeps" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let items = wb_items(1000)
  let list = root.with_scope(fn() { RxList::new(rt, items) })
  // Alternating head and tail removals: each `remove_at(0)` leaves a copy of
  // the last element past the length, and the next tail removal only
  // overwrites the slot it vacates, so slots past the length can end up
  // holding removed items. The capacity bound caps how many there can be.
  while list.peek_length() > 10 {
    list.remove_at_unchecked(0)
    ignore(list.pop())
    let len = list.data.length()
    let cap = list.data.capacity()
    assert_true(cap <= 64 || cap <= 4 * len)
  }
  assert_true(list.data.capacity() <= 64)
  // A shrinking splice and a shrinking replace_data are bounded as well.
  list.replace_data(items)
  ignore(list.splice(5, 990))
  assert_eq(list.peek_length(), 10)
  assert_true(list.data.capacity() <= 64)
  list.replace_data(items)
  list.replace_data(items[0:10].to_owned())
  assert_true(list.data.capacity() <= 64)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
