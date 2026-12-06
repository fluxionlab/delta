///|
struct SliceBox {
  sid : Int32
  satom : @core.Atom[Int32]
}

///|
test "slice matches JS Array.prototype.slice boundary semantics and extreme Int32 bounds" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let min_i32 : Int32 = -2147483648
  let max_i32 : Int32 = 2147483647
  let (
    list,
    s_gt_len,
    s_end_gt,
    s_rev,
    s_neg_pos,
    s_neg_oob,
    s_both_neg_oob,
    s_neg_rev,
    s_pos_neg_oob,
    s_min_none,
    s_min_max,
    s_max_max,
    s_zero_min,
  ) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    (
      l,
      @list_ops.slice(l, start=10),
      @list_ops.slice(l, start=2, end=10),
      @list_ops.slice(l, start=3, end=2),
      @list_ops.slice(l, start=-2, end=1),
      @list_ops.slice(l, start=-10, end=-1),
      @list_ops.slice(l, start=-20, end=-10),
      @list_ops.slice(l, start=-1, end=-10),
      @list_ops.slice(l, start=1, end=-10),
      @list_ops.slice(l, start=min_i32),
      @list_ops.slice(l, start=min_i32, end=max_i32),
      @list_ops.slice(l, start=max_i32, end=max_i32),
      @list_ops.slice(l, start=0, end=min_i32),
    )
  })
  assert_true(s_gt_len.is_readonly())
  assert_eq(s_gt_len.to_array(), [])
  assert_eq(s_end_gt.to_array(), [3, 4, 5])
  assert_eq(s_rev.to_array(), [])
  assert_eq(s_neg_pos.to_array(), [])
  assert_eq(s_neg_oob.to_array(), [1, 2, 3, 4])
  assert_eq(s_both_neg_oob.to_array(), [])
  assert_eq(s_neg_rev.to_array(), [])
  assert_eq(s_pos_neg_oob.to_array(), [])
  assert_eq(s_min_none.to_array(), [1, 2, 3, 4, 5])
  assert_eq(s_min_max.to_array(), [1, 2, 3, 4, 5])
  assert_eq(s_max_max.to_array(), [])
  assert_eq(s_zero_min.to_array(), [])

  // Mutate source and verify extreme bounds remain overflow-free and accurate
  list.push(6)
  assert_eq(s_min_none.to_array(), [1, 2, 3, 4, 5, 6])
  assert_eq(s_min_max.to_array(), [1, 2, 3, 4, 5, 6])
  assert_eq(s_max_max.to_array(), [])
  assert_eq(s_zero_min.to_array(), [])
  assert_eq(s_neg_oob.to_array(), [1, 2, 3, 4, 5])

  list.clear()
  assert_eq(s_min_none.to_array(), [])
  assert_eq(s_end_gt.to_array(), [])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "slice emits zero downstream writes for out-of-window push, unshift, set, and reorder" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let pos_patches : Array[@patch.ListPatch[Int32]] = []
  let neg_patches : Array[@patch.ListPatch[Int32]] = []
  let oob_patches : Array[@patch.ListPatch[Int32]] = []
  let (list, pos_slice, neg_slice, oob_slice) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    let ps = @list_ops.slice(l, start=1, end=4) // [2, 3, 4]
    let ns = @list_ops.slice(l, start=-4, end=-1) // [2, 3, 4]
    let os = @list_ops.slice(l, start=10, end=15) // []
    ignore(
      ps.on_change(fn(arr) {
        for i = 0; i < arr.length(); i = i + 1 {
          pos_patches.push(arr[i])
        }
      }),
    )
    ignore(
      ns.on_change(fn(arr) {
        for i = 0; i < arr.length(); i = i + 1 {
          neg_patches.push(arr[i])
        }
      }),
    )
    ignore(
      os.on_change(fn(arr) {
        for i = 0; i < arr.length(); i = i + 1 {
          oob_patches.push(arr[i])
        }
      }),
    )
    (l, ps, ns, os)
  })
  assert_eq(pos_slice.peek_array(), [2, 3, 4])
  assert_eq(neg_slice.peek_array(), [2, 3, 4])
  assert_eq(oob_slice.peek_array(), [])

  // Push after positive slice: 0 writes on pos_slice and oob_slice!
  list.push(6)
  assert_eq(pos_patches.length(), 0)
  assert_eq(oob_patches.length(), 0)
  assert_eq(pos_slice.peek_array(), [2, 3, 4])
  // neg_slice [-4, -1) slides to [3, 4, 5]
  assert_eq(neg_slice.peek_array(), [3, 4, 5])

  // Unshift before negative slice: 0 writes on neg_slice and oob_slice!
  neg_patches.clear()
  list.unshift(0)
  // list is [0, 1, 2, 3, 4, 5, 6]
  assert_eq(neg_patches.length(), 0)
  assert_eq(oob_patches.length(), 0)
  assert_eq(neg_slice.peek_array(), [3, 4, 5])
  assert_eq(pos_slice.peek_array(), [1, 2, 3])

  // Set outside positive slice: 0 writes on pos_slice
  pos_patches.clear()
  list.set(0, 99)
  list.set(6, 88)
  assert_eq(pos_patches.length(), 0)
  assert_eq(pos_slice.peek_array(), [1, 2, 3])

  // Reorder completely outside positive slice [1, 4): swap(0, 6) and swap(4, 5) -> 0 writes!
  list.swap(0, 6)
  list.swap(4, 5)
  assert_eq(pos_patches.length(), 0)
  assert_eq(pos_slice.peek_array(), [1, 2, 3])

  // ReplaceAll keeping oob_slice empty -> 0 writes on oob_slice!
  oob_patches.clear()
  list.replace_data([10, 20, 30])
  assert_eq(oob_patches.length(), 0)
  assert_eq(oob_slice.peek_array(), [])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "slice handles all splice overlaps, negative sliding windows, and in/cross-window Reorder" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches_log : Array[@patch.ListPatch[Int32]] = []
  let (list, sliced, tail_neg, open_end) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [10, 20, 30, 40, 50])
    let s = @list_ops.slice(l, start=1, end=4) // [20, 30, 40]
    let tn = @list_ops.slice(l, start=-2) // [40, 50]
    let oe = @list_ops.slice(l, start=2) // [30, 40, 50]
    ignore(
      s.on_change(fn(arr) {
        for i = 0; i < arr.length(); i = i + 1 {
          patches_log.push(arr[i])
        }
      }),
    )
    (l, s, tn, oe)
  })
  assert_eq(sliced.peek_array(), [20, 30, 40])
  assert_eq(tail_neg.peek_array(), [40, 50])
  assert_eq(open_end.peek_array(), [30, 40, 50])

  // Middle splice replacement inside window (H and T both survive)
  ignore(list.splice(2, 1, inserted=[999]))
  // [10, 20, 999, 40, 50]
  assert_eq(sliced.peek_array(), [20, 999, 40])
  assert_eq(open_end.peek_array(), [999, 40, 50])

  // Middle insert pushing tail element out of window
  ignore(list.splice(2, 0, inserted=[777]))
  // [10, 20, 777, 999, 40, 50]
  assert_eq(sliced.peek_array(), [20, 777, 999])
  assert_eq(tail_neg.peek_array(), [40, 50])
  assert_eq(open_end.peek_array(), [777, 999, 40, 50])

  // Push slides tail_neg [-2..)
  list.push(60)
  // [10, 20, 777, 999, 40, 50, 60]
  assert_eq(tail_neg.peek_array(), [50, 60])
  assert_eq(open_end.peek_array(), [777, 999, 40, 50, 60])

  // Strictly in-window Reposition forwards shifted ReorderInfo!
  patches_log.clear()
  list.reposition(1, 3)
  // [10, 777, 999, 20, 40, 50, 60]
  assert_eq(sliced.peek_array(), [777, 999, 20])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::Reorder(info) => {
      assert_eq(info.kind, @patch.ReorderKind::Reposition)
      assert_eq(info.start, Some(0))
      assert_eq(info.new_start, Some(2))
      assert_eq(info.limit, Some(1))
    }
    _ => fail("expected shifted Reorder(Reposition) patch")
  }

  // Disjoint external + internal reorder still emits shifted Reorder!
  patches_log.clear()
  list.reorder([(0, 6), (6, 0), (1, 2), (2, 1)])
  // [60, 999, 777, 20, 40, 50, 10]
  assert_eq(sliced.peek_array(), [999, 777, 20])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::Reorder(_) => ()
    _ => fail("expected shifted Reorder for disjoint external+internal moves")
  }

  // Cross-boundary swap updates ONLY the changed in-window slot via SetAt
  patches_log.clear()
  list.swap(0, 2)
  // [777, 999, 60, 20, 40, 50, 10] -> slice(1,4) = [999, 60, 20]
  assert_eq(sliced.peek_array(), [999, 60, 20])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::SetAt(index=1, old_value=777, new_value=60) => ()
    _ => fail("expected single SetAt(1, 777, 60) on cross-boundary swap")
  }

  // Replace entire window via splice
  ignore(list.splice(1, 3, inserted=[100, 200, 300]))
  assert_eq(sliced.peek_array(), [100, 200, 300])

  // Clear empties all slices
  list.clear()
  assert_eq(sliced.peek_array(), [])
  assert_eq(tail_neg.peek_array(), [])
  assert_eq(open_end.peek_array(), [])

  // Grow back from empty into window
  list.push_all([1, 2, 3, 4])
  assert_eq(sliced.peek_array(), [2, 3, 4])
  assert_eq(tail_neg.peek_array(), [3, 4])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "slice handles 100-item zero-write push, single-batch multi-patch, non-Eq items, QueueScheduler, and dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let sched = @core.QueueScheduler::new()
  let init : Array[Int32] = []
  for i = 0; i < 100; i = i + 1 {
    init.push(i)
  }
  let mut downstream_writes : Int32 = 0
  let (big, big_slice) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, init)
    let s = @list_ops.slice(l, start=10, end=20)
    ignore(s.on_change(fn(ps) { downstream_writes += ps.length() }))
    (l, s)
  })
  big.push(100)
  big.set(99, 999)
  big.swap(0, 5)
  assert_eq(downstream_writes, 0)
  assert_eq(big_slice.peek_array(), [10, 11, 12, 13, 14, 15, 16, 17, 18, 19])

  // Single-batch multi-patch with QueueScheduler
  let (batched, batched_slice) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5, 6])
    let s = @list_ops.slice(l, start=1, end=-1, scheduler=sched)
    (l, s)
  })
  assert_eq(batched_slice.peek_array(), [2, 3, 4, 5])
  rt.batch(fn() {
    batched.push(7)
    batched.unshift(0)
    batched.set(3, 30)
    ignore(batched.splice(2, 2, inserted=[20, 21, 22]))
    batched.swap(1, 5)
  })
  // Deferred until flush
  assert_eq(batched_slice.peek_array(), [2, 3, 4, 5])
  sched.flush()
  let full = batched.peek_array()
  let expected : Array[Int32] = []
  for i = 1; i < full.length() - 1; i = i + 1 {
    expected.push(full[i])
  }
  assert_eq(batched_slice.peek_array(), expected)

  // Non-Eq items & force_recompute & early dispose
  let (box_src, box_slice) = root.with_scope(fn() {
    let l : @list.RxList[SliceBox] = @list.RxList::new(rt, [
      { sid: 1, satom: @core.Atom::new(rt, 10), },
      { sid: 2, satom: @core.Atom::new(rt, 20), },
      { sid: 3, satom: @core.Atom::new(rt, 30), },
    ])
    let s = @list_ops.slice(l, start=1, end=3)
    (l, s)
  })
  assert_eq(box_slice.peek_array().map(fn(b) { b.sid }), [2, 3])
  assert_eq(box_slice.peek_array().map(fn(b) { b.satom.peek() }), [20, 30])
  box_slice.force_recompute()
  assert_eq(box_slice.peek_array().map(fn(b) { b.sid }), [2, 3])
  box_slice.dispose()
  box_src.push({ sid: 4, satom: @core.Atom::fixed(40), })
  assert_false(box_slice.is_alive())

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "slice handles sort_self with outside fixed points, mixed-sign sliding windows, and H+T with prefix shift" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // sort_self emits fixed points (0,0) and (4,4) outside window [1, 4) -> must forward Sort Reorder cleanly
  let sort_patches : Array[@patch.ListPatch[Int32]] = []
  let (s_src, s_win, full_copy, end_only) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 4, 3, 2, 5])
    let w = @list_ops.slice(l, start=1, end=4)
    let fc = @list_ops.slice(l)
    let eo = @list_ops.slice(l, end=3)
    ignore(
      w.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          sort_patches.push(ps[i])
        }
      }),
    )
    (l, w, fc, eo)
  })
  assert_eq(s_win.peek_array(), [4, 3, 2])
  assert_eq(full_copy.peek_array(), [1, 4, 3, 2, 5])
  assert_eq(end_only.peek_array(), [1, 4, 3])
  s_src.sort_self(fn(a, b) { a - b })
  assert_eq(s_win.peek_array(), [2, 3, 4])
  assert_eq(full_copy.peek_array(), [1, 2, 3, 4, 5])
  assert_eq(end_only.peek_array(), [1, 2, 3])
  assert_eq(sort_patches.length(), 1)
  match sort_patches[0] {
    @patch.ListPatch::Reorder(info) =>
      assert_eq(info.kind, @patch.ReorderKind::Sort)
    _ => fail("expected shifted Reorder(Sort) patch")
  }

  // Case 4 (has_H && has_T) where prefix before H ALSO shifts: slice(-5, -1) on len 6 -> middle grow splice
  let (ht_src, ht_win, mixed_win) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5, 6])
    let w = @list_ops.slice(l, start=-5, end=-1) // [2, 3, 4, 5]
    let m = @list_ops.slice(l, start=-3, end=5) // [4, 5]
    (l, w, m)
  })
  assert_eq(ht_win.peek_array(), [2, 3, 4, 5])
  assert_eq(mixed_win.peek_array(), [4, 5])
  // Replace index 3 (4) with [30, 31] -> [1, 2, 3, 30, 31, 5, 6], len=7
  // slice(-5, -1) = [2..6) = [3, 30, 31, 5]; slice(-3, 5) = [4..5) = [31]
  ignore(ht_src.splice(3, 1, inserted=[30, 31]))
  assert_eq(ht_win.peek_array(), [3, 30, 31, 5])
  assert_eq(mixed_win.peek_array(), [31])

  // Shrink window to empty and grow back via slice(1, -1)
  let (sh_src, sh_win) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [10, 20, 30, 40])
    let w = @list_ops.slice(l, start=1, end=-1)
    (l, w)
  })
  assert_eq(sh_win.peek_array(), [20, 30])
  ignore(sh_src.splice(1, 2)) // [10, 40] -> slice(1, -1) = []
  assert_eq(sh_win.peek_array(), [])
  ignore(sh_src.pop()) // [10] -> slice(1, -1) = []
  assert_eq(sh_win.peek_array(), [])
  sh_src.push_all([50, 60, 70]) // [10, 50, 60, 70] -> [50, 60]
  assert_eq(sh_win.peek_array(), [50, 60])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
