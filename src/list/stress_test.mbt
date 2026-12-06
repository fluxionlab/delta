///|
/// Spec-parity tests derived from read-only `data0` reference suites
/// (`rxList.spec.ts`, `computed.spec.ts`, `coverage.spec.ts`) plus >=100-node
/// deterministic dynamic graph zero-residue stress testing for `RxList[T]` and
/// `PatchableComputed`.

///|
test "parity: destroy releases lazy length() atom diagnostics (rxList.spec.ts:44-58)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  let before_len = rt.diagnostics()
  assert_eq(before_len.active_atoms, 0)

  let len_atom = list.length()
  assert_eq(len_atom.get(), 3)
  let after_len = rt.diagnostics()
  assert_eq(after_len.active_atoms, 1)
  assert_eq(after_len.created_atoms, 1)

  list.push(4)
  assert_eq(len_atom.get(), 4)

  list.dispose()
  assert_false(list.is_alive())
  assert_false(len_atom.is_alive())
  let after_dispose = rt.diagnostics()
  assert_true(after_dispose.is_clean())
  assert_eq(after_dispose.active_atoms, 0)
  assert_eq(after_dispose.active_scopes, 0)
  assert_eq(after_dispose.active_custom_signals, 0)
  assert_eq(after_dispose.active_edges, 0)
}

///|
test "parity: append, splice(0, Int32::max), and clear without index deps keep derived patch path (rxList.spec.ts:100-145)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let observed : Array[@patch.ListPatch[Int32]] = []
  let compute_runs = Ref(0)
  let (src, derived) = root.with_scope(fn() {
    let src = @list.RxList::new(rt, [1, 2])
    let derived = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        compute_runs.val += 1
        ctx.track_channel_same(src.patch_channel())
        src.peek_array().map(fn(x) { x * 2 })
      },
      apply_patch=fn(_ctx, writer, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          let p = patches[i]
          observed.push(p)
          match p {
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
    (src, derived)
  })
  assert_eq(compute_runs.val, 1)
  assert_eq(derived.to_array(), [2, 4])

  // Pure append + splice(0, Int32::max) (equivalent to splice(0, Infinity))
  src.push_all([3, 4])
  assert_eq(derived.to_array(), [2, 4, 6, 8])
  let removed = src.splice(0, 2147483647)
  assert_eq(removed, [1, 2, 3, 4])
  assert_eq(src.to_array(), [])
  assert_eq(derived.to_array(), [])

  // Refill and clear() directly
  src.push_all([1, 2, 3])
  assert_eq(derived.to_array(), [2, 4, 6])
  src.clear()
  assert_eq(src.to_array(), [])
  assert_eq(derived.to_array(), [])

  assert_eq(compute_runs.val, 1)
  assert_eq(observed, [
    @patch.ListPatch::Splice(start=2, delete_count=0, deleted=[], inserted=[
      3, 4,
    ]),
    @patch.ListPatch::Splice(start=0, delete_count=4, deleted=[1, 2, 3, 4], inserted=[]),
    @patch.ListPatch::Splice(start=0, delete_count=0, deleted=[], inserted=[
      1, 2, 3,
    ]),
    @patch.ListPatch::Clear(deleted=[1, 2, 3]),
  ])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "parity: autorun tracking each() re-runs on push, splice, set, reposition, and clear (rxList.spec.ts:613-628)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let each_runs = Ref(0)
  let sums : Array[Int32] = []
  let list = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    ignore(
      @core.autorun(rt, fn() {
        each_runs.val += 1
        let mut s = 0
        l.each(fn(item, _idx) { s += item })
        sums.push(s)
      }),
    )
    l
  })
  assert_eq(each_runs.val, 1)
  assert_eq(sums, [6])

  list.push(4)
  assert_eq(each_runs.val, 2)
  assert_eq(sums, [6, 10])

  ignore(list.splice(1, 1))
  assert_eq(each_runs.val, 3)
  assert_eq(sums, [6, 10, 8])

  list.set(0, 10)
  assert_eq(each_runs.val, 4)
  assert_eq(sums, [6, 10, 8, 17])

  list.reposition(0, 2)
  assert_eq(each_runs.val, 5)
  assert_eq(sums, [6, 10, 8, 17, 17])

  list.clear()
  assert_eq(each_runs.val, 6)
  assert_eq(sums, [6, 10, 8, 17, 17, 0])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "parity: reverse swap, unsorted sort_self, and sequential swap->reposition->sort_self metadata (rxList.spec.ts:1125-1234)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let infos : Array[@patch.ReorderInfo] = []
  let (list, rev_swap, unsorted) = root.with_scope(fn() {
    let list = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    ignore(
      list.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          match batch[i] {
            @patch.ListPatch::Reorder(info) => infos.push(info)
            _ => abort("expected Reorder patch")
          }
        }
      }),
    )
    let rev_swap = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    let unsorted = @list.RxList::new(rt, [3, 1, 5, 2, 4])
    (list, rev_swap, unsorted)
  })

  // Sequential swap(1, 3) -> reposition(1, 3) -> sort_self ascending on the same list
  list.swap(1, 3)
  assert_eq(list.peek_array(), [1, 4, 3, 2, 5])
  assert_eq(infos.length(), 1)
  assert_eq(infos[0].kind, @patch.ReorderKind::Swap)
  assert_eq(infos[0].affected_range, Some((1, 3)))
  assert_eq(infos[0].moved_count, 2)
  assert_eq(infos[0].start, Some(1))
  assert_eq(infos[0].new_start, Some(3))
  assert_eq(infos[0].limit, Some(1))
  assert_eq(infos[0].new_index_of(1), Some(3))
  assert_eq(infos[0].new_index_of(3), Some(1))

  list.reposition(1, 3)
  assert_eq(list.peek_array(), [1, 3, 2, 4, 5])
  assert_eq(infos.length(), 2)
  assert_eq(infos[1].kind, @patch.ReorderKind::Reposition)
  assert_eq(infos[1].affected_range, Some((1, 3)))
  assert_eq(infos[1].moved_count, 3)
  assert_eq(infos[1].start, Some(1))
  assert_eq(infos[1].new_start, Some(3))
  assert_eq(infos[1].limit, Some(1))

  list.sort_self(fn(a, b) { a - b })
  assert_eq(list.peek_array(), [1, 2, 3, 4, 5])
  assert_eq(infos.length(), 3)
  assert_eq(infos[2].kind, @patch.ReorderKind::Sort)
  assert_eq(infos[2].affected_range, Some((1, 2)))
  assert_eq(infos[2].moved_count, 2)
  assert_eq(infos[2].new_index_of(1), Some(2))
  assert_eq(infos[2].new_index_of(2), Some(1))

  // Reverse swap(3, 1) and reverse block swap(3, 1, limit=2)
  let rev_infos : Array[@patch.ReorderInfo] = []
  root.with_scope(fn() {
    ignore(
      rev_swap.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          match batch[i] {
            @patch.ListPatch::Reorder(info) => rev_infos.push(info)
            _ => ()
          }
        }
      }),
    )
  })
  rev_swap.swap(3, 1)
  assert_eq(rev_swap.peek_array(), [1, 4, 3, 2, 5])
  assert_eq(rev_infos[0].kind, @patch.ReorderKind::Swap)
  assert_eq(rev_infos[0].start, Some(3))
  assert_eq(rev_infos[0].new_start, Some(1))
  assert_eq(rev_infos[0].affected_range, Some((1, 3)))

  rev_swap.swap(3, 1, limit=2)
  assert_eq(rev_swap.peek_array(), [1, 2, 5, 4, 3])
  assert_eq(rev_infos[1].start, Some(3))
  assert_eq(rev_infos[1].new_start, Some(1))
  assert_eq(rev_infos[1].limit, Some(2))
  assert_eq(rev_infos[1].affected_range, Some((1, 4)))
  assert_eq(rev_infos[1].moved_count, 4)

  // Unsorted [3, 1, 5, 2, 4] sort_self ascending
  unsorted.sort_self(fn(a, b) { a - b })
  assert_eq(unsorted.peek_array(), [1, 2, 3, 4, 5])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "parity: on_change subscription dispose stops notifications and nested batch flushes at outer boundary (coverage.spec.ts:703-713, computed.spec.ts:229-251)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let history : Array[Int32] = []
  let derived_batches : Array[Int32] = []
  let (list, sub, derived) = root.with_scope(fn() {
    let list : @list.RxList[Int32] = @list.RxList::empty(rt)
    let sub = list.on_change(fn(ps) { history.push(ps.length()) })
    let derived = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(list.patch_channel())
        list.peek_array()
      },
      apply_patch=fn(_ctx, writer, patches) {
        derived_batches.push(patches.length())
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            Splice(start~, delete_count~, deleted=_, inserted~) =>
              ignore(writer.splice(start, delete_count, inserted~))
            SetAt(index~, old_value=_, new_value~) =>
              writer.set(index, new_value)
            _ => return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    (list, sub, derived)
  })

  list.push(1)
  assert_eq(history, [1])
  assert_eq(derived.peek_array(), [1])
  assert_eq(list.patch_channel().subscriber_count(), 2)

  // Explicit sub.dispose() stops notifications immediately while derived stays live
  sub.dispose()
  assert_false(sub.is_alive())
  assert_eq(list.patch_channel().subscriber_count(), 1)
  list.push(2)
  assert_eq(history, [1])
  assert_eq(derived.peek_array(), [1, 2])

  // Nested batch coalesces mutations across levels and flushes derived ONLY once at outer exit
  let mid_lengths : Array[Int32] = []
  let before_batches = derived_batches.length()
  rt.batch(fn() {
    list.push(3)
    mid_lengths.push(derived.peek_length())
    rt.batch(fn() {
      list.push(4)
      list.set(0, 10)
      mid_lengths.push(derived.peek_length())
    })
    // Inner batch exited, outer still open: derived must NOT have flushed yet
    mid_lengths.push(derived.peek_length())
    list.push(5)
  })
  assert_eq(mid_lengths, [2, 2, 2])
  assert_eq(derived_batches.length(), before_batches + 1)
  assert_eq(derived_batches[before_batches], 4)
  assert_eq(derived.peek_array(), [10, 2, 3, 4, 5])

  root.dispose()
  assert_eq(list.patch_channel().subscriber_count(), 0)
  assert_eq(derived.patch_channel().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
fn list_stress_lcg(seed : Ref[Int32]) -> Int32 {
  let next = (seed.val.to_int64() * 1103515245L + 12345L) & 0x7fffffffL
  seed.val = next.to_int()
  seed.val
}

///|
enum MultiSrcPatch {
  Left(@patch.ListPatch[Int32])
  Right(@patch.ListPatch[Int32])
  OffsetChanged
}

///|
fn build_per_item_derived(
  rt : @core.Runtime,
  src : @list.RxList[Int32],
  mult : @core.Atom[Int32],
  item_created : Ref[Int32],
  item_cleaned : Ref[Int32],
) -> @list.RxList[Int32] {
  let item_scopes : Array[@core.OwnerScope] = []
  let spawn_item = fn(
    ctx : @patch.PatchTrackContext[@patch.ListPatch[Int32]],
    item : Int32,
  ) -> (@core.OwnerScope, Int32) {
    let sc = ctx.scope().with_scope(fn() { rt.create_scope() })
    item_created.val += 1
    sc.on_cleanup(fn() { item_cleaned.val += 1 })
    let v = sc.with_scope(fn() {
      let a = @core.Atom::new(rt, item)
      a.peek() * mult.peek()
    })
    (sc, v)
  }
  @list.RxList::derived(
    rt,
    compute=fn(ctx, _writer) {
      ctx.track_channel_same(src.patch_channel())
      ctx.track_atom_fallback(mult)
      item_scopes.clear()
      let raw = src.peek_array()
      let out : Array[Int32] = Array(capacity=raw.length())
      for i = 0; i < raw.length(); i = i + 1 {
        let (sc, v) = spawn_item(ctx, raw[i])
        item_scopes.push(sc)
        out.push(v)
      }
      out
    },
    apply_patch=fn(ctx, writer, patches) {
      for p_i = 0; p_i < patches.length(); p_i = p_i + 1 {
        match patches[p_i] {
          Splice(start~, delete_count~, deleted=_, inserted~) => {
            for k = 0; k < delete_count; k = k + 1 {
              let old_sc = item_scopes.remove(start)
              old_sc.dispose()
            }
            let mapped : Array[Int32] = Array(capacity=inserted.length())
            for k = 0; k < inserted.length(); k = k + 1 {
              let (sc, v) = spawn_item(ctx, inserted[k])
              item_scopes.insert(start + k, sc)
              mapped.push(v)
            }
            ignore(writer.splice(start, delete_count, inserted=mapped))
          }
          SetAt(index~, old_value=_, new_value~) => {
            item_scopes[index].dispose()
            let (sc, v) = spawn_item(ctx, new_value)
            item_scopes[index] = sc
            writer.set(index, v)
          }
          Clear(deleted=_) => {
            for k = 0; k < item_scopes.length(); k = k + 1 {
              item_scopes[k].dispose()
            }
            item_scopes.clear()
            writer.clear()
          }
          Reorder(info) => {
            let moves = info.moves
            let snap : Array[@core.OwnerScope] = Array(capacity=moves.length())
            for k = 0; k < moves.length(); k = k + 1 {
              let (old_i, _) = moves[k]
              snap.push(item_scopes[old_i])
            }
            for k = 0; k < moves.length(); k = k + 1 {
              let (_, new_i) = moves[k]
              item_scopes[new_i] = snap[k]
            }
            writer.reorder_with_info(info)
          }
          ReplaceAll(old_items=_, new_items=_) =>
            return @patch.PatchApplyResult::FallbackFullRecompute
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
fn build_chained_derived(
  rt : @core.Runtime,
  upstream : @list.RxList[Int32],
  addend : Int32,
) -> @list.RxList[Int32] {
  @list.RxList::derived(
    rt,
    compute=fn(ctx, _writer) {
      ctx.track_channel_same(upstream.patch_channel())
      upstream.peek_array().map(fn(x) { x + addend })
    },
    apply_patch=fn(_ctx, writer, patches) {
      for i = 0; i < patches.length(); i = i + 1 {
        match patches[i] {
          Splice(start~, delete_count~, deleted=_, inserted~) =>
            ignore(
              writer.splice(
                start,
                delete_count,
                inserted=inserted.map(fn(x) { x + addend }),
              ),
            )
          SetAt(index~, old_value=_, new_value~) =>
            writer.set(index, new_value + addend)
          Clear(deleted=_) => writer.clear()
          Reorder(info) => writer.reorder_with_info(info)
          ReplaceAll(old_items=_, new_items=_) =>
            return @patch.PatchApplyResult::FallbackFullRecompute
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
fn build_multi_source_derived(
  rt : @core.Runtime,
  left : @list.RxList[Int32],
  right : @list.RxList[Int32],
  offset : @core.Atom[Int32],
) -> @list.RxList[Int32] {
  @list.RxList::derived(
    rt,
    compute=fn(ctx, _writer) {
      ctx.track_channel(left.patch_channel(), fn(p) { MultiSrcPatch::Left(p) })
      ctx.track_channel(right.patch_channel(), fn(p) { MultiSrcPatch::Right(p) })
      ctx.track_atom_with(offset, fn() { MultiSrcPatch::OffsetChanged })
      let off = offset.peek()
      let out : Array[Int32] = []
      let l = left.peek_array()
      let r = right.peek_array()
      for i = 0; i < l.length(); i = i + 1 {
        out.push(l[i] + off)
      }
      for i = 0; i < r.length(); i = i + 1 {
        out.push(r[i] + off)
      }
      out
    },
    apply_patch=fn(_ctx, writer, patches) {
      let off = offset.peek()
      for i = 0; i < patches.length(); i = i + 1 {
        match patches[i] {
          MultiSrcPatch::Left(
            Splice(start~, delete_count~, deleted=_, inserted~),
          ) =>
            ignore(
              writer.splice(
                start,
                delete_count,
                inserted=inserted.map(fn(x) { x + off }),
              ),
            )
          MultiSrcPatch::Left(SetAt(index~, old_value=_, new_value~)) =>
            writer.set(index, new_value + off)
          MultiSrcPatch::Right(
            Splice(start~, delete_count~, deleted=_, inserted~),
          ) => {
            let base = left.peek_length()
            ignore(
              writer.splice(
                base + start,
                delete_count,
                inserted=inserted.map(fn(x) { x + off }),
              ),
            )
          }
          MultiSrcPatch::Right(SetAt(index~, old_value=_, new_value~)) => {
            let base = left.peek_length()
            writer.set(base + index, new_value + off)
          }
          _ => return @patch.PatchApplyResult::FallbackFullRecompute
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
fn build_patchable_sum(
  rt : @core.Runtime,
  src : @list.RxList[Int32],
) -> @patch.PatchableComputed[Int32, @patch.ListPatch[Int32]] {
  @patch.PatchableComputed::new(
    rt,
    compute=fn(ctx) {
      ctx.track_channel_same(src.patch_channel())
      let arr = src.peek_array()
      let mut s = 0
      for i = 0; i < arr.length(); i = i + 1 {
        s += arr[i]
      }
      s
    },
    apply_patch=fn(_ctx, cur, patches) {
      let mut s = cur
      for i = 0; i < patches.length(); i = i + 1 {
        match patches[i] {
          Splice(start=_, delete_count=_, deleted~, inserted~) => {
            for k = 0; k < deleted.length(); k = k + 1 {
              s -= deleted[k]
            }
            for k = 0; k < inserted.length(); k = k + 1 {
              s += inserted[k]
            }
          }
          SetAt(index=_, old_value~, new_value~) =>
            s = s - old_value + new_value
          Clear(deleted=_) => s = 0
          Reorder(_) => ()
          ReplaceAll(old_items=_, new_items=_) =>
            return @patch.PatchOutcome::FallbackFullRecompute
        }
      }
      @patch.PatchOutcome::Applied(s)
    },
  )
}

///|
fn sum_array(arr : Array[Int32]) -> Int32 {
  let mut s = 0
  for i = 0; i < arr.length(); i = i + 1 {
    s += arr[i]
  }
  s
}

///|
test "stress: >=100 dynamic nested RxList & PatchableComputed graph with all mutators, zero index misfires, partial teardown/rebuild, and zero residue" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()
  let seed = Ref(987654321)
  let item_created = Ref(0)
  let item_cleaned = Ref(0)

  let permanent = root.with_scope(fn() { rt.create_scope() })
  let dynamic_branch = Ref(root.with_scope(fn() { rt.create_scope() }))

  // 4 source lists + 2 shared atoms
  let srcs : Array[@list.RxList[Int32]] = []
  let mult_atom = permanent.with_scope(fn() { @core.Atom::new(rt, 2) })
  let off_atom = permanent.with_scope(fn() { @core.Atom::new(rt, 5) })
  permanent.with_scope(fn() {
    srcs.push(@list.RxList::new(rt, [10, 20, 30, 40, 50, 60]))
    srcs.push(@list.RxList::new(rt, [1, 2, 3, 4, 5]))
    srcs.push(@list.RxList::new(rt, [7, 3, 9, 1, 5]))
    srcs.push(@list.RxList::new(rt, [100, 200, 300, 400]))
  })

  // Level-1 per-item OwnerScope derived lists (4)
  let d1 : Array[@list.RxList[Int32]] = []
  for i = 0; i < 4; i = i + 1 {
    let sc = if i < 3 { permanent } else { dynamic_branch.val }
    d1.push(
      sc.with_scope(fn() {
        build_per_item_derived(
          rt,
          srcs[i],
          mult_atom,
          item_created,
          item_cleaned,
        )
      }),
    )
  }

  // Level-2 chained derived lists (2)
  let d2_0 = permanent.with_scope(fn() { build_chained_derived(rt, d1[0], 1) })
  let d2_1 = permanent.with_scope(fn() { build_chained_derived(rt, d1[1], 3) })

  // Multi-source heterogeneous derived lists (2)
  let multi_0 = permanent.with_scope(fn() {
    build_multi_source_derived(rt, srcs[0], srcs[1], off_atom)
  })
  let multi_1 = dynamic_branch.val.with_scope(fn() {
    build_multi_source_derived(rt, d1[2], srcs[3], off_atom)
  })

  // PatchableComputed scalar aggregators (4)
  let sums_pc : Array[@patch.PatchableComputed[Int32, @patch.ListPatch[Int32]]] = []
  permanent.with_scope(fn() {
    sums_pc.push(build_patchable_sum(rt, srcs[0]))
    sums_pc.push(build_patchable_sum(rt, d1[0]))
    sums_pc.push(build_patchable_sum(rt, d2_0))
    sums_pc.push(build_patchable_sum(rt, multi_0))
  })

  // Index-0 isolation watchers for strict zero-misfire assertions (2)
  let src0_at0_runs = Ref(0)
  let d1_0_at0_runs = Ref(0)
  let (src0_at0, d1_0_at0) = permanent.with_scope(fn() {
    let c0 = @core.Computed::new(rt, fn() {
      src0_at0_runs.val += 1
      srcs[0].at(0)
    })
    let c1 = @core.Computed::new(rt, fn() {
      d1_0_at0_runs.val += 1
      d1[0].at(0)
    })
    (c0, c1)
  })
  assert_eq(src0_at0.get(), Some(10))
  assert_eq(d1_0_at0.get(), Some(20))

  // Sparse at(i) Computed watchers (24 total across source & derived lists)
  let sparse_watchers : Array[@core.Computed[Int32?]] = [src0_at0, d1_0_at0]
  for i = 0; i < 4; i = i + 1 {
    let s = srcs[i]
    let d = d1[i]
    let sc = if i < 3 { permanent } else { dynamic_branch.val }
    sc.with_scope(fn() {
      sparse_watchers.push(@core.Computed::new(rt, fn() { s.at(1) }))
      sparse_watchers.push(@core.Computed::new(rt, fn() { s.at(3) }))
      sparse_watchers.push(@core.Computed::new(rt, fn() { s.at(7) }))
      sparse_watchers.push(@core.Computed::new(rt, fn() { d.at(2) }))
      sparse_watchers.push(@core.Computed::new(rt, fn() { d.at(4) }))
    })
  }
  permanent.with_scope(fn() {
    sparse_watchers.push(@core.Computed::new(rt, fn() { d2_0.at(0) }))
    sparse_watchers.push(@core.Computed::new(rt, fn() { multi_0.at(1) }))
  })
  for i = 0; i < sparse_watchers.length(); i = i + 1 {
    ignore(sparse_watchers[i].get())
  }

  // length() Computed / autorun / once watchers (14) — including first read inside transient autorun
  let len_watchers : Array[@core.Computed[Int32]] = []
  let transient_len_eff = @core.autorun(rt, fn() {
    ignore(srcs[0].length().get())
    ignore(d1[0].length().get())
  })
  transient_len_eff.dispose()
  let all_lists = [
    srcs[0],
    srcs[1],
    srcs[2],
    srcs[3],
    d1[0],
    d1[1],
    d1[2],
    d1[3],
    d2_0,
    d2_1,
    multi_0,
    multi_1,
  ]
  for i = 0; i < all_lists.length(); i = i + 1 {
    let l = all_lists[i]
    let sc = if i == 7 || i == 11 { dynamic_branch.val } else { permanent }
    sc.with_scope(fn() {
      let c = @core.Computed::new(rt, fn() { l.length().get() })
      ignore(c.get())
      len_watchers.push(c)
      ignore(@core.autorun(rt, fn() { ignore(l.length().get()) }))
    })
  }
  let once_triggered = Ref(0)
  permanent.with_scope(fn() {
    ignore(
      @core.once(rt, fn() {
        if srcs[0].length().get() != 6 {
          once_triggered.val += 1
          true
        } else {
          false
        }
      }),
    )
  })

  // on_change patch listeners (sync + QueueScheduler, 12) + to_array/each autoruns (16)
  let patch_events = Ref(0)
  let q_patch_events = Ref(0)
  let each_snapshots = Ref(0)
  for i = 0; i < all_lists.length(); i = i + 1 {
    let l = all_lists[i]
    let sc = if i == 7 || i == 11 { dynamic_branch.val } else { permanent }
    sc.with_scope(fn() {
      ignore(l.on_change(fn(ps) { patch_events.val += ps.length() }))
      if i % 2 == 0 {
        ignore(
          l.on_change(scheduler=q, fn(ps) { q_patch_events.val += ps.length() }),
        )
      }
      ignore(
        @core.autorun(rt, fn() {
          ignore(l.to_array())
          l.each(fn(_v, _idx) { each_snapshots.val += 1 })
        }),
      )
    })
  }

  // Assert >= 100 logical reactive nodes and >= 100 active Arena nodes
  let logical_nodes = all_lists.length() +
    2 + // atoms
    sums_pc.length() +
    sparse_watchers.length() +
    len_watchers.length() * 2 +
    all_lists.length() * 2 +
    item_created.val
  assert_true(logical_nodes >= 100)
  assert_true(rt.diagnostics().total_active_nodes() >= 100)

  // Phase 1: Strict zero-misfire check on unrelated tail indices across source & derived
  let before_s0_at0 = src0_at0_runs.val
  let before_d1_at0 = d1_0_at0_runs.val
  srcs[0].set(3, 44)
  srcs[0].push(70)
  srcs[0].push_all([80, 90])
  srcs[0].swap(2, 4)
  srcs[0].reposition(2, 5, limit=2)
  assert_eq(src0_at0.get(), Some(10))
  assert_eq(d1_0_at0.get(), Some(20))
  assert_eq(src0_at0_runs.val, before_s0_at0)
  assert_eq(d1_0_at0_runs.val, before_d1_at0)
  assert_eq(once_triggered.val, 1)

  // Phase 2: 28 deterministic rounds exercising ALL 12+ mutators, batch, fallback,
  //          force_recompute, and mid-run partial teardown + dynamic rebuild
  for round = 0; round < 28; round = round + 1 {
    let pick = list_stress_lcg(seed) % 4
    let lst = srcs[pick]
    let v = list_stress_lcg(seed) % 97 - 20
    match round % 14 {
      0 => lst.push(v)
      1 => lst.push_all([v, v + 1, v + 2])
      2 => ignore(lst.pop())
      3 => ignore(lst.shift())
      4 => lst.unshift(v)
      5 => lst.unshift_all([v, v - 1])
      6 => {
        let len = lst.peek_length()
        if len > 0 {
          let idx = list_stress_lcg(seed) % len
          lst.set(idx, v)
        }
      }
      7 => {
        let len = lst.peek_length()
        let start = if len > 0 {
          list_stress_lcg(seed) % (len + 2) - 2
        } else {
          0
        }
        let del = list_stress_lcg(seed) % 3
        ignore(lst.splice(start, del, inserted=[v, v + 3]))
      }
      8 => {
        let len = lst.peek_length()
        if len >= 4 {
          lst.reposition(0, len - 2, limit=2)
        } else if len >= 2 {
          lst.reposition(0, len - 1)
        }
      }
      9 => {
        let len = lst.peek_length()
        if len >= 4 {
          lst.swap(0, len - 2, limit=2)
        } else if len >= 2 {
          lst.swap(0, len - 1)
        }
      }
      10 => {
        let len = lst.peek_length()
        if len >= 3 {
          lst.reorder([(0, 2), (2, 1), (1, 0)])
        }
      }
      11 => lst.sort_self(fn(a, b) { a - b })
      12 =>
        // Nested batch combining mutations + fallback atom update + force_recompute
        rt.batch(fn() {
          lst.push(v)
          rt.batch(fn() {
            mult_atom.set(if mult_atom.peek() == 2 { 3 } else { 2 })
            off_atom.set(off_atom.peek() + 1)
          })
          d2_0.force_recompute()
        })
      _ =>
        if round == 13 {
          lst.clear()
          lst.push_all([v, v + 5, v + 10, v + 15])
        } else {
          lst.replace_data([v, v + 2, v + 4, v + 6, v + 8])
        }
    }
    if round == 15 {
      // Mid-run partial teardown of dynamic_branch (d1[3], multi_1, watchers, per-item scopes)
      let before_sub_s3 = srcs[3].patch_channel().subscriber_count()
      dynamic_branch.val.dispose()
      assert_false(d1[3].is_alive())
      assert_false(multi_1.is_alive())
      assert_true(srcs[3].patch_channel().subscriber_count() < before_sub_s3)

      // Rebuild a fresh dynamic branch of 25+ nodes under root
      let rebuilt = root.with_scope(fn() { rt.create_scope() })
      dynamic_branch.val = rebuilt
      rebuilt.with_scope(fn() {
        let fresh_d1 = build_per_item_derived(
          rt,
          srcs[3],
          mult_atom,
          item_created,
          item_cleaned,
        )
        let fresh_d2 = build_chained_derived(rt, fresh_d1, 7)
        let fresh_pc = build_patchable_sum(rt, fresh_d2)
        for k = 0; k < 5; k = k + 1 {
          let idx = k
          let c = @core.Computed::new(rt, fn() { fresh_d2.at(idx) })
          ignore(c.get())
        }
        ignore(@core.autorun(rt, fn() { ignore(fresh_d1.length().get()) }))
        ignore(@core.autorun(rt, fn() { ignore(fresh_pc.get()) }))
        ignore(fresh_d2.on_change(fn(_ps) { () }))
      })
    }
    if round % 5 == 0 {
      q.flush()
    }
  }
  q.flush()

  // Phase 3: Exact consistency verification across all surviving permanent nodes
  let m = mult_atom.peek()
  let off = off_atom.peek()
  let s0_arr = srcs[0].peek_array()
  let s1_arr = srcs[1].peek_array()
  let s2_arr = srcs[2].peek_array()
  let exp_d1_0 = s0_arr.map(fn(x) { x * m })
  let exp_d1_1 = s1_arr.map(fn(x) { x * m })
  let exp_d1_2 = s2_arr.map(fn(x) { x * m })
  let exp_d2_0 = exp_d1_0.map(fn(x) { x + 1 })
  let exp_d2_1 = exp_d1_1.map(fn(x) { x + 3 })
  let exp_multi_0 : Array[Int32] = []
  for i = 0; i < s0_arr.length(); i = i + 1 {
    exp_multi_0.push(s0_arr[i] + off)
  }
  for i = 0; i < s1_arr.length(); i = i + 1 {
    exp_multi_0.push(s1_arr[i] + off)
  }

  assert_eq(d1[0].to_array(), exp_d1_0)
  assert_eq(d1[1].to_array(), exp_d1_1)
  assert_eq(d1[2].to_array(), exp_d1_2)
  assert_eq(d2_0.to_array(), exp_d2_0)
  assert_eq(d2_1.to_array(), exp_d2_1)
  assert_eq(multi_0.to_array(), exp_multi_0)
  assert_eq(d1[0].length().get(), exp_d1_0.length())
  assert_eq(d2_0.length().get(), exp_d2_0.length())
  assert_eq(multi_0.length().get(), exp_multi_0.length())
  assert_eq(sums_pc[0].get(), sum_array(s0_arr))
  assert_eq(sums_pc[1].get(), sum_array(exp_d1_0))
  assert_eq(sums_pc[2].get(), sum_array(exp_d2_0))
  assert_eq(sums_pc[3].get(), sum_array(exp_multi_0))
  assert_eq(src0_at0.get(), s0_arr.get(0))
  assert_eq(d1_0_at0.get(), exp_d1_0.get(0))
  assert_true(patch_events.val > 0)
  assert_true(q_patch_events.val > 0)
  assert_true(each_snapshots.val > 0)

  // Phase 4: Root disposal and strict zero-residue assertions
  root.dispose()
  q.flush()
  for i = 0; i < all_lists.length(); i = i + 1 {
    assert_false(all_lists[i].is_alive())
    assert_eq(all_lists[i].patch_channel().subscriber_count(), 0)
  }
  assert_eq(item_cleaned.val, item_created.val)
  let diag = rt.diagnostics()
  assert_true(diag.is_clean())
  assert_eq(diag.active_scopes, 0)
  assert_eq(diag.active_atoms, 0)
  assert_eq(diag.active_computeds, 0)
  assert_eq(diag.active_custom_signals, 0)
  assert_eq(diag.active_effects, 0)
  assert_eq(diag.active_edges, 0)
}
