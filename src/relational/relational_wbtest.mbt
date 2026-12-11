///|
test "wb: splice_array covers empty, append, grow, shrink, replace, and clear" {
  let arr : Array[Int32] = [1, 2, 3]
  splice_array(arr, 1, 0, [])
  assert_eq(arr, [1, 2, 3])
  splice_array(arr, 3, 0, [4, 5])
  assert_eq(arr, [1, 2, 3, 4, 5])
  splice_array(arr, 1, 1, [20, 21, 22])
  assert_eq(arr, [1, 20, 21, 22, 3, 4, 5])
  splice_array(arr, 1, 3, [2])
  assert_eq(arr, [1, 2, 3, 4, 5])
  splice_array(arr, 2, 2, [30, 40])
  assert_eq(arr, [1, 2, 30, 40, 5])
  splice_array(arr, 0, 5, [])
  assert_eq(arr, [])
}

///|
test "wb: apply_reorder handles empty, swap, rotation, and full reversal" {
  let arr : Array[String] = ["a", "b", "c", "d"]
  @patch.ReorderInfo::from_moves(Reorder, []).apply_to_array(arr)
  assert_eq(arr, ["a", "b", "c", "d"])
  @patch.ReorderInfo::from_swap(0, 3, 1).apply_to_array(arr)
  assert_eq(arr, ["d", "b", "c", "a"])
  @patch.ReorderInfo::from_moves(Reorder, [(0, 1), (1, 2), (2, 3), (3, 0)]).apply_to_array(
    arr,
  )
  assert_eq(arr, ["a", "d", "b", "c"])
  @patch.ReorderInfo::from_moves(Reorder, [(0, 3), (1, 2), (2, 1), (3, 0)]).apply_to_array(
    arr,
  )
  assert_eq(arr, ["c", "b", "d", "a"])
}

///|
test "wb: find_bucket_insert_pos binary search and O(1) fast paths" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mk = fn(idx : Int32) -> GroupSlot[Int32, String] {
    let item_scope = root.with_scope(fn() { rt.create_scope() })
    {
      item: idx,
      src_idx: idx,
      key: Some("k"),
      bucket_pos: 0,
      alive: true,
      effect: None,
      item_scope: Some(item_scope),
    }
  }
  let empty : Array[GroupSlot[Int32, String]] = []
  assert_eq(find_bucket_insert_pos(empty, 5), 0)
  let slots : Array[GroupSlot[Int32, String]] = [mk(2), mk(5), mk(9), mk(14)]
  assert_eq(find_bucket_insert_pos(slots, 0), 0)
  assert_eq(find_bucket_insert_pos(slots, 1), 0)
  assert_eq(find_bucket_insert_pos(slots, 3), 1)
  assert_eq(find_bucket_insert_pos(slots, 6), 2)
  assert_eq(find_bucket_insert_pos(slots, 10), 3)
  assert_eq(find_bucket_insert_pos(slots, 15), 4)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: group_by immediate empty bucket scope disposal and force_recompute zero leak" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (list, grouped) : (
    @list.RxList[(Int32, String)],
    @map.RxMap[String, @list.RxList[(Int32, String)]],
  ) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [(1, "a"), (2, "b"), (3, "a")])
    let g = group_by(l, fn(pair) { pair.1 })
    (l, g)
  })
  let diag_two_buckets = rt.diagnostics()
  let bucket_b = grouped.peek_get("b").unwrap()
  assert_true(bucket_b.is_alive())

  // Removing the only item in bucket "b" immediately disposes both item_scope and bucket_scope.
  ignore(list.splice(1, 1))
  assert_false(grouped.peek_has("b"))
  assert_false(bucket_b.is_alive())
  let diag_one_bucket = rt.diagnostics()
  // Disposed: empty bucket's bucket_scope + RxList own_scope (and no leaked item effects for pure get_key)
  assert_true(diag_one_bucket.active_scopes < diag_two_buckets.active_scopes)
  assert_true(diag_one_bucket.active_effects <= diag_two_buckets.active_effects)

  // force_recompute tears down and rebuilds cleanly with no leaked scopes or edges
  let bucket_a_before = grouped.peek_get("a").unwrap()
  grouped.force_recompute()
  assert_false(bucket_a_before.is_alive())
  let bucket_a_after = grouped.peek_get("a").unwrap()
  assert_true(bucket_a_after.is_alive())
  assert_eq(bucket_a_after.peek_array(), [(1, "a"), (3, "a")])
  let diag_after_recompute = rt.diagnostics()
  assert_eq(diag_after_recompute.active_scopes, diag_one_bucket.active_scopes)
  assert_eq(diag_after_recompute.active_effects, diag_one_bucket.active_effects)
  assert_eq(diag_after_recompute.active_edges, diag_one_bucket.active_edges)

  // Incremental updates still work after force_recompute
  list.push((4, "c"))
  assert_eq(grouped.peek_get("c").unwrap().peek_array(), [(4, "c")])
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: index_by, to_map, to_set force_recompute and disposed-source safety" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (l1, l2, l3, idx_map, kv_map, set_view) = root.with_scope(fn() {
    let a = @list.RxList::new(rt, [10, 20, 30])
    let b = @list.RxList::new(rt, [("x", 1), ("y", 2)])
    let c = @list.RxList::new(rt, [1, 2, 1, 3])
    let im = index_by(a, fn(x) { x / 10 })
    let km = to_map(b)
    let sv = to_set(c)
    (a, b, c, im, km, sv)
  })
  idx_map.force_recompute()
  kv_map.force_recompute()
  set_view.force_recompute()

  // Incremental patches continue accurately after force_recompute
  l1.push(40)
  assert_eq(idx_map.peek_get(4), Some(40))
  l2.set(0, ("x", 99))
  assert_eq(kv_map.peek_get("x"), Some(99))
  ignore(l3.splice(0, 1))
  assert_true(set_view.peek_has(1))
  ignore(l3.splice(1, 1))
  assert_false(set_view.peek_has(1))
  root.dispose()
  assert_true(rt.diagnostics().is_clean())

  // Constructing derived relational views from an already-disposed source is safe
  let root2 = rt.create_scope()
  let dead_list = root2.with_scope(fn() { @list.RxList::new(rt, [1, 2]) })
  dead_list.dispose()
  let (g_dead, i_dead, s_dead) = root2.with_scope(fn() {
    (
      group_by(dead_list, fn(x) { x }),
      index_by(dead_list, fn(x) { x }),
      to_set(dead_list),
    )
  })
  assert_eq(g_dead.peek_size(), 2)
  assert_eq(i_dead.peek_size(), 2)
  assert_eq(s_dead.peek_size(), 2)
  dead_list.push(3)
  assert_eq(g_dead.peek_size(), 2)
  assert_eq(i_dead.peek_size(), 2)
  assert_eq(s_dead.peek_size(), 2)
  root2.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: mid-patch disposal inside on_change does not panic or leak" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3]) })
  let sub_scope = root.with_scope(fn() { rt.create_scope() })
  let grouped = sub_scope.with_scope(fn() {
    group_by(list, fn(x) { if x % 2 == 0 { "even" } else { "odd" } })
  })
  sub_scope.with_scope(fn() {
    ignore(grouped.on_change(fn(_patches) { sub_scope.dispose() }))
  })
  // Triggering a batch with multiple patches disposes grouped mid-flight cleanly
  rt.batch(fn() {
    list.push(4)
    list.set(0, 10)
    list.clear()
  })
  assert_false(grouped.is_alive())
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
