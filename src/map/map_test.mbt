///|
struct NonEqRecord {
  id : Int32
  label : String
}

///|
#derive(Eq, Debug)
struct EdgeItem {
  id : Int32
  from_node : String
  to_node : String
}

///|
#derive(Eq, Debug)
struct ScoreRow {
  id : Int32
  score : Int32
}

///|
test "constructors, last-wins init, defensive copies, custom eq, and non-Eq RxList values" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let init : Array[(String, Int32)] = [("a", 1), ("b", 2), ("a", 10)]
  let (map, empty) : (@map.RxMap[String, Int32], @map.RxMap[String, Int32]) = root.with_scope(fn() {
      (@map.RxMap::new(rt, init), @map.RxMap::empty(rt))
    },
  )
  init.push(("z", 999))
  assert_eq(map.peek_entries(), [("a", 10), ("b", 2)])
  assert_eq(map.peek_keys(), ["a", "b"])
  assert_eq(map.peek_values(), [10, 2])
  assert_eq(map.peek_size(), 2)
  assert_eq(map.peek_get("a"), Some(10))
  assert_eq(map.peek_get("missing"), None)
  assert_true(map.peek_has("b"))
  assert_false(map.peek_has("missing"))
  assert_false(map.is_readonly())
  assert_true(map.is_alive())
  assert_true(physical_equal(map.runtime(), rt))
  assert_true(map.scope().is_alive())
  assert_true(map.patch_channel().is_alive())

  // Defensive snapshots
  let snap1 = map.peek_entries()
  snap1.push(("mutated", 0))
  let snap2 = map.to_array()
  snap2.push(("mutated2", 0))
  assert_eq(map.peek_entries(), [("a", 10), ("b", 2)])

  assert_eq(empty.peek_size(), 0)
  assert_eq(empty.peek_entries(), [])

  // Custom eq for non-Eq struct: short-circuits when id matches
  let patches : Array[@patch.MapPatch[String, NonEqRecord]] = []
  let custom = root.with_scope(fn() {
    let m : @map.RxMap[String, NonEqRecord] = @map.RxMap::new_with_eq(
      rt,
      [("k1", { id: 1, label: "v1", })],
      fn(a, b) { a.id == b.id },
    )
    ignore(
      m.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          patches.push(batch[i])
        }
      }),
    )
    m
  })
  custom.set("k1", { id: 1, label: "ignored-label-change", })
  assert_eq(patches.length(), 0)
  assert_eq(custom.peek_get("k1").map(fn(r) { r.label }), Some("v1"))
  custom.set("k1", { id: 2, label: "updated", })
  assert_eq(patches.length(), 1)
  assert_eq(custom.peek_get("k1").map(fn(r) { r.label }), Some("updated"))

  // Non-Eq RxList values (Q-06 group_by readiness)
  let groups : @map.RxMap[String, @list.RxList[Int32]] = root.with_scope(fn() {
    @map.RxMap::empty_with_eq(rt, fn(a, b) { physical_equal(a, b) })
  })
  let g_even = root.with_scope(fn() { @list.RxList::new(rt, [2, 4]) })
  let g_odd = root.with_scope(fn() { @list.RxList::new(rt, [1, 3]) })
  groups.set("even", g_even)
  groups.set("odd", g_odd)
  assert_eq(groups.keys().to_array(), ["even", "odd"])
  assert_eq(groups.values().to_array().length(), 2)
  assert_eq(groups.peek_get("even").map(fn(l) { l.peek_array() }), Some([2, 4]))

  // Idempotent dispose
  map.dispose()
  map.dispose()
  assert_false(map.is_alive())
  assert_false(map.scope().is_alive())
  assert_false(map.patch_channel().is_alive())
  // Mutating disposed map is a safe no-op
  map.set("after", 1)
  map.delete("a")
  map.clear()
  map.replace([("x", 1)])
  assert_eq(map.peek_size(), 2)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "set, delete, clear, replace exact MapPatch emissions and short-circuiting" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches : Array[@patch.MapPatch[String, Int32]] = []
  let map = root.with_scope(fn() {
    let m : @map.RxMap[String, Int32] = @map.RxMap::empty(rt)
    ignore(
      m.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          patches.push(batch[i])
        }
      }),
    )
    m
  })

  // No-ops on empty map
  map.delete("absent")
  map.clear()
  map.replace([])
  assert_eq(patches.length(), 0)

  // Add, equal short-circuit, Update
  map.set("a", 1)
  map.set("b", 2)
  map.set("c", 3)
  map.set("a", 1) // equal short-circuit -> no patch
  map.set("b", 20)
  map.delete("absent") // absent short-circuit -> no patch
  map.delete("a")
  assert_eq(map.peek_entries(), [("b", 20), ("c", 3)])

  // Replace with duplicate keys (last-wins), retained order preservation, diff
  map.replace([("c", 30), ("d", 4), ("b", 20), ("d", 40)])
  assert_eq(map.peek_entries(), [("b", 20), ("c", 30), ("d", 40)])

  // Replace with identical logical entries in different order short-circuits
  map.replace([("d", 40), ("b", 20), ("c", 30)])
  assert_eq(map.peek_entries(), [("b", 20), ("c", 30), ("d", 40)])

  // Replace deleting some keys and adding none
  map.replace([("c", 30)])
  assert_eq(map.peek_entries(), [("c", 30)])

  // Clear non-empty then clear again (second clear is no-op)
  map.clear()
  map.clear()
  assert_eq(map.peek_entries(), [])

  assert_eq(patches, [
    @patch.MapPatch::Add(key="a", value=1),
    @patch.MapPatch::Add(key="b", value=2),
    @patch.MapPatch::Add(key="c", value=3),
    @patch.MapPatch::Update(key="b", old_value=2, new_value=20),
    @patch.MapPatch::Delete(key="a", old_value=1),
    @patch.MapPatch::Replace(added=[("d", 40)], updated=[("c", 3, 30)], deleted=[]),
    @patch.MapPatch::Replace(added=[], updated=[], deleted=[
      ("b", 20),
      ("d", 40),
    ]),
    @patch.MapPatch::Clear(deleted=[("c", 30)]),
  ])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "fine-grained single-key tracking: 0 unrelated recomputes, absent key watch, replace and clear precision" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let runs_a = Ref(0)
  let runs_b = Ref(0)
  let runs_missing = Ref(0)
  let runs_still_missing = Ref(0)
  let runs_has_a = Ref(0)
  let (map, ca, cb, cm, csm, cha) = root.with_scope(fn() {
    let m = @map.RxMap::new(rt, [("a", 1), ("b", 2), ("c", 3)])
    let ca = @core.Computed::new(rt, fn() {
      runs_a.val += 1
      m.get("a")
    })
    let cb = @core.Computed::new(rt, fn() {
      runs_b.val += 1
      m.get("b")
    })
    let cm = @core.Computed::new(rt, fn() {
      runs_missing.val += 1
      m.get("d")
    })
    let csm = @core.Computed::new(rt, fn() {
      runs_still_missing.val += 1
      m.get("never")
    })
    let cha = @core.Computed::new(rt, fn() {
      runs_has_a.val += 1
      m.has("a")
    })
    (m, ca, cb, cm, csm, cha)
  })
  assert_eq(ca.get(), Some(1))
  assert_eq(cb.get(), Some(2))
  assert_eq(cm.get(), None)
  assert_eq(csm.get(), None)
  assert_true(cha.get())
  assert_eq(runs_a.val, 1)
  assert_eq(runs_b.val, 1)
  assert_eq(runs_missing.val, 1)
  assert_eq(runs_still_missing.val, 1)
  assert_eq(runs_has_a.val, 1)

  // Updating "b" does NOT wake "a", "d", "never", or has("a")
  map.set("b", 20)
  assert_eq(cb.get(), Some(20))
  assert_eq(runs_b.val, 2)
  assert_eq(runs_a.val, 1)
  assert_eq(runs_missing.val, 1)
  assert_eq(runs_still_missing.val, 1)
  assert_eq(runs_has_a.val, 1)

  // Equal write on "b" does NOT wake "b"
  map.set("b", 20)
  assert_eq(cb.get(), Some(20))
  assert_eq(runs_b.val, 2)

  // Adding previously absent key "d" wakes ONLY cm
  map.set("d", 40)
  assert_eq(cm.get(), Some(40))
  assert_eq(runs_missing.val, 2)
  assert_eq(runs_a.val, 1)
  assert_eq(runs_b.val, 2)
  assert_eq(runs_still_missing.val, 1)
  assert_eq(runs_has_a.val, 1)

  // replace: keep "a"=1 unchanged, update "d"=400, delete "b", keep "never" absent
  map.replace([("a", 1), ("c", 3), ("d", 400)])
  assert_eq(ca.get(), Some(1))
  assert_eq(cb.get(), None)
  assert_eq(cm.get(), Some(400))
  assert_eq(csm.get(), None)
  assert_eq(runs_a.val, 1) // unchanged in replace -> 0 wakes
  assert_eq(runs_b.val, 3) // deleted in replace -> woke
  assert_eq(runs_missing.val, 3) // updated in replace -> woke
  assert_eq(runs_still_missing.val, 1) // still absent -> 0 wakes

  // clear: wakes present keys ("a", "d") and NOT still-absent ("b", "never")
  map.clear()
  assert_eq(ca.get(), None)
  assert_false(cha.get())
  assert_eq(cm.get(), None)
  assert_eq(csm.get(), None)
  assert_eq(runs_a.val, 2)
  assert_eq(runs_has_a.val, 2)
  assert_eq(runs_missing.val, 4)
  assert_eq(runs_b.val, 3)
  assert_eq(runs_still_missing.val, 1)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rxMap.spec.ts alignment: entries, keys, values, lazy map, iteration snapshot, chained views" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 1. get entries / keys / values + update-only zero notification on keys() & size()
  let key_patches : Array[@patch.ListPatch[String]] = []
  let val_patches : Array[@patch.ListPatch[Int32]] = []
  let size_runs = Ref(0)
  let (map, keys, values, entries, size_atom) = root.with_scope(fn() {
    let m = @map.RxMap::new(rt, [("a", 1), ("b", 2), ("c", 3)])
    let k = m.keys()
    let v = m.values()
    let e = m.entries()
    let s = m.size()
    ignore(
      @core.autorun(rt, fn() {
        size_runs.val += 1
        ignore(s.get())
      }),
    )
    ignore(
      k.on_change(fn(b) {
        for i = 0; i < b.length(); i = i + 1 {
          key_patches.push(b[i])
        }
      }),
    )
    ignore(
      v.on_change(fn(b) {
        for i = 0; i < b.length(); i = i + 1 {
          val_patches.push(b[i])
        }
      }),
    )
    (m, k, v, e, s)
  })
  assert_eq(entries.to_array(), [("a", 1), ("b", 2), ("c", 3)])
  assert_eq(keys.to_array(), ["a", "b", "c"])
  assert_eq(values.to_array(), [1, 2, 3])
  assert_eq(size_atom.get(), 3)
  assert_eq(size_runs.val, 1)

  // Updating existing key value: keys() and size() get ZERO notifications, values() gets SetAt
  map.set("b", 20)
  assert_eq(key_patches.length(), 0)
  assert_eq(size_runs.val, 1)
  assert_eq(val_patches, [
    @patch.ListPatch::SetAt(index=1, old_value=2, new_value=20),
  ])
  assert_eq(values.to_array(), [1, 20, 3])
  assert_eq(entries.to_array(), [("a", 1), ("b", 20), ("c", 3)])
  assert_eq(size_atom.get(), 3)

  // Update-only replace: keys() and size() still get ZERO notifications
  map.replace([("a", 1), ("b", 21), ("c", 3)])
  assert_eq(key_patches.length(), 0)
  assert_eq(size_runs.val, 1)
  assert_eq(values.to_array(), [1, 21, 3])
  assert_eq(entries.to_array(), [("a", 1), ("b", 21), ("c", 3)])
  map.set("b", 20)
  assert_eq(key_patches.length(), 0)
  assert_eq(size_runs.val, 1)

  map.set("d", 4)
  assert_eq(entries.to_array(), [("a", 1), ("b", 20), ("c", 3), ("d", 4)])
  assert_eq(keys.to_array(), ["a", "b", "c", "d"])
  assert_eq(values.to_array(), [1, 20, 3, 4])
  assert_eq(size_atom.get(), 4)

  map.delete("a")
  assert_eq(entries.to_array(), [("b", 20), ("c", 3), ("d", 4)])
  assert_eq(keys.to_array(), ["b", "c", "d"])
  assert_eq(values.to_array(), [20, 3, 4])
  assert_eq(size_atom.get(), 3)

  map.clear()
  assert_eq(entries.to_array(), [])
  assert_eq(keys.to_array(), [])
  assert_eq(values.to_array(), [])
  assert_eq(size_atom.get(), 0)

  // 2. get values of lazy (initially empty) RxMap
  let (lazy_map, lazy_vals) = root.with_scope(fn() {
    let m : @map.RxMap[String, Int32] = @map.RxMap::empty(rt)
    let v = m.values()
    (m, v)
  })
  lazy_map.set("d", 4)
  assert_eq(lazy_vals.to_array(), [4])

  // 3. each yields each entry once in insertion order and is snapshot-safe
  let iter_map = root.with_scope(fn() {
    @map.RxMap::new(rt, [("a", 1), ("b", 2)])
  })
  let visited : Array[(String, Int32)] = []
  iter_map.each(fn(k, v) {
    visited.push((k, v))
    if k == "a" {
      iter_map.set("c", 3)
    }
  })
  assert_eq(visited, [("a", 1), ("b", 2)])
  assert_eq(iter_map.to_array(), [("a", 1), ("b", 2), ("c", 3)])

  // 4. chained computed over values() (aligns with rxMap.spec.ts chained computed)
  let e1 : EdgeItem = { id: 1, from_node: "1", to_node: "2", }
  let e2 : EdgeItem = { id: 2, from_node: "1", to_node: "2", }
  let e3 : EdgeItem = { id: 3, from_node: "1", to_node: "2", }
  let (edges_by_id, edge_ids_list) = root.with_scope(fn() {
    let m = @map.RxMap::new(rt, [("1", e1), ("2", e2)])
    let vals = m.values()
    let ids = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(vals.patch_channel())
        vals.peek_array().map(fn(e) { e.id })
      },
      apply_patch=fn(_ctx, writer, ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          match ps[i] {
            @patch.ListPatch::Splice(
              start~,
              delete_count~,
              deleted=_,
              inserted~,
            ) =>
              ignore(
                writer.splice(
                  start,
                  delete_count,
                  inserted=inserted.map(fn(e) { e.id }),
                ),
              )
            @patch.ListPatch::SetAt(index~, old_value=_, new_value~) =>
              writer.set(index, new_value.id)
            @patch.ListPatch::ReplaceAll(old_items=_, new_items~) =>
              writer.replace_data(new_items.map(fn(e) { e.id }))
            @patch.ListPatch::Clear(deleted=_) => writer.clear()
            @patch.ListPatch::Reorder(_) =>
              return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    (m, ids)
  })
  assert_eq(edge_ids_list.to_array(), [1, 2])
  edges_by_id.set("3", e3)
  assert_eq(edges_by_id.values().to_array(), [e1, e2, e3])
  assert_eq(edge_ids_list.to_array(), [1, 2, 3])
  edges_by_id.delete("1")
  assert_eq(edge_ids_list.to_array(), [2, 3])

  // 5. derived from RxList (indexBy-style, starting from empty source)
  let recomputed = Ref(0)
  let (src_list, index_by_id) = root.with_scope(fn() {
    let src : @list.RxList[ScoreRow] = @list.RxList::empty(rt)
    let idx = @map.RxMap::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        src.peek_array().map(fn(row) { (row.id, row) })
      },
      apply_patch=fn(_ctx, writer, ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          match ps[i] {
            @patch.ListPatch::Splice(
              start=_,
              delete_count=_,
              deleted~,
              inserted~,
            ) => {
              for j = 0; j < deleted.length(); j = j + 1 {
                writer.delete(deleted[j].id)
              }
              for j = 0; j < inserted.length(); j = j + 1 {
                writer.set(inserted[j].id, inserted[j])
              }
            }
            @patch.ListPatch::SetAt(index=_, old_value~, new_value~) => {
              if old_value.id != new_value.id {
                writer.delete(old_value.id)
              }
              writer.set(new_value.id, new_value)
            }
            @patch.ListPatch::Clear(deleted=_) => writer.clear()
            @patch.ListPatch::ReplaceAll(old_items=_, new_items~) =>
              writer.replace(new_items.map(fn(row) { (row.id, row) }))
            @patch.ListPatch::Reorder(_) => ()
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    let vals = idx.values()
    ignore(
      @core.autorun(rt, fn() {
        recomputed.val += 1
        vals.each(fn(_v, _i) { () })
      }),
    )
    (src, idx)
  })
  assert_eq(index_by_id.entries().to_array(), [])
  assert_eq(recomputed.val, 1)
  ignore(
    src_list.splice(0, 0, inserted=[
      { id: 1, score: 1, },
      { id: 2, score: 2, },
      { id: 3, score: 3, },
    ]),
  )
  assert_eq(index_by_id.keys().to_array(), [1, 2, 3])
  assert_eq(index_by_id.values().to_array(), [
    { id: 1, score: 1, },
    { id: 2, score: 2, },
    { id: 3, score: 3, },
  ])
  assert_eq(recomputed.val, 2)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "regression: first reading keys/values/entries/size inside transient autorun survives reruns and autorun disposal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let trigger = root.with_scope(fn() { @core.Atom::new(rt, 0) })
  let map = root.with_scope(fn() { @map.RxMap::new(rt, [("a", 1), ("b", 2)]) })
  let captured_keys : Ref[@list.RxList[String]?] = Ref(None)
  let captured_vals : Ref[@list.RxList[Int32]?] = Ref(None)
  let captured_entries : Ref[@list.RxList[(String, Int32)]?] = Ref(None)
  let captured_size : Ref[@core.Atom[Int32]?] = Ref(None)
  let autorun_runs = Ref(0)
  let last_seen_size = Ref(0)
  let eff = root.with_scope(fn() {
    @core.autorun(rt, fn() {
      autorun_runs.val += 1
      let _t = trigger.get()
      let k = map.keys()
      let v = map.values()
      let e = map.entries()
      let s = map.size()
      if captured_keys.val is None {
        captured_keys.val = Some(k)
        captured_vals.val = Some(v)
        captured_entries.val = Some(e)
        captured_size.val = Some(s)
      }
      ignore(k.to_array())
      ignore(v.to_array())
      ignore(e.to_array())
      last_seen_size.val = s.get()
    })
  })
  assert_eq(autorun_runs.val, 1)
  assert_eq(last_seen_size.val, 2)

  // Rerun autorun multiple times (each rerun disposes its previous eval scope)
  trigger.set(1)
  trigger.set(2)
  trigger.set(3)
  assert_eq(autorun_runs.val, 4)

  // Dispose the transient autorun completely
  eff.dispose()

  let k = captured_keys.val.unwrap()
  let v = captured_vals.val.unwrap()
  let e = captured_entries.val.unwrap()
  let s = captured_size.val.unwrap()

  // All 4 views must STILL be alive and identical to cached handles
  assert_true(k.is_alive())
  assert_true(v.is_alive())
  assert_true(e.is_alive())
  assert_true(s.is_alive())
  assert_true(physical_equal(k, map.keys()))
  assert_true(physical_equal(v, map.values()))
  assert_true(physical_equal(e, map.entries()))
  assert_true(physical_equal(s, map.size()))

  // Subsequent mutations must still incrementally update all 4 views
  map.set("c", 3)
  assert_eq(k.to_array(), ["a", "b", "c"])
  assert_eq(v.to_array(), [1, 2, 3])
  assert_eq(e.to_array(), [("a", 1), ("b", 2), ("c", 3)])
  assert_eq(s.get(), 3)

  map.set("a", 100)
  map.delete("b")
  assert_eq(k.to_array(), ["a", "c"])
  assert_eq(v.to_array(), [100, 3])
  assert_eq(e.to_array(), [("a", 100), ("c", 3)])
  assert_eq(s.get(), 2)

  // Disposing map/root tears down all 4 views cleanly with zero leaks
  root.dispose()
  assert_false(k.is_alive())
  assert_false(v.is_alive())
  assert_false(e.is_alive())
  assert_false(s.is_alive())
  assert_true(rt.diagnostics().is_clean())
}

///|
test "regression: first reading keys/values/entries/size inside transient Computed survives recomputes and disposal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let bump = root.with_scope(fn() { @core.Atom::new(rt, 0) })
  let map = root.with_scope(fn() { @map.RxMap::new(rt, [("x", 10), ("y", 20)]) })
  let cap_k : Ref[@list.RxList[String]?] = Ref(None)
  let cap_v : Ref[@list.RxList[Int32]?] = Ref(None)
  let cap_e : Ref[@list.RxList[(String, Int32)]?] = Ref(None)
  let cap_s : Ref[@core.Atom[Int32]?] = Ref(None)
  let comp = root.with_scope(fn() {
    @core.Computed::new(rt, fn() {
      let b = bump.get()
      let k = map.keys()
      let v = map.values()
      let e = map.entries()
      let s = map.size()
      if cap_k.val is None {
        cap_k.val = Some(k)
        cap_v.val = Some(v)
        cap_e.val = Some(e)
        cap_s.val = Some(s)
      }
      b +
      s.get() +
      k.to_array().length() +
      v.to_array().length() +
      e.to_array().length()
    })
  })
  assert_eq(comp.get(), 8)
  bump.set(1)
  assert_eq(comp.get(), 9)
  bump.set(2)
  assert_eq(comp.get(), 10)
  comp.dispose()

  let k = cap_k.val.unwrap()
  let v = cap_v.val.unwrap()
  let e = cap_e.val.unwrap()
  let s = cap_s.val.unwrap()
  assert_true(k.is_alive())
  assert_true(v.is_alive())
  assert_true(e.is_alive())
  assert_true(s.is_alive())

  map.set("z", 30)
  assert_eq(k.to_array(), ["x", "y", "z"])
  assert_eq(v.to_array(), [10, 20, 30])
  assert_eq(e.to_array(), [("x", 10), ("y", 20), ("z", 30)])
  assert_eq(s.get(), 3)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "explicit view disposal rebuilds on demand, and disposed map views leave zero active Arena slots" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let map = root.with_scope(fn() { @map.RxMap::new(rt, [("a", 1), ("b", 2)]) })
  let k1 = map.keys()
  let v1 = map.values()
  let e1 = map.entries()
  let s1 = map.size()

  // Explicitly dispose each view while map stays alive
  k1.dispose()
  v1.dispose()
  e1.dispose()
  s1.dispose()
  assert_false(k1.is_alive())
  assert_false(v1.is_alive())
  assert_false(e1.is_alive())
  assert_false(s1.is_alive())

  // Re-accessing rebuilds live views attached to map.own_scope
  let k2 = map.keys()
  let v2 = map.values()
  let e2 = map.entries()
  let s2 = map.size()
  assert_true(k2.is_alive())
  assert_true(v2.is_alive())
  assert_true(e2.is_alive())
  assert_true(s2.is_alive())
  assert_false(physical_equal(k1, k2))

  map.set("c", 3)
  assert_eq(k2.to_array(), ["a", "b", "c"])
  assert_eq(v2.to_array(), [1, 2, 3])
  assert_eq(e2.to_array(), [("a", 1), ("b", 2), ("c", 3)])
  assert_eq(s2.get(), 3)

  // Dispose map & root completely, then access views on the disposed map
  root.dispose()
  assert_true(rt.diagnostics().is_clean())

  let dead_k = map.keys()
  let dead_v = map.values()
  let dead_e = map.entries()
  let dead_s = map.size()
  assert_false(dead_k.is_alive())
  assert_false(dead_v.is_alive())
  assert_false(dead_e.is_alive())
  assert_eq(dead_k.to_array(), ["a", "b", "c"])
  assert_eq(dead_v.to_array(), [1, 2, 3])
  assert_eq(dead_e.to_array(), [("a", 1), ("b", 2), ("c", 3)])
  assert_eq(dead_s.get(), 3)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "same-batch replace followed by set/update/delete/clear keeps keys/values/entries exact without replay drift" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let key_batch_patches : Array[@patch.ListPatch[String]] = []
  let val_batch_patches : Array[@patch.ListPatch[Int32]] = []
  let (map, keys, values, entries, size_atom) = root.with_scope(fn() {
    let m = @map.RxMap::new(rt, [("a", 1), ("b", 2), ("c", 3)])
    let k = m.keys()
    let v = m.values()
    let e = m.entries()
    let s = m.size()
    ignore(
      k.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          key_batch_patches.push(ps[i])
        }
      }),
    )
    ignore(
      v.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          val_batch_patches.push(ps[i])
        }
      }),
    )
    (m, k, v, e, s)
  })

  // Batch 1: replace + add + update + delete in a single batch
  rt.batch(fn() {
    map.replace([("c", 30), ("d", 4), ("a", 1)])
    map.set("e", 5)
    map.set("c", 300)
    map.delete("a")
  })
  assert_eq(map.peek_entries(), [("c", 300), ("d", 4), ("e", 5)])
  assert_eq(keys.to_array(), ["c", "d", "e"])
  assert_eq(values.to_array(), [300, 4, 5])
  assert_eq(entries.to_array(), [("c", 300), ("d", 4), ("e", 5)])
  assert_eq(size_atom.get(), 3)
  // Verify views stayed in incremental Patch phase (exact incremental ListPatch stream, not FallbackFullRecompute)
  assert_eq(key_batch_patches, [
    @patch.ListPatch::ReplaceAll(old_items=["a", "b", "c"], new_items=[
      "a", "c", "d",
    ]),
    @patch.ListPatch::Splice(start=3, delete_count=0, deleted=[], inserted=["e"]),
    @patch.ListPatch::Splice(start=0, delete_count=1, deleted=["a"], inserted=[]),
  ])
  assert_eq(val_batch_patches, [
    @patch.ListPatch::ReplaceAll(old_items=[1, 2, 3], new_items=[1, 30, 4]),
    @patch.ListPatch::Splice(start=3, delete_count=0, deleted=[], inserted=[5]),
    @patch.ListPatch::SetAt(index=1, old_value=30, new_value=300),
    @patch.ListPatch::Splice(start=0, delete_count=1, deleted=[1], inserted=[]),
  ])

  // Batch 2: update-only replace + delete + clear + add
  rt.batch(fn() {
    map.replace([("c", 301), ("d", 4), ("e", 5)])
    map.delete("d")
    map.clear()
    map.set("x", 10)
    map.set("y", 20)
  })
  assert_eq(map.peek_entries(), [("x", 10), ("y", 20)])
  assert_eq(keys.to_array(), ["x", "y"])
  assert_eq(values.to_array(), [10, 20])
  assert_eq(entries.to_array(), [("x", 10), ("y", 20)])
  assert_eq(size_atom.get(), 2)

  // Batch 3: add then replace deleting the just-added key
  rt.batch(fn() {
    map.set("z", 30)
    map.replace([("y", 200), ("w", 40)])
    map.set("v", 50)
  })
  assert_eq(map.peek_entries(), [("y", 200), ("w", 40), ("v", 50)])
  assert_eq(keys.to_array(), ["y", "w", "v"])
  assert_eq(values.to_array(), [200, 40, 50])
  assert_eq(entries.to_array(), [("y", 200), ("w", 40), ("v", 50)])
  assert_eq(size_atom.get(), 3)

  // Batch 4: delete then re-add same key in same batch moves it to tail
  rt.batch(fn() {
    map.delete("y")
    map.set("y", 999)
  })
  assert_eq(map.peek_entries(), [("w", 40), ("v", 50), ("y", 999)])
  assert_eq(keys.to_array(), ["w", "v", "y"])
  assert_eq(values.to_array(), [40, 50, 999])
  assert_eq(entries.to_array(), [("w", 40), ("v", 50), ("y", 999)])
  assert_eq(size_atom.get(), 3)

  // Mid-batch lazy view initialization must not duplicate earlier batch mutations
  let mid = root.with_scope(fn() { @map.RxMap::empty(rt) })
  let mid_keys : Ref[@list.RxList[String]?] = Ref(None)
  rt.batch(fn() {
    mid.set("first", 1)
    mid_keys.val = Some(mid.keys())
    mid.set("second", 2)
  })
  assert_eq(mid_keys.val.unwrap().to_array(), ["first", "second"])

  // Custom eq respected by replace (equal under custom eq short-circuits)
  let custom_patches : Array[@patch.MapPatch[String, NonEqRecord]] = []
  let custom = root.with_scope(fn() {
    let cm : @map.RxMap[String, NonEqRecord] = @map.RxMap::new_with_eq(
      rt,
      [("k1", { id: 1, label: "a", }), ("k2", { id: 2, label: "b", })],
      fn(a, b) { a.id == b.id },
    )
    ignore(
      cm.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          custom_patches.push(ps[i])
        }
      }),
    )
    cm
  })
  custom.replace([
    ("k1", { id: 1, label: "a2", }),
    ("k2", { id: 2, label: "b2", }),
  ])
  assert_eq(custom_patches.length(), 0)
  custom.replace([
    ("k1", { id: 1, label: "a3", }),
    ("k2", { id: 9, label: "b9", }),
  ])
  assert_eq(custom_patches.length(), 1)
  assert_eq(custom.peek_get("k1").map(fn(r) { r.label }), Some("a"))
  assert_eq(custom.peek_get("k2").map(fn(r) { r.id }), Some(9))

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "RxMap::derived incremental patch, fallback recompute, force_recompute, custom scheduler, and no-glitch views" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let factor = root.with_scope(fn() { @core.Atom::new(rt, 2) })
  let src = root.with_scope(fn() { @map.RxMap::new(rt, [("a", 1), ("b", 2)]) })
  let compute_runs = Ref(0)
  let patch_runs = Ref(0)
  let cleanup_runs = Ref(0)
  let observed_entries : Array[Array[(String, Int32)]] = []

  let der = root.with_scope(fn() {
    let d = @map.RxMap::derived(
      rt,
      compute=fn(ctx, _writer) {
        compute_runs.val += 1
        ctx.on_cleanup(fn() { cleanup_runs.val += 1 })
        ctx.track_channel_same(src.patch_channel())
        ctx.track_atom_fallback(factor)
        let f = factor.peek()
        src.peek_entries().map(fn(p) { (p.0, p.1 * f) })
      },
      apply_patch=fn(_ctx, writer, ps) {
        patch_runs.val += 1
        let f = factor.peek()
        for i = 0; i < ps.length(); i = i + 1 {
          match ps[i] {
            @patch.MapPatch::Add(key~, value~) => writer.set(key, value * f)
            @patch.MapPatch::Update(key~, old_value=_, new_value~) =>
              writer.set(key, new_value * f)
            @patch.MapPatch::Delete(key~, old_value=_) => writer.delete(key)
            @patch.MapPatch::Clear(deleted=_) => writer.clear()
            @patch.MapPatch::Replace(_) =>
              return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    ignore(
      @core.autorun(rt, fn() { observed_entries.push(d.entries().to_array()) }),
    )
    d
  })
  assert_true(der.is_readonly())
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 0)
  assert_eq(der.peek_entries(), [("a", 2), ("b", 4)])
  assert_eq(observed_entries.length(), 1)

  // Incremental patch path
  src.set("c", 3)
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 1)
  assert_eq(der.entries().to_array(), [("a", 2), ("b", 4), ("c", 6)])
  assert_eq(observed_entries.length(), 2)

  // Same-batch multiple upstream mutations coalesce without glitch on derived views
  rt.batch(fn() {
    src.set("a", 10)
    src.delete("b")
  })
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 2)
  assert_eq(der.keys().to_array(), ["a", "c"])
  assert_eq(der.values().to_array(), [20, 6])
  assert_eq(observed_entries.length(), 3)
  assert_eq(observed_entries[2], [("a", 20), ("c", 6)])

  // Fallback triggered by tracked fallback atom
  factor.set(10)
  assert_eq(compute_runs.val, 2)
  assert_eq(cleanup_runs.val, 1)
  assert_eq(der.entries().to_array(), [("a", 100), ("c", 30)])

  // Fallback triggered by returning FallbackFullRecompute from apply_patch
  src.replace([("a", 5), ("d", 6)])
  assert_eq(compute_runs.val, 3)
  assert_eq(cleanup_runs.val, 2)
  assert_eq(der.entries().to_array(), [("a", 50), ("d", 60)])

  // Explicit force_recompute
  der.force_recompute()
  assert_eq(compute_runs.val, 4)
  assert_eq(cleanup_runs.val, 3)
  assert_eq(der.entries().to_array(), [("a", 50), ("d", 60)])

  // Custom QueueScheduler defers derived updates until flush
  let sched = @core.QueueScheduler::new()
  let q_der = root.with_scope(fn() {
    @map.RxMap::derived(
      rt,
      scheduler=sched,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        src.peek_entries()
      },
      apply_patch=fn(_ctx, writer, ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          match ps[i] {
            @patch.MapPatch::Add(key~, value~) => writer.set(key, value)
            @patch.MapPatch::Update(key~, old_value=_, new_value~) =>
              writer.set(key, new_value)
            @patch.MapPatch::Delete(key~, old_value=_) => writer.delete(key)
            @patch.MapPatch::Clear(deleted=_) => writer.clear()
            @patch.MapPatch::Replace(_) =>
              return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
  })
  src.set("e", 7)
  assert_false(q_der.peek_has("e"))
  sched.flush()
  assert_eq(q_der.peek_get("e"), Some(7))

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "RxMap::derived_with_eq supports non-Eq RxList values and writer peek methods" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let src : @list.RxList[(String, Int32)] = root.with_scope(fn() {
    @list.RxList::new(rt, [("a", 1), ("b", 2), ("a", 3)])
  })
  let writer_checks : Array[(Bool, Bool, Int32, Int32, Int32, Int32)] = []
  let grouped : @map.RxMap[String, @list.RxList[Int32]] = root.with_scope(fn() {
    @map.RxMap::derived_with_eq(
      rt,
      eq=fn(a, b) { physical_equal(a, b) },
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        let buckets : Map[String, @list.RxList[Int32]] = Map([])
        let items = src.peek_array()
        for i = 0; i < items.length(); i = i + 1 {
          let (k, v) = items[i]
          match buckets.get(k) {
            Some(l) => l.push(v)
            None => {
              let l = ctx
                .scope()
                .with_scope(fn() { @list.RxList::new(rt, [v]) })
              buckets.set(k, l)
            }
          }
        }
        let out : Array[(String, @list.RxList[Int32])] = []
        buckets.each(fn(k, l) { out.push((k, l)) })
        out
      },
      apply_patch=fn(ctx, writer, ps) {
        writer_checks.push(
          (
            writer.is_alive(),
            writer.peek_has("a"),
            writer.peek_size(),
            writer.peek_keys().length(),
            writer.peek_values().length(),
            writer.peek_entries().length(),
          ),
        )
        for i = 0; i < ps.length(); i = i + 1 {
          match ps[i] {
            @patch.ListPatch::Splice(
              start=_,
              delete_count=_,
              deleted=_,
              inserted~,
            ) =>
              for j = 0; j < inserted.length(); j = j + 1 {
                let (k, v) = inserted[j]
                match writer.peek_get(k) {
                  Some(l) => l.push(v)
                  None => {
                    let l = ctx
                      .scope()
                      .with_scope(fn() { @list.RxList::new(rt, [v]) })
                    writer.set(k, l)
                  }
                }
              }
            @patch.ListPatch::Clear(deleted=_) => writer.clear()
            @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
              let buckets : Map[String, @list.RxList[Int32]] = Map([])
              for j = 0; j < new_items.length(); j = j + 1 {
                let (k, v) = new_items[j]
                match buckets.get(k) {
                  Some(l) => l.push(v)
                  None => {
                    let l = ctx
                      .scope()
                      .with_scope(fn() { @list.RxList::new(rt, [v]) })
                    buckets.set(k, l)
                  }
                }
              }
              let next : Array[(String, @list.RxList[Int32])] = []
              buckets.each(fn(k, l) { next.push((k, l)) })
              writer.replace(next)
            }
            _ => return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
  })
  assert_eq(grouped.keys().to_array(), ["a", "b"])
  assert_eq(grouped.peek_get("a").map(fn(l) { l.peek_array() }), Some([1, 3]))
  src.push(("a", 5))
  src.push(("c", 9))
  assert_eq(grouped.keys().to_array(), ["a", "b", "c"])
  assert_eq(
    grouped.peek_get("a").map(fn(l) { l.peek_array() }),
    Some([1, 3, 5]),
  )
  assert_eq(grouped.peek_get("c").map(fn(l) { l.peek_array() }), Some([9]))
  assert_eq(writer_checks[0], (true, true, 2, 2, 2, 2))
  assert_eq(writer_checks[1], (true, true, 2, 2, 2, 2))
  src.replace_data([("x", 100)])
  assert_eq(grouped.keys().to_array(), ["x"])
  assert_eq(grouped.peek_get("x").map(fn(l) { l.peek_array() }), Some([100]))
  src.clear()
  assert_eq(grouped.keys().to_array(), [])
  assert_eq(grouped.peek_size(), 0)
  // force_recompute on mutable map is a safe no-op
  let mutable_m = root.with_scope(fn() { @map.RxMap::new(rt, [("m", 1)]) })
  mutable_m.force_recompute()
  assert_eq(mutable_m.peek_get("m"), Some(1))

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "batch coalescing, without_owner, pause_collect_child, and reentrant mutation/disposal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 1. batch coalescing
  let batch_callbacks = Ref(0)
  let last_batch_len = Ref(0)
  let autorun_runs = Ref(0)
  let m = root.with_scope(fn() {
    let m : @map.RxMap[String, Int32] = @map.RxMap::empty(rt)
    ignore(
      m.on_change(fn(ps) {
        batch_callbacks.val += 1
        last_batch_len.val = ps.length()
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        autorun_runs.val += 1
        ignore(m.to_array())
      }),
    )
    m
  })
  assert_eq(autorun_runs.val, 1)
  rt.batch(fn() {
    m.set("a", 1)
    m.set("b", 2)
    m.set("a", 10)
    m.delete("b")
  })
  assert_eq(batch_callbacks.val, 1)
  assert_eq(last_batch_len.val, 4)
  assert_eq(autorun_runs.val, 2)

  // 2. without_owner and pause_collect_child detach lifecycle from outer scope
  let outer = rt.create_scope()
  let detached_wo = outer.with_scope(fn() {
    rt.without_owner(fn() { @map.RxMap::new(rt, [("k", 1)]) })
  })
  let detached_paused = outer.with_scope(fn() {
    rt.pause_collect_child()
    let dm = @map.RxMap::new(rt, [("p", 2)])
    rt.resume_collect_child()
    dm
  })
  let wo_keys = detached_wo.keys()
  let paused_vals = detached_paused.values()
  outer.dispose()
  assert_true(detached_wo.is_alive())
  assert_true(detached_paused.is_alive())
  assert_true(wo_keys.is_alive())
  assert_true(paused_vals.is_alive())
  detached_wo.set("k2", 2)
  detached_paused.set("p2", 3)
  assert_eq(wo_keys.to_array(), ["k", "k2"])
  assert_eq(paused_vals.to_array(), [2, 3])
  detached_wo.dispose()
  detached_paused.dispose()
  assert_false(wo_keys.is_alive())
  assert_false(paused_vals.is_alive())

  // 3. reentrant mutation inside on_change
  let re_map = root.with_scope(fn() {
    let rm : @map.RxMap[String, Int32] = @map.RxMap::empty(rt)
    ignore(
      rm.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          match ps[i] {
            @patch.MapPatch::Add(key="trigger", value=v) =>
              rm.set("derived", v * 10)
            _ => ()
          }
        }
      }),
    )
    rm
  })
  re_map.set("trigger", 7)
  assert_eq(re_map.peek_get("derived"), Some(70))

  // 4. reentrant disposal inside on_change
  let disp_map = root.with_scope(fn() {
    let dm = @map.RxMap::new(rt, [("a", 1)])
    ignore(dm.keys())
    ignore(dm.on_change(fn(_ps) { dm.dispose() }))
    dm
  })
  disp_map.set("b", 2)
  assert_false(disp_map.is_alive())

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic: readonly derived RxMap rejects set" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let der = root.with_scope(fn() {
    @map.RxMap::derived(rt, compute=fn(_ctx, _w) { [("a", 1)] }, apply_patch=fn(
      _ctx,
      _w,
      _ps : Array[Unit],
    ) {
      @patch.PatchApplyResult::Applied
    })
  })
  der.set("a", 2)
}

///|
test "panic: readonly derived RxMap rejects delete" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let der = root.with_scope(fn() {
    @map.RxMap::derived(rt, compute=fn(_ctx, _w) { [("a", 1)] }, apply_patch=fn(
      _ctx,
      _w,
      _ps : Array[Unit],
    ) {
      @patch.PatchApplyResult::Applied
    })
  })
  der.delete("a")
}

///|
test "panic: readonly derived RxMap rejects clear" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let der = root.with_scope(fn() {
    @map.RxMap::derived(rt, compute=fn(_ctx, _w) { [("a", 1)] }, apply_patch=fn(
      _ctx,
      _w,
      _ps : Array[Unit],
    ) {
      @patch.PatchApplyResult::Applied
    })
  })
  der.clear()
}

///|
test "panic: readonly derived RxMap rejects replace" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let der = root.with_scope(fn() {
    @map.RxMap::derived(rt, compute=fn(_ctx, _w) { [("a", 1)] }, apply_patch=fn(
      _ctx,
      _w,
      _ps : Array[Unit],
    ) {
      @patch.PatchApplyResult::Applied
    })
  })
  der.replace([("b", 2)])
}

///|
test "spec parity: non-empty indexBy-style derivation, replace views parity, and on_change unsubscribe" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 1. rxMap.spec.ts: derived from RxList.indexBy with non-empty initial source
  let (src, idx) = root.with_scope(fn() {
    let src : @list.RxList[ScoreRow] = @list.RxList::new(rt, [
      { id: 1, score: 1, },
      { id: 2, score: 2, },
      { id: 3, score: 3, },
    ])
    let idx = @map.RxMap::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        src.peek_array().map(fn(row) { (row.id, row) })
      },
      apply_patch=fn(_ctx, writer, ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          match ps[i] {
            @patch.ListPatch::Splice(
              start=_,
              delete_count=_,
              deleted~,
              inserted~,
            ) => {
              for j = 0; j < deleted.length(); j = j + 1 {
                writer.delete(deleted[j].id)
              }
              for j = 0; j < inserted.length(); j = j + 1 {
                writer.set(inserted[j].id, inserted[j])
              }
            }
            @patch.ListPatch::SetAt(index=_, old_value~, new_value~) => {
              if old_value.id != new_value.id {
                writer.delete(old_value.id)
              }
              writer.set(new_value.id, new_value)
            }
            @patch.ListPatch::Clear(deleted=_) => writer.clear()
            @patch.ListPatch::ReplaceAll(old_items=_, new_items~) =>
              writer.replace(new_items.map(fn(row) { (row.id, row) }))
            @patch.ListPatch::Reorder(_) => ()
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    (src, idx)
  })
  assert_eq(idx.keys().to_array(), [1, 2, 3])
  assert_eq(idx.values().to_array(), [
    { id: 1, score: 1, },
    { id: 2, score: 2, },
    { id: 3, score: 3, },
  ])
  src.set(1, { id: 2, score: 20, })
  ignore(src.splice(0, 1))
  assert_eq(idx.keys().to_array(), [2, 3])
  assert_eq(idx.values().to_array(), [
    { id: 2, score: 20, },
    { id: 3, score: 3, },
  ])

  // 2. coverage.spec.ts: RxMap replace updates existing keys & removes old keys + no-op set/delete
  let (rep_map, rep_keys, rep_vals) = root.with_scope(fn() {
    let m = @map.RxMap::new(rt, [("a", 1), ("b", 2)])
    (m, m.keys(), m.values())
  })
  rep_map.replace([("b", 3), ("c", 4)])
  assert_eq(rep_keys.to_array(), ["b", "c"])
  assert_eq(rep_vals.to_array(), [3, 4])
  rep_map.set("b", 3)
  assert_eq(rep_vals.to_array(), [3, 4])
  rep_map.delete("missing")
  assert_eq(rep_keys.to_array(), ["b", "c"])

  // 3. common.spec.ts / coverage.spec.ts: on_change fires per mutation and unsubscribe stops delivery
  let history_len = Ref(0)
  let (obs_map, sub) = root.with_scope(fn() {
    let m : @map.RxMap[Int32, Int32] = @map.RxMap::empty(rt)
    let s = m.on_change(fn(_ps) { history_len.val += 1 })
    (m, s)
  })
  obs_map.set(1, 1)
  assert_eq(history_len.val, 1)
  obs_map.set(2, 2)
  assert_eq(history_len.val, 2)
  sub.dispose()
  obs_map.set(3, 3)
  assert_eq(history_len.val, 2)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "stress: >=100-node dynamic nested RxMap[K, RxList[T]] and view-chain graph tears down with zero residue" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // Nested RxMap[Int32, RxList[Int32]] using physical_equal (non-Eq RxList values)
  let groups : @map.RxMap[Int32, @list.RxList[Int32]] = root.with_scope(fn() {
    @map.RxMap::empty_with_eq(rt, fn(a, b) { physical_equal(a, b) })
  })
  for i = 0; i < 12; i = i + 1 {
    let bucket = root.with_scope(fn() {
      @list.RxList::new(rt, [i * 10, i * 10 + 1])
    })
    groups.set(i, bucket)
  }

  // Primary numeric RxMap + 2-level derived RxMap chain + all 4 lazy views
  let base : @map.RxMap[Int32, Int32] = root.with_scope(fn() {
    let init : Array[(Int32, Int32)] = []
    for i = 0; i < 20; i = i + 1 {
      init.push((i, i * 2))
    }
    @map.RxMap::new(rt, init)
  })
  let doubled : @map.RxMap[Int32, Int32] = root.with_scope(fn() {
    @map.RxMap::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(base.patch_channel())
        base.peek_entries().map(fn(p) { (p.0, p.1 * 2) })
      },
      apply_patch=fn(_ctx, writer, ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          match ps[i] {
            @patch.MapPatch::Add(key~, value~) => writer.set(key, value * 2)
            @patch.MapPatch::Update(key~, old_value=_, new_value~) =>
              writer.set(key, new_value * 2)
            @patch.MapPatch::Delete(key~, old_value=_) => writer.delete(key)
            @patch.MapPatch::Clear(deleted=_) => writer.clear()
            @patch.MapPatch::Replace(added~, updated~, deleted~) => {
              for j = 0; j < deleted.length(); j = j + 1 {
                writer.delete(deleted[j].0)
              }
              for j = 0; j < updated.length(); j = j + 1 {
                writer.set(updated[j].0, updated[j].2 * 2)
              }
              for j = 0; j < added.length(); j = j + 1 {
                writer.set(added[j].0, added[j].1 * 2)
              }
            }
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
  })

  // Materialize all 4 lazy views on groups, base, and doubled
  let group_keys = groups.keys()
  let group_vals = groups.values()
  let group_size = groups.size()
  let base_keys = base.keys()
  let base_vals = base.values()
  let base_entries = base.entries()
  let base_size = base.size()
  let der_keys = doubled.keys()
  let der_vals = doubled.values()
  let der_entries = doubled.entries()
  let der_size = doubled.size()

  // Child scopes hosting >=40 fine-grained per-key Computeds + autoruns + nested derived views
  let child_scopes : Array[@core.OwnerScope] = []
  let key_computeds : Array[@core.Computed[Int32]] = []
  let total_autorun_ticks = Ref(0)
  for s = 0; s < 6; s = s + 1 {
    let cs = root.with_scope(fn() { rt.create_scope() })
    child_scopes.push(cs)
    cs.with_scope(fn() {
      for k = 0; k < 6; k = k + 1 {
        let key = s * 4 + k
        let c = @core.Computed::new(rt, fn() {
          let v1 = match base.get(key) {
            Some(v) => v
            None => 0
          }
          let v2 = match doubled.get(key) {
            Some(v) => v
            None => 0
          }
          let glen = match groups.get(key % 12) {
            Some(lst) => lst.length().get()
            None => 0
          }
          v1 + v2 + glen
        })
        ignore(c.get())
        key_computeds.push(c)
      }
      ignore(
        @core.autorun(rt, fn() {
          total_autorun_ticks.val += 1
          ignore(base_size.get())
          ignore(der_size.get())
          ignore(group_size.get())
          ignore(der_keys.length().get())
        }),
      )
    })
  }

  let peak_diag = rt.diagnostics()
  assert_true(peak_diag.total_active_nodes() >= 100)
  assert_true(peak_diag.active_edges > 0)

  // Round 1: batched updates across nested RxList buckets + base RxMap
  rt.batch(fn() {
    for i = 0; i < 5; i = i + 1 {
      base.set(i, i * 10)
    }
    base.set(20, 40)
    base.set(21, 42)
    base.delete(19)
    match groups.peek_get(0) {
      Some(l) => l.push(999)
      None => ()
    }
    let extra_bucket = root.with_scope(fn() { @list.RxList::new(rt, [777]) })
    groups.set(12, extra_bucket)
    groups.delete(11)
  })
  assert_eq(base_size.get(), 21)
  assert_eq(der_size.get(), 21)
  assert_eq(group_size.get(), 12)
  assert_eq(base_keys.to_array().length(), 21)
  assert_eq(base_vals.to_array().length(), 21)
  assert_eq(base_entries.to_array().length(), 21)
  assert_eq(der_keys.to_array().length(), 21)
  assert_eq(der_vals.to_array().length(), 21)
  assert_eq(der_entries.to_array().length(), 21)
  assert_eq(group_keys.to_array().length(), 12)
  assert_eq(group_vals.to_array().length(), 12)
  // key 0: base=0, doubled=0, group[0].len=3 => 3
  assert_eq(key_computeds[0].get(), 3)
  // key 1: base=10, doubled=20, group[1].len=2 => 32
  assert_eq(key_computeds[1].get(), 32)

  // Round 2: dispose half the child scopes dynamically mid-flight
  for s = 0; s < 3; s = s + 1 {
    child_scopes[s].dispose()
  }
  let mid_nodes = rt.diagnostics().total_active_nodes()
  assert_true(mid_nodes < peak_diag.total_active_nodes())

  // Round 3: batched replace + set + delete after partial teardown
  rt.batch(fn() {
    let next_entries : Array[(Int32, Int32)] = []
    for i = 10; i < 25; i = i + 1 {
      next_entries.push((i, i + 100))
    }
    base.replace(next_entries)
    base.set(25, 125)
    base.delete(10)
  })
  assert_eq(base_size.get(), 15)
  assert_eq(der_size.get(), 15)
  assert_eq(doubled.peek_get(25), Some(250))
  assert_eq(der_entries.to_array().length(), 15)
  // Verify surviving computed in child scope 3 (key 12: base=112, doubled=224, group[0].len=3 => 339)
  assert_eq(key_computeds[18].get(), 339)

  // Full teardown -> strict zero residue
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
