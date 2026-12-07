///|
struct NonEqPayload {
  tag : String
}

///|
enum CombinedPatch {
  FromList(@patch.ListPatch[Int32])
  FromMap(@patch.MapPatch[String, Int32])
  OffsetChanged(Int32)
}

///|
test "ADT: ReorderKind and ReorderInfo boundaries and defensive copy" {
  // Empty moves
  let empty = @patch.ReorderInfo::from_moves(Reorder, [])
  assert_eq(empty.kind, @patch.ReorderKind::Reorder)
  assert_eq(empty.moves(), [])
  assert_eq(empty.affected_range, None)
  assert_eq(empty.moved_count, 0)
  assert_eq(empty.new_index_of(0), None)
  assert_eq(empty.start, None)
  assert_eq(empty.new_start, None)
  assert_eq(empty.limit, None)

  // Identity permutation: old_to_new populated, affected_range None, moved_count 0
  let ident = @patch.ReorderInfo::from_moves(Sort, [(0, 0), (1, 1), (2, 2)])
  assert_eq(ident.kind, @patch.ReorderKind::Sort)
  assert_eq(ident.affected_range, None)
  assert_eq(ident.moved_count, 0)
  assert_eq(ident.new_index_of(0), Some(0))
  assert_eq(ident.new_index_of(2), Some(2))
  assert_eq(ident.new_index_of(3), None)

  // Swap with block metadata and defensive copy check
  let input_moves : Array[(Int32, Int32)] = [(1, 3), (2, 4), (3, 1), (4, 2)]
  let swap_info = @patch.ReorderInfo::from_moves(
    Swap,
    input_moves,
    start=1,
    new_start=3,
    limit=2,
  )
  input_moves.push((9, 9))
  assert_eq(swap_info.moves().length(), 4)
  assert_eq(swap_info.kind, @patch.ReorderKind::Swap)
  assert_eq(swap_info.affected_range, Some((1, 4)))
  assert_eq(swap_info.moved_count, 4)
  assert_eq(swap_info.new_index_of(1), Some(3))
  assert_eq(swap_info.new_index_of(4), Some(2))
  assert_eq(swap_info.start, Some(1))
  assert_eq(swap_info.new_start, Some(3))
  assert_eq(swap_info.limit, Some(2))

  // Reposition with mixed moved & stationary pairs
  let repo = @patch.ReorderInfo::from_moves(
    Reposition,
    [(0, 0), (3, 1), (1, 2), (2, 3)],
    start=3,
    new_start=1,
    limit=1,
  )
  assert_eq(repo.kind, @patch.ReorderKind::Reposition)
  assert_eq(repo.affected_range, Some((1, 3)))
  assert_eq(repo.moved_count, 3)
  assert_eq(repo.new_index_of(0), Some(0))
  assert_eq(repo.new_index_of(3), Some(1))
}

///|
test "ADT: ListPatch, MapPatch, SetPatch, PatchPhase, PatchOutcome, PatchApplyResult" {
  // ListPatch all 5 variants + equality + payload inspection
  let reorder = @patch.ReorderInfo::from_moves(Swap, [(0, 1), (1, 0)])
  let list_patches : Array[@patch.ListPatch[Int32]] = [
    @patch.ListPatch::Splice(start=1, delete_count=2, deleted=[10, 20], inserted=[
      30,
    ]),
    @patch.ListPatch::SetAt(index=0, old_value=1, new_value=2),
    @patch.ListPatch::ReplaceAll(old_items=[1, 2], new_items=[3, 4, 5]),
    @patch.ListPatch::Clear(deleted=[3, 4, 5]),
    @patch.ListPatch::Reorder(reorder),
  ]
  let tags : Array[String] = []
  for i = 0; i < list_patches.length(); i = i + 1 {
    match list_patches[i] {
      Splice(start~, delete_count~, deleted~, inserted~) => {
        assert_eq(start, 1)
        assert_eq(delete_count, 2)
        assert_eq(deleted, [10, 20])
        assert_eq(inserted, [30])
        tags.push("splice")
      }
      SetAt(index~, old_value~, new_value~) => {
        assert_eq(index, 0)
        assert_eq(old_value, 1)
        assert_eq(new_value, 2)
        tags.push("set_at")
      }
      ReplaceAll(old_items~, new_items~) => {
        assert_eq(old_items, [1, 2])
        assert_eq(new_items, [3, 4, 5])
        tags.push("replace_all")
      }
      Clear(deleted~) => {
        assert_eq(deleted, [3, 4, 5])
        tags.push("clear")
      }
      Reorder(info) => {
        assert_eq(info, reorder)
        tags.push("reorder")
      }
    }
  }
  assert_eq(tags, ["splice", "set_at", "replace_all", "clear", "reorder"])

  // Generic payload does not require Eq
  let non_eq_patch : @patch.ListPatch[NonEqPayload] = @patch.ListPatch::SetAt(
    index=0,
    old_value={ tag: "old", },
    new_value={ tag: "new", },
  )
  match non_eq_patch {
    SetAt(old_value~, new_value~, ..) => {
      assert_eq(old_value.tag, "old")
      assert_eq(new_value.tag, "new")
    }
    _ => fail("expected SetAt")
  }

  // MapPatch all 5 variants
  let map_patches : Array[@patch.MapPatch[String, Int32]] = [
    @patch.MapPatch::Add(key="a", value=1),
    @patch.MapPatch::Update(key="a", old_value=1, new_value=2),
    @patch.MapPatch::Delete(key="a", old_value=2),
    @patch.MapPatch::Replace(added=[("b", 10)], updated=[("c", 1, 2)], deleted=[
      ("d", 9),
    ]),
    @patch.MapPatch::Clear(deleted=[("b", 10), ("c", 2)]),
  ]
  let mtags : Array[String] = []
  for i = 0; i < map_patches.length(); i = i + 1 {
    match map_patches[i] {
      Add(key~, value~) => {
        assert_eq(key, "a")
        assert_eq(value, 1)
        mtags.push("add")
      }
      Update(key~, old_value~, new_value~) => {
        assert_eq(key, "a")
        assert_eq(old_value, 1)
        assert_eq(new_value, 2)
        mtags.push("update")
      }
      Delete(key~, old_value~) => {
        assert_eq(key, "a")
        assert_eq(old_value, 2)
        mtags.push("delete")
      }
      Replace(added~, updated~, deleted~) => {
        assert_eq(added, [("b", 10)])
        assert_eq(updated, [("c", 1, 2)])
        assert_eq(deleted, [("d", 9)])
        mtags.push("replace")
      }
      Clear(deleted~) => {
        assert_eq(deleted, [("b", 10), ("c", 2)])
        mtags.push("clear")
      }
    }
  }
  assert_eq(mtags, ["add", "update", "delete", "replace", "clear"])

  // SetPatch all 3 variants
  let set_patches : Array[@patch.SetPatch[Int32]] = [
    @patch.SetPatch::Add(1),
    @patch.SetPatch::Delete(1),
    @patch.SetPatch::Replace(added=[2, 3], deleted=[4]),
  ]
  let stags : Array[String] = []
  for i = 0; i < set_patches.length(); i = i + 1 {
    match set_patches[i] {
      Add(v) => {
        assert_eq(v, 1)
        stags.push("add")
      }
      Delete(v) => {
        assert_eq(v, 1)
        stags.push("delete")
      }
      Replace(added~, deleted~) => {
        assert_eq(added, [2, 3])
        assert_eq(deleted, [4])
        stags.push("replace")
      }
    }
  }
  assert_eq(stags, ["add", "delete", "replace"])

  // PatchPhase, PatchOutcome, PatchApplyResult
  assert_eq(@patch.PatchPhase::FullRecompute, @patch.PatchPhase::FullRecompute)
  assert_true(@patch.PatchPhase::FullRecompute != @patch.PatchPhase::Patch)
  assert_eq(@patch.PatchOutcome::Applied(42), @patch.PatchOutcome::Applied(42))
  assert_true(
    (@patch.PatchOutcome::Unchanged : @patch.PatchOutcome[Int32]) !=
    @patch.PatchOutcome::FallbackFullRecompute,
  )
  assert_eq(@patch.PatchApplyResult::Applied, @patch.PatchApplyResult::Applied)
  assert_true(
    @patch.PatchApplyResult::Applied !=
    @patch.PatchApplyResult::FallbackFullRecompute,
  )
}

///|
test "PatchChannel: multi-subscriber batch coalescing, emit_batch, scheduler, and clean disposal" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut ch_opt : @patch.PatchChannel[Int32]? = None
  root.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    ch_opt = Some(ch)
    assert_true(ch.is_alive())
    assert_true(physical_equal(ch.runtime(), rt))
    assert_eq(ch.subscriber_count(), 0)

    let seen_a : Array[Array[Int32]] = []
    let seen_b : Array[Array[Int32]] = []
    let sched = @core.QueueScheduler::new()
    let sub_a = ch.on_patch(fn(ps) { seen_a.push(ps) })
    let sub_b = ch.on_patch(scheduler=sched, fn(ps) { seen_b.push(ps) })
    assert_true(sub_a.is_alive())
    assert_true(sub_b.is_alive())
    assert_eq(ch.subscriber_count(), 2)

    // Batch coalescing preserves FIFO order
    rt.batch(fn() {
      ch.emit(1)
      ch.emit(2)
      ch.emit(3)
    })
    assert_eq(seen_a, [[1, 2, 3]])
    assert_eq(seen_b, [])

    // emit_batch coalesces; empty emit_batch is a no-op
    ch.emit_batch([])
    ch.emit_batch([4, 5])
    assert_eq(seen_a, [[1, 2, 3], [4, 5]])
    assert_eq(seen_b, [])
    sched.flush()
    assert_eq(seen_b, [[1, 2, 3, 4, 5]])

    // Early individual disposal unsubscribes immediately
    sub_a.dispose()
    assert_false(sub_a.is_alive())
    assert_eq(ch.subscriber_count(), 1)
    ch.emit(6)
    assert_eq(seen_a, [[1, 2, 3], [4, 5]])
    // Disposing scheduled sub before flush suppresses delivery
    sub_b.dispose()
    assert_eq(ch.subscriber_count(), 0)
    sched.flush()
    assert_eq(seen_b, [[1, 2, 3, 4, 5]])

    // Disposing channel makes emit and on_patch safe zero-allocation no-ops
    ch.dispose()
    assert_false(ch.is_alive())
    let diag_before = rt.diagnostics()
    let dead_sub = ch.on_patch(fn(_ps) { () })
    assert_false(dead_sub.is_alive())
    dead_sub.dispose()
    ch.emit(99)
    ch.emit_batch([100])
    assert_eq(rt.diagnostics(), diag_before)
  })
  root.dispose()
  assert_eq(ch_opt.unwrap().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "PatchChannel: re-entrant emit and self-dispose inside on_patch handler" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let seen : Array[Array[Int32]] = []
  let sub_ref : Ref[@patch.PatchSubscription?] = Ref(None)
  root.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let sub = ch.on_patch(fn(ps) {
      seen.push(ps)
      if ps == [1] {
        ch.emit(2)
      } else if ps == [2] {
        match sub_ref.val {
          Some(s) => s.dispose()
          None => ()
        }
        ch.emit(3)
      }
    })
    sub_ref.val = Some(sub)
    ch.emit(1)
    assert_eq(seen, [[1], [2]])
    assert_false(sub.is_alive())
    assert_eq(ch.subscriber_count(), 0)
  })
  sub_ref.val = None
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "PatchableComputed: FullRecompute -> Patch, Applied / Unchanged / FallbackFullRecompute, dynamic dep switch" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut ch_a_opt : @patch.PatchChannel[Int32]? = None
  let mut ch_b_opt : @patch.PatchChannel[Int32]? = None
  root.with_scope(() => {
    let ch_a : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let ch_b : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    ch_a_opt = Some(ch_a)
    ch_b_opt = Some(ch_b)
    let use_b = @core.Atom::new(rt, false)
    let base = @core.Atom::new(rt, 10)
    let cleanups : Array[String] = []
    let replaces : Array[(Int32, Int32)] = []
    let compute_runs : Ref[Int32] = Ref(0)
    let apply_runs : Ref[Int32] = Ref(0)
    let observed_phases : Array[@patch.PatchPhase] = []
    let ctx_checks_ok : Ref[Bool] = Ref(true)

    let pc_ref : Ref[@patch.PatchableComputed[Int32, Int32]?] = Ref(None)
    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        compute_runs.val += 1
        let gen = compute_runs.val
        match pc_ref.val {
          Some(p) => observed_phases.push(p.phase())
          None => ()
        }
        if !physical_equal(ctx.runtime(), rt) || !ctx.scope().is_alive() {
          ctx_checks_ok.val = false
        }
        ctx.on_cleanup(fn() { cleanups.push("c1-gen\{gen}") })
        ctx.on_cleanup(fn() { cleanups.push("c2-gen\{gen}") })
        if use_b.peek() {
          ctx.track_channel_same(ch_b)
        } else {
          ctx.track_channel_same(ch_a)
        }
        base.peek()
      },
      apply_patch=fn(_ctx, cur, patches) {
        apply_runs.val += 1
        let mut delta : Int32 = 0
        for i = 0; i < patches.length(); i = i + 1 {
          if patches[i] < 0 {
            return @patch.PatchOutcome::FallbackFullRecompute
          }
          delta += patches[i]
        }
        if delta == 0 {
          @patch.PatchOutcome::Unchanged
        } else {
          @patch.PatchOutcome::Applied(cur + delta)
        }
      },
      on_replace=fn(old_v, new_v) { replaces.push((old_v, new_v)) },
    )
    pc_ref.val = Some(pc)

    // Initial state
    assert_true(ctx_checks_ok.val)
    assert_true(pc.is_alive())
    assert_eq(pc.phase(), @patch.PatchPhase::Patch)
    assert_eq(pc.peek(), 10)
    assert_eq(pc.raw(), 10)
    assert_eq(compute_runs.val, 1)
    assert_eq(apply_runs.val, 0)
    assert_eq(replaces, [])
    assert_eq(ch_a.subscriber_count(), 1)
    assert_eq(ch_b.subscriber_count(), 0)

    // Downstream Computed & autorun track pc.get()
    let downstream_runs : Ref[Int32] = Ref(0)
    let doubled = @core.Computed::new(rt, fn() {
      downstream_runs.val += 1
      pc.get() * 2
    })
    let autorun_seen : Array[Int32] = []
    ignore(@core.autorun(rt, fn() { autorun_seen.push(doubled.get()) }))
    assert_eq(doubled.peek(), 20)
    assert_eq(downstream_runs.val, 1)
    assert_eq(autorun_seen, [20])

    // Batch patch -> Applied
    rt.batch(fn() {
      ch_a.emit(3)
      ch_a.emit(4)
    })
    assert_eq(pc.peek(), 17)
    assert_eq(apply_runs.val, 1)
    assert_eq(compute_runs.val, 1)
    assert_eq(downstream_runs.val, 2)
    assert_eq(autorun_seen, [20, 34])

    // Unchanged short-circuits downstream notification
    ch_a.emit(0)
    assert_eq(pc.peek(), 17)
    assert_eq(apply_runs.val, 2)
    assert_eq(downstream_runs.val, 2)
    assert_eq(autorun_seen, [20, 34])

    // FallbackFullRecompute switches active channel from ch_a to ch_b
    use_b.set(true)
    base.set(100)
    ch_a.emit(-1)
    assert_eq(pc.peek(), 100)
    assert_eq(pc.phase(), @patch.PatchPhase::Patch)
    assert_eq(observed_phases, [@patch.PatchPhase::FullRecompute])
    assert_eq(compute_runs.val, 2)
    assert_eq(apply_runs.val, 3)
    assert_eq(cleanups, ["c2-gen1", "c1-gen1"])
    assert_eq(replaces, [(17, 100)])
    assert_eq(ch_a.subscriber_count(), 0)
    assert_eq(ch_b.subscriber_count(), 1)
    assert_eq(autorun_seen, [20, 34, 200])

    // Emitting on old channel ch_a does nothing; emitting on ch_b applies incrementally
    ch_a.emit(50)
    assert_eq(pc.peek(), 100)
    assert_eq(apply_runs.val, 3)
    ch_b.emit(5)
    assert_eq(pc.peek(), 105)
    assert_eq(apply_runs.val, 4)
    assert_eq(autorun_seen, [20, 34, 200, 210])

    pc_ref.val = None
  })
  root.dispose()
  assert_eq(ch_a_opt.unwrap().subscriber_count(), 0)
  assert_eq(ch_b_opt.unwrap().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "PatchableComputed: concurrent batch PatchChannel + fallback Atom/Computed skips stale apply_patch with zero residual wave" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut ch_opt : @patch.PatchChannel[Int32]? = None
  root.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    ch_opt = Some(ch)
    let factor = @core.Atom::new(rt, 2)
    let derived_factor = @core.Computed::new(rt, fn() { factor.get() * 10 })
    let fixed_atom = @core.Atom::fixed(7)
    let lazy_atom = @core.Atom::from_lazy(fn() { 3 })

    let compute_runs : Ref[Int32] = Ref(0)
    let apply_runs : Ref[Int32] = Ref(0)
    let replace_runs : Ref[Int32] = Ref(0)
    let downstream_runs : Ref[Int32] = Ref(0)

    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        compute_runs.val += 1
        ctx.track_channel_same(ch)
        ctx.track_computed_fallback(derived_factor)
        // Fixed & Lazy atoms must be safe no-ops
        ctx.track_atom_fallback(fixed_atom)
        ctx.track_atom_with(lazy_atom, fn() { 999 })
        derived_factor.peek()
      },
      apply_patch=fn(_ctx, cur, patches) {
        apply_runs.val += 1
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        Applied(acc)
      },
      on_replace=fn(_old, _next) { replace_runs.val += 1 },
    )

    let out : Array[Int32] = []
    ignore(
      @core.autorun(rt, fn() {
        downstream_runs.val += 1
        out.push(pc.get())
      }),
    )
    assert_eq(pc.peek(), 20)
    assert_eq(out, [20])

    // Concurrent patch + Computed-propagated fallback in one batch
    rt.batch(fn() {
      ch.emit(5)
      factor.set(4)
      ch.emit(6)
    })
    assert_eq(pc.peek(), 40)
    assert_eq(apply_runs.val, 0)
    assert_eq(compute_runs.val, 2)
    assert_eq(replace_runs.val, 1)
    assert_eq(downstream_runs.val, 2)
    assert_eq(out, [20, 40])

    // Batch with patch + force_recompute + subsequent patch: 0 apply_patch, 1 recompute
    rt.batch(fn() {
      ch.emit(1)
      pc.force_recompute()
      ch.emit(2)
    })
    assert_eq(pc.peek(), 40)
    assert_eq(apply_runs.val, 0)
    assert_eq(compute_runs.val, 3)
    assert_eq(replace_runs.val, 2)
    assert_eq(downstream_runs.val, 3)

    // Subsequent pure patch works normally
    ch.emit(3)
    assert_eq(pc.peek(), 43)
    assert_eq(apply_runs.val, 1)
    assert_eq(compute_runs.val, 3)
    assert_eq(out, [20, 40, 40, 43])

    // force_recompute outside batch runs synchronously; on disposed is no-op
    pc.force_recompute()
    assert_eq(pc.peek(), 40)
    assert_eq(compute_runs.val, 4)
    pc.dispose()
    pc.force_recompute()
    assert_eq(compute_runs.val, 4)
    assert_eq(ch.subscriber_count(), 0)
  })
  root.dispose()
  assert_eq(ch_opt.unwrap().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "PatchableComputed: track_signal_with coalescing with PatchChannel and fallback preemption" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  root.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let bonus = @core.Atom::new(rt, 0)
    let bonus_x2 = @core.Computed::new(rt, fn() { bonus.get() * 2 })
    let reset_sig = rt.create_custom_signal()
    let apply_batches : Array[Array[Int32]] = []
    let compute_runs : Ref[Int32] = Ref(0)

    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        compute_runs.val += 1
        ctx.track_channel_same(ch)
        ctx.track_computed_with(bonus_x2, fn() { bonus_x2.peek() })
        ctx.track_signal_fallback(reset_sig)
        bonus_x2.peek()
      },
      apply_patch=fn(_ctx, cur, patches) {
        apply_batches.push(patches)
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        Applied(acc)
      },
    )
    assert_eq(pc.peek(), 0)

    // Standalone track_computed_with triggers apply_patch
    bonus.set(5)
    assert_eq(pc.peek(), 10)
    assert_eq(apply_batches, [[10]])

    // Coalesce PatchChannel + track_computed_with in one batch
    rt.batch(fn() {
      ch.emit(3)
      bonus.set(7)
    })
    assert_eq(pc.peek(), 27)
    assert_eq(apply_batches, [[10], [3, 14]])
    assert_eq(compute_runs.val, 1)

    // Fallback signal preempts both PatchChannel and track_computed_with in same batch
    rt.batch(fn() {
      ch.emit(100)
      bonus.set(10)
      rt.notify_signal(reset_sig)
    })
    assert_eq(pc.peek(), 20)
    assert_eq(compute_runs.val, 2)
    assert_eq(apply_batches.length(), 2)
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "PatchableComputed: incremental dependency addition inside apply_patch" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut ch2_opt : @patch.PatchChannel[Int32]? = None
  root.with_scope(() => {
    let ch1 : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let ch2 : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    ch2_opt = Some(ch2)
    let cleanups : Array[String] = []
    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel_same(ch1)
        0
      },
      apply_patch=fn(ctx, cur, patches) {
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          let p = patches[i]
          if p == 99 {
            // Incrementally attach ch2 and a child cleanup during Patch phase
            ctx.track_channel_same(ch2)
            ctx.on_cleanup(fn() { cleanups.push("inc-cleanup") })
          } else if p < 0 {
            return @patch.PatchOutcome::FallbackFullRecompute
          } else {
            acc += p
          }
        }
        Applied(acc)
      },
    )
    assert_eq(ch2.subscriber_count(), 0)
    ch1.emit(99)
    assert_eq(ch2.subscriber_count(), 1)
    ch2.emit(7)
    assert_eq(pc.peek(), 7)
    // Fallback recompute tears down incrementally added subscription & cleanup
    ch1.emit(-1)
    assert_eq(pc.peek(), 0)
    assert_eq(ch2.subscriber_count(), 0)
    assert_eq(cleanups, ["inc-cleanup"])
  })
  root.dispose()
  assert_eq(ch2_opt.unwrap().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "PatchableComputed: QueueScheduler deferral, coalescing, clear recovery, and pre-flush dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  root.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let fb = @core.Atom::new(rt, 10)
    let sched = @core.QueueScheduler::new()
    let apply_batches : Array[Array[Int32]] = []
    let compute_runs : Ref[Int32] = Ref(0)

    let pc = @patch.PatchableComputed::new(
      rt,
      scheduler=sched,
      compute=fn(ctx) {
        compute_runs.val += 1
        ctx.track_channel_same(ch)
        ctx.track_atom_fallback(fb)
        fb.peek()
      },
      apply_patch=fn(_ctx, cur, patches) {
        apply_batches.push(patches)
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        Applied(acc)
      },
    )
    assert_eq(pc.peek(), 10)
    assert_eq(sched.pending_count(), 0)

    // Multiple emits coalesce into a single scheduled run
    ch.emit(1)
    ch.emit(2)
    assert_eq(pc.peek(), 10)
    assert_eq(sched.pending_count(), 1)
    sched.flush()
    assert_eq(pc.peek(), 13)
    assert_eq(apply_batches, [[1, 2]])

    // Concurrent emit + fallback before flush skips apply_patch
    ch.emit(50)
    fb.set(20)
    assert_eq(pc.peek(), 13)
    sched.flush()
    assert_eq(pc.peek(), 20)
    assert_eq(compute_runs.val, 2)
    assert_eq(apply_batches.length(), 1)

    // QueueScheduler::clear drops pending run, next emit re-schedules cleanly
    ch.emit(5)
    assert_eq(sched.pending_count(), 1)
    sched.clear()
    assert_eq(sched.pending_count(), 0)
    ch.emit(6)
    assert_eq(sched.pending_count(), 1)
    sched.flush()
    assert_eq(pc.peek(), 31)
    assert_eq(apply_batches, [[1, 2], [5, 6]])

    // Dispose before flush suppresses scheduled run
    ch.emit(100)
    pc.dispose()
    assert_eq(ch.subscriber_count(), 0)
    sched.flush()
    assert_eq(pc.peek(), 31)
    assert_eq(apply_batches.length(), 2)
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "PatchableComputed: multi-source heterogeneous channels and chained propagation" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut list_ch_opt : @patch.PatchChannel[@patch.ListPatch[Int32]]? = None
  let mut map_ch_opt : @patch.PatchChannel[@patch.MapPatch[String, Int32]]? = None
  let mut mid_ch_opt : @patch.PatchChannel[Int32]? = None
  root.with_scope(() => {
    let list_ch : @patch.PatchChannel[@patch.ListPatch[Int32]] = @patch.PatchChannel::new(
      rt,
    )
    let map_ch : @patch.PatchChannel[@patch.MapPatch[String, Int32]] = @patch.PatchChannel::new(
      rt,
    )
    let offset = @core.Atom::new(rt, 0)
    let mid_ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    list_ch_opt = Some(list_ch)
    map_ch_opt = Some(map_ch)
    mid_ch_opt = Some(mid_ch)

    // Stage 1: heterogeneous multi-source PatchableComputed
    let stage1 = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel(list_ch, fn(lp) { CombinedPatch::FromList(lp) })
        ctx.track_channel(map_ch, fn(mp) { CombinedPatch::FromMap(mp) })
        ctx.track_atom_with(offset, fn() {
          CombinedPatch::OffsetChanged(offset.peek())
        })
        offset.peek()
      },
      apply_patch=fn(_ctx, cur, patches) {
        let mut next = cur
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            FromList(Splice(inserted~, ..)) =>
              for j = 0; j < inserted.length(); j = j + 1 {
                next += inserted[j]
              }
            FromList(Clear(..)) =>
              return @patch.PatchOutcome::FallbackFullRecompute
            FromList(_) => ()
            FromMap(Add(value~, ..)) => next += value
            FromMap(Update(old_value~, new_value~, ..)) =>
              next += new_value - old_value
            FromMap(_) => ()
            OffsetChanged(v) => next += v
          }
        }
        let delta = next - cur
        if delta != 0 {
          mid_ch.emit(delta)
          Applied(next)
        } else {
          Unchanged
        }
      },
      on_replace=fn(_old, new_v) { mid_ch.emit(new_v - 999999) },
    )

    // Stage 2: chained downstream PatchableComputed listening to mid_ch
    let stage2_applies : Ref[Int32] = Ref(0)
    let stage2_computes : Ref[Int32] = Ref(0)
    let stage2 = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        stage2_computes.val += 1
        ctx.track_channel_same(mid_ch)
        stage1.peek() * 10
      },
      apply_patch=fn(_ctx, cur, patches) {
        stage2_applies.val += 1
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          if patches[i] < -100000 {
            return @patch.PatchOutcome::FallbackFullRecompute
          }
          acc += patches[i] * 10
        }
        Applied(acc)
      },
    )

    let observed : Array[Int32] = []
    ignore(@core.autorun(rt, fn() { observed.push(stage2.get()) }))
    assert_eq(stage1.peek(), 0)
    assert_eq(stage2.peek(), 0)
    assert_eq(observed, [0])

    // Coalesce heterogeneous sources in one batch
    rt.batch(fn() {
      list_ch.emit(
        @patch.ListPatch::Splice(start=0, delete_count=0, deleted=[], inserted=[
          2, 3,
        ]),
      )
      map_ch.emit(@patch.MapPatch::Add(key="k", value=4))
      offset.set(1)
    })
    // stage1: 0 + 2 + 3 + 4 + 1 = 10 -> mid_ch emits +10 -> stage2: 100
    assert_eq(stage1.peek(), 10)
    assert_eq(stage2.peek(), 100)
    assert_eq(stage2_applies.val, 1)
    assert_eq(stage2_computes.val, 1)
    assert_eq(observed, [0, 100])

    // Fallback in stage1 cascades via mid_ch into stage2 fallback
    list_ch.emit(@patch.ListPatch::Clear(deleted=[2, 3]))
    assert_eq(stage1.peek(), 1)
    assert_eq(stage2.peek(), 10)
    assert_eq(stage2_computes.val, 2)
    assert_eq(observed, [0, 100, 10])
  })
  root.dispose()
  assert_eq(list_ch_opt.unwrap().subscriber_count(), 0)
  assert_eq(map_ch_opt.unwrap().subscriber_count(), 0)
  assert_eq(mid_ch_opt.unwrap().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "PatchableComputed: adversarial cleanup disposing upstream, re-entrant emit/fallback/dispose, and autorun ownership" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 1. Cleanup disposes upstream channel; pc stays alive and does not subscribe to dead channel
  root.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let fb = @core.Atom::new(rt, 1)
    let dispose_up : Ref[Bool] = Ref(false)
    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel_same(ch)
        ctx.track_atom_fallback(fb)
        ctx.on_cleanup(fn() { if dispose_up.val { ch.dispose() } })
        fb.peek()
      },
      apply_patch=fn(_ctx, cur, patches) { Applied(cur + patches.length()) },
    )
    assert_eq(ch.subscriber_count(), 1)
    dispose_up.val = true
    fb.set(2)
    assert_true(pc.is_alive())
    assert_false(ch.is_alive())
    assert_eq(ch.subscriber_count(), 0)
    assert_eq(pc.peek(), 2)
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 2. Re-entrant emit and re-entrant fallback inside apply_patch converge sequentially
  let root2 = rt.create_scope()
  root2.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let fb = @core.Atom::new(rt, 100)
    let seen : Array[Array[Int32]] = []
    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel_same(ch)
        ctx.track_atom_fallback(fb)
        fb.peek()
      },
      apply_patch=fn(_ctx, cur, patches) {
        seen.push(patches)
        if patches == [1] {
          ch.emit(2)
          Applied(cur + 1)
        } else if patches == [2] {
          fb.set(200)
          Applied(cur + 2)
        } else {
          Applied(cur)
        }
      },
    )
    ch.emit(1)
    assert_eq(seen, [[1], [2]])
    assert_eq(pc.peek(), 200)
  })
  root2.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 3. Re-entrant self-dispose inside apply_patch suppresses output notification
  let root3 = rt.create_scope()
  let pc3_ref : Ref[@patch.PatchableComputed[Int32, Int32]?] = Ref(None)
  root3.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel_same(ch)
        10
      },
      apply_patch=fn(_ctx, cur, _patches) {
        match pc3_ref.val {
          Some(p) => p.dispose()
          None => ()
        }
        Applied(cur + 1)
      },
    )
    pc3_ref.val = Some(pc)
    let out_runs : Ref[Int32] = Ref(0)
    ignore(
      @core.autorun(rt, fn() {
        out_runs.val += 1
        ignore(pc.get())
      }),
    )
    assert_eq(out_runs.val, 1)
    ch.emit(1)
    assert_false(pc.is_alive())
    assert_eq(pc.peek(), 10)
    assert_eq(out_runs.val, 1)
    assert_eq(ch.subscriber_count(), 0)
  })
  pc3_ref.val = None
  root3.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 4. PatchableComputed created inside autorun does not leak tracking and auto-disposes on rerun
  let root4 = rt.create_scope()
  root4.with_scope(() => {
    let outer = @core.Atom::new(rt, 1)
    let inner_fb = @core.Atom::new(rt, 10)
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let outer_runs : Ref[Int32] = Ref(0)
    let inner_vals : Array[Int32] = []
    ignore(
      @core.autorun(rt, fn() {
        outer_runs.val += 1
        let o = outer.get()
        let pc = @patch.PatchableComputed::new(
          rt,
          compute=fn(ctx) {
            ctx.track_channel_same(ch)
            // Reading inner_fb.get() inside compute must be untracked by outer autorun!
            o + inner_fb.get()
          },
          apply_patch=fn(_ctx, cur, patches) { Applied(cur + patches.length()) },
        )
        inner_vals.push(pc.peek())
      }),
    )
    assert_eq(outer_runs.val, 1)
    assert_eq(ch.subscriber_count(), 1)
    // Mutating inner_fb must NOT trigger outer autorun (compute ran under untrack)
    inner_fb.set(20)
    assert_eq(outer_runs.val, 1)
    // Mutating outer disposes previous PatchableComputed and creates a fresh one
    outer.set(2)
    assert_eq(outer_runs.val, 2)
    assert_eq(ch.subscriber_count(), 1)
    assert_eq(inner_vals, [11, 22])
  })
  root4.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "PatchableComputed: signal_id, scope, runtime, initial-compute emit, post-dispose get, batch-mid creation, and diamond convergence" {
  let rt = @core.Runtime::new()

  // 1. signal_id(), scope(), runtime(), ch.signal_id(), and dual track_channel on same channel
  let root1 = rt.create_scope()
  let scope_cleanup_ran : Ref[Bool] = Ref(false)
  root1.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    assert_true(rt.is_signal_alive(ch.signal_id()))
    let pc1 = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel(ch, fn(x) { x })
        ctx.track_channel(ch, fn(x) { x * 10 })
        0
      },
      apply_patch=fn(_ctx, cur, patches) {
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        Applied(acc)
      },
    )
    assert_true(physical_equal(pc1.runtime(), rt))
    assert_true(pc1.scope().is_alive())
    pc1.scope().on_cleanup(fn() { scope_cleanup_ran.val = true })
    assert_eq(ch.subscriber_count(), 2)

    // Downstream pc2 tracks pc1.signal_id() via track_signal_fallback AND ch directly (diamond)
    let pc2 = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel_same(ch)
        ctx.track_signal_fallback(pc1.signal_id())
        pc1.peek() + 100
      },
      apply_patch=fn(_ctx, cur, patches) { Applied(cur + patches.length()) },
    )
    assert_eq(pc2.peek(), 100)
    ch.emit(3)
    // pc1: 0 + 3 + 30 = 33; pc2 converges via pc1.signal_id() fallback to 133
    assert_eq(pc1.peek(), 33)
    assert_eq(pc2.peek(), 133)

    // Reading pc1.get() after pc1.dispose() inside autorun returns cached value and creates no edge
    pc1.dispose()
    assert_true(scope_cleanup_ran.val)
    assert_false(pc1.scope().is_alive())
    let dead_read : Ref[Int32] = Ref(0)
    let eff = @core.autorun(rt, fn() { dead_read.val = pc1.get() })
    assert_eq(dead_read.val, 33)
    eff.dispose()
    ch.dispose()
    assert_false(rt.is_signal_alive(ch.signal_id()))
  })
  root1.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 2. Patch emitted during initial compute(ctx) is not stranded
  let root2 = rt.create_scope()
  root2.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let emitted_once : Ref[Bool] = Ref(false)
    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel_same(ch)
        if !emitted_once.val {
          emitted_once.val = true
          ch.emit(5)
        }
        10
      },
      apply_patch=fn(_ctx, cur, patches) {
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        Applied(acc)
      },
    )
    assert_eq(pc.peek(), 15)
  })
  root2.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 3. Disposing parent scope inside initial compute(ctx) still keeps peek() total and leaves zero residue
  let root3 = rt.create_scope()
  let mut pc3_opt : @patch.PatchableComputed[Int32, Int32]? = None
  root3.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel_same(ch)
        root3.dispose()
        77
      },
      apply_patch=fn(_ctx, cur, _patches) { Applied(cur) },
    )
    pc3_opt = Some(pc)
  })
  let pc3 = pc3_opt.unwrap()
  assert_false(pc3.is_alive())
  assert_eq(pc3.peek(), 77)
  assert_eq(pc3.get(), 77)
  assert_true(rt.diagnostics().is_clean())

  // 4. PatchableComputed created mid-batch ignores pre-construction emits and receives post-construction emits
  let root4 = rt.create_scope()
  root4.with_scope(() => {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let seen : Array[Array[Int32]] = []
    let mut pc_opt : @patch.PatchableComputed[Int32, Int32]? = None
    rt.batch(fn() {
      ch.emit(1)
      let pc = @patch.PatchableComputed::new(
        rt,
        compute=fn(ctx) {
          ctx.track_channel_same(ch)
          100
        },
        apply_patch=fn(_ctx, cur, patches) {
          seen.push(patches)
          let mut acc = cur
          for i = 0; i < patches.length(); i = i + 1 {
            acc += patches[i]
          }
          Applied(acc)
        },
      )
      pc_opt = Some(pc)
      ch.emit(2)
    })
    assert_eq(seen, [[2]])
    assert_eq(pc_opt.unwrap().peek(), 102)
  })
  root4.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 5. QueueScheduler + force_recompute defers and executes once on flush
  let root5 = rt.create_scope()
  root5.with_scope(() => {
    let sched = @core.QueueScheduler::new()
    let base = @core.Atom::new(rt, 1)
    let compute_runs : Ref[Int32] = Ref(0)
    let pc = @patch.PatchableComputed::new(
      rt,
      scheduler=sched,
      compute=fn(_ctx) {
        compute_runs.val += 1
        base.peek() * 10
      },
      apply_patch=fn(_ctx, cur, _patches : Array[Int32]) { Applied(cur) },
    )
    assert_eq(pc.peek(), 10)
    assert_eq(compute_runs.val, 1)
    base.set(2)
    pc.force_recompute()
    assert_eq(pc.peek(), 10)
    assert_eq(sched.pending_count(), 1)
    sched.flush()
    assert_eq(pc.peek(), 20)
    assert_eq(compute_runs.val, 2)
  })
  root5.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "DEF-01: PatchChannel, on_patch, and PatchableComputed created under pause_collect_child survive parent scope disposal" {
  let rt = @core.Runtime::new()
  let parent = rt.create_scope()
  let ext = rt.create_scope()
  let mut ch_opt : @patch.PatchChannel[Int32]? = None
  let mut sub_opt : @patch.PatchSubscription? = None
  let mut pc_opt : @patch.PatchableComputed[Int32, Int32]? = None
  let seen_sub : Array[Array[Int32]] = []

  parent.with_scope(() => {
    rt.pause_collect_child()
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let sub = ch.on_patch(fn(ps) { seen_sub.push(ps) })
    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel_same(ch)
        0
      },
      apply_patch=fn(_ctx, cur, patches) {
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        Applied(acc)
      },
    )
    rt.resume_collect_child()
    ch_opt = Some(ch)
    sub_opt = Some(sub)
    pc_opt = Some(pc)
  })

  let ch = ch_opt.unwrap()
  let sub = sub_opt.unwrap()
  let pc = pc_opt.unwrap()
  let ext_seen : Array[Array[Int32]] = []
  ext.with_scope(() => ignore(ch.on_patch(fn(ps) { ext_seen.push(ps) })))

  assert_eq(ch.subscriber_count(), 3)
  // Disposing parent scope must NOT kill detached channel or clear its subscribers.
  parent.dispose()
  assert_true(ch.is_alive())
  assert_true(sub.is_alive())
  assert_true(pc.is_alive())
  assert_eq(ch.subscriber_count(), 3)

  ch.emit(10)
  ch.emit_batch([20, 30])
  assert_eq(seen_sub, [[10], [20, 30]])
  assert_eq(ext_seen, [[10], [20, 30]])
  assert_eq(pc.peek(), 60)

  // Explicit disposal cleans everything to zero residue.
  ch.dispose()
  assert_false(ch.is_alive())
  assert_eq(ch.subscriber_count(), 0)
  sub.dispose()
  pc.dispose()
  ext.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "DEF-01: PatchChannel created under autorun_with_options and Computed::new_with_options ctx.pause_collect_child survives reruns" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let ext = rt.create_scope()
  let mut ch_from_autorun : @patch.PatchChannel[Int32]? = None
  let mut ch_from_computed : @patch.PatchChannel[Int32]? = None

  root.with_scope(() => {
    let trigger = @core.Atom::new(rt, 0)
    let eff = @core.autorun_with_options(rt, fn(ctx) {
      let v = trigger.get()
      if v == 0 {
        ctx.pause_collect_child()
        ch_from_autorun = Some(@patch.PatchChannel::new(rt))
        ctx.resume_collect_child()
      }
    })
    let comp = @core.Computed::new_with_options(rt, eq=fn(a, b) { a == b }, fn(
      ctx,
    ) {
      let v = trigger.get()
      if v == 0 {
        ctx.pause_collect_child()
        ch_from_computed = Some(@patch.PatchChannel::new(rt))
        ctx.resume_collect_child()
      }
      v * 2
    })

    let ch_a = ch_from_autorun.unwrap()
    let ch_c = ch_from_computed.unwrap()
    let seen_a : Array[Array[Int32]] = []
    let seen_c : Array[Array[Int32]] = []
    let mut pc_a_opt : @patch.PatchableComputed[Int32, Int32]? = None
    ext.with_scope(() => {
      ignore(ch_a.on_patch(fn(ps) { seen_a.push(ps) }))
      ignore(ch_c.on_patch(fn(ps) { seen_c.push(ps) }))
      pc_a_opt = Some(
        @patch.PatchableComputed::new(
          rt,
          compute=fn(ctx) {
            ctx.track_channel_same(ch_a)
            100
          },
          apply_patch=fn(_ctx, cur, patches) {
            let mut acc = cur
            for i = 0; i < patches.length(); i = i + 1 {
              acc += patches[i]
            }
            Applied(acc)
          },
        ),
      )
    })

    // Trigger rerun of both autorun and computed; detached channels must remain intact.
    trigger.set(1)
    assert_eq(comp.get(), 2)
    assert_true(ch_a.is_alive())
    assert_true(ch_c.is_alive())
    assert_eq(ch_a.subscriber_count(), 2)
    assert_eq(ch_c.subscriber_count(), 1)

    ch_a.emit(5)
    ch_c.emit(7)
    assert_eq(seen_a, [[5]])
    assert_eq(seen_c, [[7]])
    assert_eq(pc_a_opt.unwrap().peek(), 105)

    // Even after disposing autorun and computed, detached channels stay alive and delivering.
    eff.dispose()
    comp.dispose()
    assert_true(ch_a.is_alive())
    assert_true(ch_c.is_alive())
    assert_eq(ch_a.subscriber_count(), 2)
    assert_eq(ch_c.subscriber_count(), 1)
    ch_a.emit_batch([1, 2])
    ch_c.emit(9)
    assert_eq(seen_a, [[5], [1, 2]])
    assert_eq(seen_c, [[7], [9]])
    assert_eq(pc_a_opt.unwrap().peek(), 108)
  })

  root.dispose()
  let ch_a = ch_from_autorun.unwrap()
  let ch_c = ch_from_computed.unwrap()
  assert_true(ch_a.is_alive())
  assert_true(ch_c.is_alive())
  assert_eq(ch_a.subscriber_count(), 2)
  assert_eq(ch_c.subscriber_count(), 1)

  ch_a.dispose()
  ch_c.dispose()
  assert_eq(ch_a.subscriber_count(), 0)
  assert_eq(ch_c.subscriber_count(), 0)
  ext.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "DEF-01: PatchChannel detached via without_owner and top-level unowned survives outer disposal, owned clears on scope dispose" {
  let rt = @core.Runtime::new()

  // 1. Top-level unowned channel + without_owner channel
  let top_ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
  let outer = rt.create_scope()
  let mut wo_ch_opt : @patch.PatchChannel[Int32]? = None
  let mut owned_ch_opt : @patch.PatchChannel[Int32]? = None
  let ext = rt.create_scope()
  let seen_top : Array[Array[Int32]] = []
  let seen_wo : Array[Array[Int32]] = []
  let seen_owned : Array[Array[Int32]] = []

  outer.with_scope(() => {
    wo_ch_opt = Some(rt.without_owner(fn() { @patch.PatchChannel::new(rt) }))
    owned_ch_opt = Some(@patch.PatchChannel::new(rt))
  })
  let wo_ch = wo_ch_opt.unwrap()
  let owned_ch = owned_ch_opt.unwrap()
  ext.with_scope(() => {
    ignore(top_ch.on_patch(fn(ps) { seen_top.push(ps) }))
    ignore(wo_ch.on_patch(fn(ps) { seen_wo.push(ps) }))
    ignore(owned_ch.on_patch(fn(ps) { seen_owned.push(ps) }))
  })

  outer.dispose()
  // Owned channel died and cleared external subscriber; detached channels survived.
  assert_false(owned_ch.is_alive())
  assert_eq(owned_ch.subscriber_count(), 0)
  assert_true(top_ch.is_alive())
  assert_true(wo_ch.is_alive())
  assert_eq(top_ch.subscriber_count(), 1)
  assert_eq(wo_ch.subscriber_count(), 1)

  owned_ch.emit(99)
  top_ch.emit(1)
  wo_ch.emit(2)
  assert_eq(seen_owned, [])
  assert_eq(seen_top, [[1]])
  assert_eq(seen_wo, [[2]])

  top_ch.dispose()
  wo_ch.dispose()
  ext.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "parity: nested batch coalescing, force_recompute + emit batch order, idempotent dispose on_cleanup, and inner computed teardown" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let state = Ref(10)
  let compute_runs = Ref(0)
  let patch_batches : Array[Array[Int32]] = []
  let cleanup_runs = Ref(0)
  let replace_log : Array[(Int32, Int32)] = []
  let inner_computeds : Array[@core.Computed[Int32]] = []
  let (ch, inner_atom, pc) = root.with_scope(fn() {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    let inner_atom = @core.Atom::new(rt, 1)
    let pc = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        compute_runs.val += 1
        ctx.track_channel_same(ch)
        ctx.on_cleanup(fn() { cleanup_runs.val += 1 })
        // Inner computed owned by eval_scope must be destroyed on fallback & dispose
        let ic = @core.Computed::new(rt, fn() { inner_atom.get() * 10 })
        inner_computeds.push(ic)
        state.val + ic.peek()
      },
      apply_patch=fn(_ctx, cur, patches) {
        patch_batches.push(patches.copy())
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        @patch.PatchOutcome::Applied(acc)
      },
      on_replace=fn(old_v, new_v) { replace_log.push((old_v, new_v)) },
    )
    (ch, inner_atom, pc)
  })
  assert_eq(compute_runs.val, 1)
  assert_eq(pc.get(), 20)
  assert_eq(pc.phase(), @patch.PatchPhase::Patch)
  assert_eq(inner_computeds.length(), 1)
  assert_true(inner_computeds[0].is_alive())

  // 1. Nested batch coalesces multiple emits and flushes ONLY at the outer boundary
  let observed_during_batch : Array[Int32] = []
  rt.batch(fn() {
    state.val += 2
    ch.emit(2)
    observed_during_batch.push(pc.peek())
    rt.batch(fn() {
      state.val += 3
      ch.emit(3)
      observed_during_batch.push(pc.peek())
    })
    // Inner batch exited, outer still open: must NOT have flushed yet
    observed_during_batch.push(pc.peek())
    state.val += 5
    ch.emit(5)
  })
  assert_eq(observed_during_batch, [20, 20, 20])
  assert_eq(patch_batches, [[2, 3, 5]])
  assert_eq(pc.get(), 30)
  assert_eq(compute_runs.val, 1)

  // 2. Same-batch force_recompute() BEFORE emit() skips stale apply_patch and rebuilds once
  let prev_batches = patch_batches.length()
  rt.batch(fn() {
    pc.force_recompute()
    state.val = 100
    ch.emit(999)
  })
  assert_eq(patch_batches.length(), prev_batches)
  assert_eq(compute_runs.val, 2)
  assert_eq(cleanup_runs.val, 1)
  assert_false(inner_computeds[0].is_alive())
  assert_eq(inner_computeds.length(), 2)
  assert_true(inner_computeds[1].is_alive())
  assert_eq(pc.get(), 110)
  assert_eq(replace_log, [(30, 110)])

  // 3. Same-batch emit() BEFORE force_recompute() also skips stale apply_patch
  rt.batch(fn() {
    state.val = 200
    ch.emit(888)
    pc.force_recompute()
  })
  assert_eq(patch_batches.length(), prev_batches)
  assert_eq(compute_runs.val, 3)
  assert_eq(cleanup_runs.val, 2)
  assert_false(inner_computeds[1].is_alive())
  assert_eq(inner_computeds.length(), 3)
  assert_true(inner_computeds[2].is_alive())
  assert_eq(pc.get(), 210)
  assert_eq(replace_log, [(30, 110), (110, 210)])

  // 4. Clean force_recompute() when no patches are pending still runs full recompute
  inner_atom.set(2)
  pc.force_recompute()
  assert_eq(compute_runs.val, 4)
  assert_eq(cleanup_runs.val, 3)
  assert_false(inner_computeds[2].is_alive())
  assert_true(inner_computeds[3].is_alive())
  assert_eq(pc.get(), 220)

  // 5. Idempotent dispose fires on_cleanup exactly once and destroys inner computed;
  //    subsequent force_recompute() and upstream emits are no-ops
  pc.dispose()
  assert_false(pc.is_alive())
  assert_false(inner_computeds[3].is_alive())
  assert_eq(cleanup_runs.val, 4)
  assert_eq(ch.subscriber_count(), 0)
  pc.dispose()
  assert_eq(cleanup_runs.val, 4)
  pc.force_recompute()
  ch.emit(123)
  assert_eq(compute_runs.val, 4)
  assert_eq(patch_batches.length(), prev_batches)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
fn stress_lcg_next(seed : Ref[Int32]) -> Int32 {
  let next = (seed.val.to_int64() * 1103515245L + 12345L) & 0x7fffffffL
  seed.val = next.to_int()
  seed.val
}

///|
test "stress: >=100 dynamic PatchChannel and PatchableComputed graph with fallback, mid-run teardown, and zero residue" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()
  let seed = Ref(20261206)

  // Plain oracle state for 8 root channels + 8 fallback atoms + 8 signal_with atoms
  let ch_sums : Array[Int32] = [0, 0, 0, 0, 0, 0, 0, 0]
  let fb_vals : Array[Int32] = [1, 2, 3, 4, 5, 6, 7, 8]
  let with_vals : Array[Int32] = [10, 10, 10, 10, 10, 10, 10, 10]
  let channels : Array[@patch.PatchChannel[Int32]] = []
  let fb_atoms : Array[@core.Atom[Int32]] = []
  let with_atoms : Array[@core.Atom[Int32]] = []
  let l1_pcs : Array[@patch.PatchableComputed[Int32, Int32]] = []
  let l2_pcs : Array[@patch.PatchableComputed[Int32, Int32]] = []
  let l3_comps : Array[@core.Computed[Int32]] = []
  let l3_autorun_vals : Array[Int32] = []
  let on_patch_totals : Array[Int32] = [0, 0, 0, 0, 0, 0, 0, 0]
  let item_cleanups = Ref(0)
  let item_created = Ref(0)

  // Permanent branch + detachable dynamic branch
  let branch_a = root.with_scope(fn() { rt.create_scope() })
  let branch_b = Ref(root.with_scope(fn() { rt.create_scope() }))

  root.with_scope(fn() {
    for i = 0; i < 8; i = i + 1 {
      let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
      channels.push(ch)
      fb_atoms.push(@core.Atom::new(rt, fb_vals[i]))
      with_atoms.push(@core.Atom::new(rt, with_vals[i]))
      let idx = i
      ignore(
        ch.on_patch(fn(ps) {
          for k = 0; k < ps.length(); k = k + 1 {
            on_patch_totals[idx] += ps[k]
          }
        }),
      )
      ignore(ch.on_patch(scheduler=q, fn(_ps) { () }))
    }
  })

  // Layer 1 (24 PatchableComputed nodes): 16 in branch_a, 8 in branch_b
  for i = 0; i < 24; i = i + 1 {
    let idx = i
    let ch_idx = i % 8
    let fb_idx = (i + 3) % 8
    let target_scope = if i < 16 { branch_a } else { branch_b.val }
    let pc = target_scope.with_scope(fn() {
      let use_q = idx % 6 == 0
      let build = fn(ctx : @patch.PatchTrackContext[Int32]) -> Int32 {
        ctx.track_channel_same(channels[ch_idx])
        ctx.track_atom_fallback(fb_atoms[fb_idx])
        ctx.track_atom_with(with_atoms[ch_idx], fn() { 0 })
        item_created.val += 1
        ctx.on_cleanup(fn() { item_cleanups.val += 1 })
        ch_sums[ch_idx] +
        fb_atoms[fb_idx].peek() * 10 +
        with_atoms[ch_idx].peek()
      }
      let apply = fn(
        _ctx : @patch.PatchTrackContext[Int32],
        cur : Int32,
        patches : Array[Int32],
      ) -> @patch.PatchOutcome[Int32] {
        for k = 0; k < patches.length(); k = k + 1 {
          if patches[k] == -999 {
            return @patch.PatchOutcome::FallbackFullRecompute
          }
        }
        let next = ch_sums[ch_idx] +
          fb_atoms[fb_idx].peek() * 10 +
          with_atoms[ch_idx].peek()
        if next == cur {
          @patch.PatchOutcome::Unchanged
        } else {
          @patch.PatchOutcome::Applied(next)
        }
      }
      if use_q {
        @patch.PatchableComputed::new(
          rt,
          compute=build,
          apply_patch=apply,
          scheduler=q,
        )
      } else {
        @patch.PatchableComputed::new(rt, compute=build, apply_patch=apply)
      }
    })
    l1_pcs.push(pc)
  }

  // Layer 2 (24 chained PatchableComputed nodes) + Layer 3 (32 Computed + 16 autorun)
  for i = 0; i < 24; i = i + 1 {
    let idx = i
    let target_scope = if i < 16 { branch_a } else { branch_b.val }
    let pc2 = target_scope.with_scope(fn() {
      @patch.PatchableComputed::new(
        rt,
        compute=fn(ctx) {
          ctx.track_signal_with(l1_pcs[idx].signal_id(), fn() {
            l1_pcs[idx].peek()
          })
          item_created.val += 1
          ctx.on_cleanup(fn() { item_cleanups.val += 1 })
          l1_pcs[idx].peek() + idx
        },
        apply_patch=fn(_ctx, _cur, patches) {
          @patch.PatchOutcome::Applied(patches[patches.length() - 1] + idx)
        },
      )
    })
    l2_pcs.push(pc2)
    let c = target_scope.with_scope(fn() {
      @core.Computed::new(rt, fn() { pc2.get() * 2 })
    })
    l3_comps.push(c)
    if i < 16 {
      let slot = l3_autorun_vals.length()
      l3_autorun_vals.push(0)
      branch_a.with_scope(fn() {
        ignore(@core.autorun(rt, fn() { l3_autorun_vals[slot] = c.get() }))
      })
    }
  }
  // Extra 16 Computed combining pairs of Layer-1 & Layer-2 nodes in branch_a
  for i = 0; i < 16; i = i + 1 {
    let idx = i
    let c = branch_a.with_scope(fn() {
      @core.Computed::new(rt, fn() {
        l1_pcs[idx].get() + l2_pcs[(idx + 1) % 16].get()
      })
    })
    l3_comps.push(c)
  }

  // Total logical reactive objects:
  // 8 channels + 16 atoms + 16 on_patch + 24 l1 + 24 l2 + 40 computed + 16 autorun = 144 (>= 100)
  let logical_nodes = channels.length() +
    fb_atoms.length() +
    with_atoms.length() +
    16 +
    l1_pcs.length() +
    l2_pcs.length() +
    l3_comps.length() +
    l3_autorun_vals.length()
  assert_true(logical_nodes >= 100)
  assert_true(rt.diagnostics().total_active_nodes() >= 100)

  // 30 deterministic rounds of mixed emissions, batches, fallbacks, force_recompute, and mid-run teardown/rebuild
  for round = 0; round < 30; round = round + 1 {
    let r1 = stress_lcg_next(seed)
    let ch_i = r1 % 8
    let fb_i = stress_lcg_next(seed) % 8
    let delta = stress_lcg_next(seed) % 11 - 5
    match round % 6 {
      0 => {
        ch_sums[ch_i] += delta
        channels[ch_i].emit(delta)
      }
      1 =>
        rt.batch(fn() {
          ch_sums[ch_i] += delta
          channels[ch_i].emit(delta)
          let d2 = delta + 1
          ch_sums[ch_i] += d2
          channels[ch_i].emit(d2)
          with_vals[ch_i] += 1
          with_atoms[ch_i].set(with_vals[ch_i])
        })
      2 =>
        // Concurrent channel emit + fallback atom write inside nested batch
        rt.batch(fn() {
          ch_sums[ch_i] += delta
          channels[ch_i].emit(delta)
          rt.batch(fn() {
            fb_vals[fb_i] += 1
            fb_atoms[fb_i].set(fb_vals[fb_i])
          })
        })
      3 => {
        // Trigger FallbackFullRecompute sentinel
        ch_sums[ch_i] += -999
        channels[ch_i].emit(-999)
      }
      4 => {
        // emit_batch + force_recompute
        ch_sums[ch_i] += 3
        channels[ch_i].emit_batch([1, 2])
        l1_pcs[round % 16].force_recompute()
      }
      _ => q.flush()
    }
    if round == 14 {
      // Mid-run partial teardown of branch_b (8 l1 + 8 l2 + 8 computed)
      branch_b.val.dispose()
      for i = 16; i < 24; i = i + 1 {
        assert_false(l1_pcs[i].is_alive())
        assert_false(l2_pcs[i].is_alive())
      }
      // Rebuild a fresh dynamic branch_b with 24 new nodes under root
      let fresh = root.with_scope(fn() { rt.create_scope() })
      branch_b.val = fresh
      for i = 0; i < 8; i = i + 1 {
        let ch_idx = i
        fresh.with_scope(fn() {
          let p = @patch.PatchableComputed::new(
            rt,
            compute=fn(ctx) {
              ctx.track_channel_same(channels[ch_idx])
              item_created.val += 1
              ctx.on_cleanup(fn() { item_cleanups.val += 1 })
              ch_sums[ch_idx]
            },
            apply_patch=fn(_ctx, _cur, _ps) {
              @patch.PatchOutcome::Applied(ch_sums[ch_idx])
            },
          )
          let c = @core.Computed::new(rt, fn() { p.get() + 1 })
          ignore(@core.autorun(rt, fn() { ignore(c.get()) }))
        })
      }
    }
  }
  q.flush()

  // Verify exact oracle consistency for all surviving branch_a nodes
  for i = 0; i < 16; i = i + 1 {
    let ch_idx = i % 8
    let fb_idx = (i + 3) % 8
    let expected_l1 = ch_sums[ch_idx] + fb_vals[fb_idx] * 10 + with_vals[ch_idx]
    let expected_l2 = expected_l1 + i
    assert_eq(l1_pcs[i].get(), expected_l1)
    assert_eq(l2_pcs[i].get(), expected_l2)
    assert_eq(l3_comps[i].get(), expected_l2 * 2)
    assert_eq(l3_autorun_vals[i], expected_l2 * 2)
  }

  // Tear down root and assert strict zero residue across all diagnostics & channels
  root.dispose()
  q.flush()
  for i = 0; i < channels.length(); i = i + 1 {
    assert_false(channels[i].is_alive())
    assert_eq(channels[i].subscriber_count(), 0)
  }
  assert_eq(item_cleanups.val, item_created.val)
  let diag = rt.diagnostics()
  assert_true(diag.is_clean())
  assert_eq(diag.active_scopes, 0)
  assert_eq(diag.active_atoms, 0)
  assert_eq(diag.active_computeds, 0)
  assert_eq(diag.active_custom_signals, 0)
  assert_eq(diag.active_effects, 0)
  assert_eq(diag.active_edges, 0)
}

///|
test "panic track_channel across different runtimes aborts" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let ch2 : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt2)
  ignore(
    @patch.PatchableComputed::new(
      rt1,
      compute=fn(ctx) {
        ctx.track_channel_same(ch2)
        0
      },
      apply_patch=fn(_ctx, cur, _patches) { Applied(cur) },
    ),
  )
}

///|
test "ReorderInfo: canonical reposition/swap/permutation parity, Eq, Debug, lazy new_index_of, and apply_to_array" {
  // 1. Reposition forward (limit == 1, limit < dist, limit > dist, dist == 1)
  let repo_cases : Array[(Int32, Int32, Int32)] = [
    (0, 9, 1),
    (9, 0, 1),
    (1, 5, 2),
    (5, 1, 2),
    (1, 3, 5),
    (3, 1, 5),
    (0, 1, 4),
    (1, 0, 4),
  ]
  for c = 0; c < repo_cases.length(); c = c + 1 {
    let (start, new_start, limit) = repo_cases[c]
    let fast = @patch.ReorderInfo::from_reposition(start, new_start, limit)
    assert_true(fast.is_canonical_reposition())
    assert_false(fast.is_canonical_swap())
    assert_false(fast.is_permutation())
    // Build oracle moves explicitly
    let oracle_moves : Array[(Int32, Int32)] = []
    for i = 0; i < limit; i = i + 1 {
      oracle_moves.push((start + i, new_start + i))
    }
    if new_start < start {
      for i = new_start; i < start; i = i + 1 {
        oracle_moves.push((i, i + limit))
      }
    } else {
      for i = start + limit; i < new_start + limit; i = i + 1 {
        oracle_moves.push((i, i - limit))
      }
    }
    let explicit = @patch.ReorderInfo::from_moves(
      Reposition,
      oracle_moves,
      start~,
      new_start~,
      limit~,
    )
    // Eq and Debug before materializing fast.moves()
    assert_eq(fast, explicit)
    assert_eq(explicit, fast)
    assert_eq(fast.affected_range, explicit.affected_range)
    assert_eq(fast.moved_count, explicit.moved_count)
    // new_index_of parity for every index in [-1, 11]
    for idx = -1; idx <= 11; idx = idx + 1 {
      assert_eq(fast.new_index_of(idx), explicit.new_index_of(idx))
    }
    // for_each_move and for_each_moved_dest parity
    let iterated : Array[(Int32, Int32)] = []
    fast.for_each_move(fn(o, n) { iterated.push((o, n)) })
    assert_eq(iterated, oracle_moves)
    let dests : Array[Int32] = []
    fast.for_each_moved_dest(fn(d) { dests.push(d) })
    assert_eq(dests.length(), fast.moved_count)
    // apply_to_array parity against explicit moves
    let a1 : Array[Int32] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
    let a2 : Array[Int32] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
    fast.apply_to_array(a1)
    explicit.apply_to_array(a2)
    assert_eq(a1, a2)
    // Debug and Eq remain consistent after materializing moves()
    assert_eq(fast.moves(), oracle_moves)
    assert_eq(
      Debug::to_repr(fast).to_string(),
      Debug::to_repr(explicit).to_string(),
    )
    assert_eq(fast, explicit)
  }

  // No-op reposition (start == new_start, limit == 0)
  let noop_r1 = @patch.ReorderInfo::from_reposition(2, 2, 1)
  assert_eq(noop_r1.moved_count, 0)
  assert_eq(noop_r1.affected_range, None)
  assert_eq(noop_r1.moves(), [])
  assert_eq(noop_r1.new_index_of(2), None)
  let noop_r2 = @patch.ReorderInfo::from_reposition(0, 3, 0)
  assert_eq(noop_r2.moved_count, 0)
  assert_eq(noop_r2.affected_range, None)
  assert_eq(noop_r2.moves(), [])

  // 2. Swap forward, backward, adjacent, and multi-item block
  let swap_cases : Array[(Int32, Int32, Int32)] = [
    (0, 9, 1),
    (9, 0, 1),
    (1, 3, 2),
    (3, 1, 2),
    (2, 6, 3),
    (6, 2, 3),
  ]
  for c = 0; c < swap_cases.length(); c = c + 1 {
    let (start, new_start, limit) = swap_cases[c]
    let fast = @patch.ReorderInfo::from_swap(start, new_start, limit)
    assert_true(fast.is_canonical_swap())
    assert_false(fast.is_canonical_reposition())
    let oracle_moves : Array[(Int32, Int32)] = []
    for i = 0; i < limit; i = i + 1 {
      oracle_moves.push((start + i, new_start + i))
      oracle_moves.push((new_start + i, start + i))
    }
    let explicit = @patch.ReorderInfo::from_moves(
      Swap,
      oracle_moves,
      start~,
      new_start~,
      limit~,
    )
    assert_eq(fast, explicit)
    assert_eq(fast.affected_range, explicit.affected_range)
    assert_eq(fast.moved_count, explicit.moved_count)
    for idx = -1; idx <= 11; idx = idx + 1 {
      assert_eq(fast.new_index_of(idx), explicit.new_index_of(idx))
    }
    let a1 : Array[Int32] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
    let a2 : Array[Int32] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
    fast.apply_to_array(a1)
    explicit.apply_to_array(a2)
    assert_eq(a1, a2)
    assert_eq(fast.moves(), oracle_moves)
    assert_eq(
      Debug::to_repr(fast).to_string(),
      Debug::to_repr(explicit).to_string(),
    )
  }

  // 3. Permutation: empty, identity, 2-cycle, multi-cycle + defensive copy + perm preservation after apply_to_array
  let empty_p = @patch.ReorderInfo::from_permutation(Sort, [])
  assert_true(empty_p.is_permutation())
  assert_eq(empty_p.permutation_length(), 0)
  assert_eq(empty_p.moved_count, 0)
  assert_eq(empty_p.affected_range, None)
  assert_eq(empty_p.new_index_of(0), None)
  assert_eq(empty_p.moves(), [])

  let ident_p = @patch.ReorderInfo::from_permutation(Sort, [0, 1, 2])
  let ident_m = @patch.ReorderInfo::from_moves(Sort, [(0, 0), (1, 1), (2, 2)])
  assert_eq(ident_p, ident_m)
  assert_eq(ident_p.moved_count, 0)
  assert_eq(ident_p.affected_range, None)
  assert_eq(ident_p.new_index_of(1), Some(1))
  assert_eq(ident_p.new_index_of(3), None)

  let raw_perm : FixedArray[Int32] = [0, 4, 2, 5, 1, 3, 6]
  let p_info = @patch.ReorderInfo::from_permutation(Sort, raw_perm)
  raw_perm[0] = 99 // defensive copy check
  assert_eq(p_info.affected_range, Some((1, 5)))
  assert_eq(p_info.moved_count, 4)
  // Apply to two independent arrays to verify sign-bit restore leaves perm intact
  let b1 : Array[Int32] = [10, 20, 30, 40, 50, 60, 70]
  let b2 : Array[Int32] = [10, 20, 30, 40, 50, 60, 70]
  p_info.apply_to_array(b1)
  p_info.apply_to_array(b2)
  assert_eq(b1, [10, 50, 30, 60, 20, 40, 70])
  assert_eq(b2, b1)
  assert_eq(p_info.new_index_of(0), Some(0))
  assert_eq(p_info.new_index_of(4), Some(1))
  assert_eq(p_info.new_index_of(1), Some(4))
  assert_eq(p_info.new_index_of(5), Some(3))
  assert_eq(p_info.new_index_of(3), Some(5))
  assert_eq(p_info.new_index_of(7), None)
  let p_explicit = @patch.ReorderInfo::from_moves(Sort, [
    (0, 0),
    (4, 1),
    (2, 2),
    (5, 3),
    (1, 4),
    (3, 5),
    (6, 6),
  ])
  assert_eq(p_info, p_explicit)
  assert_eq(
    Debug::to_repr(p_info).to_string(),
    Debug::to_repr(p_explicit).to_string(),
  )

  // 4. Explicit moves lazy lookup: dense (>8 compact), sparse (>8 large gap -> Map fallback),
  //    duplicate old_index (last-write-wins), and negative index fallback.
  let dense_moves : Array[(Int32, Int32)] = []
  for i = 0; i < 20; i = i + 1 {
    dense_moves.push((i + 5, (i + 1) % 20 + 5))
  }
  let dense_info = @patch.ReorderInfo::from_moves_owned(Reorder, dense_moves)
  assert_eq(dense_info.new_index_of(4), None)
  assert_eq(dense_info.new_index_of(5), Some(6))
  assert_eq(dense_info.new_index_of(24), Some(5))
  assert_eq(dense_info.new_index_of(25), None)
  // Second query hits cached dense table
  assert_eq(dense_info.new_index_of(-2147483648), None)
  assert_eq(dense_info.new_index_of(10), Some(11))

  let sparse_moves : Array[(Int32, Int32)] = [
    (0, 100000),
    (100000, 0),
    (1, 2),
    (2, 3),
    (3, 4),
    (4, 5),
    (5, 6),
    (6, 7),
    (7, 1),
  ]
  let sparse_info = @patch.ReorderInfo::from_moves_owned(Reorder, sparse_moves)
  assert_eq(sparse_info.new_index_of(0), Some(100000))
  assert_eq(sparse_info.new_index_of(100000), Some(0))
  assert_eq(sparse_info.new_index_of(500), None)

  // Duplicate old_idx in explicit moves obeys last-write-wins (small & large)
  let dup_small = @patch.ReorderInfo::from_moves(Reorder, [(0, 1), (0, 2)])
  assert_eq(dup_small.new_index_of(0), Some(2))
}

///|
test "panic ReorderInfo::from_reposition negative start aborts" {
  ignore(@patch.ReorderInfo::from_reposition(-1, 2, 1))
}

///|
test "panic ReorderInfo::from_reposition overflow aborts" {
  ignore(@patch.ReorderInfo::from_reposition(0, 2147483647, 1))
}

///|
test "panic ReorderInfo::from_swap overlap aborts" {
  ignore(@patch.ReorderInfo::from_swap(1, 2, 2))
}

///|
test "panic ReorderInfo::from_permutation negative index aborts" {
  ignore(@patch.ReorderInfo::from_permutation(Sort, [-1, 0, 1]))
}

///|
test "panic ReorderInfo::from_permutation duplicate index aborts" {
  ignore(@patch.ReorderInfo::from_permutation(Sort, [1, 1, 0]))
}

///|
test "panic ReorderInfo::from_permutation out of range index aborts" {
  ignore(@patch.ReorderInfo::from_permutation(Sort, [0, 3, 1]))
}

///|
test "PatchChannel::on_patch ownership transfer: retained arrays, handler mutation, adaptive batch sizing, and reentrancy" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let retained : Array[Array[Int32]] = []
  let mutated_seen : Array[Array[Int32]] = []
  let ch = root.with_scope(fn() {
    let ch : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    ignore(ch.on_patch(fn(ps) { retained.push(ps) }))
    ignore(
      ch.on_patch(fn(ps) {
        let snap = ps.copy()
        mutated_seen.push(snap)
        // Mutating received array must not affect sibling subscribers or future emissions
        ps.push(-999)
        ps.clear()
      }),
    )
    ch
  })

  // Consecutive single-patch emissions
  ch.emit(1)
  ch.emit(2)
  ch.emit(3)
  assert_eq(retained, [[1], [2], [3]])
  assert_eq(mutated_seen, [[1], [2], [3]])

  // Multi-patch batch (10 patches)
  rt.batch(fn() {
    for i = 0; i < 10; i = i + 1 {
      ch.emit(100 + i)
    }
  })
  assert_eq(retained[3], [100, 101, 102, 103, 104, 105, 106, 107, 108, 109])

  // Large batch (> 256 patches) exercising hint_cap clamp at 256
  let expected_large : Array[Int32] = []
  rt.batch(fn() {
    for i = 0; i < 300; i = i + 1 {
      ch.emit(1000 + i)
      expected_large.push(1000 + i)
    }
  })
  assert_eq(retained[4], expected_large)

  // Shrink back to single-patch and then emit_batch
  ch.emit(42)
  ch.emit_batch([7])
  ch.emit_batch([8, 9, 10])
  assert_eq(retained[5], [42])
  assert_eq(retained[6], [7])
  assert_eq(retained[7], [8, 9, 10])

  // Earlier retained arrays are completely uncorrupted
  assert_eq(retained[0], [1])
  assert_eq(retained[1], [2])
  assert_eq(retained[2], [3])
  assert_eq(retained[3].length(), 10)
  assert_eq(retained[4].length(), 300)
  assert_eq(mutated_seen, retained)

  // Re-entrant emit inside on_patch must not mutate the in-flight batch
  let reent_batches : Array[Array[Int32]] = []
  let inflight_after_reent : Ref[Array[Int32]] = Ref([])
  let ch2 = root.with_scope(fn() {
    let c : @patch.PatchChannel[Int32] = @patch.PatchChannel::new(rt)
    ignore(
      c.on_patch(fn(ps) {
        reent_batches.push(ps)
        if ps == [1] {
          c.emit(2)
          // Snapshot in-flight ps after re-entrant emit to verify no aliasing mutation
          inflight_after_reent.val = ps.copy()
        }
      }),
    )
    c
  })
  ch2.emit(1)
  assert_eq(inflight_after_reent.val, [1])
  assert_eq(reent_batches, [[1], [2]])

  // Early disposal with pending patches inside batch leaks zero Arena slots
  let dropped_hits = Ref(0)
  let q = @core.QueueScheduler::new()
  let ch3 = root.with_scope(fn() { @patch.PatchChannel::new(rt) })
  let sub3 = root.with_scope(fn() {
    ch3.on_patch(scheduler=q, fn(_ps) { dropped_hits.val += 1 })
  })
  ch3.emit_batch([1, 2, 3])
  sub3.dispose()
  q.flush()
  assert_eq(dropped_hits.val, 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
