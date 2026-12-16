///|
priv struct FacadeTestScheduler {
  pending : Array[() -> Unit]
  mut epoch_val : Int32
  mut scheduled_count : Int32
}

///|
fn FacadeTestScheduler::new() -> FacadeTestScheduler {
  { pending: [], epoch_val: 0, scheduled_count: 0, }
}

///|
fn FacadeTestScheduler::flush(self : FacadeTestScheduler) -> Unit {
  while !self.pending.is_empty() {
    let batch = self.pending.copy()
    self.pending.clear()
    self.epoch_val += 1
    for i = 0; i < batch.length(); i = i + 1 {
      batch[i]()
    }
  }
}

///|
impl @delta.Scheduler for FacadeTestScheduler with fn schedule(self, task) -> Unit {
  self.scheduled_count += 1
  self.pending.push(task)
}

///|
impl @delta.Scheduler for FacadeTestScheduler with fn epoch(self) -> Int32 {
  self.epoch_val
}

///|
priv struct FacadeTestClock {
  mut now : Double
  mut next_id : Int64
  timers : Array[(Int64, Double, () -> Unit)]
  mut cancelled : Int32
}

///|
fn FacadeTestClock::new(initial_ms : Double) -> FacadeTestClock {
  { now: initial_ms, next_id: 1L, timers: [], cancelled: 0, }
}

///|
fn FacadeTestClock::fire_next(self : FacadeTestClock) -> Bool {
  if self.timers.is_empty() {
    return false
  }
  let (_, due, cb) = self.timers.remove(0)
  self.now = due
  cb()
  true
}

///|
impl @delta.Clock for FacadeTestClock with fn now_ms(self) -> Double {
  self.now
}

///|
impl @delta.Clock for FacadeTestClock with fn set_timeout(self, delay_ms, cb) -> @delta.TimerId {
  let id = self.next_id
  self.next_id += 1L
  self.timers.push((id, self.now + delay_ms, cb))
  @delta.TimerId::new(id)
}

///|
impl @delta.Clock for FacadeTestClock with fn set_interval(
  self,
  interval_ms,
  cb,
) -> @delta.TimerId {
  let id = self.next_id
  self.next_id += 1L
  self.timers.push((id, self.now + interval_ms, cb))
  @delta.TimerId::new(id)
}

///|
impl @delta.Clock for FacadeTestClock with fn cancel_timer(self, id) -> Unit {
  let raw = id.raw()
  for i = 0; i < self.timers.length(); i = i + 1 {
    if self.timers[i].0 == raw {
      ignore(self.timers.remove(i))
      self.cancelled += 1
      return
    }
  }
}

///|
test "facade: version smoke" {
  assert_eq(@delta.version(), "0.1.0")
}

///|
test "facade: core re-exports, CoreError matching, custom Scheduler, and constructors" {
  let rt : @delta.Runtime = @delta.Runtime::new()
  let scope : @delta.OwnerScope = rt.create_scope()
  let sid : @delta.ScopeId = scope.id()
  assert_true(rt.is_scope_alive(sid))
  let mut cleanup_called = false
  let custom_sched = FacadeTestScheduler::new()
  let sync_sched = @delta.SyncScheduler::new()
  let queue_sched = @delta.QueueScheduler::new()

  scope.with_scope(() => {
    let a = @delta.atom(rt, 10)
    let a_eq = @delta.atom_with_eq(rt, 1, (x, y) => x % 2 == y % 2)
    let fx = @delta.fixed_atom(42)
    let mut lazy_count = 0
    let lz = @delta.lazy_atom(() => {
      lazy_count += 1
      lazy_count * 10
    })
    assert_eq(fx.get(), 42)
    assert_eq(lz.get(), 10)
    assert_eq(lz.get(), 20)
    let sig_id : @delta.SignalId = a.id().unwrap()
    assert_true(rt.is_signal_alive(sig_id))

    let c = @delta.computed(rt, () => a.get() * 2)
    let c_eq = @delta.computed_with_eq(rt, () => a_eq.get() + 1, (x, y) => {
      x == y
    })
    assert_eq(c.get(), 20)
    assert_eq(c_eq.get(), 2)
    a_eq.set(3) // same parity -> early cutoff
    assert_eq(a_eq.peek(), 1)

    let changes : Array[(Int32, Int32)] = []
    let h_change : @delta.EffectHandle = @delta.on_change(rt, a, (prev, next) => {
      changes.push((prev, next))
    })
    let eff_id : @delta.EffectId = h_change.id()
    assert_true(rt.is_effect_alive(eff_id))

    let mut auto_runs = 0
    let _h_auto = @delta.autorun_with_options(rt, scheduler=sync_sched, (
      tc : @delta.TrackContext,
    ) => {
      tc.on_cleanup(() => cleanup_called = true)
      let _ = tc.scope_id()
      tc.pause_collect_child()
      tc.resume_collect_child()
      ignore(c.get())
      auto_runs += 1
    })
    assert_eq(auto_runs, 1)

    let custom_log : Array[Int32] = []
    let _h_custom = @delta.autorun_with_options(rt, scheduler=custom_sched, _tc => {
      custom_log.push(a.get())
    })
    assert_eq(custom_log, [10])

    let mut once_fired = 0
    let _h_once = @delta.once(rt, () => {
      if a.get() >= 20 {
        once_fired += 1
        true
      } else {
        false
      }
    })
    let mut once_opt_fired = 0
    let _h_once_opt = @delta.once_with_options(rt, scheduler=queue_sched, _tc => {
      if a.get() >= 20 {
        once_opt_fired += 1
        true
      } else {
        false
      }
    })

    let untracked_val = @delta.untrack(rt, () => a.get())
    assert_eq(untracked_val, 10)

    @delta.batch(rt, () => {
      a.set(15)
      a.set(20)
    })
    assert_eq(changes, [(10, 20)])
    assert_eq(auto_runs, 2)
    assert_true(cleanup_called)
    assert_eq(once_fired, 1)
    assert_eq(custom_log, [10])
    custom_sched.flush()
    assert_eq(custom_log, [10, 20])
    assert_true(custom_sched.scheduled_count > 0)
    assert_eq(once_opt_fired, 0)
    queue_sched.flush()
    assert_eq(once_opt_fired, 1)

    // Verify CoreError::CyclicDependency is catchable through @delta alone
    let mut cycle_caught = false
    let self_ref : Ref[@delta.Computed[Int32]?] = Ref(None)
    let trigger = @delta.atom(rt, false)
    let cyc = @delta.Computed::new(rt, () => {
      if trigger.get() {
        match self_ref.val {
          Some(comp) => {
            let v = comp.try_get() catch {
              @delta.CoreError::CyclicDependency(err_sid) => {
                cycle_caught = err_sid == comp.id()
                -1
              }
            }
            v
          }
          None => 0
        }
      } else {
        0
      }
    })
    self_ref.val = Some(cyc)
    trigger.set(true)
    assert_true(cycle_caught)
    assert_eq(cyc.peek(), -1)
  })

  scope.dispose()
  let diag : @delta.RetainedDiagnostics = rt.diagnostics()
  assert_true(diag.is_clean())
}

///|
test "facade: patch, list, map, set, time (custom Clock), relational, selection re-exports" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  let custom_clock = FacadeTestClock::new(100.0)
  let vclock = @delta.VirtualClock::new(initial_ms=500.0)

  scope.with_scope(() => {
    // Patch types & PatchableComputed
    let ch : @delta.PatchChannel[Int32] = @delta.PatchChannel::new(rt)
    let received : Array[Int32] = []
    let sub : @delta.PatchSubscription = ch.on_patch(ps => {
      for i = 0; i < ps.length(); i = i + 1 {
        received.push(ps[i])
      }
    })
    let pc : @delta.PatchableComputed[Int32, Int32] = @delta.PatchableComputed::new(
      rt,
      compute=(ctx : @delta.PatchTrackContext[Int32]) => {
        ctx.track_channel_same(ch)
        0
      },
      apply_patch=(_ctx, cur, patches) => {
        let mut next = cur
        for i = 0; i < patches.length(); i = i + 1 {
          next += patches[i]
        }
        if next > 100 {
          @delta.PatchOutcome::FallbackFullRecompute
        } else if next == cur {
          @delta.PatchOutcome::Unchanged
        } else {
          @delta.PatchOutcome::Applied(next)
        }
      },
    )
    assert_eq(pc.phase(), @delta.PatchPhase::Patch)
    ch.emit(7)
    assert_eq(pc.get(), 7)
    assert_eq(received, [7])
    sub.dispose()

    // ReorderInfo / ReorderKind / ListPatch matching
    let rinfo = @delta.ReorderInfo::from_moves(@delta.ReorderKind::Swap, [
      (0, 1),
      (1, 0),
    ])
    assert_eq(rinfo.new_index_of(0), Some(1))
    let lp : @delta.ListPatch[Int32] = @delta.ListPatch::Reorder(rinfo)
    let matched_reorder = match lp {
      @delta.ListPatch::Reorder(info) => info.kind == @delta.ReorderKind::Swap
      @delta.ListPatch::Splice(..)
      | @delta.ListPatch::SetAt(..)
      | @delta.ListPatch::ReplaceAll(..)
      | @delta.ListPatch::Clear(..) => false
    }
    assert_true(matched_reorder)

    // RxList::derived + RxListWriter
    let src_list = @delta.rx_list(rt, [1, 2])
    let empty_list : @delta.RxList[Int32] = @delta.rx_list_empty(rt)
    assert_eq(empty_list.peek_length(), 0)
    let derived_list = @delta.RxList::derived(
      rt,
      compute=(ctx, _w : @delta.RxListWriter[Int32]) => {
        ctx.track_channel_same(src_list.patch_channel())
        src_list.peek_array()
      },
      apply_patch=(_ctx, writer, patches) => {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @delta.ListPatch::Splice(start~, delete_count~, inserted~, ..) =>
              ignore(writer.splice(start, delete_count, inserted~))
            _ => return @delta.PatchApplyResult::FallbackFullRecompute
          }
        }
        @delta.PatchApplyResult::Applied
      },
    )
    src_list.push(3)
    assert_eq(derived_list.peek_array(), [1, 2, 3])

    // RxMap + MapPatch + RxMap::derived + RxMapWriter
    let m = @delta.rx_map(rt, [("a", 1)])
    let m_empty : @delta.RxMap[String, Int32] = @delta.rx_map_empty(rt)
    assert_eq(m_empty.peek_size(), 0)
    let mut saw_map_add = false
    let _msub = m.on_change(ps => {
      for i = 0; i < ps.length(); i = i + 1 {
        match ps[i] {
          @delta.MapPatch::Add(key~, value~) =>
            if key == "b" && value == 2 {
              saw_map_add = true
            }
          @delta.MapPatch::Update(..)
          | @delta.MapPatch::Delete(..)
          | @delta.MapPatch::Replace(..)
          | @delta.MapPatch::Clear(..) => ()
        }
      }
    })
    let m_derived = @delta.RxMap::derived(
      rt,
      compute=(ctx, _w : @delta.RxMapWriter[String, Int32]) => {
        ctx.track_channel_same(m.patch_channel())
        m.peek_entries()
      },
      apply_patch=(_ctx, writer, patches) => {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @delta.MapPatch::Add(key~, value~) => writer.set(key, value)
            _ => return @delta.PatchApplyResult::FallbackFullRecompute
          }
        }
        @delta.PatchApplyResult::Applied
      },
    )
    m.set("b", 2)
    assert_true(saw_map_add)
    assert_eq(m_derived.peek_get("b"), Some(2))

    // RxSet + SetPatch + RxSet::derived + RxSetWriter + set algebra
    let s1 = @delta.rx_set(rt, [1, 2])
    let s2 = @delta.rx_set(rt, [2, 3])
    let s_empty : @delta.RxSet[Int32] = @delta.rx_set_empty(rt)
    assert_eq(s_empty.peek_size(), 0)
    let mut saw_set_add = false
    let _ssub = s1.on_change(ps => {
      for i = 0; i < ps.length(); i = i + 1 {
        match ps[i] {
          @delta.SetPatch::Add(4) => saw_set_add = true
          @delta.SetPatch::Add(_)
          | @delta.SetPatch::Delete(_)
          | @delta.SetPatch::Replace(..) => ()
        }
      }
    })
    let s_derived = @delta.RxSet::derived(
      rt,
      compute=(ctx, _w : @delta.RxSetWriter[Int32]) => {
        ctx.track_channel_same(s1.patch_channel())
        s1.peek_array()
      },
      apply_patch=(_ctx, writer, patches) => {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @delta.SetPatch::Add(v) => writer.add(v)
            _ => return @delta.PatchApplyResult::FallbackFullRecompute
          }
        }
        @delta.PatchApplyResult::Applied
      },
    )
    s1.add(4)
    assert_true(saw_set_add)
    assert_true(s_derived.peek_has(4))
    let s_inter = s1.intersection(s2)
    assert_eq(s_inter.peek_array(), [2])

    // RxTime with both VirtualClock and custom Clock trait impl
    let t_virtual = @delta.rx_time(rt, vclock)
    let v_done = t_virtual.gt(600.0)
    assert_false(v_done.peek())
    vclock.advance_to(602.0)
    assert_true(v_done.peek())

    let t_custom = @delta.rx_time(rt, custom_clock)
    let c_done = t_custom.gt(150.0)
    assert_false(c_done.peek())
    assert_true(custom_clock.fire_next())
    assert_true(c_done.peek())
    let _pending_t = @delta.rx_time(rt, custom_clock).gt(999.0)
    assert_eq(custom_clock.timers.length(), 1)

    // concat_all + relational + SelectionSource variants
    let merged = @delta.concat_all(rt, [src_list, @delta.rx_list(rt, [4])])
    assert_eq(merged.peek_array(), [1, 2, 3, 4])
    let sel_single = @delta.atom(rt, Some(2))
    let sel_view = @delta.create_selection(
      merged,
      @delta.SelectionSource::Single(sel_single),
      auto_reset=true,
    )
    assert_true(sel_view.peek_at(1).unwrap().1.peek())
    let sel_multi = @delta.rx_set(rt, [1, 4])
    let multi_view = @delta.create_selection(
      merged,
      @delta.SelectionSource::Multi(sel_multi),
    )
    assert_true(multi_view.peek_at(0).unwrap().1.peek())
    assert_false(multi_view.peek_at(1).unwrap().1.peek())
    assert_true(multi_view.peek_at(3).unwrap().1.peek())
  })

  scope.dispose()
  assert_eq(custom_clock.timers.length(), 0)
  assert_eq(custom_clock.cancelled, 1)
  assert_eq(vclock.pending_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "facade: rx_list_computed single-eval, batch, dynamic branch, QueueScheduler, and disposal" {
  let rt = @delta.Runtime::new()
  let outer = rt.create_scope()
  let flag = outer.with_scope(() => @delta.atom(rt, true))
  let a = outer.with_scope(() => @delta.atom(rt, 1))
  let b = outer.with_scope(() => @delta.atom(rt, 100))

  // 1) Sync mode: single eval, batch coalesce, dynamic branch pruning, downstream filter/map
  let mut calls = 0
  let derived = outer.with_scope(() => {
    @delta.rx_list_computed(rt, () => {
      calls += 1
      if flag.get() {
        let v = a.get()
        [v, v + 1, v + 2]
      } else {
        let v = b.get()
        [v, v + 10]
      }
    })
  })
  let pipe_scope = outer.with_scope(() => rt.create_scope())
  let evens_x10 = pipe_scope.with_scope(() => {
    @delta.chain(derived).filter(x => x % 2 == 0).map(x => x * 10).list()
  })
  assert_eq(calls, 1)
  assert_eq(derived.peek_array(), [1, 2, 3])
  assert_eq(evens_x10.peek_array(), [20])

  // Single Atom::set must invoke getter ONCE (1 -> 2), never twice!
  a.set(2)
  assert_eq(calls, 2)
  assert_eq(derived.peek_array(), [2, 3, 4])
  assert_eq(evens_x10.peek_array(), [20, 40])

  // Batch multiple writes coalesce into 1 recomputation (2 -> 3)
  @delta.batch(rt, () => {
    a.set(5)
    a.set(6)
  })
  assert_eq(calls, 3)
  assert_eq(derived.peek_array(), [6, 7, 8])
  assert_eq(evens_x10.peek_array(), [60, 80])

  // Dynamic branch switch prunes `a`: writing `a` triggers 0 recomputations
  flag.set(false)
  assert_eq(calls, 4)
  assert_eq(derived.peek_array(), [100, 110])
  assert_eq(evens_x10.peek_array(), [1000, 1100])
  a.set(999)
  assert_eq(calls, 4)
  b.set(200)
  assert_eq(calls, 5)
  assert_eq(derived.peek_array(), [200, 210])

  // Independent dispose inside still-live outer scope must release backing Computed
  pipe_scope.dispose()
  derived.dispose()
  let mid_diag = rt.diagnostics()
  assert_eq(mid_diag.active_computeds, 0)
  assert_eq(mid_diag.active_effects, 0)
  assert_eq(mid_diag.active_edges, 0)
  assert_eq(mid_diag.active_custom_signals, 0)
  assert_eq(mid_diag.active_scopes, 1)
  assert_eq(mid_diag.active_atoms, 3)
  // Further mutations after dispose must NOT invoke getter
  b.set(300)
  assert_eq(calls, 5)

  // 2) QueueScheduler mode: deferred until flush(), single recomputation on flush()
  let sched = @delta.QueueScheduler::new()
  let mut q_calls = 0
  let q_list = outer.with_scope(() => {
    @delta.rx_list_computed(rt, scheduler=sched, () => {
      q_calls += 1
      [b.get(), b.get() + 1]
    })
  })
  assert_eq(q_calls, 1)
  assert_eq(q_list.peek_array(), [300, 301])
  b.set(400)
  assert_eq(q_calls, 1)
  assert_eq(q_list.peek_array(), [300, 301])
  sched.flush()
  assert_eq(q_calls, 2)
  assert_eq(q_list.peek_array(), [400, 401])
  q_list.force_recompute()
  sched.flush()
  assert_eq(q_list.peek_array(), [400, 401])

  // Outer scope dispose cleans everything cleanly
  outer.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 3) Detached rx_list_computed (no active outer scope): list.dispose() cleans everything
  let det_a = @delta.atom(rt, 7)
  let det_list = @delta.rx_list_computed(rt, () => {
    [det_a.get(), det_a.get() + 1]
  })
  assert_eq(det_list.peek_array(), [7, 8])
  det_a.set(9)
  assert_eq(det_list.peek_array(), [9, 10])
  det_list.dispose()
  det_a.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "facade: dual-track piping (|>) and full ListChain[T] method surface" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  scope.with_scope(() => {
    let base = @delta.rx_list(rt, [5, 1, 4, 2, 3])
    let extra = @delta.rx_list(rt, [6])

    // 1) Native |> pipe composition
    let piped = base
      |> @delta.filter(x => x >= 2)
      |> @delta.to_sorted((x, y) => x - y)
      |> @delta.slice(start=1, end=4)
      |> @delta.map(x => x * 10)
    assert_eq(piped.peek_array(), [30, 40, 50])

    // 2) ListChain transforming methods + readers
    let mut item_cleanups = 0
    let mut patches_seen = 0
    let chained = @delta.chain(base)
      .concat([extra])
      .filter(x => x >= 2)
      .to_sorted((x, y) => x - y)
      .slice(start=0, end=4)
      .map_with_index(
        on_cleanup=_ => item_cleanups += 1,
        before_patch=_ => patches_seen += 1,
        (v, idx, ctx : @delta.MapContext) => {
          let _ = ctx.scope()
          ctx.on_cleanup(() => ())
          v * 100 + idx.get()
        },
      )
    assert_eq(chained.peek_array(), [200, 301, 402, 503])
    assert_eq(chained.to_array(), [200, 301, 402, 503])
    assert_eq(chained.length().peek(), 4)
    assert_eq(chained.at(1), Some(301))
    assert_eq(chained.list().peek_length(), 4)

    // 3) ListChain reducers / search / predicates
    let sum = @delta.chain(base).reduce_to_atom(0, (acc, v, _i) => acc + v)
    let sum_eq = @delta.chain(base).reduce_to_atom_with_eq(
      0,
      eq=(x, y) => x == y,
      (acc, v, _i) => acc + v,
    )
    let found = @delta.chain(base).find(x => x > 3)
    let found_eq = @delta.chain(base).find_with_eq(eq=(x, y) => x == y, x => {
      x > 3
    })
    let found_idx = @delta.chain(base).find_index(x => x == 4)
    let all_pos = @delta.chain(base).every(x => x > 0)
    let any_big = @delta.chain(base).some(x => x >= 5)
    assert_eq(sum.peek(), 15)
    assert_eq(sum_eq.peek(), 15)
    assert_eq(found.peek(), Some(5))
    assert_eq(found_eq.peek(), Some(5))
    assert_eq(found_idx.peek(), 2)
    assert_true(all_pos.peek())
    assert_true(any_big.peek())

    // 4) ListChain relational terminals: group_by, index_by, index_by_with_eq, to_map, to_map_with_eq, to_set
    let grouped = @delta.chain(base).group_by(x => x % 2)
    assert_eq(grouped.peek_get(0).unwrap().peek_array(), [4, 2])
    assert_eq(grouped.peek_get(1).unwrap().peek_array(), [5, 1, 3])
    let indexed = @delta.chain(base).index_by(x => x * 10)
    let indexed_eq = @delta.chain(base).index_by_with_eq(eq=(x, y) => x == y, x => {
      x * 10
    })
    assert_eq(indexed.peek_get(40), Some(4))
    assert_eq(indexed_eq.peek_get(50), Some(5))
    let as_map = @delta.chain(base).map(x => (x, x * x)).to_map()
    let as_map_eq = @delta.chain(base)
      .map(x => (x, x * x))
      .to_map_with_eq(eq=(a, b) => a == b)
    assert_eq(as_map.peek_get(3), Some(9))
    assert_eq(as_map_eq.peek_get(4), Some(16))
    let as_set = @delta.chain(base).to_set()
    assert_eq(as_set.peek_size(), 5)

    // 5) ListChain selection terminals (all 7 variants)
    let s_atom : @delta.Atom[Int32?] = @delta.atom(rt, Some(4))
    let s_set : @delta.RxSet[Int32] = @delta.rx_set(rt, [1, 5])
    let i_atom : @delta.Atom[Int32?] = @delta.atom(rt, Some(0))
    let i_set : @delta.RxSet[Int32] = @delta.rx_set(rt, [1, 3])

    let sel1 = @delta.chain(base).create_selection(
      @delta.SelectionSource::Single(s_atom),
      auto_reset=true,
    )
    let sel2 = @delta.chain(base).create_single_selection(
      s_atom,
      auto_reset=true,
    )
    let sel3 = @delta.chain(base).create_multi_selection(s_set)
    let sel4 = @delta.chain(base).create_selections([
      (@delta.SelectionSource::Single(s_atom), false),
      (@delta.SelectionSource::Multi(s_set), false),
    ])
    let sel5 = @delta.chain(base).create_index_key_selection(
      @delta.SelectionSource::Single(i_atom),
      auto_reset=true,
    )
    let sel6 = @delta.chain(base).create_single_index_key_selection(i_atom)
    let sel7 = @delta.chain(base).create_multi_index_key_selection(i_set)

    assert_true(sel1.peek_at(2).unwrap().1.peek())
    assert_true(sel2.peek_at(2).unwrap().1.peek())
    assert_true(sel3.peek_at(0).unwrap().1.peek())
    assert_true(sel4.peek_at(2).unwrap().1[0].peek())
    assert_true(sel4.peek_at(0).unwrap().1[1].peek())
    assert_true(sel5.peek_at(0).unwrap().1.peek())
    assert_true(sel6.peek_at(0).unwrap().1.peek())
    assert_true(sel7.peek_at(1).unwrap().1.peek())
    assert_true(sel7.peek_at(3).unwrap().1.peek())

    // Trigger mutation removing `4` (inside slice(0, 4)) to exercise before_patch & on_cleanup
    ignore(base.splice(2, 1))
    assert_true(patches_seen >= 1)
    assert_true(item_cleanups >= 1)
  })

  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "facade: ListChain N=100 incremental complexity O(|Delta|) and O(1) selection" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  scope.with_scope(() => {
    let initial : Array[Int32] = Array(capacity=100)
    for i = 0; i < 100; i = i + 1 {
      initial.push(i)
    }
    let src = @delta.rx_list(rt, initial)
    let mut filter_calls = 0
    let mut map_calls = 0
    let mut map_idx_calls = 0
    let mut map_cleanups = 0

    let view = @delta.chain(src)
      .filter(x => {
        filter_calls += 1
        x % 2 == 0
      })
      .map(on_cleanup=_ => map_cleanups += 1, x => {
        map_calls += 1
        x * 10
      })
      .map_with_index((v, idx, _ctx) => {
        map_idx_calls += 1
        v + idx.peek()
      })
      .list()

    assert_eq(view.peek_length(), 50)
    assert_eq(filter_calls, 100)
    assert_eq(map_calls, 50)
    assert_eq(map_idx_calls, 50)

    // 1) Push 1 even item -> strictly O(1) callback executions
    filter_calls = 0
    map_calls = 0
    map_idx_calls = 0
    src.push(100)
    assert_eq(view.peek_length(), 51)
    assert_eq(filter_calls, 1)
    assert_eq(map_calls, 1)
    assert_eq(map_idx_calls, 1)

    // 2) Push 1 odd item (filtered out) -> filter runs once, downstream map runs 0 times
    filter_calls = 0
    map_calls = 0
    map_idx_calls = 0
    src.push(101)
    assert_eq(view.peek_length(), 51)
    assert_eq(filter_calls, 1)
    assert_eq(map_calls, 0)
    assert_eq(map_idx_calls, 0)

    // 3) Single in-place set (even -> even) -> O(1)
    filter_calls = 0
    map_calls = 0
    map_idx_calls = 0
    map_cleanups = 0
    src.set(0, 200)
    assert_eq(filter_calls, 1)
    assert_eq(map_calls, 1)
    assert_eq(map_idx_calls, 1)
    assert_eq(map_cleanups, 1)

    // 4) Delete 1 even item via splice -> 0 filter/map recomputations, 1 cleanup
    filter_calls = 0
    map_calls = 0
    map_idx_calls = 0
    map_cleanups = 0
    ignore(src.splice(2, 1))
    assert_eq(view.peek_length(), 50)
    assert_eq(filter_calls, 0)
    assert_eq(map_calls, 0)
    assert_eq(map_idx_calls, 0)
    assert_eq(map_cleanups, 1)

    // 5) Reposition block -> 0 filter/map/map_with_index recomputations
    filter_calls = 0
    map_calls = 0
    map_idx_calls = 0
    src.reposition(0, 10, limit=2)
    assert_eq(filter_calls, 0)
    assert_eq(map_calls, 0)
    assert_eq(map_idx_calls, 0)

    // 6) O(1) single selection over N=100 items: switching selection triggers only 2 items
    let selected : @delta.Atom[Int32?] = @delta.atom(rt, Some(10))
    let sel_list = @delta.chain(src).create_single_selection(selected)
    let eval_counts : Array[Int32] = Array::make(sel_list.peek_length(), 0)
    let _observers : Array[@delta.Computed[Bool]] = []
    for i = 0; i < sel_list.peek_length(); i = i + 1 {
      let (_, ind) = sel_list.peek_at(i).unwrap()
      let idx = i
      let obs = @delta.computed(rt, () => {
        eval_counts[idx] = eval_counts[idx] + 1
        ind.get()
      })
      _observers.push(obs)
    }
    // Reset after initial setup
    for i = 0; i < eval_counts.length(); i = i + 1 {
      eval_counts[i] = 0
    }
    selected.set(Some(77))
    let mut triggered = 0
    for i = 0; i < eval_counts.length(); i = i + 1 {
      if eval_counts[i] > 0 {
        triggered += 1
        assert_eq(eval_counts[i], 1)
      }
    }
    assert_eq(triggered, 2)
  })

  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "issue4: end-to-end reorder pipeline across map_with_index, filter, slice, concat, to_sorted, find_index, group_by, index_by, to_map, selection" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let init : Array[Int32] = Array(capacity=40)
    for i = 0; i < 40; i = i + 1 {
      init.push(i)
    }
    let src = @delta.rx_list(rt, init)
    let prefix = @delta.rx_list(rt, [-2, -1])
    let mapped = @delta.map_with_index(src, fn(x, idx, _ctx) {
      x * 100 + idx.get()
    })
    let filtered = @delta.filter(src, fn(x) { x % 2 == 0 })
    let sliced = @delta.slice(src, start=5, end=25)
    let concated = @delta.concat(prefix, [src])
    let sorted_view = @delta.to_sorted(src, fn(a, b) { a - b })
    let found_idx = @delta.find_index(src, fn(x) { x == 17 })
    let grouped = @delta.group_by(src, fn(x) { x % 4 })
    let indexed = @delta.index_by(src, fn(x) { x })
    let kv_src = @delta.map(src, skip_item_effect=true, fn(x) { (x, x * 2) })
    let mapped_kv = @delta.to_map(kv_src)
    let sel_val : @delta.Atom[Int32?] = @delta.atom(rt, Some(17))
    let sel_view = @delta.create_single_selection(src, sel_val, auto_reset=true)
    let sel_idx : @delta.Atom[Int32?] = @delta.atom(rt, Some(3))
    let idx_sel_view = @delta.create_single_index_key_selection(
      src,
      sel_idx,
      auto_reset=true,
    )

    let verify_all = () => {
      let arr = src.peek_array()
      assert_eq(arr.length(), 40)
      // mapped_with_index
      let m_arr = mapped.peek_array()
      for i = 0; i < 40; i = i + 1 {
        assert_eq(m_arr[i], arr[i] * 100 + i)
      }
      // filter
      let exp_f : Array[Int32] = []
      for i = 0; i < 40; i = i + 1 {
        if arr[i] % 2 == 0 {
          exp_f.push(arr[i])
        }
      }
      assert_eq(filtered.peek_array(), exp_f)
      // slice [5, 25)
      let exp_sl : Array[Int32] = []
      for i = 5; i < 25; i = i + 1 {
        exp_sl.push(arr[i])
      }
      assert_eq(sliced.peek_array(), exp_sl)
      // concat
      let c_arr = concated.peek_array()
      assert_eq(c_arr.length(), 42)
      assert_eq(c_arr[0], -2)
      assert_eq(c_arr[1], -1)
      for i = 0; i < 40; i = i + 1 {
        assert_eq(c_arr[i + 2], arr[i])
      }
      // to_sorted
      let s_arr = sorted_view.peek_array()
      for i = 0; i < 40; i = i + 1 {
        assert_eq(s_arr[i], i)
      }
      // find_index(17)
      let mut exp_17 : Int32 = -1
      for i = 0; i < 40; i = i + 1 {
        if arr[i] == 17 {
          exp_17 = i
          break
        }
      }
      assert_eq(found_idx.peek(), exp_17)
      // group_by bucket ordering matches source order
      for r = 0; r < 4; r = r + 1 {
        let exp_b : Array[Int32] = []
        for i = 0; i < 40; i = i + 1 {
          if arr[i] % 4 == r {
            exp_b.push(arr[i])
          }
        }
        assert_eq(grouped.peek_get(r).unwrap().peek_array(), exp_b)
      }
      // index_by & to_map
      assert_eq(indexed.peek_size(), 40)
      assert_eq(mapped_kv.peek_size(), 40)
      assert_eq(indexed.peek_get(17), Some(17))
      assert_eq(mapped_kv.peek_get(17), Some(34))
      // value selection & index-key selection
      for i = 0; i < 40; i = i + 1 {
        let (v, f) = sel_view.peek_at(i).unwrap()
        assert_eq(v, arr[i])
        assert_eq(f.peek(), v == 17)
        let (iv, iflag) = idx_sel_view.peek_at(i).unwrap()
        assert_eq(iv, arr[i])
        assert_eq(iflag.peek(), i == 3)
      }
    }

    verify_all()
    // 1. Reposition single: head->tail, tail->head, in-window, crossing window
    src.reposition(0, 39)
    verify_all()
    src.reposition(39, 0)
    verify_all()
    src.reposition(8, 18)
    verify_all()
    src.reposition(18, 8)
    verify_all()
    // 2. Reposition block: limit < dist, limit > dist, dist == 1
    src.reposition(2, 20, limit=5)
    verify_all()
    src.reposition(20, 2, limit=5)
    verify_all()
    src.reposition(10, 13, limit=7)
    verify_all()
    src.reposition(13, 10, limit=7)
    verify_all()
    src.reposition(6, 7, limit=6)
    verify_all()
    src.reposition(7, 6, limit=6)
    verify_all()
    // 3. Swap single & block (in-window & crossing window)
    src.swap(1, 38)
    verify_all()
    src.swap(38, 1)
    verify_all()
    src.swap(6, 15, limit=4)
    verify_all()
    src.swap(15, 6, limit=4)
    verify_all()
    // 4. sort_self: descending (strict), ascending (strict), pseudo-random
    src.sort_self(fn(a, b) { b - a })
    verify_all()
    src.sort_self(fn(a, b) { a - b })
    verify_all()
    src.sort_self(fn(a, b) { (a ^ 21) - (b ^ 21) })
    verify_all()
    // 5. Explicit reorder (4-cycle)
    src.reorder([(0, 10), (10, 20), (20, 30), (30, 0)])
    verify_all()
    // 6. Prefix reorder (offset == 0 in concat!)
    prefix.swap(0, 1)
    assert_eq(concated.peek_at(0), Some(-1))
    assert_eq(concated.peek_at(1), Some(-2))
    prefix.sort_self(fn(a, b) { a - b })
    assert_eq(concated.peek_at(0), Some(-2))
    assert_eq(concated.peek_at(1), Some(-1))
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "facade parity: issues #4-#9 public APIs exported through root @delta" {
  let rt = @delta.Runtime::new()
  let root = rt.create_scope()
  root.with_scope(() => {
    // Issue #5: RxList::peek_for_each / peek_for_eachi
    let list = @delta.rx_list(rt, [10, 20, 30])
    let vals : Array[Int32] = []
    let pairs : Array[(Int32, Int32)] = []
    list.peek_for_each(fn(v) { vals.push(v) })
    list.peek_for_eachi(fn(i, v) { pairs.push((i, v)) })
    assert_eq(vals, [10, 20, 30])
    assert_eq(pairs, [(0, 10), (1, 20), (2, 30)])

    // Issue #4: ReorderInfo canonical constructors and lazy methods via @delta
    let swap_info = @delta.ReorderInfo::from_swap(0, 2, 1)
    assert_true(swap_info.is_canonical_swap())
    assert_eq(swap_info.new_index_of(0), Some(2))
    assert_eq(swap_info.moves(), [(0, 2), (2, 0)])
    let rep_info = @delta.ReorderInfo::from_reposition(0, 2, 1)
    assert_true(rep_info.is_canonical_reposition())
    let arr = [10, 20, 30]
    rep_info.apply_to_array(arr)
    assert_eq(arr, [20, 30, 10])
    let dests : Array[Int32] = []
    rep_info.for_each_moved_dest(fn(d) { dests.push(d) })
    assert_eq(dests, [0, 1, 2])
    let perm_info = @delta.ReorderInfo::from_permutation(Sort, [2, 0, 1])
    assert_true(perm_info.is_permutation())
    assert_eq(perm_info.permutation_length(), 3)

    // Issue #7: Runtime::create_manual_effect_for_signal & enter_lazy_scope/exit_lazy_scope
    let a = @delta.atom(rt, 1)
    let hits = Ref(0)
    let eff = rt.create_manual_effect_for_signal(a.id().unwrap(), fn() {
      hits.val += 1
    })
    a.set(2)
    assert_eq(hits.val, 1)
    rt.dispose_effect(eff)

    rt.enter_lazy_scope()
    ignore(a.get())
    assert_true(rt.exit_lazy_scope() is None)

    // Issue #9: Runtime::enter_without_owner / exit_without_owner
    rt.enter_without_owner()
    let detached = @delta.atom(rt, 99)
    rt.exit_without_owner()
    assert_true(detached.is_alive())
    detached.dispose()
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
priv struct FacadeWidget {
  mut clicks : Int32
  on_change : @delta.ScopedCallback[Int32, Int32]
  on_click : @delta.ScopedAction
}

///|
test "facade: ScopedCell, ScopedCallback, and ScopedAction re-exports and cycle breaking" {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()

  // Explicit owner + ambient scope construction for all three primitives
  let explicit_cell : @delta.ScopedCell[Int32] = @delta.ScopedCell::new(
    rt,
    10,
    owner=scope,
  )
  let empty_cell : @delta.ScopedCell[String] = @delta.ScopedCell::empty(
    rt,
    owner=scope,
  )
  assert_true(explicit_cell.is_alive())
  assert_eq(explicit_cell.get(), Some(10))
  assert_true(explicit_cell.set(20))
  assert_eq(explicit_cell.get(), Some(20))
  explicit_cell.clear()
  assert_true(explicit_cell.is_alive())
  assert_eq(explicit_cell.get(), None)
  assert_true(empty_cell.set("ready"))
  assert_eq(empty_cell.get(), Some("ready"))

  // Cyclic widget <-> callback/action bound via ambient scope
  let (widget, self_cell) = scope.with_scope(() => {
    let w : FacadeWidget = {
      clicks: 0,
      on_change: @delta.ScopedCallback::empty(rt),
      on_click: @delta.ScopedAction::empty(rt),
    }
    let cell = @delta.ScopedCell::new(rt, w)
    assert_true(
      w.on_change.set(fn(delta : Int32) {
        match cell.get() {
          Some(cur) => {
            cur.clicks += delta
            cur.clicks
          }
          None => -1
        }
      }),
    )
    assert_true(
      w.on_click.set(fn() {
        match cell.get() {
          Some(cur) => cur.clicks += 1
          None => ()
        }
      }),
    )
    (w, cell)
  })

  // Direct new() variants on ScopedCallback and ScopedAction through @delta
  let direct_cb = @delta.ScopedCallback::new(
    rt,
    fn(x : Int32) { x * 3 },
    owner=scope,
  )
  let mut action_ran = 0
  let direct_act = @delta.ScopedAction::new(
    rt,
    fn() { action_ran += 1 },
    owner=scope,
  )
  assert_eq(direct_cb.call(4), Some(12))
  assert_true(direct_act.run())
  assert_eq(action_ran, 1)
  direct_cb.clear()
  direct_act.clear()
  assert_eq(direct_cb.call(4), None)
  assert_false(direct_act.run())

  assert_eq(widget.on_change.call(5), Some(5))
  assert_true(widget.on_click.run())
  assert_eq(widget.clicks, 6)

  // Disposing scope breaks widget <-> callback cycle and clears all primitives
  scope.dispose()
  assert_false(self_cell.is_alive())
  assert_true(self_cell.get() is None)
  assert_false(widget.on_change.is_alive())
  assert_eq(widget.on_change.call(1), None)
  assert_false(widget.on_click.is_alive())
  assert_false(widget.on_click.run())
  assert_false(widget.on_change.set(fn(x) { x }))
  assert_false(widget.on_click.set(fn() { () }))
  assert_false(@delta.ScopedCell::new(rt, 1, owner=scope).is_alive())
  assert_true(rt.diagnostics().is_clean())
}
