///|
priv suberror TestWbError {
  Boom
}

///|
fn wb_remove_edge(
  rt : Runtime,
  sig_id : SignalId,
  sub_id : SubscriberId,
) -> Bool {
  rt.remove_edge(sig_id, sub_id)
}

///|
fn wb_alloc_effect(rt : Runtime, on_notify : () -> Unit) -> EffectId {
  let owner = rt.active_owner_scope()
  let id : EffectId = match rt.free_effects.pop() {
    Some(idx) => {
      rt.effect_alive[idx] = true
      rt.effect_owner[idx] = owner
      rt.effect_deps[idx].clear()
      rt.effect_on_notify[idx] = Some(on_notify)
      rt.effect_dirty[idx] = false
      rt.effect_disposing[idx] = false
      { index: idx, gen: rt.effect_gen[idx], }
    }
    None => {
      let idx = rt.effect_alive.length()
      let gen = 1
      rt.effect_alive.push(true)
      rt.effect_gen.push(gen)
      rt.effect_owner.push(owner)
      rt.effect_deps.push([])
      rt.effect_on_notify.push(Some(on_notify))
      rt.effect_dirty.push(false)
      rt.effect_disposing.push(false)
      { index: idx, gen, }
    }
  }
  rt.active_effects += 1
  match owner {
    Some(scope_id) => rt.scopes[scope_id.index].owned_effects.push(id)
    None => ()
  }
  id
}

///|
fn[T] wb_with_tracking_effect(
  rt : Runtime,
  eff_id : EffectId,
  f : () -> T raise?,
) -> T raise? {
  rt.tracking_stack.push({
    subscriber: SubscriberId::from_effect(eff_id),
    collected: None,
  })
  defer ignore(rt.tracking_stack.pop())
  f()
}

///|
/// Full-table Arena scan reconciling every O(1) counter in `RetainedDiagnostics`
/// against the physical SlotMap arrays, bidirectional adjacency symmetry, free
/// list integrity, and zero-residue guarantees on dead slots.
fn assert_diagnostics_consistent(rt : Runtime) -> Unit raise {
  let snap = rt.diagnostics()

  // 1. Scan scopes
  let mut live_scopes = 0
  let mut dead_scopes = 0
  for i = 0; i < rt.scopes.length(); i = i + 1 {
    let slot = rt.scopes[i]
    let sid : ScopeId = { index: i, gen: slot.gen, }
    if slot.alive {
      live_scopes += 1
      assert_false(slot.disposing)
      // Structural single-ownership check: distinguish Computed internal
      // eval_scopes (`owner_signal is Some`) from user OwnerScopes (`None`).
      match slot.owner_signal {
        Some(sig_id) => {
          assert_eq(slot.parent, None)
          assert_true(rt.is_signal_alive(sig_id))
          assert_true(rt.signals[sig_id.index].kind == Computed)
          assert_eq(rt.signals[sig_id.index].eval_scope, Some(sid))
          match rt.signals[sig_id.index].owner {
            Some(owner_sid) =>
              if rt.is_scope_alive(owner_sid) {
                assert_eq(slot.depth, rt.scopes[owner_sid.index].depth + 1)
              }
            None => assert_eq(slot.depth, 0)
          }
          for s_idx = 0; s_idx < rt.scopes.length(); s_idx = s_idx + 1 {
            if rt.scopes[s_idx].alive {
              assert_false(array_contains(rt.scopes[s_idx].children, sid))
            }
          }
        }
        None =>
          // Parent symmetry & depth invariant for user OwnerScopes
          match slot.parent {
            Some(pid) => {
              assert_true(rt.is_scope_alive(pid))
              let pslot = rt.scopes[pid.index]
              assert_true(array_contains(pslot.children, sid))
              assert_eq(slot.depth, pslot.depth + 1)
            }
            None => assert_eq(slot.depth, 0)
          }
      }
      // Children symmetry & uniqueness
      for j = 0; j < slot.children.length(); j = j + 1 {
        let cid = slot.children[j]
        assert_true(rt.is_scope_alive(cid))
        assert_eq(rt.scopes[cid.index].parent, Some(sid))
        for k = j + 1; k < slot.children.length(); k = k + 1 {
          assert_true(slot.children[k] != cid)
        }
      }
      // Owned signals symmetry
      for j = 0; j < slot.owned_signals.length(); j = j + 1 {
        let sig_id = slot.owned_signals[j]
        assert_true(rt.is_signal_alive(sig_id))
        assert_eq(rt.signals[sig_id.index].owner, Some(sid))
      }
      // Owned effects symmetry
      for j = 0; j < slot.owned_effects.length(); j = j + 1 {
        let eff_id = slot.owned_effects[j]
        assert_true(rt.is_effect_alive(eff_id))
        assert_eq(rt.effect_owner[eff_id.index], Some(sid))
      }
    } else {
      dead_scopes += 1
      assert_eq(slot.parent, None)
      assert_eq(slot.owner_signal, None)
      assert_false(slot.disposing)
      assert_eq(slot.depth, 0)
      assert_eq(slot.children.length(), 0)
      assert_eq(slot.cleanups.length(), 0)
      assert_eq(slot.owned_signals.length(), 0)
      assert_eq(slot.owned_effects.length(), 0)
    }
  }
  assert_eq(snap.active_scopes, live_scopes)
  assert_eq(rt.free_scopes.length(), dead_scopes)
  for i = 0; i < rt.free_scopes.length(); i = i + 1 {
    let idx = rt.free_scopes[i]
    assert_true(idx >= 0 && idx < rt.scopes.length())
    assert_false(rt.scopes[idx].alive)
    for j = i + 1; j < rt.free_scopes.length(); j = j + 1 {
      assert_true(rt.free_scopes[j] != idx)
    }
  }

  // 2. Scan signals (Atom, Computed, Custom)
  let mut live_atoms = 0
  let mut live_computeds = 0
  let mut live_custom = 0
  let mut dead_signals = 0
  let mut signal_edge_sum = 0
  let mut computed_dep_sum = 0
  for i = 0; i < rt.signals.length(); i = i + 1 {
    let slot = rt.signals[i]
    let sig_id : SignalId = { index: i, gen: slot.gen, }
    if slot.alive {
      assert_false(slot.disposing)
      match slot.kind {
        Atom => {
          live_atoms += 1
          assert_eq(slot.deps.length(), 0)
          assert_eq(slot.eval_scope, None)
          assert_true(slot.eval_fn is None)
          assert_true(slot.scheduler is None)
        }
        Computed => {
          live_computeds += 1
          assert_true(slot.eval_fn is Some(_))
          match slot.eval_scope {
            Some(esid) => {
              assert_true(rt.is_scope_alive(esid))
              // Structural single-ownership invariant (DEF-05): a Computed's
              // internal eval_scope must NEVER be attached as a child of any
              // OwnerScope (sole owner & disposal path is the Computed itself).
              assert_eq(rt.scopes[esid.index].owner_signal, Some(sig_id))
              assert_eq(rt.scopes[esid.index].parent, None)
              for s_idx = 0; s_idx < rt.scopes.length(); s_idx = s_idx + 1 {
                if rt.scopes[s_idx].alive {
                  assert_false(array_contains(rt.scopes[s_idx].children, esid))
                }
              }
            }
            None => fail("live Computed missing eval_scope")
          }
          // Outside an active flush, wave state must be completely clean.
          if !rt.flushing {
            assert_false(slot.in_wave)
            assert_false(slot.wave_done)
            assert_eq(slot.dirty_in_degree, 0)
            assert_eq(slot.wave_children.length(), 0)
            if slot.scheduler is None {
              assert_true(slot.state == Clean)
              assert_false(slot.scheduled)
            }
          }
          let self_sub = SubscriberId::from_computed(sig_id)
          computed_dep_sum += slot.deps.length()
          for j = 0; j < slot.deps.length(); j = j + 1 {
            let dep_id = slot.deps[j]
            assert_true(dep_id != sig_id)
            for k = j + 1; k < slot.deps.length(); k = k + 1 {
              assert_true(slot.deps[k] != dep_id)
            }
            assert_true(rt.is_signal_alive(dep_id))
            assert_true(
              array_contains(rt.signals[dep_id.index].subscribers, self_sub),
            )
          }
        }
        Custom => {
          live_custom += 1
          assert_eq(slot.deps.length(), 0)
          assert_eq(slot.eval_scope, None)
          assert_true(slot.eval_fn is None)
          assert_true(slot.scheduler is None)
        }
      }
      match slot.owner {
        Some(sid) => {
          assert_true(rt.is_scope_alive(sid))
          assert_true(
            array_contains(rt.scopes[sid.index].owned_signals, sig_id),
          )
        }
        None => ()
      }
      signal_edge_sum += slot.subscribers.length()
      for j = 0; j < slot.subscribers.length(); j = j + 1 {
        let sub = slot.subscribers[j]
        for k = j + 1; k < slot.subscribers.length(); k = k + 1 {
          assert_true(slot.subscribers[k] != sub)
        }
        match sub.to_computed_id() {
          Some(comp_id) => {
            assert_true(rt.is_signal_alive(comp_id))
            assert_true(rt.signals[comp_id.index].kind == Computed)
            assert_true(array_contains(rt.signals[comp_id.index].deps, sig_id))
          }
          None =>
            match sub.to_effect_id() {
              Some(eff_id) => {
                assert_true(rt.is_effect_alive(eff_id))
                assert_true(
                  array_contains(rt.effect_deps[eff_id.index], sig_id),
                )
              }
              None => fail("unexpected subscriber kind")
            }
        }
      }
    } else {
      dead_signals += 1
      assert_eq(slot.owner, None)
      assert_false(slot.disposing)
      assert_eq(slot.subscribers.length(), 0)
      assert_eq(slot.deps.length(), 0)
      assert_eq(slot.eval_scope, None)
      assert_true(slot.eval_fn is None)
      assert_true(slot.scheduler is None)
      assert_true(slot.state == Clean)
      assert_false(slot.in_wave)
      assert_false(slot.wave_done)
      assert_eq(slot.dirty_in_degree, 0)
      assert_eq(slot.wave_children.length(), 0)
      assert_false(slot.scheduled)
      assert_eq(slot.scheduled_epoch, 0)
    }
  }
  assert_eq(snap.active_atoms, live_atoms)
  assert_eq(snap.active_computeds, live_computeds)
  assert_eq(snap.active_custom_signals, live_custom)
  assert_eq(rt.free_signals.length(), dead_signals)
  for i = 0; i < rt.free_signals.length(); i = i + 1 {
    let idx = rt.free_signals[i]
    assert_true(idx >= 0 && idx < rt.signals.length())
    assert_false(rt.signals[idx].alive)
    for j = i + 1; j < rt.free_signals.length(); j = j + 1 {
      assert_true(rt.free_signals[j] != idx)
    }
  }

  // 3. Scan effects
  let mut live_effects = 0
  let mut dead_effects = 0
  let mut effect_edge_sum = 0
  for i = 0; i < rt.effect_alive.length(); i = i + 1 {
    let eff_id : EffectId = { index: i, gen: rt.effect_gen[i], }
    let sub_id = SubscriberId::from_effect(eff_id)
    if rt.effect_alive[i] {
      live_effects += 1
      assert_false(rt.effect_disposing[i])
      assert_true(rt.effect_on_notify[i] is Some(_))
      if !rt.flushing {
        assert_false(rt.effect_dirty[i])
      }
      match rt.effect_owner[i] {
        Some(sid) => {
          assert_true(rt.is_scope_alive(sid))
          assert_true(
            array_contains(rt.scopes[sid.index].owned_effects, eff_id),
          )
        }
        None => ()
      }
      let deps = rt.effect_deps[i]
      effect_edge_sum += deps.length()
      for j = 0; j < deps.length(); j = j + 1 {
        let sig_id = deps[j]
        for k = j + 1; k < deps.length(); k = k + 1 {
          assert_true(deps[k] != sig_id)
        }
        assert_true(rt.is_signal_alive(sig_id))
        assert_true(
          array_contains(rt.signals[sig_id.index].subscribers, sub_id),
        )
      }
    } else {
      dead_effects += 1
      assert_eq(rt.effect_owner[i], None)
      assert_eq(rt.effect_deps[i].length(), 0)
      assert_true(rt.effect_on_notify[i] is None)
      assert_false(rt.effect_dirty[i])
      assert_false(rt.effect_disposing[i])
    }
  }
  assert_eq(snap.active_effects, live_effects)
  assert_eq(rt.free_effects.length(), dead_effects)
  for i = 0; i < rt.free_effects.length(); i = i + 1 {
    let idx = rt.free_effects[i]
    assert_true(idx >= 0 && idx < rt.effect_alive.length())
    assert_false(rt.effect_alive[idx])
    for j = i + 1; j < rt.free_effects.length(); j = j + 1 {
      assert_true(rt.free_effects[j] != idx)
    }
  }

  // 4. Edge counter consistency & quiescent runtime stack invariants
  assert_eq(signal_edge_sum, computed_dep_sum + effect_edge_sum)
  assert_eq(snap.active_edges, signal_edge_sum)
  if !rt.flushing {
    assert_eq(rt.eval_stack.length(), 0)
    assert_eq(rt.active_ready_queue.length(), 0)
    assert_eq(rt.active_scheduled_queue.length(), 0)
    assert_eq(rt.active_wave_effects.length(), 0)
    if rt.batch_depth == 0 {
      assert_eq(rt.pending_dirty_roots.length(), 0)
    }
  }
}

///|
test "wb: slotmap recycling and generation guard reject stale handles" {
  let rt = Runtime::new()
  assert_diagnostics_consistent(rt)

  // Scope recycling & generation guard
  let s1 = rt.create_scope()
  let s1_id = s1.id()
  assert_eq(s1_id.index(), 0)
  assert_eq(s1_id.gen(), 1)
  s1.dispose()
  assert_false(rt.is_scope_alive(s1_id))
  assert_diagnostics_consistent(rt)

  let s2 = rt.create_scope()
  let s2_id = s2.id()
  assert_eq(s2_id.index(), 0)
  assert_eq(s2_id.gen(), 2)
  assert_true(s1_id != s2_id)

  // Operating on stale s1 must not touch s2
  let stale_cleanup_ran = Ref(false)
  s1.on_cleanup(fn() { stale_cleanup_ran.val = true })
  s1.dispose()
  assert_true(s2.is_alive())
  assert_false(stale_cleanup_ran.val)
  assert_diagnostics_consistent(rt)

  // Signal recycling & generation guard
  let a1 = Atom::new(rt, 10)
  let a1_id = a1.id().unwrap()
  assert_eq(a1_id.index(), 0)
  assert_eq(a1_id.gen(), 1)
  a1.dispose()
  assert_false(rt.is_signal_alive(a1_id))

  let a2 = Atom::new(rt, 20)
  let a2_id = a2.id().unwrap()
  assert_eq(a2_id.index(), 0)
  assert_eq(a2_id.gen(), 2)
  assert_true(a1_id != a2_id)

  // Stale atom operations must not affect a2
  a1.set(999)
  a1.dispose()
  assert_true(a2.is_alive())
  assert_eq(a2.peek(), 20)
  assert_eq(a1.peek(), 10)

  // Effect recycling & generation guard
  let count2 = Ref(0)
  let e1 = wb_alloc_effect(rt, fn() { () })
  assert_eq(e1.index(), 0)
  assert_eq(e1.gen(), 1)
  rt.dispose_effect_internal(e1)
  assert_false(rt.is_effect_alive(e1))
  assert_true(rt.effect_on_notify[0] is None)

  let e2 = wb_alloc_effect(rt, fn() { count2.val += 1 })
  assert_eq(e2.index(), 0)
  assert_eq(e2.gen(), 2)
  assert_true(e1 != e2)

  // Stale e1 disposal must not affect e2
  rt.dispose_effect_internal(e1)
  assert_true(rt.is_effect_alive(e2))

  // Out-of-bounds forged IDs safely rejected
  assert_false(rt.is_scope_alive({ index: -1, gen: 1, }))
  assert_false(rt.is_scope_alive({ index: 99, gen: 1, }))
  assert_false(rt.is_signal_alive({ index: -1, gen: 1, }))
  assert_false(rt.is_signal_alive({ index: 99, gen: 1, }))
  assert_false(rt.is_effect_alive({ index: -1, gen: 1, }))
  assert_false(rt.is_effect_alive({ index: 99, gen: 1, }))

  // Clean up everything
  rt.dispose_effect_internal(e2)
  a2.dispose()
  s2.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: atom tracking, external skip, equality short-circuit, and edge symmetry" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let hits = Ref(0)
  let custom_hits = Ref(0)

  rt.with_scope(root, () => {
    let a = Atom::new(rt, 1)
    let custom = rt.create_custom_signal()

    // External reads skip tracking completely
    assert_false(rt.is_tracking())
    assert_eq(a.get(), 1)
    rt.track_signal(custom)
    assert_eq(rt.diagnostics().active_edges, 0)
    assert_eq(rt.diagnostics().created_edges, 0)

    let eff = wb_alloc_effect(rt, fn() { hits.val += 1 })
    let eff_custom = wb_alloc_effect(rt, fn() { custom_hits.val += 1 })

    // peek / raw inside tracking frame do NOT create edges
    wb_with_tracking_effect(rt, eff, () => {
      assert_true(rt.is_tracking())
      assert_eq(a.peek(), 1)
      assert_eq(a.raw(), 1)
    })
    assert_false(rt.is_tracking())
    assert_eq(rt.diagnostics().active_edges, 0)

    // Repeated tracked reads deduplicate into 1 edge
    wb_with_tracking_effect(rt, eff, () => {
      ignore(a.get())
      ignore(a.get())
      ignore(a.get())
    })
    assert_eq(rt.diagnostics().active_edges, 1)
    assert_eq(rt.diagnostics().created_edges, 1)

    // Track custom signal into eff_custom
    wb_with_tracking_effect(rt, eff_custom, fn() {
      rt.track_signal(custom)
      rt.track_signal(custom)
    })
    assert_eq(rt.diagnostics().active_edges, 2)

    // Equality short-circuit: setting same value produces 0 notifications
    a.set(1)
    assert_eq(hits.val, 0)

    // Changing value notifies once
    a.set(2)
    assert_eq(hits.val, 1)

    // update returning equal value short-circuits
    a.update(fn(x) { x })
    assert_eq(hits.val, 1)

    // update returning new value notifies once
    a.update(fn(x) { x + 3 })
    assert_eq(a.peek(), 5)
    assert_eq(hits.val, 2)

    // Custom signal notification
    rt.notify_signal(custom)
    assert_eq(custom_hits.val, 1)

    // Explicit edge removal keeps symmetry
    let removed = wb_remove_edge(
      rt,
      custom,
      SubscriberId::from_effect(eff_custom),
    )
    assert_true(removed)
    assert_false(
      wb_remove_edge(rt, custom, SubscriberId::from_effect(eff_custom)),
    )
    assert_eq(rt.diagnostics().active_edges, 1)
    rt.notify_signal(custom)
    assert_eq(custom_hits.val, 1)
    assert_diagnostics_consistent(rt)
  })

  // Disposing root scope disposes signals, effects, and removes all edges
  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: signal dispose detaches subscriber and effect dispose detaches signal" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 0)
  let b = Atom::new(rt, 0)
  let hits = Ref(0)
  let eff = wb_alloc_effect(rt, fn() { hits.val += 1 })

  wb_with_tracking_effect(rt, eff, fn() {
    ignore(a.get())
    ignore(b.get())
  })
  assert_eq(rt.diagnostics().active_edges, 2)
  assert_diagnostics_consistent(rt)

  // Dispose signal `a` while `eff` is still alive
  a.dispose()
  assert_eq(rt.diagnostics().active_edges, 1)
  assert_eq(rt.effect_deps[eff.index()].length(), 1)
  assert_diagnostics_consistent(rt)

  // Dispose `eff` while `b` is still alive
  rt.dispose_effect_internal(eff)
  assert_eq(rt.diagnostics().active_edges, 0)
  assert_eq(rt.signals[b.id().unwrap().index()].subscribers.length(), 0)
  assert_true(rt.effect_on_notify[eff.index()] is None)
  assert_diagnostics_consistent(rt)

  // Clean up remaining atom
  b.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: notify_signal snapshot handles subscriber self-disposal safely" {
  let rt = Runtime::new()
  let sig = rt.create_custom_signal()
  let log : Array[String] = []
  let eff1_ref : Ref[EffectId?] = Ref(None)

  let eff1 = wb_alloc_effect(rt, fn() {
    log.push("e1")
    match eff1_ref.val {
      Some(id) => rt.dispose_effect_internal(id)
      None => ()
    }
  })
  eff1_ref.val = Some(eff1)
  let eff2 = wb_alloc_effect(rt, fn() { log.push("e2") })

  wb_with_tracking_effect(rt, eff1, fn() { rt.track_signal(sig) })
  wb_with_tracking_effect(rt, eff2, fn() { rt.track_signal(sig) })
  assert_eq(rt.diagnostics().active_edges, 2)

  rt.notify_signal(sig)
  assert_eq(log, ["e1", "e2"])
  assert_false(rt.is_effect_alive(eff1))
  assert_true(rt.is_effect_alive(eff2))
  assert_eq(rt.diagnostics().active_edges, 1)
  assert_diagnostics_consistent(rt)

  rt.notify_signal(sig)
  assert_eq(log, ["e1", "e2", "e2"])

  rt.dispose_effect_internal(eff2)
  rt.dispose_signal(sig)
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: re-entrant dispose and scope allocation during cleanup never alias slots" {
  let rt = Runtime::new()
  let s1 = rt.create_scope()
  let spawned : Ref[OwnerScope?] = Ref(None)
  let cleanup_runs = Ref(0)

  s1.on_cleanup(fn() {
    cleanup_runs.val += 1
    // Re-entrant dispose must be a safe no-op
    s1.dispose()
    // Allocating a new scope during cleanup must NOT reuse s1's slot while s1
    // is still finishing disposal
    spawned.val = Some(rt.create_detached_scope())
  })

  s1.dispose()
  assert_eq(cleanup_runs.val, 1)
  assert_false(s1.is_alive())
  let s2 = spawned.val.unwrap()
  assert_true(s2.is_alive())
  assert_true(s2.id().index() != s1.id().index())
  assert_diagnostics_consistent(rt)

  s2.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: with_scope and without_owner restore scope stack on error" {
  let rt = Runtime::new()
  let outer = rt.create_scope()
  let inner = rt.create_detached_scope()

  let mut caught_inner = false
  rt.with_scope(outer, () => {
    assert_eq(rt.current_scope(), Some(outer.id()))
    let seen_inner : Ref[ScopeId?] = Ref(None)
    try {
      let _ : Unit = rt.with_scope(inner, () => {
        seen_inner.val = rt.current_scope()
        raise TestWbError::Boom
      })
    } catch {
      TestWbError::Boom => caught_inner = true
    }
    assert_eq(seen_inner.val, Some(inner.id()))
    assert_true(caught_inner)
    assert_eq(rt.current_scope(), Some(outer.id()))

    let mut caught_without = false
    let seen_without : Ref[ScopeId?] = Ref(Some(outer.id()))
    try {
      let _ : Unit = rt.without_owner(() => {
        seen_without.val = rt.current_scope()
        raise TestWbError::Boom
      })
    } catch {
      TestWbError::Boom => caught_without = true
    }
    assert_eq(seen_without.val, None)
    assert_true(caught_without)
    assert_eq(rt.current_scope(), Some(outer.id()))
  })

  assert_eq(rt.current_scope(), None)
  outer.dispose()
  inner.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: high-churn slotmap stress maintains exact diagnostics consistency" {
  let rt = Runtime::new()
  for round = 0; round < 30; round = round + 1 {
    let root = rt.create_scope()
    let detached_atoms : Array[Atom[Int32]] = []
    rt.with_scope(root, () => {
      let child_a = rt.create_scope()
      let child_b = rt.create_scope()
      let a1 = Atom::new(rt, round)
      let c1 = rt.create_custom_signal()
      let e1 = wb_alloc_effect(rt, fn() { () })
      wb_with_tracking_effect(rt, e1, fn() {
        ignore(a1.get())
        rt.track_signal(c1)
      })
      rt.with_scope(child_a, fn() {
        let a2 = Atom::new(rt, round + 1)
        let e2 = wb_alloc_effect(rt, fn() { () })
        wb_with_tracking_effect(rt, e2, fn() {
          ignore(a1.get())
          ignore(a2.get())
        })
      })
      rt.pause_collect_child()
      detached_atoms.push(Atom::new(rt, round + 2))
      rt.resume_collect_child()
      rt.with_scope(child_b, fn() {
        let e3 = wb_alloc_effect(rt, fn() { () })
        wb_with_tracking_effect(rt, e3, fn() { ignore(detached_atoms[0].get()) })
      })
      child_a.dispose()
      assert_diagnostics_consistent(rt)
    })
    root.dispose()
    assert_eq(rt.diagnostics().active_scopes, 0)
    assert_eq(rt.diagnostics().active_atoms, 1)
    assert_eq(rt.diagnostics().active_edges, 0)
    assert_diagnostics_consistent(rt)
    for i = 0; i < detached_atoms.length(); i = i + 1 {
      detached_atoms[i].dispose()
    }
    assert_diagnostics_consistent(rt)
    assert_true(rt.diagnostics().is_clean())
  }
}

///|
test "wb: disposing active scope inside with_scope prevents dead-slot attachment" {
  let rt = Runtime::new()
  let scope = rt.create_scope()
  let leaked_cleanup = Ref(false)
  let detached_after_dispose : Ref[Atom[Int32]?] = Ref(None)

  rt.with_scope(scope, () => {
    assert_eq(rt.current_scope(), Some(scope.id()))
    scope.dispose()
    // Active scope is dead: current_scope must report None and on_cleanup must
    // be ignored without pushing closures into the dead slot.
    assert_eq(rt.current_scope(), None)
    rt.on_cleanup(fn() { leaked_cleanup.val = true })
    // New atom created after active scope disposal must be detached, not owned
    // by the dead scope slot.
    detached_after_dispose.val = Some(Atom::new(rt, 77))
    assert_diagnostics_consistent(rt)
  })

  assert_false(leaked_cleanup.val)
  let a = detached_after_dispose.val.unwrap()
  assert_true(a.is_alive())
  assert_eq(a.peek(), 77)
  a.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: atom self-disposal inside update and from_lazy inner tracking" {
  let rt = Runtime::new()
  let hits = Ref(0)
  let a = Atom::new(rt, 10)
  let eff = wb_alloc_effect(rt, fn() { hits.val += 1 })
  let lz = Atom::from_lazy(fn() { a.get() * 2 })

  // Atom::from_lazy allocates no Arena slot; reading it inside a tracking
  // frame delegates directly to getter(), tracking inner `a`.
  assert_eq(rt.diagnostics().active_atoms, 1)
  let v = wb_with_tracking_effect(rt, eff, fn() { lz.get() })
  assert_eq(v, 20)
  assert_eq(rt.diagnostics().active_edges, 1)
  assert_diagnostics_consistent(rt)

  // Disposing `a` inside its own `update` callback must not mutate or notify.
  a.update(fn(old) {
    a.dispose()
    old + 5
  })
  assert_false(a.is_alive())
  assert_eq(a.peek(), 10)
  assert_eq(hits.val, 0)
  assert_eq(rt.diagnostics().active_edges, 0)
  assert_diagnostics_consistent(rt)

  rt.dispose_effect_internal(eff)
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: computed slot recycling, closure clearing, generation guard, and eval_scope hygiene" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 10)
  let c1_runs = Ref(0)
  let c1_cleanups = Ref(0)

  let c1 = Computed::new(rt, fn() {
    c1_runs.val += 1
    rt.on_cleanup(fn() { c1_cleanups.val += 1 })
    a.get() * 2
  })
  let c1_id = c1.id()
  assert_eq(c1.get(), 20)
  assert_eq(c1_runs.val, 1)
  assert_eq(rt.diagnostics().active_computeds, 1)
  assert_eq(rt.diagnostics().created_computeds, 1)
  assert_eq(rt.diagnostics().active_scopes, 1)
  assert_eq(rt.diagnostics().active_edges, 1)
  assert_diagnostics_consistent(rt)

  // Dispose c1: slot closures must be None, eval_scope disposed, cleanup ran once
  c1.dispose()
  assert_false(c1.is_alive())
  assert_eq(c1_cleanups.val, 1)
  assert_true(rt.signals[c1_id.index()].eval_fn is None)
  assert_true(rt.signals[c1_id.index()].scheduler is None)
  assert_eq(rt.signals[c1_id.index()].eval_scope, None)
  assert_eq(rt.diagnostics().active_computeds, 0)
  assert_eq(rt.diagnostics().active_scopes, 0)
  assert_eq(rt.diagnostics().active_edges, 0)
  assert_diagnostics_consistent(rt)

  // Re-allocate a Computed: must recycle c1's slot index with incremented gen
  let c2_runs = Ref(0)
  let c2 = Computed::new(rt, fn() {
    c2_runs.val += 1
    a.get() + 5
  })
  let c2_id = c2.id()
  assert_eq(c2_id.index(), c1_id.index())
  assert_eq(c2_id.gen(), c1_id.gen() + 1)
  assert_true(c1_id != c2_id)
  assert_eq(c2.get(), 15)

  // Stale c1 handle operations must never touch c2 or create edges
  c1.dispose()
  assert_true(c2.is_alive())
  assert_eq(c1.get(), 20)
  assert_eq(c1.peek(), 20)
  assert_eq(c1.raw(), 20)
  a.set(20)
  assert_eq(c1_runs.val, 1)
  assert_eq(c2_runs.val, 2)
  assert_eq(c2.get(), 25)
  assert_diagnostics_consistent(rt)

  c2.dispose()
  a.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: computed dynamic branch pruning and diagnostics reconciliation" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let runs = Ref(0)

  rt.with_scope(root, () => {
    let cond = Atom::new(rt, true)
    let left = Atom::new(rt, 1)
    let right = Atom::new(rt, 100)
    let c = Computed::new(rt, fn() {
      runs.val += 1
      if cond.get() {
        left.get()
      } else {
        right.get()
      }
    })

    assert_eq(c.get(), 1)
    assert_eq(runs.val, 1)
    assert_eq(rt.diagnostics().active_edges, 2)
    assert_diagnostics_consistent(rt)

    // Unread `right` has no edge
    right.set(200)
    assert_eq(runs.val, 1)
    assert_eq(rt.diagnostics().active_edges, 2)
    assert_diagnostics_consistent(rt)

    // Switch branch: `left` edge pruned immediately, `right` edge added
    cond.set(false)
    assert_eq(c.get(), 200)
    assert_eq(runs.val, 2)
    assert_eq(rt.diagnostics().active_edges, 2)
    assert_eq(rt.signals[left.id().unwrap().index()].subscribers.length(), 0)
    assert_eq(rt.signals[right.id().unwrap().index()].subscribers.length(), 1)
    assert_diagnostics_consistent(rt)

    // Old dep `left` triggers 0 recomputations
    left.set(999)
    assert_eq(runs.val, 2)
    assert_diagnostics_consistent(rt)

    // Switch to zero-extra-dep branch (only `cond`)
    let extra = Atom::new(rt, true)
    let c2 = Computed::new(rt, fn() {
      if extra.get() {
        left.get() + right.get()
      } else {
        0
      }
    })
    assert_eq(c2.get(), 1199)
    assert_eq(rt.diagnostics().active_edges, 5)
    assert_diagnostics_consistent(rt)

    extra.set(false)
    assert_eq(c2.get(), 0)
    assert_eq(rt.diagnostics().active_edges, 3)
    assert_diagnostics_consistent(rt)
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: computed self-disposal in cleanup and re-entrant allocation during dispose" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let c_ref : Ref[Computed[Int32]?] = Ref(None)
  let runs = Ref(0)
  let spawned : Ref[Computed[Int32]?] = Ref(None)

  let c = Computed::new(rt, fn() {
    runs.val += 1
    let v = a.get()
    rt.on_cleanup(fn() {
      // Self-dispose during recompute cleanup and allocate a new Computed
      match c_ref.val {
        Some(self_c) => self_c.dispose()
        None => ()
      }
      if spawned.val is None {
        spawned.val = Some(Computed::new(rt, fn() { a.get() + 100 }))
      }
    })
    v * 10
  })
  c_ref.val = Some(c)
  assert_eq(c.get(), 10)
  assert_eq(runs.val, 1)
  assert_diagnostics_consistent(rt)

  // Updating `a` triggers cleanup which disposes `c`; `c` must NOT recompute
  // and `spawned` must NOT alias `c`'s slot while `c` is disposing.
  a.set(2)
  assert_false(c.is_alive())
  assert_eq(runs.val, 1)
  let s = spawned.val.unwrap()
  assert_true(s.is_alive())
  assert_eq(s.get(), 102)
  assert_diagnostics_consistent(rt)

  s.dispose()
  a.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: computed wave propagation with early cutoff and whitebox effect subscribers" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let eff_hits = Ref(0)

  rt.with_scope(root, () => {
    let a = Atom::new(rt, 1)
    let parity = Computed::new(rt, fn() { a.get() % 2 })
    let eff = wb_alloc_effect(rt, fn() { eff_hits.val += 1 })
    wb_with_tracking_effect(rt, eff, fn() { ignore(parity.get()) })
    assert_eq(rt.diagnostics().active_edges, 2)
    assert_diagnostics_consistent(rt)

    // Parity unchanged (1 -> 3): effect must NOT fire (early cutoff)
    a.set(3)
    assert_eq(eff_hits.val, 0)
    assert_diagnostics_consistent(rt)

    // Parity changes (3 -> 4): effect fires once
    a.set(4)
    assert_eq(eff_hits.val, 1)
    assert_diagnostics_consistent(rt)
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: cycle detection error leaves runtime stacks and wave state clean" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let caught : Array[SignalId] = []

  rt.with_scope(root, () => {
    let trigger = Atom::new(rt, false)
    let c_ref : Ref[Computed[Int32]?] = Ref(None)
    let c = Computed::new(rt, fn() {
      if trigger.get() {
        match c_ref.val {
          Some(self_c) =>
            self_c.try_get() catch {
              CoreError::CyclicDependency(id) => {
                caught.push(id)
                -1
              }
            }
          None => 0
        }
      } else {
        7
      }
    })
    c_ref.val = Some(c)
    assert_eq(c.get(), 7)
    assert_diagnostics_consistent(rt)

    trigger.set(true)
    assert_eq(c.get(), -1)
    assert_eq(caught, [c.id()])
    assert_eq(rt.eval_stack.length(), 0)
    assert_eq(rt.tracking_stack.length(), 0)
    assert_eq(rt.scope_stack.length(), 1)
    assert_diagnostics_consistent(rt)

    // Subsequent normal computation still works cleanly
    trigger.set(false)
    assert_eq(c.get(), 7)
    assert_diagnostics_consistent(rt)
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: mid-wave downstream disposal and dynamic pull with early cutoff" {
  let rt = Runtime::new()
  let root = rt.create_scope()

  rt.with_scope(root, () => {
    // 1. Dynamic pull with early cutoff:
    //    `c` pops before `x -> b`, dynamically pulls `b`, `x` is unchanged => `b` skipped (0 runs)!
    let a = Atom::new(rt, 1)
    let x_runs = Ref(0)
    let b_runs = Ref(0)
    let b_ref : Ref[Computed[Int32]?] = Ref(None)

    let c = Computed::new(rt, fn() {
      let av = a.get()
      if av >= 3 {
        av + b_ref.val.unwrap().get()
      } else {
        av
      }
    })
    let x = Computed::new(rt, fn() {
      x_runs.val += 1
      a.get() % 2
    })
    let b = Computed::new(rt, fn() {
      b_runs.val += 1
      x.get() * 100
    })
    b_ref.val = Some(b)

    assert_eq(c.get(), 1)
    assert_eq(x_runs.val, 1)
    assert_eq(b_runs.val, 1)

    // a: 1 -> 3: x stays 1 (unchanged), c pulls b -> b pulls x -> x early-cutoffs -> b runs 0 times!
    a.set(3)
    assert_eq(x_runs.val, 2)
    assert_eq(b_runs.val, 1)
    assert_eq(c.get(), 103)
    assert_diagnostics_consistent(rt)

    // 2. Mid-wave disposal of a downstream Computed inside an upstream Computed
    let trigger = Atom::new(rt, 0)
    let victim_runs = Ref(0)
    let victim_cleanups = Ref(0)
    let victim_ref : Ref[Computed[Int32]?] = Ref(None)

    let killer = Computed::new(rt, fn() {
      let v = trigger.get()
      if v == 1 {
        match victim_ref.val {
          Some(vic) => vic.dispose()
          None => ()
        }
      }
      v * 2
    })
    let victim = Computed::new(rt, fn() {
      victim_runs.val += 1
      rt.on_cleanup(fn() { victim_cleanups.val += 1 })
      killer.get() + trigger.get()
    })
    victim_ref.val = Some(victim)

    assert_eq(victim.get(), 0)
    assert_eq(victim_runs.val, 1)
    assert_diagnostics_consistent(rt)

    // Trigger wave: killer disposes victim mid-wave; victim must NOT re-evaluate
    trigger.set(1)
    assert_false(victim.is_alive())
    assert_eq(victim_runs.val, 1)
    assert_eq(victim_cleanups.val, 1)
    assert_eq(killer.get(), 2)
    assert_diagnostics_consistent(rt)

    // 3. Multi-wave cascading atom write during flush
    let src = Atom::new(rt, 1)
    let mirror = Atom::new(rt, 0)
    let downstream_runs = Ref(0)
    let writer = Computed::new(rt, fn() {
      let v = src.get()
      mirror.set(v * 10)
      v
    })
    let follower = Computed::new(rt, fn() {
      downstream_runs.val += 1
      mirror.get() + 1
    })
    assert_eq(writer.get(), 1)
    assert_eq(follower.get(), 11)
    assert_eq(downstream_runs.val, 1)

    src.set(5)
    assert_eq(writer.get(), 5)
    assert_eq(mirror.get(), 50)
    assert_eq(follower.get(), 51)
    assert_eq(downstream_runs.val, 2)
    assert_diagnostics_consistent(rt)
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-01 mid-wave intermediate computed disposal preserves downstream and invariants" {
  let rt = Runtime::new()
  let root = rt.create_scope()

  rt.with_scope(root, () => {
    // 1. Sibling disposes mid (a -> {killer, mid, leaf}, mid -> leaf) + slot reuse in same wave
    let a = Atom::new(rt, 1)
    let mid_ref : Ref[Computed[Int32]?] = Ref(None)
    let recycled_ref : Ref[Computed[Int32]?] = Ref(None)
    let leaf_runs = Ref(0)

    let killer = Computed::new(rt, fn() {
      let v = a.get()
      if v == 2 {
        match mid_ref.val {
          Some(m) => m.dispose()
          None => ()
        }
        // Immediately recycle mid's slot in the same wave
        if recycled_ref.val is None {
          recycled_ref.val = Some(Computed::new(rt, fn() { a.get() + 50 }))
        }
      }
      v
    })
    let mid = Computed::new(rt, fn() { a.get() * 10 })
    mid_ref.val = Some(mid)
    let leaf = Computed::new(rt, fn() {
      leaf_runs.val += 1
      let av = a.get()
      if mid.is_alive() {
        av + mid.get()
      } else {
        av
      }
    })

    assert_eq(killer.get(), 1)
    assert_eq(leaf.get(), 11)
    assert_eq(leaf_runs.val, 1)
    assert_diagnostics_consistent(rt)

    a.set(2)
    assert_false(mid.is_alive())
    assert_eq(leaf_runs.val, 2)
    assert_eq(leaf.get(), 2)
    let recycled = recycled_ref.val.unwrap()
    assert_true(recycled.is_alive())
    assert_eq(recycled.get(), 52)
    assert_diagnostics_consistent(rt)

    // 2. Intermediate mid self-disposes inside on_cleanup with live multi-hop downstream
    //    b -> mid2 -> hop1(Check) -> hop2(Dirty, also reads b)
    //    mid2 -> sched_child(QueueScheduler) must NOT be falsely scheduled!
    let b = Atom::new(rt, 1)
    let q = QueueScheduler::new()
    let mid2_ref : Ref[Computed[Int32]?] = Ref(None)
    let hop1_runs = Ref(0)
    let hop2_runs = Ref(0)
    let sched_runs = Ref(0)

    let mid2 = Computed::new(rt, fn() {
      let v = b.get()
      rt.on_cleanup(fn() {
        match mid2_ref.val {
          Some(m) => m.dispose()
          None => ()
        }
      })
      v * 100
    })
    mid2_ref.val = Some(mid2)
    let hop1 = Computed::new(rt, fn() {
      hop1_runs.val += 1
      mid2.get() + 1
    })
    let hop2 = Computed::new(rt, fn() {
      hop2_runs.val += 1
      b.get() + hop1.get()
    })
    let sched_child = Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        sched_runs.val += 1
        mid2.get() + 5
      },
    )

    assert_eq(hop1.get(), 101)
    assert_eq(hop2.get(), 102)
    assert_eq(sched_child.get(), 105)
    assert_eq(q.pending_count(), 0)
    assert_diagnostics_consistent(rt)

    // b.set(2): mid2 self-disposes in on_cleanup without changing value;
    // hop1 stays Check (0 runs, early cutoff), hop2 is Dirty and MUST recompute!
    // sched_child MUST NOT be scheduled!
    b.set(2)
    assert_false(mid2.is_alive())
    assert_eq(hop1_runs.val, 1)
    assert_eq(hop2_runs.val, 2)
    assert_eq(hop2.get(), 2 + 101)
    assert_eq(q.pending_count(), 0)
    q.flush()
    assert_eq(sched_runs.val, 1)
    assert_diagnostics_consistent(rt)

    // 3. Parent OwnerScope::dispose() cascades mid3 disposal mid-wave with live outside leaf
    let c = Atom::new(rt, 1)
    let child_scope = rt.create_scope()
    let mut mid3_opt : Computed[Int32]? = None
    child_scope.with_scope(fn() {
      mid3_opt = Some(Computed::new(rt, fn() { c.get() * 10 }))
    })
    let mid3 = mid3_opt.unwrap()
    let scope_killer = Computed::new(rt, fn() {
      let v = c.get()
      if v == 2 {
        child_scope.dispose()
      }
      v
    })
    let outside_runs = Ref(0)
    let outside_leaf = Computed::new(rt, fn() {
      outside_runs.val += 1
      let cv = c.get()
      if mid3.is_alive() {
        cv + mid3.get()
      } else {
        cv * 3
      }
    })

    assert_eq(scope_killer.get(), 1)
    assert_eq(outside_leaf.get(), 11)
    assert_eq(outside_runs.val, 1)
    assert_diagnostics_consistent(rt)

    c.set(2)
    assert_false(child_scope.is_alive())
    assert_false(mid3.is_alive())
    assert_eq(outside_runs.val, 2)
    assert_eq(outside_leaf.get(), 6)
    assert_diagnostics_consistent(rt)
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-02 QueueScheduler clear resets scheduling state across slot reuse" {
  let rt = Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    let q = QueueScheduler::new()
    let a = Atom::new(rt, 10)
    let runs = Ref(0)

    let c = Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        runs.val += 1
        a.get() + 50
      },
    )
    let c_id = c.id()
    assert_eq(c.get(), 60)
    assert_eq(runs.val, 1)

    a.set(20)
    assert_eq(q.pending_count(), 1)
    q.clear()
    assert_eq(q.pending_count(), 0)
    q.flush()
    assert_eq(runs.val, 1)
    assert_eq(c.get(), 60)
    assert_diagnostics_consistent(rt)

    // Subsequent write MUST re-enqueue and update on flush
    a.set(30)
    assert_eq(q.pending_count(), 1)
    q.flush()
    assert_eq(runs.val, 2)
    assert_eq(c.get(), 80)
    assert_diagnostics_consistent(rt)

    // set -> dispose -> clear -> recycle slot -> set -> flush (no generation interference)
    a.set(40)
    assert_eq(q.pending_count(), 1)
    c.dispose()
    q.clear()
    let runs2 = Ref(0)
    let c2 = Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        runs2.val += 1
        a.get() + 100
      },
    )
    assert_eq(c2.id().index(), c_id.index())
    assert_eq(c2.id().gen(), c_id.gen() + 1)
    assert_eq(c2.get(), 140)
    assert_eq(runs2.val, 1)

    a.set(45)
    assert_eq(q.pending_count(), 1)
    q.flush()
    assert_eq(runs.val, 2)
    assert_eq(runs2.val, 2)
    assert_eq(c2.get(), 145)
    assert_diagnostics_consistent(rt)
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-03 acyclic dynamic direction reversal keeps eval_stack and diagnostics clean" {
  let rt = Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // Order [x, b]: c is Check depending on [x, b]; x changes -> c turns Dirty and drops b
    let flag = Atom::new(rt, false)
    let c_ref : Ref[Computed[Int32]?] = Ref(None)
    let a = Computed::new(rt, fn() {
      if flag.get() {
        c_ref.val.unwrap().get() + 1
      } else {
        10
      }
    })
    let b = Computed::new(rt, fn() { a.get() + 1 })
    let x = Computed::new(rt, fn() { if flag.get() { 2 } else { 1 } })
    let c = Computed::new(rt, fn() { if x.get() == 1 { b.get() } else { 99 } })
    c_ref.val = Some(c)

    assert_eq(a.get(), 10)
    assert_eq(b.get(), 11)
    assert_eq(c.get(), 11)
    assert_diagnostics_consistent(rt)

    flag.set(true)
    assert_eq(x.get(), 2)
    assert_eq(c.get(), 99)
    assert_eq(a.get(), 100)
    assert_eq(b.get(), 101)
    assert_diagnostics_consistent(rt)

    // Reverse back to false cleanly
    flag.set(false)
    assert_eq(x.get(), 1)
    assert_eq(a.get(), 10)
    assert_eq(b.get(), 11)
    assert_eq(c.get(), 11)
    assert_diagnostics_consistent(rt)
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-04 scheduled computed re-dirtied during flush converges and stays consistent" {
  let rt = Runtime::new()
  let root = rt.create_scope()

  rt.with_scope(root, () => {
    // 1. Getter mutates own upstream Atom during QueueScheduler::flush()
    let q = QueueScheduler::new()
    let a = Atom::new(rt, 1)
    let runs = Ref(0)
    let c = Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q,
      fn(_ctx) {
        runs.val += 1
        let v = a.get()
        if v == 2 {
          a.set(3)
        }
        v * 10
      },
    )
    assert_eq(c.get(), 10)
    assert_eq(runs.val, 1)

    a.set(2)
    assert_eq(q.pending_count(), 1)
    q.flush()
    assert_eq(q.pending_count(), 0)
    assert_eq(c.get(), 30)
    assert_eq(runs.val, 3)
    assert_diagnostics_consistent(rt)

    // 2. clear() followed by same-callback rewrite of shared upstream during flush()
    let q2 = QueueScheduler::new()
    let s = Atom::new(rt, 1)
    let c1_runs = Ref(0)
    let c2_runs = Ref(0)
    let c1 = Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q2,
      fn(_ctx) {
        c1_runs.val += 1
        let v = s.get()
        if v == 2 {
          q2.clear()
          s.set(3)
        }
        v
      },
    )
    let c2 = Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q2,
      fn(_ctx) {
        c2_runs.val += 1
        s.get() * 10
      },
    )
    assert_eq(c1.get(), 1)
    assert_eq(c2.get(), 10)

    s.set(2)
    q2.flush()
    assert_eq(q2.pending_count(), 0)
    assert_eq(c1.get(), 3)
    assert_eq(c2.get(), 30)
    assert_eq(c2_runs.val, 2)
    assert_diagnostics_consistent(rt)

    // 3. on_cleanup mutates own upstream Atom during flush()
    let q3 = QueueScheduler::new()
    let b = Atom::new(rt, 1)
    let c3_runs = Ref(0)
    let c3 = Computed::new_with_options(
      rt,
      eq=fn(x, y) { x == y },
      scheduler=q3,
      fn(ctx) {
        c3_runs.val += 1
        let v = b.get()
        ctx.on_cleanup(fn() { if v == 1 { b.set(3) } })
        v * 10
      },
    )
    assert_eq(c3.get(), 10)
    b.set(2)
    q3.flush()
    assert_eq(q3.pending_count(), 0)
    assert_eq(c3.get(), 30)
    assert_diagnostics_consistent(rt)
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-05 scope dispose never resurrects owned computeds across cleanups" {
  let rt = Runtime::new()
  let ext = Atom::new(rt, 1)

  // 1. Single computed whose on_cleanup writes external Atom
  let scope1 = rt.create_scope()
  let runs1 = Ref(0)
  let cleanups1 = Ref(0)
  let c1 = scope1.with_scope(fn() {
    Computed::new(rt, fn() {
      runs1.val += 1
      let v = ext.get()
      rt.on_cleanup(fn() {
        cleanups1.val += 1
        ext.set(0)
      })
      v * 10
    })
  })
  assert_eq(c1.get(), 10)
  assert_diagnostics_consistent(rt)
  scope1.dispose()
  assert_false(c1.is_alive())
  assert_eq(runs1.val, 1)
  assert_eq(cleanups1.val, 1)
  assert_eq(ext.get(), 0)
  assert_diagnostics_consistent(rt)

  // 2. Sibling computeds + parent scope.on_cleanup all writing ext during dispose
  ext.set(10)
  let scope2 = rt.create_scope()
  let s_runs_a = Ref(0)
  let s_cleanups_a = Ref(0)
  let s_runs_b = Ref(0)
  let s_cleanups_b = Ref(0)
  let mut ca_opt : Computed[Int32]? = None
  let mut cb_opt : Computed[Int32]? = None
  scope2.with_scope(fn() {
    scope2.on_cleanup(fn() { ext.set(300) })
    ca_opt = Some(
      Computed::new(rt, fn() {
        s_runs_a.val += 1
        let v = ext.get()
        rt.on_cleanup(fn() {
          s_cleanups_a.val += 1
          ext.set(100)
        })
        v + 1
      }),
    )
    cb_opt = Some(
      Computed::new(rt, fn() {
        s_runs_b.val += 1
        let v = ext.get()
        rt.on_cleanup(fn() {
          s_cleanups_b.val += 1
          ext.set(200)
        })
        v + 2
      }),
    )
  })
  assert_eq(ca_opt.unwrap().get(), 11)
  assert_eq(cb_opt.unwrap().get(), 12)
  assert_diagnostics_consistent(rt)
  scope2.dispose()
  assert_eq(s_runs_a.val, 1)
  assert_eq(s_cleanups_a.val, 1)
  assert_eq(s_runs_b.val, 1)
  assert_eq(s_cleanups_b.val, 1)
  assert_eq(ext.get(), 300)
  assert_diagnostics_consistent(rt)

  // 3. Nested scopes (outer -> inner) + nested computed inside computed
  ext.set(5)
  let outer_scope = rt.create_scope()
  let outer_c_runs = Ref(0)
  let inner_c_runs = Ref(0)
  let nested_child_runs = Ref(0)
  outer_scope.with_scope(fn() {
    ignore(
      Computed::new(rt, fn() {
        outer_c_runs.val += 1
        let v = ext.get()
        // Nested computed inside outer computed
        let nested = Computed::new(rt, fn() {
          nested_child_runs.val += 1
          let nv = ext.get()
          rt.on_cleanup(fn() { ext.set(77) })
          nv + 10
        })
        v + nested.get()
      }),
    )
    let inner_scope = rt.create_scope()
    inner_scope.with_scope(fn() {
      ignore(
        Computed::new(rt, fn() {
          inner_c_runs.val += 1
          let v = ext.get()
          rt.on_cleanup(fn() { ext.set(88) })
          v * 2
        }),
      )
    })
  })
  assert_eq(outer_c_runs.val, 1)
  assert_eq(inner_c_runs.val, 1)
  assert_eq(nested_child_runs.val, 1)
  assert_diagnostics_consistent(rt)
  outer_scope.dispose()
  assert_eq(outer_c_runs.val, 1)
  assert_eq(inner_c_runs.val, 1)
  assert_eq(nested_child_runs.val, 1)
  assert_diagnostics_consistent(rt)

  ext.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}
