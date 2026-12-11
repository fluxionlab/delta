///|
struct ScoredItem {
  id : Int32
  score : Int32
}

///|
struct ReactiveScoredItem {
  rid : Int32
  rscore : @core.Atom[Int32]
}

///|
test "filter covers all 5 ListPatch variants with strict source order and non-Eq items" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut pred_runs : Int32 = 0
  let (list, filtered) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [
      { id: 1, score: 1, },
      { id: 2, score: 2, },
      { id: 3, score: 3, },
      { id: 4, score: 4, },
    ])
    let f = @list_ops.filter(l, fn(item) {
      pred_runs += 1
      item.score > 2
    })
    (l, f)
  })
  assert_true(filtered.is_readonly())
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [3, 4])
  assert_eq(pred_runs, 4)

  // SetAt true -> false (+1 call)
  list.set(2, { id: 3, score: 1, })
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [4])
  assert_eq(pred_runs, 5)

  // SetAt false -> false (+1 call, 0 output changes)
  list.set(0, { id: 1, score: 0, })
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [4])
  assert_eq(pred_runs, 6)

  // SetAt false -> true (+1 call)
  list.set(1, { id: 2, score: 5, })
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [2, 4])
  assert_eq(pred_runs, 7)

  // SetAt true -> true (+1 call)
  list.set(1, { id: 20, score: 6, })
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [20, 4])
  assert_eq(pred_runs, 8)

  // Splice append & middle insert maintain strict source order
  ignore(list.splice(4, 0, inserted=[{ id: 0, score: 3, }]))
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [20, 4, 0])
  assert_eq(pred_runs, 9)

  // Insert in middle BEFORE index 3 (id=4): strictly placed between 20 and 4!
  ignore(list.splice(3, 0, inserted=[{ id: 5, score: 3, }]))
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [20, 5, 4, 0])
  assert_eq(pred_runs, 10)

  // Unshift matching item
  list.unshift({ id: 99, score: 9, })
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [99, 20, 5, 4, 0])
  assert_eq(pred_runs, 11)

  // Reorder (swap, reposition, sort_self): 0 predicate calls!
  let runs_before_reorder = pred_runs
  // Current list ids: [99(m), 1(u), 20(m), 3(u), 5(m), 4(m), 0(m)]
  list.swap(0, 6)
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [0, 20, 5, 4, 99])
  assert_eq(pred_runs, runs_before_reorder)

  list.reposition(4, 0)
  // list ids: [5(m), 0(m), 1(u), 20(m), 3(u), 4(m), 99(m)]
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [5, 0, 20, 4, 99])
  assert_eq(pred_runs, runs_before_reorder)

  list.sort_self(fn(a, b) { a.id - b.id })
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [0, 4, 5, 20, 99])
  assert_eq(pred_runs, runs_before_reorder)

  // ReplaceAll
  list.replace_data([{ id: 7, score: 1, }, { id: 8, score: 8, }])
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [8])
  assert_eq(pred_runs, runs_before_reorder + 2)

  // Clear: 0 predicate calls
  list.clear()
  assert_eq(filtered.to_array().map(fn(x) { x.id }), [])
  assert_eq(pred_runs, runs_before_reorder + 2)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "filter 100-item O(|Delta|) call count and zero-noise downstream patch minimality" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let init : Array[Int32] = []
  for i = 0; i < 100; i = i + 1 {
    init.push(i)
  }
  let mut pred_runs : Int32 = 0
  let patches : Array[@patch.ListPatch[Int32]] = []
  let (list, filtered) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, init)
    let f = @list_ops.filter(l, fn(x) {
      pred_runs += 1
      x % 2 == 0
    })
    ignore(
      f.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          patches.push(batch[i])
        }
      }),
    )
    (l, f)
  })
  assert_eq(pred_runs, 100)
  assert_eq(filtered.peek_length(), 50)

  // Push 1 matching item onto 100-item list -> strictly +1 predicate call
  list.push(100)
  assert_eq(pred_runs, 101)
  assert_eq(filtered.peek_length(), 51)
  assert_eq(patches.length(), 1)

  // Push 1 non-matching item -> strictly +1 predicate call, 0 downstream patches!
  list.push(101)
  assert_eq(pred_runs, 102)
  assert_eq(filtered.peek_length(), 51)
  assert_eq(patches.length(), 1)

  // SetAt non-matching -> non-matching: +1 call, 0 downstream patches!
  list.set(1, 103)
  assert_eq(pred_runs, 103)
  assert_eq(patches.length(), 1)

  // SetAt matching -> matching: +1 call, emits SetAt!
  list.set(0, 200)
  assert_eq(pred_runs, 104)
  assert_eq(patches.length(), 2)
  match patches[1] {
    @patch.ListPatch::SetAt(index~, old_value~, new_value~) => {
      assert_eq(index, 0)
      assert_eq(old_value, 0)
      assert_eq(new_value, 200)
    }
    _ => abort("expected SetAt patch")
  }

  // Reorder swapping 2 non-matching items -> 0 predicate calls, 0 downstream patches!
  list.swap(1, 3)
  assert_eq(pred_runs, 104)
  assert_eq(patches.length(), 2)

  // Reorder swapping 2 matching items -> 0 predicate calls, emits Reorder!
  list.swap(0, 2)
  assert_eq(pred_runs, 104)
  assert_eq(patches.length(), 3)
  match patches[2] {
    @patch.ListPatch::Reorder(info) => {
      assert_eq(info.moved_count, 2)
      assert_eq(info.new_index_of(0), Some(1))
      assert_eq(info.new_index_of(1), Some(0))
    }
    _ => abort("expected Reorder patch")
  }
  assert_eq(filtered.peek_at(0), Some(2))
  assert_eq(filtered.peek_at(1), Some(200))

  // Splice deleting only non-matching item -> 0 predicate calls, 0 downstream patches!
  ignore(list.splice(1, 1))
  assert_eq(pred_runs, 104)
  assert_eq(patches.length(), 3)

  // Clear -> 0 predicate calls
  list.clear()
  assert_eq(pred_runs, 104)
  assert_eq(filtered.peek_length(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "filter dynamic predicates: external atom, item-internal atoms, duplicates, and cleanup on removal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // Part 1: External atom threshold + duplicate values
  let standard = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let (nums, fnums) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 3, 2, 3, 4, 1])
    let f = @list_ops.filter(l, fn(x) { x > standard.get() })
    (l, f)
  })
  assert_eq(fnums.to_array(), [3, 3, 4])

  standard.set(3)
  assert_eq(fnums.to_array(), [4])

  standard.set(1)
  assert_eq(fnums.to_array(), [3, 2, 3, 4])

  // Remove first occurrence of duplicate 3 (at source index 1)
  ignore(nums.splice(1, 1))
  assert_eq(fnums.to_array(), [2, 3, 4])

  // Part 2: Item-internal reactive Atom + cleanup verification on removed item
  let cleanups : Array[Int32] = []
  let mut item_pred_runs : Int32 = 0
  let (items, fitems, i1, i2, i3) = root.with_scope(fn() {
    let a : ReactiveScoredItem = { rid: 1, rscore: @core.Atom::new(rt, 0), }
    let b : ReactiveScoredItem = { rid: 2, rscore: @core.Atom::new(rt, 0), }
    let c : ReactiveScoredItem = { rid: 3, rscore: @core.Atom::new(rt, 0), }
    let l : @list.RxList[ReactiveScoredItem] = @list.RxList::empty(rt)
    let f = @list_ops.filter(l, fn(item) {
      item_pred_runs += 1
      rt.on_cleanup(fn() { cleanups.push(item.rid) })
      item.rscore.get() > 3
    })
    (l, f, a, b, c)
  })
  ignore(items.splice(0, 0, inserted=[i1, i2, i3]))
  assert_eq(fitems.to_array().map(fn(x) { x.rid }), [])
  assert_eq(item_pred_runs, 3)

  // Flip out of order (i3 then i1 then i2): strict source order [1, 2, 3]
  i3.rscore.set(5)
  assert_eq(fitems.to_array().map(fn(x) { x.rid }), [3])
  i1.rscore.set(4)
  assert_eq(fitems.to_array().map(fn(x) { x.rid }), [1, 3])
  i2.rscore.set(6)
  assert_eq(fitems.to_array().map(fn(x) { x.rid }), [1, 2, 3])
  assert_eq(item_pred_runs, 6)

  // Remove i2: its item_scope is disposed and subsequent score mutations do 0 runs
  cleanups.clear()
  ignore(items.splice(1, 1))
  assert_eq(fitems.to_array().map(fn(x) { x.rid }), [1, 3])
  assert_eq(cleanups, [2])

  i2.rscore.set(100)
  assert_eq(item_pred_runs, 6)
  assert_eq(fitems.to_array().map(fn(x) { x.rid }), [1, 3])

  // SetAt replaces i1 -> disposes i1's item_scope cleanly
  let i4 : ReactiveScoredItem = root.with_scope(fn() {
    { rid: 4, rscore: @core.Atom::new(rt, 10), }
  })
  cleanups.clear()
  items.set(0, i4)
  assert_eq(cleanups, [1])
  assert_eq(fitems.to_array().map(fn(x) { x.rid }), [4, 3])

  // ReplaceAll disposes old slots [4, 3] and installs [5]
  let i5 : ReactiveScoredItem = root.with_scope(fn() {
    { rid: 5, rscore: @core.Atom::new(rt, 8), }
  })
  cleanups.clear()
  items.replace_data([i5])
  assert_eq(cleanups, [4, 3])
  assert_eq(fitems.to_array().map(fn(x) { x.rid }), [5])

  // Clear disposes remaining slot [5]
  cleanups.clear()
  items.clear()
  assert_eq(cleanups, [5])
  assert_eq(fitems.to_array().map(fn(x) { x.rid }), [])

  // Re-insert and verify root.dispose() triggers slot cleanup once
  items.push(i5)
  cleanups.clear()
  root.dispose()
  assert_eq(cleanups, [5])
  assert_true(rt.diagnostics().is_clean())
}

///|
test "filter R-03: same-batch Splice + Reorder + dynamic atom flip, QueueScheduler, and chained map_with_index" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let threshold = root.with_scope(fn() { @core.Atom::new(rt, 2) })

  // Part 1: Same-batch Splice + Reorder + threshold change + chained map_with_index
  let (list, filtered, mapped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    let f = @list_ops.filter(l, fn(x) { x > threshold.get() })
    let m = @list_ops.map_with_index(f, fn(x, idx, _ctx) { x * 10 + idx.get() })
    (l, f, m)
  })
  assert_eq(filtered.to_array(), [3, 4, 5])
  assert_eq(mapped.to_array(), [30, 41, 52])

  rt.batch(fn() {
    ignore(list.splice(0, 1, inserted=[6])) // [6, 2, 3, 4, 5]
    list.swap(0, 4) // [5, 2, 3, 4, 6]
    threshold.set(3) // keep > 3 => [5, 4, 6]
  })
  assert_eq(filtered.to_array(), [5, 4, 6])
  assert_eq(mapped.to_array(), [50, 41, 62])

  // force_recompute rebuilds cleanly
  filtered.force_recompute()
  assert_eq(filtered.to_array(), [5, 4, 6])
  assert_eq(mapped.to_array(), [50, 41, 62])

  // Part 2: QueueScheduler with both mutation orders
  let q = @core.QueueScheduler::new()
  let q_thresh = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let (qlist, qfilt) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4])
    let f = @list_ops.filter(l, scheduler=q, fn(x) { x > q_thresh.get() })
    (l, f)
  })
  assert_eq(qfilt.to_array(), [3, 4])

  // Atom first, then splice + swap before flush
  q_thresh.set(1)
  ignore(qlist.splice(0, 1)) // [2, 3, 4]
  qlist.swap(0, 2) // [4, 3, 2]
  assert_eq(qfilt.to_array(), [3, 4])

  q.flush()
  assert_eq(qfilt.to_array(), [4, 3, 2])

  // List first, then atom before flush
  qlist.unshift(5) // [5, 4, 3, 2]
  q_thresh.set(3) // keep > 3 => [5, 4]
  assert_eq(qfilt.to_array(), [4, 3, 2])

  q.flush()
  assert_eq(qfilt.to_array(), [5, 4])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "filter R-03: early dispose, re-entrant dispose during multi-item splice, pause_collect_child, and multi-patch batch" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // Part 1: Early filtered.dispose() unsubscribes cleanly
  let mut early_runs : Int32 = 0
  let (src1, filt1) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let f = @list_ops.filter(l, fn(x) {
      early_runs += 1
      x > 1
    })
    (l, f)
  })
  assert_eq(early_runs, 3)
  filt1.dispose()
  assert_false(filt1.is_alive())
  src1.push(4)
  src1.set(0, 10)
  assert_eq(early_runs, 3)

  // Part 2: Re-entrant filtered.dispose() inside multi-item Splice cleanup
  let filt2_ref : Ref[@list.RxList[Int32]?] = Ref(None)
  let cleanups : Array[Int32] = []
  let src2 = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4])
    let f = @list_ops.filter(l, fn(x) {
      rt.on_cleanup(fn() {
        cleanups.push(x)
        if x == 2 {
          match filt2_ref.val {
            Some(target) => target.dispose()
            None => ()
          }
        }
      })
      x % 2 == 0
    })
    filt2_ref.val = Some(f)
    l
  })
  ignore(src2.splice(1, 2))
  assert_false(filt2_ref.val.unwrap().is_alive())
  assert_eq(cleanups.length(), 4)

  // Part 3: pause_collect_child inside filter predicate + multi-patch batch
  let detached : Array[@core.Computed[Int32]] = []
  let base = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let (src3, filt3) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2])
    let f = @list_ops.filter(l, fn(x) {
      rt.pause_collect_child()
      let c = @core.Computed::new(rt, fn() { x + base.get() })
      rt.resume_collect_child()
      detached.push(c)
      x > 1
    })
    (l, f)
  })
  assert_eq(filt3.to_array(), [2])

  rt.batch(fn() {
    src3.push(3)
    src3.clear()
    src3.push_all([4, 1, 5])
  })
  assert_eq(filt3.to_array(), [4, 5])

  root.dispose()
  // Detached computeds survived root disposal until explicitly cleaned
  assert_false(rt.diagnostics().is_clean())
  for i = 0; i < detached.length(); i = i + 1 {
    assert_true(detached[i].is_alive())
    detached[i].dispose()
  }
  assert_true(rt.diagnostics().is_clean())
}

///|
priv struct BenchRow {
  id : Int32
  name : @core.Atom[String]
}

///|
test "filter issue #12: shared query + per-item atom promotion, O(1) per-item update, and merged Splice patches" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let query = root.with_scope(fn() { @core.Atom::new(rt, "") })
  let rows : Array[BenchRow] = root.with_scope(fn() {
    Array::makei(200, fn(i) {
      let tag = if i % 3 == 0 { "match_" } else { "other_" }
      { id: i, name: @core.Atom::new(rt, tag + i.to_string()), }
    })
  })
  let mut pred_calls : Int32 = 0
  let mut map_calls : Int32 = 0
  let delivered_batches : Array[Array[@patch.ListPatch[BenchRow]]] = []
  let (src, filtered, mapped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, rows)
    let f = @list_ops.filter(l, fn(row) {
      pred_calls += 1
      let q = query.get()
      q == "" || row.name.get().has_prefix(q)
    })
    ignore(f.on_change(fn(batch) { delivered_batches.push(batch) }))
    let m = @list_ops.map(f, fn(row) {
      map_calls += 1
      row.id
    })
    (l, f, m)
  })
  assert_eq(pred_calls, 200)
  assert_eq(filtered.peek_length(), 200)
  assert_eq(map_calls, 200)
  // Because `query` was promoted to a shared dep and `q == ""` short-circuits
  // `row.name`, we must NOT hold 200 per-item effects!
  assert_true(rt.diagnostics().active_effects < 20)

  // Keystroke: query = "match_" -> 133 rows stop matching (only i % 3 == 0 survive: 67 rows)
  delivered_batches.clear()
  pred_calls = 0
  map_calls = 0
  query.set("match_")
  assert_eq(pred_calls, 200)
  assert_eq(filtered.peek_length(), 67)
  // Surviving 67 rows were preserved with ZERO re-maps!
  assert_eq(map_calls, 0)
  assert_eq(mapped.peek_length(), 67)
  // Emitted in 1 batch with merged contiguous runs (2 consecutive non-matches merge into 1 Splice!)
  assert_eq(delivered_batches.length(), 1)
  assert_true(delivered_batches[0].length() <= 68)
  // Verify every surviving item matches `i % 3 == 0` in strict order
  for i = 0; i < 67; i = i + 1 {
    assert_eq(filtered.peek_at(i).unwrap().id, i * 3)
    assert_eq(mapped.peek_at(i), Some(i * 3))
  }

  // Per-item mutation while query == "match_": strictly O(1) = 1 predicate call!
  pred_calls = 0
  map_calls = 0
  rows[1].name.set("match_1")
  assert_eq(pred_calls, 1)
  assert_eq(filtered.peek_length(), 68)
  assert_eq(filtered.peek_at(0).unwrap().id, 0)
  assert_eq(filtered.peek_at(1).unwrap().id, 1)
  assert_eq(filtered.peek_at(2).unwrap().id, 3)
  assert_eq(map_calls, 1)

  // Batched per-item flips coalesce into a single pass
  delivered_batches.clear()
  pred_calls = 0
  rt.batch(fn() {
    rows[2].name.set("match_2")
    rows[4].name.set("match_4")
    rows[5].name.set("match_5")
    rows[3].name.set("other_3")
  })
  assert_eq(pred_calls, 4)
  assert_eq(filtered.peek_length(), 70)
  assert_eq(filtered.peek_at(0).unwrap().id, 0)
  assert_eq(filtered.peek_at(1).unwrap().id, 1)
  assert_eq(filtered.peek_at(2).unwrap().id, 2)
  assert_eq(filtered.peek_at(3).unwrap().id, 4)
  assert_eq(filtered.peek_at(4).unwrap().id, 5)
  assert_eq(filtered.peek_at(5).unwrap().id, 6)

  // Clear search: query = "" -> all 200 rows restored; per-item effects on row.name disposed!
  pred_calls = 0
  query.set("")
  assert_eq(pred_calls, 200)
  assert_eq(filtered.peek_length(), 200)
  assert_true(rt.diagnostics().active_effects < 20)
  // Mutating row.name while query == "" triggers 0 predicate calls
  pred_calls = 0
  rows[1].name.set("other_1")
  assert_eq(pred_calls, 0)

  // Clear source releases all slots and unsubscribes shared effect
  src.clear()
  assert_eq(filtered.peek_length(), 0)
  pred_calls = 0
  query.set("match_")
  assert_eq(pred_calls, 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "filter issue #12: shared dep pruning when predicate switches external signals" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mode = root.with_scope(fn() { @core.Atom::new(rt, true) })
  let thresh_a = root.with_scope(fn() { @core.Atom::new(rt, 5) })
  let thresh_b = root.with_scope(fn() { @core.Atom::new(rt, 10) })
  let mut calls : Int32 = 0
  let (_src, filtered) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, Array::makei(20, fn(i) { i }))
    let f = @list_ops.filter(l, fn(x) {
      calls += 1
      if mode.get() {
        x >= thresh_a.get()
      } else {
        x >= thresh_b.get()
      }
    })
    (l, f)
  })
  assert_eq(filtered.peek_length(), 15)
  calls = 0
  mode.set(false)
  assert_eq(calls, 20)
  assert_eq(filtered.peek_length(), 10)
  // `thresh_a` was pruned from shared_deps -> mutating it triggers 0 calls!
  calls = 0
  thresh_a.set(0)
  assert_eq(calls, 0)
  // `thresh_b` is active -> mutating it updates filtered!
  thresh_b.set(15)
  assert_eq(calls, 20)
  assert_eq(filtered.peek_length(), 5)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
