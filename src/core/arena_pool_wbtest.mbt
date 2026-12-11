///|
/// Handles of one test "row": a scope owning an atom, a computed reading the
/// atom and a shared atom, and an autorun reading the computed.
priv struct PoolRow {
  scope : OwnerScope
  atom : Atom[Int32]
  comp : Computed[Int32]
  eff : EffectHandle
}

///|
fn make_pool_rows(
  rt : Runtime,
  parent : OwnerScope,
  shared : Atom[Int32],
  count : Int32,
  runs : Ref[Int32],
) -> Array[PoolRow] {
  let rows : Array[PoolRow] = []
  parent.with_scope(fn() {
    for i = 0; i < count; i = i + 1 {
      let scope = rt.create_scope()
      let row = scope.with_scope(fn() {
        let atom = Atom::new(rt, i)
        let comp = Computed::new(rt, fn() { atom.get() + shared.get() })
        let eff = autorun(rt, fn() {
          ignore(comp.get())
          runs.val += 1
        })
        { scope, atom, comp, eff, }
      })
      rows.push(row)
    }
  })
  rows
}

///|
/// Asserts every handle of `row` is rejected by every public entry point, and
/// that using it neither revives nor disturbs whatever now occupies its index.
fn assert_pool_row_stale(rt : Runtime, row : PoolRow) -> Unit raise {
  let atom_id = row.atom.id().unwrap()
  let comp_id = row.comp.id()
  let eff_id = row.eff.id()
  let scope_id = row.scope.id()
  assert_false(rt.is_signal_alive(atom_id))
  assert_false(rt.is_signal_alive(comp_id))
  assert_false(rt.is_effect_alive(eff_id))
  assert_false(rt.is_scope_alive(scope_id))
  assert_false(row.atom.is_alive())
  assert_false(row.comp.is_alive())
  assert_false(row.eff.is_alive())
  assert_false(row.scope.is_alive())
  assert_false(rt.has_subscribers(atom_id))
  assert_true(rt.is_scope_empty(scope_id))
  // Writes, reads, notifications and disposals through stale handles are
  // no-ops.
  row.atom.set(-1)
  row.atom.update(fn(v) { v - 1 })
  ignore(row.comp.get())
  ignore(row.comp.try_get())
  rt.notify_signal(atom_id)
  rt.notify_signal(comp_id)
  rt.manual_track(eff_id, atom_id)
  rt.clear_effect_deps(eff_id)
  row.scope.on_cleanup(fn() { abort("stale scope cleanup must never run") })
  row.atom.dispose()
  row.comp.dispose()
  row.eff.dispose()
  row.scope.dispose()
  assert_false(rt.is_signal_alive(atom_id))
  assert_false(rt.is_effect_alive(eff_id))
  assert_false(rt.is_scope_alive(scope_id))
}

///|
test "wb: disposing a large subtree trims each pool to its bound and truncates the Arena" {
  let rt = Runtime::new()
  let shell = rt.create_scope()
  let shared = shell.with_scope(fn() { Atom::new(rt, 0) })
  let list_scope = shell.with_scope(fn() { rt.create_scope() })
  let runs = Ref(0)
  let base_scopes = rt.scopes.length()
  let base_signals = rt.signals.length()
  let base_effects = rt.effects.length()
  let rows = make_pool_rows(rt, list_scope, shared, 5000, runs)
  assert_eq(runs.val, 5000)
  assert_true(rt.signals.length() >= base_signals + 10000)
  assert_true(rt.effects.length() >= base_effects + 5000)
  assert_true(rt.scopes.length() >= base_scopes + 5000)
  // Every row read `shared`, so its subscriber buffer spilled far past the
  // keep threshold.
  let shared_idx = shared.id().unwrap().index
  assert_true(rt.signals[shared_idx].sub_buf.unwrap().capacity() > 5000)
  list_scope.dispose()
  assert_diagnostics_consistent(rt)
  // Each pool is cut back to POOL_MIN_SLOTS (all rows are gone, so the live
  // counts are tiny) and every other freed index is truncated off the Arena.
  assert_eq(rt.free_signals.length(), POOL_MIN_SLOTS)
  assert_eq(rt.free_effects.length(), POOL_MIN_SLOTS)
  assert_eq(rt.free_scopes.length(), POOL_MIN_SLOTS)
  assert_eq(rt.released_signals.length(), 0)
  assert_eq(rt.released_effects.length(), 0)
  assert_eq(rt.released_scopes.length(), 0)
  assert_eq(rt.signals.length(), rt.live_signal_count() + POOL_MIN_SLOTS)
  assert_eq(rt.effects.length(), rt.active_effects + POOL_MIN_SLOTS)
  assert_eq(rt.scopes.length(), rt.active_scopes + POOL_MIN_SLOTS)
  // Arena storage shrank with it.
  assert_true(rt.signals.capacity() <= 4 * rt.signals.length())
  assert_true(rt.effects.capacity() <= 4 * rt.effects.length())
  assert_true(rt.scopes.capacity() <= 4 * rt.scopes.length())
  // The surviving shared atom dropped its spilled subscriber buffers once the
  // fan-out collapsed.
  assert_eq(rt.signals[shared_idx].sub_len, 0)
  assert_true(rt.signals[shared_idx].sub_buf is None)
  // The live shell scope keeps no stale handles of the disposed list scope.
  assert_true(rt.scopes[shell.id().index].children.unwrap().length() == 0)
  for i = 0; i < rows.length(); i = i + 1 {
    assert_pool_row_stale(rt, rows[i])
  }
  // Survivors still work.
  shared.set(1)
  assert_diagnostics_consistent(rt)
  shell.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: stale handles stay rejected across release, truncation and reuse of their indices" {
  let rt = Runtime::new()
  let shell = rt.create_scope()
  let shared = shell.with_scope(fn() { Atom::new(rt, 0) })
  let runs = Ref(0)
  let scope_a = shell.with_scope(fn() { rt.create_scope() })
  let rows_a = make_pool_rows(rt, scope_a, shared, 4000, runs)
  let scope_b = shell.with_scope(fn() { rt.create_scope() })
  let rows_b = make_pool_rows(rt, scope_b, shared, 1000, runs)
  let peak_signals = rt.signals.length()

  // Phase 1: release A while B (at higher indices) stays live, so A's
  // surplus indices are released in the interior of the Arena.
  scope_a.dispose()
  assert_diagnostics_consistent(rt)
  assert_eq(rt.signals.length(), peak_signals)
  assert_true(rt.released_signals.length() > 0)
  assert_true(rt.released_effects.length() > 0)
  assert_true(rt.released_scopes.length() > 0)
  for i = 0; i < rows_a.length(); i = i + 1 {
    assert_pool_row_stale(rt, rows_a[i])
  }
  let mut released_rows = 0
  for i = 0; i < rows_a.length(); i = i + 1 {
    let idx = rows_a[i].atom.id().unwrap().index
    if physical_equal(rt.signals[idx], rt.signal_tombstone) {
      released_rows += 1
    }
  }
  assert_true(released_rows > 0)
  // B is unaffected.
  let runs_before = runs.val
  rows_b[0].atom.set(42)
  assert_eq(runs.val, runs_before + 1)

  // Phase 2: release B as well; its indices are truncated off the Arena.
  scope_b.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.signals.length() < peak_signals / 2)
  let mut truncated_rows = 0
  for i = 0; i < rows_b.length(); i = i + 1 {
    if rows_b[i].atom.id().unwrap().index >= rt.signals.length() {
      truncated_rows += 1
    }
    assert_pool_row_stale(rt, rows_b[i])
  }
  assert_true(truncated_rows > 0)

  // Phase 3: allocate enough to reuse every pooled, released and truncated
  // index again. Old handles must keep failing the generation check and must
  // not reach the new occupants.
  let scope_c = shell.with_scope(fn() { rt.create_scope() })
  let rows_c = make_pool_rows(rt, scope_c, shared, 6000, runs)
  assert_diagnostics_consistent(rt)
  assert_true(rt.signals.length() >= peak_signals)
  let runs_c = runs.val
  for i = 0; i < rows_a.length(); i = i + 1 {
    assert_pool_row_stale(rt, rows_a[i])
  }
  for i = 0; i < rows_b.length(); i = i + 1 {
    assert_pool_row_stale(rt, rows_b[i])
  }
  assert_eq(runs.val, runs_c)
  for i = 0; i < rows_c.length(); i = i + 1 {
    assert_true(rows_c[i].atom.is_alive())
    assert_true(rows_c[i].eff.is_alive())
    assert_true(rows_c[i].scope.is_alive())
  }
  rows_c[5999].atom.set(7)
  assert_eq(runs.val, runs_c + 1)
  assert_eq(rows_c[5999].comp.get(), 7)
  shell.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: pooling is kept for churn within the bound" {
  let rt = Runtime::new()
  let shell = rt.create_scope()
  let shared = shell.with_scope(fn() { Atom::new(rt, 0) })
  let runs = Ref(0)
  // Small create/dispose cycles stay entirely inside the pool.
  for round = 0; round < 5; round = round + 1 {
    let sc = shell.with_scope(fn() { rt.create_scope() })
    ignore(make_pool_rows(rt, sc, shared, 50, runs))
    sc.dispose()
  }
  let small_signals = rt.signals.length()
  let small_effects = rt.effects.length()
  for round = 0; round < 5; round = round + 1 {
    let sc = shell.with_scope(fn() { rt.create_scope() })
    ignore(make_pool_rows(rt, sc, shared, 50, runs))
    sc.dispose()
    assert_eq(rt.signals.length(), small_signals)
    assert_eq(rt.effects.length(), small_effects)
    assert_eq(rt.released_signals.length(), 0)
  }
  // Replacing a large live list 1:1 keeps one generation of slots pooled:
  // free == live does not cross the hysteresis bound (`free > live`), so
  // nothing is released and steady-state swaps allocate zero new slot objects.
  let mut cur = shell.with_scope(fn() { rt.create_scope() })
  ignore(make_pool_rows(rt, cur, shared, 3000, runs))
  let mut steady_signals = -1
  for round = 0; round < 4; round = round + 1 {
    let next = shell.with_scope(fn() { rt.create_scope() })
    ignore(make_pool_rows(rt, next, shared, 3000, runs))
    cur.dispose()
    cur = next
    assert_eq(rt.released_signals.length(), 0)
    assert_eq(rt.released_effects.length(), 0)
    assert_eq(rt.released_scopes.length(), 0)
    if round > 0 {
      assert_eq(rt.signals.length(), steady_signals)
    }
    steady_signals = rt.signals.length()
  }
  assert_diagnostics_consistent(rt)
  shell.dispose()
  assert_diagnostics_consistent(rt)
}

///|
test "wb: trimming waits for a quiescent point" {
  let rt = Runtime::new()
  let shell = rt.create_scope()
  let shared = shell.with_scope(fn() { Atom::new(rt, 0) })
  let runs = Ref(0)
  // Inside a batch: nothing is released until the outermost batch exits.
  let sc = shell.with_scope(fn() { rt.create_scope() })
  ignore(make_pool_rows(rt, sc, shared, 3000, runs))
  rt.batch(fn() raise {
    sc.dispose()
    assert_true(rt.trim_pending_mask != 0)
    assert_true(rt.free_signals.length() >= 6000)
    assert_eq(rt.released_signals.length(), 0)
  })
  assert_false(rt.trim_pending_mask != 0)
  assert_eq(rt.free_signals.length(), POOL_MIN_SLOTS)
  assert_diagnostics_consistent(rt)
  // Inside an effect run (a tracking frame): deferred until the effect's
  // flush completes.
  let sc2 = shell.with_scope(fn() { rt.create_scope() })
  ignore(make_pool_rows(rt, sc2, shared, 3000, runs))
  let trigger = shell.with_scope(fn() { Atom::new(rt, false) })
  let seen_pending = Ref(false)
  shell.with_scope(fn() {
    ignore(
      autorun(rt, fn() {
        if trigger.get() {
          sc2.dispose()
          seen_pending.val = rt.trim_pending_mask != 0 &&
            rt.released_signals.length() == 0 &&
            rt.free_signals.length() >= 6000
        }
      }),
    )
  })
  trigger.set(true)
  assert_true(seen_pending.val)
  assert_false(rt.trim_pending_mask != 0)
  assert_eq(rt.free_signals.length(), POOL_MIN_SLOTS)
  assert_diagnostics_consistent(rt)
  shell.dispose()
  assert_diagnostics_consistent(rt)
}

///|
test "wb: freed slots drop or scrub their adjacency and ownership buffers" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let (hub, small_hub, wide_comp, wide_eff, wide_scope, small_scope) = root.with_scope(fn() {
      let hub = Atom::new(rt, 0)
      let small_hub = Atom::new(rt, 0)
      let leaves : Array[Atom[Int32]] = []
      for i = 0; i < 40; i = i + 1 {
        leaves.push(Atom::new(rt, i))
      }
      // 40 subscribers on `hub`, 3 on `small_hub`.
      for i = 0; i < 40; i = i + 1 {
        let leaf = leaves[i]
        ignore(autorun(rt, fn() { ignore(hub.get() + leaf.get()) }))
      }
      for _i = 0; _i < 3; _i = _i + 1 {
        ignore(autorun(rt, fn() { ignore(small_hub.get()) }))
      }
      // A computed and an effect with 40 dependencies each.
      let wide_comp = Computed::new(rt, fn() {
        let mut s = 0
        for i = 0; i < 40; i = i + 1 {
          s += leaves[i].get()
        }
        s
      })
      ignore(wide_comp.get())
      let wide_eff = autorun(rt, fn() {
        for i = 0; i < 40; i = i + 1 {
          ignore(leaves[i].get())
        }
      })
      // A scope with 40 children, cleanups, owned signals and owned effects,
      // and one with 2 of each.
      let wide_scope = rt.create_scope()
      wide_scope.with_scope(fn() {
        for i = 0; i < 40; i = i + 1 {
          ignore(rt.create_scope())
          rt.on_cleanup(fn() { () })
          ignore(Atom::new(rt, i))
          ignore(rt.create_manual_effect(fn() { () }))
        }
      })
      let small_scope = rt.create_scope()
      small_scope.with_scope(fn() {
        for i = 0; i < 2; i = i + 1 {
          ignore(rt.create_scope())
          rt.on_cleanup(fn() { () })
          ignore(Atom::new(rt, i))
          ignore(rt.create_manual_effect(fn() { () }))
        }
      })
      (hub, small_hub, wide_comp, wide_eff, wide_scope, small_scope)
    },
  )
  let hub_slot = rt.signals[hub.id().unwrap().index]
  let small_hub_slot = rt.signals[small_hub.id().unwrap().index]
  let comp_slot = rt.signals[wide_comp.id().index]
  let eff_slot = rt.effects[wide_eff.id().index]
  let wide_scope_slot = rt.scopes[wide_scope.id().index]
  let small_scope_slot = rt.scopes[small_scope.id().index]
  let comp_data = wide_comp_slot_data(rt, wide_comp.id().index)
  assert_true(hub_slot.sub_buf.unwrap().capacity() > ADJ_KEEP_CAP * 3)
  assert_true(comp_data.dep_buf.unwrap().capacity() > ADJ_KEEP_CAP * 3)
  assert_true(eff_slot.dep_buf.unwrap().capacity() > ADJ_KEEP_CAP * 3)
  assert_true(wide_scope_slot.children.unwrap().capacity() > ADJ_KEEP_CAP * 2)
  assert_true(small_hub_slot.sub_buf.unwrap().length() > 3)
  assert_true(small_scope_slot.children.unwrap().length() > 2)
  // Views over the small scope's cleanup buffer observe placeholder scrubbing.
  let cleanups_view = small_scope_slot.cleanups.unwrap()[:]
  hub.dispose()
  small_hub.dispose()
  wide_comp.dispose()
  wide_eff.dispose()
  wide_scope.dispose()
  small_scope.dispose()
  // Well below the trim threshold: the slot objects stay pooled ...
  assert_false(rt.trim_pending_mask != 0)
  assert_false(
    physical_equal(rt.signals[hub.id().unwrap().index], rt.signal_tombstone),
  )
  // ... but signal and effect buffers are dropped, large or small,
  assert_true(hub_slot.sub_buf is None)
  assert_true(comp_slot.comp is None)
  assert_true(comp_data.dep_buf is None)
  assert_true(eff_slot.dep_buf is None)
  assert_true(wide_scope_slot.children is None)
  assert_true(wide_scope_slot.cleanups is None)
  assert_true(wide_scope_slot.owned_signals is None)
  assert_true(wide_scope_slot.owned_effects is None)
  assert_true(small_hub_slot.sub_buf is None)
  // and a large scope drops its lists, while a small one keeps its emptied
  // small Int32 / cleanup buffers with closures overwritten by `noop_cleanup`.
  assert_eq(wb_opt_array_len(small_scope_slot.children), 0)
  assert_eq(wb_opt_array_len(small_scope_slot.cleanups), 0)
  assert_eq(wb_opt_array_len(small_scope_slot.owned_signals), 0)
  assert_eq(wb_opt_array_len(small_scope_slot.owned_effects), 0)
  assert_true(small_scope_slot.children is Some(_))
  assert_true(small_scope_slot.cleanups is Some(_))
  for i = 0; i < 2; i = i + 1 {
    assert_true(physical_equal(cleanups_view[i], noop_cleanup))
  }
  // Pooled slots are reused and allocate buffers again on demand.
  let (reused, fan) = root.with_scope(fn() {
    let reused = Atom::new(rt, 0)
    let fan = Ref(0)
    for _i = 0; _i < 3; _i = _i + 1 {
      ignore(autorun(rt, fn() { fan.val += reused.get() }))
    }
    (reused, fan)
  })
  assert_true(rt.is_signal_alive(reused.id().unwrap()))
  reused.set(2)
  assert_eq(fan.val, 6)
  assert_diagnostics_consistent(rt)
  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: live owner lists release capacity as their entries are disposed" {
  let rt = Runtime::new()
  let owner = rt.create_scope()
  let items : Array[OwnerScope] = []
  let atoms : Array[Atom[Int32]] = []
  let effs : Array[EffectHandle] = []
  owner.with_scope(fn() {
    for i = 0; i < 400; i = i + 1 {
      items.push(rt.create_scope())
      atoms.push(Atom::new(rt, i))
      effs.push(autorun(rt, fn() { () }))
    }
  })
  let oslot = rt.scopes[owner.id().index]
  assert_true(oslot.children.unwrap().capacity() >= 400)
  // Down to ten of each: survivors move into a smaller buffer.
  for i = 10; i < 400; i = i + 1 {
    items[i].dispose()
    atoms[i].dispose()
    effs[i].dispose()
  }
  assert_diagnostics_consistent(rt)
  assert_eq(oslot.children.unwrap().length(), 20)
  assert_true(oslot.children.unwrap().capacity() <= 64)
  assert_true(oslot.owned_signals.unwrap().capacity() <= 64)
  assert_true(oslot.owned_effects.unwrap().capacity() <= 64)
  for i = 0; i < 10; i = i + 1 {
    items[i].dispose()
    atoms[i].dispose()
    effs[i].dispose()
  }
  assert_diagnostics_consistent(rt)
  assert_true(oslot.is_empty())
  // Survivors' parent/owner back-positions stayed valid throughout (checked
  // by assert_diagnostics_consistent); the owner is still usable.
  let late = owner.with_scope(fn() { Atom::new(rt, 1) })
  assert_true(late.is_alive())
  owner.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
priv struct PoolQueueScheduler {
  tasks : Array[() -> Unit]
}

///|
impl Scheduler for PoolQueueScheduler with fn schedule(self, task) {
  self.tasks.push(task)
}

///|
test "wb: ids the runtime still holds stay safe across a trim" {
  let rt = Runtime::new()
  let shell = rt.create_scope()
  let shared = shell.with_scope(fn() { Atom::new(rt, 0) })
  let src = shell.with_scope(fn() { Atom::new(rt, 0) })
  let runs = Ref(0)

  // 1. A custom-scheduled effect is queued, then disposed together with
  //    enough rows to trim, and its index truncated off the arena before
  //    the scheduler runs the queued task.
  let queue : PoolQueueScheduler = { tasks: [], }
  let sc = shell.with_scope(fn() { rt.create_scope() })
  ignore(make_pool_rows(rt, sc, shared, 3000, runs))
  let sched_runs = Ref(0)
  let eff = sc.with_scope(fn() {
    autorun_with_options(rt, scheduler=queue, fn(_ctx) {
      ignore(src.get())
      sched_runs.val += 1
    })
  })
  assert_eq(sched_runs.val, 1)
  src.set(1)
  assert_eq(queue.tasks.length(), 1)
  let eff_index = eff.id().index
  sc.dispose()
  assert_false(rt.trim_pending_mask != 0)
  assert_true(eff_index >= rt.effects.length())
  for task in queue.tasks {
    task()
  }
  assert_eq(sched_runs.val, 1)
  assert_false(eff.is_alive())
  assert_diagnostics_consistent(rt)

  // 2. A scope disposed from inside its own `with_scope` frame, with enough
  //    descendants to trim: the frame still names it after its index is
  //    truncated, and new scopes created there are detached roots.
  let outer = shell.with_scope(fn() { rt.create_scope() })
  ignore(make_pool_rows(rt, outer, shared, 3000, runs))
  let last = outer.with_scope(fn() { rt.create_scope() })
  let last_index = last.id().index
  let inner = last.with_scope(fn() raise {
    outer.dispose()
    assert_false(rt.trim_pending_mask != 0)
    assert_true(last_index >= rt.scopes.length())
    let s = rt.create_scope()
    let a = s.with_scope(fn() { Atom::new(rt, 7) })
    rt.on_cleanup(fn() { abort("cleanup on a disposed owner must not run") })
    (s, a)
  })
  let (s, a) = inner
  assert_true(s.is_alive())
  assert_eq(a.peek(), 7)
  assert_diagnostics_consistent(rt)
  s.dispose()
  assert_false(a.is_alive())
  shell.dispose()
  assert_diagnostics_consistent(rt)
}

///|
test "wb: ids past a truncated Arena are rejected by every public entry point" {
  let rt = Runtime::new()
  let shell = rt.create_scope()
  let shared = shell.with_scope(fn() { Atom::new(rt, 0) })
  let runs = Ref(0)
  let doomed = shell.with_scope(fn() { rt.create_scope() })
  let rows = make_pool_rows(rt, doomed, shared, 3000, runs)
  let (custom_id, manual_id) = doomed.with_scope(fn() {
    (rt.create_custom_signal(), rt.create_manual_effect(fn() { () }))
  })
  let last = rows[rows.length() - 1]
  doomed.dispose()
  assert_diagnostics_consistent(rt)
  let atom_id = last.atom.id().unwrap()
  let comp_id = last.comp.id()
  let eff_id = last.eff.id()
  let scope_id = last.scope.id()
  assert_true(atom_id.index >= rt.signals.length())
  assert_true(comp_id.index >= rt.signals.length())
  assert_true(eff_id.index >= rt.effects.length())
  assert_true(scope_id.index >= rt.scopes.length())
  assert_true(custom_id.index >= rt.signals.length())
  assert_true(manual_id.index >= rt.effects.length())
  assert_pool_row_stale(rt, last)

  // Reads, outside and inside tracking contexts, subscribe to nothing.
  ignore(last.atom.get())
  ignore(last.atom.peek())
  ignore(last.atom.raw())
  ignore(last.comp.peek())
  ignore(last.comp.raw())
  let probe_out : Array[SignalId] = []
  rt.enter_dep_probe(probe_out)
  ignore(last.atom.get())
  ignore(last.comp.get())
  rt.track_signal(custom_id)
  rt.exit_dep_probe()
  let reader_runs = Ref(0)
  let reader = shell.with_scope(fn() {
    autorun(rt, fn() {
      reader_runs.val += 1
      ignore(last.atom.get())
      ignore(last.comp.get())
      rt.track_signal(atom_id)
      rt.track_signal(custom_id)
      ignore(shared.get())
    })
  })
  assert_eq(reader_runs.val, 1)
  rt.notify_signal(custom_id)
  last.atom.set(5)
  assert_eq(reader_runs.val, 1)
  shared.set(1)
  assert_eq(reader_runs.val, 2)

  // Direct disposal and dependency calls by id are no-ops.
  rt.dispose_signal(atom_id)
  rt.dispose_signal(custom_id)
  rt.dispose_effect(eff_id)
  rt.dispose_effect(manual_id)
  rt.dispose_scope(scope_id)
  rt.manual_track(manual_id, shared.id().unwrap())
  rt.clear_effect_deps(manual_id)
  assert_false(rt.has_subscribers(custom_id))
  assert_true(rt.is_scope_empty(scope_id))

  // New effects attached to stale signals or scopes start detached from them.
  let fired = Ref(0)
  let manual = shell.with_scope(fn() {
    rt.create_manual_effect_for_signal(custom_id, fn() { fired.val += 1 })
  })
  assert_true(rt.is_effect_alive(manual))
  rt.notify_signal(custom_id)
  assert_eq(fired.val, 0)
  let probed = shell.with_scope(fn() {
    rt.attach_probed_autorun(
      initial_eval_scope=last.scope,
      [atom_id, comp_id, custom_id],
      fn(_ctx) { fired.val += 1 },
    )
  })
  let probed_plain = shell.with_scope(fn() {
    rt.attach_probed_autorun_plain(
      initial_eval_scope=last.scope,
      [atom_id, custom_id],
      fn() { fired.val += 1 },
    )
  })
  assert_true(probed.is_alive())
  assert_true(probed_plain.is_alive())
  last.atom.set(6)
  rt.notify_signal(atom_id)
  assert_eq(fired.val, 0)

  // A stale scope as the owner: nodes created under it are not owned by it,
  // and registering cleanups on it does nothing.
  let (orphan_atom, orphan_eff) = last.scope.with_scope(fn() {
    rt.on_cleanup(fn() { abort("stale scope cleanup must never run") })
    let a = Atom::new(rt, 1)
    let e = autorun(rt, fn() { ignore(a.get()) })
    (a, e)
  })
  assert_true(orphan_atom.is_alive())
  assert_true(orphan_eff.is_alive())
  rt.enter_scope(last.scope)
  assert_true(rt.current_scope() is None)
  rt.exit_scope()
  last.scope.dispose()
  assert_true(orphan_atom.is_alive())
  orphan_eff.dispose()
  orphan_atom.dispose()

  rt.dispose_effect(manual)
  probed.dispose()
  probed_plain.dispose()
  reader.dispose()
  shell.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: removing an entry from a live scope's lists scrubs the vacated slot" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let (kids, atoms, effs) = root.with_scope(fn() {
    let kids = [rt.create_scope(), rt.create_scope(), rt.create_scope()]
    let atoms = [Atom::new(rt, 0), Atom::new(rt, 1), Atom::new(rt, 2)]
    let effs = [
      rt.create_manual_effect(fn() { () }),
      rt.create_manual_effect(fn() { () }),
      rt.create_manual_effect(fn() { () }),
    ]
    (kids, atoms, effs)
  })
  let slot = rt.scopes[root.id().index]
  let cview = slot.children.unwrap()[:]
  let sview = slot.owned_signals.unwrap()[:]
  let eview = slot.owned_effects.unwrap()[:]
  // Removing the first entry swap-moves the last entry into its place and
  // truncates the stride-2 Int32 list (zero object refs retained).
  kids[0].dispose()
  atoms[0].dispose()
  rt.dispose_effect(effs[0])
  assert_eq(cview[0], kids[2].id().index)
  assert_eq(cview[1], kids[2].id().gen)
  assert_eq(slot.children.unwrap().length(), 4)
  assert_eq(sview[0], atoms[2].id().unwrap().index)
  assert_eq(sview[1], atoms[2].id().unwrap().gen)
  assert_eq(slot.owned_signals.unwrap().length(), 4)
  assert_eq(eview[0], effs[2].index())
  assert_eq(eview[1], effs[2].gen())
  assert_eq(slot.owned_effects.unwrap().length(), 4)
  // Removing down to 1 collapses owned_signals/owned_effects back to inline sig0/eff0.
  kids[1].dispose()
  atoms[1].dispose()
  rt.dispose_effect(effs[1])
  assert_eq(slot.children.unwrap().length(), 2)
  assert_eq(slot.sig0_idx, atoms[2].id().unwrap().index)
  assert_eq(slot.eff0_idx, effs[2].index())
  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
fn wide_comp_slot_data(rt : Runtime, idx : Int32) -> ComputedData {
  rt.signals[idx].comp.unwrap()
}

///|
test "wb: 1k vs 2k clear parity both trim to POOL_MIN_SLOTS (64)" {
  let rt1 = Runtime::new()
  let sh1 = rt1.create_scope()
  let shared1 = sh1.with_scope(fn() { Atom::new(rt1, 0) })
  let runs1 = Ref(0)
  let ls1 = sh1.with_scope(fn() { rt1.create_scope() })
  ignore(make_pool_rows(rt1, ls1, shared1, 1000, runs1))
  ls1.dispose()

  let rt2 = Runtime::new()
  let sh2 = rt2.create_scope()
  let shared2 = sh2.with_scope(fn() { Atom::new(rt2, 0) })
  let runs2 = Ref(0)
  let ls2 = sh2.with_scope(fn() { rt2.create_scope() })
  ignore(make_pool_rows(rt2, ls2, shared2, 2000, runs2))
  ls2.dispose()

  assert_eq(rt1.free_signals.length(), POOL_MIN_SLOTS)
  assert_eq(rt2.free_signals.length(), POOL_MIN_SLOTS)
  assert_eq(rt1.free_effects.length(), POOL_MIN_SLOTS)
  assert_eq(rt2.free_effects.length(), POOL_MIN_SLOTS)
  assert_eq(rt1.signals.length(), rt2.signals.length())
  assert_eq(rt1.effects.length(), rt2.effects.length())
  assert_eq(rt1.scopes.length(), rt2.scopes.length())
  assert_diagnostics_consistent(rt1)
  assert_diagnostics_consistent(rt2)
  sh1.dispose()
  sh2.dispose()
  assert_true(rt1.diagnostics().is_clean())
  assert_true(rt2.diagnostics().is_clean())
}

///|
test "wb: 2k to 1k reload trims free pools to live / 4" {
  let rt = Runtime::new()
  let shell = rt.create_scope()
  let shared = shell.with_scope(fn() { Atom::new(rt, 0) })
  let runs = Ref(0)
  let s_big = shell.with_scope(fn() { rt.create_scope() })
  ignore(make_pool_rows(rt, s_big, shared, 2000, runs))
  let s_half = shell.with_scope(fn() { rt.create_scope() })
  ignore(make_pool_rows(rt, s_half, shared, 1000, runs))
  s_big.dispose()
  assert_diagnostics_consistent(rt)
  assert_eq(rt.free_signals.length(), pool_limit(rt.live_signal_count()))
  assert_eq(rt.free_effects.length(), pool_limit(rt.active_effects))
  assert_eq(rt.free_scopes.length(), pool_limit(rt.active_scopes))
  shell.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: pinned high-index tail survivor drops all arena memory once unpinned" {
  let rt = Runtime::new()
  let bulk = rt.create_scope()
  let shared = bulk.with_scope(fn() { Atom::new(rt, 0) })
  let runs = Ref(0)
  ignore(make_pool_rows(rt, bulk, shared, 3000, runs))
  // Pin a single tail atom at the highest arena index.
  let tail_pin = Atom::new(rt, 999)
  let tail_idx = tail_pin.id().unwrap().index
  assert_true(tail_idx > 6000)

  // Disposing bulk leaves tail_pin alive, so freed prefix trims to 64 and
  // interior holes go into tombstoned `released_signals`.
  bulk.dispose()
  assert_diagnostics_consistent(rt)
  assert_eq(rt.free_signals.length(), POOL_MIN_SLOTS)
  assert_eq(rt.signals.length(), tail_idx + 1)
  assert_true(rt.released_signals.length() > 5900)
  assert_true(tail_pin.is_alive())
  assert_eq(tail_pin.get(), 999)

  // Unpinning the tail survivor triggers `live == 0` full collapse!
  tail_pin.dispose()
  assert_diagnostics_consistent(rt)
  assert_eq(rt.signals.length(), 0)
  assert_eq(rt.free_signals.length(), 0)
  assert_eq(rt.released_signals.length(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: scratch buffers shrink after a large propagation wave" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let src = root.with_scope(fn() { Atom::new(rt, 0) })
  root.with_scope(fn() {
    for i = 0; i < 600; i = i + 1 {
      let c = Computed::new(rt, fn() { src.get() + i })
      ignore(autorun(rt, fn() { ignore(c.get()) }))
    }
  })
  src.set(1)
  assert_true(rt.dirty_effects_buf.capacity() >= 600)
  assert_true(rt.chain_idx_buf.capacity() == 0 || rt.chain_idx_buf.is_empty())
  root.dispose()
  assert_true(rt.dirty_effects_buf.capacity() <= 256)
  assert_true(rt.wave_computeds.capacity() <= 256)
  assert_true(rt.mark_queue.capacity() <= 256)
  assert_true(rt.active_ready_queue.capacity() <= 256)
  assert_true(rt.pending_dirty_roots.capacity() <= 256)
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: tail collapse runs immediately while a low-index survivor stays alive" {
  let rt = Runtime::new()
  let low_pin = Atom::new(rt, 1)
  let low_idx = low_pin.id().unwrap().index
  assert_eq(low_idx, 0)

  let bulk = rt.create_scope()
  let shared = bulk.with_scope(fn() { Atom::new(rt, 0) })
  let runs = Ref(0)
  ignore(make_pool_rows(rt, bulk, shared, 3000, runs))
  let tail_pin = Atom::new(rt, 999)
  let tail_idx = tail_pin.id().unwrap().index
  assert_true(tail_idx > 6000)

  bulk.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.free_signals.length() <= POOL_MIN_SLOTS)
  assert_true(rt.released_signals.length() > 5900)
  assert_eq(rt.signals.length(), tail_idx + 1)

  // Disposing tail_pin while low_pin keeps live == 1 immediately collapses
  // trailing tombstones and shrinks `signals` & `released_signals`.
  tail_pin.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.signals.length() <= POOL_MIN_SLOTS + 1)
  assert_eq(rt.released_signals.length(), 0)
  assert_true(low_pin.is_alive())
  assert_eq(low_pin.get(), 1)

  low_pin.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: issue #12 sequential atom disposal uses monotonic hysteresis and never touches effect/scope pools" {
  let rt = Runtime::new()
  let shell = rt.create_scope()
  let shared = shell.with_scope(fn() { Atom::new(rt, 0) })
  // Create 100 shell effects + 3000 sequential row atoms (facet-benchmark clear pattern)
  let row_atoms : Array[Atom[Int32]] = []
  shell.with_scope(fn() {
    for _i = 0; _i < 100; _i = _i + 1 {
      ignore(autorun(rt, fn() { ignore(shared.get()) }))
    }
  })
  for i = 0; i < 3000; i = i + 1 {
    row_atoms.push(Atom::new(rt, i))
  }
  let eff_len_before = rt.effects.length()
  let scope_len_before = rt.scopes.length()
  // Dispose 3000 atoms sequentially outside any batch
  for i = 0; i < row_atoms.length(); i = i + 1 {
    row_atoms[i].dispose()
  }
  assert_diagnostics_consistent(rt)
  assert_eq(rt.effects.length(), eff_len_before)
  assert_eq(rt.scopes.length(), scope_len_before)
  assert_true(rt.free_signals.length() <= POOL_MIN_SLOTS)
  assert_eq(rt.released_signals.length(), 0)
  assert_true(rt.signals.length() <= rt.live_signal_count() + POOL_MIN_SLOTS)

  // Refill and dispose in reverse order -> released_signals stays 0 and arena shrinks
  let rev_atoms : Array[Atom[Int32]] = []
  for i = 0; i < 3000; i = i + 1 {
    rev_atoms.push(Atom::new(rt, i))
  }
  // Allocating past the pool must have reset signal_retrim_free to 0
  assert_eq(rt.signal_retrim_free, 0)
  for i = rev_atoms.length() - 1; i >= 0; i = i - 1 {
    rev_atoms[i].dispose()
  }
  assert_diagnostics_consistent(rt)
  assert_eq(rt.released_signals.length(), 0)
  assert_true(rt.free_signals.length() <= 256)

  shell.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}
