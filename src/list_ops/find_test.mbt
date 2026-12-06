///|
priv struct FindEntry {
  f_id : Int32
  f_score : Int32
}

///|
priv struct ReactiveFindEntry {
  rf_id : Int32
  rf_score : @core.Atom[Int32]
}

///|
test "find_index exact call counts on SetAt and Splice (rxList.spec.ts alignment)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    @list.RxList::new(rt, [
      { f_id: 1, f_score: 1, },
      { f_id: 2, f_score: 2, },
      { f_id: 3, f_score: 3, },
      { f_id: 4, f_score: 4, },
    ])
  })
  let mut runs : Int32 = 0
  let found = root.with_scope(fn() {
    @list_ops.find_index(list, fn(item : FindEntry) {
      runs += 1
      item.f_score > 2
    })
  })
  assert_eq(found.get(), 2)
  assert_eq(runs, 3)

  // Replace matched index 2 with non-matching -> scans 2, then 3
  list.set(2, { f_id: 3, f_score: 1, })
  assert_eq(found.get(), 3)
  assert_eq(runs, 5)

  // Splice strictly after found -> 0 predicate calls
  ignore(list.splice(4, 0, inserted=[{ f_id: 0, f_score: 3, }]))
  assert_eq(found.get(), 3)
  assert_eq(runs, 5)

  // Splice at found -> evaluates inserted item once, short-circuits
  ignore(list.splice(3, 0, inserted=[{ f_id: 5, f_score: 3, }]))
  assert_eq(found.get(), 3)
  assert_eq(runs, 6)

  // Delete from index 2 onwards -> 0 predicate calls, result becomes -1
  ignore(list.splice(2, 100))
  assert_eq(found.get(), -1)
  assert_eq(runs, 6)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "find_index with inner reactive signals exact call counts (rxList.spec.ts alignment)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list : @list.RxList[ReactiveFindEntry] = root.with_scope(fn() {
    @list.RxList::empty(rt)
  })
  let mut runs : Int32 = 0
  let found = root.with_scope(fn() {
    @list_ops.find_index(list, fn(item : ReactiveFindEntry) {
      runs += 1
      item.rf_score.get() > 2
    })
  })
  assert_eq(found.get(), -1)
  assert_eq(runs, 0)

  let i1 : ReactiveFindEntry = root.with_scope(fn() {
    { rf_id: 1, rf_score: @core.Atom::new(rt, 1), }
  })
  let i2 : ReactiveFindEntry = root.with_scope(fn() {
    { rf_id: 2, rf_score: @core.Atom::new(rt, 1), }
  })
  let i3 : ReactiveFindEntry = root.with_scope(fn() {
    { rf_id: 3, rf_score: @core.Atom::new(rt, 1), }
  })
  ignore(list.splice(0, 0, inserted=[i1, i2, i3]))
  assert_eq(runs, 3)
  assert_eq(found.get(), -1)

  // i1 becomes matching -> found = 0, suffix listeners for i2 & i3 disposed
  i1.rf_score.set(3)
  assert_eq(found.get(), 0)
  assert_eq(runs, 4)

  // i2 mutating while found == 0 triggers 0 predicate calls
  i2.rf_score.set(4)
  assert_eq(found.get(), 0)
  assert_eq(runs, 4)

  // i1 stops matching -> re-evaluates i1 (false), scans i2 (true) -> found = 1
  i1.rf_score.set(1)
  assert_eq(found.get(), 1)
  assert_eq(runs, 6)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "find_index with outer reactive signal coalesces and short-circuits in ascending order" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    @list.RxList::new(rt, [
      { f_id: 1, f_score: 10, },
      { f_id: 2, f_score: 20, },
      { f_id: 3, f_score: 30, },
    ])
  })
  let selected = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let mut runs : Int32 = 0
  let found_index = root.with_scope(fn() {
    @list_ops.find_index(list, fn(item : FindEntry) {
      runs += 1
      item.f_id == selected.get()
    })
  })
  assert_eq(found_index.get(), 0)
  assert_eq(runs, 1)

  selected.set(3)
  assert_eq(found_index.get(), 2)
  assert_eq(runs, 4)

  // All 3 prefix candidates dirty simultaneously; ascending scan hits 1 and skips 2
  selected.set(2)
  assert_eq(found_index.get(), 1)
  assert_eq(runs, 6)

  // Same-batch list.push + selected.set coalesces in a single wave
  rt.batch(fn() {
    list.push({ f_id: 4, f_score: 40, })
    selected.set(1)
  })
  assert_eq(found_index.get(), 0)
  // Only index 0 evaluated (+1), index 1 skipped and disposed!
  assert_eq(runs, 7)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "find and find_with_eq are glitch-free, require no T: Eq, and avoid redundant notifications" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    @list.RxList::new(rt, [
      { f_id: 1, f_score: 1, },
      { f_id: 2, f_score: 2, },
      { f_id: 3, f_score: 3, },
      { f_id: 4, f_score: 4, },
    ])
  })
  let found = root.with_scope(fn() {
    @list_ops.find(list, fn(item : FindEntry) { item.f_score > 2 })
  })
  let observed : Array[Int32] = []
  let mut glitch_seen = false
  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        match found.get() {
          Some(item) => {
            if item.f_score <= 2 {
              glitch_seen = true
            }
            observed.push(item.f_id)
          }
          None => observed.push(-1)
        }
      }),
    )
  })
  assert_eq(observed, [3])

  // 1. set(found_idx, non_matching): jumps directly 3 -> 4 with zero glitch
  list.set(2, { f_id: 30, f_score: 1, })
  assert_eq(observed, [3, 4])

  // 2. set(found_idx, matching_new): updates to new matching item at same index
  list.set(3, { f_id: 40, f_score: 9, })
  assert_eq(observed, [3, 4, 40])

  // 3. unshift(non_matching): index shifts 3 -> 4, same matched item -> 0 notifications
  list.unshift({ f_id: 0, f_score: 0, })
  assert_eq(observed, [3, 4, 40])

  // 4. swap strictly before matched index: 0 notifications
  list.swap(0, 1)
  assert_eq(observed, [3, 4, 40])

  // 5. splice deleting before matched index: index shifts 4 -> 3 -> 0 notifications
  ignore(list.splice(0, 1))
  assert_eq(observed, [3, 4, 40])

  // 6. splice deleting matched index: jumps directly to None with zero glitch
  ignore(list.splice(3, 1))
  assert_eq(observed, [3, 4, 40, -1])

  // 7. None -> None stays silent
  list.push({ f_id: 50, f_score: 0, })
  assert_eq(observed, [3, 4, 40, -1])
  assert_false(glitch_seen)

  // 8. find_with_eq short-circuits when SetAt replaces match with equal-id item
  let found_eq = root.with_scope(fn() {
    @list_ops.find_with_eq(
      list,
      eq=fn(a : FindEntry, b : FindEntry) { a.f_id == b.f_id },
      fn(item) { item.f_score > 2 },
    )
  })
  let eq_observed : Array[Int32] = []
  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        match found_eq.get() {
          Some(item) => eq_observed.push(item.f_score)
          None => eq_observed.push(-1)
        }
      }),
    )
  })
  assert_eq(eq_observed, [-1])
  list.push({ f_id: 77, f_score: 5, })
  assert_eq(eq_observed, [-1, 5])
  // Replace with same id (77) but different score (8) -> custom eq short-circuits!
  list.set(list.peek_length() - 1, { f_id: 77, f_score: 8, })
  assert_eq(eq_observed, [-1, 5])
  // Replace with different id (88) -> notifies
  list.set(list.peek_length() - 1, { f_id: 88, f_score: 9, })
  assert_eq(eq_observed, [-1, 5, 9])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "some and every handle empty lists, transitions, reactive signals, and nested RxList" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // Empty list semantics
  let empty : @list.RxList[Int32] = root.with_scope(fn() {
    @list.RxList::empty(rt)
  })
  let empty_some = root.with_scope(fn() {
    @list_ops.some(empty, fn(x) { x > 0 })
  })
  let empty_every = root.with_scope(fn() {
    @list_ops.every(empty, fn(x) { x > 0 })
  })
  assert_eq(empty_some.get(), false)
  assert_eq(empty_every.get(), true)

  // every true -> false -> true (rxList.spec.ts)
  let list1 = root.with_scope(fn() {
    @list.RxList::new(rt, [1, 2, 3, 4, 5, 6, 7, 8, 9])
  })
  let every_gt0 = root.with_scope(fn() {
    @list_ops.every(list1, fn(x) { x > 0 })
  })
  assert_eq(every_gt0.get(), true)
  list1.push(10)
  assert_eq(every_gt0.get(), true)
  list1.unshift(1)
  assert_eq(every_gt0.get(), true)
  list1.unshift(-1)
  assert_eq(every_gt0.get(), false)
  ignore(list1.shift())
  assert_eq(every_gt0.get(), true)

  // every false -> true + short-circuit 0 calls after first mismatch
  let list2 = root.with_scope(fn() {
    @list.RxList::new(rt, [1, 2, 3, 4, 5, 6, 7, 8, 9])
  })
  let mut every_calls : Int32 = 0
  let every_lt5 = root.with_scope(fn() {
    @list_ops.every(list2, fn(x) {
      every_calls += 1
      x < 5
    })
  })
  assert_eq(every_lt5.get(), false)
  assert_eq(every_calls, 5)
  // Mutations after first failing index (4) trigger 0 predicate calls
  list2.push(10)
  ignore(list2.pop())
  list2.set(6, 100)
  assert_eq(every_lt5.get(), false)
  assert_eq(every_calls, 5)
  ignore(list2.splice(1, 0, inserted=[10]))
  assert_eq(every_lt5.get(), false)
  list2.unshift(0)
  assert_eq(every_lt5.get(), false)
  ignore(list2.splice(1, 100))
  assert_eq(every_lt5.get(), true)

  // some with nested RxList (non-Eq elements, rxList.spec.ts)
  let c0 : @list.RxList[Int32] = root.with_scope(fn() {
    @list.RxList::empty(rt)
  })
  let c1 : @list.RxList[Int32] = root.with_scope(fn() {
    @list.RxList::empty(rt)
  })
  let collections = root.with_scope(fn() { @list.RxList::new(rt, [c0, c1]) })
  let not_empty = root.with_scope(fn() {
    @list_ops.some(collections, fn(c) { c.length().get() > 0 })
  })
  assert_eq(not_empty.get(), false)
  c0.push(1)
  assert_eq(not_empty.get(), true)
  ignore(c0.splice(0, 1))
  assert_eq(not_empty.get(), false)
  c1.push(2)
  assert_eq(not_empty.get(), true)
  c1.clear()
  assert_eq(not_empty.get(), false)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "100-item RxList find_index/find/some/every strict O(0) post-match complexity" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let items : Array[Int32] = []
  for i = 0; i < 100; i = i + 1 {
    items.push(i)
  }
  let list = root.with_scope(fn() { @list.RxList::new(rt, items) })
  let mut idx_calls : Int32 = 0
  let mut find_calls : Int32 = 0
  let mut some_calls : Int32 = 0
  let mut every_calls : Int32 = 0
  let fi = root.with_scope(fn() {
    @list_ops.find_index(list, fn(x) {
      idx_calls += 1
      x == 10
    })
  })
  let f = root.with_scope(fn() {
    @list_ops.find(list, fn(x) {
      find_calls += 1
      x == 10
    })
  })
  let s = root.with_scope(fn() {
    @list_ops.some(list, fn(x) {
      some_calls += 1
      x == 10
    })
  })
  let e = root.with_scope(fn() {
    @list_ops.every(list, fn(x) {
      every_calls += 1
      x != 10
    })
  })
  assert_eq(fi.peek(), 10)
  assert_eq(f.peek(), Some(10))
  assert_eq(s.peek(), true)
  assert_eq(e.peek(), false)
  assert_eq(idx_calls, 11)
  assert_eq(find_calls, 11)
  assert_eq(some_calls, 11)
  assert_eq(every_calls, 11)

  // Post-match push, set, splice, swap, reposition: ALL strictly 0 calls!
  list.push(999)
  list.set(50, 10)
  ignore(list.splice(20, 5, inserted=[10, 10, 10]))
  list.swap(30, 80)
  list.reposition(60, 40, limit=3)
  assert_eq(idx_calls, 11)
  assert_eq(find_calls, 11)
  assert_eq(some_calls, 11)
  assert_eq(every_calls, 11)
  assert_eq(fi.peek(), 10)

  // Pre-match unshift of non-matching item: strictly +1 call each!
  list.unshift(-1)
  assert_eq(idx_calls, 12)
  assert_eq(find_calls, 12)
  assert_eq(some_calls, 12)
  assert_eq(every_calls, 12)
  assert_eq(fi.peek(), 11)

  // Pre-match set to matching item at index 0: strictly +1 call each!
  list.set(0, 10)
  assert_eq(idx_calls, 13)
  assert_eq(find_calls, 13)
  assert_eq(some_calls, 13)
  assert_eq(every_calls, 13)
  assert_eq(fi.peek(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "find_engine handles all 5 ListPatch variants including cross-boundary Reorder and mixed batches" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let threshold = root.with_scope(fn() { @core.Atom::new(rt, 50) })
  let list = root.with_scope(fn() {
    @list.RxList::new(rt, [10, 20, 60, 30, 80, 90])
  })
  let mut calls : Int32 = 0
  let fi = root.with_scope(fn() {
    @list_ops.find_index(list, fn(x) {
      calls += 1
      x > threshold.get()
    })
  })
  let f = root.with_scope(fn() {
    @list_ops.find(list, fn(x) { x > threshold.get() })
  })
  assert_eq(fi.peek(), 2)
  assert_eq(f.peek(), Some(60))
  assert_eq(calls, 3)

  // Swap strictly before match (0, 1): 0 predicate calls!
  list.swap(0, 1)
  assert_eq(fi.peek(), 2)
  assert_eq(f.peek(), Some(60))
  assert_eq(calls, 3)

  // Swap matched index 2 with post-match index 4 (80):
  // [20, 10, 80, 30, 60, 90] -> evaluates 80 at index 2 (+1), disposes old 60 at index 4
  list.swap(2, 4)
  assert_eq(fi.peek(), 2)
  assert_eq(f.peek(), Some(80))
  assert_eq(calls, 4)

  // Swap matched index 2 with non-matching post-match index 3 (30):
  // [20, 10, 30, 80, 60, 90] -> evaluates 30 (+1, false), reuses moved slot 80 at index 3 (+0!)
  list.swap(2, 3)
  assert_eq(fi.peek(), 3)
  assert_eq(f.peek(), Some(80))
  assert_eq(calls, 5)

  // sort_self (Reorder): [10, 20, 30, 60, 80, 90] -> found = 3 (60)
  list.sort_self(fn(a, b) { a - b })
  assert_eq(fi.peek(), 3)
  assert_eq(f.peek(), Some(60))

  // Mixed batch: Splice + Reorder + threshold change
  rt.batch(fn() {
    list.unshift(5)
    list.swap(0, 5)
    threshold.set(70)
  })
  // After unshift(5): [5, 10, 20, 30, 60, 80, 90]
  // After swap(0, 5): [80, 10, 20, 30, 60, 5, 90]
  // First > 70 is 80 at index 0!
  assert_eq(fi.peek(), 0)
  assert_eq(f.peek(), Some(80))

  // Clear -> -1 / None
  list.clear()
  assert_eq(fi.peek(), -1)
  assert_eq(f.peek(), None)

  // ReplaceAll -> scans new items
  list.replace_data([1, 2, 100, 200])
  assert_eq(fi.peek(), 2)
  assert_eq(f.peek(), Some(100))

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "find_engine QueueScheduler, outer autorun isolation, early out.dispose(), and disposed source" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()
  let threshold = root.with_scope(fn() { @core.Atom::new(rt, 5) })
  let list = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 10, 20]) })

  // Outer autorun creation leaks zero dependencies
  let mut outer_runs : Int32 = 0
  let fi_ref : Ref[@core.Atom[Int32]?] = Ref(None)
  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        outer_runs += 1
        fi_ref.val = Some(
          @list_ops.find_index(list, scheduler=q, fn(x) { x > threshold.get() }),
        )
      }),
    )
  })
  let fi = fi_ref.val.unwrap()
  assert_eq(outer_runs, 1)
  assert_eq(fi.peek(), 2)

  // Coalesce signal flip + list mutation before flush
  threshold.set(15)
  threshold.set(12)
  list.unshift(100)
  assert_eq(fi.peek(), 2)
  assert_eq(outer_runs, 1)
  q.flush()
  assert_eq(fi.peek(), 0)
  assert_eq(outer_runs, 1)

  // Early out.dispose() self-cleans on reactive signal change (no list mutation)
  fi.dispose()
  threshold.set(1)
  q.flush()
  list.push(500)
  q.flush()
  assert_eq(outer_runs, 1)

  // Early out.dispose() self-cleans on list mutation for `find`
  let f2 = root.with_scope(fn() {
    @list_ops.find(list, fn(x) { x > threshold.get() })
  })
  assert_eq(f2.peek(), Some(100))
  f2.dispose()
  list.set(0, 0)
  threshold.set(999)

  // Disposed source preserves its snapshot safely and ignores further mutations
  let dead = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3]) })
  dead.dispose()
  let dead_fi = root.with_scope(fn() {
    @list_ops.find_index(dead, fn(x) { x > 0 })
  })
  assert_eq(dead_fi.peek(), 0)
  dead.clear()
  assert_eq(dead_fi.peek(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "find_index, find, some, every match linear oracle across 120 deterministic randomized mutations" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let threshold = root.with_scope(fn() { @core.Atom::new(rt, 5) })
  let items : Array[ReactiveFindEntry] = []
  let mut next_id : Int32 = 1
  for i = 0; i < 6; i = i + 1 {
    let rf_score = root.with_scope(fn() { @core.Atom::new(rt, i * 2) })
    items.push({ rf_id: next_id, rf_score, })
    next_id += 1
  }
  let list = root.with_scope(fn() { @list.RxList::new(rt, items) })
  let pred = fn(item : ReactiveFindEntry) -> Bool {
    item.rf_score.get() > threshold.get()
  }
  let fi = root.with_scope(fn() { @list_ops.find_index(list, pred) })
  let f = root.with_scope(fn() { @list_ops.find(list, pred) })
  let s = root.with_scope(fn() { @list_ops.some(list, pred) })
  let e = root.with_scope(fn() { @list_ops.every(list, pred) })

  let check_oracle = fn() -> Unit raise {
    let arr = list.peek_array()
    let th = threshold.peek()
    let mut exp_idx : Int32 = -1
    let mut exp_every = true
    for i = 0; i < arr.length(); i = i + 1 {
      let ok = arr[i].rf_score.peek() > th
      if ok && exp_idx == -1 {
        exp_idx = i
      }
      if !ok {
        exp_every = false
      }
    }
    assert_eq(fi.peek(), exp_idx)
    assert_eq(s.peek(), exp_idx != -1)
    assert_eq(e.peek(), exp_every)
    match (f.peek(), exp_idx) {
      (Some(item), idx) => {
        assert_true(idx >= 0)
        assert_eq(item.rf_id, arr[idx].rf_id)
      }
      (None, idx) => assert_eq(idx, -1)
    }
  }

  check_oracle()
  let mut seed : Int32 = 246353424
  let next_rand = fn() -> Int32 {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff
    seed
  }
  for step = 0; step < 120; step = step + 1 {
    let op = next_rand() % 10
    let len = list.peek_length()
    if op == 0 {
      let sc = next_rand() % 12
      let a = root.with_scope(fn() { @core.Atom::new(rt, sc) })
      list.push({ rf_id: next_id, rf_score: a, })
      next_id += 1
    } else if op == 1 {
      let sc = next_rand() % 12
      let a = root.with_scope(fn() { @core.Atom::new(rt, sc) })
      list.unshift({ rf_id: next_id, rf_score: a, })
      next_id += 1
    } else if op == 2 && len > 0 {
      let idx = next_rand() % len
      let del = next_rand() % 3
      let ins_cnt = next_rand() % 3
      let ins : Array[ReactiveFindEntry] = []
      for _k = 0; _k < ins_cnt; _k = _k + 1 {
        let sc = next_rand() % 12
        let a = root.with_scope(fn() { @core.Atom::new(rt, sc) })
        ins.push({ rf_id: next_id, rf_score: a, })
        next_id += 1
      }
      ignore(list.splice(idx, del, inserted=ins))
    } else if op == 3 && len > 0 {
      let idx = next_rand() % len
      let sc = next_rand() % 12
      let a = root.with_scope(fn() { @core.Atom::new(rt, sc) })
      list.set(idx, { rf_id: next_id, rf_score: a, })
      next_id += 1
    } else if op == 4 && len >= 2 {
      let i = next_rand() % len
      let j = next_rand() % len
      list.swap(i, j)
    } else if op == 5 && len >= 2 {
      let from = next_rand() % len
      let to = next_rand() % len
      list.reposition(from, to)
    } else if op == 6 && len > 0 {
      let idx = next_rand() % len
      let sc = next_rand() % 12
      list.peek_at(idx).unwrap().rf_score.set(sc)
    } else if op == 7 {
      threshold.set(next_rand() % 12)
    } else if op == 8 && len > 0 {
      // Same-batch compound mutation: signal + structural patch
      rt.batch(fn() {
        let idx = next_rand() % len
        list.peek_at(idx).unwrap().rf_score.set(next_rand() % 12)
        if len >= 2 {
          list.swap(0, len - 1)
        }
        threshold.set(next_rand() % 12)
      })
    } else if op == 9 {
      if step % 2 == 0 {
        list.clear()
      } else {
        let fresh : Array[ReactiveFindEntry] = []
        let cnt = next_rand() % 5
        for _k = 0; _k < cnt; _k = _k + 1 {
          let sc = next_rand() % 12
          let a = root.with_scope(fn() { @core.Atom::new(rt, sc) })
          fresh.push({ rf_id: next_id, rf_score: a, })
          next_id += 1
        }
        list.replace_data(fresh)
      }
    }
    check_oracle()
  }

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
