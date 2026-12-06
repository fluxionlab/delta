///|
test "constructors, dedup init, defensive copies, peek reads, and idempotent dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let init : Array[Int32] = [1, 2, 1, 3, 2]
  let (set, empty) : (@set.RxSet[Int32], @set.RxSet[Int32]) = root.with_scope(fn() {
    (@set.RxSet::new(rt, init), @set.RxSet::empty(rt))
  })
  init.push(999)
  assert_eq(set.peek_array(), [1, 2, 3])
  assert_eq(set.peek_size(), 3)
  assert_true(set.peek_has(1))
  assert_false(set.peek_has(999))
  assert_false(set.is_readonly())
  assert_true(set.is_alive())
  assert_true(physical_equal(set.runtime(), rt))
  assert_true(set.scope().is_alive())
  assert_true(set.patch_channel().is_alive())

  // Defensive snapshots
  let snap1 = set.peek_array()
  snap1.push(888)
  let snap2 = set.to_array()
  snap2.push(777)
  assert_eq(set.peek_array(), [1, 2, 3])

  assert_eq(empty.peek_size(), 0)
  assert_eq(empty.peek_array(), [])

  // Idempotent dispose and disposed safe no-ops
  set.dispose()
  set.dispose()
  assert_false(set.is_alive())
  assert_false(set.scope().is_alive())
  assert_false(set.patch_channel().is_alive())
  set.add(4)
  set.delete(1)
  set.clear()
  set.replace([9])
  assert_eq(set.peek_array(), [1, 2, 3])

  // Reading has/size/to_list on a disposed set produces fixed/disposed snapshots with 0 active slots
  let h1 = set.has(1)
  let h9 = set.has(9)
  let sz = set.size()
  let lst = set.to_list()
  assert_true(h1.get())
  assert_false(h9.get())
  assert_eq(sz.get(), 3)
  assert_eq(lst.peek_array(), [1, 2, 3])
  assert_false(lst.is_alive())

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "add, delete, clear, replace exact SetPatch emissions, retained order, and short-circuiting" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches : Array[@patch.SetPatch[Int32]] = []
  let set = root.with_scope(fn() {
    let s : @set.RxSet[Int32] = @set.RxSet::empty(rt)
    ignore(
      s.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          patches.push(batch[i])
        }
      }),
    )
    s
  })

  // No-ops on empty set
  set.delete(1)
  set.clear()
  set.replace([])
  assert_eq(patches.length(), 0)

  // Add, duplicate short-circuit, delete, absent short-circuit
  set.add(1)
  set.add(2)
  set.add(3)
  set.add(2) // duplicate -> no patch
  set.delete(99) // absent -> no patch
  set.delete(1)
  assert_eq(set.peek_array(), [2, 3])

  // Replace with duplicates preserves retained relative order and appends new items
  set.replace([3, 4, 2, 4, 5])
  assert_eq(set.peek_array(), [2, 3, 4, 5])

  // Replace with identical logical membership in different order short-circuits
  set.replace([5, 3, 4, 2, 2])
  assert_eq(set.peek_array(), [2, 3, 4, 5])

  // Replace deleting some elements and adding none
  set.replace([3, 5])
  assert_eq(set.peek_array(), [3, 5])

  // Clear non-empty emits Replace(added=[], deleted~), second clear is no-op
  set.clear()
  set.clear()
  assert_eq(set.peek_array(), [])

  assert_eq(patches, [
    @patch.SetPatch::Add(1),
    @patch.SetPatch::Add(2),
    @patch.SetPatch::Add(3),
    @patch.SetPatch::Delete(1),
    @patch.SetPatch::Replace(added=[4, 5], deleted=[]),
    @patch.SetPatch::Replace(added=[], deleted=[2, 4]),
    @patch.SetPatch::Replace(added=[], deleted=[3, 5]),
  ])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "fine-grained has(v): 0 unrelated recomputes, absent watch, replace and clear precision" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let runs_1 = Ref(0)
  let runs_2 = Ref(0)
  let runs_missing = Ref(0)
  let runs_never = Ref(0)
  let (set, c1, c2, cm, cnever) = root.with_scope(fn() {
    let s = @set.RxSet::new(rt, [1, 2, 3])
    let c1 = @core.Computed::new(rt, fn() {
      runs_1.val += 1
      s.has(1).get()
    })
    let c2 = @core.Computed::new(rt, fn() {
      runs_2.val += 1
      s.has(2).get()
    })
    let cm = @core.Computed::new(rt, fn() {
      runs_missing.val += 1
      s.has(4).get()
    })
    let cnever = @core.Computed::new(rt, fn() {
      runs_never.val += 1
      s.has(999).get()
    })
    (s, c1, c2, cm, cnever)
  })
  assert_true(c1.get())
  assert_true(c2.get())
  assert_false(cm.get())
  assert_false(cnever.get())
  assert_eq(runs_1.val, 1)
  assert_eq(runs_2.val, 1)
  assert_eq(runs_missing.val, 1)
  assert_eq(runs_never.val, 1)

  // Deleting 2 wakes ONLY c2
  set.delete(2)
  assert_false(c2.get())
  assert_eq(runs_2.val, 2)
  assert_eq(runs_1.val, 1)
  assert_eq(runs_missing.val, 1)
  assert_eq(runs_never.val, 1)

  // Adding unrelated 50 wakes NONE of c1, c2, cm, cnever
  set.add(50)
  assert_eq(runs_1.val, 1)
  assert_eq(runs_2.val, 2)
  assert_eq(runs_missing.val, 1)
  assert_eq(runs_never.val, 1)

  // Adding previously absent 4 wakes ONLY cm
  set.add(4)
  assert_true(cm.get())
  assert_eq(runs_missing.val, 2)
  assert_eq(runs_1.val, 1)
  assert_eq(runs_2.val, 2)
  assert_eq(runs_never.val, 1)

  // replace: keep 1, add 2, delete 4, leave 999 absent
  set.replace([1, 2, 3])
  assert_true(c1.get())
  assert_true(c2.get())
  assert_false(cm.get())
  assert_false(cnever.get())
  assert_eq(runs_1.val, 1) // unchanged in replace -> 0 wakes
  assert_eq(runs_2.val, 3)
  assert_eq(runs_missing.val, 3)
  assert_eq(runs_never.val, 1)

  // clear: wakes 1 and 2 (present), does NOT wake absent 4 or 999
  set.clear()
  assert_false(c1.get())
  assert_false(c2.get())
  assert_eq(runs_1.val, 2)
  assert_eq(runs_2.val, 4)
  assert_eq(runs_missing.val, 3)
  assert_eq(runs_never.val, 1)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "regression: first reading has/size/to_list inside transient autorun survives reruns and autorun disposal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let trigger = root.with_scope(fn() { @core.Atom::new(rt, 0) })
  let set = root.with_scope(fn() { @set.RxSet::new(rt, [1, 2]) })
  let auto_runs = Ref(0)
  let captured_has : Ref[@core.Atom[Bool]?] = Ref(None)
  let captured_size : Ref[@core.Atom[Int32]?] = Ref(None)
  let captured_list : Ref[@list.RxList[Int32]?] = Ref(None)
  let effect = root.with_scope(fn() {
    @core.autorun(rt, fn() {
      auto_runs.val += 1
      ignore(trigger.get())
      let h = set.has(1)
      let sz = set.size()
      let lst = set.to_list()
      captured_has.val = Some(h)
      captured_size.val = Some(sz)
      captured_list.val = Some(lst)
      ignore(h.get())
      ignore(sz.get())
      ignore(lst.to_array())
    })
  })
  assert_eq(auto_runs.val, 1)
  let h1 = match captured_has.val {
    Some(a) => a
    None => fail("missing has atom")
  }
  let sz = match captured_size.val {
    Some(a) => a
    None => fail("missing size atom")
  }
  let lst = match captured_list.val {
    Some(l) => l
    None => fail("missing to_list view")
  }
  assert_true(h1.is_alive())
  assert_true(sz.is_alive())
  assert_true(lst.is_alive())

  // Rerunning autorun multiple times must NOT dispose has/size/to_list
  trigger.set(1)
  trigger.set(2)
  assert_eq(auto_runs.val, 3)
  assert_true(h1.is_alive())
  assert_true(sz.is_alive())
  assert_true(lst.is_alive())
  assert_true(physical_equal(set.has(1), h1))
  assert_true(physical_equal(set.size(), sz))
  assert_true(physical_equal(set.to_list(), lst))

  // Disposing autorun must NOT dispose has/size/to_list
  effect.dispose()
  assert_true(h1.is_alive())
  assert_true(sz.is_alive())
  assert_true(lst.is_alive())

  // Views continue updating reactively after autorun disposal
  set.add(3)
  set.delete(1)
  assert_false(h1.get())
  assert_eq(sz.get(), 2)
  assert_eq(lst.to_array(), [2, 3])

  // Disposing RxSet disposes all owned views cleanly
  set.dispose()
  assert_false(h1.is_alive())
  assert_false(sz.is_alive())
  assert_false(lst.is_alive())

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "regression: first reading has/size/to_list inside transient Computed survives recomputes and disposal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let trigger = root.with_scope(fn() { @core.Atom::new(rt, 0) })
  let set = root.with_scope(fn() { @set.RxSet::new(rt, [10, 20]) })
  let captured_has : Ref[@core.Atom[Bool]?] = Ref(None)
  let captured_size : Ref[@core.Atom[Int32]?] = Ref(None)
  let captured_list : Ref[@list.RxList[Int32]?] = Ref(None)
  let comp = root.with_scope(fn() {
    @core.Computed::new(rt, fn() {
      let t = trigger.get()
      let h = set.has(10)
      let sz = set.size()
      let lst = set.to_list()
      captured_has.val = Some(h)
      captured_size.val = Some(sz)
      captured_list.val = Some(lst)
      t + sz.get() + (if h.get() { 1 } else { 0 }) + lst.to_array().length()
    })
  })
  assert_eq(comp.get(), 5)
  let h10 = match captured_has.val {
    Some(a) => a
    None => fail("missing has atom")
  }
  let sz = match captured_size.val {
    Some(a) => a
    None => fail("missing size atom")
  }
  let lst = match captured_list.val {
    Some(l) => l
    None => fail("missing to_list view")
  }

  trigger.set(10)
  assert_eq(comp.get(), 15)
  assert_true(h10.is_alive())
  assert_true(sz.is_alive())
  assert_true(lst.is_alive())

  comp.dispose()
  assert_true(h10.is_alive())
  assert_true(sz.is_alive())
  assert_true(lst.is_alive())

  set.add(30)
  set.delete(10)
  assert_false(h10.get())
  assert_eq(sz.get(), 2)
  assert_eq(lst.to_array(), [20, 30])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "to_list incremental patches, same-batch replace + add/delete/clear, mid-batch init, and rebuild" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let list_patches : Array[@patch.ListPatch[Int32]] = []
  let (set, list) = root.with_scope(fn() {
    let s = @set.RxSet::new(rt, [1, 2, 3])
    let l = s.to_list()
    ignore(
      l.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          list_patches.push(ps[i])
        }
      }),
    )
    (s, l)
  })
  assert_true(list.is_readonly())
  assert_eq(list.to_array(), [1, 2, 3])

  // Incremental Add -> Splice insert, Delete -> Splice delete
  set.add(4)
  set.delete(2)
  assert_eq(list.to_array(), [1, 3, 4])
  assert_eq(list_patches, [
    @patch.ListPatch::Splice(start=3, delete_count=0, deleted=[], inserted=[4]),
    @patch.ListPatch::Splice(start=1, delete_count=1, deleted=[2], inserted=[]),
  ])

  // Same-batch replace + add + delete keeps to_list 100% consistent with peek_array
  rt.batch(fn() {
    set.replace([3, 5, 6])
    set.add(7)
    set.delete(3)
  })
  assert_eq(set.peek_array(), [5, 6, 7])
  assert_eq(list.to_array(), [5, 6, 7])

  // Same-batch clear + add
  rt.batch(fn() {
    set.clear()
    set.add(42)
    set.add(43)
  })
  assert_eq(set.peek_array(), [42, 43])
  assert_eq(list.to_array(), [42, 43])

  // Explicit disposal of size() and to_list() rebuilds cleanly on next access
  let sz1 = set.size()
  sz1.dispose()
  list.dispose()
  let sz2 = set.size()
  let list2 = set.to_list()
  assert_true(sz2.is_alive())
  assert_true(list2.is_alive())
  assert_eq(sz2.get(), 2)
  assert_eq(list2.to_array(), [42, 43])
  set.add(44)
  assert_eq(sz2.get(), 3)
  assert_eq(list2.to_array(), [42, 43, 44])

  // Mid-batch initialization of to_list/size/has stays consistent
  let mid_set = root.with_scope(fn() { @set.RxSet::new(rt, [1, 2]) })
  let mid_list : Ref[@list.RxList[Int32]?] = Ref(None)
  let mid_size : Ref[@core.Atom[Int32]?] = Ref(None)
  let mid_has : Ref[@core.Atom[Bool]?] = Ref(None)
  rt.batch(fn() {
    mid_set.add(3)
    mid_list.val = Some(mid_set.to_list())
    mid_size.val = Some(mid_set.size())
    mid_has.val = Some(mid_set.has(4))
    mid_set.add(4)
    mid_set.delete(1)
  })
  assert_eq(mid_set.peek_array(), [2, 3, 4])
  match mid_list.val {
    Some(l) => assert_eq(l.to_array(), [2, 3, 4])
    None => fail("missing mid_list")
  }
  match mid_size.val {
    Some(a) => assert_eq(a.get(), 3)
    None => fail("missing mid_size")
  }
  match mid_has.val {
    Some(a) => assert_true(a.get())
    None => fail("missing mid_has")
  }

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "rxSet.spec.ts alignment: basic, has, difference, intersection, union, symmetricDifference, isSubsetOf, isSupersetOf, isDisjointFrom" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  root.with_scope(fn() raise {
    // basic operations
    let basic = @set.RxSet::new(rt, [1, 2, 3])
    assert_eq(basic.size().get(), 3)
    assert_true(basic.has(1).get())
    assert_false(basic.has(4).get())
    basic.add(4)
    assert_true(basic.has(4).get())
    basic.delete(4)
    assert_false(basic.has(4).get())
    basic.clear()
    assert_eq(basic.size().get(), 0)

    // has
    let s_has = @set.RxSet::new(rt, [1, 2, 3])
    let has1 = s_has.has(1)
    assert_true(has1.get())
    s_has.delete(1)
    assert_false(has1.get())

    // difference
    let d1 = @set.RxSet::new(rt, [1, 2, 3])
    let d2 = @set.RxSet::new(rt, [2, 3, 4])
    let diff = d1.difference(d2)
    assert_eq(diff.to_array(), [1])
    d2.add(1)
    assert_eq(diff.to_array(), [])
    d2.delete(2)
    assert_eq(diff.to_array(), [2])
    d2.delete(4)
    assert_eq(diff.to_array(), [2])
    d2.delete(1)
    assert_eq(diff.to_array(), [2, 1])
    d1.add(4)
    assert_eq(diff.to_array(), [2, 1, 4])

    // intersection
    let i1 = @set.RxSet::new(rt, [1, 2, 3])
    let i2 = @set.RxSet::new(rt, [2, 3, 4])
    let inter = i1.intersection(i2)
    assert_eq(inter.to_array(), [2, 3])
    i2.delete(2)
    assert_eq(inter.to_array(), [3])
    i2.delete(3)
    assert_eq(inter.to_array(), [])
    i2.add(1)
    assert_eq(inter.to_array(), [1])
    i1.add(4)
    assert_eq(inter.to_array(), [1, 4])

    // union
    let u1 = @set.RxSet::new(rt, [1, 2, 3])
    let u2 = @set.RxSet::new(rt, [2, 3, 4])
    let uni = u1.union(u2)
    assert_eq(uni.to_array(), [1, 2, 3, 4])
    u2.delete(2)
    assert_eq(uni.to_array(), [1, 2, 3, 4])
    u2.delete(3)
    assert_eq(uni.to_array(), [1, 2, 3, 4])
    u1.delete(3)
    assert_eq(uni.to_array(), [1, 2, 4])
    u1.delete(2)
    assert_eq(uni.to_array(), [1, 4])
    u1.add(5)
    assert_eq(uni.to_array(), [1, 4, 5])
    u2.add(6)
    assert_eq(uni.to_array(), [1, 4, 5, 6])

    // isSubsetOf + isSupersetOf
    let sub1 = @set.RxSet::new(rt, [1, 2, 3])
    let sub2 = @set.RxSet::new(rt, [2, 3, 4])
    let is_sub = sub1.is_subset_of(sub2)
    let is_sup = sub2.is_superset_of(sub1)
    assert_false(is_sub.get())
    assert_false(is_sup.get())
    sub2.add(1)
    assert_true(is_sub.get())
    assert_true(is_sup.get())
    sub1.add(4)
    assert_true(is_sub.get())
    assert_true(is_sup.get())
    sub1.add(5)
    assert_false(is_sub.get())
    assert_false(is_sup.get())
    sub2.add(5)
    assert_true(is_sub.get())
    assert_true(is_sup.get())

    // symmetricDifference
    let sym1 = @set.RxSet::new(rt, [1, 2, 3])
    let sym2 = @set.RxSet::new(rt, [2, 3, 4])
    let sym = sym1.symmetric_difference(sym2)
    assert_eq(sym.to_array(), [1, 4])
    sym2.add(1)
    assert_eq(sym.to_array(), [4])
    sym2.delete(1)
    assert_eq(sym.to_array(), [4, 1])
    sym1.add(4)
    assert_eq(sym.to_array(), [1])
    sym1.add(5)
    assert_eq(sym.to_array(), [1, 5])

    // isDisjointFrom
    let dj1 = @set.RxSet::new(rt, [1, 2, 3])
    let dj2 = @set.RxSet::new(rt, [4, 5, 6])
    let is_dj = dj1.is_disjoint_from(dj2)
    assert_true(is_dj.get())
    dj2.add(3)
    assert_false(is_dj.get())
    dj2.delete(3)
    assert_true(is_dj.get())
    dj2.add(2)
    assert_false(is_dj.get())
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "set algebra: dual-source same-batch interleaving, chained/diamond derivations, and self-operations" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let sym_batches : Array[Array[@patch.SetPatch[Int32]]] = []
  let uni_batches : Array[Array[@patch.SetPatch[Int32]]] = []
  let (a, b, c, uni, sym, chain) = root.with_scope(fn() {
    let a = @set.RxSet::new(rt, [1, 2])
    let b = @set.RxSet::new(rt, [2, 3])
    let c = @set.RxSet::new(rt, [3, 4])
    let uni = a.union(b)
    let sym = a.symmetric_difference(b)
    // Diamond + chain: (a ∪ b) ∩ (b ∪ c) \ (a ∩ c)
    let u2 = b.union(c)
    let ac = a.intersection(c)
    let chain = uni.intersection(u2).difference(ac)
    ignore(sym.on_change(fn(ps) { sym_batches.push(ps) }))
    ignore(uni.on_change(fn(ps) { uni_batches.push(ps) }))
    (a, b, c, uni, sym, chain)
  })
  assert_eq(sym.to_array(), [1, 3])
  assert_eq(chain.to_array(), [2, 3])

  // Interleaved same-batch transfer: move 1 from a to b -> sym keeps 1 with ZERO patches!
  rt.batch(fn() {
    a.delete(1)
    b.add(1)
  })
  assert_eq(sym.to_array(), [1, 3])
  assert_eq(sym_batches.length(), 0)
  assert_eq(uni.to_array(), [1, 2, 3])
  assert_eq(uni_batches.length(), 0)

  // Same-batch dual add of 99 -> single Add(99) on union, zero patches on sym
  rt.batch(fn() {
    a.add(99)
    b.add(99)
  })
  assert_eq(uni_batches, [[@patch.SetPatch::Add(99)]])
  assert_eq(sym_batches.length(), 0)

  // Chained diamond update
  rt.batch(fn() {
    a.add(4)
    b.delete(3)
    c.add(2)
  })
  // a={2,99,4}, b={2,1,99}, c={3,4,2}
  // a∪b={1,2,99,4}, b∪c={2,1,99,3,4}, (a∪b)∩(b∪c)={1,2,99,4}, a∩c={2,4} => {1,99}
  assert_eq(chain.peek_size(), 2)
  assert_true(chain.peek_has(1))
  assert_true(chain.peek_has(99))
  assert_false(chain.peek_has(2))
  assert_false(chain.peek_has(4))

  // Self-operations: union, intersection, difference, symmetric_difference
  let self_diff_patches : Array[@patch.SetPatch[Int32]] = []
  let self_sym_patches : Array[@patch.SetPatch[Int32]] = []
  let (s, su, si, sd, ss) = root.with_scope(fn() {
    let s = @set.RxSet::new(rt, [10, 20])
    let su = s.union(s)
    let si = s.intersection(s)
    let sd = s.difference(s)
    let ss = s.symmetric_difference(s)
    ignore(
      sd.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          self_diff_patches.push(ps[i])
        }
      }),
    )
    ignore(
      ss.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          self_sym_patches.push(ps[i])
        }
      }),
    )
    (s, su, si, sd, ss)
  })
  assert_eq(su.to_array(), [10, 20])
  assert_eq(si.to_array(), [10, 20])
  assert_eq(sd.to_array(), [])
  assert_eq(ss.to_array(), [])
  s.add(30)
  s.delete(10)
  s.replace([20, 40])
  assert_eq(su.to_array(), [20, 40])
  assert_eq(si.to_array(), [20, 40])
  assert_eq(sd.to_array(), [])
  assert_eq(ss.to_array(), [])
  assert_eq(self_diff_patches.length(), 0)
  assert_eq(self_sym_patches.length(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "boolean predicates: early cutoff zero-recompute, self-operations, and disposed source sets" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let sub_runs = Ref(0)
  let sup_runs = Ref(0)
  let dj_runs = Ref(0)
  let self_sub_runs = Ref(0)
  let (a, b, sub_obs, sup_obs, dj_obs, self_sub, self_dj) = root.with_scope(fn() {
    let a = @set.RxSet::new(rt, [1, 2])
    let b = @set.RxSet::new(rt, [1, 2, 3])
    let is_sub = a.is_subset_of(b)
    let is_sup = b.is_superset_of(a)
    let is_dj = a.is_disjoint_from(b)
    let self_sub = a.is_subset_of(a)
    let self_dj = a.is_disjoint_from(a)
    let sub_obs = @core.Computed::new(rt, fn() {
      sub_runs.val += 1
      is_sub.get()
    })
    let sup_obs = @core.Computed::new(rt, fn() {
      sup_runs.val += 1
      is_sup.get()
    })
    let dj_obs = @core.Computed::new(rt, fn() {
      dj_runs.val += 1
      is_dj.get()
    })
    ignore(
      @core.autorun(rt, fn() {
        self_sub_runs.val += 1
        ignore(self_sub.get())
      }),
    )
    (a, b, sub_obs, sup_obs, dj_obs, self_sub, self_dj)
  })
  assert_true(sub_obs.get())
  assert_true(sup_obs.get())
  assert_false(dj_obs.get())
  assert_true(self_sub.get())
  assert_false(self_dj.get())
  assert_eq(sub_runs.val, 1)
  assert_eq(sup_runs.val, 1)
  assert_eq(dj_runs.val, 1)
  assert_eq(self_sub_runs.val, 1)

  // Non-flipping mutations must trigger ZERO downstream recomputes
  b.add(4)
  b.add(5)
  a.add(3) // still subset of {1,2,3,4,5}, still not disjoint
  assert_true(sub_obs.get())
  assert_true(sup_obs.get())
  assert_false(dj_obs.get())
  assert_eq(sub_runs.val, 1)
  assert_eq(sup_runs.val, 1)
  assert_eq(dj_runs.val, 1)
  assert_eq(self_sub_runs.val, 1)

  // Flipping mutations wake exact affected predicates
  a.add(99)
  assert_false(sub_obs.get())
  assert_false(sup_obs.get())
  assert_false(dj_obs.get())
  assert_eq(sub_runs.val, 2)
  assert_eq(sup_runs.val, 2)
  assert_eq(dj_runs.val, 1) // still not disjoint -> 0 wakes

  // Clear a -> now subset AND disjoint AND self_dj becomes true
  a.clear()
  assert_true(sub_obs.get())
  assert_true(sup_obs.get())
  assert_true(dj_obs.get())
  assert_true(self_sub.get())
  assert_true(self_dj.get())
  assert_eq(sub_runs.val, 3)
  assert_eq(sup_runs.val, 3)
  assert_eq(dj_runs.val, 2)
  assert_eq(self_sub_runs.val, 1) // a ⊆ a never flips

  // Disposed source set: predicates created on or after disposal stay safe and leak-free
  let x = root.with_scope(fn() { @set.RxSet::new(rt, [1, 2]) })
  let y = root.with_scope(fn() { @set.RxSet::new(rt, [1, 2, 3]) })
  x.dispose()
  let pred_after_dispose = root.with_scope(fn() { x.is_subset_of(y) })
  let dj_after_dispose = root.with_scope(fn() { x.is_disjoint_from(y) })
  assert_true(pred_after_dispose.get())
  assert_false(dj_after_dispose.get())
  y.delete(1)
  assert_false(pred_after_dispose.get())
  y.delete(2)
  assert_true(dj_after_dispose.get())

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "boolean predicates: B-01 same-scope derived diamond, symmetric diamond, and detached/paused pred zero glitch" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let sub_log : Array[Bool] = []
  let sup_log : Array[Bool] = []
  let dj_log : Array[Bool] = []
  let (a, b, c) = root.with_scope(fn() {
    let a = @set.RxSet::new(rt, [1, 2])
    let b = @set.RxSet::new(rt, [2, 3])
    let c = @set.RxSet::new(rt, [1, 2, 3])
    let u = a.union(b) // {1, 2, 3}
    let p_sub = u.is_subset_of(c) // true
    let p_sup = c.is_superset_of(u) // true
    let p_dj = u.is_disjoint_from(c) // false
    ignore(@core.autorun(rt, fn() { sub_log.push(p_sub.get()) }))
    ignore(@core.autorun(rt, fn() { sup_log.push(p_sup.get()) }))
    ignore(@core.autorun(rt, fn() { dj_log.push(p_dj.get()) }))
    (a, b, c)
  })
  assert_eq(sub_log, [true])
  assert_eq(sup_log, [true])
  assert_eq(dj_log, [false])

  // B-01 exact diamond: deleting 1 from both a and c in one batch must NEVER glitch [true, false, true]
  rt.batch(fn() {
    a.delete(1)
    c.delete(1)
  })
  assert_eq(sub_log, [true])
  assert_eq(sup_log, [true])
  assert_eq(dj_log, [false])

  // B-01 exact diamond for is_disjoint_from staying true (transferring 1 out of a into c)
  let dj_true_log : Array[Bool] = []
  let (ja, jc) = root.with_scope(fn() {
    let ja = @set.RxSet::new(rt, [1])
    let jb : @set.RxSet[Int32] = @set.RxSet::empty(rt)
    let jc = @set.RxSet::new(rt, [2])
    let ju = ja.union(jb) // {1}
    let p_dj_true = ju.is_disjoint_from(jc) // true
    ignore(@core.autorun(rt, fn() { dj_true_log.push(p_dj_true.get()) }))
    (ja, jc)
  })
  assert_eq(dj_true_log, [true])
  rt.batch(fn() {
    ja.delete(1)
    jc.add(1)
  })
  assert_eq(dj_true_log, [true])

  // Symmetric derived diamond: u1.is_subset_of(u2)
  let sym_log : Array[Bool] = []
  let (s1, s2, s3) = root.with_scope(fn() {
    let s1 = @set.RxSet::new(rt, [10])
    let s2 = @set.RxSet::new(rt, [20])
    let s3 = @set.RxSet::new(rt, [10, 30])
    let u1 = s1.union(s2) // {10, 20}
    let u2 = s2.union(s3) // {20, 10, 30}
    let p = u1.is_subset_of(u2) // true
    ignore(@core.autorun(rt, fn() { sym_log.push(p.get()) }))
    (s1, s2, s3)
  })
  assert_eq(sym_log, [true])
  rt.batch(fn() {
    s1.delete(10)
    s3.delete(10)
  })
  assert_eq(sym_log, [true])

  // Detached (without_owner) & paused (pause_collect_child) pred on root-scoped derived u
  let det_log : Array[Bool] = []
  let paused_log : Array[Bool] = []
  let (da, dc, det_pred, det_eff, paused_pred, paused_eff) = root.with_scope(fn() {
    let da = @set.RxSet::new(rt, [1, 2])
    let db = @set.RxSet::new(rt, [2])
    let dc = @set.RxSet::new(rt, [1, 2])
    let du = da.union(db)
    let (dp, de) = rt.without_owner(fn() {
      let p = du.is_subset_of(dc)
      let e = @core.autorun(rt, fn() { det_log.push(p.get()) })
      (p, e)
    })
    rt.pause_collect_child()
    let pp = du.is_subset_of(dc)
    let pe = @core.autorun(rt, fn() { paused_log.push(pp.get()) })
    rt.resume_collect_child()
    (da, dc, dp, de, pp, pe)
  })
  assert_eq(det_log, [true])
  assert_eq(paused_log, [true])
  rt.batch(fn() {
    da.delete(1)
    dc.delete(1)
  })
  assert_eq(det_log, [true])
  assert_eq(paused_log, [true])
  ignore(b)
  ignore(s2)

  // Dispose detached/paused preds & effects explicitly, then root
  det_eff.dispose()
  det_pred.dispose()
  paused_eff.dispose()
  paused_pred.dispose()
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "boolean predicates: all 4 lifecycle modes zero-residue across is_subset_of, is_superset_of, is_disjoint_from" {
  // Mode 1: early pred.dispose() inside OwnerScope
  let rt1 = @core.Runtime::new()
  let root1 = rt1.create_scope()
  let (s1a, s1b) = root1.with_scope(fn() {
    (@set.RxSet::new(rt1, [1, 2]), @set.RxSet::new(rt1, [1, 2, 3]))
  })
  let baseline_nodes = rt1.diagnostics().total_active_nodes()
  let baseline_edges = rt1.diagnostics().active_edges
  let (p1_sub, p1_sup, p1_dj) = root1.with_scope(fn() {
    (s1a.is_subset_of(s1b), s1b.is_superset_of(s1a), s1a.is_disjoint_from(s1b))
  })
  assert_true(p1_sub.get())
  assert_true(p1_sup.get())
  assert_false(p1_dj.get())
  p1_sub.dispose()
  p1_sup.dispose()
  p1_dj.dispose()
  // All predicate Arena nodes and edges must be freed IMMEDIATELY on pred.dispose()
  assert_eq(rt1.diagnostics().total_active_nodes(), baseline_nodes)
  assert_eq(rt1.diagnostics().active_edges, baseline_edges)
  root1.dispose()
  assert_true(rt1.diagnostics().is_clean())

  // Mode 2: OwnerScope::dispose()
  let rt2 = @core.Runtime::new()
  let root2 = rt2.create_scope()
  root2.with_scope(fn() raise {
    let a = @set.RxSet::new(rt2, [1, 2])
    let b = @set.RxSet::new(rt2, [2, 3])
    let p_sub = a.is_subset_of(b)
    let p_sup = a.is_superset_of(b)
    let p_dj = a.is_disjoint_from(b)
    assert_false(p_sub.get())
    assert_false(p_sup.get())
    assert_false(p_dj.get())
    b.add(1)
    assert_true(p_sub.get())
  })
  root2.dispose()
  assert_true(rt2.diagnostics().is_clean())

  // Mode 3: without_owner standalone pred.dispose()
  let rt3 = @core.Runtime::new()
  let root3 = rt3.create_scope()
  let (a3, b3) = root3.with_scope(fn() {
    (@set.RxSet::new(rt3, [1]), @set.RxSet::new(rt3, [2]))
  })
  let (p3_sub, p3_sup, p3_dj) = rt3.without_owner(fn() {
    (a3.is_subset_of(b3), b3.is_superset_of(a3), a3.is_disjoint_from(b3))
  })
  assert_false(p3_sub.get())
  assert_false(p3_sup.get())
  assert_true(p3_dj.get())
  b3.add(1)
  assert_true(p3_sub.get())
  assert_true(p3_sup.get())
  assert_false(p3_dj.get())
  // Dispose owner of sources first, then standalone preds
  root3.dispose()
  assert_true(p3_sub.is_alive())
  p3_sub.dispose()
  p3_sup.dispose()
  p3_dj.dispose()
  assert_true(rt3.diagnostics().is_clean())

  // Mode 4: pause_collect_child detached pred survives scope disposal then pred.dispose() cleans all
  let rt4 = @core.Runtime::new()
  let root4 = rt4.create_scope()
  let (a4, b4) = root4.with_scope(fn() {
    (@set.RxSet::new(rt4, [1]), @set.RxSet::new(rt4, [1, 2]))
  })
  let inner4 = root4.with_scope(fn() { rt4.create_scope() })
  let (p4_sub, p4_sup, p4_dj) = inner4.with_scope(fn() {
    rt4.pause_collect_child()
    let ps = a4.is_subset_of(b4)
    let pu = b4.is_superset_of(a4)
    let pd = a4.is_disjoint_from(b4)
    rt4.resume_collect_child()
    (ps, pu, pd)
  })
  inner4.dispose()
  assert_true(p4_sub.is_alive())
  assert_true(p4_sup.is_alive())
  assert_true(p4_dj.is_alive())
  a4.add(9)
  assert_false(p4_sub.get())
  assert_false(p4_sup.get())
  assert_false(p4_dj.get())
  p4_sub.dispose()
  p4_sup.dispose()
  p4_dj.dispose()
  root4.dispose()
  assert_true(rt4.diagnostics().is_clean())
}

///|
test "RxSet::derived, RxSetWriter all methods, fallback, force_recompute, and QueueScheduler" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let compute_runs = Ref(0)
  let patch_runs = Ref(0)
  let writer_alive = Ref(false)
  let offset = root.with_scope(fn() { @core.Atom::new(rt, 10) })
  let src = root.with_scope(fn() { @set.RxSet::new(rt, [1, 2]) })
  let sched = @core.QueueScheduler::new()
  let der = root.with_scope(fn() {
    @set.RxSet::derived(
      rt,
      compute=fn(ctx, writer) {
        compute_runs.val += 1
        writer_alive.val = writer.is_alive()
        ctx.track_channel_same(src.patch_channel())
        ctx.track_atom_fallback(offset)
        let off = offset.peek()
        src.peek_array().map(fn(x) { x + off })
      },
      apply_patch=fn(_ctx, writer, patches) {
        patch_runs.val += 1
        let off = offset.peek()
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @patch.SetPatch::Add(x) => {
              let v = x + off
              if !writer.peek_has(v) {
                writer.add(v)
              }
            }
            @patch.SetPatch::Delete(x) => writer.delete(x + off)
            @patch.SetPatch::Replace(added~, deleted~) =>
              if added.is_empty() && deleted.length() == writer.peek_size() {
                writer.clear()
              } else {
                return @patch.PatchApplyResult::FallbackFullRecompute
              }
          }
        }
        ignore(writer.peek_array())
        @patch.PatchApplyResult::Applied
      },
      scheduler=sched,
    )
  })
  assert_true(der.is_readonly())
  assert_true(writer_alive.val)
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 0)
  assert_eq(der.peek_array(), [11, 12])

  // Incremental Add via QueueScheduler
  src.add(3)
  assert_eq(der.peek_array(), [11, 12]) // deferred until flush
  sched.flush()
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 1)
  assert_eq(der.peek_array(), [11, 12, 13])

  // Incremental Delete
  src.delete(2)
  sched.flush()
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 2)
  assert_eq(der.peek_array(), [11, 13])

  // Clear path uses writer.clear()
  src.clear()
  sched.flush()
  assert_eq(compute_runs.val, 1)
  assert_eq(der.peek_array(), [])

  // FallbackFullRecompute returned from apply_patch
  src.replace([5, 6])
  sched.flush()
  assert_eq(compute_runs.val, 2)
  assert_eq(der.peek_array(), [15, 16])

  // Fallback atom dependency triggers full recompute
  offset.set(100)
  sched.flush()
  assert_eq(compute_runs.val, 3)
  assert_eq(der.peek_array(), [105, 106])

  // Explicit force_recompute (coalesced via QueueScheduler)
  der.force_recompute()
  assert_eq(compute_runs.val, 3)
  sched.flush()
  assert_eq(compute_runs.val, 4)
  assert_eq(der.peek_array(), [105, 106])

  // Mutable set force_recompute is a safe no-op
  src.force_recompute()

  // Writer::replace coverage + synchronous force_recompute
  let der2_computes = Ref(0)
  let der2 = root.with_scope(fn() {
    @set.RxSet::derived(
      rt,
      compute=fn(ctx, _w) {
        der2_computes.val += 1
        ctx.track_channel_same(src.patch_channel())
        src.peek_array()
      },
      apply_patch=fn(_ctx, writer, _ps) {
        writer.replace(src.peek_array())
        @patch.PatchApplyResult::Applied
      },
    )
  })
  assert_eq(der2_computes.val, 1)
  src.add(7)
  assert_eq(der2.peek_array(), [5, 6, 7])
  assert_eq(der2_computes.val, 1)
  der2.force_recompute()
  assert_eq(der2_computes.val, 2)
  assert_eq(der2.peek_array(), [5, 6, 7])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "batch coalescing, without_owner, pause_collect_child, and reentrant mutation/disposal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let batches : Array[Array[@patch.SetPatch[Int32]]] = []
  let eff_runs = Ref(0)
  let set = root.with_scope(fn() {
    let s = @set.RxSet::new(rt, [1])
    ignore(s.on_change(fn(ps) { batches.push(ps) }))
    ignore(
      @core.autorun(rt, fn() {
        eff_runs.val += 1
        ignore(s.to_array())
      }),
    )
    s
  })
  assert_eq(eff_runs.val, 1)
  rt.batch(fn() {
    set.add(2)
    set.add(3)
    set.delete(1)
  })
  assert_eq(eff_runs.val, 2)
  assert_eq(batches.length(), 1)
  assert_eq(batches[0], [
    @patch.SetPatch::Add(2),
    @patch.SetPatch::Add(3),
    @patch.SetPatch::Delete(1),
  ])

  // without_owner & pause_collect_child
  let inner = root.with_scope(fn() { rt.create_scope() })
  let detached_set = rt.without_owner(fn() { @set.RxSet::new(rt, [7]) })
  let paused_set = inner.with_scope(fn() {
    rt.pause_collect_child()
    let s = @set.RxSet::new(rt, [8])
    rt.resume_collect_child()
    s
  })
  inner.dispose()
  assert_true(detached_set.is_alive())
  assert_true(paused_set.is_alive())
  detached_set.add(9)
  paused_set.add(10)
  assert_eq(detached_set.peek_array(), [7, 9])
  assert_eq(paused_set.peek_array(), [8, 10])
  detached_set.dispose()
  paused_set.dispose()

  // pause_collect_child while accessing views still attaches views to set's own_scope
  let paused_views_set = root.with_scope(fn() { @set.RxSet::new(rt, [1, 2]) })
  let (pv_has, pv_size, pv_list) = root.with_scope(fn() {
    rt.pause_collect_child()
    let h = paused_views_set.has(1)
    let sz = paused_views_set.size()
    let l = paused_views_set.to_list()
    rt.resume_collect_child()
    (h, sz, l)
  })
  assert_true(pv_has.is_alive())
  assert_true(pv_size.is_alive())
  assert_true(pv_list.is_alive())
  paused_views_set.dispose()
  assert_false(pv_has.is_alive())
  assert_false(pv_size.is_alive())
  assert_false(pv_list.is_alive())

  // Derived set views (has/size/to_list) stay synchronized with algebra updates
  let (va, vb, vu) = root.with_scope(fn() {
    let va = @set.RxSet::new(rt, [1, 2])
    let vb = @set.RxSet::new(rt, [2, 3])
    let vu = va.union(vb)
    (va, vb, vu)
  })
  assert_eq(vu.size().get(), 3)
  assert_true(vu.has(3).get())
  assert_eq(vu.to_list().to_array(), [1, 2, 3])
  vb.delete(3)
  va.add(4)
  assert_eq(vu.size().get(), 3)
  assert_false(vu.has(3).get())
  assert_true(vu.has(4).get())
  assert_eq(vu.to_list().to_array(), [1, 2, 4])

  // Reentrant mutation inside on_change
  let reent = root.with_scope(fn() {
    let s = @set.RxSet::new(rt, [1])
    ignore(
      s.on_change(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          match ps[i] {
            @patch.SetPatch::Add(2) => s.add(3)
            _ => ()
          }
        }
      }),
    )
    s
  })
  reent.add(2)
  assert_eq(reent.peek_array(), [1, 2, 3])

  // Reentrant dispose inside on_change
  let disp_set = root.with_scope(fn() {
    let s = @set.RxSet::new(rt, [1])
    ignore(s.to_list())
    ignore(s.on_change(fn(_ps) { s.dispose() }))
    s
  })
  disp_set.add(2)
  assert_false(disp_set.is_alive())

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic: readonly derived RxSet rejects add" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let der = root.with_scope(fn() {
    @set.RxSet::derived(rt, compute=fn(_ctx, _w) { [1] }, apply_patch=fn(
      _ctx,
      _w,
      _ps : Array[Unit],
    ) {
      @patch.PatchApplyResult::Applied
    })
  })
  der.add(2)
}

///|
test "panic: readonly derived RxSet rejects delete" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let der = root.with_scope(fn() {
    @set.RxSet::derived(rt, compute=fn(_ctx, _w) { [1] }, apply_patch=fn(
      _ctx,
      _w,
      _ps : Array[Unit],
    ) {
      @patch.PatchApplyResult::Applied
    })
  })
  der.delete(1)
}

///|
test "panic: readonly derived RxSet rejects clear" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let der = root.with_scope(fn() {
    @set.RxSet::derived(rt, compute=fn(_ctx, _w) { [1] }, apply_patch=fn(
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
test "panic: readonly derived RxSet rejects replace" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let der = root.with_scope(fn() {
    @set.RxSet::derived(rt, compute=fn(_ctx, _w) { [1] }, apply_patch=fn(
      _ctx,
      _w,
      _ps : Array[Unit],
    ) {
      @patch.PatchApplyResult::Applied
    })
  })
  der.replace([2])
}

///|
test "panic: union result is readonly and rejects mutation" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let u = root.with_scope(fn() {
    let a = @set.RxSet::new(rt, [1])
    let b = @set.RxSet::new(rt, [2])
    a.union(b)
  })
  u.add(3)
}

///|
test "panic: union rejects cross-Runtime RxSet" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let a = @set.RxSet::new(rt1, [1])
  let b = @set.RxSet::new(rt2, [2])
  ignore(a.union(b))
}

///|
test "panic: intersection rejects cross-Runtime RxSet" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let a = @set.RxSet::new(rt1, [1])
  let b = @set.RxSet::new(rt2, [2])
  ignore(a.intersection(b))
}

///|
test "panic: difference rejects cross-Runtime RxSet" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let a = @set.RxSet::new(rt1, [1])
  let b = @set.RxSet::new(rt2, [2])
  ignore(a.difference(b))
}

///|
test "panic: symmetric_difference rejects cross-Runtime RxSet" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let a = @set.RxSet::new(rt1, [1])
  let b = @set.RxSet::new(rt2, [2])
  ignore(a.symmetric_difference(b))
}

///|
test "panic: is_subset_of rejects cross-Runtime RxSet" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let a = @set.RxSet::new(rt1, [1])
  let b = @set.RxSet::new(rt2, [2])
  ignore(a.is_subset_of(b))
}

///|
test "panic: is_superset_of rejects cross-Runtime RxSet" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let a = @set.RxSet::new(rt1, [1])
  let b = @set.RxSet::new(rt2, [2])
  ignore(a.is_superset_of(b))
}

///|
test "panic: is_disjoint_from rejects cross-Runtime RxSet" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let a = @set.RxSet::new(rt1, [1])
  let b = @set.RxSet::new(rt2, [2])
  ignore(a.is_disjoint_from(b))
}

///|
test "spec parity: disposed boolean predicates freeze value and stop internal updates, on_change unsubscribe" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 1. coverage.spec.ts: RxSet derived boolean destroy stops internal updates
  let (left, right) = root.with_scope(fn() {
    (@set.RxSet::new(rt, [1, 2]), @set.RxSet::new(rt, [2]))
  })
  let baseline_nodes = rt.diagnostics().total_active_nodes()
  let baseline_edges = rt.diagnostics().active_edges
  let (disjoint, subset, superset) = root.with_scope(fn() {
    (
      left.is_disjoint_from(right),
      right.is_subset_of(left),
      left.is_superset_of(right),
    )
  })
  assert_false(disjoint.get())
  assert_true(subset.get())
  assert_true(superset.get())

  disjoint.dispose()
  subset.dispose()
  superset.dispose()
  assert_eq(rt.diagnostics().total_active_nodes(), baseline_nodes)
  assert_eq(rt.diagnostics().active_edges, baseline_edges)

  // Mutating right after disposal must not update disposed predicates
  right.delete(2)
  assert_false(disjoint.get())
  assert_true(subset.get())
  assert_true(superset.get())

  // 2. common.spec.ts / coverage.spec.ts: on_change fires per mutation and unsubscribe stops delivery
  let history_len = Ref(0)
  let (obs_set, sub) = root.with_scope(fn() {
    let s : @set.RxSet[Int32] = @set.RxSet::empty(rt)
    let sub = s.on_change(fn(_ps) { history_len.val += 1 })
    (s, sub)
  })
  obs_set.add(1)
  assert_eq(history_len.val, 1)
  obs_set.add(2)
  assert_eq(history_len.val, 2)
  sub.dispose()
  obs_set.add(3)
  assert_eq(history_len.val, 2)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "stress: >=100-node dynamic nested RxSet algebra, boolean predicates, and to_list graph tears down with zero residue" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 6 base RxSets
  let bases : Array[@set.RxSet[Int32]] = []
  for b = 0; b < 6; b = b + 1 {
    let init : Array[Int32] = []
    for k = 0; k < 12; k = k + 1 {
      init.push(b * 6 + k)
    }
    let s = root.with_scope(fn() { @set.RxSet::new(rt, init) })
    bases.push(s)
  }

  // Multi-level incremental set algebra network + to_list views + boolean predicates
  let (u01, i12, d23, sym34, chain_top, top_list, top_doubled) = root.with_scope(fn() {
      let u01 = bases[0].union(bases[1])
      let i12 = bases[1].intersection(bases[2])
      let d23 = bases[2].difference(bases[3])
      let sym34 = bases[3].symmetric_difference(bases[4])
      let chain_top = u01.union(d23).difference(i12).symmetric_difference(sym34)
      let top_list = chain_top.to_list()
      let top_doubled = @list.RxList::derived(
        rt,
        compute=fn(ctx, _writer) {
          ctx.track_channel_same(top_list.patch_channel())
          top_list.peek_array().map(fn(x) { x * 2 })
        },
        apply_patch=fn(_ctx, writer, ps) {
          for idx = 0; idx < ps.length(); idx = idx + 1 {
            match ps[idx] {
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
                    inserted=inserted.map(fn(x) { x * 2 }),
                  ),
                )
              @patch.ListPatch::SetAt(index~, old_value=_, new_value~) =>
                writer.set(index, new_value * 2)
              @patch.ListPatch::ReplaceAll(old_items=_, new_items~) =>
                writer.replace_data(new_items.map(fn(x) { x * 2 }))
              @patch.ListPatch::Clear(deleted=_) => writer.clear()
              @patch.ListPatch::Reorder(_) =>
                return @patch.PatchApplyResult::FallbackFullRecompute
            }
          }
          @patch.PatchApplyResult::Applied
        },
      )
      (u01, i12, d23, sym34, chain_top, top_list, top_doubled)
    },
  )

  // 6 child scopes each hosting fine-grained has(v) Computeds, 2 boolean predicates, and an autorun
  let child_scopes : Array[@core.OwnerScope] = []
  let pred_handles : Array[@core.Computed[Bool]] = []
  let has_computeds : Array[@core.Computed[Bool]] = []
  let autorun_ticks = Ref(0)
  for cs_idx = 0; cs_idx < 6; cs_idx = cs_idx + 1 {
    let cs = root.with_scope(fn() { rt.create_scope() })
    child_scopes.push(cs)
    cs.with_scope(fn() {
      let left_s = bases[cs_idx]
      let right_s = bases[(cs_idx + 1) % 6]
      let p_sub = left_s.is_subset_of(u01)
      let p_sup = chain_top.is_superset_of(i12)
      let p_dj = left_s.is_disjoint_from(right_s)
      pred_handles.push(p_sub)
      pred_handles.push(p_sup)
      pred_handles.push(p_dj)
      for item = 0; item < 5; item = item + 1 {
        let target = cs_idx * 5 + item
        let c = @core.Computed::new(rt, fn() { chain_top.has(target).get() })
        ignore(c.get())
        has_computeds.push(c)
      }
      ignore(
        @core.autorun(rt, fn() {
          autorun_ticks.val += 1
          ignore(p_sub.get())
          ignore(p_sup.get())
          ignore(p_dj.get())
          ignore(chain_top.size().get())
        }),
      )
    })
  }

  let peak_diag = rt.diagnostics()
  assert_true(peak_diag.total_active_nodes() >= 100)
  assert_true(peak_diag.active_edges > 0)
  assert_eq(top_list.length().get(), chain_top.size().get())
  assert_eq(top_doubled.length().get(), chain_top.size().get())

  // Round 1: batched multi-source mutations across all 6 sets
  rt.batch(fn() {
    bases[0].add(100)
    bases[1].delete(6)
    bases[2].add(100)
    bases[3].replace([18, 19, 20, 200])
    bases[4].delete(24)
    bases[5].clear()
  })
  assert_eq(top_list.to_array(), chain_top.peek_array())
  assert_eq(top_doubled.to_array(), chain_top.peek_array().map(fn(x) { x * 2 }))
  assert_eq(top_list.length().get(), chain_top.size().get())
  assert_true(u01.peek_has(100))
  assert_true(pred_handles[0].get())
  assert_true(pred_handles[17].get()) // bases[5].is_disjoint_from(bases[0])

  // Round 2: early dispose predicates in scope 0 and dispose child scopes 0..3
  pred_handles[0].dispose()
  pred_handles[1].dispose()
  pred_handles[2].dispose()
  for cs_idx = 0; cs_idx < 3; cs_idx = cs_idx + 1 {
    child_scopes[cs_idx].dispose()
  }
  let mid_nodes = rt.diagnostics().total_active_nodes()
  assert_true(mid_nodes < peak_diag.total_active_nodes())

  // Round 3: further batched updates after partial teardown
  rt.batch(fn() {
    bases[0].delete(100)
    bases[1].add(100)
    bases[2].delete(100)
    bases[4].add(200)
    bases[5].add(300)
  })
  assert_eq(top_list.to_array(), chain_top.peek_array())
  assert_eq(top_doubled.to_array(), chain_top.peek_array().map(fn(x) { x * 2 }))
  assert_eq(has_computeds[25].get(), chain_top.peek_has(25))
  assert_true(d23.is_alive())
  assert_true(sym34.is_alive())

  // Full teardown -> strict zero residue
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
