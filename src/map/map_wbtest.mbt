///|
test "wb: untracked reads and mutations never allocate key_sigs or lazy views" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches : Array[@patch.MapPatch[String, Int32]] = []
  let map = root.with_scope(fn() {
    let m = RxMap::new(rt, [("a", 1), ("b", 2)])
    ignore(
      m.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          patches.push(batch[i])
        }
      }),
    )
    m
  })
  assert_eq(map.key_sigs.val.length(), 0)
  assert_true(map.size_atom.val is None)
  assert_true(map.keys_view.val is None)
  assert_true(map.values_view.val is None)
  assert_true(map.entries_view.val is None)

  // Untracked reads never allocate key_sigs or lazy views
  assert_eq(map.get("a"), Some(1))
  assert_eq(map.get("missing"), None)
  assert_true(map.has("b"))
  assert_false(map.has("missing"))
  assert_eq(map.peek_get("a"), Some(1))
  assert_true(map.peek_has("b"))
  assert_eq(map.peek_size(), 2)
  assert_eq(map.peek_keys(), ["a", "b"])
  assert_eq(map.peek_values(), [1, 2])
  assert_eq(map.peek_entries(), [("a", 1), ("b", 2)])
  assert_eq(map.key_sigs.val.length(), 0)
  assert_true(map.size_atom.val is None)
  assert_true(map.keys_view.val is None)
  assert_true(map.values_view.val is None)
  assert_true(map.entries_view.val is None)

  // Mutations never allocate key_sigs or lazy views
  map.set("c", 3)
  map.set("a", 10)
  map.delete("b")
  map.replace([("a", 10), ("d", 4)])
  map.clear()
  assert_eq(map.key_sigs.val.length(), 0)
  assert_true(map.size_atom.val is None)
  assert_true(map.keys_view.val is None)
  assert_true(map.values_view.val is None)
  assert_true(map.entries_view.val is None)
  assert_eq(patches.length(), 5)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: to_array and each inside tracking never allocate key_sigs" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let arr_runs = Ref(0)
  let each_runs = Ref(0)
  let last_sum = Ref(0)
  let map = root.with_scope(fn() {
    let m = RxMap::new(rt, [("a", 10), ("b", 20), ("c", 30)])
    ignore(
      @core.autorun(rt, fn() {
        arr_runs.val += 1
        ignore(m.to_array())
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        each_runs.val += 1
        let mut s = 0
        m.each(fn(_k, v) { s += v })
        last_sum.val = s
      }),
    )
    m
  })
  assert_eq(arr_runs.val, 1)
  assert_eq(each_runs.val, 1)
  assert_eq(last_sum.val, 60)
  assert_eq(map.key_sigs.val.length(), 0)

  map.set("d", 40)
  assert_eq(arr_runs.val, 2)
  assert_eq(each_runs.val, 2)
  assert_eq(last_sum.val, 100)
  assert_eq(map.key_sigs.val.length(), 0)

  map.replace([("a", 1), ("e", 2)])
  assert_eq(arr_runs.val, 3)
  assert_eq(each_runs.val, 3)
  assert_eq(last_sum.val, 3)
  assert_eq(map.key_sigs.val.length(), 0)

  map.clear()
  assert_eq(arr_runs.val, 4)
  assert_eq(each_runs.val, 4)
  assert_eq(last_sum.val, 0)
  assert_eq(map.key_sigs.val.length(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: sparse key_sigs allocation, absent-key tracking, and disposal cleanup" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let runs_a = Ref(0)
  let runs_missing = Ref(0)
  let runs_has_x = Ref(0)
  let (map, ca, cm, chx) = root.with_scope(fn() {
    let m = RxMap::new(rt, [("a", 1), ("b", 2)])
    let ca = @core.Computed::new(rt, fn() {
      runs_a.val += 1
      m.get("a")
    })
    let cm = @core.Computed::new(rt, fn() {
      runs_missing.val += 1
      m.get("missing")
    })
    let chx = @core.Computed::new(rt, fn() {
      runs_has_x.val += 1
      m.has("x")
    })
    (m, ca, cm, chx)
  })
  assert_eq(ca.get(), Some(1))
  assert_eq(cm.get(), None)
  assert_false(chx.get())
  assert_eq(map.key_sigs.val.length(), 3)
  assert_true(map.key_sigs.val.contains("a"))
  assert_true(map.key_sigs.val.contains("missing"))
  assert_true(map.key_sigs.val.contains("x"))
  assert_false(map.key_sigs.val.contains("b"))

  // Modifying unrelated key "b" wakes none of the three tracked keys
  map.set("b", 200)
  assert_eq(ca.get(), Some(1))
  assert_eq(cm.get(), None)
  assert_false(chx.get())
  assert_eq(runs_a.val, 1)
  assert_eq(runs_missing.val, 1)
  assert_eq(runs_has_x.val, 1)

  // Adding previously absent key "missing" wakes only cm
  map.set("missing", 42)
  assert_eq(cm.get(), Some(42))
  assert_eq(runs_missing.val, 2)
  assert_eq(runs_a.val, 1)
  assert_eq(runs_has_x.val, 1)

  // Adding "x" wakes only chx
  map.set("x", 7)
  assert_true(chx.get())
  assert_eq(runs_has_x.val, 2)
  assert_eq(runs_a.val, 1)
  assert_eq(runs_missing.val, 2)

  // Lazily allocate all 4 views and verify cleanup on dispose
  ignore(map.size().get())
  ignore(map.keys().peek_array())
  ignore(map.values().peek_array())
  ignore(map.entries().peek_array())
  assert_true(map.size_atom.val is Some(_))
  assert_true(map.keys_view.val is Some(_))
  assert_true(map.values_view.val is Some(_))
  assert_true(map.entries_view.val is Some(_))

  map.dispose()
  assert_eq(map.key_sigs.val.length(), 0)
  assert_true(map.size_atom.val is None)
  assert_true(map.keys_view.val is None)
  assert_true(map.values_view.val is None)
  assert_true(map.entries_view.val is None)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: teardown reentrancy accessing get/has/size/keys/values/entries leaks zero slots" {
  let rt = @core.Runtime::new()
  let map = RxMap::new(rt, [("a", 1), ("b", 2)])
  let seen_a : Ref[Int32?] = Ref(None)
  let seen_has_b = Ref(false)
  let seen_size = Ref(-1)
  let seen_keys : Ref[Array[String]] = Ref([])
  let seen_vals : Ref[Array[Int32]] = Ref([])
  let seen_entries : Ref[Array[(String, Int32)]] = Ref([])
  map
  .scope()
  .on_cleanup(fn() {
    seen_a.val = map.get("a")
    seen_has_b.val = map.has("b")
    seen_size.val = map.size().get()
    seen_keys.val = map.keys().to_array()
    seen_vals.val = map.values().to_array()
    seen_entries.val = map.entries().to_array()
  })
  map.dispose()
  assert_eq(seen_a.val, Some(1))
  assert_true(seen_has_b.val)
  assert_eq(seen_size.val, 2)
  assert_eq(seen_keys.val, ["a", "b"])
  assert_eq(seen_vals.val, [1, 2])
  assert_eq(seen_entries.val, [("a", 1), ("b", 2)])
  assert_eq(map.key_sigs.val.length(), 0)
  assert_true(map.size_atom.val is None)
  assert_true(map.keys_view.val is None)
  assert_true(map.values_view.val is None)
  assert_true(map.entries_view.val is None)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: derived RxMap clears force_recompute_fn on dispose and preserves lazy invariants" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (src, der) = root.with_scope(fn() {
    let src = RxMap::new(rt, [("k1", 10), ("k2", 20)])
    let der = RxMap::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        src.peek_entries().map(fn(pair) { (pair.0, pair.1 * 2) })
      },
      apply_patch=fn(_ctx, writer, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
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
    (src, der)
  })
  assert_true(der.is_readonly())
  assert_true(der.force_recompute_fn.val is Some(_))
  assert_eq(der.key_sigs.val.length(), 0)
  assert_true(der.size_atom.val is None)

  src.set("k3", 30)
  assert_eq(der.peek_entries(), [("k1", 20), ("k2", 40), ("k3", 60)])
  assert_eq(der.key_sigs.val.length(), 0)

  der.dispose()
  assert_true(der.force_recompute_fn.val is None)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: derived RxMap to_array and each never allocate key_sigs, and view force_recompute stays consistent" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let arr_runs = Ref(0)
  let each_runs = Ref(0)
  let (src, der, keys, vals, entries) = root.with_scope(fn() {
    let src = RxMap::new(rt, [("a", 1), ("b", 2)])
    let der = RxMap::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        src.peek_entries().map(fn(pair) { (pair.0, pair.1 * 10) })
      },
      apply_patch=fn(_ctx, writer, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @patch.MapPatch::Add(key~, value~) => writer.set(key, value * 10)
            @patch.MapPatch::Update(key~, old_value=_, new_value~) =>
              writer.set(key, new_value * 10)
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
      @core.autorun(rt, fn() {
        arr_runs.val += 1
        ignore(der.to_array())
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        each_runs.val += 1
        der.each(fn(_k, _v) { () })
      }),
    )
    (src, der, der.keys(), der.values(), der.entries())
  })
  assert_eq(arr_runs.val, 1)
  assert_eq(each_runs.val, 1)
  assert_eq(der.key_sigs.val.length(), 0)

  src.set("c", 3)
  assert_eq(arr_runs.val, 2)
  assert_eq(each_runs.val, 2)
  assert_eq(der.key_sigs.val.length(), 0)
  assert_eq(keys.to_array(), ["a", "b", "c"])
  assert_eq(vals.to_array(), [10, 20, 30])
  assert_eq(entries.to_array(), [("a", 10), ("b", 20), ("c", 30)])

  // Manual force_recompute on views rebuilds internal key_to_idx cleanly
  keys.force_recompute()
  vals.force_recompute()
  entries.force_recompute()
  src.set("b", 22)
  src.delete("a")
  assert_eq(keys.to_array(), ["b", "c"])
  assert_eq(vals.to_array(), [220, 30])
  assert_eq(entries.to_array(), [("b", 220), ("c", 30)])
  assert_eq(der.key_sigs.val.length(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: RxMap releases data, key_sigs, and views on clear, delete-to-empty, and dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (m, keys, vals, entries) = root.with_scope(() => {
    let m : RxMap[Int32, String] = RxMap::new(rt, [])
    for i = 0; i < 200; i = i + 1 {
      m.set(i, "v-" + i.to_string())
    }
    let keys = m.keys()
    let vals = m.values()
    let entries = m.entries()
    ignore(
      @core.autorun(rt, fn() {
        ignore(m.has(1))
        ignore(m.get(2))
      }),
    )
    assert_eq(m.key_sigs.val.length(), 2)
    assert_eq(keys.peek_length(), 200)
    assert_eq(vals.peek_length(), 200)
    assert_eq(entries.peek_length(), 200)
    (m, keys, vals, entries)
  })
  m.clear()
  assert_eq(m.peek_size(), 0)
  assert_eq(keys.peek_length(), 0)
  assert_eq(vals.peek_length(), 0)
  assert_eq(entries.peek_length(), 0)

  // Delete down to empty resets data map
  m.set(1, "one")
  m.delete(1)
  assert_eq(m.peek_size(), 0)
  assert_eq(keys.peek_length(), 0)

  // Dispose releases key_sigs and views while preserving peek_size contract
  m.set(7, "seven")
  root.dispose()
  assert_false(m.is_alive())
  assert_eq(m.key_sigs.val.length(), 0)
  assert_eq(m.peek_size(), 1)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: RxMap views scrub vacated tail slots across non-sparse Delete, Replace, and idx 0 overwrite" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (m, keys, vals, entries) = root.with_scope(() => {
    let m = RxMap::new(rt, [
      ("k0", "v0"),
      ("k1", "v1"),
      ("k2", "v2"),
      ("k3", "v3"),
      ("k4", "v4"),
    ])
    (m, m.keys(), m.values(), m.entries())
  })
  assert_eq(keys.peek_length(), 5)
  assert_eq(vals.peek_length(), 5)
  assert_eq(entries.peek_length(), 5)
  // Delete tail element leaving length < capacity, then overwrite idx 0 in place
  m.delete("k4")
  m.set("k0", "v0-updated")
  assert_eq(keys.to_array(), ["k0", "k1", "k2", "k3"])
  assert_eq(vals.to_array(), ["v0-updated", "v1", "v2", "v3"])
  assert_eq(entries.to_array(), [
    ("k0", "v0-updated"),
    ("k1", "v1"),
    ("k2", "v2"),
    ("k3", "v3"),
  ])
  // Non-sparse Replace shrink
  m.replace([("k0", "v0-final"), ("k1", "v1-final"), ("k2", "v2-final")])
  assert_eq(keys.to_array(), ["k0", "k1", "k2"])
  assert_eq(vals.to_array(), ["v0-final", "v1-final", "v2-final"])
  assert_eq(entries.to_array(), [
    ("k0", "v0-final"),
    ("k1", "v1-final"),
    ("k2", "v2-final"),
  ])
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
