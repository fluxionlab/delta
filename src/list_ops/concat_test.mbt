///|
struct ConcatBox {
  cid : Int32
  catom : @core.Atom[Int32]
}

///|
test "concat and concat_all cover 0/empty/multi sources and all 5 ListPatch variants" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches_log : Array[@patch.ListPatch[Int32]] = []
  let (empty_all, list_a, list_b, list_c, combined) = root.with_scope(fn() {
    let ea : @list.RxList[Int32] = @list_ops.concat_all(rt, [])
    let a = @list.RxList::new(rt, [1, 2])
    let b = @list.RxList::new(rt, [3])
    let c = @list.RxList::new(rt, [4, 5])
    let others = [b, c]
    let comb = @list_ops.concat(a, others)
    // Mutating caller's `others` array must not affect `comb`
    others.clear()
    ignore(
      comb.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          patches_log.push(ps[i])
        }
      }),
    )
    (ea, a, b, c, comb)
  })
  assert_true(empty_all.is_readonly())
  assert_eq(empty_all.to_array(), [])
  assert_true(combined.is_readonly())
  assert_eq(combined.to_array(), [1, 2, 3, 4, 5])

  // Splice append to middle source
  list_b.push(30)
  assert_eq(combined.to_array(), [1, 2, 3, 30, 4, 5])

  // Splice in third source
  ignore(list_c.splice(1, 1, inserted=[40, 50]))
  assert_eq(combined.to_array(), [1, 2, 3, 30, 4, 40, 50])

  // SetAt in first source
  list_a.set(0, 10)
  assert_eq(combined.to_array(), [10, 2, 3, 30, 4, 40, 50])

  // Reorder in third source forwards shifted ReorderInfo (offset = 2 + 2 = 4)
  patches_log.clear()
  list_c.swap(0, 2)
  assert_eq(combined.to_array(), [10, 2, 3, 30, 50, 40, 4])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::Reorder(info) => {
      assert_eq(info.kind, @patch.ReorderKind::Swap)
      assert_eq(info.start, Some(4))
      assert_eq(info.new_start, Some(6))
      assert_eq(info.limit, Some(1))
    }
    _ => fail("expected shifted Reorder(Swap) patch")
  }

  // Clear middle source emits localized Splice (leaving a and c untouched)
  patches_log.clear()
  list_b.clear()
  assert_eq(combined.to_array(), [10, 2, 50, 40, 4])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::Splice(start=2, delete_count=2, ..) => ()
    _ => fail("expected localized Splice(2, 2) when clearing middle source")
  }

  // ReplaceAll on middle (currently empty) source inserts at offset 2
  list_b.replace_data([300, 301])
  assert_eq(combined.to_array(), [10, 2, 300, 301, 50, 40, 4])

  // Clear all sources until completely empty -> final clear emits Clear
  list_a.clear()
  list_c.clear()
  patches_log.clear()
  list_b.clear()
  assert_eq(combined.to_array(), [])
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::Clear(_) => ()
    _ => fail("expected Clear when last non-empty source is cleared")
  }

  // Grow back from empty
  list_c.push(99)
  assert_eq(combined.to_array(), [99])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "concat handles duplicate source references (concat(a, [a]) and [a, b, a]) across all patches and batches" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (a, b, dup2, dup3) = root.with_scope(fn() {
    let la = @list.RxList::new(rt, [1, 2])
    let lb = @list.RxList::new(rt, [10])
    let d2 = @list_ops.concat(la, [la])
    let d3 = @list_ops.concat_all(rt, [la, lb, la])
    (la, lb, d2, d3)
  })
  assert_eq(dup2.peek_array(), [1, 2, 1, 2])
  assert_eq(dup3.peek_array(), [1, 2, 10, 1, 2])

  // Push to duplicated source `a`
  a.push(3)
  assert_eq(dup2.peek_array(), [1, 2, 3, 1, 2, 3])
  assert_eq(dup3.peek_array(), [1, 2, 3, 10, 1, 2, 3])

  // SetAt on duplicated source `a`
  a.set(1, 20)
  assert_eq(dup2.peek_array(), [1, 20, 3, 1, 20, 3])
  assert_eq(dup3.peek_array(), [1, 20, 3, 10, 1, 20, 3])

  // Reorder on duplicated source `a`
  a.swap(0, 2)
  assert_eq(dup2.peek_array(), [3, 20, 1, 3, 20, 1])
  assert_eq(dup3.peek_array(), [3, 20, 1, 10, 3, 20, 1])

  // Multi-source same-batch concurrent mutations including duplicated `a`
  rt.batch(fn() {
    a.unshift(0)
    b.push(11)
    ignore(a.splice(2, 1, inserted=[99, 98]))
    b.unshift(9)
    a.reposition(0, 3)
  })
  let ea = a.peek_array()
  let eb = b.peek_array()
  let exp2 : Array[Int32] = []
  let exp3 : Array[Int32] = []
  for i = 0; i < ea.length(); i = i + 1 {
    exp2.push(ea[i])
    exp3.push(ea[i])
  }
  for i = 0; i < eb.length(); i = i + 1 {
    exp3.push(eb[i])
  }
  for i = 0; i < ea.length(); i = i + 1 {
    exp2.push(ea[i])
    exp3.push(ea[i])
  }
  assert_eq(dup2.peek_array(), exp2)
  assert_eq(dup3.peek_array(), exp3)

  // ReplaceAll on duplicated source `a`
  a.replace_data([7, 8])
  assert_eq(dup2.peek_array(), [7, 8, 7, 8])
  assert_eq(dup3.peek_array(), [7, 8, 9, 10, 11, 7, 8])

  // Clear duplicated source `a`
  a.clear()
  assert_eq(dup2.peek_array(), [])
  assert_eq(dup3.peek_array(), [9, 10, 11])

  // Refill `a` after clear
  a.push(42)
  assert_eq(dup2.peek_array(), [42, 42])
  assert_eq(dup3.peek_array(), [42, 9, 10, 11, 42])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "concat 100-item incremental push emits single localized Splice without rebuild" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let init_a : Array[Int32] = []
  let init_b : Array[Int32] = []
  for i = 0; i < 100; i = i + 1 {
    init_a.push(i)
    init_b.push(100 + i)
  }
  let patches_log : Array[@patch.ListPatch[Int32]] = []
  let (a, b, combined) = root.with_scope(fn() {
    let la = @list.RxList::new(rt, init_a)
    let lb = @list.RxList::new(rt, init_b)
    let c = @list_ops.concat(la, [lb])
    ignore(
      c.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          patches_log.push(ps[i])
        }
      }),
    )
    (la, lb, c)
  })
  assert_eq(combined.peek_length(), 200)

  // Push 1 item to b -> single Splice(start=200, delete_count=0, inserted=[999])
  b.push(999)
  assert_eq(combined.peek_length(), 201)
  assert_eq(combined.peek_at(200), Some(999))
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::Splice(start=200, delete_count=0, deleted~, inserted~) => {
      assert_eq(deleted, [])
      assert_eq(inserted, [999])
    }
    _ => fail("expected single localized Splice at index 200")
  }

  // SetAt on a -> single SetAt(index=5)
  patches_log.clear()
  a.set(5, 555)
  assert_eq(combined.peek_at(5), Some(555))
  assert_eq(patches_log.length(), 1)
  match patches_log[0] {
    @patch.ListPatch::SetAt(index=5, old_value=5, new_value=555) => ()
    _ => fail("expected single localized SetAt at index 5")
  }

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "concat supports non-Eq items, QueueScheduler, force_recompute, and early dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let sched = @core.QueueScheduler::new()
  let (a, b, combined) = root.with_scope(fn() {
    let la : @list.RxList[ConcatBox] = @list.RxList::new(rt, [
      { cid: 1, catom: @core.Atom::new(rt, 10), },
    ])
    let lb : @list.RxList[ConcatBox] = @list.RxList::new(rt, [
      { cid: 2, catom: @core.Atom::new(rt, 20), },
    ])
    let c = @list_ops.concat(la, [lb], scheduler=sched)
    (la, lb, c)
  })
  assert_eq(combined.peek_array().map(fn(x) { x.cid }), [1, 2])
  assert_eq(combined.peek_array().map(fn(x) { x.catom.peek() }), [10, 20])

  b.push({ cid: 3, catom: @core.Atom::fixed(30), })
  assert_eq(combined.peek_array().map(fn(x) { x.cid }), [1, 2])
  sched.flush()
  assert_eq(combined.peek_array().map(fn(x) { x.cid }), [1, 2, 3])

  combined.force_recompute()
  sched.flush()
  assert_eq(combined.peek_array().map(fn(x) { x.cid }), [1, 2, 3])

  combined.dispose()
  assert_false(combined.is_alive())
  a.push({ cid: 4, catom: @core.Atom::fixed(40), })
  sched.flush()

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "concat_all handles single-source ReplaceAll, triple-duplicate source, and chained to_sorted+slice+concat pipeline" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // Single-source concat forwards ReplaceAll directly
  let single_patches : Array[@patch.ListPatch[Int32]] = []
  let (s1, c1) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2])
    let c = @list_ops.concat(l, [])
    ignore(
      c.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          single_patches.push(ps[i])
        }
      }),
    )
    (l, c)
  })
  s1.replace_data([9, 8, 7])
  assert_eq(c1.peek_array(), [9, 8, 7])
  assert_eq(single_patches.length(), 1)
  match single_patches[0] {
    @patch.ListPatch::ReplaceAll(..) => ()
    _ => fail("expected ReplaceAll forwarded for single-source concat")
  }

  // Triple duplicate source [a, a, a]
  let (a, triple) = root.with_scope(fn() {
    let la = @list.RxList::new(rt, [1, 2])
    let t = @list_ops.concat_all(rt, [la, la, la])
    (la, t)
  })
  assert_eq(triple.peek_array(), [1, 2, 1, 2, 1, 2])
  a.push(3)
  assert_eq(triple.peek_array(), [1, 2, 3, 1, 2, 3, 1, 2, 3])
  a.reposition(2, 0)
  assert_eq(triple.peek_array(), [3, 1, 2, 3, 1, 2, 3, 1, 2])
  ignore(a.splice(1, 1, inserted=[9, 8]))
  assert_eq(triple.peek_array(), [3, 9, 8, 2, 3, 9, 8, 2, 3, 9, 8, 2])
  a.clear()
  assert_eq(triple.peek_array(), [])

  // Chained pipeline: concat(to_sorted(src1), [slice(src2, start=1, end=-1)])
  let (p1, p2, pipe) = root.with_scope(fn() {
    let l1 = @list.RxList::new(rt, [30, 10, 20])
    let l2 = @list.RxList::new(rt, [100, 200, 300, 400])
    let sorted1 = @list_ops.to_sorted(l1, fn(x, y) { x - y })
    let sliced2 = @list_ops.slice(l2, start=1, end=-1)
    let c = @list_ops.concat(sorted1, [sliced2])
    (l1, l2, c)
  })
  assert_eq(pipe.peek_array(), [10, 20, 30, 200, 300])
  rt.batch(fn() {
    p1.push(15)
    p2.push(500)
    p2.set(2, 333)
  })
  assert_eq(pipe.peek_array(), [10, 15, 20, 30, 200, 333, 400])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
