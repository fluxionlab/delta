///|
test "wb: untracked reads and mutations never allocate item_atoms or lazy views" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches : Array[@patch.SetPatch[Int32]] = []
  let set = root.with_scope(fn() {
    let s = RxSet::new(rt, [1, 2, 3])
    ignore(
      s.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          patches.push(batch[i])
        }
      }),
    )
    s
  })
  assert_eq(set.item_atoms.val.length(), 0)
  assert_true(set.size_atom.val is None)
  assert_true(set.list_view.val is None)

  // Untracked peek reads and coarse reads never allocate item_atoms or views
  assert_true(set.peek_has(1))
  assert_false(set.peek_has(99))
  assert_eq(set.peek_size(), 3)
  assert_eq(set.peek_array(), [1, 2, 3])
  assert_eq(set.to_array(), [1, 2, 3])
  let seen : Array[Int32] = []
  set.each(fn(x) { seen.push(x) })
  assert_eq(seen, [1, 2, 3])
  assert_eq(set.item_atoms.val.length(), 0)
  assert_true(set.size_atom.val is None)
  assert_true(set.list_view.val is None)

  // Mutations never allocate item_atoms or lazy views
  set.add(4)
  set.add(4) // duplicate no-op
  set.delete(2)
  set.delete(99) // absent no-op
  set.replace([1, 5])
  set.clear()
  set.clear() // empty no-op
  assert_eq(set.item_atoms.val.length(), 0)
  assert_true(set.size_atom.val is None)
  assert_true(set.list_view.val is None)
  assert_eq(patches.length(), 4)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: to_array and each inside tracking never allocate item_atoms" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let arr_runs = Ref(0)
  let each_runs = Ref(0)
  let last_sum = Ref(0)
  let set = root.with_scope(fn() {
    let s = RxSet::new(rt, [10, 20, 30])
    ignore(
      @core.autorun(rt, fn() {
        arr_runs.val += 1
        ignore(s.to_array())
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        each_runs.val += 1
        let mut sum = 0
        s.each(fn(x) { sum += x })
        last_sum.val = sum
      }),
    )
    s
  })
  assert_eq(arr_runs.val, 1)
  assert_eq(each_runs.val, 1)
  assert_eq(last_sum.val, 60)
  assert_eq(set.item_atoms.val.length(), 0)

  set.add(40)
  assert_eq(arr_runs.val, 2)
  assert_eq(each_runs.val, 2)
  assert_eq(last_sum.val, 100)
  assert_eq(set.item_atoms.val.length(), 0)

  set.replace([1, 2])
  assert_eq(arr_runs.val, 3)
  assert_eq(each_runs.val, 3)
  assert_eq(last_sum.val, 3)
  assert_eq(set.item_atoms.val.length(), 0)

  set.clear()
  assert_eq(arr_runs.val, 4)
  assert_eq(each_runs.val, 4)
  assert_eq(last_sum.val, 0)
  assert_eq(set.item_atoms.val.length(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: sparse item_atoms allocation, absent-item tracking, external dispose rebuild, and cleanup" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let runs_1 = Ref(0)
  let runs_missing = Ref(0)
  let (set, c1, cm) = root.with_scope(fn() {
    let s = RxSet::new(rt, [1, 2])
    let c1 = @core.Computed::new(rt, fn() {
      runs_1.val += 1
      s.has(1).get()
    })
    let cm = @core.Computed::new(rt, fn() {
      runs_missing.val += 1
      s.has(99).get()
    })
    (s, c1, cm)
  })
  assert_true(c1.get())
  assert_false(cm.get())
  assert_eq(set.item_atoms.val.length(), 2)
  assert_true(set.item_atoms.val.contains(1))
  assert_true(set.item_atoms.val.contains(99))
  assert_false(set.item_atoms.val.contains(2))

  // Modifying unrelated item 2 wakes neither c1 nor cm
  set.delete(2)
  set.add(3)
  assert_true(c1.get())
  assert_false(cm.get())
  assert_eq(runs_1.val, 1)
  assert_eq(runs_missing.val, 1)

  // Adding previously absent item 99 wakes ONLY cm
  set.add(99)
  assert_true(cm.get())
  assert_eq(runs_missing.val, 2)
  assert_eq(runs_1.val, 1)

  // Explicit disposal of cached has(1) atom rebuilds cleanly on next access
  let old_h1 = set.has(1)
  old_h1.dispose()
  assert_false(old_h1.is_alive())
  let new_h1 = set.has(1)
  assert_true(new_h1.is_alive())
  assert_true(new_h1.get())
  set.delete(1)
  assert_false(new_h1.get())

  // Lazily allocate size and to_list and verify cleanup on dispose
  ignore(set.size().get())
  ignore(set.to_list().peek_array())
  assert_true(set.size_atom.val is Some(_))
  assert_true(set.list_view.val is Some(_))

  set.dispose()
  assert_eq(set.item_atoms.val.length(), 0)
  assert_true(set.size_atom.val is None)
  assert_true(set.list_view.val is None)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: teardown reentrancy accessing has/size/to_list leaks zero slots" {
  let rt = @core.Runtime::new()
  let set = RxSet::new(rt, [10, 20])
  let seen_has_10 = Ref(false)
  let seen_has_99 = Ref(true)
  let seen_size = Ref(-1)
  let seen_list : Ref[Array[Int32]] = Ref([])
  set
  .scope()
  .on_cleanup(fn() {
    seen_has_10.val = set.has(10).get()
    seen_has_99.val = set.has(99).get()
    seen_size.val = set.size().get()
    seen_list.val = set.to_list().to_array()
  })
  set.dispose()
  assert_true(seen_has_10.val)
  assert_false(seen_has_99.val)
  assert_eq(seen_size.val, 2)
  assert_eq(seen_list.val, [10, 20])
  assert_eq(set.item_atoms.val.length(), 0)
  assert_true(set.size_atom.val is None)
  assert_true(set.list_view.val is None)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: derived RxSet clears force_recompute_fn and phase_fn on dispose and preserves lazy invariants" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (src, der) = root.with_scope(fn() {
    let src = RxSet::new(rt, [1, 2])
    let der = RxSet::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        src.peek_array().map(fn(x) { x * 10 })
      },
      apply_patch=fn(_ctx, writer, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @patch.SetPatch::Add(x) => writer.add(x * 10)
            @patch.SetPatch::Delete(x) => writer.delete(x * 10)
            @patch.SetPatch::Replace(added~, deleted~) => {
              for j = 0; j < deleted.length(); j = j + 1 {
                writer.delete(deleted[j] * 10)
              }
              for j = 0; j < added.length(); j = j + 1 {
                writer.add(added[j] * 10)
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
  assert_true(der.phase_fn.val is Some(_))
  assert_eq(der.compute_count.val, 1)
  assert_eq(der.item_atoms.val.length(), 0)
  assert_true(der.size_atom.val is None)

  src.add(3)
  assert_eq(der.peek_array(), [10, 20, 30])
  assert_eq(der.compute_count.val, 1)
  assert_eq(der.item_atoms.val.length(), 0)

  der.dispose()
  assert_true(der.force_recompute_fn.val is None)
  assert_true(der.phase_fn.val is None)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: 100-element set algebra operators stay in Patch phase with compute_count == 1" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let init_a : Array[Int32] = []
  let init_b : Array[Int32] = []
  for i = 0; i < 100; i = i + 1 {
    init_a.push(i)
    init_b.push(i + 50)
  }
  let u_patches : Array[@patch.SetPatch[Int32]] = []
  let i_patches : Array[@patch.SetPatch[Int32]] = []
  let d_patches : Array[@patch.SetPatch[Int32]] = []
  let s_patches : Array[@patch.SetPatch[Int32]] = []
  let (a, b, u, inter, diff, sym) = root.with_scope(fn() {
    let a = RxSet::new(rt, init_a)
    let b = RxSet::new(rt, init_b)
    let u = a.union(b)
    let inter = a.intersection(b)
    let diff = a.difference(b)
    let sym = a.symmetric_difference(b)
    ignore(
      u.on_change(fn(ps) {
        for k = 0; k < ps.length(); k = k + 1 {
          u_patches.push(ps[k])
        }
      }),
    )
    ignore(
      inter.on_change(fn(ps) {
        for k = 0; k < ps.length(); k = k + 1 {
          i_patches.push(ps[k])
        }
      }),
    )
    ignore(
      diff.on_change(fn(ps) {
        for k = 0; k < ps.length(); k = k + 1 {
          d_patches.push(ps[k])
        }
      }),
    )
    ignore(
      sym.on_change(fn(ps) {
        for k = 0; k < ps.length(); k = k + 1 {
          s_patches.push(ps[k])
        }
      }),
    )
    (a, b, u, inter, diff, sym)
  })
  assert_eq(u.peek_size(), 150)
  assert_eq(inter.peek_size(), 50)
  assert_eq(diff.peek_size(), 50)
  assert_eq(sym.peek_size(), 100)
  assert_eq(u.compute_count.val, 1)
  assert_eq(inter.compute_count.val, 1)
  assert_eq(diff.compute_count.val, 1)
  assert_eq(sym.compute_count.val, 1)

  // Single-element mutations and partial replace across all 4 operators
  a.add(999)
  b.add(999)
  a.delete(0)
  b.delete(149)
  a.delete(75)
  let next_a : Array[Int32] = []
  for i = 1; i < 100; i = i + 1 {
    if i != 75 {
      next_a.push(i)
    }
  }
  next_a.push(999)
  next_a.push(1000)
  a.replace(next_a) // adds only 1000 via SetPatch::Replace

  // Strict incremental invariant: compute NEVER re-ran beyond initial 1
  assert_eq(u.compute_count.val, 1)
  assert_eq(inter.compute_count.val, 1)
  assert_eq(diff.compute_count.val, 1)
  assert_eq(sym.compute_count.val, 1)
  match u.phase_fn.val {
    Some(f) => assert_eq(f(), @patch.PatchPhase::Patch)
    None => fail("missing phase_fn on union")
  }
  match inter.phase_fn.val {
    Some(f) => assert_eq(f(), @patch.PatchPhase::Patch)
    None => fail("missing phase_fn on intersection")
  }
  match diff.phase_fn.val {
    Some(f) => assert_eq(f(), @patch.PatchPhase::Patch)
    None => fail("missing phase_fn on difference")
  }
  match sym.phase_fn.val {
    Some(f) => assert_eq(f(), @patch.PatchPhase::Patch)
    None => fail("missing phase_fn on symmetric_difference")
  }

  // Exact incremental patches (zero Replace full rebuilds, zero redundant patches)
  assert_eq(u_patches, [
    @patch.SetPatch::Add(999),
    @patch.SetPatch::Delete(0),
    @patch.SetPatch::Delete(149),
    @patch.SetPatch::Add(1000),
  ])
  assert_eq(i_patches, [@patch.SetPatch::Add(999), @patch.SetPatch::Delete(75)])
  assert_eq(d_patches, [
    @patch.SetPatch::Add(999),
    @patch.SetPatch::Delete(999),
    @patch.SetPatch::Delete(0),
    @patch.SetPatch::Add(1000),
  ])
  assert_eq(s_patches, [
    @patch.SetPatch::Add(999),
    @patch.SetPatch::Delete(999),
    @patch.SetPatch::Delete(0),
    @patch.SetPatch::Delete(149),
    @patch.SetPatch::Add(75),
    @patch.SetPatch::Add(1000),
  ])
  assert_eq(u.item_atoms.val.length(), 0)
  assert_eq(inter.item_atoms.val.length(), 0)
  assert_eq(diff.item_atoms.val.length(), 0)
  assert_eq(sym.item_atoms.val.length(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: to_list force_recompute stays consistent and never allocates item_atoms" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (set, list) = root.with_scope(fn() {
    let s = RxSet::new(rt, [1, 2, 3])
    (s, s.to_list())
  })
  assert_eq(list.to_array(), [1, 2, 3])
  assert_eq(set.item_atoms.val.length(), 0)

  list.force_recompute()
  set.add(4)
  set.delete(2)
  assert_eq(list.to_array(), [1, 3, 4])
  assert_eq(set.item_atoms.val.length(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: RxSet releases data, item_atoms, and list view on clear, delete-to-empty, and dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (s, list_view) = root.with_scope(() => {
    let s : RxSet[Int32] = RxSet::new(rt, [])
    for i = 0; i < 200; i = i + 1 {
      s.add(i)
    }
    let list_view = s.to_list()
    ignore(@core.autorun(rt, fn() { ignore(s.has(1).get()) }))
    assert_eq(s.item_atoms.val.length(), 1)
    assert_eq(list_view.peek_length(), 200)
    (s, list_view)
  })
  s.clear()
  assert_eq(s.peek_size(), 0)
  assert_eq(list_view.peek_length(), 0)

  // Delete down to empty resets data map
  s.add(42)
  s.delete(42)
  assert_eq(s.peek_size(), 0)
  assert_eq(list_view.peek_length(), 0)

  // Dispose releases item_atoms and views while preserving peek_size contract
  s.add(9)
  root.dispose()
  assert_false(s.is_alive())
  assert_eq(s.item_atoms.val.length(), 0)
  assert_eq(s.peek_size(), 1)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: RxSet::to_list scrubs vacated tail slots across non-sparse Delete and Replace" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (s, lv) = root.with_scope(() => {
    let s = RxSet::new(rt, ["a", "b", "c", "d", "e", "f"])
    (s, s.to_list())
  })
  assert_eq(lv.to_array(), ["a", "b", "c", "d", "e", "f"])
  // Delete tail element without crossing 1/4 sparse threshold
  s.delete("f")
  assert_eq(lv.to_array(), ["a", "b", "c", "d", "e"])
  // Replace with slightly shorter set without crossing 1/4 sparse threshold
  s.replace(["a", "b", "c"])
  assert_eq(lv.to_array(), ["a", "b", "c"])
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
