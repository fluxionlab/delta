///|
test "wb: append and clear fast paths never allocate index_sigs or length_atom" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches : Array[@patch.ListPatch[Int32]] = []
  let list = root.with_scope(fn() {
    let l = RxList::new(rt, [1, 2])
    ignore(
      l.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          patches.push(batch[i])
        }
      }),
    )
    l
  })
  assert_eq(list.index_sigs.length(), 0)
  assert_true(list.length_atom.val is None)

  // Untracked reads never allocate index_sigs
  assert_eq(list.at(0), Some(1))
  assert_eq(list.at(10), None)
  assert_eq(list.at(-1), None)
  assert_eq(list.peek_at(1), Some(2))
  assert_eq(list.peek_length(), 2)
  assert_eq(list.index_sigs.length(), 0)
  assert_true(list.length_atom.val is None)

  // Pure append fast paths: push, push_all, tail splice
  list.push(3)
  list.push_all([4, 5])
  let del1 = list.splice(5, 0, inserted=[6, 7])
  assert_eq(del1, [])
  assert_eq(list.peek_array(), [1, 2, 3, 4, 5, 6, 7])
  assert_eq(list.index_sigs.length(), 0)
  assert_true(list.length_atom.val is None)

  // Pure clear fast path via clear() and splice(0, len)
  list.clear()
  assert_eq(list.peek_array(), [])
  assert_eq(list.index_sigs.length(), 0)
  assert_true(list.length_atom.val is None)

  list.push_all([10, 20, 30])
  let del2 = list.splice(0, 999)
  assert_eq(del2, [10, 20, 30])
  assert_eq(list.peek_array(), [])
  assert_eq(list.index_sigs.length(), 0)
  assert_eq(patches.length(), 6)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: to_array and each inside tracking never allocate index_sigs" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let arr_runs = Ref(0)
  let each_runs = Ref(0)
  let last_sum = Ref(0)
  let list = root.with_scope(fn() {
    let l = RxList::new(rt, [10, 20, 30])
    ignore(
      @core.autorun(rt, fn() {
        arr_runs.val += 1
        ignore(l.to_array())
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        each_runs.val += 1
        let mut s = 0
        l.each(fn(v, _i) { s += v })
        last_sum.val = s
      }),
    )
    l
  })
  assert_eq(arr_runs.val, 1)
  assert_eq(each_runs.val, 1)
  assert_eq(last_sum.val, 60)
  assert_eq(list.index_sigs.length(), 0)

  list.push(40)
  assert_eq(arr_runs.val, 2)
  assert_eq(each_runs.val, 2)
  assert_eq(last_sum.val, 100)
  assert_eq(list.index_sigs.length(), 0)

  list.clear()
  assert_eq(arr_runs.val, 3)
  assert_eq(each_runs.val, 3)
  assert_eq(last_sum.val, 0)
  assert_eq(list.index_sigs.length(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: sparse index_sigs allocation, negative index skip, and disposal cleanup" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let runs_neg = Ref(0)
  let runs_0 = Ref(0)
  let runs_9 = Ref(0)
  let runs_20 = Ref(0)
  let (list, c_neg, c0, c9, c20) = root.with_scope(fn() {
    let l = RxList::new(rt, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9])
    let cn = @core.Computed::new(rt, fn() {
      runs_neg.val += 1
      l.at(-1)
    })
    let c0 = @core.Computed::new(rt, fn() {
      runs_0.val += 1
      l.at(0)
    })
    let c9 = @core.Computed::new(rt, fn() {
      runs_9.val += 1
      l.at(9)
    })
    let c20 = @core.Computed::new(rt, fn() {
      runs_20.val += 1
      l.at(20)
    })
    (l, cn, c0, c9, c20)
  })
  assert_eq(c_neg.get(), None)
  assert_eq(c0.get(), Some(0))
  assert_eq(c9.get(), Some(9))
  assert_eq(c20.get(), None)
  // Negative index is never allocated; only 0, 9, 20 are tracked
  assert_eq(list.index_sigs.length(), 3)
  assert_true(list.index_sigs.contains(0))
  assert_true(list.index_sigs.contains(9))
  assert_true(list.index_sigs.contains(20))
  assert_false(list.index_sigs.contains(-1))

  // Wide splice (span 10 > index_sigs.length() == 3) hits sparse branch
  let deleted = list.splice(0, 10, inserted=[100])
  assert_eq(deleted.length(), 10)
  assert_eq(c0.get(), Some(100))
  assert_eq(c9.get(), None)
  assert_eq(c20.get(), None)
  assert_eq(c_neg.get(), None)
  assert_eq(runs_0.val, 2)
  assert_eq(runs_9.val, 2)
  assert_eq(runs_20.val, 1)
  assert_eq(runs_neg.val, 1)

  // Ensure length_atom is allocated lazily and cleared on list.dispose()
  ignore(list.length().get())
  assert_true(list.length_atom.val is Some(_))
  list.dispose()
  assert_eq(list.index_sigs.length(), 0)
  assert_true(list.length_atom.val is None)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: teardown reentrancy calling length and at inside own_scope cleanup leaks zero slots" {
  let rt = @core.Runtime::new()
  let list = RxList::new(rt, [1, 2, 3])
  let seen_len = Ref(-1)
  let seen_head : Ref[Int32?] = Ref(None)
  list
  .scope()
  .on_cleanup(fn() {
    seen_len.val = list.length().get()
    seen_head.val = list.at(0)
  })
  list.dispose()
  assert_eq(seen_len.val, 3)
  assert_eq(seen_head.val, Some(1))
  assert_eq(list.index_sigs.length(), 0)
  assert_true(list.length_atom.val is None)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic wb: readonly RxList rejects push" {
  let rt = @core.Runtime::new()
  let list = RxList::new_internal(rt, [1, 2, 3], true)
  assert_true(list.is_readonly())
  list.push(4)
}

///|
test "wb: derived RxList keeps append/clear fast paths without allocating index_sigs or length_atom and clears force_recompute_fn on dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let (src, der) = root.with_scope(fn() {
    let src = RxList::new(rt, [1, 2])
    let der = RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        src.peek_array().map(fn(x) { x * 2 })
      },
      apply_patch=fn(_ctx, writer, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            Splice(start~, delete_count~, deleted=_, inserted~) =>
              ignore(
                writer.splice(
                  start,
                  delete_count,
                  inserted=inserted.map(fn(x) { x * 2 }),
                ),
              )
            Clear(deleted=_) => writer.clear()
            _ => return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    (src, der)
  })
  assert_true(der.is_readonly())
  assert_true(der.force_recompute_fn.val is Some(_))
  assert_eq(der.index_sigs.length(), 0)
  assert_true(der.length_atom.val is None)

  // Incremental append & clear keep index_sigs empty and length_atom None
  src.push(3)
  src.push_all([4, 5])
  assert_eq(der.peek_array(), [2, 4, 6, 8, 10])
  assert_eq(der.index_sigs.length(), 0)
  assert_true(der.length_atom.val is None)

  src.clear()
  assert_eq(der.peek_array(), [])
  assert_eq(der.index_sigs.length(), 0)
  assert_true(der.length_atom.val is None)

  // Fallback recompute also keeps index_sigs empty and length_atom None
  src.push_all([7, 8])
  der.force_recompute()
  assert_eq(der.peek_array(), [14, 16])
  assert_eq(der.index_sigs.length(), 0)
  assert_true(der.length_atom.val is None)

  // Dispose clears force_recompute_fn and leaves zero residue
  der.dispose()
  assert_true(der.force_recompute_fn.val is None)
  assert_eq(der.index_sigs.length(), 0)
  assert_true(der.length_atom.val is None)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: derived RxList to_array and each track iterate_sig without allocating index_sigs" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let arr_snapshots : Array[Array[Int32]] = []
  let sums : Array[Int32] = []
  let (src, der) = root.with_scope(fn() {
    let src = RxList::new(rt, [1, 2, 3])
    let der = RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        src.peek_array().map(fn(x) { x * 3 })
      },
      apply_patch=fn(_ctx, writer, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            Splice(start~, delete_count~, deleted=_, inserted~) =>
              ignore(
                writer.splice(
                  start,
                  delete_count,
                  inserted=inserted.map(fn(x) { x * 3 }),
                ),
              )
            _ => return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    ignore(@core.autorun(rt, fn() { arr_snapshots.push(der.to_array()) }))
    ignore(
      @core.autorun(rt, fn() {
        let mut s = 0
        der.each(fn(v, _i) { s += v })
        sums.push(s)
      }),
    )
    (src, der)
  })
  assert_eq(arr_snapshots, [[3, 6, 9]])
  assert_eq(sums, [18])
  assert_eq(der.index_sigs.length(), 0)

  // Incremental push updates both autoruns without allocating index_sigs
  src.push(4)
  assert_eq(arr_snapshots, [[3, 6, 9], [3, 6, 9, 12]])
  assert_eq(sums, [18, 30])
  assert_eq(der.index_sigs.length(), 0)

  // Fallback swap updates both autoruns without allocating index_sigs
  src.swap(0, 3)
  assert_eq(arr_snapshots, [[3, 6, 9], [3, 6, 9, 12], [12, 6, 9, 3]])
  assert_eq(sums, [18, 30, 30])
  assert_eq(der.index_sigs.length(), 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
