///|
priv struct ReduceEntry {
  r_id : Int32
  r_score : Int32
}

///|
priv struct ReactiveReduceEntry {
  rr_id : Int32
  rr_score : @core.Atom[Int32]
}

///|
priv struct CustomAcc {
  acc_sum : Int32
  acc_tag : Int32
}

///|
test "reduce_to_atom basic reactivity and non-Eq items (rxList.spec.ts alignment)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    @list.RxList::new(rt, [
      { r_id: 1, r_score: 1, },
      { r_id: 2, r_score: 2, },
      { r_id: 3, r_score: 3, },
      { r_id: 4, r_score: 4, },
    ])
  })
  let total = root.with_scope(fn() {
    @list_ops.reduce_to_atom(list, 0, fn(acc, item : ReduceEntry, _idx) {
      acc + item.r_score + item.r_id - item.r_id
    })
  })
  assert_eq(total.get(), 10)

  list.push({ r_id: 5, r_score: 5, })
  assert_eq(total.get(), 15)

  list.unshift({ r_id: 0, r_score: 6, })
  assert_eq(total.get(), 21)

  ignore(list.splice(1, 1))
  assert_eq(total.get(), 20)

  ignore(list.splice(1, 0, inserted=[{ r_id: 99, r_score: 99, }]))
  assert_eq(total.get(), 119)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "reduce_to_atom 100-item tail append O(|delta|) fast path and exact indices" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let initial_items : Array[Int32] = []
  for i = 0; i < 100; i = i + 1 {
    initial_items.push(i + 1)
  }
  let list = root.with_scope(fn() { @list.RxList::new(rt, initial_items) })
  let mut calls : Int32 = 0
  let seen_indices : Array[Int32] = []
  let weighted = root.with_scope(fn() {
    @list_ops.reduce_to_atom(list, 0, fn(acc, item, idx) {
      calls += 1
      seen_indices.push(idx)
      acc + item + idx
    })
  })
  // Initial 100 items: sum(1..100) + sum(0..99) = 5050 + 4950 = 10000
  assert_eq(calls, 100)
  assert_eq(weighted.peek(), 10000)

  // Single push on 100-item list: strictly +1 call with exact index 100
  seen_indices.clear()
  list.push(200)
  assert_eq(calls, 101)
  assert_eq(seen_indices, [100])
  assert_eq(weighted.peek(), 10300)

  // push_all of 3 items: strictly +3 calls with exact indices 101, 102, 103
  seen_indices.clear()
  list.push_all([10, 20, 30])
  assert_eq(calls, 104)
  assert_eq(seen_indices, [101, 102, 103])
  assert_eq(weighted.peek(), 10300 + 10 + 101 + 20 + 102 + 30 + 103)

  // Single-batch multiple appends: strictly +4 calls with exact ascending indices
  seen_indices.clear()
  rt.batch(fn() {
    list.push(1)
    list.push_all([2, 3])
    list.push(4)
  })
  assert_eq(calls, 108)
  assert_eq(seen_indices, [104, 105, 106, 107])
  let expected_final = 10300 +
    10 +
    101 +
    20 +
    102 +
    30 +
    103 +
    1 +
    104 +
    2 +
    105 +
    3 +
    106 +
    4 +
    107
  assert_eq(weighted.peek(), expected_final)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "reduce_to_atom falls back cleanly on delete, non-tail insert, SetAt, Reorder, ReplaceAll, and mixed batches" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() { @list.RxList::new(rt, [10, 20, 30, 40]) })
  let mut calls : Int32 = 0
  let weighted = root.with_scope(fn() {
    @list_ops.reduce_to_atom(list, 0, fn(acc, item, idx) {
      calls += 1
      acc + item * (idx + 1)
    })
  })
  // 10*1 + 20*2 + 30*3 + 40*4 = 300
  assert_eq(weighted.peek(), 300)
  assert_eq(calls, 4)

  // SetAt -> FallbackFullRecompute (4 calls)
  list.set(1, 25)
  assert_eq(weighted.peek(), 10 * 1 + 25 * 2 + 30 * 3 + 40 * 4)
  assert_eq(calls, 8)

  // Reorder (swap) -> FallbackFullRecompute (4 calls)
  list.swap(0, 3)
  assert_eq(weighted.peek(), 220)
  assert_eq(calls, 12)

  // Non-tail insert (unshift) -> FallbackFullRecompute (5 calls)
  list.unshift(5)
  assert_eq(weighted.peek(), 330)
  assert_eq(calls, 17)

  // Delete (pop) -> FallbackFullRecompute (4 calls)
  ignore(list.pop())
  assert_eq(weighted.peek(), 280)
  assert_eq(calls, 21)

  // ReplaceAll -> FallbackFullRecompute (3 calls)
  list.replace_data([1, 2, 3])
  assert_eq(weighted.peek(), 14)
  assert_eq(calls, 24)

  // Mixed batch [push(4), set(0, 10)] validates first, skips incremental fold,
  // and runs exactly one fallback recompute (4 calls, not 1 + 4 = 5).
  rt.batch(fn() {
    list.push(4)
    list.set(0, 10)
  })
  assert_eq(weighted.peek(), 39)
  assert_eq(calls, 28)

  // Subsequent pure push resumes fast path (+1 call)
  list.push(5)
  assert_eq(weighted.peek(), 64)
  assert_eq(calls, 29)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "reduce_to_atom Clear resets to initial with 0 calls and resumes fast path from index 0" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() { @list.RxList::new(rt, [5, 6, 7]) })
  let mut calls : Int32 = 0
  let seen_indices : Array[Int32] = []
  let res = root.with_scope(fn() {
    @list_ops.reduce_to_atom(list, 100, fn(acc, item, idx) {
      calls += 1
      seen_indices.push(idx)
      acc + item + idx * 10
    })
  })
  assert_eq(calls, 3)
  assert_eq(res.peek(), 100 + 5 + 6 + 10 + 7 + 20)

  // Pure Clear: 0 reduce_fn invocations, resets to initial
  seen_indices.clear()
  list.clear()
  assert_eq(calls, 3)
  assert_eq(res.peek(), 100)

  // Append after Clear: starts at index 0 with +1 call
  list.push(9)
  assert_eq(calls, 4)
  assert_eq(seen_indices, [0])
  assert_eq(res.peek(), 109)

  // Same-batch Clear + push + push: 0 calls for cleared state, +2 calls at indices 0, 1
  seen_indices.clear()
  rt.batch(fn() {
    list.push(999)
    list.clear()
    list.push(2)
    list.push(3)
  })
  assert_eq(calls, 6)
  assert_eq(seen_indices, [0, 1])
  assert_eq(res.peek(), 100 + 2 + 3 + 10)

  // Empty source starts at initial with 0 calls
  let empty_list : @list.RxList[Int32] = root.with_scope(fn() {
    @list.RxList::empty(rt)
  })
  let mut empty_calls : Int32 = 0
  let empty_sum = root.with_scope(fn() {
    @list_ops.reduce_to_atom(empty_list, 42, fn(acc, item, idx) {
      empty_calls += 1
      acc + item + idx
    })
  })
  assert_eq(empty_calls, 0)
  assert_eq(empty_sum.peek(), 42)
  empty_list.push(8)
  assert_eq(empty_calls, 1)
  assert_eq(empty_sum.peek(), 50)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "reduce_to_atom and reduce_to_atom_with_eq equality short-circuiting" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3]) })

  // Standard Eq short-circuit: pushing 0 leaves sum unchanged -> 0 downstream notifications
  let sum = root.with_scope(fn() {
    @list_ops.reduce_to_atom(list, 0, fn(acc, item, _idx) { acc + item })
  })
  let sum_events : Array[Int32] = []
  root.with_scope(fn() {
    ignore(@core.autorun(rt, fn() { sum_events.push(sum.get()) }))
  })
  assert_eq(sum_events, [6])
  list.push(0)
  assert_eq(sum_events, [6])
  list.push(4)
  assert_eq(sum_events, [6, 10])

  // Custom eq~ on non-Eq CustomAcc: compare only `acc_sum`, ignore `acc_tag`
  let custom = root.with_scope(fn() {
    @list_ops.reduce_to_atom_with_eq(
      list,
      { acc_sum: 0, acc_tag: 0, },
      eq=fn(a, b) { a.acc_sum == b.acc_sum },
      fn(acc : CustomAcc, item, idx) {
        { acc_sum: acc.acc_sum + item, acc_tag: idx + 1, }
      },
    )
  })
  let custom_events : Array[(Int32, Int32)] = []
  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        let v = custom.get()
        custom_events.push((v.acc_sum, v.acc_tag))
      }),
    )
  })
  assert_eq(custom_events, [(10, 5)])
  // Pushing 0 changes `acc_tag` but preserves `acc_sum` -> custom eq short-circuits
  list.push(0)
  assert_eq(custom_events, [(10, 5)])
  // Pushing 5 changes `acc_sum` -> notifies with updated sum and tag
  list.push(5)
  assert_eq(custom_events, [(10, 5), (15, 7)])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "reduce_to_atom tracks external and item-internal reactive dependencies and cleans on Clear" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let factor = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let i1 : ReactiveReduceEntry = root.with_scope(fn() {
    { rr_id: 1, rr_score: @core.Atom::new(rt, 3), }
  })
  let i2 : ReactiveReduceEntry = root.with_scope(fn() {
    { rr_id: 2, rr_score: @core.Atom::new(rt, 4), }
  })
  let i3 : ReactiveReduceEntry = root.with_scope(fn() {
    { rr_id: 3, rr_score: @core.Atom::new(rt, 5), }
  })
  let list = root.with_scope(fn() { @list.RxList::new(rt, [i1, i2]) })
  let mut calls : Int32 = 0
  let total = root.with_scope(fn() {
    @list_ops.reduce_to_atom(list, 0, fn(
      acc,
      item : ReactiveReduceEntry,
      _idx,
    ) {
      calls += 1
      acc + item.rr_score.get() * factor.get() + item.rr_id - item.rr_id
    })
  })
  assert_eq(total.peek(), 14)
  assert_eq(calls, 2)

  // Tail append i3 tracks i3.rr_score incrementally (+1 call)
  list.push(i3)
  assert_eq(total.peek(), 24)
  assert_eq(calls, 3)

  // Mutating i3.rr_score (added via incremental fast path!) triggers recompute
  i3.rr_score.set(10)
  assert_eq(total.peek(), 34)
  assert_eq(calls, 6)

  // Same-batch list.push + factor.set coalesces into a single full recompute
  let i4 : ReactiveReduceEntry = root.with_scope(fn() {
    { rr_id: 4, rr_score: @core.Atom::new(rt, 1), }
  })
  rt.batch(fn() {
    list.push(i4)
    factor.set(3)
  })
  // (3 + 4 + 10 + 1) * 3 = 54
  assert_eq(total.peek(), 54)
  assert_eq(calls, 10)

  // Clear disposes all watchers: mutating old items/factor causes 0 recomputes
  list.clear()
  assert_eq(total.peek(), 0)
  assert_eq(calls, 10)
  i1.rr_score.set(100)
  factor.set(10)
  assert_eq(calls, 10)
  assert_eq(total.peek(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "reduce_to_atom supports QueueScheduler, outer autorun isolation, early out.dispose(), and disposed source" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()
  let ext = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let list = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3]) })

  // Creating reduce_to_atom inside outer autorun leaks zero dependencies
  let mut outer_runs : Int32 = 0
  let sum_ref : Ref[@core.Atom[Int32]?] = Ref(None)
  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        outer_runs += 1
        let s = @list_ops.reduce_to_atom(list, 0, scheduler=q, fn(
          acc,
          x,
          _idx,
        ) {
          acc + x * ext.get()
        })
        sum_ref.val = Some(s)
      }),
    )
  })
  let sum = sum_ref.val.unwrap()
  assert_eq(outer_runs, 1)
  assert_eq(sum.peek(), 6)

  // Mutations defer until q.flush() and do NOT re-trigger outer autorun
  list.push(4)
  list.push(5)
  assert_eq(sum.peek(), 6)
  assert_eq(outer_runs, 1)
  q.flush()
  assert_eq(sum.peek(), 15)
  assert_eq(outer_runs, 1)

  // External change defers until q.flush()
  ext.set(2)
  assert_eq(sum.peek(), 15)
  q.flush()
  assert_eq(sum.peek(), 30)
  assert_eq(outer_runs, 1)

  // Early out.dispose() does not crash and self-cleans on subsequent mutation
  sum.dispose()
  list.push(100)
  q.flush()
  ext.set(99)
  q.flush()
  assert_eq(outer_runs, 1)

  // Disposed source preserves its snapshot safely and ignores further mutations
  let dead_list = root.with_scope(fn() { @list.RxList::new(rt, [7, 8]) })
  dead_list.dispose()
  let dead_sum = root.with_scope(fn() {
    @list_ops.reduce_to_atom(dead_list, 0, fn(acc, x, _idx) { acc + x })
  })
  assert_eq(dead_sum.peek(), 15)
  dead_list.push(99)
  assert_eq(dead_sum.peek(), 15)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
