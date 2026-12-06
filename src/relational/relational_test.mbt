///|
#derive(Eq, Debug)
struct ScoreItem {
  id : Int32
  score : Int32
}

///|
struct DynScoreItem {
  id : Int32
  score : @core.Atom[Int32]
}

///|
struct NonEqBox {
  id : Int32
  tag : String
  counter : @core.Atom[Int32]
}

///|
test "group_by: rxList.spec.ts core scenarios with source order and empty bucket disposal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (list, grouped) : (
    @list.RxList[ScoreItem],
    @map.RxMap[String, @list.RxList[ScoreItem]],
  ) = root.with_scope(fn() {
    let l : @list.RxList[ScoreItem] = @list.RxList::new(rt, [
      { id: 1, score: 1, },
      { id: 2, score: 2, },
      { id: 3, score: 3, },
      { id: 4, score: 4, },
    ])
    let g = @relational.group_by(l, fn(item) {
      if item.score > 2 {
        "high"
      } else {
        "low"
      }
    })
    (l, g)
  })
  assert_true(grouped.is_readonly())
  assert_eq(grouped.keys().peek_array(), ["low", "high"])
  assert_eq(grouped.peek_get("low").unwrap().peek_array(), [
    { id: 1, score: 1, },
    { id: 2, score: 2, },
  ])
  assert_eq(grouped.peek_get("high").unwrap().peek_array(), [
    { id: 3, score: 3, },
    { id: 4, score: 4, },
  ])

  // Explicit index replacement migrates item 3 from high -> low
  list.set(2, { id: 3, score: 1, })
  assert_eq(grouped.peek_get("low").unwrap().peek_array(), [
    { id: 1, score: 1, },
    { id: 2, score: 2, },
    { id: 3, score: 1, },
  ])
  assert_eq(grouped.peek_get("high").unwrap().peek_array(), [
    { id: 4, score: 4, },
  ])

  // Append at index 4
  ignore(list.splice(4, 0, inserted=[{ id: 0, score: 3, }]))
  assert_eq(grouped.peek_get("high").unwrap().peek_array(), [
    { id: 4, score: 4, },
    { id: 0, score: 3, },
  ])

  // Middle splice at index 3 (before id=4 at index 3): strict source order!
  // Source is now: [1, 2, 3(low), 5(high), 4(high), 0(high)]
  ignore(list.splice(3, 0, inserted=[{ id: 5, score: 3, }]))
  assert_eq(grouped.peek_get("low").unwrap().peek_array(), [
    { id: 1, score: 1, },
    { id: 2, score: 2, },
    { id: 3, score: 1, },
  ])
  assert_eq(grouped.peek_get("high").unwrap().peek_array(), [
    { id: 5, score: 3, },
    { id: 4, score: 4, },
    { id: 0, score: 3, },
  ])

  // Deleting from index 2 onwards empties "high" -> bucket removed and disposed immediately
  let high_bucket_ref = grouped.peek_get("high").unwrap()
  let diag_before_empty = rt.diagnostics()
  ignore(list.splice(2, 100))
  assert_eq(grouped.peek_get("low").unwrap().peek_array(), [
    { id: 1, score: 1, },
    { id: 2, score: 2, },
  ])
  assert_false(grouped.peek_has("high"))
  assert_eq(grouped.keys().peek_array(), ["low"])
  assert_false(high_bucket_ref.is_alive())
  assert_true(rt.diagnostics().active_scopes < diag_before_empty.active_scopes)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "group_by: rxList.spec.ts non-exist key reactivity and push/unshift source order" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (list, grouped, high_list) = root.with_scope(fn() {
    let l : @list.RxList[ScoreItem] = @list.RxList::new(rt, [
      { id: 1, score: 1, },
      { id: 2, score: 2, },
      { id: 3, score: 3, },
      { id: 4, score: 4, },
    ])
    let g = @relational.group_by(l, fn(item) {
      if item.score > 4 {
        "high"
      } else {
        "low"
      }
    })
    let hl : @core.Computed[Array[ScoreItem]] = @core.Computed::new(rt, fn() {
      match g.get("high") {
        Some(bucket) => bucket.to_array()
        None => []
      }
    })
    (l, g, hl)
  })
  assert_eq(grouped.keys().peek_array(), ["low"])
  assert_eq(high_list.get(), [])
  list.push({ id: 5, score: 5, })
  assert_eq(grouped.keys().peek_array(), ["low", "high"])
  assert_eq(grouped.peek_get("high").unwrap().peek_array(), [
    { id: 5, score: 5, },
  ])
  assert_eq(high_list.get(), [{ id: 5, score: 5, }])
  list.push({ id: 6, score: 4, })
  let low_arr = grouped.peek_get("low").unwrap().peek_array()
  assert_eq(low_arr[low_arr.length() - 1], { id: 6, score: 4, })
  list.unshift({ id: 7, score: 4, })
  assert_eq(grouped.peek_get("low").unwrap().peek_array()[0], {
    id: 7,
    score: 4,
  })
  list.unshift({ id: 8, score: 5, })
  assert_eq(grouped.peek_get("high").unwrap().peek_array()[0], {
    id: 8,
    score: 5,
  })
  assert_eq(high_list.get(), [{ id: 8, score: 5, }, { id: 5, score: 5, }])
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "group_by: same-key Splice/SetAt preserve bucket identity and dispose old item_scope" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let outer_patch_count : Ref[Int32] = Ref(0)
  let score1 = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let score2 = root.with_scope(fn() { @core.Atom::new(rt, 10) })
  let score3 = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let score4 = root.with_scope(fn() { @core.Atom::new(rt, 3) })
  let (list, grouped) = root.with_scope(fn() {
    let l : @list.RxList[DynScoreItem] = @list.RxList::new(rt, [
      { id: 1, score: score1, },
      { id: 2, score: score2, },
    ])
    let g = @relational.group_by(l, fn(it) {
      if it.score.get() > 5 {
        "high"
      } else {
        "low"
      }
    })
    ignore(g.on_change(fn(ps) { outer_patch_count.val += ps.length() }))
    (l, g)
  })
  let low_bucket = grouped.peek_get("low").unwrap()

  // SetAt with same key ("low"): preserves bucket instance, emits 0 outer MapPatch,
  // AND disposes old item's item_scope so mutating score1 later does NOT touch the bucket!
  list.set(0, { id: 3, score: score3, })
  assert_eq(outer_patch_count.val, 0)
  assert_true(physical_equal(grouped.peek_get("low").unwrap(), low_bucket))
  assert_eq(low_bucket.peek_array().map(fn(x) { x.id }), [3])

  // Mutating disposed old item's score1 must be a complete no-op!
  score1.set(100)
  assert_eq(outer_patch_count.val, 0)
  assert_eq(low_bucket.peek_array().map(fn(x) { x.id }), [3])
  assert_eq(
    grouped.peek_get("high").unwrap().peek_array().map(fn(x) { x.id }),
    [2],
  )

  // Splice replacing the sole item of "low" with another "low" item also preserves bucket identity
  ignore(list.splice(0, 1, inserted=[{ id: 4, score: score4, }]))
  assert_eq(outer_patch_count.val, 0)
  assert_true(physical_equal(grouped.peek_get("low").unwrap(), low_bucket))
  assert_eq(low_bucket.peek_array().map(fn(x) { x.id }), [4])

  // Old score3 was also disposed
  score3.set(999)
  assert_eq(outer_patch_count.val, 0)
  assert_eq(low_bucket.peek_array().map(fn(x) { x.id }), [4])
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "group_by: Reorder calls get_key 0 times, emits 0 MapPatch, forwards induced reorder only to affected buckets" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let key_calls : Ref[Int32] = Ref(0)
  let outer_patches : Ref[Int32] = Ref(0)
  let odd_patches : Array[@patch.ListPatch[Int32]] = []
  let even_patches : Array[@patch.ListPatch[Int32]] = []
  let (list, grouped) = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [1, 2, 3, 4, 5, 6])
    let g = @relational.group_by(l, fn(x) {
      key_calls.val += 1
      if x % 2 == 0 {
        "even"
      } else {
        "odd"
      }
    })
    ignore(g.on_change(fn(ps) { outer_patches.val += ps.length() }))
    ignore(
      g
      .peek_get("odd")
      .unwrap()
      .on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          odd_patches.push(ps[i])
        }
      }),
    )
    ignore(
      g
      .peek_get("even")
      .unwrap()
      .on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          even_patches.push(ps[i])
        }
      }),
    )
    (l, g)
  })
  assert_eq(key_calls.val, 6)

  // Swap index 0 (1, odd) and index 4 (5, odd): only "odd" bucket changes relative order
  list.swap(0, 4)
  assert_eq(key_calls.val, 6)
  assert_eq(outer_patches.val, 0)
  assert_eq(even_patches.length(), 0)
  assert_eq(odd_patches.length(), 1)
  assert_eq(grouped.peek_get("odd").unwrap().peek_array(), [5, 3, 1])
  assert_eq(grouped.peek_get("even").unwrap().peek_array(), [2, 4, 6])

  // Swap index 0 (5, odd) and index 1 (2, even): neither bucket changes relative order!
  list.swap(0, 1)
  assert_eq(key_calls.val, 6)
  assert_eq(outer_patches.val, 0)
  assert_eq(odd_patches.length(), 1)
  assert_eq(even_patches.length(), 0)

  // Full sort ascending: both buckets reorder to [1, 3, 5] and [2, 4, 6] (even unchanged, odd reordered)
  list.sort_self(fn(a, b) { a.compare(b) })
  assert_eq(key_calls.val, 6)
  assert_eq(outer_patches.val, 0)
  assert_eq(grouped.peek_get("odd").unwrap().peek_array(), [1, 3, 5])
  assert_eq(grouped.peek_get("even").unwrap().peek_array(), [2, 4, 6])

  // Full sort descending: both buckets reverse!
  list.sort_self(fn(a, b) { b.compare(a) })
  assert_eq(key_calls.val, 6)
  assert_eq(outer_patches.val, 0)
  assert_eq(grouped.peek_get("odd").unwrap().peek_array(), [5, 3, 1])
  assert_eq(grouped.peek_get("even").unwrap().peek_array(), [6, 4, 2])
  assert_eq(even_patches.length(), 1)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "group_by: Clear, ReplaceAll, duplicates without Eq, dynamic Atom/Computed keys, and same-batch delete+key change" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let s1 = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let s2 = root.with_scope(fn() { @core.Atom::new(rt, 10) })
  let s3 = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let threshold = root.with_scope(fn() { @core.Atom::new(rt, 5) })
  let eff_threshold = root.with_scope(fn() {
    @core.Computed::new(rt, fn() { threshold.get() })
  })
  let key_calls : Ref[Int32] = Ref(0)
  let (list, grouped) = root.with_scope(fn() {
    let l : @list.RxList[DynScoreItem] = @list.RxList::new(rt, [
      { id: 1, score: s1, },
      { id: 2, score: s2, },
      { id: 3, score: s3, },
    ])
    let g = @relational.group_by(l, fn(it) {
      key_calls.val += 1
      if it.score.get() > eff_threshold.get() {
        "high"
      } else {
        "low"
      }
    })
    (l, g)
  })
  assert_eq(key_calls.val, 3)
  assert_eq(grouped.peek_get("low").unwrap().peek_array().map(fn(x) { x.id }), [
    1, 3,
  ])
  assert_eq(
    grouped.peek_get("high").unwrap().peek_array().map(fn(x) { x.id }),
    [2],
  )

  // Dynamic key change on item 1 only: only item 1's get_key re-runs (+1)
  // Item 1 (src_idx=0) must be inserted BEFORE item 2 (src_idx=1) in "high"!
  s1.set(8)
  assert_eq(key_calls.val, 4)
  assert_eq(grouped.peek_get("low").unwrap().peek_array().map(fn(x) { x.id }), [
    3,
  ])
  assert_eq(
    grouped.peek_get("high").unwrap().peek_array().map(fn(x) { x.id }),
    [1, 2],
  )

  // Same-key dynamic change (s1: 8 -> 9, still "high") emits 0 bucket patches
  let high_patches : Ref[Int32] = Ref(0)
  root.with_scope(fn() {
    ignore(
      grouped
      .peek_get("high")
      .unwrap()
      .on_change(fn(ps) { high_patches.val += ps.length() }),
    )
  })
  s1.set(9)
  assert_eq(key_calls.val, 5)
  assert_eq(high_patches.val, 0)

  // Moving last "low" item (id=3) to "high" removes & disposes "low" bucket
  let low_bucket_ref = grouped.peek_get("low").unwrap()
  s3.set(20)
  assert_false(grouped.peek_has("low"))
  assert_false(low_bucket_ref.is_alive())
  assert_eq(
    grouped.peek_get("high").unwrap().peek_array().map(fn(x) { x.id }),
    [1, 2, 3],
  )

  // Changing Computed threshold moves item 1 (score 9 <= 15) and item 2 (score 10 <= 15) back to "low"
  threshold.set(15)
  assert_eq(grouped.peek_get("low").unwrap().peek_array().map(fn(x) { x.id }), [
    1, 2,
  ])
  assert_eq(
    grouped.peek_get("high").unwrap().peek_array().map(fn(x) { x.id }),
    [3],
  )

  // Same batch: delete item 3 (sole "high" item) AND change its dynamic key s3 -> 1
  // main_effect disposes item 3's item_scope before item autorun can migrate it
  rt.batch(fn() {
    s3.set(1)
    ignore(list.pop())
  })
  assert_false(grouped.peek_has("high"))
  assert_eq(grouped.peek_get("low").unwrap().peek_array().map(fn(x) { x.id }), [
    1, 2,
  ])

  // ReplaceAll disposes old buckets and builds new ones
  let old_low = grouped.peek_get("low").unwrap()
  let s4 = root.with_scope(fn() { @core.Atom::new(rt, 100) })
  list.replace_data([{ id: 4, score: s4, }, { id: 4, score: s4, }])
  assert_false(old_low.is_alive())
  assert_false(grouped.peek_has("low"))
  assert_eq(
    grouped.peek_get("high").unwrap().peek_array().map(fn(x) { x.id }),
    [4, 4],
  )

  // Duplicate non-Eq elements: deleting index 0 removes only one copy
  ignore(list.splice(0, 1))
  assert_eq(
    grouped.peek_get("high").unwrap().peek_array().map(fn(x) { x.id }),
    [4],
  )

  // Clear disposes all buckets
  let cur_high = grouped.peek_get("high").unwrap()
  list.clear()
  assert_false(cur_high.is_alive())
  assert_eq(grouped.peek_size(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "group_by: QueueScheduler delayed flush (both orders) and mid-flight dispose zero leak" {
  let rt = @core.Runtime::new()
  let q = @core.QueueScheduler::new()
  let root = rt.create_scope()
  let k1 = root.with_scope(fn() { @core.Atom::new(rt, "a") })
  let k2 = root.with_scope(fn() { @core.Atom::new(rt, "b") })
  let (list, grouped) = root.with_scope(fn() {
    let l : @list.RxList[(Int32, @core.Atom[String])] = @list.RxList::new(rt, [
      (1, k1),
      (2, k2),
    ])
    let g = @relational.group_by(l, scheduler=q, fn(pair) { pair.1.get() })
    (l, g)
  })

  // Order 1: key change BEFORE delete, both queued before flush
  k2.set("c")
  ignore(list.pop())
  assert_eq(grouped.peek_size(), 2)
  q.flush()
  assert_eq(grouped.peek_keys(), ["a"])
  assert_false(grouped.peek_has("b"))
  assert_false(grouped.peek_has("c"))

  // Order 2: delete BEFORE key change, both queued before flush
  let k3 = root.with_scope(fn() { @core.Atom::new(rt, "x") })
  list.push((3, k3))
  q.flush()
  assert_eq(grouped.peek_keys(), ["a", "x"])
  ignore(list.pop())
  k3.set("y")
  q.flush()
  assert_eq(grouped.peek_keys(), ["a"])
  assert_false(grouped.peek_has("x"))
  assert_false(grouped.peek_has("y"))

  // Dispose while tasks are pending in QueueScheduler
  k1.set("z")
  list.push((4, k1))
  assert_true(q.pending_count() > 0)
  root.dispose()
  q.flush()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "group_by: N=100 incremental O(|delta|) get_key count invariant" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let key_calls : Ref[Int32] = Ref(0)
  let atoms : Array[@core.Atom[Int32]] = []
  let init : Array[(Int32, @core.Atom[Int32])] = []
  root.with_scope(fn() {
    for i = 0; i < 100; i = i + 1 {
      let a = @core.Atom::new(rt, i % 5)
      atoms.push(a)
      init.push((i, a))
    }
  })
  let (list, grouped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, init)
    let g = @relational.group_by(l, fn(pair) {
      key_calls.val += 1
      pair.1.get()
    })
    (l, g)
  })
  assert_eq(key_calls.val, 100)
  assert_eq(grouped.peek_size(), 5)

  // Push 1 item: strictly +1 get_key call
  let extra = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  list.push((100, extra))
  assert_eq(key_calls.val, 101)
  assert_eq(grouped.peek_get(2).unwrap().peek_length(), 21)

  // Delete 1 item: strictly +0 get_key calls
  ignore(list.splice(50, 1))
  assert_eq(key_calls.val, 101)

  // Reorder: strictly +0 get_key calls
  list.swap(0, 99)
  assert_eq(key_calls.val, 101)

  // Dynamic key change on 1 item: strictly +1 get_key call
  atoms[1].set(99)
  assert_eq(key_calls.val, 102)
  assert_eq(grouped.peek_get(99).unwrap().peek_length(), 1)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "index_by: rxList.spec.ts core scenarios, in-place same-key Update, and 0-call delete/reorder" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let key_calls : Ref[Int32] = Ref(0)
  let patches : Array[@patch.MapPatch[Int32, ScoreItem]] = []
  let (list, indexed) = root.with_scope(fn() {
    let l : @list.RxList[ScoreItem] = @list.RxList::new(rt, [
      { id: 1, score: 1, },
      { id: 2, score: 2, },
      { id: 3, score: 3, },
      { id: 4, score: 4, },
    ])
    let m = @relational.index_by(l, fn(item) {
      key_calls.val += 1
      item.id
    })
    ignore(
      m.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          patches.push(ps[i])
        }
      }),
    )
    (l, m)
  })
  assert_true(indexed.is_readonly())
  assert_eq(key_calls.val, 4)
  assert_eq(indexed.entries().peek_array(), [
    (1, { id: 1, score: 1, }),
    (2, { id: 2, score: 2, }),
    (3, { id: 3, score: 3, }),
    (4, { id: 4, score: 4, }),
  ])

  // D-03 improvement: same-key SetAt emits single in-place MapPatch::Update (preserves key order, 1 get_key call)
  list.set(2, { id: 3, score: 1, })
  assert_eq(key_calls.val, 5)
  assert_eq(patches.length(), 1)
  assert_eq(
    patches[0],
    @patch.MapPatch::Update(key=3, old_value={ id: 3, score: 3, }, new_value={
      id: 3,
      score: 1,
    }),
  )
  assert_eq(indexed.entries().peek_array(), [
    (1, { id: 1, score: 1, }),
    (2, { id: 2, score: 2, }),
    (3, { id: 3, score: 1, }),
    (4, { id: 4, score: 4, }),
  ])

  // Different-key SetAt deletes old key and adds new key (1 get_key call)
  list.set(2, { id: 30, score: 1, })
  assert_eq(key_calls.val, 6)
  assert_false(indexed.peek_has(3))
  assert_eq(indexed.peek_get(30), Some({ id: 30, score: 1, }))

  // Splice insert at end and middle
  ignore(list.splice(4, 0, inserted=[{ id: 0, score: 3, }]))
  ignore(list.splice(3, 0, inserted=[{ id: 5, score: 3, }]))
  assert_eq(key_calls.val, 8)
  assert_eq(indexed.peek_size(), 6)

  // Splice replacing same key in-place emits single Update (0 Delete/Add)
  let before_same_splice = patches.length()
  ignore(list.splice(0, 1, inserted=[{ id: 1, score: 99, }]))
  assert_eq(key_calls.val, 9)
  assert_eq(patches.length(), before_same_splice + 1)
  assert_eq(
    patches[before_same_splice],
    @patch.MapPatch::Update(key=1, old_value={ id: 1, score: 1, }, new_value={
      id: 1,
      score: 99,
    }),
  )
  assert_eq(indexed.keys().peek_array()[0], 1)

  // Reorder: 0 get_key calls, 0 MapPatch!
  let before_reorder = patches.length()
  list.swap(0, 5)
  list.reposition(1, 4)
  list.sort_self(fn(a, b) { a.id.compare(b.id) })
  assert_eq(key_calls.val, 9)
  assert_eq(patches.length(), before_reorder)

  // Delete via splice: 0 get_key calls!
  ignore(list.splice(2, 100))
  assert_eq(key_calls.val, 9)
  assert_eq(indexed.peek_size(), 2)

  // ReplaceAll and Clear
  list.replace_data([{ id: 10, score: 10, }, { id: 20, score: 20, }])
  assert_eq(key_calls.val, 11)
  assert_eq(indexed.entries().peek_array(), [
    (10, { id: 10, score: 10, }),
    (20, { id: 20, score: 20, }),
  ])
  list.clear()
  assert_eq(key_calls.val, 11)
  assert_eq(indexed.peek_size(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "index_by: custom key function, index_by_with_eq non-Eq value, QueueScheduler, and N=100 push" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let c1 = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let c2 = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let updates : Ref[Int32] = Ref(0)
  let (list, map) = root.with_scope(fn() {
    let l : @list.RxList[NonEqBox] = @list.RxList::new(rt, [
      { id: 1, tag: "a", counter: c1, },
      { id: 2, tag: "b", counter: c2, },
    ])
    let m = @relational.index_by_with_eq(l, eq=fn(a, b) { a.tag == b.tag }, fn(
      item,
    ) {
      item.id + 1
    })
    ignore(m.on_change(fn(ps) { updates.val += ps.length() }))
    (l, m)
  })
  assert_eq(map.peek_get(2).unwrap().tag, "a")
  assert_eq(map.peek_get(2).unwrap().counter.peek(), 1)
  assert_eq(map.peek_get(3).unwrap().tag, "b")
  assert_eq(map.peek_get(3).unwrap().counter.peek(), 2)

  // Equal under custom eq short-circuits MapPatch
  list.set(0, { id: 1, tag: "a", counter: c2, })
  assert_eq(updates.val, 0)
  list.set(0, { id: 1, tag: "a2", counter: c2, })
  assert_eq(updates.val, 1)
  assert_eq(map.peek_get(2).unwrap().tag, "a2")
  assert_eq(map.peek_get(2).unwrap().counter.peek(), 2)

  // Scale N=100 + QueueScheduler
  let q = @core.QueueScheduler::new()
  let key_calls : Ref[Int32] = Ref(0)
  let init : Array[Int32] = Array::makei(100, fn(i) { i })
  let (big_list, big_map) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, init)
    let m = @relational.index_by(l, scheduler=q, fn(x) {
      key_calls.val += 1
      x
    })
    (l, m)
  })
  assert_eq(key_calls.val, 100)
  big_list.push(100)
  assert_eq(big_map.peek_size(), 100)
  q.flush()
  assert_eq(key_calls.val, 101)
  assert_eq(big_map.peek_size(), 101)
  assert_eq(big_map.peek_get(100), Some(100))
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic: index_by duplicate key on init" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let _ = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [1, 2, 1])
    @relational.index_by(l, fn(x) { x })
  })
}

///|
test "panic: index_by duplicate key on splice against live key" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [1, 2])
    ignore(@relational.index_by(l, fn(x) { x }))
    l
  })
  list.push(1)
}

///|
test "panic: index_by duplicate key among spliced inserted items" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [1, 2])
    ignore(@relational.index_by(l, fn(x) { x }))
    l
  })
  ignore(list.splice(2, 0, inserted=[3, 3]))
}

///|
test "panic: index_by duplicate key on SetAt" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [1, 2])
    ignore(@relational.index_by(l, fn(x) { x }))
    l
  })
  list.set(1, 1)
}

///|
test "panic: index_by duplicate key on ReplaceAll" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [1, 2])
    ignore(@relational.index_by(l, fn(x) { x }))
    l
  })
  list.replace_data([5, 6, 5])
}

///|
test "to_map_with_eq: rxList.spec.ts list to map with index atom exact map_runs (5 -> 9 -> 11 -> 14)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let map_runs : Ref[Int32] = Ref(0)
  let (list, mapped_entries) = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    let with_idx = @list_ops.map_with_index(l, fn(item, index, _ctx) {
      (item, index)
    })
    let map_with_index = @relational.to_map_with_eq(with_idx, eq=fn(a, b) {
      physical_equal(a, b)
    })
    let entries = map_with_index.entries()
    let mapped = @list_ops.map(entries, fn(pair) {
      map_runs.val += 1
      let (item, idx_atom) = pair
      (item, idx_atom.get())
    })
    (l, mapped)
  })
  assert_eq(mapped_entries.peek_array(), [
    (1, 0),
    (2, 1),
    (3, 2),
    (4, 3),
    (5, 4),
  ])
  assert_eq(map_runs.val, 5)

  // sort descending: middle 3 unchanged -> only 4 items recompute!
  list.sort_self(fn(a, b) { b.compare(a) })
  assert_eq(mapped_entries.peek_array(), [
    (1, 4),
    (2, 3),
    (3, 2),
    (4, 1),
    (5, 0),
  ])
  assert_eq(map_runs.val, 9)

  // swap(1, 3): [5, 4, 3, 2, 1] -> [5, 2, 3, 4, 1], only 2 items recompute!
  list.swap(1, 3)
  assert_eq(map_runs.val, 11)
  assert_eq(mapped_entries.peek_array(), [
    (1, 4),
    (2, 1),
    (3, 2),
    (4, 3),
    (5, 0),
  ])

  // reposition(1, 3): [5, 2, 3, 4, 1] -> [5, 3, 4, 2, 1], only 3 items recompute!
  assert_eq(list.peek_array(), [5, 2, 3, 4, 1])
  list.reposition(1, 3)
  assert_eq(list.peek_array(), [5, 3, 4, 2, 1])
  assert_eq(map_runs.val, 14)
  assert_eq(mapped_entries.peek_array(), [
    (1, 4),
    (2, 3),
    (3, 1),
    (4, 2),
    (5, 0),
  ])
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "to_map & to_map_with_eq: all 5 ListPatch variants, non-Eq Atom[Bool], QueueScheduler, and N=100 push" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches : Array[@patch.MapPatch[String, Int32]] = []
  let (list, map) = root.with_scope(fn() {
    let l : @list.RxList[(String, Int32)] = @list.RxList::new(rt, [
      ("a", 1),
      ("b", 2),
      ("c", 3),
    ])
    let m = @relational.to_map(l)
    ignore(
      m.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          patches.push(ps[i])
        }
      }),
    )
    (l, m)
  })
  assert_true(map.is_readonly())
  assert_eq(map.peek_entries(), [("a", 1), ("b", 2), ("c", 3)])

  // SetAt same key -> single Update, preserves key order
  list.set(1, ("b", 20))
  assert_eq(patches.length(), 1)
  assert_eq(
    patches[0],
    @patch.MapPatch::Update(key="b", old_value=2, new_value=20),
  )
  assert_eq(map.peek_keys(), ["a", "b", "c"])

  // SetAt different key -> Delete + Add
  list.set(1, ("b2", 25))
  assert_false(map.peek_has("b"))
  assert_eq(map.peek_get("b2"), Some(25))

  // Splice same-key replacement -> single Update
  let before = patches.length()
  ignore(list.splice(0, 1, inserted=[("a", 100)]))
  assert_eq(patches.length(), before + 1)
  assert_eq(
    patches[before],
    @patch.MapPatch::Update(key="a", old_value=1, new_value=100),
  )

  // Reorder -> 0 MapPatch
  let before_reorder = patches.length()
  list.swap(0, 2)
  assert_eq(patches.length(), before_reorder)

  // ReplaceAll & Clear
  list.replace_data([("x", 9), ("y", 8)])
  assert_eq(map.peek_entries(), [("x", 9), ("y", 8)])
  list.clear()
  assert_eq(map.peek_size(), 0)

  // Non-Eq Atom[Bool] values (create_selection interop shape)
  let a1 = root.with_scope(fn() { @core.Atom::new(rt, true) })
  let a2 = root.with_scope(fn() { @core.Atom::new(rt, false) })
  let atom_map = root.with_scope(fn() {
    let l : @list.RxList[(Int32, @core.Atom[Bool])] = @list.RxList::new(rt, [
      (1, a1),
      (2, a2),
    ])
    @relational.to_map_with_eq(l, eq=fn(x, y) { physical_equal(x, y) })
  })
  assert_true(atom_map.peek_get(1).unwrap().peek())
  assert_false(atom_map.peek_get(2).unwrap().peek())

  // N=100 incremental push with QueueScheduler
  let q = @core.QueueScheduler::new()
  let add_patches : Ref[Int32] = Ref(0)
  let init : Array[(Int32, Int32)] = Array::makei(100, fn(i) { (i, i * 10) })
  let (big_list, big_map) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, init)
    let m = @relational.to_map(l, scheduler=q)
    ignore(m.on_change(fn(ps) { add_patches.val += ps.length() }))
    (l, m)
  })
  big_list.push((100, 1000))
  assert_eq(add_patches.val, 0)
  q.flush()
  assert_eq(add_patches.val, 1)
  assert_eq(big_map.peek_get(100), Some(1000))
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic: to_map duplicate key on init" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let _ = root.with_scope(fn() {
    let l : @list.RxList[(String, Int32)] = @list.RxList::new(rt, [
      ("a", 1),
      ("a", 2),
    ])
    @relational.to_map(l)
  })
}

///|
test "panic: to_map duplicate key on Splice" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    let l : @list.RxList[(String, Int32)] = @list.RxList::new(rt, [
      ("a", 1),
      ("b", 2),
    ])
    ignore(@relational.to_map(l))
    l
  })
  list.push(("a", 99))
}

///|
test "panic: to_map duplicate key on SetAt" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    let l : @list.RxList[(String, Int32)] = @list.RxList::new(rt, [
      ("a", 1),
      ("b", 2),
    ])
    ignore(@relational.to_map(l))
    l
  })
  list.set(1, ("a", 99))
}

///|
test "panic: to_map duplicate key on ReplaceAll" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list = root.with_scope(fn() {
    let l : @list.RxList[(String, Int32)] = @list.RxList::new(rt, [("a", 1)])
    ignore(@relational.to_map(l))
    l
  })
  list.replace_data([("x", 1), ("y", 2), ("x", 3)])
}

///|
test "to_set: rxList.spec.ts, multiset duplicate counting, net-zero Splice, all 5 patches, QueueScheduler, and N=100" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches : Array[@patch.SetPatch[Int32]] = []
  let (list, set) = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [1, 2, 3])
    let s = @relational.to_set(l)
    ignore(
      s.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          patches.push(ps[i])
        }
      }),
    )
    (l, s)
  })
  assert_true(set.is_readonly())
  assert_eq(set.peek_array(), [1, 2, 3])

  // rxList.spec.ts core assertions
  list.push(4)
  assert_eq(set.peek_array(), [1, 2, 3, 4])
  assert_eq(patches.length(), 1)
  assert_eq(patches[0], @patch.SetPatch::Add(4))
  ignore(list.splice(1, 1))
  assert_eq(set.peek_array(), [1, 3, 4])
  assert_eq(patches.length(), 2)
  assert_eq(patches[1], @patch.SetPatch::Delete(2))

  // Duplicate reference counting: add two more copies of 1 -> 0 SetPatch
  let before_dup = patches.length()
  list.push(1)
  list.unshift(1)
  assert_eq(patches.length(), before_dup)
  assert_true(set.peek_has(1))

  // Delete 1st copy of 1 -> count 3 -> 2 -> 0 SetPatch, still present
  ignore(list.shift())
  assert_eq(patches.length(), before_dup)
  assert_true(set.peek_has(1))

  // Delete 2nd copy of 1 -> count 2 -> 1 -> 0 SetPatch, still present
  ignore(list.pop())
  assert_eq(patches.length(), before_dup)
  assert_true(set.peek_has(1))

  // Delete 3rd (last) copy of 1 -> count 1 -> 0 -> SetPatch::Delete(1)
  ignore(list.splice(0, 1))
  assert_eq(patches.length(), before_dup + 1)
  assert_eq(patches[before_dup], @patch.SetPatch::Delete(1))
  assert_false(set.peek_has(1))

  // Net-zero Splice (delete [3, 4], insert [4, 3]) -> 0 SetPatch!
  let before_net_zero = patches.length()
  ignore(list.splice(0, 2, inserted=[4, 3]))
  assert_eq(patches.length(), before_net_zero)
  assert_true(set.peek_has(3))
  assert_true(set.peek_has(4))

  // SetAt: same value -> 0 patch; duplicate value -> 0 patch; unique -> Delete + Add
  list.push(4)
  let before_set = patches.length()
  list.set(0, 4)
  assert_eq(patches.length(), before_set)
  // list is [4, 3, 4]; set(0, 3) -> 4 goes 2->1, 3 goes 1->2 -> 0 SetPatch!
  list.set(0, 3)
  assert_eq(patches.length(), before_set)
  assert_true(set.peek_has(4))
  assert_true(set.peek_has(3))
  // list is [3, 3, 4]; set(2, 9) -> 4 goes 1->0 (Delete 4), 9 goes 0->1 (Add 9)
  list.set(2, 9)
  assert_eq(patches.length(), before_set + 2)
  assert_false(set.peek_has(4))
  assert_true(set.peek_has(9))

  // Reorder -> 0 SetPatch
  let before_reorder = patches.length()
  list.swap(0, 2)
  list.sort_self(fn(a, b) { a.compare(b) })
  assert_eq(patches.length(), before_reorder)

  // ReplaceAll with duplicates preserves accurate counts for subsequent deletes
  list.replace_data([7, 8, 7])
  assert_eq(set.peek_size(), 2)
  assert_true(set.peek_has(7))
  assert_true(set.peek_has(8))
  ignore(list.splice(0, 1))
  assert_true(set.peek_has(7))
  ignore(list.splice(1, 1))
  assert_false(set.peek_has(7))

  // Clear
  list.clear()
  assert_eq(set.peek_size(), 0)

  // Reactive intersection with another RxSet + QueueScheduler + N=100 push
  let q = @core.QueueScheduler::new()
  let big_patches : Ref[Int32] = Ref(0)
  let init : Array[Int32] = Array::makei(100, fn(i) { i })
  let (big_list, big_set, inter) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, init)
    let s = @relational.to_set(l, scheduler=q)
    ignore(s.on_change(fn(ps) { big_patches.val += ps.length() }))
    let selected = @set.RxSet::new(rt, [50, 100])
    let it = selected.intersection(s)
    (l, s, it)
  })
  assert_eq(inter.peek_array(), [50])
  big_list.push(100)
  assert_eq(big_patches.val, 0)
  q.flush()
  assert_eq(big_patches.val, 1)
  assert_true(big_set.peek_has(100))
  assert_eq(inter.peek_size(), 2)
  assert_true(inter.peek_has(50))
  assert_true(inter.peek_has(100))
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "group_by: dynamically created bucket survives deletion of its creator item; mixed-key Splice and SetAt migration" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let k1 = root.with_scope(fn() { @core.Atom::new(rt, "old") })
  let k2 = root.with_scope(fn() { @core.Atom::new(rt, "stay") })
  let (list, grouped) = root.with_scope(fn() {
    let l : @list.RxList[(Int32, @core.Atom[String])] = @list.RxList::new(rt, [
      (1, k1),
      (2, k2),
    ])
    let g = @relational.group_by(l, fn(pair) { pair.1.get() })
    (l, g)
  })

  // Dynamic migration of item 1 creates brand-new bucket "dyn" under eval_scope (NOT item_scope!)
  k1.set("dyn")
  assert_false(grouped.peek_has("old"))
  assert_true(grouped.peek_has("dyn"))
  let dyn_bucket = grouped.peek_get("dyn").unwrap()

  // Push another item into "dyn", then delete item 1 (the creator of "dyn"):
  // "dyn" bucket MUST stay alive and keep item 3!
  let k3 = root.with_scope(fn() { @core.Atom::new(rt, "dyn") })
  list.push((3, k3))
  assert_eq(dyn_bucket.peek_array().map(fn(p) { p.0 }), [1, 3])
  ignore(list.splice(0, 1))
  assert_true(grouped.peek_has("dyn"))
  assert_true(dyn_bucket.is_alive())
  assert_eq(dyn_bucket.peek_array().map(fn(p) { p.0 }), [3])

  // Mixed-key single Splice: source is [(2, "stay"), (3, "dyn")];
  // prepend (0, "dyn") and push (4, "stay"), then splice middle [1..3) with new/same/deleted keys
  let k0 = root.with_scope(fn() { @core.Atom::new(rt, "dyn") })
  let k4 = root.with_scope(fn() { @core.Atom::new(rt, "stay") })
  list.unshift((0, k0))
  list.push((4, k4))
  // Source: [0:dyn, 2:stay, 3:dyn, 4:stay]
  let k5 = root.with_scope(fn() { @core.Atom::new(rt, "fresh") })
  let k6 = root.with_scope(fn() { @core.Atom::new(rt, "dyn") })
  // Replace [2:stay, 3:dyn] with [5:fresh, 6:dyn] -> [0:dyn, 5:fresh, 6:dyn, 4:stay]
  ignore(list.splice(1, 2, inserted=[(5, k5), (6, k6)]))
  assert_eq(grouped.peek_get("dyn").unwrap().peek_array().map(fn(p) { p.0 }), [
    0, 6,
  ])
  assert_eq(
    grouped.peek_get("fresh").unwrap().peek_array().map(fn(p) { p.0 }),
    [5],
  )
  assert_eq(grouped.peek_get("stay").unwrap().peek_array().map(fn(p) { p.0 }), [
    4,
  ])

  // SetAt migrates sole "fresh" item (index 1) into "dyn" at middle position (between 0 and 6)
  // and disposes "fresh" bucket immediately!
  let fresh_bucket = grouped.peek_get("fresh").unwrap()
  let k7 = root.with_scope(fn() { @core.Atom::new(rt, "dyn") })
  list.set(1, (7, k7))
  assert_false(grouped.peek_has("fresh"))
  assert_false(fresh_bucket.is_alive())
  assert_eq(grouped.peek_get("dyn").unwrap().peek_array().map(fn(p) { p.0 }), [
    0, 7, 6,
  ])
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "index_by, to_map, to_set: key-swap Splice slot alignment and partial net-delta Splice" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (kv_list, kv_map, idx_list, idx_map, dup_list, dup_set) = root.with_scope(fn() {
      let kvl : @list.RxList[(String, Int32)] = @list.RxList::new(rt, [
        ("a", 1),
        ("b", 2),
        ("c", 3),
      ])
      let kvm = @relational.to_map(kvl)
      let idxl : @list.RxList[ScoreItem] = @list.RxList::new(rt, [
        { id: 1, score: 10, },
        { id: 2, score: 20, },
      ])
      let idxm = @relational.index_by(idxl, fn(x) { x.id })
      let dl : @list.RxList[Int32] = @list.RxList::new(rt, [1, 1, 2])
      let ds = @relational.to_set(dl)
      (kvl, kvm, idxl, idxm, dl, ds)
    },
  )

  // Swap keys "a" and "b" in a single Splice: slot_keys must align to ["b", "a", "c"]
  ignore(kv_list.splice(0, 2, inserted=[("b", 20), ("a", 10)]))
  assert_eq(kv_map.peek_get("a"), Some(10))
  assert_eq(kv_map.peek_get("b"), Some(20))
  // Subsequent SetAt(0) updates "b" (NOT "a")!
  kv_list.set(0, ("b", 200))
  assert_eq(kv_map.peek_get("b"), Some(200))
  assert_eq(kv_map.peek_get("a"), Some(10))

  // Same key-swap Splice for index_by
  ignore(
    idx_list.splice(0, 2, inserted=[
      { id: 2, score: 200, },
      { id: 1, score: 100, },
    ]),
  )
  assert_eq(idx_map.peek_get(1), Some({ id: 1, score: 100, }))
  assert_eq(idx_map.peek_get(2), Some({ id: 2, score: 200, }))
  idx_list.set(0, { id: 2, score: 222, })
  assert_eq(idx_map.peek_get(2), Some({ id: 2, score: 222, }))
  assert_eq(idx_map.peek_get(1), Some({ id: 1, score: 100, }))

  // to_set: delete 2 copies of 1 + insert 1 copy of 1 (net -1, count 2->1 -> 0 SetPatch),
  // and delete 1 copy of 2 + insert 2 copies of 2 (net +1, count 1->2 -> 0 SetPatch)
  let set_patches : Ref[Int32] = Ref(0)
  root.with_scope(fn() {
    ignore(dup_set.on_change(fn(ps) { set_patches.val += ps.length() }))
  })
  ignore(dup_list.splice(0, 3, inserted=[1, 2, 2]))
  assert_eq(set_patches.val, 0)
  assert_true(dup_set.peek_has(1))
  assert_true(dup_set.peek_has(2))
  // Now delete the single remaining 1 -> SetPatch::Delete(1)
  ignore(dup_list.splice(0, 1))
  assert_eq(set_patches.val, 1)
  assert_false(dup_set.peek_has(1))
  assert_true(dup_set.peek_has(2))
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
