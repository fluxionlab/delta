///|
test "wb: splice_array handles empty, append, grow, shrink, equal replace, and clear" {
  let arr : Array[Int32] = [1, 2, 3]
  splice_array(arr, 1, 0, [])
  assert_eq(arr, [1, 2, 3])

  // Pure tail append fast path
  splice_array(arr, 3, 0, [4, 5])
  assert_eq(arr, [1, 2, 3, 4, 5])

  // Grow in middle
  splice_array(arr, 2, 1, [30, 31, 32])
  assert_eq(arr, [1, 2, 30, 31, 32, 4, 5])

  // Equal-size replace
  splice_array(arr, 1, 2, [20, 21])
  assert_eq(arr, [1, 20, 21, 31, 32, 4, 5])

  // Shrink at head
  splice_array(arr, 0, 3, [9])
  assert_eq(arr, [9, 31, 32, 4, 5])

  // Shrink to empty
  splice_array(arr, 0, 5, [])
  assert_eq(arr, [])
}

///|
test "wb: map skip_item_effect=true allocates zero per-item effects while retaining item_scope cleanup" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let cleanups : Array[Int32] = []
  let items : Array[Int32] = []
  for i = 0; i < 50; i = i + 1 {
    items.push(i)
  }
  let src = root.with_scope(fn() { @list.RxList::new(rt, items) })
  let base_effects = rt.diagnostics().active_effects
  assert_eq(base_effects, 0)

  let mapped = root.with_scope(fn() {
    map(src, skip_item_effect=true, fn(item) {
      rt.on_cleanup(fn() { cleanups.push(item) })
      item * 2
    })
  })
  assert_eq(mapped.peek_length(), 50)
  // Only the single PatchableComputed driver effect of RxList::derived exists (zero per-item effects)
  assert_eq(rt.diagnostics().active_effects, 1)

  // Mutate via push, splice, set, reorder, replace_data: active_effects stays 1
  src.push(50)
  assert_eq(rt.diagnostics().active_effects, 1)
  ignore(src.splice(10, 5, inserted=[100, 101]))
  assert_eq(rt.diagnostics().active_effects, 1)
  assert_eq(cleanups, [10, 11, 12, 13, 14])

  src.set(0, 999)
  assert_eq(rt.diagnostics().active_effects, 1)
  assert_eq(cleanups, [10, 11, 12, 13, 14, 0])

  src.swap(0, 1)
  assert_eq(rt.diagnostics().active_effects, 1)
  assert_eq(cleanups.length(), 6)

  src.clear()
  assert_eq(mapped.peek_length(), 0)
  assert_eq(rt.diagnostics().active_effects, 1)
  // All 48 remaining items cleaned up
  assert_eq(cleanups.length(), 54)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: map default vs skip_item_effect active effect counts drop strictly on removal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let factor = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let src = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3, 4]) })

  let reactive_mapped = root.with_scope(fn() {
    map(src, fn(item) { item * factor.get() })
  })
  // 1 driver effect + 4 per-item autorun effects
  assert_eq(rt.diagnostics().active_effects, 5)
  assert_eq(reactive_mapped.peek_array(), [2, 4, 6, 8])

  ignore(src.splice(1, 2))
  assert_eq(reactive_mapped.peek_array(), [2, 8])
  // 1 driver effect + 2 remaining item effects
  assert_eq(rt.diagnostics().active_effects, 3)

  src.push(5)
  assert_eq(reactive_mapped.peek_array(), [2, 8, 10])
  assert_eq(rt.diagnostics().active_effects, 4)

  src.clear()
  assert_eq(reactive_mapped.peek_array(), [])
  assert_eq(rt.diagnostics().active_effects, 1)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: filter active effect and scope counts release strictly on splice, set, clear, and dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let threshold = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let src = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3, 4, 5]) })

  let filtered = root.with_scope(fn() {
    filter(src, fn(x) { x > threshold.get() })
  })
  // 1 driver effect + 5 per-item filter autorun effects
  assert_eq(rt.diagnostics().active_effects, 6)
  assert_eq(filtered.peek_array(), [3, 4, 5])

  ignore(src.splice(0, 2))
  assert_eq(rt.diagnostics().active_effects, 4)
  assert_eq(filtered.peek_array(), [3, 4, 5])

  src.set(0, 10)
  assert_eq(rt.diagnostics().active_effects, 4)
  assert_eq(filtered.peek_array(), [10, 4, 5])

  src.clear()
  assert_eq(rt.diagnostics().active_effects, 1)
  assert_eq(filtered.peek_array(), [])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: normalize_slice_bounds handles extreme Int32 bounds without overflow" {
  let min_i32 : Int32 = -2147483648
  let max_i32 : Int32 = 2147483647
  assert_eq(normalize_slice_bounds(5, min_i32, None), (0, 5))
  assert_eq(normalize_slice_bounds(5, min_i32, Some(max_i32)), (0, 5))
  assert_eq(normalize_slice_bounds(5, max_i32, Some(max_i32)), (5, 5))
  assert_eq(normalize_slice_bounds(5, 0, Some(min_i32)), (0, 0))
  assert_eq(normalize_slice_bounds(5, min_i32, Some(-1)), (0, 4))
  assert_eq(normalize_slice_bounds(0, min_i32, Some(max_i32)), (0, 0))
  assert_eq(normalize_slice_bounds(0, -1, Some(-1)), (0, 0))
  assert_eq(normalize_slice_bounds(5, 3, Some(2)), (3, 3))
  assert_eq(normalize_slice_bounds(5, -2, Some(1)), (3, 3))
  assert_eq(normalize_slice_bounds(5, -10, Some(-1)), (0, 4))
  assert_eq(normalize_slice_bounds(5, -20, Some(-10)), (0, 0))
}

///|
test "wb: to_sorted, slice, and concat_all allocate exactly one driver effect each and leak zero nodes" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let a = root.with_scope(fn() { @list.RxList::new(rt, [3, 1, 2]) })
  let b = root.with_scope(fn() { @list.RxList::new(rt, [6, 4, 5]) })
  assert_eq(rt.diagnostics().active_effects, 0)

  let sorted = root.with_scope(fn() { to_sorted(a, fn(x, y) { x - y }) })
  assert_eq(rt.diagnostics().active_effects, 1)

  let sliced = root.with_scope(fn() { slice(sorted, start=1, end=3) })
  assert_eq(rt.diagnostics().active_effects, 2)

  let combined = root.with_scope(fn() { concat_all(rt, [sliced, b, sliced]) })
  assert_eq(rt.diagnostics().active_effects, 3)
  assert_eq(combined.peek_array(), [2, 3, 6, 4, 5, 2, 3])

  // Mutating upstream leaves active_effects constant at 3
  a.push(0)
  // sorted = [0, 1, 2, 3], sliced = [1, 2], combined = [1, 2, 6, 4, 5, 1, 2]
  assert_eq(combined.peek_array(), [1, 2, 6, 4, 5, 1, 2])
  assert_eq(rt.diagnostics().active_effects, 3)

  combined.force_recompute()
  assert_eq(combined.peek_array(), [1, 2, 6, 4, 5, 1, 2])
  assert_eq(rt.diagnostics().active_effects, 3)

  combined.dispose()
  assert_eq(rt.diagnostics().active_effects, 2)
  sliced.dispose()
  assert_eq(rt.diagnostics().active_effects, 1)
  sorted.dispose()
  assert_eq(rt.diagnostics().active_effects, 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: reduce_to_atom pure reducer keeps active_effects == 1 and self-cleans on early out.dispose()" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let src = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3]) })
  assert_eq(rt.diagnostics().active_effects, 0)

  let sum = root.with_scope(fn() {
    reduce_to_atom(src, 0, fn(acc, x, _i) { acc + x })
  })
  // Pure reducer disposes temporary tracking watcher immediately -> only 1 driver effect
  assert_eq(rt.diagnostics().active_effects, 1)
  assert_eq(sum.peek(), 6)

  for i = 4; i <= 30; i = i + 1 {
    src.push(i)
  }
  assert_eq(rt.diagnostics().active_effects, 1)
  assert_eq(sum.peek(), 465)

  src.clear()
  assert_eq(rt.diagnostics().active_effects, 1)
  assert_eq(sum.peek(), 0)

  src.push(10)
  assert_eq(rt.diagnostics().active_effects, 1)
  assert_eq(sum.peek(), 10)

  // Early out.dispose() followed by source mutation self-cleans op_scope (0 active effects!)
  sum.dispose()
  src.push(20)
  assert_eq(rt.diagnostics().active_effects, 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: reduce_to_atom reactive reducer releases watchers on Clear, fallback, and early out.dispose()" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let ext = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let src = root.with_scope(fn() { @list.RxList::new(rt, [1, 2]) })

  let sum = root.with_scope(fn() {
    reduce_to_atom(src, 0, fn(acc, x, _i) { acc + x * ext.get() })
  })
  // 1 driver effect + 1 initial watcher effect
  assert_eq(rt.diagnostics().active_effects, 2)
  assert_eq(sum.peek(), 6)

  // Incremental append adds 1 append watcher
  src.push(3)
  assert_eq(rt.diagnostics().active_effects, 3)
  assert_eq(sum.peek(), 12)

  // Fallback full recompute consolidates watchers back to 1
  src.set(0, 10)
  assert_eq(rt.diagnostics().active_effects, 2)
  assert_eq(sum.peek(), 30)

  // Clear disposes all watchers -> back to 1 driver effect only
  src.clear()
  assert_eq(rt.diagnostics().active_effects, 1)
  assert_eq(sum.peek(), 0)

  // Re-populate and test early out.dispose() self-cleaning on external signal change
  src.push(5)
  assert_eq(rt.diagnostics().active_effects, 2)
  sum.dispose()
  ext.set(3)
  assert_eq(rt.diagnostics().active_effects, 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: find_engine active_effects equals 1 + prefix_count, drops strictly on earlier match, and self-cleans on early out.dispose()" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let threshold = root.with_scope(fn() { @core.Atom::new(rt, 10) })
  let src = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3, 4, 20, 30]) })
  assert_eq(rt.diagnostics().active_effects, 0)

  let fi = root.with_scope(fn() {
    find_index(src, fn(x) { x > threshold.get() })
  })
  assert_eq(fi.peek(), 4)
  // 1 driver effect + 5 prefix candidate listeners (indices 0..=4); index 5 is NOT watched
  assert_eq(rt.diagnostics().active_effects, 6)

  // Post-match push adds 0 candidate listeners
  src.push(40)
  assert_eq(rt.diagnostics().active_effects, 6)

  // Match moves earlier from index 4 to index 1 -> indices 2, 3, 4 immediately disposed!
  src.set(1, 50)
  assert_eq(fi.peek(), 1)
  // 1 driver effect + 2 prefix candidate listeners (indices 0..=1)
  assert_eq(rt.diagnostics().active_effects, 3)

  // Match moves to index 0 via external threshold drop -> index 1 immediately disposed!
  threshold.set(0)
  assert_eq(fi.peek(), 0)
  assert_eq(rt.diagnostics().active_effects, 2)

  // No match watches all 7 elements (1 driver + 7 candidates = 8)
  threshold.set(100)
  assert_eq(fi.peek(), -1)
  assert_eq(rt.diagnostics().active_effects, 8)

  // Clear disposes all candidate listeners -> only 1 driver effect remains
  src.clear()
  assert_eq(fi.peek(), -1)
  assert_eq(rt.diagnostics().active_effects, 1)

  // Early out.dispose() followed by reactive signal change self-cleans op_scope to 0 effects
  src.push_all([1, 2, 3])
  assert_eq(rt.diagnostics().active_effects, 4)
  fi.dispose()
  threshold.set(0)
  assert_eq(rt.diagnostics().active_effects, 0)

  // Early out.dispose() followed by list mutation self-cleans op_scope to 0 effects
  let some_atom = root.with_scope(fn() {
    some(src, fn(x) { x > threshold.get() })
  })
  assert_eq(rt.diagnostics().active_effects, 2)
  some_atom.dispose()
  src.push(99)
  assert_eq(rt.diagnostics().active_effects, 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
