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
  if !rt.is_signal_alive(sig_id) {
    return false
  }
  match sub_id.to_effect_id() {
    Some(eff_id) => {
      if !rt.is_effect_alive(eff_id) {
        return false
      }
      let removed_sub = remove_first(
        rt.signals[sig_id.index].subscribers,
        sub_id,
      )
      let removed_dep = remove_first(rt.effect_deps[eff_id.index], sig_id)
      if removed_sub || removed_dep {
        rt.active_edges -= 1
        true
      } else {
        false
      }
    }
    None => false
  }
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
  rt.tracking_stack.push(SubscriberId::from_effect(eff_id))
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
      // Parent symmetry & depth invariant
      match slot.parent {
        Some(pid) => {
          assert_true(rt.is_scope_alive(pid))
          let pslot = rt.scopes[pid.index]
          assert_true(array_contains(pslot.children, sid))
          assert_eq(slot.depth, pslot.depth + 1)
        }
        None => assert_eq(slot.depth, 0)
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

  // 2. Scan signals
  let mut live_atoms = 0
  let mut live_custom = 0
  let mut dead_signals = 0
  let mut signal_edge_sum = 0
  for i = 0; i < rt.signals.length(); i = i + 1 {
    let slot = rt.signals[i]
    let sig_id : SignalId = { index: i, gen: slot.gen, }
    if slot.alive {
      match slot.kind {
        Atom => live_atoms += 1
        Custom => live_custom += 1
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
        match sub.to_effect_id() {
          Some(eff_id) => {
            assert_true(rt.is_effect_alive(eff_id))
            assert_true(array_contains(rt.effect_deps[eff_id.index], sig_id))
          }
          None => fail("unexpected subscriber kind in M-01")
        }
      }
    } else {
      dead_signals += 1
      assert_eq(slot.owner, None)
      assert_eq(slot.subscribers.length(), 0)
    }
  }
  assert_eq(snap.active_atoms, live_atoms)
  assert_eq(snap.active_computeds, 0)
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
      assert_true(rt.effect_on_notify[i] is Some(_))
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

  // 4. Edge counter consistency
  assert_eq(signal_edge_sum, effect_edge_sum)
  assert_eq(snap.active_edges, signal_edge_sum)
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
