///|
priv struct SpecScored {
  sp_id : Int32
  sp_score : Int32
}

///|
priv struct SpecReactiveScored {
  sr_id : Int32
  sr_score : @core.Atom[Int32]
}

///|
test "spec alignment: map skip_item_effect cleanup, splice(0, max) before_patch, unshift_all cleanups, and block reposition" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 1. rxList.spec.ts:60-78 — dependency-free map via skip_item_effect=true retains zero per-item effects while running cleanups
  let dep_free_cleanups : Array[Int32] = []
  let (l1, m1) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let m = @list_ops.map(l, skip_item_effect=true, fn(item) {
      rt.on_cleanup(fn() { dep_free_cleanups.push(item) })
      item * 2
    })
    (l, m)
  })
  assert_eq(m1.to_array(), [2, 4, 6])
  // Only the single driver effect for m1 exists
  assert_eq(rt.diagnostics().active_effects, 1)

  l1.push_all([4, 5])
  assert_eq(m1.to_array(), [2, 4, 6, 8, 10])
  assert_eq(rt.diagnostics().active_effects, 1)

  ignore(l1.splice(1, 2))
  assert_eq(m1.to_array(), [2, 8, 10])
  assert_eq(dep_free_cleanups, [2, 3])

  // 2. rxList.spec.ts:100-123 — push_all and splice(0, max_i32) preserve before_patch Splice path
  let seen_splices : Array[(Int32, Int32, Array[Int32], Array[Int32])] = []
  let (l2, m2) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2])
    let m = @list_ops.map(
      l,
      skip_item_effect=true,
      before_patch=fn(p) {
        match p {
          @patch.ListPatch::Splice(start~, delete_count~, deleted~, inserted~) =>
            seen_splices.push((start, delete_count, deleted, inserted))
          _ => ()
        }
      },
      fn(item) { item * 2 },
    )
    (l, m)
  })
  l2.push_all([3, 4])
  assert_eq(m2.to_array(), [2, 4, 6, 8])

  let max_i32 : Int32 = 2147483647
  ignore(l2.splice(0, max_i32))
  assert_eq(m2.to_array(), [])
  assert_eq(seen_splices.length(), 2)
  assert_eq(seen_splices[0], (2, 0, [], [3, 4]))
  assert_eq(seen_splices[1], (0, 4, [1, 2, 3, 4], []))

  // 3. rxList.spec.ts:278-312 — map_with_index cleanups across splice + unshift_all + splice
  let inner_cleanups : Array[Int32] = []
  let opt_cleanups : Array[Int32] = []
  let (l3, m3) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let m = @list_ops.map_with_index(
      l,
      on_cleanup=fn(out) { opt_cleanups.push(out) },
      fn(item, _idx, ctx) {
        ctx.on_cleanup(fn() { inner_cleanups.push(item) })
        item * 2
      },
    )
    (l, m)
  })
  assert_eq(m3.to_array(), [2, 4, 6])
  ignore(l3.splice(1, 1))
  assert_eq(m3.to_array(), [2, 6])
  assert_eq(inner_cleanups, [2])
  assert_eq(opt_cleanups, [4])

  l3.unshift_all([0, 1, 2])
  assert_eq(l3.to_array(), [0, 1, 2, 1, 3])
  assert_eq(m3.to_array(), [0, 2, 4, 2, 6])

  ignore(l3.splice(1, 2))
  assert_eq(l3.to_array(), [0, 1, 3])
  assert_eq(m3.to_array(), [0, 2, 6])
  assert_eq(inner_cleanups, [2, 1, 2])
  assert_eq(opt_cleanups, [4, 2, 4])

  // 4. rxList.spec.ts:1254-1270 — head/tail and multi-item block reposition through map_with_index
  let mut block_runs : Int32 = 0
  let (l4, m4) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5, 6])
    let m = @list_ops.map_with_index(l, fn(item, idx, _ctx) {
      block_runs += 1
      item * 10 + idx.get()
    })
    (l, m)
  })
  assert_eq(m4.to_array(), [10, 21, 32, 43, 54, 65])
  assert_eq(block_runs, 6)

  // Move block [2, 3] (indices 1..3) to index 4 -> [1, 4, 5, 6, 2, 3]; index 0 stays fixed -> +5 runs
  l4.reposition(1, 4, limit=2)
  assert_eq(l4.to_array(), [1, 4, 5, 6, 2, 3])
  assert_eq(m4.to_array(), [10, 41, 52, 63, 24, 35])
  assert_eq(block_runs, 11)

  // Move tail block [2, 3] (indices 4..6) to head 0 -> [2, 3, 1, 4, 5, 6]; all 6 indices change -> +6 runs
  l4.reposition(4, 0, limit=2)
  assert_eq(l4.to_array(), [2, 3, 1, 4, 5, 6])
  assert_eq(m4.to_array(), [20, 31, 12, 43, 54, 65])
  assert_eq(block_runs, 17)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "spec alignment: chained derived RxList into list_ops operators (rxList.spec.ts:945)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let show_more = root.with_scope(fn() { @core.Atom::new(rt, false) })

  let (mapped, filtered, sorted, sliced, total, found, fi, has_big, all_pos) = root.with_scope(fn() {
      let base : @list.RxList[Int32] = @list.RxList::derived(
        rt,
        compute=fn(ctx, _writer) {
          ctx.track_atom_fallback(show_more)
          if show_more.peek() {
            [1, 2, 3, 4, 5]
          } else {
            [1, 2, 3]
          }
        },
        apply_patch=fn(_ctx, _writer, _patches : Array[Unit]) {
          @patch.PatchApplyResult::FallbackFullRecompute
        },
      )
      let m = @list_ops.map(base, fn(item) { item * 2 })
      let f = @list_ops.filter(m, fn(x) { x >= 4 })
      let s = @list_ops.to_sorted(f, fn(a, b) { b - a })
      let sl = @list_ops.slice(s, start=0, end=3)
      let sum = @list_ops.reduce_to_atom(sl, 0, fn(acc, x, _i) { acc + x })
      let fnd = @list_ops.find(sl, fn(x) { x > 6 })
      let fidx = @list_ops.find_index(sl, fn(x) { x > 6 })
      let sm = @list_ops.some(sl, fn(x) { x > 6 })
      let ev = @list_ops.every(sl, fn(x) { x > 0 })
      (m, f, s, sl, sum, fnd, fidx, sm, ev)
    },
  )

  assert_eq(mapped.to_array(), [2, 4, 6])
  assert_eq(filtered.to_array(), [4, 6])
  assert_eq(sorted.to_array(), [6, 4])
  assert_eq(sliced.to_array(), [6, 4])
  assert_eq(total.get(), 10)
  assert_eq(found.get(), None)
  assert_eq(fi.get(), -1)
  assert_eq(has_big.get(), false)
  assert_eq(all_pos.get(), true)

  show_more.set(true)
  assert_eq(mapped.to_array(), [2, 4, 6, 8, 10])
  assert_eq(filtered.to_array(), [4, 6, 8, 10])
  assert_eq(sorted.to_array(), [10, 8, 6, 4])
  assert_eq(sliced.to_array(), [10, 8, 6])
  assert_eq(total.get(), 24)
  assert_eq(found.get(), Some(10))
  assert_eq(fi.get(), 0)
  assert_eq(has_big.get(), true)
  assert_eq(all_pos.get(), true)

  show_more.set(false)
  assert_eq(mapped.to_array(), [2, 4, 6])
  assert_eq(sliced.to_array(), [6, 4])
  assert_eq(total.get(), 10)
  assert_eq(found.get(), None)
  assert_eq(fi.get(), -1)
  assert_eq(has_big.get(), false)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "spec alignment: filter with empty list + push, unshift, and suffix splice (rxList.spec.ts:503-610)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // rxList.spec.ts:561-572 — filter with new items pushed onto empty list
  let standard = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let (empty_list, filtered_new) = root.with_scope(fn() {
    let l : @list.RxList[SpecScored] = @list.RxList::empty(rt)
    let f = @list_ops.filter(l, fn(it) { it.sp_score > standard.get() })
    (l, f)
  })
  assert_eq(filtered_new.to_array().map(fn(x) { x.sp_id }), [])
  empty_list.push({ sp_id: 1, sp_score: 1, })
  assert_eq(filtered_new.to_array().map(fn(x) { x.sp_id }), [])
  empty_list.push({ sp_id: 2, sp_score: 3, })
  assert_eq(filtered_new.to_array().map(fn(x) { x.sp_id }), [2])
  empty_list.push({ sp_id: 3, sp_score: 4, })
  assert_eq(filtered_new.to_array().map(fn(x) { x.sp_id }), [2, 3])

  // rxList.spec.ts:598-610 — filter with unshift new item + suffix splice(2, max_i32)
  let (list2, filtered2) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [
      { sp_id: 1, sp_score: 1, },
      { sp_id: 2, sp_score: 2, },
      { sp_id: 3, sp_score: 3, },
      { sp_id: 4, sp_score: 4, },
      { sp_id: 5, sp_score: 5, },
    ])
    let f = @list_ops.filter(l, fn(it) { it.sp_score > 3 })
    (l, f)
  })
  assert_eq(filtered2.to_array().map(fn(x) { x.sp_id }), [4, 5])
  list2.unshift({ sp_id: 6, sp_score: 6, })
  assert_eq(filtered2.to_array().map(fn(x) { x.sp_id }), [6, 4, 5])
  ignore(list2.splice(2, 2147483647))
  assert_eq(filtered2.to_array().map(fn(x) { x.sp_id }), [6])
  ignore(list2.splice(0, 2147483647))
  assert_eq(filtered2.to_array().map(fn(x) { x.sp_id }), [])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "spec alignment: find and some exact static and reactive sequences (rxList.spec.ts:362-405, 713-761)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 1. rxList.spec.ts:362-386 — find static sequence
  let (flist, found) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [
      { sp_id: 1, sp_score: 1, },
      { sp_id: 2, sp_score: 2, },
      { sp_id: 3, sp_score: 3, },
      { sp_id: 4, sp_score: 4, },
    ])
    let f = @list_ops.find(l, fn(it) { it.sp_score > 2 })
    (l, f)
  })
  assert_eq(found.get().map(fn(x) { (x.sp_id, x.sp_score) }), Some((3, 3)))

  flist.set(2, { sp_id: 3, sp_score: 1, })
  assert_eq(found.get().map(fn(x) { (x.sp_id, x.sp_score) }), Some((4, 4)))

  ignore(flist.splice(4, 0, inserted=[{ sp_id: 0, sp_score: 3, }]))
  assert_eq(found.get().map(fn(x) { (x.sp_id, x.sp_score) }), Some((4, 4)))

  ignore(flist.splice(3, 0, inserted=[{ sp_id: 5, sp_score: 3, }]))
  assert_eq(found.get().map(fn(x) { (x.sp_id, x.sp_score) }), Some((5, 3)))

  ignore(flist.splice(2, 2147483647))
  assert_eq(found.get().map(fn(x) { x.sp_id }), None)

  // 2. rxList.spec.ts:388-405 — find with reactive condition
  let mut find_runs : Int32 = 0
  let (rlist, rfound, i1, i2, i3) = root.with_scope(fn() {
    let l : @list.RxList[SpecReactiveScored] = @list.RxList::empty(rt)
    let f = @list_ops.find(l, fn(it) {
      find_runs += 1
      it.sr_score.get() > 2
    })
    let a : SpecReactiveScored = { sr_id: 1, sr_score: @core.Atom::new(rt, 1), }
    let b : SpecReactiveScored = { sr_id: 2, sr_score: @core.Atom::new(rt, 1), }
    let c : SpecReactiveScored = { sr_id: 3, sr_score: @core.Atom::new(rt, 1), }
    (l, f, a, b, c)
  })
  assert_eq(rfound.get().map(fn(x) { x.sr_id }), None)
  ignore(rlist.splice(0, 0, inserted=[i1, i2, i3]))
  assert_eq(rfound.get().map(fn(x) { x.sr_id }), None)
  assert_eq(find_runs, 3)

  i1.sr_score.set(3)
  assert_eq(rfound.get().map(fn(x) { x.sr_id }), Some(1))
  assert_eq(find_runs, 4)

  // Suffix i2 mutating does 0 predicate calls and leaves i1 matched
  i2.sr_score.set(4)
  assert_eq(rfound.get().map(fn(x) { x.sr_id }), Some(1))
  assert_eq(find_runs, 4)

  // 3. rxList.spec.ts:713-737 — some static sequence
  let (slist, any_gt5) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5, 6, 7, 8, 9])
    let s = @list_ops.some(l, fn(i) { i > 5 })
    (l, s)
  })
  assert_eq(any_gt5.get(), true)
  slist.push(4)
  assert_eq(any_gt5.get(), true)
  slist.unshift(6)
  assert_eq(any_gt5.get(), true)
  ignore(slist.shift())
  assert_eq(any_gt5.get(), true)
  ignore(slist.pop())
  assert_eq(any_gt5.get(), true)
  ignore(slist.splice(4, 2147483647))
  assert_eq(any_gt5.get(), false)

  // 4. rxList.spec.ts:739-761 — some with reactive condition
  let (srlist, sr_any, s1, s2, s3) = root.with_scope(fn() {
    let l : @list.RxList[SpecReactiveScored] = @list.RxList::empty(rt)
    let s = @list_ops.some(l, fn(it) { it.sr_score.get() > 5 })
    let a : SpecReactiveScored = { sr_id: 1, sr_score: @core.Atom::new(rt, 1), }
    let b : SpecReactiveScored = { sr_id: 2, sr_score: @core.Atom::new(rt, 1), }
    let c : SpecReactiveScored = { sr_id: 3, sr_score: @core.Atom::new(rt, 1), }
    (l, s, a, b, c)
  })
  ignore(srlist.splice(0, 0, inserted=[s1, s2, s3]))
  assert_eq(sr_any.get(), false)

  s1.sr_score.set(6)
  assert_eq(sr_any.get(), true)
  s2.sr_score.set(6)
  assert_eq(sr_any.get(), true)
  s1.sr_score.set(1)
  assert_eq(sr_any.get(), true)
  s2.sr_score.set(1)
  assert_eq(sr_any.get(), false)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "spec alignment: concat with empty list and slice exact overlap/replace sequences (rxList.spec.ts:1375-1560)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // rxList.spec.ts:1375-1383 — concat with an empty list
  let (c1, c2, concated) = root.with_scope(fn() {
    let l1 = @list.RxList::new(rt, ["a", "b"])
    let l2 : @list.RxList[String] = @list.RxList::empty(rt)
    let c = @list_ops.concat(l1, [l2])
    (l1, l2, c)
  })
  ignore(c1)
  assert_eq(concated.to_array(), ["a", "b"])
  c2.push("c")
  assert_eq(concated.to_array(), ["a", "b", "c"])

  // rxList.spec.ts:1409-1425 — simple slice from start index
  let (sl1, s1) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [10, 20, 30, 40, 50])
    (l, @list_ops.slice(l, start=1, end=4))
  })
  assert_eq(s1.to_array(), [20, 30, 40])
  ignore(sl1.splice(2, 1, inserted=[999]))
  assert_eq(s1.to_array(), [20, 999, 40])
  sl1.set(1, 123)
  assert_eq(s1.to_array(), [123, 999, 40])

  // rxList.spec.ts:1429-1453 — slice partial overlap changes
  let (sl2, s2) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    (l, @list_ops.slice(l, start=1, end=3))
  })
  assert_eq(s2.to_array(), [2, 3])
  ignore(sl2.splice(2, 1))
  assert_eq(s2.to_array(), [2, 4])
  ignore(sl2.splice(2, 0, inserted=[99]))
  assert_eq(s2.to_array(), [2, 99])
  sl2.set(4, 1000)
  assert_eq(s2.to_array(), [2, 99])
  sl2.set(2, 1234)
  assert_eq(s2.to_array(), [2, 1234])

  // rxList.spec.ts:1455-1464 — empty slice from out-of-range
  let (sl3, s3) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [10, 20])
    (l, @list_ops.slice(l, start=5, end=10))
  })
  assert_eq(s3.to_array(), [])
  sl3.push(30)
  assert_eq(sl3.to_array(), [10, 20, 30])
  assert_eq(s3.to_array(), [])

  // rxList.spec.ts:1490-1497 — change one item in slice
  let (sl4, s4) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    (l, @list_ops.slice(l, start=1, end=4))
  })
  assert_eq(s4.to_array(), [2, 3, 4])
  sl4.set(2, 999)
  assert_eq(s4.to_array(), [2, 999, 4])

  // rxList.spec.ts:1517-1530 — insert single and multiple in middle of slice
  let (sl5, s5) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    (l, @list_ops.slice(l, start=1, end=4))
  })
  ignore(sl5.splice(2, 0, inserted=[999]))
  assert_eq(s5.to_array(), [2, 999, 3])
  ignore(sl5.splice(3, 0, inserted=[1000, 1001]))
  assert_eq(s5.to_array(), [2, 999, 1000])

  // rxList.spec.ts:1532-1540 — replace half of sliced array
  let (sl6, s6) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    (l, @list_ops.slice(l, start=1, end=4))
  })
  ignore(sl6.splice(2, 2, inserted=[999, 1000]))
  assert_eq(s6.to_array(), [2, 999, 1000])

  // rxList.spec.ts:1542-1550 — replace second half of sliced array
  let (sl7, s7) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    (l, @list_ops.slice(l, start=1, end=4))
  })
  ignore(sl7.splice(3, 2, inserted=[999, 1000]))
  assert_eq(s7.to_array(), [2, 3, 999])

  // rxList.spec.ts:1552-1560 — replace all of sliced array
  let (sl8, s8) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    (l, @list_ops.slice(l, start=1, end=4))
  })
  ignore(sl8.splice(1, 3, inserted=[999, 1000, 1001]))
  assert_eq(s8.to_array(), [999, 1000, 1001])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
