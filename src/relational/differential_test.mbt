///|
struct DiffRng {
  mut state : UInt32
}

///|
fn DiffRng::new(seed : UInt32) -> DiffRng {
  { state: seed, }
}

///|
fn DiffRng::next_u32(self : DiffRng) -> UInt32 {
  self.state = self.state * 1664525U + 1013904223U
  self.state
}

///|
fn DiffRng::next_int(self : DiffRng, bound : Int32) -> Int32 {
  if bound <= 0 {
    0
  } else {
    ((self.next_u32() >> 4) % bound.reinterpret_as_uint()).reinterpret_as_int()
  }
}

///|
struct FuzzGroupItem {
  id : Int32
  key : @core.Atom[Int32]
}

///|
struct FuzzKeyVal {
  key : Int32
  val : Int32
}

///|
#derive(Eq, Debug)
struct FuzzEqItem {
  key : Int32
  val : Int32
}

///|
fn assert_group_by_matches_naive(
  source : @list.RxList[FuzzGroupItem],
  grouped : @map.RxMap[Int32, @list.RxList[FuzzGroupItem]],
) -> Unit raise {
  let items = source.peek_array()
  let expected : Map[Int32, Array[Int32]] = Map([])
  for i = 0; i < items.length(); i = i + 1 {
    let it = items[i]
    let k = it.key.peek()
    match expected.get(k) {
      Some(arr) => arr.push(it.id)
      None => expected.set(k, [it.id])
    }
  }
  assert_eq(grouped.peek_size(), expected.length())
  for k, exp_ids in expected {
    assert_true(grouped.peek_has(k))
    let bucket = grouped.peek_get(k).unwrap()
    assert_true(bucket.is_alive())
    let actual_ids = bucket.peek_array().map(fn(it) { it.id })
    assert_eq(actual_ids, exp_ids)
  }
  // Ensure no empty bucket remains in grouped map
  let actual_keys = grouped.keys().peek_array()
  for i = 0; i < actual_keys.length(); i = i + 1 {
    let k = actual_keys[i]
    assert_true(expected.contains(k))
  }
}

///|
fn run_group_by_fuzz(
  seed : UInt32,
  steps : Int32,
  use_queue : Bool,
) -> Unit raise {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rng = DiffRng::new(seed)
  let next_id : Ref[Int32] = Ref(1)
  let key_calls : Ref[Int32] = Ref(0)
  let q = @core.QueueScheduler::new()
  let make_item = fn(k : Int32) -> FuzzGroupItem {
    let id = next_id.val
    next_id.val += 1
    let atom = root.with_scope(fn() { @core.Atom::new(rt, k) })
    { id, key: atom, }
  }
  let (source, grouped) = root.with_scope(fn() {
    let init : Array[FuzzGroupItem] = [
      make_item(0),
      make_item(1),
      make_item(0),
      make_item(2),
    ]
    let l = @list.RxList::new(rt, init)
    let g = if use_queue {
      @relational.group_by(l, scheduler=q, fn(it) {
        key_calls.val += 1
        it.key.get()
      })
    } else {
      @relational.group_by(l, fn(it) {
        key_calls.val += 1
        it.key.get()
      })
    }
    (l, g)
  })
  assert_group_by_matches_naive(source, grouped)
  for step = 0; step < steps; step = step + 1 {
    let op = rng.next_int(10)
    let len = source.peek_length()
    if op == 0 || op == 1 {
      // Splice: delete 0..3, insert 0..3
      let start = if len == 0 { 0 } else { rng.next_int(len + 1) }
      let max_del = if len - start > 3 { 3 } else { len - start }
      let del_count = if max_del == 0 { 0 } else { rng.next_int(max_del + 1) }
      let ins_count = rng.next_int(4)
      let ins : Array[FuzzGroupItem] = []
      for i = 0; i < ins_count; i = i + 1 {
        ins.push(make_item(rng.next_int(4)))
      }
      ignore(source.splice(start, del_count, inserted=ins))
    } else if op == 2 && len > 0 {
      // SetAt (sometimes same key, sometimes different key)
      let idx = rng.next_int(len)
      let old_k = source.peek_at(idx).unwrap().key.peek()
      let new_k = if rng.next_int(2) == 0 { old_k } else { rng.next_int(4) }
      source.set(idx, make_item(new_k))
    } else if op == 3 && len >= 2 {
      // Reorder: swap / reposition / sort_self (must call get_key 0 times!)
      let before_calls = key_calls.val
      let sub = rng.next_int(3)
      if sub == 0 {
        let a = rng.next_int(len)
        let b = rng.next_int(len)
        source.swap(a, b)
      } else if sub == 1 {
        let from = rng.next_int(len)
        let to = rng.next_int(len)
        source.reposition(from, to)
      } else {
        let dir = rng.next_int(2)
        source.sort_self(fn(x, y) {
          if dir == 0 {
            x.id.compare(y.id)
          } else {
            y.id.compare(x.id)
          }
        })
      }
      if !use_queue {
        assert_eq(key_calls.val, before_calls)
      }
    } else if op == 4 {
      // Clear
      source.clear()
    } else if op == 5 {
      // ReplaceAll
      let n = rng.next_int(6)
      let next_arr : Array[FuzzGroupItem] = []
      for i = 0; i < n; i = i + 1 {
        next_arr.push(make_item(rng.next_int(4)))
      }
      source.replace_data(next_arr)
    } else if (op == 6 || op == 7) && len > 0 {
      // Dynamic key change on live item
      let idx = rng.next_int(len)
      let item = source.peek_at(idx).unwrap()
      item.key.set(rng.next_int(4))
    } else if op == 8 && len > 0 {
      // Concurrent batch: mutate key of an item AND delete/replace/reorder it in same batch
      let idx = rng.next_int(len)
      let target = source.peek_at(idx).unwrap()
      let other_idx = rng.next_int(len)
      let other = source.peek_at(other_idx).unwrap()
      rt.batch(fn() {
        target.key.set(rng.next_int(4))
        other.key.set(rng.next_int(4))
        let mode = rng.next_int(3)
        if mode == 0 {
          ignore(source.splice(idx, 1, inserted=[make_item(rng.next_int(4))]))
        } else if mode == 1 {
          source.set(idx, make_item(rng.next_int(4)))
        } else if len >= 2 {
          source.swap(0, len - 1)
        }
      })
    } else {
      // Concurrent batch: insert + dynamic key change on existing + maybe clear
      rt.batch(fn() {
        if len > 0 {
          source.peek_at(rng.next_int(len)).unwrap().key.set(rng.next_int(4))
        }
        source.push(make_item(rng.next_int(4)))
        if source.peek_length() > 8 {
          ignore(source.splice(0, 3))
        }
      })
    }
    if use_queue {
      // Flush every 1..3 steps to test coalesced deferred execution
      if step % 3 == 2 || step == steps - 1 {
        q.flush()
        assert_group_by_matches_naive(source, grouped)
      }
    } else {
      assert_group_by_matches_naive(source, grouped)
    }
  }
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
fn pick_unused_key(
  rng : DiffRng,
  live : Map[Int32, Unit],
  domain : Int32,
) -> Int32? {
  let start = rng.next_int(domain)
  for off = 0; off < domain; off = off + 1 {
    let cand = (start + off) % domain
    if !live.contains(cand) {
      return Some(cand)
    }
  }
  None
}

///|
fn collect_live_keys_eq(items : Array[FuzzEqItem]) -> Map[Int32, Unit] {
  let m : Map[Int32, Unit] = Map([])
  for i = 0; i < items.length(); i = i + 1 {
    m.set(items[i].key, ())
  }
  m
}

///|
fn assert_index_by_matches_naive(
  source : @list.RxList[FuzzEqItem],
  indexed : @map.RxMap[Int32, FuzzEqItem],
  indexed_eq : @map.RxMap[Int32, FuzzEqItem],
) -> Unit raise {
  let items = source.peek_array()
  assert_eq(indexed.peek_size(), items.length())
  assert_eq(indexed_eq.peek_size(), items.length())
  for i = 0; i < items.length(); i = i + 1 {
    let it = items[i]
    assert_eq(indexed.peek_get(it.key), Some(it))
    assert_eq(indexed_eq.peek_get(it.key), Some(it))
  }
}

///|
fn run_index_by_fuzz(
  seed : UInt32,
  steps : Int32,
  use_queue : Bool,
) -> Unit raise {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rng = DiffRng::new(seed)
  let q = @core.QueueScheduler::new()
  let key_calls : Ref[Int32] = Ref(0)
  let patch_count : Ref[Int32] = Ref(0)
  let domain : Int32 = 20
  let (source, indexed, indexed_eq) = root.with_scope(fn() {
    let l : @list.RxList[FuzzEqItem] = @list.RxList::new(rt, [
      { key: 1, val: 10, },
      { key: 2, val: 20, },
      { key: 3, val: 30, },
    ])
    let m1 = if use_queue {
      @relational.index_by(l, scheduler=q, fn(it) {
        key_calls.val += 1
        it.key
      })
    } else {
      @relational.index_by(l, fn(it) {
        key_calls.val += 1
        it.key
      })
    }
    let m2 = if use_queue {
      @relational.index_by_with_eq(
        l,
        eq=fn(a, b) { a.key == b.key && a.val == b.val },
        scheduler=q,
        fn(it) { it.key },
      )
    } else {
      @relational.index_by_with_eq(
        l,
        eq=fn(a, b) { a.key == b.key && a.val == b.val },
        fn(it) { it.key },
      )
    }
    ignore(m1.on_change(fn(ps) { patch_count.val += ps.length() }))
    (l, m1, m2)
  })
  assert_index_by_matches_naive(source, indexed, indexed_eq)
  for step = 0; step < steps; step = step + 1 {
    let op = rng.next_int(8)
    let arr = source.peek_array()
    let len = arr.length()
    if op == 0 || op == 1 {
      // Splice: delete 0..3, insert 0..3 unique keys (may reuse deleted keys to test same-key / key-swap splice!)
      let start = if len == 0 { 0 } else { rng.next_int(len + 1) }
      let max_del = if len - start > 3 { 3 } else { len - start }
      let del_count = if max_del == 0 { 0 } else { rng.next_int(max_del + 1) }
      let surviving : Map[Int32, Unit] = Map([])
      for i = 0; i < len; i = i + 1 {
        if i < start || i >= start + del_count {
          surviving.set(arr[i].key, ())
        }
      }
      let ins_count = rng.next_int(4)
      let ins : Array[FuzzEqItem] = []
      for i = 0; i < ins_count; i = i + 1 {
        // Sometimes reuse a deleted key for in-place Update / key-swap testing
        if del_count > 0 && rng.next_int(2) == 0 {
          let cand = arr[start + rng.next_int(del_count)].key
          if !surviving.contains(cand) {
            surviving.set(cand, ())
            ins.push({ key: cand, val: rng.next_int(100), })
            continue
          }
        }
        match pick_unused_key(rng, surviving, domain) {
          Some(k) => {
            surviving.set(k, ())
            ins.push({ key: k, val: rng.next_int(100), })
          }
          None => ()
        }
      }
      ignore(source.splice(start, del_count, inserted=ins))
    } else if (op == 2 || op == 3) && len > 0 {
      // SetAt: 50% same key (in-place Update), 50% unused key
      let idx = rng.next_int(len)
      if rng.next_int(2) == 0 {
        source.set(idx, { key: arr[idx].key, val: rng.next_int(100), })
      } else {
        let live = collect_live_keys_eq(arr)
        live.remove(arr[idx].key)
        match pick_unused_key(rng, live, domain) {
          Some(k) => source.set(idx, { key: k, val: rng.next_int(100), })
          None => ()
        }
      }
    } else if op == 4 && len >= 2 {
      // Reorder: must invoke get_key 0 times and emit 0 MapPatches!
      let calls_before = key_calls.val
      let patches_before = patch_count.val
      let sub = rng.next_int(3)
      if sub == 0 {
        source.swap(rng.next_int(len), rng.next_int(len))
      } else if sub == 1 {
        source.reposition(rng.next_int(len), rng.next_int(len))
      } else {
        source.sort_self(fn(a, b) {
          if step % 2 == 0 {
            a.key.compare(b.key)
          } else {
            b.key.compare(a.key)
          }
        })
      }
      if !use_queue {
        assert_eq(key_calls.val, calls_before)
        assert_eq(patch_count.val, patches_before)
      }
    } else if op == 5 {
      // Clear
      source.clear()
    } else if op == 6 {
      // ReplaceAll with unique keys
      let n = rng.next_int(7)
      let used : Map[Int32, Unit] = Map([])
      let next_arr : Array[FuzzEqItem] = []
      for i = 0; i < n; i = i + 1 {
        match pick_unused_key(rng, used, domain) {
          Some(k) => {
            used.set(k, ())
            next_arr.push({ key: k, val: rng.next_int(100), })
          }
          None => ()
        }
      }
      source.replace_data(next_arr)
    } else if len > 0 {
      // Batch: SetAt + delete/push
      rt.batch(fn() {
        let idx = rng.next_int(len)
        source.set(idx, { key: arr[idx].key, val: rng.next_int(100), })
        if len >= 2 {
          source.swap(0, len - 1)
        }
      })
    }
    if use_queue {
      if step % 3 == 2 || step == steps - 1 {
        q.flush()
        assert_index_by_matches_naive(source, indexed, indexed_eq)
      }
    } else {
      assert_index_by_matches_naive(source, indexed, indexed_eq)
    }
  }
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
fn assert_to_map_matches_naive(
  source : @list.RxList[(Int32, Int32)],
  m1 : @map.RxMap[Int32, Int32],
  source_box : @list.RxList[(Int32, FuzzKeyVal)],
  m2 : @map.RxMap[Int32, FuzzKeyVal],
) -> Unit raise {
  let pairs = source.peek_array()
  assert_eq(m1.peek_size(), pairs.length())
  for i = 0; i < pairs.length(); i = i + 1 {
    let (k, v) = pairs[i]
    assert_eq(m1.peek_get(k), Some(v))
  }
  let pairs2 = source_box.peek_array()
  assert_eq(m2.peek_size(), pairs2.length())
  for i = 0; i < pairs2.length(); i = i + 1 {
    let (k, v) = pairs2[i]
    let got = m2.peek_get(k).unwrap()
    assert_eq(got.key, v.key)
    assert_eq(got.val, v.val)
  }
}

///|
fn run_to_map_fuzz(
  seed : UInt32,
  steps : Int32,
  use_queue : Bool,
) -> Unit raise {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rng = DiffRng::new(seed)
  let q = @core.QueueScheduler::new()
  let patch_count : Ref[Int32] = Ref(0)
  let domain : Int32 = 20
  let (source, m1, source_box, m2) = root.with_scope(fn() {
    let l1 : @list.RxList[(Int32, Int32)] = @list.RxList::new(rt, [
      (0, 10),
      (1, 20),
      (2, 30),
    ])
    let l2 : @list.RxList[(Int32, FuzzKeyVal)] = @list.RxList::new(rt, [
      (0, { key: 0, val: 10, }),
      (1, { key: 1, val: 20, }),
      (2, { key: 2, val: 30, }),
    ])
    let map1 = if use_queue {
      @relational.to_map(l1, scheduler=q)
    } else {
      @relational.to_map(l1)
    }
    let map2 = if use_queue {
      @relational.to_map_with_eq(
        l2,
        eq=fn(a, b) { a.key == b.key && a.val == b.val },
        scheduler=q,
      )
    } else {
      @relational.to_map_with_eq(l2, eq=fn(a, b) {
        a.key == b.key && a.val == b.val
      })
    }
    ignore(map1.on_change(fn(ps) { patch_count.val += ps.length() }))
    (l1, map1, l2, map2)
  })
  assert_to_map_matches_naive(source, m1, source_box, m2)
  for step = 0; step < steps; step = step + 1 {
    let op = rng.next_int(7)
    let arr = source.peek_array()
    let len = arr.length()
    if op == 0 || op == 1 {
      let start = if len == 0 { 0 } else { rng.next_int(len + 1) }
      let max_del = if len - start > 3 { 3 } else { len - start }
      let del_count = if max_del == 0 { 0 } else { rng.next_int(max_del + 1) }
      let surviving : Map[Int32, Unit] = Map([])
      for i = 0; i < len; i = i + 1 {
        if i < start || i >= start + del_count {
          surviving.set(arr[i].0, ())
        }
      }
      let ins_count = rng.next_int(4)
      let ins1 : Array[(Int32, Int32)] = []
      let ins2 : Array[(Int32, FuzzKeyVal)] = []
      for i = 0; i < ins_count; i = i + 1 {
        let mut chosen : Int32? = None
        if del_count > 0 && rng.next_int(2) == 0 {
          let cand = arr[start + rng.next_int(del_count)].0
          if !surviving.contains(cand) {
            chosen = Some(cand)
          }
        }
        if chosen is None {
          chosen = pick_unused_key(rng, surviving, domain)
        }
        match chosen {
          Some(k) => {
            surviving.set(k, ())
            let v = rng.next_int(50)
            ins1.push((k, v))
            ins2.push((k, { key: k, val: v, }))
          }
          None => ()
        }
      }
      rt.batch(fn() {
        ignore(source.splice(start, del_count, inserted=ins1))
        ignore(source_box.splice(start, del_count, inserted=ins2))
      })
    } else if op == 2 && len > 0 {
      let idx = rng.next_int(len)
      let v = rng.next_int(50)
      if rng.next_int(2) == 0 {
        let k = arr[idx].0
        rt.batch(fn() {
          source.set(idx, (k, v))
          source_box.set(idx, (k, { key: k, val: v, }))
        })
      } else {
        let live : Map[Int32, Unit] = Map([])
        for i = 0; i < len; i = i + 1 {
          if i != idx {
            live.set(arr[i].0, ())
          }
        }
        match pick_unused_key(rng, live, domain) {
          Some(k) =>
            rt.batch(fn() {
              source.set(idx, (k, v))
              source_box.set(idx, (k, { key: k, val: v, }))
            })
          None => ()
        }
      }
    } else if op == 3 && len >= 2 {
      let before_patches = patch_count.val
      let a = rng.next_int(len)
      let b = rng.next_int(len)
      rt.batch(fn() {
        if step % 2 == 0 {
          source.swap(a, b)
          source_box.swap(a, b)
        } else {
          source.reposition(a, b)
          source_box.reposition(a, b)
        }
      })
      if !use_queue {
        assert_eq(patch_count.val, before_patches)
      }
    } else if op == 4 {
      rt.batch(fn() {
        source.clear()
        source_box.clear()
      })
    } else {
      let n = rng.next_int(7)
      let used : Map[Int32, Unit] = Map([])
      let next1 : Array[(Int32, Int32)] = []
      let next2 : Array[(Int32, FuzzKeyVal)] = []
      for i = 0; i < n; i = i + 1 {
        match pick_unused_key(rng, used, domain) {
          Some(k) => {
            used.set(k, ())
            let v = rng.next_int(50)
            next1.push((k, v))
            next2.push((k, { key: k, val: v, }))
          }
          None => ()
        }
      }
      rt.batch(fn() {
        source.replace_data(next1)
        source_box.replace_data(next2)
      })
    }
    if use_queue {
      if step % 3 == 2 || step == steps - 1 {
        q.flush()
        assert_to_map_matches_naive(source, m1, source_box, m2)
      }
    } else {
      assert_to_map_matches_naive(source, m1, source_box, m2)
    }
  }
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
fn assert_to_set_matches_naive(
  source : @list.RxList[Int32],
  set : @set.RxSet[Int32],
  domain : Int32,
) -> Unit raise {
  let items = source.peek_array()
  let expected : Map[Int32, Unit] = Map([])
  for i = 0; i < items.length(); i = i + 1 {
    expected.set(items[i], ())
  }
  assert_eq(set.peek_size(), expected.length())
  for v = 0; v < domain; v = v + 1 {
    assert_eq(set.peek_has(v), expected.contains(v))
  }
}

///|
fn run_to_set_fuzz(
  seed : UInt32,
  steps : Int32,
  use_queue : Bool,
) -> Unit raise {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rng = DiffRng::new(seed)
  let q = @core.QueueScheduler::new()
  let domain : Int32 = 6
  let patch_count : Ref[Int32] = Ref(0)
  let (source, set) = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [0, 1, 1, 2, 0])
    let s = if use_queue {
      @relational.to_set(l, scheduler=q)
    } else {
      @relational.to_set(l)
    }
    ignore(s.on_change(fn(ps) { patch_count.val += ps.length() }))
    (l, s)
  })
  assert_to_set_matches_naive(source, set, domain)
  for step = 0; step < steps; step = step + 1 {
    let op = rng.next_int(7)
    let len = source.peek_length()
    if op == 0 || op == 1 {
      let start = if len == 0 { 0 } else { rng.next_int(len + 1) }
      let max_del = if len - start > 4 { 4 } else { len - start }
      let del_count = if max_del == 0 { 0 } else { rng.next_int(max_del + 1) }
      let ins_count = rng.next_int(5)
      let ins : Array[Int32] = []
      for i = 0; i < ins_count; i = i + 1 {
        ins.push(rng.next_int(domain))
      }
      ignore(source.splice(start, del_count, inserted=ins))
    } else if op == 2 && len > 0 {
      source.set(rng.next_int(len), rng.next_int(domain))
    } else if op == 3 && len >= 2 {
      let before_patches = patch_count.val
      let sub = rng.next_int(3)
      if sub == 0 {
        source.swap(rng.next_int(len), rng.next_int(len))
      } else if sub == 1 {
        source.reposition(rng.next_int(len), rng.next_int(len))
      } else {
        source.sort_self(fn(a, b) { a.compare(b) })
      }
      if !use_queue {
        assert_eq(patch_count.val, before_patches)
      }
    } else if op == 4 {
      source.clear()
    } else if op == 5 {
      let n = rng.next_int(9)
      let next_arr : Array[Int32] = []
      for i = 0; i < n; i = i + 1 {
        next_arr.push(rng.next_int(domain))
      }
      source.replace_data(next_arr)
    } else {
      // Multi-op batch with net-zero and net-delta duplicates
      rt.batch(fn() {
        let v = rng.next_int(domain)
        source.push(v)
        source.push(v)
        if source.peek_length() >= 2 {
          ignore(source.splice(0, 1))
        }
      })
    }
    if use_queue {
      if step % 3 == 2 || step == steps - 1 {
        q.flush()
        assert_to_set_matches_naive(source, set, domain)
      }
    } else {
      assert_to_set_matches_naive(source, set, domain)
    }
  }
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Spec alignment: rxList.spec.ts:890-928 (indexBy with custom key) + rxMap.spec.ts:105-135 (indexBy keys/values & empty source)
test "rxList/rxMap spec: index_by custom key exact sequence and empty-source keys/values reactivity" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  root.with_scope(() => {
    // 1. rxList.spec.ts:890-928 exact sequence (with D-03 in-place Update order)
    let list : @list.RxList[ScoreItem] = @list.RxList::new(rt, [
      { id: 1, score: 1, },
      { id: 2, score: 2, },
      { id: 3, score: 3, },
      { id: 4, score: 4, },
    ])
    let indexed = @relational.index_by(list, fn(item) { item.id + 1 })
    assert_eq(indexed.entries().peek_array(), [
      (2, { id: 1, score: 1, }),
      (3, { id: 2, score: 2, }),
      (4, { id: 3, score: 3, }),
      (5, { id: 4, score: 4, }),
    ])

    // Explicit same-key update preserves key order (D-03 improvement over data0 delete+set)
    list.set(2, { id: 3, score: 1, })
    assert_eq(indexed.entries().peek_array(), [
      (2, { id: 1, score: 1, }),
      (3, { id: 2, score: 2, }),
      (4, { id: 3, score: 1, }),
      (5, { id: 4, score: 4, }),
    ])

    ignore(list.splice(1, 1, inserted=[{ id: 0, score: 3, }]))
    assert_eq(indexed.entries().peek_array(), [
      (2, { id: 1, score: 1, }),
      (4, { id: 3, score: 1, }),
      (5, { id: 4, score: 4, }),
      (1, { id: 0, score: 3, }),
    ])

    // 2. rxMap.spec.ts:105-113 derived keys() and values() from index_by
    let src2 : @list.RxList[ScoreItem] = @list.RxList::new(rt, [
      { id: 1, score: 1, },
      { id: 2, score: 2, },
      { id: 3, score: 3, },
    ])
    let idx2 = @relational.index_by(src2, fn(item) { item.id })
    assert_eq(idx2.keys().to_array(), [1, 2, 3])
    assert_eq(idx2.values().to_array(), [
      { id: 1, score: 1, },
      { id: 2, score: 2, },
      { id: 3, score: 3, },
    ])

    // 3. rxMap.spec.ts:115-135 derived from index_by with empty source
    let empty_src : @list.RxList[ScoreItem] = @list.RxList::new(rt, [])
    let empty_idx = @relational.index_by(empty_src, fn(item) { item.id })
    let empty_keys = empty_idx.keys()
    let empty_values = empty_idx.values()
    let recomputed : Ref[Int32] = Ref(0)
    let vals_comp = @core.Computed::new(rt, fn() {
      recomputed.val += 1
      empty_values.to_array()
    })
    assert_eq(empty_idx.entries().to_array(), [])
    assert_eq(vals_comp.get(), [])
    assert_eq(recomputed.val, 1)

    ignore(
      empty_src.splice(0, 0, inserted=[
        { id: 1, score: 1, },
        { id: 2, score: 2, },
        { id: 3, score: 3, },
      ]),
    )
    assert_eq(empty_keys.to_array(), [1, 2, 3])
    assert_eq(vals_comp.get(), [
      { id: 1, score: 1, },
      { id: 2, score: 2, },
      { id: 3, score: 3, },
    ])
    assert_eq(recomputed.val, 2)
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Cross-package chain: map_with_index -> to_map_with_eq across Reorder, Splice, SetAt, ReplaceAll, Clear
test "cross-pkg: map_with_index -> to_map_with_eq incremental recomputes across Reorder and Splice" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let map_runs : Ref[Int32] = Ref(0)
  let map_patches : Ref[Int32] = Ref(0)
  let (list, map_with_idx, mapped_entries) = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [10, 20, 30, 40, 50])
    let with_idx = @list_ops.map_with_index(l, fn(item, index, _ctx) {
      (item, index)
    })
    let m = @relational.to_map_with_eq(with_idx, eq=fn(a, b) {
      physical_equal(a, b)
    })
    ignore(m.on_change(fn(ps) { map_patches.val += ps.length() }))
    let entries = m.entries()
    let mapped = @list_ops.map(entries, fn(pair) {
      map_runs.val += 1
      (pair.0, pair.1.get())
    })
    (l, m, mapped)
  })
  assert_eq(map_runs.val, 5)
  assert_eq(map_patches.val, 0)
  assert_eq(mapped_entries.peek_array(), [
    (10, 0),
    (20, 1),
    (30, 2),
    (40, 3),
    (50, 4),
  ])

  // Reorder emits 0 MapPatches and recomputes only moved entries
  list.sort_self(fn(a, b) { b.compare(a) })
  assert_eq(map_patches.val, 0)
  assert_eq(map_runs.val, 9) // 30 stayed at index 2

  list.swap(1, 3)
  assert_eq(map_patches.val, 0)
  assert_eq(map_runs.val, 11) // only 20 and 40 swapped

  list.reposition(1, 3)
  assert_eq(map_patches.val, 0)
  assert_eq(map_runs.val, 14) // 3 moved items recomputed

  // Tail push: list is [50, 30, 40, 20, 10] -> [50, 30, 40, 20, 10, 60]
  // Only the 1 newly inserted item recomputes (existing 5 untouched!)
  list.push(60)
  assert_eq(map_runs.val, 15)
  assert_eq(map_with_idx.peek_get(60).unwrap().peek(), 5)

  // Middle splice insert at index 4: [50, 30, 40, 20, 70, 10, 60]
  // Prefix [50, 30, 40, 20] indices unchanged (0 recomputes); 70 (new) + 10 (4->5) + 60 (5->6) = +3 runs!
  ignore(list.splice(4, 0, inserted=[70]))
  assert_eq(map_runs.val, 18)
  assert_eq(map_with_idx.peek_get(70).unwrap().peek(), 4)
  assert_eq(map_with_idx.peek_get(10).unwrap().peek(), 5)
  assert_eq(map_with_idx.peek_get(60).unwrap().peek(), 6)

  // Middle splice delete at index 5 (deletes 10): only 60 shifts (6->5) = +1 run!
  ignore(list.splice(5, 1))
  assert_eq(map_runs.val, 19)
  assert_false(map_with_idx.peek_has(10))
  assert_eq(map_with_idx.peek_get(60).unwrap().peek(), 5)

  // SetAt index 1 (replaces 30 with 99): only new key 99 enters (+1 run), all other indices unchanged!
  list.set(1, 99)
  assert_eq(map_runs.val, 20)
  assert_false(map_with_idx.peek_has(30))
  assert_eq(map_with_idx.peek_get(99).unwrap().peek(), 1)

  // ReplaceAll & Clear
  list.replace_data([100, 200])
  assert_eq(mapped_entries.peek_array(), [(100, 0), (200, 1)])
  list.clear()
  assert_eq(mapped_entries.peek_array(), [])
  assert_eq(map_with_idx.peek_size(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "diff fuzz: group_by 150-step SyncScheduler + 120-step QueueScheduler deterministic differential model" {
  run_group_by_fuzz(0x13579BDFU, 150, false)
  run_group_by_fuzz(0x2468ACE1U, 120, true)
}

///|
test "diff fuzz: index_by and index_by_with_eq 150-step SyncScheduler + 120-step QueueScheduler deterministic differential model" {
  run_index_by_fuzz(0xCAFEBABEU, 150, false)
  run_index_by_fuzz(0xDEADBEEFU, 120, true)
}

///|
test "diff fuzz: to_map and to_map_with_eq 150-step SyncScheduler + 120-step QueueScheduler deterministic differential model" {
  run_to_map_fuzz(0x10203040U, 150, false)
  run_to_map_fuzz(0x50607080U, 120, true)
}

///|
test "diff fuzz: to_set 150-step SyncScheduler + 120-step QueueScheduler deterministic differential model with duplicates" {
  run_to_set_fuzz(0x99887766U, 150, false)
  run_to_set_fuzz(0x11223344U, 120, true)
}
