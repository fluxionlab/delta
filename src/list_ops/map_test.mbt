///|
struct RecordWithAtom {
  id : Int32
  name : @core.Atom[String]
}

///|
struct NonEqBox {
  tag : String
  val : Int32
}

///|
test "map covers all 5 ListPatch variants with exact invocation counts and read-only output" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut map_runs : Int32 = 0
  let (list, mapped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let m = @list_ops.map(l, fn(item) {
      map_runs += 1
      item * 2
    })
    (l, m)
  })
  assert_true(mapped.is_readonly())
  assert_eq(mapped.to_array(), [2, 4, 6])
  assert_eq(map_runs, 3)

  // Splice delete: 0 new calls
  ignore(list.splice(1, 1))
  assert_eq(mapped.to_array(), [2, 6])
  assert_eq(map_runs, 3)

  // Splice insert: +1 call
  ignore(list.splice(1, 0, inserted=[3]))
  assert_eq(mapped.to_array(), [2, 6, 6])
  assert_eq(map_runs, 4)

  // SetAt: +1 call
  list.set(1, 4)
  assert_eq(mapped.to_array(), [2, 8, 6])
  assert_eq(map_runs, 5)

  // Reorder (swap, reposition, sort_self, reorder): 0 new calls
  list.swap(0, 2)
  assert_eq(mapped.to_array(), [6, 8, 2])
  assert_eq(map_runs, 5)

  list.reposition(2, 0)
  assert_eq(mapped.to_array(), [2, 6, 8])
  assert_eq(map_runs, 5)

  list.sort_self(fn(a, b) { b - a })
  assert_eq(mapped.to_array(), [8, 6, 2])
  assert_eq(map_runs, 5)

  list.reorder([(0, 1), (1, 2), (2, 0)])
  assert_eq(mapped.to_array(), [2, 8, 6])
  assert_eq(map_runs, 5)

  // ReplaceAll: recomputes only new items (+2)
  list.replace_data([10, 20])
  assert_eq(mapped.to_array(), [20, 40])
  assert_eq(map_runs, 7)

  // Clear: 0 new calls
  list.clear()
  assert_eq(mapped.to_array(), [])
  assert_eq(map_runs, 7)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "map and map_with_index 100-item O(|Delta|) incremental call counts" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let init : Array[Int32] = []
  for i = 0; i < 100; i = i + 1 {
    init.push(i)
  }
  let mut map_runs : Int32 = 0
  let mut static_runs : Int32 = 0
  let mut idx_runs : Int32 = 0
  let (list, mapped, static_mapped, idx_mapped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, init)
    let m = @list_ops.map(l, fn(item) {
      map_runs += 1
      item * 3
    })
    let sm = @list_ops.map(l, skip_item_effect=true, fn(item) {
      static_runs += 1
      item * 3
    })
    let im = @list_ops.map_with_index(l, fn(item, idx, _ctx) {
      idx_runs += 1
      item + idx.get()
    })
    (l, m, sm, im)
  })
  assert_eq(map_runs, 100)
  assert_eq(static_runs, 100)
  assert_eq(idx_runs, 100)

  // Push 1 item onto 100-item list -> strictly +1 call for each operator
  list.push(100)
  assert_eq(map_runs, 101)
  assert_eq(static_runs, 101)
  assert_eq(idx_runs, 101)
  assert_eq(mapped.peek_at(100), Some(300))
  assert_eq(static_mapped.peek_at(100), Some(300))
  assert_eq(idx_mapped.peek_at(100), Some(200))

  // Set 1 item -> strictly +1 call
  list.set(50, 500)
  assert_eq(map_runs, 102)
  assert_eq(static_runs, 102)
  assert_eq(idx_runs, 102)
  assert_eq(idx_mapped.peek_at(50), Some(550))

  // Swap 2 items -> 0 calls for map/static_map, strictly +2 calls for idx_mapped
  list.swap(0, 100)
  assert_eq(map_runs, 102)
  assert_eq(static_runs, 102)
  assert_eq(idx_runs, 104)
  assert_eq(idx_mapped.peek_at(0), Some(100))
  assert_eq(idx_mapped.peek_at(100), Some(100))

  // Pop 1 item -> 0 calls for all
  ignore(list.pop())
  assert_eq(map_runs, 102)
  assert_eq(static_runs, 102)
  assert_eq(idx_runs, 104)

  // Clear -> 0 calls for all
  list.clear()
  assert_eq(map_runs, 102)
  assert_eq(static_runs, 102)
  assert_eq(idx_runs, 104)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "map skip_item_effect=true skips external dependency tracking, runs before_patch and cleanups" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let factor = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let patches_seen : Array[String] = []
  let scope_cleanups : Array[Int32] = []
  let opt_cleanups : Array[Int32] = []
  let mut runs : Int32 = 0

  let (list, mapped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let m = @list_ops.map(
      l,
      skip_item_effect=true,
      on_cleanup=fn(u) { opt_cleanups.push(u) },
      before_patch=fn(p) {
        match p {
          @patch.ListPatch::Splice(..) => patches_seen.push("splice")
          @patch.ListPatch::SetAt(..) => patches_seen.push("set")
          @patch.ListPatch::Reorder(_) => patches_seen.push("reorder")
          @patch.ListPatch::Clear(..) => patches_seen.push("clear")
          @patch.ListPatch::ReplaceAll(..) => patches_seen.push("replace")
        }
      },
      fn(item) {
        runs += 1
        rt.on_cleanup(fn() { scope_cleanups.push(item) })
        item * factor.get()
      },
    )
    (l, m)
  })
  assert_eq(mapped.to_array(), [2, 4, 6])
  assert_eq(runs, 3)

  // Updating external atom does NOT re-run static map items
  factor.set(10)
  assert_eq(mapped.to_array(), [2, 4, 6])
  assert_eq(runs, 3)

  // New items see current factor
  list.push(4)
  assert_eq(mapped.to_array(), [2, 4, 6, 40])
  assert_eq(runs, 4)

  list.set(1, 5)
  assert_eq(mapped.to_array(), [2, 50, 6, 40])
  assert_eq(scope_cleanups, [2])
  assert_eq(opt_cleanups, [4])

  list.swap(0, 3)
  assert_eq(mapped.to_array(), [40, 50, 6, 2])

  list.clear()
  assert_eq(mapped.to_array(), [])
  assert_eq(scope_cleanups, [2, 4, 5, 3, 1])
  assert_eq(opt_cleanups, [4, 40, 50, 6, 2])
  assert_eq(patches_seen, ["splice", "set", "reorder", "clear"])

  // Disposing after clear does not duplicate cleanups
  root.dispose()
  assert_eq(scope_cleanups.length(), 5)
  assert_eq(opt_cleanups.length(), 5)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "map responds to external atom, item-internal atoms (non-Eq), and disposes inner computeds" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // Part 1: External atom & disposal on pop
  let outer = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let mut outer_runs : Int32 = 0
  let (nums, scaled) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let m = @list_ops.map(l, fn(item) {
      outer_runs += 1
      item * outer.get()
    })
    (l, m)
  })
  assert_eq(scaled.to_array(), [1, 2, 3])
  assert_eq(outer_runs, 3)

  outer.set(2)
  assert_eq(scaled.to_array(), [2, 4, 6])
  assert_eq(outer_runs, 6)

  ignore(nums.pop())
  assert_eq(outer_runs, 6)
  outer.set(3)
  assert_eq(scaled.to_array(), [3, 6])
  assert_eq(outer_runs, 8)

  // Part 2: Inner Computed returned by map
  let mut computed_runs : Int32 = 0
  let mut map_factory_runs : Int32 = 0
  let (cnums, cmapped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let m = @list_ops.map(l, fn(item) {
      map_factory_runs += 1
      @core.Computed::new(rt, fn() {
        computed_runs += 1
        item * outer.get()
      })
    })
    (l, m)
  })
  assert_eq(cmapped.to_array().map(fn(c) { c.get() }), [3, 6, 9])
  assert_eq(map_factory_runs, 3)
  assert_eq(computed_runs, 3)

  outer.set(4)
  assert_eq(cmapped.to_array().map(fn(c) { c.get() }), [4, 8, 12])
  // map_fn did NOT re-run; only inner computeds ran
  assert_eq(map_factory_runs, 3)
  assert_eq(computed_runs, 6)

  ignore(cnums.pop())
  outer.set(5)
  assert_eq(cmapped.to_array().map(fn(c) { c.get() }), [5, 10])
  assert_eq(computed_runs, 8)

  // Part 3: Item-internal Atom field on non-Eq struct across unshift
  let mut rec_runs : Int32 = 0
  let (records, names) = root.with_scope(fn() {
    let r1 : RecordWithAtom = { id: 1, name: @core.Atom::new(rt, "a"), }
    let r2 : RecordWithAtom = { id: 2, name: @core.Atom::new(rt, "b"), }
    let l = @list.RxList::new(rt, [r1, r2])
    let m = @list_ops.map(l, fn(rec) {
      rec_runs += 1
      rec.name.get()
    })
    (l, m)
  })
  assert_eq(names.to_array(), ["a", "b"])
  assert_eq(rec_runs, 2)

  records.peek_at(0).unwrap().name.set("c")
  assert_eq(names.to_array(), ["c", "b"])
  assert_eq(rec_runs, 3)

  records.peek_at(1).unwrap().name.set("d")
  assert_eq(names.to_array(), ["c", "d"])
  assert_eq(rec_runs, 4)

  root.with_scope(fn() {
    records.unshift({ id: 3, name: @core.Atom::new(rt, "e"), })
    records.unshift({ id: 4, name: @core.Atom::new(rt, "f"), })
  })
  assert_eq(names.to_array(), ["f", "e", "c", "d"])
  assert_eq(rec_runs, 6)

  records.peek_at(0).unwrap().name.set("g")
  records.peek_at(1).unwrap().name.set("h")
  assert_eq(names.to_array(), ["g", "h", "c", "d"])
  assert_eq(rec_runs, 8)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "map_with_index exact splice/set counts, moved-only index_atom updates, and ReorderInfo forwarding" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // Part 1: Direct index.get() matching rxList.spec.ts:163-189
  let mut map_runs : Int32 = 0
  let (list, mapped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let m = @list_ops.map_with_index(l, fn(item, idx, _ctx) {
      map_runs += 1
      item * idx.get()
    })
    (l, m)
  })
  assert_eq(mapped.to_array(), [0, 2, 6])
  assert_eq(map_runs, 3)

  ignore(list.splice(1, 1))
  assert_eq(mapped.to_array(), [0, 3])
  assert_eq(map_runs, 4)

  ignore(list.splice(1, 0, inserted=[5]))
  assert_eq(mapped.to_array(), [0, 5, 6])
  assert_eq(map_runs, 6)

  list.set(1, 4)
  assert_eq(mapped.to_array(), [0, 4, 6])
  assert_eq(map_runs, 7)

  // Part 2: Returning index atom without reading it inside map_fn; downstream reads it
  // Mirrors rxList.spec.ts:1152-1202
  let mut outer_map_runs : Int32 = 0
  let mut consumer_runs : Int32 = 0
  let (src2, consumer) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    let pairs = @list_ops.map_with_index(l, fn(item, idx, _ctx) {
      outer_map_runs += 1
      (item, idx)
    })
    // Snapshot pair handles in original item order (item 1..5) and observe each index atom
    let snapshots = pairs.peek_array()
    let obs = @list.RxList::new(rt, snapshots)
    let c = @list_ops.map(obs, fn(pair) {
      consumer_runs += 1
      (pair.0, pair.1.get())
    })
    (l, c)
  })
  assert_eq(outer_map_runs, 5)
  assert_eq(consumer_runs, 5)
  assert_eq(consumer.to_array(), [(1, 0), (2, 1), (3, 2), (4, 3), (5, 4)])

  // Reverse sort: middle element 3 does NOT move -> only 4 consumer runs, 0 outer_map_runs
  src2.sort_self(fn(a, b) { b - a })
  assert_eq(outer_map_runs, 5)
  assert_eq(consumer_runs, 9)
  assert_eq(consumer.to_array(), [(1, 4), (2, 3), (3, 2), (4, 1), (5, 0)])

  // Swap(1, 3): only 2 moved -> +2 consumer runs, 0 outer_map_runs
  src2.swap(1, 3)
  assert_eq(outer_map_runs, 5)
  assert_eq(consumer_runs, 11)
  assert_eq(consumer.to_array(), [(1, 4), (2, 1), (3, 2), (4, 3), (5, 0)])

  // Reposition(1, 3): 3 moved -> +3 consumer runs, 0 outer_map_runs
  src2.reposition(1, 3)
  assert_eq(outer_map_runs, 5)
  assert_eq(consumer_runs, 14)
  assert_eq(consumer.to_array(), [(1, 4), (2, 3), (3, 1), (4, 2), (5, 0)])

  // Part 3: Cascading ReorderInfo metadata preservation (rxList.spec.ts:1204-1252)
  let received_infos : Array[@patch.ReorderInfo] = []
  let src3 = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    let m1 = @list_ops.map(l, fn(x) { x * 10 })
    let m2 = @list_ops.map_with_index(
      m1,
      before_patch=fn(p) {
        match p {
          @patch.ListPatch::Reorder(info) => received_infos.push(info)
          _ => ()
        }
      },
      fn(x, _idx, _ctx) { x },
    )
    ignore(m2)
    l
  })
  src3.swap(1, 3)
  src3.reposition(0, 2)
  src3.sort_self(fn(a, b) { b - a })

  assert_eq(received_infos.length(), 3)
  assert_eq(received_infos[0].kind, @patch.ReorderKind::Swap)
  assert_eq(received_infos[0].affected_range, Some((1, 3)))
  assert_eq(received_infos[0].moved_count, 2)
  assert_eq(received_infos[0].start, Some(1))
  assert_eq(received_infos[0].new_start, Some(3))
  assert_eq(received_infos[0].limit, Some(1))
  assert_eq(received_infos[0].new_index_of(1), Some(3))
  assert_eq(received_infos[0].new_index_of(3), Some(1))

  assert_eq(received_infos[1].kind, @patch.ReorderKind::Reposition)
  assert_eq(received_infos[1].start, Some(0))
  assert_eq(received_infos[1].new_start, Some(2))
  assert_eq(received_infos[1].limit, Some(1))
  assert_eq(received_infos[1].new_index_of(0), Some(2))

  assert_eq(received_infos[2].kind, @patch.ReorderKind::Sort)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "map_with_index cleanups: MapContext::on_cleanup, ctx.scope().on_cleanup, rt.on_cleanup, and on_cleanup(U)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let eval_cleanups : Array[String] = []
  let slot_cleanups : Array[Int32] = []
  let opt_cleanups : Array[Int32] = []
  let mult = root.with_scope(fn() { @core.Atom::new(rt, 2) })

  let (list, mapped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let m = @list_ops.map_with_index(
      l,
      on_cleanup=fn(u) { opt_cleanups.push(u) },
      fn(item, _idx, ctx) {
        let out = item * mult.get()
        ctx.on_cleanup(fn() {
          eval_cleanups.push("ctx:" + item.to_string() + ":" + out.to_string())
        })
        rt.on_cleanup(fn() {
          eval_cleanups.push("rt:" + item.to_string() + ":" + out.to_string())
        })
        ctx.scope().on_cleanup(fn() { slot_cleanups.push(item) })
        out
      },
    )
    (l, m)
  })
  assert_eq(mapped.to_array(), [2, 4, 6])

  // Splice remove index 1 (item 2 -> out 4)
  ignore(list.splice(1, 1))
  assert_eq(mapped.to_array(), [2, 6])
  // LIFO inside eval_scope: rt registered after ctx so rt runs before ctx
  assert_eq(eval_cleanups, ["rt:2:4", "ctx:2:4"])
  assert_eq(slot_cleanups, [2])
  assert_eq(opt_cleanups, [4])

  // Reactive re-evaluation: eval_cleanups & opt_cleanups fire for old outputs, slot_cleanups does NOT
  eval_cleanups.clear()
  opt_cleanups.clear()
  mult.set(10)
  assert_eq(mapped.to_array(), [10, 30])
  assert_eq(eval_cleanups, ["rt:1:2", "ctx:1:2", "rt:3:6", "ctx:3:6"])
  assert_eq(slot_cleanups, [2])
  assert_eq(opt_cleanups, [2, 6])

  // SetAt index 0 (item 1 -> item 9): cleans up old item 1 (out 10)
  eval_cleanups.clear()
  opt_cleanups.clear()
  list.set(0, 9)
  assert_eq(mapped.to_array(), [90, 30])
  assert_eq(eval_cleanups, ["rt:1:10", "ctx:1:10"])
  assert_eq(opt_cleanups, [10])
  // slot 1 had 2 slot_cleanups registered (initial run + mult rerun) on item_scope
  assert_eq(slot_cleanups, [2, 1, 1])

  // ReplaceAll cleans up old slots once (eval, slot, and on_cleanup) and builds new ones
  eval_cleanups.clear()
  opt_cleanups.clear()
  list.replace_data([7, 8])
  assert_eq(mapped.to_array(), [70, 80])
  assert_eq(eval_cleanups, ["rt:9:90", "ctx:9:90", "rt:3:30", "ctx:3:30"])
  assert_eq(opt_cleanups, [90, 30])

  // force_recompute cleans up old slots once and rebuilds
  eval_cleanups.clear()
  opt_cleanups.clear()
  mapped.force_recompute()
  assert_eq(mapped.to_array(), [70, 80])
  assert_eq(opt_cleanups, [70, 80])

  // Final dispose cleans up remaining slots once (no duplicates)
  opt_cleanups.clear()
  root.dispose()
  assert_eq(opt_cleanups, [70, 80])
  assert_true(rt.diagnostics().is_clean())
}

///|
test "map R-03: same-batch Splice + Reorder + external & item-internal atom concurrent updates" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let outer = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let mut runs : Int32 = 0
  let log : Array[String] = []
  let opt_cleanups : Array[String] = []

  let (list, mapped) = root.with_scope(fn() {
    let mk = fn(id : Int32, s : String) -> RecordWithAtom {
      { id, name: @core.Atom::new(rt, s), }
    }
    let l = @list.RxList::new(rt, [
      mk(1, "a"),
      mk(2, "b"),
      mk(3, "c"),
      mk(4, "d"),
    ])
    let m = @list_ops.map_with_index(
      l,
      on_cleanup=fn(u) { opt_cleanups.push(u) },
      fn(rec, idx, _ctx) {
        runs += 1
        let out = rec.id.to_string() +
          ":" +
          rec.name.get() +
          "*" +
          outer.get().to_string() +
          "@" +
          idx.get().to_string()
        log.push(out)
        out
      },
    )
    (l, m)
  })
  assert_eq(mapped.to_array(), ["1:a*1@0", "2:b*1@1", "3:c*1@2", "4:d*1@3"])
  assert_eq(runs, 4)
  log.clear()

  let rec0 = list.peek_at(0).unwrap()
  let rec2 = list.peek_at(2).unwrap()

  // Single batch: remove index 0 (id=1), swap remaining 0 & 2 (id=2 <-> id=4),
  // mutate deleted item's atom, mutate surviving item's atom, mutate outer atom!
  rt.batch(fn() {
    ignore(list.splice(0, 1))
    list.swap(0, 2)
    rec0.name.set("dead")
    rec2.name.set("C")
    outer.set(5)
  })

  // Final list order: [id=4 ("d"), id=3 ("C"), id=2 ("b")]
  assert_eq(mapped.to_array(), ["4:d*5@0", "3:C*5@1", "2:b*5@2"])
  // Deleted item id=1 ran 0 times; each of the 3 surviving items ran strictly ONCE (4 + 3 = 7)
  assert_eq(runs, 7)
  // Deleted item + 3 replaced old outputs cleaned up
  assert_eq(opt_cleanups.length(), 4)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "map R-03: pause_collect_child detaches child computed from item_scope" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let base = root.with_scope(fn() { @core.Atom::new(rt, 10) })
  let detached_computeds : Array[@core.Computed[Int32]] = []
  let attached_computeds : Array[@core.Computed[Int32]] = []

  let (list, mapped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2])
    let m = @list_ops.map(l, fn(item) {
      let attached = @core.Computed::new(rt, fn() { item + base.get() })
      attached_computeds.push(attached)
      rt.pause_collect_child()
      let detached = @core.Computed::new(rt, fn() { item * base.get() })
      rt.resume_collect_child()
      detached_computeds.push(detached)
      { tag: "box", val: item, }
    })
    (l, m)
  })
  assert_eq(mapped.peek_length(), 2)
  assert_eq(mapped.peek_at(0).unwrap().tag, "box")
  assert_eq(mapped.peek_at(0).unwrap().val, 1)
  assert_true(attached_computeds[0].is_alive())
  assert_true(detached_computeds[0].is_alive())

  // Remove item 0: attached computed is disposed, detached survives
  ignore(list.shift())
  assert_false(attached_computeds[0].is_alive())
  assert_true(detached_computeds[0].is_alive())
  assert_true(attached_computeds[1].is_alive())

  // Detached computed still reacts to base
  base.set(20)
  assert_eq(detached_computeds[0].get(), 20)

  // Dispose root: attached[1] disposed, detached still alive until manually disposed
  root.dispose()
  assert_false(attached_computeds[1].is_alive())
  assert_true(detached_computeds[0].is_alive())
  assert_true(detached_computeds[1].is_alive())
  assert_false(rt.diagnostics().is_clean())

  // Manual cleanup of detached nodes restores 0 retained diagnostics
  for i = 0; i < detached_computeds.length(); i = i + 1 {
    detached_computeds[i].dispose()
  }
  assert_true(rt.diagnostics().is_clean())
}

///|
test "map R-03: QueueScheduler defers and converges cleanly for both mutation orders" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()
  let factor = root.with_scope(fn() { @core.Atom::new(rt, 1) })
  let (list, mapped) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [10, 20, 30])
    let m = @list_ops.map_with_index(l, scheduler=q, fn(item, idx, _ctx) {
      item * factor.get() + idx.get()
    })
    (l, m)
  })
  assert_eq(mapped.to_array(), [10, 21, 32])
  assert_eq(q.pending_count(), 0)

  // Order A: list mutation then atom mutation before flush
  list.unshift(5)
  factor.set(2)
  // Still deferred
  assert_eq(mapped.to_array(), [10, 21, 32])
  assert_true(q.pending_count() > 0)

  q.flush()
  assert_eq(q.pending_count(), 0)
  assert_eq(mapped.to_array(), [10, 21, 42, 63])

  // Order B: atom mutation FIRST, then list splice + swap before flush
  factor.set(3)
  ignore(list.splice(0, 1))
  list.swap(0, 2)
  // Still deferred at previous state
  assert_eq(mapped.to_array(), [10, 21, 42, 63])

  q.flush()
  assert_eq(q.pending_count(), 0)
  // list is now [30, 20, 10], factor is 3
  assert_eq(mapped.to_array(), [90, 61, 32])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "map R-03: early dispose, re-entrant dispose during multi-item splice cleanup, and multi-patch batch" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // Part 1: Early mapped.dispose() stops tracking while source stays alive
  let mut early_runs : Int32 = 0
  let early_cleanups : Array[Int32] = []
  let (src1, mapped1) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let m = @list_ops.map(l, on_cleanup=fn(u) { early_cleanups.push(u) }, fn(
      x,
    ) {
      early_runs += 1
      x * 10
    })
    (l, m)
  })
  assert_eq(early_runs, 3)
  mapped1.dispose()
  assert_false(mapped1.is_alive())
  assert_eq(early_cleanups, [10, 20, 30])

  src1.push(4)
  src1.set(0, 99)
  src1.clear()
  assert_eq(early_runs, 3)
  assert_eq(early_cleanups.length(), 3)

  // Part 2: Re-entrant mapped.dispose() inside multi-item Splice on_cleanup
  let mapped2_ref : Ref[@list.RxList[Int32]?] = Ref(None)
  let reentrant_cleanups : Array[Int32] = []
  let src2 = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4])
    let m = @list_ops.map(
      l,
      on_cleanup=fn(u) {
        reentrant_cleanups.push(u)
        if u == 20 {
          match mapped2_ref.val {
            Some(target) => target.dispose()
            None => ()
          }
        }
      },
      fn(x) { x * 10 },
    )
    mapped2_ref.val = Some(m)
    l
  })
  ignore(src2.splice(1, 2))
  assert_false(mapped2_ref.val.unwrap().is_alive())
  // Every item cleaned up exactly once (no double cleanup and no OOB)
  assert_eq(reentrant_cleanups.length(), 4)

  // Part 3: Same-batch push + clear + push and unshift + shift
  let (src3, mapped3) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2])
    let m = @list_ops.map_with_index(l, fn(x, idx, _ctx) { x * 10 + idx.get() })
    (l, m)
  })
  rt.batch(fn() {
    src3.push(3)
    src3.clear()
    src3.push_all([7, 8])
  })
  assert_eq(mapped3.to_array(), [70, 81])

  rt.batch(fn() {
    src3.unshift(5)
    ignore(src3.shift())
  })
  assert_eq(mapped3.to_array(), [70, 81])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
