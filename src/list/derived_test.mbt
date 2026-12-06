///|
struct NonEqDerivedItem {
  tag : String
}

///|
enum HeteroPatch {
  Left(@patch.ListPatch[Int32])
  Right(@patch.ListPatch[Int32])
  Bonus(Int32)
}

///|
fn apply_double_list_patch(
  writer : @list.RxListWriter[Int32],
  patches : Array[@patch.ListPatch[Int32]],
) -> @patch.PatchApplyResult {
  for i = 0; i < patches.length(); i = i + 1 {
    match patches[i] {
      Splice(start~, delete_count~, deleted=_, inserted~) => {
        let mapped : Array[Int32] = Array(capacity=inserted.length())
        for j = 0; j < inserted.length(); j = j + 1 {
          mapped.push(inserted[j] * 2)
        }
        ignore(writer.splice(start, delete_count, inserted=mapped))
      }
      SetAt(index~, old_value=_, new_value~) => writer.set(index, new_value * 2)
      ReplaceAll(old_items=_, new_items~) => {
        let mapped : Array[Int32] = Array(capacity=new_items.length())
        for j = 0; j < new_items.length(); j = j + 1 {
          mapped.push(new_items[j] * 2)
        }
        writer.replace_data(mapped)
      }
      Clear(deleted=_) => writer.clear()
      Reorder(info) => writer.reorder_with_info(info)
    }
  }
  @patch.PatchApplyResult::Applied
}

///|
fn make_readonly_derived(
  rt : @core.Runtime,
  source : @list.RxList[Int32],
) -> @list.RxList[Int32] {
  @list.RxList::derived(
    rt,
    compute=fn(ctx, _writer) {
      ctx.track_channel_same(source.patch_channel())
      source.peek_array().map(fn(x) { x * 2 })
    },
    apply_patch=fn(_ctx, writer, patches) {
      apply_double_list_patch(writer, patches)
    },
  )
}

///|
test "derived: initial compute emits no patch, incremental patches forward precisely, and at(0) has zero false triggers" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let compute_runs = Ref(0)
  let patch_runs = Ref(0)
  let c0_runs = Ref(0)
  let c3_runs = Ref(0)
  let downstream_patches : Array[@patch.ListPatch[Int32]] = []
  let (source, derived, c0, c3) = root.with_scope(fn() {
    let src = @list.RxList::new(rt, [10, 20, 30, 40])
    let der = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        compute_runs.val += 1
        ctx.track_channel_same(src.patch_channel())
        src.peek_array().map(fn(x) { x * 2 })
      },
      apply_patch=fn(_ctx, writer, patches) {
        patch_runs.val += 1
        apply_double_list_patch(writer, patches)
      },
    )
    ignore(
      der.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          downstream_patches.push(batch[i])
        }
      }),
    )
    let c0 = @core.Computed::new(rt, fn() {
      c0_runs.val += 1
      der.at(0)
    })
    let c3 = @core.Computed::new(rt, fn() {
      c3_runs.val += 1
      der.at(3)
    })
    (src, der, c0, c3)
  })
  assert_true(derived.is_readonly())
  assert_true(derived.is_alive())
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 0)
  assert_eq(downstream_patches.length(), 0)
  assert_eq(derived.peek_array(), [20, 40, 60, 80])
  assert_eq(c0.get(), Some(20))
  assert_eq(c3.get(), Some(80))
  assert_eq(c0_runs.val, 1)
  assert_eq(c3_runs.val, 1)

  // Mutating index 3 must NOT re-run c0
  source.set(3, 45)
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 1)
  assert_eq(c0.get(), Some(20))
  assert_eq(c3.get(), Some(90))
  assert_eq(c0_runs.val, 1)
  assert_eq(c3_runs.val, 2)

  // Pushing to tail must NOT re-run c0 or c3
  source.push(50)
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 2)
  assert_eq(derived.peek_array(), [20, 40, 60, 90, 100])
  assert_eq(c0.get(), Some(20))
  assert_eq(c3.get(), Some(90))
  assert_eq(c0_runs.val, 1)
  assert_eq(c3_runs.val, 2)

  // Swapping indices 2 and 3 must NOT re-run c0, MUST re-run c3
  source.swap(2, 3)
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 3)
  assert_eq(derived.peek_array(), [20, 40, 90, 60, 100])
  assert_eq(c0.get(), Some(20))
  assert_eq(c3.get(), Some(60))
  assert_eq(c0_runs.val, 1)
  assert_eq(c3_runs.val, 3)

  // Batch multiple source mutations -> delivered in one apply_patch batch
  rt.batch(fn() {
    source.push_all([60, 70])
    source.set(3, 35)
  })
  assert_eq(patch_runs.val, 4)
  assert_eq(derived.peek_array(), [20, 40, 90, 70, 100, 120, 140])
  assert_eq(c0_runs.val, 1)
  assert_eq(c3.get(), Some(70))
  assert_eq(c3_runs.val, 4)

  // Verify exact downstream patches including Swap ReorderInfo
  assert_eq(downstream_patches.length(), 5)
  assert_eq(
    downstream_patches[0],
    @patch.ListPatch::SetAt(index=3, old_value=80, new_value=90),
  )
  assert_eq(
    downstream_patches[1],
    @patch.ListPatch::Splice(start=4, delete_count=0, deleted=[], inserted=[100]),
  )
  match downstream_patches[2] {
    @patch.ListPatch::Reorder(info) => {
      assert_eq(info.kind, @patch.ReorderKind::Swap)
      assert_eq(info.start, Some(2))
      assert_eq(info.new_start, Some(3))
      assert_eq(info.limit, Some(1))
      assert_eq(info.affected_range, Some((2, 3)))
      assert_eq(info.moved_count, 2)
    }
    _ => fail("expected Swap Reorder patch")
  }

  root.dispose()
  assert_false(derived.is_alive())
  assert_eq(source.patch_channel().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "derived: chained source -> d1 -> d2 preserves ReorderInfo metadata and index isolation" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let d2_patches : Array[@patch.ListPatch[Int32]] = []
  let c0_runs = Ref(0)
  let c2_runs = Ref(0)
  let (source, d1, d2, c0, c2) = root.with_scope(fn() {
    let src = @list.RxList::new(rt, [5, 1, 4, 2, 3])
    let d1 = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        src.peek_array().map(fn(x) { x * 10 })
      },
      apply_patch=fn(_ctx, writer, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            Splice(start~, delete_count~, deleted=_, inserted~) =>
              ignore(
                writer.splice(
                  start,
                  delete_count,
                  inserted=inserted.map(fn(x) { x * 10 }),
                ),
              )
            SetAt(index~, old_value=_, new_value~) =>
              writer.set(index, new_value * 10)
            ReplaceAll(old_items=_, new_items~) =>
              writer.replace_data(new_items.map(fn(x) { x * 10 }))
            Clear(deleted=_) => writer.clear()
            Reorder(info) => writer.reorder_with_info(info)
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    let d2 = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(d1.patch_channel())
        d1.peek_array().map(fn(x) { x + 1 })
      },
      apply_patch=fn(_ctx, writer, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            Splice(start~, delete_count~, deleted=_, inserted~) =>
              ignore(
                writer.splice(
                  start,
                  delete_count,
                  inserted=inserted.map(fn(x) { x + 1 }),
                ),
              )
            SetAt(index~, old_value=_, new_value~) =>
              writer.set(index, new_value + 1)
            ReplaceAll(old_items=_, new_items~) =>
              writer.replace_data(new_items.map(fn(x) { x + 1 }))
            Clear(deleted=_) => writer.clear()
            Reorder(info) => writer.reorder_with_info(info)
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    ignore(
      d2.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          d2_patches.push(batch[i])
        }
      }),
    )
    let c0 = @core.Computed::new(rt, fn() {
      c0_runs.val += 1
      d2.at(0)
    })
    let c2 = @core.Computed::new(rt, fn() {
      c2_runs.val += 1
      d2.at(2)
    })
    (src, d1, d2, c0, c2)
  })
  assert_eq(d1.peek_array(), [50, 10, 40, 20, 30])
  assert_eq(d2.peek_array(), [51, 11, 41, 21, 31])
  assert_eq(c0.get(), Some(51))
  assert_eq(c2.get(), Some(41))
  assert_eq(c0_runs.val, 1)
  assert_eq(c2_runs.val, 1)

  // Reposition block [2, 4) -> 3 (leaves index 0 and 1 untouched)
  source.reposition(2, 3, limit=2)
  assert_eq(source.peek_array(), [5, 1, 3, 4, 2])
  assert_eq(d1.peek_array(), [50, 10, 30, 40, 20])
  assert_eq(d2.peek_array(), [51, 11, 31, 41, 21])
  assert_eq(c0.get(), Some(51))
  assert_eq(c2.get(), Some(31))
  assert_eq(c0_runs.val, 1)
  assert_eq(c2_runs.val, 2)
  match d2_patches[0] {
    @patch.ListPatch::Reorder(info) => {
      assert_eq(info.kind, @patch.ReorderKind::Reposition)
      assert_eq(info.start, Some(2))
      assert_eq(info.new_start, Some(3))
      assert_eq(info.limit, Some(2))
      assert_eq(info.affected_range, Some((2, 4)))
      assert_eq(info.moved_count, 3)
    }
    _ => fail("expected cascaded Reposition ReorderInfo")
  }

  // sort_self cascades Sort ReorderInfo through d1 -> d2
  source.sort_self(fn(a, b) { a - b })
  assert_eq(d2.peek_array(), [11, 21, 31, 41, 51])
  assert_eq(c0.get(), Some(11))
  assert_eq(c0_runs.val, 2)
  match d2_patches[1] {
    @patch.ListPatch::Reorder(info) => {
      assert_eq(info.kind, @patch.ReorderKind::Sort)
      assert_eq(info.affected_range, Some((0, 4)))
    }
    _ => fail("expected cascaded Sort ReorderInfo")
  }

  root.dispose()
  assert_eq(source.patch_channel().subscriber_count(), 0)
  assert_eq(d1.patch_channel().subscriber_count(), 0)
  assert_eq(d2.patch_channel().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "derived: fallback via apply_patch, fallback Atom, concurrent batch skip, and force_recompute" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let compute_runs = Ref(0)
  let patch_runs = Ref(0)
  let cleanup_runs = Ref(0)
  let emitted : Array[@patch.ListPatch[Int32]] = []
  let (source, mult, derived) = root.with_scope(fn() {
    let src = @list.RxList::new(rt, [1, 2, 3])
    let mult = @core.Atom::new(rt, 2)
    let der = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        compute_runs.val += 1
        ctx.on_cleanup(fn() { cleanup_runs.val += 1 })
        ctx.track_channel_same(src.patch_channel())
        ctx.track_atom_fallback(mult)
        let k = mult.peek()
        src.peek_array().map(fn(x) { x * k })
      },
      apply_patch=fn(_ctx, writer, patches) {
        patch_runs.val += 1
        let k = mult.peek()
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            Splice(start~, delete_count~, deleted=_, inserted~) =>
              ignore(
                writer.splice(
                  start,
                  delete_count,
                  inserted=inserted.map(fn(x) { x * k }),
                ),
              )
            SetAt(index~, old_value=_, new_value~) =>
              writer.set(index, new_value * k)
            _ => return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    ignore(
      der.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          emitted.push(batch[i])
        }
      }),
    )
    (src, mult, der)
  })
  assert_eq(compute_runs.val, 1)
  assert_eq(patch_runs.val, 0)
  assert_eq(cleanup_runs.val, 0)
  assert_eq(derived.peek_array(), [2, 4, 6])
  assert_eq(emitted.length(), 0)

  // 1) apply_patch returning FallbackFullRecompute (on Reorder) tears down old eval_scope & emits ReplaceAll
  source.swap(0, 2)
  assert_eq(patch_runs.val, 1)
  assert_eq(compute_runs.val, 2)
  assert_eq(cleanup_runs.val, 1)
  assert_eq(derived.peek_array(), [6, 4, 2])
  assert_eq(
    emitted[0],
    @patch.ListPatch::ReplaceAll(old_items=[2, 4, 6], new_items=[6, 4, 2]),
  )

  // Resumes Patch phase cleanly after fallback
  source.push(4)
  assert_eq(patch_runs.val, 2)
  assert_eq(compute_runs.val, 2)
  assert_eq(derived.peek_array(), [6, 4, 2, 8])
  assert_eq(
    emitted[1],
    @patch.ListPatch::Splice(start=3, delete_count=0, deleted=[], inserted=[8]),
  )

  // 2) Concurrent batch with Patch + fallback Atom skips stale apply_patch completely
  rt.batch(fn() {
    source.push(5)
    mult.set(10)
  })
  assert_eq(patch_runs.val, 2)
  assert_eq(compute_runs.val, 3)
  assert_eq(cleanup_runs.val, 2)
  assert_eq(derived.peek_array(), [30, 20, 10, 40, 50])
  assert_eq(
    emitted[2],
    @patch.ListPatch::ReplaceAll(old_items=[6, 4, 2, 8], new_items=[
      30, 20, 10, 40, 50,
    ]),
  )

  // 3) Explicit force_recompute() outside batch
  derived.force_recompute()
  assert_eq(compute_runs.val, 4)
  assert_eq(cleanup_runs.val, 3)
  assert_eq(patch_runs.val, 2)
  assert_eq(
    emitted[3],
    @patch.ListPatch::ReplaceAll(old_items=[30, 20, 10, 40, 50], new_items=[
      30, 20, 10, 40, 50,
    ]),
  )

  // 4) force_recompute() coalesced inside batch with source mutation (both orders) skips apply_patch
  rt.batch(fn() {
    source.push(6)
    derived.force_recompute()
  })
  assert_eq(patch_runs.val, 2)
  assert_eq(compute_runs.val, 5)
  assert_eq(cleanup_runs.val, 4)
  assert_eq(derived.peek_array(), [30, 20, 10, 40, 50, 60])

  rt.batch(fn() {
    derived.force_recompute()
    source.push(7)
  })
  assert_eq(patch_runs.val, 2)
  assert_eq(compute_runs.val, 6)
  assert_eq(cleanup_runs.val, 5)
  assert_eq(derived.peek_array(), [30, 20, 10, 40, 50, 60, 70])

  // 5) force_recompute() on mutable list is a safe no-op
  source.force_recompute()
  assert_eq(source.peek_array(), [3, 2, 1, 4, 5, 6, 7])

  // 6) force_recompute() on disposed derived list is a safe no-op
  derived.dispose()
  assert_eq(cleanup_runs.val, 6)
  derived.force_recompute()
  assert_eq(compute_runs.val, 6)

  root.dispose()
  assert_eq(source.patch_channel().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "derived: empty-to-empty fallback emits no ReplaceAll while non-empty transitions emit ReplaceAll" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let emitted : Array[@patch.ListPatch[Int32]] = []
  let (flag, derived) = root.with_scope(fn() {
    let flag = @core.Atom::new(rt, 0)
    let der : @list.RxList[Int32] = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_atom_fallback(flag)
        if flag.peek() <= 1 {
          []
        } else {
          [flag.peek()]
        }
      },
      apply_patch=fn(_ctx, _writer, _patches : Array[Unit]) {
        @patch.PatchApplyResult::Applied
      },
    )
    ignore(
      der.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          emitted.push(batch[i])
        }
      }),
    )
    (flag, der)
  })
  assert_eq(derived.peek_array(), [])
  assert_eq(emitted.length(), 0)

  // Empty -> Empty fallback: no-op
  flag.set(1)
  assert_eq(derived.peek_array(), [])
  assert_eq(emitted.length(), 0)

  // Empty -> Non-empty fallback: emits ReplaceAll
  flag.set(2)
  assert_eq(derived.peek_array(), [2])
  assert_eq(
    emitted[0],
    @patch.ListPatch::ReplaceAll(old_items=[], new_items=[2]),
  )

  // Non-empty -> Empty fallback: emits ReplaceAll
  flag.set(0)
  assert_eq(derived.peek_array(), [])
  assert_eq(
    emitted[1],
    @patch.ListPatch::ReplaceAll(old_items=[2], new_items=[]),
  )

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "derived: multi-source heterogeneous Patch type P with writer methods and peek accessors" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let writer_alive_seen = Ref(false)
  let bonus_seen : Ref[Int32] = Ref(-1)
  let peek_ok = Ref(false)
  let (left, right, bonus, derived) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2])
    let r = @list.RxList::new(rt, [10, 20])
    let bonus = @core.Atom::new(rt, 0)
    let der : @list.RxList[Int32] = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel(l.patch_channel(), fn(p) { HeteroPatch::Left(p) })
        ctx.track_channel(r.patch_channel(), fn(p) { HeteroPatch::Right(p) })
        ctx.track_atom_with(bonus, fn() { HeteroPatch::Bonus(bonus.peek()) })
        let b = bonus.peek()
        let out : Array[Int32] = []
        let la = l.peek_array()
        for i = 0; i < la.length(); i = i + 1 {
          out.push(la[i] + b)
        }
        let ra = r.peek_array()
        for i = 0; i < ra.length(); i = i + 1 {
          out.push(ra[i] + b)
        }
        out
      },
      apply_patch=fn(_ctx, writer, patches : Array[HeteroPatch]) {
        writer_alive_seen.val = writer.is_alive()
        let b = bonus.peek()
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            Left(Splice(start~, delete_count~, deleted=_, inserted~)) =>
              ignore(
                writer.splice(
                  start,
                  delete_count,
                  inserted=inserted.map(fn(x) { x + b }),
                ),
              )
            Right(Splice(start~, delete_count~, deleted=_, inserted~)) => {
              let offset = l.peek_length()
              ignore(
                writer.splice(
                  offset + start,
                  delete_count,
                  inserted=inserted.map(fn(x) { x + b }),
                ),
              )
            }
            Bonus(new_b) => {
              bonus_seen.val = new_b
              let cur = writer.peek_array()
              let len_ok = cur.length() == writer.peek_length()
              let head_ok = cur.length() == 0 ||
                writer.peek_at(0) == Some(cur[0])
              peek_ok.val = len_ok && head_ok
              return @patch.PatchApplyResult::FallbackFullRecompute
            }
            _ => return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    (l, r, bonus, der)
  })
  assert_eq(derived.peek_array(), [1, 2, 10, 20])

  left.push(3)
  assert_true(writer_alive_seen.val)
  assert_eq(derived.peek_array(), [1, 2, 3, 10, 20])

  right.unshift(5)
  assert_eq(derived.peek_array(), [1, 2, 3, 5, 10, 20])

  bonus.set(100)
  assert_eq(bonus_seen.val, 100)
  assert_true(peek_ok.val)
  assert_eq(derived.peek_array(), [101, 102, 103, 105, 110, 120])

  right.pop() |> ignore
  assert_eq(derived.peek_array(), [101, 102, 103, 105, 110])

  root.dispose()
  assert_eq(left.patch_channel().subscriber_count(), 0)
  assert_eq(right.patch_channel().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "derived: per-item child OwnerScope, nested item Atom effect via writer, and deterministic cleanup" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let disposed_items : Array[Int32] = []
  let c0_runs = Ref(0)
  let c1_runs = Ref(0)
  let (a0, a1, a2, source, derived, c0, c1) = root.with_scope(fn() {
    let a0 = @core.Atom::new(rt, 1)
    let a1 = @core.Atom::new(rt, 2)
    let a2 = @core.Atom::new(rt, 3)
    let src : @list.RxList[@core.Atom[Int32]] = @list.RxList::new(rt, [
      a0, a1, a2,
    ])
    let item_scopes : Array[@core.OwnerScope] = []
    let item_indices : Array[Ref[Int32]] = []
    let attach_item = fn(
      ctx : @patch.PatchTrackContext[@patch.ListPatch[@core.Atom[Int32]]],
      writer : @list.RxListWriter[Int32],
      atom : @core.Atom[Int32],
      idx : Int32,
      id_tag : Int32,
    ) -> (@core.OwnerScope, Ref[Int32], Int32) {
      let idx_ref = Ref(idx)
      let s = ctx.scope().with_scope(fn() { rt.create_scope() })
      s.on_cleanup(fn() { disposed_items.push(id_tag) })
      s.with_scope(fn() {
        ignore(
          @core.on_change(rt, atom, fn(_old, next) {
            writer.set(idx_ref.val, next * 10)
          }),
        )
      })
      (s, idx_ref, atom.peek() * 10)
    }
    let der : @list.RxList[Int32] = @list.RxList::derived(
      rt,
      compute=fn(ctx, writer) {
        ctx.track_channel_same(src.patch_channel())
        item_scopes.clear()
        item_indices.clear()
        let arr = src.peek_array()
        let out : Array[Int32] = Array(capacity=arr.length())
        for i = 0; i < arr.length(); i = i + 1 {
          let (s, iref, v) = attach_item(ctx, writer, arr[i], i, i)
          item_scopes.push(s)
          item_indices.push(iref)
          out.push(v)
        }
        out
      },
      apply_patch=fn(ctx, writer, patches) {
        for p = 0; p < patches.length(); p = p + 1 {
          match patches[p] {
            Splice(start~, delete_count~, deleted=_, inserted~) => {
              // Dispose removed item scopes
              for d = 0; d < delete_count; d = d + 1 {
                item_scopes[start + d].dispose()
              }
              let new_scopes : Array[@core.OwnerScope] = []
              let new_indices : Array[Ref[Int32]] = []
              let new_vals : Array[Int32] = []
              for k = 0; k < inserted.length(); k = k + 1 {
                let (s, iref, v) = attach_item(
                  ctx,
                  writer,
                  inserted[k],
                  start + k,
                  100 + k,
                )
                new_scopes.push(s)
                new_indices.push(iref)
                new_vals.push(v)
              }
              // Splice local tracking arrays
              for _d = 0; _d < delete_count; _d = _d + 1 {
                ignore(item_scopes.remove(start))
                ignore(item_indices.remove(start))
              }
              for k = 0; k < new_scopes.length(); k = k + 1 {
                item_scopes.insert(start + k, new_scopes[k])
                item_indices.insert(start + k, new_indices[k])
              }
              for idx = 0; idx < item_indices.length(); idx = idx + 1 {
                item_indices[idx].val = idx
              }
              ignore(writer.splice(start, delete_count, inserted=new_vals))
            }
            _ => return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    let c0 = @core.Computed::new(rt, fn() {
      c0_runs.val += 1
      der.at(0)
    })
    let c1 = @core.Computed::new(rt, fn() {
      c1_runs.val += 1
      der.at(1)
    })
    (a0, a1, a2, src, der, c0, c1)
  })
  assert_eq(derived.peek_array(), [10, 20, 30])
  assert_eq(c0.get(), Some(10))
  assert_eq(c1.get(), Some(20))
  assert_eq(c0_runs.val, 1)
  assert_eq(c1_runs.val, 1)

  // Updating item 1's Atom updates only index 1 (zero false trigger on index 0)
  a1.set(22)
  assert_eq(derived.peek_array(), [10, 220, 30])
  assert_eq(c0.get(), Some(10))
  assert_eq(c1.get(), Some(220))
  assert_eq(c0_runs.val, 1)
  assert_eq(c1_runs.val, 2)

  // Removing item 1 disposes ONLY item 1's child scope and shifts item 2 to index 1
  ignore(source.splice(1, 1))
  assert_eq(disposed_items, [1])
  assert_eq(derived.peek_array(), [10, 30])
  assert_eq(c1.get(), Some(30))
  assert_eq(c0_runs.val, 1)

  // Mutating disposed item 1's Atom no longer affects derived
  a1.set(999)
  assert_eq(derived.peek_array(), [10, 30])

  // Mutating shifted item 2's Atom updates its new index 1
  a2.set(33)
  assert_eq(derived.peek_array(), [10, 330])
  assert_eq(c1.get(), Some(330))
  assert_eq(c0_runs.val, 1)

  // Fallback recompute disposes remaining old item scopes (0 and 2) before rebuilding
  derived.force_recompute()
  assert_eq(disposed_items.length(), 3)
  assert_eq(derived.peek_array(), [10, 330])

  // Mutating a0 works after fallback rebuild
  a0.set(7)
  assert_eq(derived.peek_array(), [70, 330])
  assert_eq(c0.get(), Some(70))

  root.dispose()
  assert_eq(disposed_items.length(), 5)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "derived: QueueScheduler defers incremental patches and force_recompute, coalescing in batch" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let sched = @core.QueueScheduler::new()
  let compute_runs = Ref(0)
  let patch_batches : Array[Int32] = []
  let downstream_batches : Array[Int32] = []
  let (source, derived) = root.with_scope(fn() {
    let src = @list.RxList::new(rt, [1, 2])
    let der = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        compute_runs.val += 1
        ctx.track_channel_same(src.patch_channel())
        src.peek_array().map(fn(x) { x * 2 })
      },
      apply_patch=fn(_ctx, writer, patches) {
        patch_batches.push(patches.length())
        apply_double_list_patch(writer, patches)
      },
      scheduler=sched,
    )
    ignore(der.on_change(fn(batch) { downstream_batches.push(batch.length()) }))
    (src, der)
  })
  // Initial compute runs synchronously; nothing queued on scheduler
  assert_eq(compute_runs.val, 1)
  assert_eq(derived.peek_array(), [2, 4])
  assert_eq(sched.pending_count(), 0)

  // Two separate upstream mutations coalesce into one scheduled apply_patch & one downstream batch
  source.push(3)
  source.push(4)
  assert_eq(derived.peek_array(), [2, 4])
  assert_eq(sched.pending_count(), 1)
  sched.flush()
  assert_eq(derived.peek_array(), [2, 4, 6, 8])
  assert_eq(patch_batches, [2])
  assert_eq(downstream_batches, [2])

  // force_recompute is also deferred on custom scheduler
  derived.force_recompute()
  assert_eq(compute_runs.val, 1)
  assert_eq(sched.pending_count(), 1)
  sched.flush()
  assert_eq(compute_runs.val, 2)
  assert_eq(downstream_batches, [2, 1])

  // Queue another update, dispose before flush -> flush is safe no-op with zero residue
  source.push(5)
  assert_eq(sched.pending_count(), 1)
  root.dispose()
  sched.flush()
  assert_eq(patch_batches, [2])
  assert_eq(source.patch_channel().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "derived: ownership isolation under without_owner, pause_collect_child, and transient autorun length()" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let source = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3]) })

  // 1) Created under without_owner: detached from root, survives root? (actually source is in root)
  let detached_wo = rt.without_owner(fn() { make_readonly_derived(rt, source) })

  // 2) Created inside transient autorun with pause_collect_child: survives autorun reruns
  let trigger = root.with_scope(fn() { @core.Atom::new(rt, 0) })
  let paused_ref : Ref[@list.RxList[Int32]?] = Ref(None)
  let autorun_runs = Ref(0)
  root.with_scope(fn() {
    ignore(
      @core.autorun_with_options(rt, fn(ctx) {
        autorun_runs.val += 1
        ignore(trigger.get())
        if paused_ref.val is None {
          ctx.pause_collect_child()
          paused_ref.val = Some(make_readonly_derived(rt, source))
          ctx.resume_collect_child()
        }
      }),
    )
  })
  let detached_paused = match paused_ref.val {
    Some(d) => d
    None => fail("expected paused derived list")
  }
  // Trigger autorun rerun (disposes autorun's old eval_scope)
  trigger.set(1)
  assert_eq(autorun_runs.val, 2)
  assert_true(detached_paused.is_alive())
  assert_true(detached_wo.is_alive())

  // 3) First access to derived.length() inside a transient autorun survives autorun reruns
  let len_trigger = root.with_scope(fn() { @core.Atom::new(rt, 0) })
  let seen_lens : Array[Int32] = []
  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        ignore(len_trigger.get())
        seen_lens.push(detached_paused.length().get())
      }),
    )
  })
  assert_eq(seen_lens, [3])
  len_trigger.set(1)
  assert_eq(seen_lens, [3, 3])

  // Mutations on source update both detached derived lists and derived.length()
  source.push(4)
  assert_eq(detached_wo.peek_array(), [2, 4, 6, 8])
  assert_eq(detached_paused.peek_array(), [2, 4, 6, 8])
  assert_eq(seen_lens, [3, 3, 4])

  // Disposing root disposes source (and autoruns) but NOT detached derived lists
  root.dispose()
  assert_eq(source.patch_channel().subscriber_count(), 0)
  assert_true(detached_wo.is_alive())
  assert_true(detached_paused.is_alive())

  // Disposing detached lists cleans everything to zero residue
  detached_wo.dispose()
  detached_paused.dispose()
  assert_false(detached_wo.is_alive())
  assert_false(detached_paused.is_alive())
  assert_true(rt.diagnostics().is_clean())
}

///|
test "derived: all RxListWriter mutators and non-Eq payload support" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let cmd_ch : @patch.PatchChannel[Int32] = root.with_scope(fn() {
    @patch.PatchChannel::new(rt)
  })
  let captured_writer : Ref[@list.RxListWriter[Int32]?] = Ref(None)
  let popped_val : Ref[Int32?] = Ref(None)
  let shifted_val : Ref[Int32?] = Ref(None)
  let derived = root.with_scope(fn() {
    @list.RxList::derived(
      rt,
      compute=fn(ctx, writer) {
        ctx.track_channel_same(cmd_ch)
        captured_writer.val = Some(writer)
        [10, 20]
      },
      apply_patch=fn(_ctx, writer, cmds : Array[Int32]) {
        for i = 0; i < cmds.length(); i = i + 1 {
          match cmds[i] {
            1 => writer.push(30)
            2 => writer.push_all([40, 50])
            3 => popped_val.val = writer.pop()
            4 => shifted_val.val = writer.shift()
            5 => writer.unshift(5)
            6 => writer.unshift_all([1, 2])
            7 => writer.set(0, 9)
            8 => writer.reposition(0, 2, limit=1)
            9 => writer.swap(0, 1, limit=1)
            10 => writer.reorder([(0, 1), (1, 0)])
            11 => writer.sort_self(fn(a, b) { a - b })
            12 => writer.replace_data([100, 200])
            13 => writer.clear()
            _ => ()
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
  })
  assert_eq(derived.peek_array(), [10, 20])
  cmd_ch.emit(1)
  assert_eq(derived.peek_array(), [10, 20, 30])
  cmd_ch.emit(2)
  assert_eq(derived.peek_array(), [10, 20, 30, 40, 50])
  cmd_ch.emit(3)
  assert_eq(popped_val.val, Some(50))
  assert_eq(derived.peek_array(), [10, 20, 30, 40])
  cmd_ch.emit(4)
  assert_eq(shifted_val.val, Some(10))
  assert_eq(derived.peek_array(), [20, 30, 40])
  cmd_ch.emit(5)
  assert_eq(derived.peek_array(), [5, 20, 30, 40])
  cmd_ch.emit(6)
  assert_eq(derived.peek_array(), [1, 2, 5, 20, 30, 40])
  cmd_ch.emit(7)
  assert_eq(derived.peek_array(), [9, 2, 5, 20, 30, 40])
  cmd_ch.emit(8)
  assert_eq(derived.peek_array(), [2, 5, 9, 20, 30, 40])
  cmd_ch.emit(9)
  assert_eq(derived.peek_array(), [5, 2, 9, 20, 30, 40])
  cmd_ch.emit(10)
  assert_eq(derived.peek_array(), [2, 5, 9, 20, 30, 40])
  cmd_ch.emit(11)
  assert_eq(derived.peek_array(), [2, 5, 9, 20, 30, 40])
  cmd_ch.emit(12)
  assert_eq(derived.peek_array(), [100, 200])
  cmd_ch.emit(13)
  assert_eq(derived.peek_array(), [])

  // Non-Eq derived list
  let non_eq_src : @list.RxList[NonEqDerivedItem] = root.with_scope(fn() {
    @list.RxList::new(rt, [{ tag: "a", }, { tag: "b", }])
  })
  let non_eq_der : @list.RxList[NonEqDerivedItem] = root.with_scope(fn() {
    @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(non_eq_src.patch_channel())
        non_eq_src.peek_array().map(fn(x) { { tag: x.tag + "!", } })
      },
      apply_patch=fn(_ctx, writer, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            Splice(start~, delete_count~, deleted=_, inserted~) =>
              ignore(
                writer.splice(
                  start,
                  delete_count,
                  inserted=inserted.map(fn(x) { { tag: x.tag + "!", } }),
                ),
              )
            _ => return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
  })
  assert_eq(non_eq_der.peek_at(0).map(fn(x) { x.tag }), Some("a!"))
  non_eq_src.push({ tag: "c", })
  assert_eq(non_eq_der.peek_at(2).map(fn(x) { x.tag }), Some("c!"))

  // Captured writer becomes a safe no-op after disposal
  derived.dispose()
  match captured_writer.val {
    Some(w) => {
      assert_false(w.is_alive())
      w.push(999)
      w.push_all([1, 2])
      assert_eq(w.pop(), None)
      assert_eq(w.shift(), None)
      w.unshift(1)
      w.unshift_all([1])
      assert_eq(w.splice(0, 1, inserted=[1]), [])
      w.set(0, 1)
      w.replace_data([1])
      w.clear()
      w.reorder([])
      w.reposition(0, 0)
      w.swap(0, 0)
      w.sort_self(fn(a, b) { a - b })
    }
    None => fail("expected writer")
  }

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "derived: teardown reentrancy (self-dispose in compute, cleanup, and apply_patch) leaks zero slots" {
  // Case 1: root disposed inside initial compute
  let rt1 = @core.Runtime::new()
  let root1 = rt1.create_scope()
  let der1 : @list.RxList[Int32] = root1.with_scope(fn() {
    @list.RxList::derived(
      rt1,
      compute=fn(_ctx, _writer) {
        root1.dispose()
        [1, 2, 3]
      },
      apply_patch=fn(_ctx, _writer, _patches : Array[Unit]) {
        @patch.PatchApplyResult::Applied
      },
    )
  })
  assert_false(der1.is_alive())
  der1.force_recompute()
  assert_true(rt1.diagnostics().is_clean())

  // Case 2: derived disposed inside eval_scope cleanup during fallback recompute
  let rt2 = @core.Runtime::new()
  let root2 = rt2.create_scope()
  let compute_runs2 = Ref(0)
  let der2_ref : Ref[@list.RxList[Int32]?] = Ref(None)
  let src2 = root2.with_scope(fn() { @list.RxList::new(rt2, [1, 2]) })
  let der2 = root2.with_scope(fn() {
    @list.RxList::derived(
      rt2,
      compute=fn(ctx, _writer) {
        compute_runs2.val += 1
        ctx.track_channel_same(src2.patch_channel())
        ctx.on_cleanup(fn() {
          match der2_ref.val {
            Some(d) => d.dispose()
            None => ()
          }
        })
        src2.peek_array()
      },
      apply_patch=fn(_ctx, _writer, _patches) {
        @patch.PatchApplyResult::FallbackFullRecompute
      },
    )
  })
  der2_ref.val = Some(der2)
  assert_eq(compute_runs2.val, 1)
  src2.push(3)
  assert_false(der2.is_alive())
  assert_eq(compute_runs2.val, 1)
  assert_eq(src2.patch_channel().subscriber_count(), 0)
  root2.dispose()
  assert_true(rt2.diagnostics().is_clean())

  // Case 3: derived disposed inside apply_patch
  let rt3 = @core.Runtime::new()
  let root3 = rt3.create_scope()
  let der3_ref : Ref[@list.RxList[Int32]?] = Ref(None)
  let src3 = root3.with_scope(fn() { @list.RxList::new(rt3, [1, 2]) })
  let der3 = root3.with_scope(fn() {
    @list.RxList::derived(
      rt3,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src3.patch_channel())
        src3.peek_array()
      },
      apply_patch=fn(_ctx, _writer, _patches) {
        match der3_ref.val {
          Some(d) => d.dispose()
          None => ()
        }
        @patch.PatchApplyResult::Applied
      },
    )
  })
  der3_ref.val = Some(der3)
  src3.push(3)
  assert_false(der3.is_alive())
  assert_eq(src3.patch_channel().subscriber_count(), 0)
  root3.dispose()
  assert_true(rt3.diagnostics().is_clean())

  // Case 4: early dispose of derived while source remains alive and keeps mutating
  let rt4 = @core.Runtime::new()
  let root4 = rt4.create_scope()
  let patch_runs4 = Ref(0)
  let src4 = root4.with_scope(fn() { @list.RxList::new(rt4, [1, 2]) })
  let der4 = root4.with_scope(fn() {
    @list.RxList::derived(
      rt4,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src4.patch_channel())
        src4.peek_array()
      },
      apply_patch=fn(_ctx, writer, patches) {
        patch_runs4.val += 1
        apply_double_list_patch(writer, patches)
      },
    )
  })
  der4.dispose()
  assert_eq(src4.patch_channel().subscriber_count(), 0)
  src4.push(3)
  assert_eq(patch_runs4.val, 0)
  root4.dispose()
  assert_true(rt4.diagnostics().is_clean())
}

///|
test "derived: rt.pause_collect_child detaches cleanly, upstream early dispose, and autorun-scoped rerun disposal" {
  let rt = @core.Runtime::new()
  let src_scope = rt.create_scope()
  let outer = rt.create_scope()
  let source = src_scope.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3]) })

  // 1) Direct rt.pause_collect_child() inside a live scope detaches derived list
  let detached = outer.with_scope(fn() {
    rt.pause_collect_child()
    let d = make_readonly_derived(rt, source)
    rt.resume_collect_child()
    d
  })
  assert_eq(source.patch_channel().subscriber_count(), 1)
  // Disposing outer must NOT kill detached derived list or its subscriptions
  outer.dispose()
  assert_true(detached.is_alive())
  assert_eq(source.patch_channel().subscriber_count(), 1)
  source.push(4)
  assert_eq(detached.peek_array(), [2, 4, 6, 8])

  // 2) Normal autorun-scoped derived list is automatically disposed on rerun (no subscriber leak)
  let autorun_scope = rt.create_scope()
  let rerun_atom = autorun_scope.with_scope(fn() { @core.Atom::new(rt, 0) })
  let latest : Ref[@list.RxList[Int32]?] = Ref(None)
  autorun_scope.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        ignore(rerun_atom.get())
        latest.val = Some(make_readonly_derived(rt, source))
      }),
    )
  })
  assert_eq(source.patch_channel().subscriber_count(), 2)
  rerun_atom.set(1)
  rerun_atom.set(2)
  // Still exactly 2 subscribers (detached + latest autorun instance)
  assert_eq(source.patch_channel().subscriber_count(), 2)
  autorun_scope.dispose()
  assert_eq(source.patch_channel().subscriber_count(), 1)

  // 3) Disposing upstream source before detached derived keeps detached safe on force_recompute & dispose
  src_scope.dispose()
  assert_false(source.is_alive())
  assert_eq(source.patch_channel().subscriber_count(), 0)
  assert_true(detached.is_alive())
  detached.force_recompute()
  assert_eq(source.patch_channel().subscriber_count(), 0)
  detached.dispose()
  assert_false(detached.is_alive())
  assert_true(rt.diagnostics().is_clean())
}

///|
test "derived: fallback shrink wakes tail at(index) & length(), and cascades ReplaceAll through chain" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let limit_atom = root.with_scope(fn() { @core.Atom::new(rt, 4) })
  let c0_runs = Ref(0)
  let c3_runs = Ref(0)
  let d2_patches : Array[@patch.ListPatch[Int32]] = []
  let (source, d1, d2, c0, c3) = root.with_scope(fn() {
    let src = @list.RxList::new(rt, [10, 20, 30, 40])
    let d1 = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(src.patch_channel())
        ctx.track_atom_fallback(limit_atom)
        let lim = limit_atom.peek()
        let arr = src.peek_array()
        let n = if lim < arr.length() { lim } else { arr.length() }
        let out : Array[Int32] = Array(capacity=n)
        for i = 0; i < n; i = i + 1 {
          out.push(arr[i])
        }
        out
      },
      apply_patch=fn(_ctx, _writer, _patches) {
        @patch.PatchApplyResult::FallbackFullRecompute
      },
    )
    let d2 = @list.RxList::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_channel_same(d1.patch_channel())
        d1.peek_array().map(fn(x) { x + 1 })
      },
      apply_patch=fn(_ctx, writer, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            ReplaceAll(old_items=_, new_items~) =>
              writer.replace_data(new_items.map(fn(x) { x + 1 }))
            _ => return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        @patch.PatchApplyResult::Applied
      },
    )
    ignore(
      d2.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          d2_patches.push(batch[i])
        }
      }),
    )
    let c0 = @core.Computed::new(rt, fn() {
      c0_runs.val += 1
      d1.at(0)
    })
    let c3 = @core.Computed::new(rt, fn() {
      c3_runs.val += 1
      d1.at(3)
    })
    (src, d1, d2, c0, c3)
  })
  assert_eq(d1.length().get(), 4)
  assert_eq(d2.length().get(), 4)
  assert_eq(c0.get(), Some(10))
  assert_eq(c3.get(), Some(40))
  assert_eq(d2.peek_array(), [11, 21, 31, 41])

  // Shrink via fallback atom: wakes tail c3 (Some(40) -> None), syncs length, cascades ReplaceAll to d2
  limit_atom.set(2)
  assert_eq(d1.peek_array(), [10, 20])
  assert_eq(d1.length().get(), 2)
  assert_eq(c0.get(), Some(10))
  assert_eq(c3.get(), None)
  assert_eq(c3_runs.val, 2)
  assert_eq(d2.peek_array(), [11, 21])
  assert_eq(d2.length().get(), 2)
  assert_eq(
    d2_patches[0],
    @patch.ListPatch::ReplaceAll(old_items=[11, 21, 31, 41], new_items=[11, 21]),
  )

  // Grow back via fallback atom: wakes c3 (None -> Some(40))
  limit_atom.set(4)
  assert_eq(c3.get(), Some(40))
  assert_eq(c3_runs.val, 3)
  assert_eq(d2.peek_array(), [11, 21, 31, 41])
  assert_eq(d1.length().get(), 4)
  assert_eq(d2.length().get(), 4)
  ignore(source)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic derived: readonly rejects push" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  der.push(4)
}

///|
test "panic derived: readonly rejects push_all" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  der.push_all([4, 5])
}

///|
test "panic derived: readonly rejects pop" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  ignore(der.pop())
}

///|
test "panic derived: readonly rejects shift" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  ignore(der.shift())
}

///|
test "panic derived: readonly rejects unshift" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  der.unshift(0)
}

///|
test "panic derived: readonly rejects unshift_all" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  der.unshift_all([0, -1])
}

///|
test "panic derived: readonly rejects splice" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  ignore(der.splice(0, 1, inserted=[9]))
}

///|
test "panic derived: readonly rejects set" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  der.set(0, 99)
}

///|
test "panic derived: readonly rejects replace_data" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  der.replace_data([9, 8])
}

///|
test "panic derived: readonly rejects clear" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  der.clear()
}

///|
test "panic derived: readonly rejects reorder" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  der.reorder([(0, 1), (1, 0)])
}

///|
test "panic derived: readonly rejects reorder_with_info" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  let info = @patch.ReorderInfo::from_moves(Reorder, [(0, 1), (1, 0)])
  der.reorder_with_info(info)
}

///|
test "panic derived: readonly rejects reposition" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  der.reposition(0, 2)
}

///|
test "panic derived: readonly rejects swap" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [1, 2, 3])
  let der = make_readonly_derived(rt, src)
  der.swap(0, 2)
}

///|
test "panic derived: readonly rejects sort_self" {
  let rt = @core.Runtime::new()
  let src = @list.RxList::new(rt, [3, 1, 2])
  let der = make_readonly_derived(rt, src)
  der.sort_self(fn(a, b) { a - b })
}

///|
test "panic derived: readonly rejects even no-op push_all([]) on empty derived list" {
  let rt = @core.Runtime::new()
  let src : @list.RxList[Int32] = @list.RxList::empty(rt)
  let der = make_readonly_derived(rt, src)
  der.push_all([])
}
