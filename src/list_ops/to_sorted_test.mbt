///|
struct KeyedAtomItem {
  key : Int32
  tag : String
  val : @core.Atom[Int32]
}

///|
test "to_sorted covers all 5 ListPatch variants, custom compare, and force_recompute" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut cmp_calls : Int32 = 0
  let patches_log : Array[@patch.ListPatch[Int32]] = []
  let (list, sorted) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [3, 1, 4, 2])
    let s = @list_ops.to_sorted(l, fn(a, b) {
      cmp_calls += 1
      if a < b {
        -1
      } else if a > b {
        1
      } else {
        0
      }
    })
    ignore(
      s.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          patches_log.push(ps[i])
        }
      }),
    )
    (l, s)
  })
  assert_true(sorted.is_readonly())
  assert_eq(sorted.to_array(), [1, 2, 3, 4])

  // Splice append
  list.push(0)
  assert_eq(sorted.to_array(), [0, 1, 2, 3, 4])

  // Splice replace in middle: source [3, 1, 4, 2, 0] -> replace index 2 (4) with 9
  ignore(list.splice(2, 1, inserted=[9]))
  assert_eq(sorted.to_array(), [0, 1, 2, 3, 9])

  // SetAt moving right: source[0] (3) -> 7
  list.set(0, 7)
  assert_eq(sorted.to_array(), [0, 1, 2, 7, 9])

  // SetAt staying in exact same sorted position: source[0] (7) -> 8 emits SetAt in-place
  patches_log.clear()
  list.set(0, 8)
  assert_eq(sorted.to_array(), [0, 1, 2, 8, 9])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::SetAt(index=3, old_value=7, new_value=8) => ()
    _ => fail("expected in-place SetAt(3, 7, 8)")
  }

  // SetAt moving left: source[2] (9) -> -5
  list.set(2, -5)
  assert_eq(sorted.to_array(), [-5, 0, 1, 2, 8])

  // Reorder on unique-key list: 0 downstream writes, yet source indices stay synced
  patches_log.clear()
  // source is [8, 1, -5, 2, 0]
  list.swap(0, 2)
  // source is now [-5, 1, 8, 2, 0]
  assert_eq(patches_log.length(), 0)
  assert_eq(sorted.to_array(), [-5, 0, 1, 2, 8])

  // Mutate source[0] (now -5, NOT 8!) -> proves by_source was synced on Reorder
  list.set(0, 100)
  assert_eq(sorted.to_array(), [0, 1, 2, 8, 100])

  // Multi-delete + multi-insert splice: source [100, 1, 8, 2, 0] -> delete indices 1..4 (1,8,2), insert 50, -10
  ignore(list.splice(1, 3, inserted=[50, -10]))
  assert_eq(sorted.to_array(), [-10, 0, 50, 100])

  // Clear emits Clear with 0 compare calls
  let cmp_before_clear = cmp_calls
  list.clear()
  assert_eq(sorted.to_array(), [])
  assert_eq(cmp_calls, cmp_before_clear)

  // ReplaceAll rebuilds sorted output
  list.replace_data([30, 10, 20])
  assert_eq(sorted.to_array(), [10, 20, 30])

  // force_recompute emits ReplaceAll cleanly
  patches_log.clear()
  sorted.force_recompute()
  assert_eq(sorted.to_array(), [10, 20, 30])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::ReplaceAll(..) => ()
    _ => fail("expected ReplaceAll on force_recompute")
  }

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "to_sorted preserves deterministic stable tie-breaking across non-Eq items and Reorder" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches_log : Array[@patch.ListPatch[KeyedAtomItem]] = []
  let (list, sorted) = root.with_scope(fn() {
    let mk = fn(key : Int32, tag : String) -> KeyedAtomItem {
      { key, tag, val: @core.Atom::new(rt, key), }
    }
    let l = @list.RxList::new(rt, [
      mk(2, "a"),
      mk(1, "b"),
      mk(2, "c"),
      mk(1, "d"),
      mk(2, "e"),
    ])
    let s = @list_ops.to_sorted(l, fn(x, y) { x.key - y.key })
    ignore(
      s.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          patches_log.push(ps[i])
        }
      }),
    )
    (l, s)
  })
  let tags = fn() -> Array[String] { sorted.peek_array().map(fn(x) { x.tag }) }
  assert_eq(tags(), ["b", "d", "a", "c", "e"])

  // Unshift equal key (1, "first") -> must precede "b" and "d"
  let first = root.with_scope(fn() {
    { key: 1, tag: "first", val: @core.Atom::new(rt, 1), }
  })
  list.unshift(first)
  // source: [(1,first), (2,a), (1,b), (2,c), (1,d), (2,e)]
  assert_eq(tags(), ["first", "b", "d", "a", "c", "e"])

  // Push equal key (2, "last") -> must follow "e"
  let last = root.with_scope(fn() {
    { key: 2, tag: "last", val: @core.Atom::new(rt, 2), }
  })
  list.push(last)
  // source: [(1,first), (2,a), (1,b), (2,c), (1,d), (2,e), (2,last)]
  assert_eq(tags(), ["first", "b", "d", "a", "c", "e", "last"])

  // Reorder that does NOT reverse any equal-key relative order: swap index 0 (1,first) and index 1 (2,a)
  // source becomes: [(2,a), (1,first), (1,b), (2,c), (1,d), (2,e), (2,last)]
  patches_log.clear()
  list.swap(0, 1)
  assert_eq(tags(), ["first", "b", "d", "a", "c", "e", "last"])
  assert_eq(patches_log.length(), 0)

  // Reorder that reverses equal keys: swap index 1 (1,first) and index 4 (1,d)
  // source becomes: [(2,a), (1,d), (1,b), (2,c), (1,first), (2,e), (2,last)]
  patches_log.clear()
  list.swap(1, 4)
  assert_eq(tags(), ["d", "b", "first", "a", "c", "e", "last"])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::Reorder(_) => ()
    _ => fail("expected Reorder patch when equal-key relative order reversed")
  }

  // Reposition equal key (2,last) from index 6 to index 0
  // source becomes: [(2,last), (2,a), (1,d), (1,b), (2,c), (1,first), (2,e)]
  patches_log.clear()
  list.reposition(6, 0)
  assert_eq(tags(), ["d", "b", "first", "last", "a", "c", "e"])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::Reorder(_) => ()
    _ => fail("expected Reorder patch on equal-key reposition")
  }

  // SetAt with same key stays at exact stable tie-broken position
  let mid_b = root.with_scope(fn() {
    { key: 1, tag: "B", val: @core.Atom::new(rt, 1), }
  })
  patches_log.clear()
  list.set(3, mid_b)
  assert_eq(tags(), ["d", "B", "first", "last", "a", "c", "e"])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::SetAt(index=1, ..) => ()
    _ => fail("expected in-place SetAt for same-key replacement")
  }

  // Delete from middle preserving remaining equal-key order
  ignore(list.splice(1, 2))
  // deleted (2,a) and (1,d); remaining: [(2,last), (1,B), (2,c), (1,first), (2,e)]
  assert_eq(tags(), ["B", "first", "last", "c", "e"])
  assert_eq(sorted.peek_array().map(fn(x) { x.val.peek() }), [1, 1, 2, 2, 2])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "to_sorted 100-item push uses O(log N) comparisons (<= 8) and delete uses 0 comparisons" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut cmp_calls : Int32 = 0
  let init : Array[Int32] = []
  for i = 0; i < 100; i = i + 1 {
    init.push(i * 37 % 100)
  }
  let (list, sorted) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, init)
    let s = @list_ops.to_sorted(l, fn(a, b) {
      cmp_calls += 1
      a - b
    })
    (l, s)
  })
  assert_eq(sorted.peek_length(), 100)

  // Push 1 item onto 100-item list: binary search requires at most ceil(log2(101)) = 7 <= 8 calls
  let before_push = cmp_calls
  list.push(42)
  let push_cmps = cmp_calls - before_push
  assert_true(push_cmps <= 8)
  assert_eq(sorted.peek_length(), 101)
  let arr = sorted.peek_array()
  for i = 0; i + 1 < arr.length(); i = i + 1 {
    assert_true(arr[i] <= arr[i + 1])
  }

  // Delete 5 items: O(1) lookup via by_source -> 0 compare calls!
  let before_del = cmp_calls
  ignore(list.splice(20, 5))
  assert_eq(cmp_calls - before_del, 0)
  assert_eq(sorted.peek_length(), 96)

  // SetAt 1 item: single binary search <= 8 comparisons
  let before_set = cmp_calls
  list.set(10, 55)
  assert_true(cmp_calls - before_set <= 8)
  assert_eq(sorted.peek_length(), 96)
  let arr2 = sorted.peek_array()
  for i = 0; i + 1 < arr2.length(); i = i + 1 {
    assert_true(arr2[i] <= arr2[i + 1])
  }

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "to_sorted handles same-batch multi-patch, QueueScheduler, and early dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let sched = @core.QueueScheduler::new()
  let (list, sorted) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [5, 2, 8, 1])
    let s = @list_ops.to_sorted(l, scheduler=sched, fn(a, b) { a - b })
    (l, s)
  })
  assert_eq(sorted.peek_array(), [1, 2, 5, 8])

  // Multiple mixed mutations in a single batch
  rt.batch(fn() {
    list.push(3)
    list.unshift(9)
    list.set(2, 0)
    list.swap(0, 4)
    ignore(list.splice(1, 1, inserted=[4, 7]))
  })
  // Deferred under QueueScheduler until flushed
  assert_eq(sorted.peek_array(), [1, 2, 5, 8])
  sched.flush()

  // Verify exact match with sorted source snapshot
  let expected = list.peek_array()
  expected.sort()
  assert_eq(sorted.peek_array(), expected)

  // Early dispose is safe; subsequent source mutations do nothing
  sorted.dispose()
  assert_false(sorted.is_alive())
  list.push(99)
  list.clear()
  sched.flush()

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "to_sorted handles empty/single lists, descending/string compare, multi-run equal-key sort_self, and mid-patch dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // Empty source growing, shrinking, and descending order
  let (empty_src, desc_sorted) = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::empty(rt)
    let s = @list_ops.to_sorted(l, fn(a, b) { b - a })
    (l, s)
  })
  assert_eq(desc_sorted.peek_array(), [])
  empty_src.push(10)
  assert_eq(desc_sorted.peek_array(), [10])
  empty_src.set(0, 20)
  assert_eq(desc_sorted.peek_array(), [20])
  empty_src.unshift(5)
  empty_src.push(30)
  assert_eq(desc_sorted.peek_array(), [30, 20, 5])

  // String compare (rxList.spec.ts alignment, lexicographical comparator)
  let (str_src, str_sorted) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, ["Kiwi", "apple", "banana"])
    let s = @list_ops.to_sorted(l, fn(a, b) { a.lexical_compare(b) })
    (l, s)
  })
  assert_eq(str_sorted.peek_array(), ["Kiwi", "apple", "banana"])
  str_src.push("Apricot")
  assert_eq(str_sorted.peek_array(), ["Apricot", "Kiwi", "apple", "banana"])

  // Multiple disjoint equal-key runs reversed simultaneously by sort_self
  let (multi_src, multi_sorted) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [
      (1, 10),
      (2, 20),
      (1, 11),
      (2, 21),
      (1, 12),
      (2, 22),
    ])
    let s = @list_ops.to_sorted(l, fn(a, b) { a.0 - b.0 })
    (l, s)
  })
  assert_eq(multi_sorted.peek_array().map(fn(p) { p.1 }), [
    10, 11, 12, 20, 21, 22,
  ])
  // Sort source descending by second component -> reverses both equal-key runs at once!
  multi_src.sort_self(fn(a, b) { b.1 - a.1 })
  // source is now [(2,22), (2,21), (2,20), (1,12), (1,11), (1,10)]
  assert_eq(multi_sorted.peek_array().map(fn(p) { p.1 }), [
    12, 11, 10, 22, 21, 20,
  ])

  // Mid-patch disposal inside on_change does not crash
  let (disp_src, disp_sorted) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [5, 1, 4, 2, 3])
    let s = @list_ops.to_sorted(l, fn(a, b) { a - b })
    ignore(s.on_change(fn(_ps) { s.dispose() }))
    (l, s)
  })
  ignore(disp_src.splice(0, 3, inserted=[9, 0]))
  assert_false(disp_sorted.is_alive())

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
