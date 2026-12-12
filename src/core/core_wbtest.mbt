///|
priv suberror TestWbError {
  Boom
}

///|
fn[T : Eq] array_contains(arr : Array[T], target : T) -> Bool {
  for i = 0; i < arr.length(); i = i + 1 {
    if arr[i] == target {
      return true
    }
  }
  false
}

///|
fn wb_sub0_kind(slot : SignalSlot) -> Int32 {
  if (slot.flags & SIG_FLAG_SUB0_EFFECT) != 0 {
    SUBSCRIBER_KIND_EFFECT
  } else {
    SUBSCRIBER_KIND_COMPUTED
  }
}

///|
priv struct SubscriberId {
  kind : Int32
  index : Int32
  gen : Int32
}

///|
fn SubscriberId::from_computed(id : SignalId) -> SubscriberId {
  { kind: SUBSCRIBER_KIND_COMPUTED, index: id.index, gen: id.gen, }
}

///|
fn SubscriberId::from_effect(id : EffectId) -> SubscriberId {
  { kind: SUBSCRIBER_KIND_EFFECT, index: id.index, gen: id.gen, }
}

///|
fn wb_signal_subs_snapshot(slot : SignalSlot) -> Array[SubscriberId] {
  if slot.sub_len == 0 {
    []
  } else if slot.sub_len == 1 {
    [{ kind: wb_sub0_kind(slot), index: slot.sub0_index, gen: slot.sub0_gen, }]
  } else {
    match slot.sub_buf {
      Some(a) => {
        let res : Array[SubscriberId] = []
        for i = 0; i < a.length(); i = i + 3 {
          let enc = a[i]
          let gen = a[i + 1]
          if enc < 0 {
            res.push({ kind: SUBSCRIBER_KIND_EFFECT, index: -1 - enc, gen, })
          } else {
            res.push({ kind: SUBSCRIBER_KIND_COMPUTED, index: enc, gen, })
          }
        }
        res
      }
      None => []
    }
  }
}

///|
fn wb_signal_deps_snapshot(slot : SignalSlot) -> Array[SignalId] {
  match slot.comp {
    None => []
    Some(c) =>
      if c.dep_len == 0 {
        []
      } else if c.dep_len == 1 {
        [{ index: c.dep0_index, gen: c.dep0_gen, }]
      } else {
        match c.dep_buf {
          Some(a) => {
            let res : Array[SignalId] = []
            for i = 0; i < a.length(); i = i + 3 {
              res.push({ index: a[i], gen: a[i + 1], })
            }
            res
          }
          None => []
        }
      }
  }
}

///|
fn wb_effect_deps_snapshot(slot : EffectSlot) -> Array[SignalId] {
  if slot.dep_len == 0 {
    []
  } else if slot.dep_len == 1 {
    [{ index: slot.dep0_index, gen: slot.dep0_gen, }]
  } else {
    match slot.dep_buf {
      Some(a) => {
        let res : Array[SignalId] = []
        for i = 0; i < a.length(); i = i + 3 {
          res.push({ index: a[i], gen: a[i + 1], })
        }
        res
      }
      None => []
    }
  }
}

///|
fn wb_wave_children_len(slot : SignalSlot) -> Int32 {
  match slot.comp {
    Some(c) =>
      match c.wave_children {
        Some(wc) => wc.length() >> 1
        None => 0
      }
    None => 0
  }
}

///|
fn wb_scope_children_contains(slot : ScopeSlot, target : ScopeId) -> Bool {
  match slot.children {
    Some(a) => {
      for i = 0; i < a.length(); i = i + 2 {
        if a[i] == target.index && a[i + 1] == target.gen {
          return true
        }
      }
      false
    }
    None => false
  }
}

///|
fn wb_scope_owns_signal(slot : ScopeSlot, target : SignalId) -> Bool {
  if slot.sig0_idx >= 0 {
    slot.sig0_idx == target.index && slot.sig0_gen == target.gen
  } else if slot.sig0_idx == -2 {
    match slot.owned_signals {
      Some(a) => {
        for i = 0; i < a.length(); i = i + 2 {
          if a[i] == target.index && a[i + 1] == target.gen {
            return true
          }
        }
        false
      }
      None => false
    }
  } else {
    false
  }
}

///|
fn wb_scope_owns_effect(slot : ScopeSlot, target : EffectId) -> Bool {
  if slot.eff0_idx >= 0 {
    slot.eff0_idx == target.index && slot.eff0_gen == target.gen
  } else if slot.eff0_idx == -2 {
    match slot.owned_effects {
      Some(a) => {
        for i = 0; i < a.length(); i = i + 2 {
          if a[i] == target.index && a[i + 1] == target.gen {
            return true
          }
        }
        false
      }
      None => false
    }
  } else {
    false
  }
}

///|
fn wb_scope_owned_sig_count(slot : ScopeSlot) -> Int32 {
  if slot.sig0_idx >= 0 {
    1
  } else if slot.sig0_idx == -2 {
    match slot.owned_signals {
      Some(a) => a.length() >> 1
      None => 0
    }
  } else {
    0
  }
}

///|
fn wb_scope_owned_eff_count(slot : ScopeSlot) -> Int32 {
  if slot.eff0_idx >= 0 {
    1
  } else if slot.eff0_idx == -2 {
    match slot.owned_effects {
      Some(a) => a.length() >> 1
      None => 0
    }
  } else {
    0
  }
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
  let sig_slot = rt.signals[sig_id.index]
  if sub_id.kind == SUBSCRIBER_KIND_COMPUTED {
    let comp_id : SignalId = { index: sub_id.index, gen: sub_id.gen, }
    if !rt.is_signal_alive(comp_id) {
      return false
    }
    let comp_slot = rt.signals[comp_id.index]
    let comp = match comp_slot.comp {
      Some(c) => c
      None => return false
    }
    if comp.dep_len == 1 {
      if comp.dep0_index == sig_id.index && comp.dep0_gen == sig_id.gen {
        let sub_pos = comp.dep0_sub_pos
        rt.unlink_comp_dep_at(comp, 0)
        rt.unlink_sig_sub_at(sig_slot, sub_pos)
        rt.active_edges -= 1
        return true
      }
      return false
    }
    match comp.dep_buf {
      Some(deps) =>
        for i = 0; i < deps.length(); i = i + 3 {
          if deps[i] == sig_id.index && deps[i + 1] == sig_id.gen {
            let sub_pos = deps[i + 2]
            rt.unlink_comp_dep_at(comp, i / 3)
            rt.unlink_sig_sub_at(sig_slot, sub_pos)
            rt.active_edges -= 1
            return true
          }
        }
      None => ()
    }
    false
  } else {
    let eff_id : EffectId = { index: sub_id.index, gen: sub_id.gen, }
    if !rt.is_effect_alive(eff_id) {
      return false
    }
    let eff_slot = rt.effects[eff_id.index]
    if eff_slot.dep_len == 1 {
      if eff_slot.dep0_index == sig_id.index && eff_slot.dep0_gen == sig_id.gen {
        let sub_pos = eff_slot.dep0_sub_pos
        rt.unlink_eff_dep_at(eff_slot, 0)
        rt.unlink_sig_sub_at(sig_slot, sub_pos)
        rt.active_edges -= 1
        return true
      }
      return false
    }
    match eff_slot.dep_buf {
      Some(deps) =>
        for i = 0; i < deps.length(); i = i + 3 {
          if deps[i] == sig_id.index && deps[i + 1] == sig_id.gen {
            let sub_pos = deps[i + 2]
            rt.unlink_eff_dep_at(eff_slot, i / 3)
            rt.unlink_sig_sub_at(sig_slot, sub_pos)
            rt.active_edges -= 1
            return true
          }
        }
      None => ()
    }
    false
  }
}

///|
fn wb_alloc_effect(rt : Runtime, on_notify : () -> Unit) -> EffectId {
  rt.create_manual_effect(on_notify)
}

///|
fn wb_sub_eq(a : SubscriberId, b : SubscriberId) -> Bool {
  a.kind == b.kind && a.index == b.index && a.gen == b.gen
}

///|
fn wb_subs_contains(arr : Array[SubscriberId], target : SubscriberId) -> Bool {
  for i = 0; i < arr.length(); i = i + 1 {
    if wb_sub_eq(arr[i], target) {
      return true
    }
  }
  false
}

///|
fn wb_to_computed_id(sub : SubscriberId) -> SignalId? {
  if sub.kind == SUBSCRIBER_KIND_COMPUTED {
    Some({ index: sub.index, gen: sub.gen, })
  } else {
    None
  }
}

///|
fn wb_to_effect_id(sub : SubscriberId) -> EffectId? {
  if sub.kind == SUBSCRIBER_KIND_EFFECT {
    Some({ index: sub.index, gen: sub.gen, })
  } else {
    None
  }
}

///|
fn[T] wb_with_tracking_effect(
  rt : Runtime,
  eff_id : EffectId,
  f : () -> T raise?,
) -> T raise? {
  let st = rt.push_fast_track_raw(
    SUBSCRIBER_KIND_EFFECT,
    eff_id.index,
    eff_id.gen,
    0,
    -1,
    0,
    empty_i32_arr,
  )
  st.has_new_deps = true
  st.new_deps_buf.clear()
  st.dep_epoch = rt.next_dep_epoch()
  defer rt.pop_and_finish_fast_track(st, false)
  f()
}

///|
fn[T] wb_opt_array_len(arr : Array[T]?) -> Int32 {
  match arr {
    Some(a) => a.length()
    None => 0
  }
}

///|
/// Checks a `released_*` list: distinct in-range indices whose Arena entry is
/// the shared tombstone, and no tombstone anywhere else (in particular never
/// on the last Arena entry, which trimming truncates).
fn wb_assert_released_pool(
  released : Array[Int32],
  arena_len : Int32,
  is_tomb : (Int32) -> Bool,
) -> Unit raise {
  let seen : Array[Bool] = Array::make(arena_len, false)
  for i = 0; i < released.length(); i = i + 1 {
    let idx = released[i]
    assert_true(idx >= 0 && idx < arena_len)
    assert_false(seen[idx])
    seen[idx] = true
    assert_true(is_tomb(idx))
  }
  for idx = 0; idx < arena_len; idx = idx + 1 {
    if is_tomb(idx) {
      assert_true(seen[idx])
    }
  }
}

///|
fn wb_assert_scope_tombstone_pristine(t : ScopeSlot) -> Unit raise {
  assert_false(t.is_alive())
  assert_eq(t.gen, TOMBSTONE_GEN)
  assert_eq(t.parent_idx, -1)
  assert_eq(t.eval_owner_idx, -1)
  assert_eq(t.item_count, 0)
  assert_eq(t.sig0_idx, -1)
  assert_eq(t.eff0_idx, -1)
  assert_true(t.children is None)
  assert_true(t.cleanups is None)
  assert_true(t.owned_signals is None)
  assert_true(t.owned_effects is None)
}

///|
fn wb_assert_signal_tombstone_pristine(t : SignalSlot) -> Unit raise {
  assert_false(t.is_alive())
  assert_eq(t.gen, TOMBSTONE_GEN)
  assert_eq(t.owner_idx, -1)
  assert_eq(t.sub_len, 0)
  assert_true(t.sub_buf is None)
  assert_true(t.comp is None)
}

///|
fn wb_assert_effect_tombstone_pristine(t : EffectSlot) -> Unit raise {
  assert_false(t.is_alive())
  assert_eq(t.gen, TOMBSTONE_GEN)
  assert_eq(t.owner_idx, -1)
  assert_eq(t.dep_len, 0)
  assert_true(t.dep_buf is None)
  assert_eq(t.eval_scope_idx, -1)
  assert_true(t.on_notify is None)
  assert_true(t.scheduler is None)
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
    let child_count = wb_opt_array_len(slot.children) >> 1
    assert_eq(
      slot.item_count,
      child_count +
      wb_opt_array_len(slot.cleanups) +
      wb_scope_owned_sig_count(slot) +
      wb_scope_owned_eff_count(slot),
    )
    if slot.is_alive() {
      live_scopes += 1
      assert_false(slot.is_disposing())
      // Structural single-ownership check: distinguish Computed/Effect internal
      // eval_scopes (`eval_owner_idx >= 0`) from user OwnerScopes (`-1`).
      if slot.eval_owner_idx >= 0 {
        assert_eq(slot.parent_idx, -1)
        for s_idx = 0; s_idx < rt.scopes.length(); s_idx = s_idx + 1 {
          if rt.scopes[s_idx].is_alive() {
            assert_false(wb_scope_children_contains(rt.scopes[s_idx], sid))
          }
        }
        if (slot.flags & SCOPE_FLAG_EVAL_OWNER_EFFECT) == 0 {
          let sig_id : SignalId = {
            index: slot.eval_owner_idx,
            gen: slot.eval_owner_gen,
          }
          assert_true(rt.is_signal_alive(sig_id))
          let sslot = rt.signals[sig_id.index]
          assert_true(sslot.kind() == KIND_COMPUTED)
          assert_eq(sslot.comp.unwrap().eval_scope_idx, sid.index)
          assert_eq(sslot.comp.unwrap().eval_scope_gen, sid.gen)
          if sslot.owner_idx >= 0 {
            let oslot = rt.scopes[sslot.owner_idx]
            if oslot.is_alive() {
              assert_eq(slot.depth, oslot.depth + 1)
            }
          } else {
            assert_eq(slot.depth, 0)
          }
        } else {
          let eff_id : EffectId = {
            index: slot.eval_owner_idx,
            gen: slot.eval_owner_gen,
          }
          assert_true(rt.is_effect_alive(eff_id))
          let eslot = rt.effects[eff_id.index]
          assert_eq(eslot.eval_scope_idx, sid.index)
          assert_eq(eslot.eval_scope_gen, sid.gen)
          if eslot.owner_idx >= 0 {
            let oslot = rt.scopes[eslot.owner_idx]
            if oslot.is_alive() {
              assert_eq(slot.depth, oslot.depth + 1)
            }
          } else {
            assert_eq(slot.depth, 0)
          }
        }
      } else if slot.parent_idx >= 0 {
        let pid : ScopeId = { index: slot.parent_idx, gen: slot.parent_gen, }
        assert_true(rt.is_scope_alive(pid))
        let pslot = rt.scopes[pid.index]
        assert_true(wb_scope_children_contains(pslot, sid))
        assert_eq(slot.depth, pslot.depth + 1)
      } else {
        assert_eq(slot.depth, 0)
      }
      // Children symmetry & uniqueness (stride 2)
      match slot.children {
        Some(children) =>
          for j = 0; j < children.length(); j = j + 2 {
            let cid : ScopeId = { index: children[j], gen: children[j + 1], }
            assert_true(rt.is_scope_alive(cid))
            assert_eq(rt.scopes[cid.index].parent_idx, sid.index)
            assert_eq(rt.scopes[cid.index].parent_gen, sid.gen)
            assert_eq(rt.scopes[cid.index].parent_pos, j >> 1)
            for k = j + 2; k < children.length(); k = k + 2 {
              assert_true(
                children[k] != cid.index || children[k + 1] != cid.gen,
              )
            }
          }
        None => ()
      }
      // Owned signals symmetry (inline sig0 or stride 2)
      if slot.sig0_idx >= 0 {
        let sig_id : SignalId = { index: slot.sig0_idx, gen: slot.sig0_gen, }
        assert_true(rt.is_signal_alive(sig_id))
        assert_eq(rt.signals[sig_id.index].owner_idx, sid.index)
        assert_eq(rt.signals[sig_id.index].owner_pos, 0)
      } else if slot.sig0_idx == -2 {
        match slot.owned_signals {
          Some(osigs) =>
            for j = 0; j < osigs.length(); j = j + 2 {
              let sig_id : SignalId = { index: osigs[j], gen: osigs[j + 1], }
              assert_true(rt.is_signal_alive(sig_id))
              assert_eq(rt.signals[sig_id.index].owner_idx, sid.index)
              assert_eq(rt.signals[sig_id.index].owner_pos, j >> 1)
            }
          None => ()
        }
      }
      // Owned effects symmetry (inline eff0 or stride 2)
      if slot.eff0_idx >= 0 {
        let eff_id : EffectId = { index: slot.eff0_idx, gen: slot.eff0_gen, }
        assert_true(rt.is_effect_alive(eff_id))
        assert_eq(rt.effects[eff_id.index].owner_idx, sid.index)
        assert_eq(rt.effects[eff_id.index].owner_pos, 0)
      } else if slot.eff0_idx == -2 {
        match slot.owned_effects {
          Some(oeffs) =>
            for j = 0; j < oeffs.length(); j = j + 2 {
              let eff_id : EffectId = { index: oeffs[j], gen: oeffs[j + 1], }
              assert_true(rt.is_effect_alive(eff_id))
              assert_eq(rt.effects[eff_id.index].owner_idx, sid.index)
              assert_eq(rt.effects[eff_id.index].owner_pos, j >> 1)
            }
          None => ()
        }
      }
    } else {
      dead_scopes += 1
      assert_eq(slot.parent_idx, -1)
      assert_eq(slot.parent_pos, -1)
      assert_eq(slot.eval_owner_idx, -1)
      assert_false(slot.is_disposing())
      assert_eq(slot.depth, 0)
      assert_eq(slot.sig0_idx, -1)
      assert_eq(slot.eff0_idx, -1)
      assert_eq(wb_opt_array_len(slot.children), 0)
      assert_eq(wb_opt_array_len(slot.cleanups), 0)
      assert_eq(wb_opt_array_len(slot.owned_signals), 0)
      assert_eq(wb_opt_array_len(slot.owned_effects), 0)
    }
  }
  assert_eq(snap.active_scopes, live_scopes)
  assert_eq(rt.free_scopes.length() + rt.released_scopes.length(), dead_scopes)
  for i = 0; i < rt.free_scopes.length(); i = i + 1 {
    let idx = rt.free_scopes[i]
    assert_true(idx >= 0 && idx < rt.scopes.length())
    assert_false(rt.scopes[idx].is_alive())
    assert_false(physical_equal(rt.scopes[idx], rt.scope_tombstone))
    for j = i + 1; j < rt.free_scopes.length(); j = j + 1 {
      assert_true(rt.free_scopes[j] != idx)
    }
  }
  wb_assert_released_pool(rt.released_scopes, rt.scopes.length(), fn(idx) {
    physical_equal(rt.scopes[idx], rt.scope_tombstone)
  })
  wb_assert_scope_tombstone_pristine(rt.scope_tombstone)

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
    if slot.is_alive() {
      assert_false(slot.is_disposing())
      let skind = slot.kind()
      if skind == KIND_ATOM {
        live_atoms += 1
        assert_true(slot.comp is None)
      } else if skind == KIND_COMPUTED {
        live_computeds += 1
        let c = match slot.comp {
          Some(c) => c
          None => fail("live Computed missing ComputedData")
        }
        assert_true(c.eval_fn is Some(_))
        if c.eval_scope_idx >= 0 {
          let esid : ScopeId = {
            index: c.eval_scope_idx,
            gen: c.eval_scope_gen,
          }
          assert_true(rt.is_scope_alive(esid))
          // Structural single-ownership invariant (DEF-05): a Computed's
          // internal eval_scope must NEVER be attached as a child of any
          // OwnerScope (sole owner & disposal path is the Computed itself).
          let eslot = rt.scopes[esid.index]
          assert_true(eslot.eval_owner_idx == sig_id.index)
          assert_true(eslot.eval_owner_gen == sig_id.gen)
          assert_true((eslot.flags & SCOPE_FLAG_EVAL_OWNER_EFFECT) == 0)
          assert_eq(eslot.parent_idx, -1)
          for s_idx = 0; s_idx < rt.scopes.length(); s_idx = s_idx + 1 {
            if rt.scopes[s_idx].is_alive() {
              assert_false(wb_scope_children_contains(rt.scopes[s_idx], esid))
            }
          }
        } else {
          fail("live Computed missing eval_scope")
        }
        // Outside an active flush, wave state must be completely clean.
        if !rt.flushing {
          assert_false(c.in_wave())
          assert_false(c.wave_done())
          assert_eq(c.dirty_in_degree, 0)
          assert_eq(wb_wave_children_len(slot), 0)
          assert_false(c.evaluating())
          assert_false(c.pending_rerun())
          if c.scheduler is None {
            assert_true(c.state() == STATE_CLEAN)
            assert_false(c.scheduled())
          }
        }
        // Verify canonical inline/overflow dep representation
        if c.dep_len <= 1 {
          match c.dep_buf {
            Some(a) => assert_eq(a.length(), 0)
            None => ()
          }
        } else {
          assert_eq(c.dep_buf.unwrap().length(), c.dep_len * 3)
        }
        let self_sub = SubscriberId::from_computed(sig_id)
        let cdeps = wb_signal_deps_snapshot(slot)
        assert_eq(cdeps.length(), c.dep_len)
        computed_dep_sum += cdeps.length()
        for j = 0; j < cdeps.length(); j = j + 1 {
          let dep_id = cdeps[j]
          assert_true(dep_id != sig_id)
          for k = j + 1; k < cdeps.length(); k = k + 1 {
            assert_true(cdeps[k] != dep_id)
          }
          assert_true(rt.is_signal_alive(dep_id))
          let dslot = rt.signals[dep_id.index]
          assert_true(
            wb_subs_contains(wb_signal_subs_snapshot(dslot), self_sub),
          )
          // Verify exact back-index symmetry
          let sp = if c.dep_len == 1 {
            c.dep0_sub_pos
          } else {
            c.dep_buf.unwrap()[j * 3 + 2]
          }
          if dslot.sub_len == 1 {
            assert_eq(sp, 0)
            assert_eq(wb_sub0_kind(dslot), SUBSCRIBER_KIND_COMPUTED)
            assert_eq(dslot.sub0_index, sig_id.index)
            assert_eq(dslot.sub0_gen, sig_id.gen)
            assert_eq(dslot.sub0_dep_pos, j)
          } else {
            assert_true(sp >= 0 && sp < dslot.sub_len)
            let sb = dslot.sub_buf.unwrap()
            let sp3 = sp * 3
            assert_eq(sb[sp3], sig_id.index)
            assert_eq(sb[sp3 + 1], sig_id.gen)
            assert_eq(sb[sp3 + 2], j)
          }
        }
      } else {
        live_custom += 1
        assert_true(slot.comp is None)
      }
      if slot.owner_idx >= 0 {
        let oslot = rt.scopes[slot.owner_idx]
        assert_true(oslot.is_alive())
        assert_true(wb_scope_owns_signal(oslot, sig_id))
      }
      // Verify canonical inline/overflow subscriber representation & comp_sub_count
      if slot.sub_len <= 1 {
        match slot.sub_buf {
          Some(a) => assert_eq(a.length(), 0)
          None => ()
        }
      } else {
        assert_eq(slot.sub_buf.unwrap().length(), slot.sub_len * 3)
      }
      let subs = wb_signal_subs_snapshot(slot)
      assert_eq(subs.length(), slot.sub_len)
      let mut actual_comp_subs = 0
      signal_edge_sum += subs.length()
      for j = 0; j < subs.length(); j = j + 1 {
        let sub = subs[j]
        if sub.kind == SUBSCRIBER_KIND_COMPUTED {
          actual_comp_subs += 1
        }
        for k = j + 1; k < subs.length(); k = k + 1 {
          assert_false(wb_sub_eq(subs[k], sub))
        }
        match wb_to_computed_id(sub) {
          Some(comp_id) => {
            assert_true(rt.is_signal_alive(comp_id))
            assert_true(rt.signals[comp_id.index].kind() == KIND_COMPUTED)
            assert_true(
              array_contains(
                wb_signal_deps_snapshot(rt.signals[comp_id.index]),
                sig_id,
              ),
            )
          }
          None =>
            match wb_to_effect_id(sub) {
              Some(eff_id) => {
                assert_true(rt.is_effect_alive(eff_id))
                assert_true(
                  array_contains(
                    wb_effect_deps_snapshot(rt.effects[eff_id.index]),
                    sig_id,
                  ),
                )
              }
              None => fail("unexpected subscriber kind")
            }
        }
      }
      assert_eq(slot.comp_sub_count, actual_comp_subs)
    } else {
      dead_signals += 1
      assert_eq(slot.owner_idx, -1)
      assert_false(slot.is_disposing())
      assert_eq(slot.sub_len, 0)
      assert_eq(slot.comp_sub_count, 0)
      match slot.sub_buf {
        Some(a) => assert_eq(a.length(), 0)
        None => ()
      }
      assert_true(slot.comp is None)
    }
  }
  assert_eq(snap.active_atoms, live_atoms)
  assert_eq(snap.active_computeds, live_computeds)
  assert_eq(snap.active_custom_signals, live_custom)
  assert_eq(
    rt.free_signals.length() + rt.released_signals.length(),
    dead_signals,
  )
  for i = 0; i < rt.free_signals.length(); i = i + 1 {
    let idx = rt.free_signals[i]
    assert_true(idx >= 0 && idx < rt.signals.length())
    assert_false(rt.signals[idx].is_alive())
    assert_false(physical_equal(rt.signals[idx], rt.signal_tombstone))
    for j = i + 1; j < rt.free_signals.length(); j = j + 1 {
      assert_true(rt.free_signals[j] != idx)
    }
  }
  wb_assert_released_pool(rt.released_signals, rt.signals.length(), fn(idx) {
    physical_equal(rt.signals[idx], rt.signal_tombstone)
  })
  wb_assert_signal_tombstone_pristine(rt.signal_tombstone)

  // 3. Scan effects
  let mut live_effects = 0
  let mut dead_effects = 0
  let mut effect_edge_sum = 0
  for i = 0; i < rt.effects.length(); i = i + 1 {
    let slot = rt.effects[i]
    let eff_id : EffectId = { index: i, gen: slot.gen, }
    let sub_id = SubscriberId::from_effect(eff_id)
    if slot.is_alive() {
      live_effects += 1
      assert_false(slot.is_disposing())
      assert_false(slot.pending_dispose())
      assert_true(slot.on_notify is Some(_))
      if !rt.flushing {
        assert_false(slot.running())
        assert_false(slot.pending_rerun())
        if slot.scheduler is None {
          assert_false(slot.dirty())
          assert_false(slot.scheduled())
        }
      }
      // Structural single-ownership invariant (symmetric to DEF-05): an
      // Effect's internal eval_scope must NEVER be attached as a child of any
      // OwnerScope (sole owner & disposal path is the Effect itself).
      if slot.eval_scope_idx >= 0 {
        let esid : ScopeId = {
          index: slot.eval_scope_idx,
          gen: slot.eval_scope_gen,
        }
        assert_true(rt.is_scope_alive(esid))
        let eslot = rt.scopes[esid.index]
        assert_true(eslot.eval_owner_idx == sub_id.index)
        assert_true(eslot.eval_owner_gen == sub_id.gen)
        assert_true((eslot.flags & SCOPE_FLAG_EVAL_OWNER_EFFECT) != 0)
        assert_eq(eslot.parent_idx, -1)
        for s_idx = 0; s_idx < rt.scopes.length(); s_idx = s_idx + 1 {
          if rt.scopes[s_idx].is_alive() {
            assert_false(wb_scope_children_contains(rt.scopes[s_idx], esid))
          }
        }
      }
      if slot.owner_idx >= 0 {
        let oslot = rt.scopes[slot.owner_idx]
        assert_true(oslot.is_alive())
        assert_true(wb_scope_owns_effect(oslot, eff_id))
      }
      if slot.dep_len <= 1 {
        match slot.dep_buf {
          Some(a) => assert_eq(a.length(), 0)
          None => ()
        }
      } else {
        assert_eq(slot.dep_buf.unwrap().length(), slot.dep_len * 3)
      }
      let deps = wb_effect_deps_snapshot(slot)
      assert_eq(deps.length(), slot.dep_len)
      effect_edge_sum += deps.length()
      for j = 0; j < deps.length(); j = j + 1 {
        let sig_id = deps[j]
        for k = j + 1; k < deps.length(); k = k + 1 {
          assert_true(deps[k] != sig_id)
        }
        assert_true(rt.is_signal_alive(sig_id))
        let sslot = rt.signals[sig_id.index]
        assert_true(wb_subs_contains(wb_signal_subs_snapshot(sslot), sub_id))
        let sp = if slot.dep_len == 1 {
          slot.dep0_sub_pos
        } else {
          slot.dep_buf.unwrap()[j * 3 + 2]
        }
        if sslot.sub_len == 1 {
          assert_eq(sp, 0)
          assert_eq(wb_sub0_kind(sslot), SUBSCRIBER_KIND_EFFECT)
          assert_eq(sslot.sub0_index, eff_id.index)
          assert_eq(sslot.sub0_gen, eff_id.gen)
          assert_eq(sslot.sub0_dep_pos, j)
        } else {
          assert_true(sp >= 0 && sp < sslot.sub_len)
          let sb = sslot.sub_buf.unwrap()
          let sp3 = sp * 3
          assert_eq(sb[sp3], -1 - eff_id.index)
          assert_eq(sb[sp3 + 1], eff_id.gen)
          assert_eq(sb[sp3 + 2], j)
        }
      }
    } else {
      dead_effects += 1
      assert_eq(slot.owner_idx, -1)
      assert_false(slot.is_disposing())
      assert_eq(slot.dep_len, 0)
      match slot.dep_buf {
        Some(a) => assert_eq(a.length(), 0)
        None => ()
      }
      assert_eq(slot.eval_scope_idx, -1)
      assert_true(slot.on_notify is None)
      assert_true(slot.scheduler is None)
      assert_false(slot.dirty())
      assert_false(slot.scheduled())
      assert_eq(slot.scheduled_epoch, 0)
      assert_eq(slot.creation_seq, 0)
      assert_false(slot.pending_dispose())
      assert_eq(slot.last_eval_seq, 0)
      assert_false(slot.running())
      assert_false(slot.pending_rerun())
    }
  }
  assert_eq(snap.active_effects, live_effects)
  assert_eq(
    rt.free_effects.length() + rt.released_effects.length(),
    dead_effects,
  )
  for i = 0; i < rt.free_effects.length(); i = i + 1 {
    let idx = rt.free_effects[i]
    assert_true(idx >= 0 && idx < rt.effects.length())
    assert_false(rt.effects[idx].is_alive())
    assert_false(physical_equal(rt.effects[idx], rt.effect_tombstone))
    for j = i + 1; j < rt.free_effects.length(); j = j + 1 {
      assert_true(rt.free_effects[j] != idx)
    }
  }
  wb_assert_released_pool(rt.released_effects, rt.effects.length(), fn(idx) {
    physical_equal(rt.effects[idx], rt.effect_tombstone)
  })
  wb_assert_effect_tombstone_pristine(rt.effect_tombstone)

  // 4. Edge counter consistency & quiescent runtime stack invariants
  assert_eq(signal_edge_sum, computed_dep_sum + effect_edge_sum)
  assert_eq(snap.active_edges, signal_edge_sum)
  for i = 0; i < rt.scope_frame_pool.length(); i = i + 1 {
    let f = rt.scope_frame_pool[i]
    assert_eq(f.scope_idx, -1)
    assert_eq(f.paused, 0)
  }
  if !rt.flushing {
    assert_eq(rt.tracking_stack.length(), 0)
    assert_eq(rt.eval_stack.length(), 0)
    assert_eq(rt.active_ready_queue.length(), 0)
    assert_eq(rt.active_scheduled_queue.length(), 0)
    assert_eq(rt.active_wave_effects.length(), 0)
    assert_eq(rt.active_wave_effect_gens.length(), 0)
    assert_eq(rt.wave_roots.length(), 0)
    assert_eq(rt.dirty_effects_buf.length(), 0)
    assert_eq(rt.dirty_effect_gens_buf.length(), 0)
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
  rt.dispose_effect(e1)
  assert_false(rt.is_effect_alive(e1))
  assert_true(rt.effects[0].on_notify is None)

  let e2 = wb_alloc_effect(rt, fn() { count2.val += 1 })
  assert_eq(e2.index(), 0)
  assert_eq(e2.gen(), 2)
  assert_true(e1 != e2)

  // Stale e1 disposal must not affect e2
  rt.dispose_effect(e1)
  assert_true(rt.is_effect_alive(e2))

  // Out-of-bounds forged IDs safely rejected
  assert_false(rt.is_scope_alive({ index: -1, gen: 1, }))
  assert_false(rt.is_scope_alive({ index: 99, gen: 1, }))
  assert_false(rt.is_signal_alive({ index: -1, gen: 1, }))
  assert_false(rt.is_signal_alive({ index: 99, gen: 1, }))
  assert_false(rt.is_effect_alive({ index: -1, gen: 1, }))
  assert_false(rt.is_effect_alive({ index: 99, gen: 1, }))

  // Clean up everything
  rt.dispose_effect(e2)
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
  assert_eq(rt.effects[eff.index()].dep_len, 1)
  assert_diagnostics_consistent(rt)

  // Dispose `eff` while `b` is still alive
  rt.dispose_effect(eff)
  assert_eq(rt.diagnostics().active_edges, 0)
  assert_eq(rt.signals[b.id().unwrap().index()].sub_len, 0)
  assert_true(rt.effects[eff.index()].on_notify is None)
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
      Some(id) => rt.dispose_effect(id)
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

  rt.dispose_effect(eff2)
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

  rt.dispose_effect(eff)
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

  // Dispose c1: slot comp must be None, eval_scope disposed, cleanup ran once
  c1.dispose()
  assert_false(c1.is_alive())
  assert_eq(c1_cleanups.val, 1)
  assert_true(rt.signals[c1_id.index()].comp is None)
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
    assert_eq(rt.signals[left.id().unwrap().index()].sub_len, 0)
    assert_eq(rt.signals[right.id().unwrap().index()].sub_len, 1)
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

///|
test "wb: DEF-06 disposing scope on stack rejects new nodes and cleanups" {
  let rt = Runtime::new()
  let ext = Atom::new(rt, 1)

  // Scenarios 1-3: child1.with_scope(fn() { parent.dispose() }) where sibling
  // child2.on_cleanup reads current_scope(), registers cleanups, and creates
  // OwnerScope, Atom, Computed, and autorun.
  let parent = rt.create_scope()
  let mut child1_opt : OwnerScope? = None
  let mut child2_opt : OwnerScope? = None
  parent.with_scope(fn() {
    child1_opt = Some(rt.create_scope())
    child2_opt = Some(rt.create_scope())
  })
  let child1 = child1_opt.unwrap()
  let child2 = child2_opt.unwrap()

  let sneaky1_runs = Ref(0)
  let sneaky2_runs = Ref(0)
  let sneaky_eff_runs = Ref(0)
  let sneaky1_opt : Ref[Computed[Int32]?] = Ref(None)
  let sneaky2_opt : Ref[Computed[Int32]?] = Ref(None)
  let sneaky_scope_opt : Ref[OwnerScope?] = Ref(None)
  let sneaky_atom_opt : Ref[Atom[Int32]?] = Ref(None)
  let sneaky_eff_opt : Ref[EffectHandle?] = Ref(None)
  let observed_current : Ref[ScopeId?] = Ref(Some(parent.id()))
  let late_cleanup_ran = Ref(false)

  child2.on_cleanup(fn() {
    observed_current.val = rt.current_scope()
    rt.on_cleanup(fn() { late_cleanup_ran.val = true })
    child1.on_cleanup(fn() { late_cleanup_ran.val = true })
    sneaky_scope_opt.val = Some(rt.create_scope())
    sneaky_atom_opt.val = Some(Atom::new(rt, 99))
    sneaky1_opt.val = Some(
      Computed::new(rt, fn() {
        sneaky1_runs.val += 1
        let v = ext.get()
        rt.on_cleanup(fn() { ext.set(v + 10) })
        v
      }),
    )
    sneaky2_opt.val = Some(
      Computed::new(rt, fn() {
        sneaky2_runs.val += 1
        let v = ext.get()
        rt.on_cleanup(fn() { ext.set(v + 20) })
        v
      }),
    )
    sneaky_eff_opt.val = Some(
      autorun(rt, fn() {
        sneaky_eff_runs.val += 1
        let v = ext.get()
        rt.on_cleanup(fn() { ext.set(v + 30) })
      }),
    )
  })

  child1.with_scope(fn() { parent.dispose() })

  assert_eq(observed_current.val, None)
  assert_false(late_cleanup_ran.val)
  assert_eq(sneaky1_runs.val, 1)
  assert_eq(sneaky2_runs.val, 1)
  assert_eq(sneaky_eff_runs.val, 1)

  // All nodes created while child1 was disposing are detached (not attached to child1)
  let s_scope = sneaky_scope_opt.val.unwrap()
  let s_atom = sneaky_atom_opt.val.unwrap()
  let s1 = sneaky1_opt.val.unwrap()
  let s2 = sneaky2_opt.val.unwrap()
  let s_eff = sneaky_eff_opt.val.unwrap()
  assert_true(s_scope.is_alive())
  assert_true(s_atom.is_alive())
  assert_true(s1.is_alive())
  assert_true(s2.is_alive())
  assert_true(s_eff.is_alive())
  s_scope.dispose()
  s_atom.dispose()
  s1.dispose()
  s2.dispose()
  s_eff.dispose()
  assert_diagnostics_consistent(rt)

  // Scenarios 4 & 5: Explicit child1.with_scope(...) when child1.disposing == true,
  // and TrackContext::on_cleanup on Computed & autorun when eval_scope.disposing == true.
  let parent2 = rt.create_scope()
  let mut c1_opt : OwnerScope? = None
  let mut c2_opt : OwnerScope? = None
  let comp_ctx_ref : Ref[TrackContext?] = Ref(None)
  let eff_ctx_ref : Ref[TrackContext?] = Ref(None)
  let detached_in_with_scope : Ref[Atom[Int32]?] = Ref(None)
  let explicit_ws_current : Ref[ScopeId?] = Ref(Some(parent2.id()))
  let late_ctx_cleanup_ran = Ref(false)

  parent2.with_scope(fn() {
    let c1 = rt.create_scope()
    c1_opt = Some(c1)
    c1.with_scope(fn() {
      ignore(
        Computed::new_with_options(rt, eq=fn(a, b) { a == b }, fn(ctx) {
          comp_ctx_ref.val = Some(ctx)
          ext.get()
        }),
      )
      ignore(
        autorun_with_options(rt, fn(ctx) {
          eff_ctx_ref.val = Some(ctx)
          ignore(ext.get())
        }),
      )
    })
    let c2 = rt.create_scope()
    c2_opt = Some(c2)
  })
  let p2_c1 = c1_opt.unwrap()
  let p2_c2 = c2_opt.unwrap()
  p2_c2.on_cleanup(fn() {
    // Calling with_scope on disposing p2_c1 must NOT bind or attach anything
    p2_c1.with_scope(fn() {
      explicit_ws_current.val = rt.current_scope()
      rt.on_cleanup(fn() { late_ctx_cleanup_ran.val = true })
      detached_in_with_scope.val = Some(Atom::new(rt, 7))
    })
    // Calling TrackContext::on_cleanup on disposing eval_scopes must be ignored
    match comp_ctx_ref.val {
      Some(ctx) => ctx.on_cleanup(fn() { late_ctx_cleanup_ran.val = true })
      None => ()
    }
    match eff_ctx_ref.val {
      Some(ctx) => ctx.on_cleanup(fn() { late_ctx_cleanup_ran.val = true })
      None => ()
    }
  })

  parent2.dispose()
  assert_eq(explicit_ws_current.val, None)
  assert_false(late_ctx_cleanup_ran.val)
  let detached_a = detached_in_with_scope.val.unwrap()
  assert_true(detached_a.is_alive())
  detached_a.dispose()
  ext.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: try_create_child_scope rejects a live disposing sibling during parent teardown" {
  let rt = Runtime::new()
  let parent = rt.create_scope()
  let sibling = parent.with_scope(() => rt.create_scope())
  let last = parent.with_scope(() => rt.create_scope())
  let ambient = rt.create_scope()
  let mut alive_and_disposing = false
  let mut explicit_rejected = false
  let mut implicit_rejected = false
  last.on_cleanup(() => {
    alive_and_disposing = sibling.is_alive() &&
      rt.scopes[sibling.id().index].is_disposing()
    ambient.with_scope(() => {
      explicit_rejected = rt.try_create_child_scope(owner=sibling) is None
    })
    sibling.with_scope(() => {
      implicit_rejected = rt.try_create_child_scope() is None
    })
  })
  let before = rt.diagnostics()
  parent.dispose()
  assert_true(alive_and_disposing)
  assert_true(explicit_rejected)
  assert_true(implicit_rejected)
  assert_eq(rt.diagnostics().created_scopes, before.created_scopes)
  assert_eq(rt.diagnostics().active_scopes, 1)
  assert_true(rt.is_scope_empty(ambient.id()))
  ambient.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: autorun single-owner eval_scope, dispose disarm, and scheduled re-dirty" {
  let rt = Runtime::new()
  let ext = Atom::new(rt, 1)

  // 1. Sibling autorun + Computed + QueueScheduler autorun + scope cleanup
  //    all mutating `ext` during teardown must never resurrect any node.
  let scope = rt.create_scope()
  let q = QueueScheduler::new()
  let tearing_down = Ref(false)
  let a1_runs = Ref(0)
  let a1_cleanups = Ref(0)
  let a2_runs = Ref(0)
  let a2_cleanups = Ref(0)
  let c_runs = Ref(0)
  let c_cleanups = Ref(0)
  let qa_runs = Ref(0)
  let qa_cleanups = Ref(0)

  scope.with_scope(fn() {
    scope.on_cleanup(fn() { ext.set(999) })
    ignore(
      autorun(rt, fn() {
        a1_runs.val += 1
        let _ = ext.get()
        rt.on_cleanup(fn() {
          a1_cleanups.val += 1
          if tearing_down.val {
            ext.set(100)
          }
        })
      }),
    )
    ignore(
      Computed::new(rt, fn() {
        c_runs.val += 1
        let v = ext.get()
        rt.on_cleanup(fn() {
          c_cleanups.val += 1
          if tearing_down.val {
            ext.set(200)
          }
        })
        v * 2
      }),
    )
    ignore(
      autorun(rt, fn() {
        a2_runs.val += 1
        let _ = ext.get()
        rt.on_cleanup(fn() {
          a2_cleanups.val += 1
          if tearing_down.val {
            ext.set(300)
          }
        })
      }),
    )
    ignore(
      autorun_with_options(rt, scheduler=q, fn(ctx) {
        qa_runs.val += 1
        let _ = ext.get()
        ctx.on_cleanup(fn() {
          qa_cleanups.val += 1
          if tearing_down.val {
            ext.set(400)
          }
        })
      }),
    )
  })
  assert_diagnostics_consistent(rt)

  // Trigger queue so qa is also queued before dispose
  ext.set(2)
  assert_eq(a1_runs.val, 2)
  assert_eq(a2_runs.val, 2)
  assert_eq(c_runs.val, 2)
  assert_eq(qa_runs.val, 1)
  assert_eq(q.pending_count(), 1)
  assert_diagnostics_consistent(rt)

  tearing_down.val = true
  scope.dispose()
  assert_eq(a1_runs.val, 2)
  assert_eq(a1_cleanups.val, 2)
  assert_eq(a2_runs.val, 2)
  assert_eq(a2_cleanups.val, 2)
  assert_eq(c_runs.val, 2)
  assert_eq(c_cleanups.val, 2)
  assert_eq(qa_runs.val, 1)
  assert_eq(qa_cleanups.val, 1)
  assert_diagnostics_consistent(rt)

  // Flushing stale task in QueueScheduler after dispose is a safe no-op
  q.flush()
  assert_eq(qa_runs.val, 1)
  assert_diagnostics_consistent(rt)

  // 2. DEF-04 equivalent on QueueScheduler autorun: on_cleanup + body write
  //    upstream, plus clear() + upstream write inside flush.
  let a = Atom::new(rt, 1)
  let q2 = QueueScheduler::new()
  let seen1 : Array[Int32] = []
  let seen2 : Array[Int32] = []
  let h1 = autorun_with_options(rt, scheduler=q2, fn(ctx) {
    let v = a.get()
    seen1.push(v)
    if v == 3 {
      a.set(4)
    }
    ctx.on_cleanup(fn() {
      if a.peek() == 2 {
        q2.clear()
        a.set(3)
      }
    })
  })
  let h2 = autorun_with_options(rt, scheduler=q2, fn(_ctx) {
    seen2.push(a.get())
  })
  assert_eq(seen1, [1])
  assert_eq(seen2, [1])

  a.set(2)
  assert_eq(q2.pending_count(), 2)
  q2.flush()
  // h1 cleanup cleared q2 and wrote a=3, h1 body read 3 and wrote a=4, then
  // next wave flushed h1 and h2 to converge on 4.
  assert_eq(a.peek(), 4)
  assert_eq(seen1[seen1.length() - 1], 4)
  assert_eq(seen2[seen2.length() - 1], 4)
  assert_diagnostics_consistent(rt)

  h1.dispose()
  h2.dispose()
  a.dispose()
  ext.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: R-04 dynamic reconnect diamond, nested autorun, once self-dispose, and batch rewrite" {
  let rt = Runtime::new()

  // 1. Dynamic reconnect diamond feeding an autorun: zero glitch, exact 1 run
  let flag = Atom::new(rt, true)
  let src = Atom::new(rt, 1)
  let left = Computed::new(rt, fn() { src.get() + 10 })
  let right = Computed::new(rt, fn() { src.get() * 10 })
  let dynamic_join = Computed::new(rt, fn() {
    if flag.get() {
      left.get()
    } else {
      left.get() + right.get()
    }
  })
  let observed : Array[Int32] = []
  let h_join = autorun(rt, fn() { observed.push(dynamic_join.get()) })
  assert_eq(observed, [11])

  rt.batch(fn() {
    flag.set(false)
    src.set(2)
  })
  // left = 12, right = 20 => dynamic_join = 32 in a single glitch-free wave
  assert_eq(observed, [11, 32])
  assert_diagnostics_consistent(rt)

  // 2. Unowned 3-level nested autorun sharing deps: 0 zombie runs even when
  //    innermost dep is mutated before outer dep in the same batch!
  let a = Atom::new(rt, 1)
  let b = Atom::new(rt, 10)
  let c = Atom::new(rt, 100)
  let log : Array[String] = []
  let outer_h = autorun(rt, fn() {
    let av = a.get()
    log.push("L1:" + av.to_string())
    ignore(
      autorun(rt, fn() {
        let bv = b.get()
        log.push("L2:" + av.to_string() + ":" + bv.to_string())
        ignore(
          autorun(rt, fn() {
            let cv = c.get()
            log.push(
              "L3:" +
              av.to_string() +
              ":" +
              bv.to_string() +
              ":" +
              cv.to_string(),
            )
          }),
        )
      }),
    )
  })
  assert_eq(log, ["L1:1", "L2:1:10", "L3:1:10:100"])
  assert_diagnostics_consistent(rt)

  // Mutate inner deps BEFORE outer dep inside one batch: outer MUST run first
  // and dispose old L2/L3 so zero stale L2/L3 executions occur.
  log.clear()
  rt.batch(fn() {
    c.set(200)
    b.set(20)
    a.set(2)
  })
  assert_eq(log, ["L1:2", "L2:2:20", "L3:2:20:200"])
  assert_diagnostics_consistent(rt)

  // 3. `once` self-disposing mid-batch & releasing all edges synchronously
  let once_runs = Ref(0)
  let once_cleanups = Ref(0)
  let edges_before_once = rt.diagnostics().active_edges
  let effects_before_once = rt.diagnostics().active_effects
  let once_h = once(rt, fn() {
    once_runs.val += 1
    let v = a.get()
    rt.on_cleanup(fn() { once_cleanups.val += 1 })
    v >= 5
  })
  assert_true(once_h.is_alive())
  assert_eq(rt.diagnostics().active_effects, effects_before_once + 1)
  assert_eq(rt.diagnostics().active_edges, edges_before_once + 1)
  assert_diagnostics_consistent(rt)

  rt.batch(fn() {
    a.set(4)
    a.set(5)
  })
  assert_false(once_h.is_alive())
  assert_eq(once_runs.val, 2)
  assert_eq(once_cleanups.val, 2)
  assert_eq(rt.diagnostics().active_effects, effects_before_once)
  assert_eq(rt.diagnostics().active_edges, edges_before_once)
  assert_diagnostics_consistent(rt)

  // Clean up everything
  outer_h.dispose()
  h_join.dispose()
  dynamic_join.dispose()
  left.dispose()
  right.dispose()
  flag.dispose()
  src.dispose()
  a.dispose()
  b.dispose()
  c.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: Q-02 manual effect hooks, clear_effect_deps, scheduler, and slot recycling" {
  let rt = Runtime::new()
  let scope = rt.create_scope()
  let hits = Ref(0)
  let q_hits = Ref(0)
  let q = QueueScheduler::new()
  let sig1 = rt.create_custom_signal()
  let sig2 = rt.create_custom_signal()

  let mut e1_opt : EffectId? = None
  let mut e2_opt : EffectId? = None
  scope.with_scope(fn() {
    let e1 = rt.create_manual_effect(fn() { hits.val += 1 })
    let e2 = rt.create_manual_effect(scheduler=q, fn() { q_hits.val += 1 })
    e1_opt = Some(e1)
    e2_opt = Some(e2)
    // Deduplicated manual_track
    rt.manual_track(e1, sig1)
    rt.manual_track(e1, sig1)
    rt.manual_track(e1, sig2)
    rt.manual_track(e2, sig1)
  })
  let e1 = e1_opt.unwrap()
  let e2 = e2_opt.unwrap()
  assert_eq(rt.diagnostics().active_effects, 2)
  assert_eq(rt.diagnostics().created_effects, 2)
  assert_eq(rt.diagnostics().active_edges, 3)
  assert_diagnostics_consistent(rt)

  rt.notify_signal(sig1)
  assert_eq(hits.val, 1)
  assert_eq(q_hits.val, 0)
  assert_eq(q.pending_count(), 1)
  q.flush()
  assert_eq(q_hits.val, 1)
  assert_diagnostics_consistent(rt)

  // clear_effect_deps detaches all edges from e1 without disposing e1
  rt.clear_effect_deps(e1)
  assert_true(rt.is_effect_alive(e1))
  assert_eq(rt.diagnostics().active_edges, 1)
  rt.notify_signal(sig1)
  rt.notify_signal(sig2)
  assert_eq(hits.val, 1)
  q.flush()
  assert_eq(q_hits.val, 2)
  assert_diagnostics_consistent(rt)

  // Re-track sig2 on e1, then dispose e1 and recycle slot with gen guard
  rt.manual_track(e1, sig2)
  assert_eq(rt.diagnostics().active_edges, 2)
  rt.dispose_effect(e1)
  assert_false(rt.is_effect_alive(e1))
  assert_eq(rt.diagnostics().active_edges, 1)

  let e3_hits = Ref(0)
  let e3 = rt.create_manual_effect(fn() { e3_hits.val += 1 })
  assert_eq(e3.index(), e1.index())
  assert_eq(e3.gen(), e1.gen() + 1)
  rt.manual_track(e3, sig2)

  // Stale e1 calls must be safe no-ops and never affect e3
  rt.manual_track(e1, sig1)
  rt.clear_effect_deps(e1)
  rt.dispose_effect(e1)
  assert_true(rt.is_effect_alive(e3))
  rt.notify_signal(sig2)
  assert_eq(e3_hits.val, 1)
  assert_diagnostics_consistent(rt)

  // Dispose scope (disposes e2) + manual cleanup of detached e3 and signals
  scope.dispose()
  assert_false(rt.is_effect_alive(e2))
  assert_true(rt.is_effect_alive(e3))
  rt.dispose_effect(e3)
  rt.dispose_signal(sig1)
  rt.dispose_signal(sig2)
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-07 path 1 - sync flush inside autorun/Computed/batch isolates tracking and scope" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let b = Atom::new(rt, 10)
  let b2 = Atom::new(rt, 100)
  let c = Atom::new(rt, 1000)
  let d = Atom::new(rt, 2000)
  let e = Atom::new(rt, 3000)

  let leaked_cleanup_ran = Ref(false)
  let created_atoms : Array[Atom[Int32]] = []

  // Downstream on_change(b) reads unrelated `c`, creates an Atom, and tries rt.on_cleanup
  let oc_h = on_change(rt, b, fn(_old, _new) {
    ignore(c.get())
    created_atoms.push(Atom::new(rt, 77))
    rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
  })

  // Downstream Computed(b) whose on_cleanup reads unrelated `d` and tries rt.on_cleanup
  let downstream_c = Computed::new(rt, fn() {
    let v = b.get()
    rt.on_cleanup(fn() {
      ignore(d.get())
      created_atoms.push(Atom::new(rt, 88))
      rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
    })
    v * 2
  })

  // Downstream manual effect on b2 reads unrelated `e` and tries rt.on_cleanup
  let manual_eff = rt.create_manual_effect(fn() {
    ignore(e.get())
    created_atoms.push(Atom::new(rt, 99))
    rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
  })
  rt.manual_track(manual_eff, b2.id().unwrap())

  // Outer autorun reads only `a`, writes `b` directly and `b2` inside nested batch
  let outer_runs = Ref(0)
  let outer_tracking_after = Ref(false)
  let outer_scope_preserved = Ref(false)
  let outer_h = autorun_with_options(rt, fn(ctx) {
    outer_runs.val += 1
    let av = a.get()
    if av == 1 {
      b.set(20)
      rt.batch(fn() { b2.set(200) })
    }
    outer_tracking_after.val = rt.is_tracking()
    outer_scope_preserved.val = rt.current_scope() == Some(ctx.scope_id())
  })

  assert_eq(outer_runs.val, 1)
  assert_true(outer_tracking_after.val)
  assert_true(outer_scope_preserved.val)
  assert_eq(created_atoms.length(), 3)
  assert_diagnostics_consistent(rt)

  // Updating unrelated c, d, e MUST trigger 0 outer autorun re-runs
  c.set(1001)
  d.set(2001)
  e.set(3001)
  assert_eq(outer_runs.val, 1)

  // Outer Computed writing `b` on initial run must also stay isolated
  let comp_runs = Ref(0)
  let outer_comp = Computed::new(rt, fn() {
    comp_runs.val += 1
    let av = a.get()
    if av == 1 {
      b.set(30)
    }
    av + 10
  })
  assert_eq(comp_runs.val, 1)
  c.set(1002)
  d.set(2002)
  assert_eq(comp_runs.val, 1)

  // Disposing outer autorun & outer Computed must NOT kill atoms created in
  // downstream callbacks or run their leaked cleanups
  outer_h.dispose()
  outer_comp.dispose()
  assert_false(leaked_cleanup_ran.val)
  for i = 0; i < created_atoms.length(); i = i + 1 {
    assert_true(created_atoms[i].is_alive())
  }

  oc_h.dispose()
  downstream_c.dispose()
  rt.dispose_effect(manual_eff)
  // Dispose all detached atoms created across initial flushes and final cleanups
  for i = 0; i < created_atoms.length(); i = i + 1 {
    created_atoms[i].dispose()
  }
  a.dispose()
  b.dispose()
  b2.dispose()
  c.dispose()
  d.dispose()
  e.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-07 path 2 - sync flush inside unrelated OwnerScope never hijacks downstream nodes or cleanups" {
  let rt = Runtime::new()
  let trigger = Atom::new(rt, 1)
  let scope_a = rt.create_scope()
  let scope_b = rt.create_scope()

  let hijacked_cleanup_ran = Ref(false)
  let downstream_atoms : Array[Atom[Int32]] = []

  scope_a.with_scope(fn() {
    ignore(
      on_change(rt, trigger, fn(_old, _new) {
        downstream_atoms.push(Atom::new(rt, 11))
        rt.on_cleanup(fn() { hijacked_cleanup_ran.val = true })
      }),
    )
    let me = rt.create_manual_effect(fn() {
      downstream_atoms.push(Atom::new(rt, 22))
      rt.on_cleanup(fn() { hijacked_cleanup_ran.val = true })
    })
    rt.manual_track(me, trigger.id().unwrap())
    ignore(
      Computed::new(rt, fn() {
        let v = trigger.get()
        rt.on_cleanup(fn() {
          downstream_atoms.push(Atom::new(rt, 33))
          rt.on_cleanup(fn() { hijacked_cleanup_ran.val = true })
        })
        v * 10
      }),
    )
  })

  // Trigger propagation from inside unrelated short-lived scope_b
  let scope_b_restored = Ref(false)
  scope_b.with_scope(fn() {
    trigger.set(2)
    rt.batch(fn() { trigger.set(3) })
    scope_b_restored.val = rt.current_scope() == Some(scope_b.id())
  })
  assert_true(scope_b_restored.val)
  assert_eq(downstream_atoms.length(), 6)

  // Disposing unrelated scope_b must NOT dispose downstream_atoms or fire hijacked cleanups
  scope_b.dispose()
  assert_false(hijacked_cleanup_ran.val)
  for i = 0; i < downstream_atoms.length(); i = i + 1 {
    assert_true(downstream_atoms[i].is_alive())
  }

  scope_a.dispose()
  for i = 0; i < downstream_atoms.length(); i = i + 1 {
    downstream_atoms[i].dispose()
  }
  trigger.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-07 path 3 - dispose inside autorun/Computed/OwnerScope isolates cleanup reads and ownership" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let c = Atom::new(rt, 10)
  let other_scope = rt.create_scope()
  let other_comp = Computed::new(rt, fn() {
    let v = a.get()
    rt.on_cleanup(fn() {
      ignore(c.get())
      rt.on_cleanup(fn() { () })
    })
    v
  })
  let leaked_cleanup_ran = Ref(false)
  let created_in_cleanup : Ref[Atom[Int32]?] = Ref(None)
  other_scope.on_cleanup(fn() {
    ignore(c.get())
    created_in_cleanup.val = Some(Atom::new(rt, 55))
    rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
  })

  let runs = Ref(0)
  let tracking_restored = Ref(false)
  let scope_restored = Ref(false)
  let h = autorun_with_options(rt, fn(ctx) {
    runs.val += 1
    ignore(a.get())
    if runs.val == 1 {
      other_scope.dispose()
      other_comp.dispose()
    }
    tracking_restored.val = rt.is_tracking()
    scope_restored.val = rt.current_scope() == Some(ctx.scope_id())
  })

  assert_eq(runs.val, 1)
  assert_true(tracking_restored.val)
  assert_true(scope_restored.val)
  assert_diagnostics_consistent(rt)

  // Unrelated `c` read inside other_scope/other_comp cleanup must NOT be tracked
  c.set(20)
  assert_eq(runs.val, 1)

  // Disposing caller autorun must NOT kill atom created in other_scope cleanup or run leaked cleanup
  h.dispose()
  assert_false(leaked_cleanup_ran.val)
  let orphan = created_in_cleanup.val.unwrap()
  assert_true(orphan.is_alive())
  orphan.dispose()

  a.dispose()
  c.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-07 path 4 - QueueScheduler::flush inside autorun/OwnerScope isolates scheduled callbacks" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let b = Atom::new(rt, 10)
  let c = Atom::new(rt, 100)
  let d = Atom::new(rt, 200)
  let q = QueueScheduler::new()

  let leaked_cleanup_ran = Ref(false)
  let created_in_sched : Array[Atom[Int32]] = []

  let sched_comp = Computed::new_with_options(
    rt,
    eq=fn(x, y) { x == y },
    scheduler=q,
    fn(ctx) {
      let v = b.get()
      ctx.on_cleanup(fn() {
        ignore(d.get())
        created_in_sched.push(Atom::new(rt, 61))
        rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
      })
      v * 2
    },
  )
  let sched_manual = rt.create_manual_effect(scheduler=q, fn() {
    ignore(c.get())
    created_in_sched.push(Atom::new(rt, 62))
    rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
  })
  rt.manual_track(sched_manual, b.id().unwrap())

  // Enqueue both scheduled computed and scheduled manual effect
  b.set(20)
  assert_eq(q.pending_count(), 2)

  // Flush `q` from inside an unrelated autorun
  let outer_runs = Ref(0)
  let outer_tracking_ok = Ref(false)
  let outer_scope_ok = Ref(false)
  let outer_h = autorun_with_options(rt, fn(ctx) {
    outer_runs.val += 1
    ignore(a.get())
    if outer_runs.val == 1 {
      q.flush()
    }
    outer_tracking_ok.val = rt.is_tracking()
    outer_scope_ok.val = rt.current_scope() == Some(ctx.scope_id())
  })

  assert_eq(outer_runs.val, 1)
  assert_eq(sched_comp.peek(), 40)
  assert_true(outer_tracking_ok.val)
  assert_true(outer_scope_ok.val)
  assert_eq(created_in_sched.length(), 2)
  assert_diagnostics_consistent(rt)

  // Updating unrelated c, d must trigger 0 outer autorun runs
  c.set(101)
  d.set(201)
  assert_eq(outer_runs.val, 1)

  // Disposing outer autorun must NOT kill atoms created during q.flush() or run leaked cleanups
  outer_h.dispose()
  assert_false(leaked_cleanup_ran.val)
  for i = 0; i < created_in_sched.length(); i = i + 1 {
    assert_true(created_in_sched[i].is_alive())
  }

  sched_comp.dispose()
  rt.dispose_effect(sched_manual)
  for i = 0; i < created_in_sched.length(); i = i + 1 {
    created_in_sched[i].dispose()
  }
  a.dispose()
  b.dispose()
  c.dispose()
  d.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-07 path 5 - on-demand pull upstream Computed cleanup never leaks into caller Computed" {
  let rt = Runtime::new()
  let flag = Atom::new(rt, false)
  let x = Atom::new(rt, 1)
  let unrelated = Atom::new(rt, 100)

  let leaked_cleanup_ran = Ref(false)
  let cleanup_atoms : Array[Atom[Int32]] = []

  // Upstream `b` is NOT initially read by `c`; its cleanup reads `unrelated`,
  // creates an Atom, and calls `rt.on_cleanup`.
  let b = Computed::new(rt, fn() {
    let xv = x.get()
    rt.on_cleanup(fn() {
      ignore(unrelated.get())
      cleanup_atoms.push(Atom::new(rt, 73))
      rt.on_cleanup(fn() { leaked_cleanup_ran.val = true })
    })
    xv * 10
  })

  // Downstream `c` switches to read `b` dynamically mid-wave, forcing an
  // on-demand pull of dirty `b` (which runs `b`'s on_cleanup while `c` is evaluating).
  let c_runs = Ref(0)
  let c = Computed::new(rt, fn() {
    c_runs.val += 1
    if flag.get() {
      b.get() + 1
    } else {
      0
    }
  })
  assert_eq(c.get(), 0)
  assert_eq(c_runs.val, 1)

  // In one batch, flip `flag` AND mutate `x` so `c` runs first (or pulls dirty `b`)
  rt.batch(fn() {
    flag.set(true)
    x.set(2)
  })
  assert_eq(c.get(), 21)
  assert_eq(c_runs.val, 2)
  assert_diagnostics_consistent(rt)

  // Updating `unrelated` MUST trigger 0 recomputations of `c`
  unrelated.set(200)
  assert_eq(c_runs.val, 2)

  // Updating `x` STILL properly updates `b` and `c`
  x.set(3)
  assert_eq(c.get(), 31)
  assert_eq(c_runs.val, 3)

  // Disposing `c` must NOT kill the atoms created in `b`'s cleanup or run leaked cleanup
  c.dispose()
  assert_false(leaked_cleanup_ran.val)
  assert_true(cleanup_atoms.length() >= 2)
  for i = 0; i < cleanup_atoms.length(); i = i + 1 {
    assert_true(cleanup_atoms[i].is_alive())
  }

  b.dispose()
  for i = 0; i < cleanup_atoms.length(); i = i + 1 {
    cleanup_atoms[i].dispose()
  }
  flag.dispose()
  x.dispose()
  unrelated.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
/// External queue scheduler WITHOUT any re-entry guard in `drain()` (used to
/// verify `Runtime` protects against arbitrary unguarded external schedulers).
priv struct WbUnguardedQueueScheduler {
  tasks : Array[() -> Unit]
}

///|
fn WbUnguardedQueueScheduler::new() -> WbUnguardedQueueScheduler {
  { tasks: [], }
}

///|
impl Scheduler for WbUnguardedQueueScheduler with fn schedule(self, task) {
  self.tasks.push(task)
}

///|
fn WbUnguardedQueueScheduler::drain(self : WbUnguardedQueueScheduler) -> Unit {
  while self.tasks.length() > 0 {
    let batch = self.tasks.copy()
    self.tasks.clear()
    for i = 0; i < batch.length(); i = i + 1 {
      batch[i]()
    }
  }
}

///|
/// External scheduler that buffers initial tasks until `drain()` is called,
/// and while draining executes any re-entrant `schedule(task)` IMMEDIATELY
/// synchronously inside `schedule()` without any re-entry guard.
priv struct WbReentrantImmediateScheduler {
  tasks : Array[() -> Unit]
  mut draining : Bool
}

///|
fn WbReentrantImmediateScheduler::new() -> WbReentrantImmediateScheduler {
  { tasks: [], draining: false, }
}

///|
impl Scheduler for WbReentrantImmediateScheduler with fn schedule(self, task) {
  if self.draining {
    task()
  } else {
    self.tasks.push(task)
  }
}

///|
fn WbReentrantImmediateScheduler::drain(
  self : WbReentrantImmediateScheduler,
) -> Unit {
  self.draining = true
  defer {
    self.draining = false
  }
  while self.tasks.length() > 0 {
    let batch = self.tasks.copy()
    self.tasks.clear()
    for i = 0; i < batch.length(); i = i + 1 {
      batch[i]()
    }
  }
}

///|
test "wb: DEF-08-A - sync Computed on_cleanup self.try_get raises CyclicDependency without double-eval or eval_scope leak" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let u_src = Atom::new(rt, 100)
  // Unrelated acyclic Computed updated in the same wave must still be readable
  let u = Computed::new(rt, fn() { u_src.get() * 2 })
  let c_ref : Ref[Computed[Int32]?] = Ref(None)
  let c_runs = Ref(0)
  let caught_cycle : Array[SignalId] = []
  let peeked_in_cleanup = Ref(0)
  let unrelated_in_cleanup = Ref(0)

  let c = Computed::new(rt, fn() {
    c_runs.val += 1
    let v = a.get()
    rt.on_cleanup(fn() {
      match c_ref.val {
        Some(comp) => {
          peeked_in_cleanup.val = comp.peek()
          unrelated_in_cleanup.val = u.get()
          ignore(comp.try_get()) catch {
            CoreError::CyclicDependency(cyc_id) => caught_cycle.push(cyc_id)
          }
        }
        None => ()
      }
    })
    v * 10
  })
  c_ref.val = Some(c)
  assert_eq(c.get(), 10)
  assert_eq(c_runs.val, 1)
  assert_diagnostics_consistent(rt)

  // Mutate both `a` and unrelated `u_src` in one batch
  rt.batch(fn() {
    a.set(2)
    u_src.set(150)
  })
  assert_eq(caught_cycle, [c.id()])
  assert_eq(peeked_in_cleanup.val, 10)
  assert_eq(unrelated_in_cleanup.val, 300)
  assert_eq(c.get(), 20)
  assert_eq(c_runs.val, 2)
  assert_diagnostics_consistent(rt)

  c.dispose()
  u.dispose()
  a.dispose()
  u_src.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-08-B - sync Computed on_cleanup reading downstream Computed raises CyclicDependency without double-eval or leak" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let d_ref : Ref[Computed[Int32]?] = Ref(None)
  let e_ref : Ref[Computed[Int32]?] = Ref(None)
  let c_runs = Ref(0)
  let d_runs = Ref(0)
  let e_runs = Ref(0)
  let caught_direct : Array[SignalId] = []
  let caught_transitive : Array[SignalId] = []

  let c = Computed::new(rt, fn() {
    c_runs.val += 1
    let v = a.get()
    rt.on_cleanup(fn() {
      match d_ref.val {
        Some(d_comp) =>
          ignore(d_comp.try_get()) catch {
            CoreError::CyclicDependency(cyc_id) => caught_direct.push(cyc_id)
          }
        None => ()
      }
      match e_ref.val {
        Some(e_comp) =>
          ignore(e_comp.try_get()) catch {
            CoreError::CyclicDependency(cyc_id) =>
              caught_transitive.push(cyc_id)
          }
        None => ()
      }
    })
    v * 10
  })
  let d = Computed::new(rt, fn() {
    d_runs.val += 1
    c.get() + 1
  })
  let e = Computed::new(rt, fn() {
    e_runs.val += 1
    d.get() + 1
  })
  d_ref.val = Some(d)
  e_ref.val = Some(e)
  assert_eq(c.get(), 10)
  assert_eq(d.get(), 11)
  assert_eq(e.get(), 12)
  assert_diagnostics_consistent(rt)

  a.set(2)
  assert_eq(caught_direct, [c.id()])
  assert_eq(caught_transitive, [c.id()])
  assert_eq(c.get(), 20)
  assert_eq(d.get(), 21)
  assert_eq(e.get(), 22)
  assert_eq(c_runs.val, 2)
  assert_eq(d_runs.val, 2)
  assert_eq(e_runs.val, 2)
  assert_diagnostics_consistent(rt)

  e.dispose()
  d.dispose()
  c.dispose()
  a.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-08-C - QueueScheduler Computed on_cleanup mutating upstream + q.flush() never leaks eval_scope" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let q = QueueScheduler::new()
  let c_runs = Ref(0)

  let c = Computed::new_with_options(rt, eq=fn(x, y) { x == y }, scheduler=q, fn(
    ctx,
  ) {
    c_runs.val += 1
    let v = a.get()
    ctx.on_cleanup(fn() {
      if a.peek() == 2 {
        a.set(3)
        q.flush()
      }
    })
    v * 10
  })
  assert_eq(c.peek(), 10)
  assert_eq(c_runs.val, 1)

  a.set(2)
  q.flush()
  assert_eq(c.peek(), 30)
  assert_eq(c_runs.val, 2)
  assert_diagnostics_consistent(rt)

  c.dispose()
  a.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-08-D - QueueScheduler autorun on_cleanup mutating upstream + q.flush() never leaks eval_scope" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let q = QueueScheduler::new()
  let seen : Array[Int32] = []

  let h = autorun_with_options(rt, scheduler=q, fn(ctx) {
    let v = a.get()
    seen.push(v)
    ctx.on_cleanup(fn() {
      if a.peek() == 2 {
        a.set(3)
        q.flush()
      }
    })
  })
  assert_eq(seen, [1])

  a.set(2)
  q.flush()
  assert_eq(seen, [1, 3])
  assert_diagnostics_consistent(rt)

  h.dispose()
  a.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-08-E - QueueScheduler autorun body mutating upstream + q.flush() never clobbers deps or eval_scope" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let b = Atom::new(rt, 100)
  let q = QueueScheduler::new()
  let last = Ref(0)

  let h = autorun_with_options(rt, scheduler=q, fn(_ctx) {
    let v = a.get()
    if v == 2 {
      last.val = v
      a.set(3)
      q.flush()
    } else if v == 3 {
      last.val = v + b.get()
    } else {
      last.val = v
    }
  })
  assert_eq(last.val, 1)

  a.set(2)
  q.flush()
  assert_eq(last.val, 103)
  assert_diagnostics_consistent(rt)

  // Dependency on `b` from the `a == 3` branch must NOT have been clobbered
  b.set(200)
  q.flush()
  assert_eq(last.val, 203)
  assert_diagnostics_consistent(rt)

  h.dispose()
  a.dispose()
  b.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-08-F - QueueScheduler Computed getter mutating upstream + q.flush() never clobbers value or deps" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let b = Atom::new(rt, 100)
  let q = QueueScheduler::new()

  let c = Computed::new_with_options(rt, eq=fn(x, y) { x == y }, scheduler=q, fn(
    _ctx,
  ) {
    let v = a.get()
    if v == 2 {
      a.set(3)
      q.flush()
      v
    } else if v == 3 {
      v + b.get()
    } else {
      v
    }
  })
  let downstream = Computed::new(rt, fn() { c.get() + 1 })
  assert_eq(c.peek(), 1)
  assert_eq(downstream.get(), 2)

  a.set(2)
  q.flush()
  assert_eq(c.peek(), 103)
  assert_eq(downstream.get(), 104)
  assert_diagnostics_consistent(rt)

  b.set(200)
  q.flush()
  assert_eq(c.peek(), 203)
  assert_eq(downstream.get(), 204)
  assert_diagnostics_consistent(rt)

  downstream.dispose()
  c.dispose()
  a.dispose()
  b.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-08-G - unguarded external Scheduler re-entering Computed in on_cleanup and getter" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let b = Atom::new(rt, 100)
  let ext_q = WbUnguardedQueueScheduler::new()
  let active_depth = Ref(0)
  let max_depth = Ref(0)

  // 1. Unguarded external queue scheduler re-entering Computed during on_cleanup & getter
  let c1 = Computed::new_with_options(
    rt,
    eq=fn(x, y) { x == y },
    scheduler=ext_q,
    fn(ctx) {
      active_depth.val += 1
      if active_depth.val > max_depth.val {
        max_depth.val = active_depth.val
      }
      defer {
        active_depth.val -= 1
      }
      let v = a.get()
      ctx.on_cleanup(fn() {
        if a.peek() == 2 {
          a.set(3)
          ext_q.drain()
        }
      })
      if v == 3 {
        a.set(4)
        ext_q.drain()
        v
      } else if v == 4 {
        v + b.get()
      } else {
        v
      }
    },
  )
  let d1 = Computed::new(rt, fn() { c1.get() + 1 })
  assert_eq(c1.peek(), 1)
  assert_eq(d1.get(), 2)

  a.set(2)
  ext_q.drain()
  assert_eq(max_depth.val, 1)
  assert_eq(c1.peek(), 104)
  assert_eq(d1.get(), 105)
  assert_diagnostics_consistent(rt)

  b.set(200)
  ext_q.drain()
  assert_eq(c1.peek(), 204)
  assert_eq(d1.get(), 205)
  assert_diagnostics_consistent(rt)

  // 2. Re-entrant immediate external scheduler synchronously invoking task() inside schedule()
  let x = Atom::new(rt, 1)
  let y = Atom::new(rt, 50)
  let imm = WbReentrantImmediateScheduler::new()
  let imm_depth = Ref(0)
  let imm_max_depth = Ref(0)
  let c2 = Computed::new_with_options(
    rt,
    eq=fn(p, q) { p == q },
    scheduler=imm,
    fn(ctx) {
      imm_depth.val += 1
      if imm_depth.val > imm_max_depth.val {
        imm_max_depth.val = imm_depth.val
      }
      defer {
        imm_depth.val -= 1
      }
      let v = x.get()
      ctx.on_cleanup(fn() { if x.peek() == 2 { x.set(3) } })
      if v == 3 {
        x.set(4)
        v
      } else if v == 4 {
        v + y.get()
      } else {
        v
      }
    },
  )
  x.set(2)
  imm.drain()
  assert_eq(imm_max_depth.val, 1)
  assert_eq(c2.peek(), 54)
  assert_diagnostics_consistent(rt)

  y.set(60)
  imm.drain()
  assert_eq(c2.peek(), 64)
  assert_diagnostics_consistent(rt)

  d1.dispose()
  c1.dispose()
  c2.dispose()
  a.dispose()
  b.dispose()
  x.dispose()
  y.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-08-H - unguarded external Scheduler re-entering autorun, once, and manual_effect" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let b = Atom::new(rt, 100)
  let ext_q = WbUnguardedQueueScheduler::new()
  let depth = Ref(0)
  let max_depth = Ref(0)
  let last = Ref(0)

  // 1. autorun re-entered in both on_cleanup and body via unguarded queue
  let h1 = autorun_with_options(rt, scheduler=ext_q, fn(ctx) {
    depth.val += 1
    if depth.val > max_depth.val {
      max_depth.val = depth.val
    }
    defer {
      depth.val -= 1
    }
    let v = a.get()
    ctx.on_cleanup(fn() {
      if a.peek() == 2 {
        a.set(3)
        ext_q.drain()
      }
    })
    if v == 3 {
      last.val = v
      a.set(4)
      ext_q.drain()
    } else if v == 4 {
      last.val = v + b.get()
    } else {
      last.val = v
    }
  })
  assert_eq(last.val, 1)

  a.set(2)
  ext_q.drain()
  assert_eq(max_depth.val, 1)
  assert_eq(last.val, 104)
  assert_diagnostics_consistent(rt)

  b.set(200)
  ext_q.drain()
  assert_eq(last.val, 204)
  assert_diagnostics_consistent(rt)

  // 2. once with re-entrant immediate scheduler: first re-enters (returns false -> true),
  //    and second self-disposes on returning true even if it mutated upstream
  let x1 = Atom::new(rt, 1)
  let x2 = Atom::new(rt, 1)
  let imm = WbReentrantImmediateScheduler::new()
  let once_runs_1 = Ref(0)
  let o1 = once_with_options(rt, scheduler=imm, fn(_ctx) {
    once_runs_1.val += 1
    let v = x1.get()
    if v == 2 {
      x1.set(3)
      false
    } else {
      v >= 3
    }
  })
  let once_runs_2 = Ref(0)
  let o2 = once_with_options(rt, scheduler=imm, fn(_ctx) {
    once_runs_2.val += 1
    let v = x2.get()
    if v == 2 {
      x2.set(3)
      true
    } else {
      false
    }
  })
  x1.set(2)
  x2.set(2)
  imm.drain()
  assert_false(o1.is_alive())
  assert_false(o2.is_alive())
  assert_eq(once_runs_1.val, 3)
  assert_eq(once_runs_2.val, 2)
  assert_diagnostics_consistent(rt)

  // 3. create_manual_effect with unguarded external scheduler re-entry
  let m_sig = Atom::new(rt, 1)
  let m_depth = Ref(0)
  let m_max_depth = Ref(0)
  let m_seen : Array[Int32] = []
  let m_eff = rt.create_manual_effect(scheduler=ext_q, fn() {
    m_depth.val += 1
    if m_depth.val > m_max_depth.val {
      m_max_depth.val = m_depth.val
    }
    defer {
      m_depth.val -= 1
    }
    let v = m_sig.peek()
    m_seen.push(v)
    if v == 2 {
      m_sig.set(3)
      ext_q.drain()
    }
  })
  rt.manual_track(m_eff, m_sig.id().unwrap())
  m_sig.set(2)
  ext_q.drain()
  assert_eq(m_max_depth.val, 1)
  assert_eq(m_seen, [2, 3])
  assert_diagnostics_consistent(rt)

  rt.dispose_effect(m_eff)
  h1.dispose()
  a.dispose()
  b.dispose()
  x1.dispose()
  x2.dispose()
  m_sig.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: Run-1 effect self-mutation convergence with SyncScheduler, QueueScheduler, sync autorun, and once" {
  let rt = Runtime::new()

  // 1. SyncScheduler autorun mutating newly tracked atom on Run 1
  let a = Atom::new(rt, 0)
  let sync_s = SyncScheduler::new()
  let sync_log : Array[Int32] = []
  let h_sync = autorun_with_options(rt, scheduler=sync_s, fn(_ctx) {
    let v = a.get()
    sync_log.push(v)
    if v == 0 {
      a.set(1)
    }
  })
  assert_eq(sync_log, [0, 1])
  assert_diagnostics_consistent(rt)

  // 2. Sync autorun mutating newly tracked atom on Run 1 and on newly entered branch
  let flag = Atom::new(rt, false)
  let b = Atom::new(rt, 10)
  let ar_log : Array[(Bool, Int32)] = []
  let h_ar = autorun(rt, fn() {
    let f = flag.get()
    if !f {
      ar_log.push((false, -1))
    } else {
      let bv = b.get()
      ar_log.push((true, bv))
      if bv == 10 {
        b.set(20)
      }
    }
  })
  assert_eq(ar_log, [(false, -1)])
  flag.set(true)
  assert_eq(ar_log, [(false, -1), (true, 10), (true, 20)])
  assert_diagnostics_consistent(rt)

  // 3. once mutating atom AND returning true on Run 1 (sync + QueueScheduler) -> 0 zombie runs
  let c1 = Atom::new(rt, 0)
  let o1_runs = Ref(0)
  let o1 = once(rt, fn() {
    o1_runs.val += 1
    let v = c1.get()
    if v == 0 {
      c1.set(1)
    }
    true
  })
  assert_false(o1.is_alive())
  assert_eq(o1_runs.val, 1)
  assert_eq(c1.raw(), 1)
  assert_diagnostics_consistent(rt)

  let q = QueueScheduler::new()
  let c2 = Atom::new(rt, 0)
  let o2_runs = Ref(0)
  let o2 = once_with_options(rt, scheduler=q, fn(_ctx) {
    o2_runs.val += 1
    let v = c2.get()
    if v == 0 {
      c2.set(1)
    }
    true
  })
  assert_false(o2.is_alive())
  assert_eq(o2_runs.val, 1)
  assert_eq(c2.raw(), 1)
  q.flush()
  assert_eq(o2_runs.val, 1)
  assert_diagnostics_consistent(rt)

  // 4. once_with_options(QueueScheduler) multi-step transition starting from Run 1
  let state = Atom::new(rt, "pending")
  let is_pending = Computed::new(rt, fn() { state.get() == "pending" })
  let is_proc = Computed::new(rt, fn() { state.get() == "processing" })
  let o3_runs = Ref(0)
  let o3 = once_with_options(rt, scheduler=q, fn(_ctx) {
    o3_runs.val += 1
    if is_pending.get() {
      state.set("processing")
      false
    } else {
      !is_proc.get()
    }
  })
  assert_true(o3.is_alive())
  assert_eq(o3_runs.val, 1)
  assert_eq(q.pending_count(), 1)
  assert_diagnostics_consistent(rt)

  q.flush()
  assert_true(o3.is_alive())
  assert_eq(o3_runs.val, 2)
  assert_diagnostics_consistent(rt)

  state.set("done")
  q.flush()
  assert_false(o3.is_alive())
  assert_eq(o3_runs.val, 3)
  assert_diagnostics_consistent(rt)

  h_sync.dispose()
  h_ar.dispose()
  a.dispose()
  flag.dispose()
  b.dispose()
  c1.dispose()
  c2.dispose()
  is_pending.dispose()
  is_proc.dispose()
  state.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: >=100 dynamic nested Computed/autorun stress graph keeps full Arena reconciliation and zero residue (C-01/R-03)" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let q = QueueScheduler::new()

  let mode = root.with_scope(fn() { Atom::new(rt, true) })
  let branch_idx = root.with_scope(fn() { Atom::new(rt, 0) })
  let finish_once = root.with_scope(fn() { Atom::new(rt, false) })
  let bases : Array[Atom[Int32]] = []
  let sub_scopes : Array[OwnerScope] = []
  let early_computeds : Array[Computed[Int32]] = []
  let early_effects : Array[EffectHandle] = []

  root.with_scope(fn() {
    for i = 0; i < 6; i = i + 1 {
      bases.push(Atom::new(rt, i + 1))
    }
    // 10 sub-scopes * (6 Computeds + 6 Effects) = 120 live Computeds + Effects (>= 100)
    for g = 0; g < 10; g = g + 1 {
      let ss = rt.create_scope()
      sub_scopes.push(ss)
      ss.with_scope(fn() {
        let a1 = bases[g % bases.length()]
        let a2 = bases[(g + 2) % bases.length()]
        let a3 = bases[(g + 4) % bases.length()]

        let c1 = Computed::new(rt, fn() { a1.get() + g })
        let c2 = Computed::new(rt, fn() { a2.get() * 2 })
        let c3 = Computed::new(rt, fn() {
          if mode.get() {
            c1.get() + c2.get()
          } else {
            a3.get() + branch_idx.get()
          }
        })
        let c_outer = Computed::new_with_options(rt, eq=fn(x, y) { x == y }, fn(
          ctx,
        ) {
          ctx.on_cleanup(fn() { () })
          let c_inner = Computed::new(rt, fn() {
            if branch_idx.get() % 2 == 0 {
              c3.get() * 3
            } else {
              c1.get() + a3.get()
            }
          })
          c_inner.get()
        })
        let c_sched = Computed::new_with_options(
          rt,
          eq=fn(x, y) { x == y },
          scheduler=q,
          fn(_ctx) { c_outer.get() + a2.get() },
        )
        if g % 3 == 0 {
          early_computeds.push(c2)
        }

        for k = 0; k < 2; k = k + 1 {
          let h = autorun_with_options(rt, fn(ctx) {
            ctx.on_cleanup(fn() { () })
            let ov = if (branch_idx.get() + k) % 2 == 0 {
              c_outer.get()
            } else {
              c1.get()
            }
            ignore(
              autorun_with_options(rt, fn(ictx) {
                ictx.on_cleanup(fn() { () })
                ignore(ov + c_sched.get())
              }),
            )
          })
          if g % 4 == 1 && k == 1 {
            early_effects.push(h)
          }
        }
        ignore(
          once(rt, fn() {
            ignore(a1.get())
            finish_once.get()
          }),
        )
        ignore(on_change(rt, a1, fn(_o, _n) { () }))
      })
    }
  })

  // Peak diagnostics + full Arena table reconciliation
  let peak = rt.diagnostics()
  assert_true(peak.active_computeds >= 60)
  assert_true(peak.active_effects >= 60)
  assert_true(peak.active_computeds + peak.active_effects >= 120)
  assert_diagnostics_consistent(rt)

  // Dynamic branch flip inside nested batch + reconciliation
  rt.batch(fn() {
    mode.set(false)
    rt.batch(fn() {
      branch_idx.set(1)
      bases[0].set(50)
      bases[3].set(60)
    })
  })
  assert_diagnostics_consistent(rt)

  q.flush()
  assert_diagnostics_consistent(rt)

  // Flip branches back + flush
  rt.batch(fn() {
    mode.set(true)
    branch_idx.set(2)
    bases[1].set(70)
  })
  q.flush()
  assert_diagnostics_consistent(rt)

  // Partial early disposal + reconciliation
  sub_scopes[0].dispose()
  sub_scopes[7].dispose()
  for i = 0; i < early_computeds.length(); i = i + 1 {
    early_computeds[i].dispose()
  }
  for i = 0; i < early_effects.length(); i = i + 1 {
    early_effects[i].dispose()
  }
  assert_diagnostics_consistent(rt)

  // Mutate after partial disposal + complete surviving `once` effects
  bases[2].set(99)
  q.flush()
  assert_diagnostics_consistent(rt)
  finish_once.set(true)
  assert_diagnostics_consistent(rt)

  // Root OwnerScope::dispose -> full Arena reconciliation + strict zero residue
  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
  // Verify every single table slot is recycled into the free lists (pooled)
  // or released lists (slot object dropped) with zero closures
  assert_eq(
    rt.free_scopes.length() + rt.released_scopes.length(),
    rt.scopes.length(),
  )
  assert_eq(
    rt.free_signals.length() + rt.released_signals.length(),
    rt.signals.length(),
  )
  assert_eq(
    rt.free_effects.length() + rt.released_effects.length(),
    rt.effects.length(),
  )
}

///|
test "wb: high-intensity Arena SlotMap 25-round recycling and stale-handle guard stress (R-03)" {
  let rt = Runtime::new()
  let q = QueueScheduler::new()

  let stale_scopes : Array[ScopeId] = []
  let stale_signals : Array[SignalId] = []
  let stale_effects : Array[EffectId] = []

  // Run 25 churn rounds exercising allocation, dense edges, duplicate tracking,
  // dynamic branch pruning, scheduled flush & clear, manual effect tracking,
  // partial manual disposal, full round scope teardown, and stale-handle rejection.
  for round = 0; round < 25; round = round + 1 {
    let rscope = rt.create_scope()
    let child_s1 = rscope.with_scope(fn() { rt.create_scope() })
    let child_s2 = rscope.with_scope(fn() { rt.create_scope() })

    let a = child_s1.with_scope(fn() { Atom::new(rt, round) })
    let b = child_s1.with_scope(fn() { Atom::new(rt, round * 2) })
    let flag = child_s1.with_scope(fn() { Atom::new(rt, round % 2 == 0) })
    let csig = child_s1.with_scope(fn() { rt.create_custom_signal() })

    let c1 = child_s1.with_scope(fn() {
      Computed::new(rt, fn() {
        // Duplicate read of `a` must dedupe cleanly
        let x = a.get() + a.get()
        if flag.get() {
          rt.track_signal(csig)
          x + b.get()
        } else {
          x
        }
      })
    })
    let c2 = child_s2.with_scope(fn() {
      Computed::new_with_options(rt, eq=fn(x, y) { x == y }, scheduler=q, fn(
        ctx,
      ) {
        ctx.on_cleanup(fn() { () })
        c1.get() * 3
      })
    })

    let ar_runs = Ref(0)
    let ar_h = child_s2.with_scope(fn() {
      autorun(rt, fn() {
        ar_runs.val += 1
        let v = c1.get()
        ignore(c2.get())
        if flag.get() {
          ignore(
            autorun(rt, fn() {
              ignore(b.get())
              ignore(v)
            }),
          )
        }
      })
    })
    let once_h = child_s2.with_scope(fn() {
      once(rt, fn() {
        ignore(a.get())
        b.get() > round * 2 + 5
      })
    })
    let oc_h = child_s2.with_scope(fn() { on_change(rt, a, fn(_o, _n) { () }) })
    let man_eff = child_s2.with_scope(fn() {
      let eid = rt.create_manual_effect(fn() { () })
      rt.manual_track(eid, a.id().unwrap())
      rt.manual_track(eid, csig)
      rt.manual_track(eid, c1.id())
      eid
    })

    assert_diagnostics_consistent(rt)

    // Probe a window of stale handles from previous rounds against the live
    // recycled occupants: every stale handle must be rejected without touching
    // any live slot!
    let live_before_probe = rt.diagnostics()
    let probe_start = if stale_scopes.length() > 12 {
      stale_scopes.length() - 12
    } else {
      0
    }
    for i = probe_start; i < stale_scopes.length(); i = i + 1 {
      let sid = stale_scopes[i]
      assert_false(rt.is_scope_alive(sid))
      rt.dispose_scope(sid)
    }
    let sig_probe_start = if stale_signals.length() > 16 {
      stale_signals.length() - 16
    } else {
      0
    }
    for i = sig_probe_start; i < stale_signals.length(); i = i + 1 {
      let sid = stale_signals[i]
      assert_false(rt.is_signal_alive(sid))
      rt.notify_signal(sid)
      rt.dispose_signal(sid)
      rt.manual_track(man_eff, sid)
    }
    let eff_probe_start = if stale_effects.length() > 16 {
      stale_effects.length() - 16
    } else {
      0
    }
    for i = eff_probe_start; i < stale_effects.length(); i = i + 1 {
      let eid = stale_effects[i]
      assert_false(rt.is_effect_alive(eid))
      rt.manual_track(eid, a.id().unwrap())
      rt.clear_effect_deps(eid)
      rt.dispose_effect(eid)
    }
    assert_eq(rt.diagnostics(), live_before_probe)
    assert_diagnostics_consistent(rt)

    // Mutate, flip branch, notify custom signal, exercise batch + q.clear/flush
    rt.batch(fn() {
      a.set(round + 10)
      flag.set(!flag.raw())
      rt.notify_signal(csig)
    })
    if round % 3 == 0 {
      q.clear()
      a.set(round + 20)
    }
    q.flush()
    assert_diagnostics_consistent(rt)

    // Exercise clear_effect_deps + re-track + once self-disposal on even rounds
    rt.clear_effect_deps(man_eff)
    assert_diagnostics_consistent(rt)
    rt.manual_track(man_eff, c1.id())
    if round % 2 == 0 {
      b.set(round * 2 + 10)
      assert_false(once_h.is_alive())
    } else {
      once_h.dispose()
    }
    assert_diagnostics_consistent(rt)

    // Dispose half manually, half via rscope.dispose()
    if round % 2 == 1 {
      ar_h.dispose()
      oc_h.dispose()
      rt.dispose_effect(man_eff)
      c2.dispose()
      assert_diagnostics_consistent(rt)
    }

    // Record IDs before tearing down round scope so next rounds probe them
    stale_scopes.push(rscope.id())
    stale_scopes.push(child_s1.id())
    stale_scopes.push(child_s2.id())
    stale_signals.push(a.id().unwrap())
    stale_signals.push(b.id().unwrap())
    stale_signals.push(csig)
    stale_signals.push(c1.id())
    stale_signals.push(c2.id())
    stale_effects.push(ar_h.id())
    stale_effects.push(once_h.id())
    stale_effects.push(oc_h.id())
    stale_effects.push(man_eff)

    rscope.dispose()
    q.flush()
    assert_diagnostics_consistent(rt)
    assert_true(rt.diagnostics().is_clean())
  }

  // Verify genuine SlotMap recycling: table lengths stay tiny compared to
  // cumulative creations, and generations strictly advanced past 1.
  let final_diag = rt.diagnostics()
  assert_true(final_diag.is_clean())
  assert_true(final_diag.created_scopes >= 150)
  assert_true(final_diag.created_atoms == 75)
  assert_true(final_diag.created_computeds == 50)
  assert_true(final_diag.created_custom_signals == 25)
  assert_true(final_diag.created_effects >= 100)
  assert_true(final_diag.created_edges >= 200)

  assert_true(rt.scopes.length() < final_diag.created_scopes / 5)
  assert_true(rt.signals.length() < final_diag.total_created_signals() / 5)
  assert_true(rt.effects.length() < final_diag.created_effects / 5)
  assert_true(rt.scopes[0].gen > 10)
  assert_true(rt.signals[0].gen > 10)
  assert_true(rt.effects[0].gen > 10)
  assert_diagnostics_consistent(rt)
}

///|
test "wb: lazy ScopeSlot arrays allocate on demand and retain empty buffers on recycle" {
  let rt = Runtime::new()

  // 1. Fresh empty scope allocates zero internal arrays
  let s_empty = rt.create_detached_scope()
  let slot_empty = rt.scopes[s_empty.id().index()]
  assert_true(slot_empty.children is None)
  assert_true(slot_empty.cleanups is None)
  assert_true(slot_empty.owned_signals is None)
  assert_true(slot_empty.owned_effects is None)
  assert_true(rt.is_scope_empty(s_empty.id()))

  // 2. Scope with only a child allocates ONLY children
  let s_child_owner = rt.create_detached_scope()
  let s_leaf = s_child_owner.with_scope(fn() { rt.create_scope() })
  let slot_co = rt.scopes[s_child_owner.id().index()]
  let slot_leaf = rt.scopes[s_leaf.id().index()]
  assert_true(slot_co.children is Some(_))
  assert_true(slot_co.cleanups is None)
  assert_true(slot_co.owned_signals is None)
  assert_true(slot_co.owned_effects is None)
  assert_true(slot_leaf.children is None)
  assert_true(slot_leaf.cleanups is None)
  assert_true(slot_leaf.owned_signals is None)
  assert_true(slot_leaf.owned_effects is None)

  // 3. Scope with only a cleanup allocates ONLY cleanups
  let s_cleanup = rt.create_detached_scope()
  let cleaned = Ref(0)
  s_cleanup.on_cleanup(fn() { cleaned.val += 1 })
  let slot_cl = rt.scopes[s_cleanup.id().index()]
  assert_true(slot_cl.children is None)
  assert_true(slot_cl.cleanups is Some(_))
  assert_true(slot_cl.owned_signals is None)
  assert_true(slot_cl.owned_effects is None)

  // 4. Scope with 1 signal keeps `owned_signals` as None (inline `sig0`),
  //    allocating `owned_signals` only upon owning a 2nd signal.
  let s_sig = rt.create_detached_scope()
  let a = s_sig.with_scope(fn() { Atom::new(rt, 7) })
  let slot_sig = rt.scopes[s_sig.id().index()]
  assert_true(slot_sig.children is None)
  assert_true(slot_sig.cleanups is None)
  assert_true(slot_sig.sig0_idx >= 0)
  assert_true(slot_sig.owned_signals is None)
  assert_true(slot_sig.owned_effects is None)
  ignore(s_sig.with_scope(fn() { Atom::new(rt, 8) }))
  assert_true(slot_sig.owned_signals is Some(_))

  // 5. Scope with 1 effect keeps `owned_effects` as None (inline `eff0`),
  //    and the effect's empty eval_scope keeps all 4 arrays as None;
  //    owning a 2nd effect allocates `owned_effects`.
  let s_eff = rt.create_detached_scope()
  let eff = s_eff.with_scope(fn() { autorun(rt, fn() { ignore(a.get()) }) })
  let slot_eff = rt.scopes[s_eff.id().index()]
  assert_true(slot_eff.children is None)
  assert_true(slot_eff.cleanups is None)
  assert_true(slot_eff.owned_signals is None)
  assert_true(slot_eff.eff0_idx >= 0)
  assert_true(slot_eff.owned_effects is None)
  let eval_sidx = rt.effects[eff.id().index()].eval_scope_idx
  let slot_eval = rt.scopes[eval_sidx]
  assert_true(slot_eval.children is None)
  assert_true(slot_eval.cleanups is None)
  assert_true(slot_eval.owned_signals is None)
  assert_true(slot_eval.owned_effects is None)
  ignore(s_eff.with_scope(fn() { autorun(rt, fn() { ignore(a.get()) }) }))
  assert_true(slot_eff.owned_effects is Some(_))
  assert_diagnostics_consistent(rt)

  // 6. Dispose cleanup-only scope and verify buffer retained (empty) on recycle
  let cl_idx = s_cleanup.id().index()
  s_cleanup.dispose()
  assert_eq(cleaned.val, 1)
  assert_eq(wb_opt_array_len(rt.scopes[cl_idx].cleanups), 0)
  assert_true(rt.scopes[cl_idx].cleanups is Some(_))
  assert_true(rt.scopes[cl_idx].children is None)
  assert_true(rt.scopes[cl_idx].owned_signals is None)
  assert_true(rt.scopes[cl_idx].owned_effects is None)

  let s_reused = rt.create_detached_scope()
  assert_eq(s_reused.id().index(), cl_idx)
  assert_true(rt.is_scope_empty(s_reused.id()))
  let lifo_log : Array[String] = []
  s_reused.on_cleanup(fn() {
    cleaned.val += 10
    lifo_log.push("first")
  })
  s_reused.on_cleanup(fn() { lifo_log.push("second") })
  s_reused.on_cleanup(fn() { lifo_log.push("third") })
  assert_false(rt.is_scope_empty(s_reused.id()))
  s_reused.dispose()
  assert_eq(cleaned.val, 11)
  assert_eq(lifo_log, ["third", "second", "first"])
  s_reused.dispose()
  assert_eq(lifo_log, ["third", "second", "first"])

  // 7. Direct disposal of an empty eval_scope clears eval_owner back-link
  //    through the empty-scope fast path for both Computed and Effect.
  let c_probe = Computed::new(rt, fn() { a.get() + 1 })
  let c_comp = rt.signals[c_probe.id().index()].comp.unwrap()
  let c_eval_sid : ScopeId = {
    index: c_comp.eval_scope_idx,
    gen: c_comp.eval_scope_gen,
  }
  assert_true(rt.is_scope_empty(c_eval_sid))
  rt.dispose_scope(c_eval_sid)
  assert_eq(rt.signals[c_probe.id().index()].comp.unwrap().eval_scope_idx, -1)
  assert_false(rt.is_scope_alive(c_eval_sid))
  let e_probe = autorun(rt, fn() { ignore(a.get()) })
  let e_slot = rt.effects[e_probe.id().index()]
  let e_eval_sid : ScopeId = {
    index: e_slot.eval_scope_idx,
    gen: e_slot.eval_scope_gen,
  }
  assert_true(rt.is_scope_empty(e_eval_sid))
  rt.dispose_scope(e_eval_sid)
  assert_eq(rt.effects[e_probe.id().index()].eval_scope_idx, -1)
  assert_false(rt.is_scope_alive(e_eval_sid))
  e_probe.dispose()
  c_probe.dispose()

  // 8. Disposing an active empty scope while it is on scope_stack detaches
  //    subsequent creations and cleanly returns its pooled ScopeFrame.
  let self_empty = rt.create_detached_scope()
  let mut detached_after_self : Atom[Int32]? = None
  rt.with_scope(self_empty, () => {
    assert_true(rt.is_scope_empty(self_empty.id()))
    self_empty.dispose()
    assert_false(self_empty.is_alive())
    assert_eq(rt.current_scope(), None)
    detached_after_self = Some(Atom::new(rt, 123))
  })
  assert_true(detached_after_self.unwrap().is_alive())
  assert_eq(
    rt.signals[detached_after_self.unwrap().id().unwrap().index()].owner_idx,
    -1,
  )
  detached_after_self.unwrap().dispose()

  // Clean up everything else
  s_eff.dispose()
  s_sig.dispose()
  s_child_owner.dispose()
  s_empty.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: scope_frame_pool reuse, empty dispose fast path, and non-empty dispose isolation" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let other = rt.create_detached_scope()
  let a = Atom::new(rt, 0)
  let c1 = Computed::new(rt, fn() { a.get() + 1 })
  let c2 = Computed::new(rt, fn() { a.get() * 2 })
  let c3 = Computed::new(rt, fn() { c1.get() + c2.get() })
  let q = QueueScheduler::new()
  let q_hits = Ref(0)
  let q_eff = autorun_with_options(rt, scheduler=q, fn(_ctx) {
    ignore(a.get())
    q_hits.val += 1
  })
  let single_a = Atom::new(rt, 0)
  let single_hits = Ref(0)
  let single_eff = autorun(rt, fn() {
    ignore(single_a.get())
    single_hits.val += 1
  })
  let diamond_hits = Ref(0)
  let diamond_eff = autorun(rt, fn() {
    ignore(c3.get())
    diamond_hits.val += 1
  })

  // 1. Run 100 rounds exercising every pooled scope_stack path and verify
  //    scope_frame_pool stays tightly bounded (no per-call ScopeFrame leak).
  for round = 0; round < 100; round = round + 1 {
    rt.with_scope(root, () => {
      rt.without_owner(() => assert_eq(rt.current_scope(), None))
      rt.enter_without_owner()
      assert_eq(rt.current_scope(), None)
      rt.exit_without_owner()
      rt.with_scope(other, () => assert_eq(rt.current_scope(), Some(other.id())))
      single_a.set(round + 1)
      a.set(round + 1)
      q.flush()
      let tmp = rt.create_scope()
      tmp.on_cleanup(fn() { () })
      tmp.dispose()
    })
  }
  assert_eq(rt.scope_stack.length(), 0)
  assert_true(rt.scope_frame_pool.length() > 0)
  assert_true(rt.scope_frame_pool.length() <= 8)
  assert_diagnostics_consistent(rt)

  // 2. Empty-scope dispose fast path while inside active with_scope + tracking
  //    does NOT touch scope_stack, tracking_stack, or scope_frame_pool.
  let pool_before = rt.scope_frame_pool.length()
  let spy_eff = wb_alloc_effect(rt, fn() { () })
  rt.with_scope(root, () => {
    let empty_child = rt.create_scope()
    wb_with_tracking_effect(rt, spy_eff, () => {
      let s_len = rt.scope_stack.length()
      let t_len = rt.tracking_stack.length()
      let p_len = rt.scope_frame_pool.length()
      empty_child.dispose()
      assert_false(empty_child.is_alive())
      assert_eq(rt.scope_stack.length(), s_len)
      assert_eq(rt.tracking_stack.length(), t_len)
      assert_eq(rt.scope_frame_pool.length(), p_len)
    })
  })
  assert_eq(rt.scope_frame_pool.length(), pool_before)
  rt.dispose_effect(spy_eff)

  // 3. Non-empty cleanups-only dispose inside active with_scope + tracking
  //    MUST isolate both scope_stack and tracking_stack so user cleanups
  //    never hijack caller ownership or leak tracking edges.
  let cleanup_saw_scope : Ref[ScopeId?] = Ref(Some(root.id()))
  let cleanup_saw_tracking = Ref(true)
  let cleanup_spawned : Ref[Atom[Int32]?] = Ref(None)
  let track_eff = wb_alloc_effect(rt, fn() { () })
  rt.with_scope(root, () => {
    let cl_scope = rt.create_scope()
    cl_scope.on_cleanup(fn() {
      cleanup_saw_scope.val = rt.current_scope()
      cleanup_saw_tracking.val = rt.is_tracking()
      ignore(a.get())
      cleanup_spawned.val = Some(Atom::new(rt, 42))
    })
    wb_with_tracking_effect(rt, track_eff, () => cl_scope.dispose())
  })
  assert_eq(cleanup_saw_scope.val, None)
  assert_false(cleanup_saw_tracking.val)
  assert_eq(rt.effects[track_eff.index()].dep_len, 0)
  let spawned_atom = cleanup_spawned.val.unwrap()
  assert_eq(rt.signals[spawned_atom.id().unwrap().index()].owner_idx, -1)
  spawned_atom.dispose()
  rt.dispose_effect(track_eff)

  // 4. Exception safety: raising inside nested with_scope / without_owner
  //    returns pooled ScopeFrames cleanly with reset scope/paused fields.
  let mut caught = false
  rt.with_scope(root, () => {
    rt.pause_collect_child()
    try {
      let _ : Unit = rt.without_owner(() => {
        rt.pause_collect_child()
        rt.with_scope(other, () => {
          rt.pause_collect_child()
          raise TestWbError::Boom
        })
      })
    } catch {
      TestWbError::Boom => caught = true
    }
    assert_true(caught)
    assert_eq(rt.current_scope(), Some(root.id()))
    assert_eq(rt.scope_stack[rt.scope_stack.length() - 1].paused, 1)
    rt.resume_collect_child()
  })
  assert_eq(rt.scope_stack.length(), 0)

  // Clean up everything
  diamond_eff.dispose()
  single_eff.dispose()
  q_eff.dispose()
  c3.dispose()
  c2.dispose()
  c1.dispose()
  single_a.dispose()
  a.dispose()
  other.dispose()
  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: ping-pong wave_roots multi-wave cascade and mid-batch stale/recycled root safety" {
  let rt = Runtime::new()
  let root = rt.create_scope()

  rt.with_scope(root, () => {
    // 1. Multi-wave reentrant cascade bouncing between wave_roots & pending_dirty_roots
    let w1 : Array[Atom[Int32]] = []
    let w2 : Array[Atom[Int32]] = []
    let log : Array[Int32] = []
    for k = 0; k < 20; k = k + 1 {
      let a = Atom::new(rt, 0)
      let b = Atom::new(rt, 0)
      w1.push(a)
      w2.push(b)
      let idx = k
      let e1 = rt.create_manual_effect(fn() {
        let v = a.peek()
        log.push(idx * 10 + v)
        if v == 1 {
          b.set(1)
        }
      })
      rt.manual_track(e1, a.id().unwrap())
      let e2 = rt.create_manual_effect(fn() {
        let v = b.peek()
        if v == 1 {
          a.set(2)
        }
      })
      rt.manual_track(e2, b.id().unwrap())
    }
    rt.batch(fn() {
      for k = 0; k < 20; k = k + 1 {
        w1[k].set(1)
      }
    })
    // Wave 1 runs all 20 e1 (v=1), Wave 2 runs all 20 e2 (sets w1=2), Wave 3 runs all 20 e1 (v=2)
    assert_eq(log.length(), 40)
    for k = 0; k < 20; k = k + 1 {
      assert_eq(log[k], k * 10 + 1)
      assert_eq(log[20 + k], k * 10 + 2)
    }
    assert_diagnostics_consistent(rt)

    // 2. Stale & recycled dirty root inside a single batch:
    //    Case A: dirty root disposed before flush -> ignored cleanly
    let a_hits = Ref(0)
    let a = Atom::new(rt, 0)
    let a_idx = a.id().unwrap().index()
    let ea = rt.create_manual_effect(fn() { a_hits.val += 1 })
    rt.manual_track(ea, a.id().unwrap())
    rt.batch(fn() {
      a.set(1)
      a.dispose()
    })
    assert_eq(a_hits.val, 0)
    assert_diagnostics_consistent(rt)

    //    Case B: dirty root disposed & slot recycled by untouched Atom B -> B must NOT fire
    let b_hits = Ref(0)
    let a2 = Atom::new(rt, 0)
    assert_eq(a2.id().unwrap().index(), a_idx)
    let ea2 = rt.create_manual_effect(fn() { b_hits.val += 10 })
    rt.manual_track(ea2, a2.id().unwrap())
    rt.batch(() => {
      a2.set(1)
      a2.dispose()
      let b = Atom::new(rt, 100)
      assert_eq(b.id().unwrap().index(), a_idx)
      let eb = rt.create_manual_effect(fn() { b_hits.val += 1 })
      rt.manual_track(eb, b.id().unwrap())
    })
    assert_eq(b_hits.val, 0)
    assert_diagnostics_consistent(rt)

    //    Case C: dirty root disposed, recycled into Atom C, AND Atom C also dirtied
    //    in the same batch (duplicate index in pending_dirty_roots) -> C fires ONCE
    let c_hits = Ref(0)
    let a3 = Atom::new(rt, 0)
    let a3_idx = a3.id().unwrap().index()
    let ea3 = rt.create_manual_effect(fn() { c_hits.val += 100 })
    rt.manual_track(ea3, a3.id().unwrap())
    rt.batch(() => {
      a3.set(1)
      a3.dispose()
      let c = Atom::new(rt, 0)
      assert_eq(c.id().unwrap().index(), a3_idx)
      let ec = rt.create_manual_effect(fn() { c_hits.val += 1 })
      rt.manual_track(ec, c.id().unwrap())
      c.set(2)
    })
    assert_eq(c_hits.val, 1)
    assert_diagnostics_consistent(rt)
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: large out-of-order wave effect heapsort and post-phase-2 suffix sort order" {
  let rt = Runtime::new()
  let root = rt.create_scope()

  // Build 4 depth tiers (-1 detached, 0 root, 1 child, 2 grandchild) with 96 total effects (> 32 heapsort threshold)
  let child = root.with_scope(fn() { rt.create_scope() })
  let grandchild = child.with_scope(fn() { rt.create_scope() })
  let detached = rt.create_detached_scope()
  let atoms : Array[Atom[Int32]] = []
  let expected_order : Array[Int32] = []
  let actual_order : Array[Int32] = []

  // Create effects interleaved across depths so creation_seq and owner_depth both matter
  let d_neg1 : Array[Int32] = []
  let d_0 : Array[Int32] = []
  let d_1 : Array[Int32] = []
  let d_2 : Array[Int32] = []
  for k = 0; k < 96; k = k + 1 {
    let tier = k % 4
    let tag = k
    if tier == 0 {
      // depth -1 (unowned)
      let a = Atom::new(rt, 0)
      let e = rt.create_manual_effect(fn() { actual_order.push(tag) })
      rt.manual_track(e, a.id().unwrap())
      atoms.push(a)
      d_neg1.push(tag)
      detached.on_cleanup(fn() {
        rt.dispose_effect(e)
        a.dispose()
      })
    } else if tier == 1 {
      root.with_scope(fn() {
        let a = Atom::new(rt, 0)
        let e = rt.create_manual_effect(fn() { actual_order.push(tag) })
        rt.manual_track(e, a.id().unwrap())
        atoms.push(a)
        d_0.push(tag)
      })
    } else if tier == 2 {
      child.with_scope(fn() {
        let a = Atom::new(rt, 0)
        let e = rt.create_manual_effect(fn() { actual_order.push(tag) })
        rt.manual_track(e, a.id().unwrap())
        atoms.push(a)
        d_1.push(tag)
      })
    } else {
      grandchild.with_scope(fn() {
        let a = Atom::new(rt, 0)
        let e = rt.create_manual_effect(fn() { actual_order.push(tag) })
        rt.manual_track(e, a.id().unwrap())
        atoms.push(a)
        d_2.push(tag)
      })
    }
  }
  for x in d_neg1 {
    expected_order.push(x)
  }
  for x in d_0 {
    expected_order.push(x)
  }
  for x in d_1 {
    expected_order.push(x)
  }
  for x in d_2 {
    expected_order.push(x)
  }

  // Trigger in reverse order inside a batch -> exercises heapsort (len=96 > 32)
  rt.batch(fn() {
    let mut k = 95
    while k >= 0 {
      atoms[k].set(1)
      k -= 1
    }
  })
  assert_eq(actual_order, expected_order)
  assert_diagnostics_consistent(rt)

  // Trigger in pseudo-shuffled order
  actual_order.clear()
  rt.batch(fn() {
    for k = 0; k < 96; k = k + 1 {
      atoms[k * 37 % 96].set(2)
    }
  })
  assert_eq(actual_order, expected_order)
  assert_diagnostics_consistent(rt)

  // Also test Phase 1 in-order + Phase 2 appends earlier-seq effect + mid-Phase-2 slot recycle!
  let p2_log : Array[String] = []
  root.with_scope(() => {
    let a_comp = Atom::new(rt, 0)
    let a_direct1 = Atom::new(rt, 0)
    let a_direct2 = Atom::new(rt, 0)
    // Earlier effect attached to Computed (queued in Phase 2, smaller creation_seq!)
    let early_eff = rt.create_manual_effect(fn() { p2_log.push("early") })
    // E0 will be queued in Phase 1, then disposed & recycled during Phase 2
    let e0_ref : Ref[EffectId?] = Ref(None)
    let recycled_eff_ref : Ref[EffectId?] = Ref(None)
    let c_ref : Ref[Computed[Int32]?] = Ref(None)
    let c = Computed::new(rt, fn() {
      let v = a_comp.get()
      if v == 1 {
        match e0_ref.val {
          Some(eid) => {
            rt.dispose_effect(eid)
            let fresh = rt.create_manual_effect(fn() { p2_log.push("recycled") })
            match c_ref.val {
              Some(comp) => rt.manual_track(fresh, comp.id())
              None => ()
            }
            recycled_eff_ref.val = Some(fresh)
          }
          None => ()
        }
      }
      v * 2
    })
    c_ref.val = Some(c)
    rt.manual_track(early_eff, c.id())

    let e0 = rt.create_manual_effect(fn() { p2_log.push("e0_dead") })
    e0_ref.val = Some(e0)
    rt.manual_track(e0, a_direct1.id().unwrap())
    let e1 = rt.create_manual_effect(fn() { p2_log.push("e1") })
    rt.manual_track(e1, a_direct2.id().unwrap())

    rt.batch(fn() {
      a_direct1.set(1)
      a_direct2.set(1)
      a_comp.set(1)
    })
    assert_eq(recycled_eff_ref.val.unwrap().index(), e0.index())
    // Expected: "early" (smallest seq, added in Phase 2), "e1", "recycled" (largest seq, added in Phase 2)
    // "e0_dead" must NOT run despite slot reuse!
    assert_eq(p2_log, ["early", "e1", "recycled"])
  })

  root.dispose()
  detached.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: inline/lazy SignalSlot & EffectSlot zero-array 1-edge and 0<->1<->2<->3 transitions" {
  let rt = Runtime::new()

  // 1. Fresh Atom & 1:1 fused manual effect allocate ZERO adjacency arrays
  let a = Atom::new(rt, 10)
  let a_id = a.id().unwrap()
  let a_slot = rt.signals[a_id.index]
  assert_eq(a_slot.sub_len, 0)
  assert_true(a_slot.comp is None)
  assert_true(a_slot.sub_buf is None)

  let hits1 = Ref(0)
  let e1 = rt.create_manual_effect_for_signal(a_id, fn() { hits1.val += 1 })
  let e1_slot = rt.effects[e1.index]
  assert_eq(a_slot.sub_len, 1)
  assert_eq(e1_slot.dep_len, 1)
  assert_true(a_slot.sub_buf is None)
  assert_true(e1_slot.dep_buf is None)
  assert_eq(rt.diagnostics().active_edges, 1)
  assert_diagnostics_consistent(rt)

  // Notification works on inline 1-sub fast path
  a.set(11)
  assert_eq(hits1.val, 1)

  // Duplicate manual_track on 1-dep effect is a safe no-op and stays inline
  rt.manual_track(e1, a_id)
  assert_eq(a_slot.sub_len, 1)
  assert_eq(e1_slot.dep_len, 1)
  assert_true(a_slot.sub_buf is None)
  assert_true(e1_slot.dep_buf is None)
  assert_eq(rt.diagnostics().active_edges, 1)
  assert_diagnostics_consistent(rt)

  // 2. Spill signal subscribers 1 -> 2 -> 3, then remove pos 0 (3 -> 2),
  //    pos 0 (2 -> 1 collapsing keep_idx=1 to sub0), and pos 0 (1 -> 0).
  let hits2 = Ref(0)
  let hits3 = Ref(0)
  let e2 = rt.create_manual_effect_for_signal(a_id, fn() { hits2.val += 1 })
  let e3 = rt.create_manual_effect_for_signal(a_id, fn() { hits3.val += 1 })
  assert_eq(a_slot.sub_len, 3)
  assert_true(a_slot.sub_buf is Some(_))
  assert_true(rt.effects[e2.index].dep_buf is None)
  assert_true(rt.effects[e3.index].dep_buf is None)
  assert_diagnostics_consistent(rt)

  a.set(12)
  assert_eq(hits1.val, 2)
  assert_eq(hits2.val, 1)
  assert_eq(hits3.val, 1)

  // Remove e1 (sub_pos 0): swaps e3 into pos 0, updates e3.dep0_sub_pos = 0
  rt.dispose_effect(e1)
  assert_eq(a_slot.sub_len, 2)
  assert_diagnostics_consistent(rt)

  // Remove e3 (now sub_pos 0): collapses remaining e2 (keep_idx=1) into sub0 and updates e2.dep0_sub_pos = 0
  rt.dispose_effect(e3)
  assert_eq(a_slot.sub_len, 1)
  assert_eq(a_slot.sub_buf.unwrap().length(), 0)
  assert_eq(rt.effects[e2.index].dep0_sub_pos, 0)
  assert_diagnostics_consistent(rt)

  a.set(13)
  assert_eq(hits2.val, 2)

  // Re-add e4 -> 2 subs, then remove e4 (sub_pos 1, keep_idx=0) -> collapses back to sub0
  let hits4 = Ref(0)
  let e4 = rt.create_manual_effect_for_signal(a_id, fn() { hits4.val += 1 })
  assert_eq(a_slot.sub_len, 2)
  assert_diagnostics_consistent(rt)
  rt.dispose_effect(e4)
  assert_eq(a_slot.sub_len, 1)
  assert_diagnostics_consistent(rt)

  // Dispose last subscriber -> sub_len == 0
  rt.dispose_effect(e2)
  assert_eq(a_slot.sub_len, 0)
  assert_eq(rt.diagnostics().active_edges, 0)
  assert_diagnostics_consistent(rt)

  // 3. Effect multi-dep spill 0 -> 1 -> 2 -> 3 -> 2 -> 1 -> 0 via manual_track & wb_remove_edge
  let b = Atom::new(rt, 20)
  let c = Atom::new(rt, 30)
  let b_id = b.id().unwrap()
  let c_id = c.id().unwrap()
  let multi_hits = Ref(0)
  let em = rt.create_manual_effect_for_signal(a_id, fn() { multi_hits.val += 1 })
  rt.manual_track(em, b_id)
  rt.manual_track(em, c_id)
  assert_eq(rt.effects[em.index].dep_len, 3)
  assert_diagnostics_consistent(rt)

  // Remove dep 0 (`a`), then remove dep 0 (`c`, collapsing `b` into dep0)
  assert_true(wb_remove_edge(rt, a_id, SubscriberId::from_effect(em)))
  assert_eq(rt.effects[em.index].dep_len, 2)
  assert_diagnostics_consistent(rt)
  assert_true(wb_remove_edge(rt, c_id, SubscriberId::from_effect(em)))
  assert_eq(rt.effects[em.index].dep_len, 1)
  assert_eq(rt.effects[em.index].dep_buf.unwrap().length(), 0)
  assert_diagnostics_consistent(rt)

  // Remaining dep `b` still fires; clear_effect_deps unlinks inline dep0 cleanly
  b.set(21)
  assert_eq(multi_hits.val, 1)
  rt.clear_effect_deps(em)
  assert_eq(rt.effects[em.index].dep_len, 0)
  assert_eq(rt.signals[b_id.index].sub_len, 0)
  assert_diagnostics_consistent(rt)
  rt.dispose_effect(em)

  // 4. 1-dep Computed allocates ZERO adjacency arrays (dep_buf, sub_buf, wave_children all None)
  let comp1 = Computed::new(rt, fn() { b.get() * 2 })
  let c1_slot = rt.signals[comp1.id().index]
  let c1_comp = c1_slot.comp.unwrap()
  assert_eq(c1_comp.dep_len, 1)
  assert_eq(c1_slot.sub_len, 0)
  assert_true(c1_comp.dep_buf is None)
  assert_true(c1_slot.sub_buf is None)
  assert_true(c1_comp.wave_children is None)
  assert_diagnostics_consistent(rt)

  // Dynamic branch transitions on Computed: 1 -> 3 -> 1 -> 0 -> 1 deps
  let mode = Atom::new(rt, 0)
  let dyn_c = Computed::new(rt, fn() {
    let m = mode.get()
    if m == 0 {
      0
    } else if m == 1 {
      a.get() + b.get()
    } else {
      a.get()
    }
  })
  assert_eq(rt.signals[dyn_c.id().index].comp.unwrap().dep_len, 1)
  assert_true(rt.signals[dyn_c.id().index].comp.unwrap().dep_buf is None)
  assert_diagnostics_consistent(rt)

  mode.set(1)
  assert_eq(dyn_c.get(), 34)
  assert_eq(rt.signals[dyn_c.id().index].comp.unwrap().dep_len, 3)
  assert_diagnostics_consistent(rt)

  mode.set(2)
  assert_eq(dyn_c.get(), 13)
  assert_eq(rt.signals[dyn_c.id().index].comp.unwrap().dep_len, 2)
  assert_diagnostics_consistent(rt)

  mode.set(0)
  assert_eq(dyn_c.get(), 0)
  assert_eq(rt.signals[dyn_c.id().index].comp.unwrap().dep_len, 1)
  assert_eq(
    rt.signals[dyn_c.id().index].comp.unwrap().dep_buf.unwrap().length(),
    0,
  )
  assert_diagnostics_consistent(rt)

  dyn_c.dispose()
  comp1.dispose()
  mode.dispose()
  a.dispose()
  b.dispose()
  c.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: mid-phase-3 scheduler flush and disposal preserve in_wave reset for subsequent waves" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let q = QueueScheduler::new()
  let log : Array[String] = []

  root.with_scope(() => {
    let a1 = Atom::new(rt, 0)
    let a2 = Atom::new(rt, 0)
    let a3 = Atom::new(rt, 0)
    let e3_ref : Ref[EffectId?] = Ref(None)
    let e1 = rt.create_manual_effect(fn() {
      log.push("e1:" + a1.peek().to_string())
      if a1.peek() == 1 {
        // Flush e2's queue scheduler while e2 is still later in Phase 3,
        // and dispose e3 before Phase 3 reaches it!
        q.flush()
        match e3_ref.val {
          Some(eid) => rt.dispose_effect(eid)
          None => ()
        }
      }
    })
    let e2 = rt.create_manual_effect(scheduler=q, fn() {
      log.push("e2:" + a2.peek().to_string())
    })
    let e3 = rt.create_manual_effect(fn() {
      log.push("e3:" + a3.peek().to_string())
    })
    e3_ref.val = Some(e3)
    rt.manual_track(e1, a1.id().unwrap())
    rt.manual_track(e2, a2.id().unwrap())
    rt.manual_track(e3, a3.id().unwrap())

    // Prime e2 in q first so q.flush() inside e1 actually executes e2 and clears e2.dirty
    a2.set(1)
    assert_eq(q.pending_count(), 1)

    rt.batch(fn() {
      a1.set(1)
      a2.set(2)
      a3.set(1)
    })
    // e1 flushed q -> ran e2:2 (clearing e2.dirty), disposed e3 -> e3 must not run,
    // and e2 must NOT be re-scheduled when Phase 3 reaches it, while its in_wave IS cleared!
    assert_eq(log, ["e1:1", "e2:2"])
    assert_eq(q.pending_count(), 0)
    assert_false(rt.effects[e2.index()].in_wave())
    assert_diagnostics_consistent(rt)

    // Subsequent update to a2 MUST still queue & schedule e2 (proves in_wave was reset!)
    a2.set(3)
    assert_eq(q.pending_count(), 1)
    q.flush()
    assert_eq(log, ["e1:1", "e2:2", "e2:3"])
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: decoupled isolation, scope_frame_pool reuse, and paused-scope isolation" {
  let rt = Runtime::new()
  let root = rt.create_scope()
  let observed_scopes : Array[ScopeId?] = []
  let observed_track_lens : Array[Int32] = []
  let leaked_cleanup = Ref(false)

  root.with_scope(() => {
    let a = Atom::new(rt, 0)
    let e = rt.create_manual_effect(fn() {
      observed_scopes.push(rt.current_scope())
      observed_track_lens.push(rt.tracking_stack.length())
      rt.on_cleanup(fn() { leaked_cleanup.val = true })
    })
    rt.manual_track(e, a.id().unwrap())

    // 1. Inside active scope with empty tracking_stack:
    //    scope must be isolated (None), tracking_stack must stay len 0 (no needless Untracked),
    //    and scope_frame_pool size stays tiny (reused across 50 notifications).
    for k = 1; k <= 50; k = k + 1 {
      a.set(k)
    }
    assert_eq(rt.current_scope(), Some(root.id()))
    assert_eq(observed_scopes.length(), 50)
    assert_eq(observed_scopes[0], None)
    assert_eq(observed_scopes[49], None)
    assert_eq(observed_track_lens[0], 0)
    assert_eq(observed_track_lens[49], 0)
    assert_true(rt.scope_frame_pool.length() <= 2)
    assert_false(leaked_cleanup.val)

    // 2. Inside paused scope (scope: Some(root), paused: 1):
    //    current_scope() inside effect must STILL be isolated (None),
    //    and rt.on_cleanup inside effect must NOT attach to root!
    observed_scopes.clear()
    rt.pause_collect_child()
    a.set(51)
    rt.resume_collect_child()
    assert_eq(observed_scopes, [None])
    assert_false(leaked_cleanup.val)

    // 3. Inside without_owner (scope: None):
    observed_scopes.clear()
    rt.without_owner(() => {
      assert_eq(rt.current_scope(), None)
      a.set(52)
      assert_eq(rt.current_scope(), None)
    })
    assert_eq(observed_scopes, [None])
    assert_eq(rt.current_scope(), Some(root.id()))
  })

  // 4. Outside any scope (scope_stack empty) while inside tracking:
  //    tracking IS isolated (outer autorun does not track reads in triggered effect),
  //    and scope_stack stays empty!
  let s_outer = rt.create_scope()
  let inner_read = s_outer.with_scope(fn() { Atom::new(rt, 10) })
  let trigger = s_outer.with_scope(fn() { Atom::new(rt, 0) })
  let outer_runs = Ref(0)
  let inner_scope_lens : Array[Int32] = []
  let trig_eff = s_outer.with_scope(fn() {
    let e = rt.create_manual_effect(fn() {
      inner_scope_lens.push(rt.scope_stack.length())
      ignore(inner_read.get())
    })
    rt.manual_track(e, trigger.id().unwrap())
    e
  })
  ignore(trig_eff)
  let ar = autorun(rt, fn() {
    outer_runs.val += 1
    if outer_runs.val == 1 {
      trigger.set(1)
    }
  })
  assert_eq(outer_runs.val, 1)
  // outer autorun must NOT have tracked `inner_read`!
  inner_read.set(20)
  assert_eq(outer_runs.val, 1)
  ar.dispose()
  s_outer.dispose()
  root.dispose()
  assert_false(leaked_cleanup.val)
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: run_effect_guarded self-dispose and slot-recycle safety + Atom slot recycling into Computed" {
  let rt = Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. Effect self-disposes and immediately recycles its own slot during cb()
    let trig = Atom::new(rt, 0)
    let self_id_ref : Ref[EffectId?] = Ref(None)
    let replacement_ref : Ref[EffectId?] = Ref(None)
    let e = rt.create_manual_effect(fn() {
      let old_id = self_id_ref.val.unwrap()
      rt.dispose_effect(old_id)
      let repl = rt.create_manual_effect(fn() { () })
      // Mark replacement as pending_rerun artificially to verify outer
      // run_effect_guarded_active does NOT clobber the new generation's flags!
      rt.effects[repl.index()].flags = rt.effects[repl.index()].flags |
        EFF_FLAG_PENDING_RERUN
      replacement_ref.val = Some(repl)
    })
    self_id_ref.val = Some(e)
    rt.manual_track(e, trig.id().unwrap())
    trig.set(1)
    let repl = replacement_ref.val.unwrap()
    assert_eq(repl.index(), e.index())
    assert_true(repl.gen() != e.gen())
    assert_true(rt.is_effect_alive(repl))
    assert_true(rt.effects[repl.index()].pending_rerun())
    rt.effects[repl.index()].flags = rt.effects[repl.index()].flags &
      EFF_FLAG_PENDING_RERUN.lnot()
    rt.dispose_effect(repl)
    assert_diagnostics_consistent(rt)

    // 2. Atom::new (flattened Mutable + hoisted default_atom_eq), Option[Int32],
    //    custom eq, on_change batch coalescing, and recycling Atom slots into Computed slots
    let opt_atom : Atom[Int32?] = Atom::new(rt, Some(1))
    let opt_changes : Array[(Int32?, Int32?)] = []
    let oc = on_change(rt, opt_atom, fn(old, next) {
      opt_changes.push((old, next))
    })
    opt_atom.set(Some(1)) // equal -> short-circuit
    opt_atom.set(None)
    rt.batch(fn() {
      opt_atom.set(Some(5))
      opt_atom.set(None) // back to pre-batch value -> 0 notifications
    })
    opt_atom.update(fn(_) { Some(42) })
    assert_eq(opt_changes, [(Some(1), None), (None, Some(42))])
    oc.dispose()

    // Recycle 64 Atom slots and reallocate them as Computeds to verify alloc_signal clean state
    let tmp_scope = rt.create_scope()
    let tmp_atoms : Array[Atom[Int32]] = []
    tmp_scope.with_scope(fn() {
      for k = 0; k < 64; k = k + 1 {
        let a = Atom::new(rt, k)
        a.set(k + 1)
        tmp_atoms.push(a)
      }
    })
    tmp_scope.dispose()
    assert_diagnostics_consistent(rt)

    let src = Atom::new(rt, 10)
    let comps : Array[Computed[Int32]] = []
    for k = 0; k < 64; k = k + 1 {
      let off = k
      comps.push(Computed::new(rt, fn() { src.get() + off }))
    }
    src.set(20)
    assert_eq(comps[0].get(), 20)
    assert_eq(comps[63].get(), 83)
    assert_diagnostics_consistent(rt)
  })

  root.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: zero-scope attach_probed_autorun_plain, lazy eval_scope materialization, and empty scope recycle" {
  let rt = Runtime::new()
  let a = Atom::new(rt, 1)
  let b = Atom::new(rt, 10)
  let mode = Atom::new(rt, 0)
  let log : Array[String] = []

  // 1. enter_lazy_scope + exit_lazy_scope with plain read -> zero ScopeSlot allocated
  let deps : Array[SignalId] = []
  rt.enter_lazy_scope()
  rt.enter_dep_probe(deps)
  let init_v = a.get() + mode.get()
  rt.exit_dep_probe()
  let lazy_sc = rt.exit_lazy_scope()
  assert_eq(init_v, 1)
  assert_true(lazy_sc is None)
  assert_eq(rt.diagnostics().created_scopes, 0)
  assert_eq(rt.diagnostics().active_scopes, 0)

  // 2. enter_lazy_scope + pause_collect_child creating detached atom -> STILL None (no materialization)
  let detached_ref : Ref[Atom[Int32]?] = Ref(None)
  rt.enter_lazy_scope()
  rt.pause_collect_child()
  detached_ref.val = Some(Atom::new(rt, 99))
  rt.resume_collect_child()
  let paused_sc = rt.exit_lazy_scope()
  assert_true(paused_sc is None)
  assert_eq(rt.diagnostics().created_scopes, 0)
  detached_ref.val.unwrap().dispose()

  // 3. attach_probed_autorun_plain with None initial_eval_scope stays zero-scope across plain reruns,
  //    lazily materializes on cleanup/child creation, and returns to None when back to plain!
  let child_atom_ref : Ref[Atom[Int32]?] = Ref(None)
  let queried_scope_some = Ref(false)
  let h = rt.attach_probed_autorun_plain(initial_eval_scope?=lazy_sc, deps, fn() {
    let m = mode.get()
    let v = a.get()
    if m == 0 {
      log.push("plain:" + v.to_string())
    } else if m == 1 {
      log.push("scoped:" + v.to_string() + ":" + b.get().to_string())
      rt.on_cleanup(fn() { log.push("clean1:" + v.to_string()) })
      rt.on_cleanup(fn() { log.push("clean2:" + v.to_string()) })
      child_atom_ref.val = Some(Atom::new(rt, v * 10))
    } else {
      // Explicitly query current_scope() without registering resources -> empty scope reused
      queried_scope_some.val = rt.current_scope() is Some(_)
      log.push("queried:" + v.to_string())
    }
  })
  assert_eq(rt.effects[h.id().index].eval_scope_idx, -1)
  assert_eq(rt.diagnostics().created_scopes, 0)
  assert_eq(rt.diagnostics().active_scopes, 0)
  assert_diagnostics_consistent(rt)

  // Plain rerun -> STILL zero scopes ever created!
  a.set(2)
  assert_eq(log, ["plain:2"])
  assert_eq(rt.effects[h.id().index].eval_scope_idx, -1)
  assert_eq(rt.diagnostics().created_scopes, 0)
  assert_eq(rt.diagnostics().active_scopes, 0)
  assert_diagnostics_consistent(rt)

  // Switch to m == 1 -> materializes eval_scope lazily, registers LIFO cleanups & owned child atom
  mode.set(1)
  assert_eq(log, ["plain:2", "scoped:2:10"])
  assert_true(rt.effects[h.id().index].eval_scope_idx >= 0)
  assert_eq(rt.diagnostics().created_scopes, 1)
  assert_eq(rt.diagnostics().active_scopes, 1)
  let child1 = child_atom_ref.val.unwrap()
  assert_true(child1.is_alive())
  assert_diagnostics_consistent(rt)

  // Switch back to m == 0 -> disposes previous eval_scope (LIFO cleanups + child1 disposed),
  // prunes `b` dep, and does NOT allocate a replacement eval_scope!
  mode.set(0)
  assert_eq(log, ["plain:2", "scoped:2:10", "clean2:2", "clean1:2", "plain:2"])
  assert_false(child1.is_alive())
  assert_eq(rt.effects[h.id().index].eval_scope_idx, -1)
  assert_eq(rt.diagnostics().active_scopes, 0)
  assert_eq(rt.diagnostics().created_scopes, 1)
  assert_diagnostics_consistent(rt)

  // `b` was pruned -> changing `b` triggers 0 reruns
  b.set(20)
  assert_eq(log.length(), 5)

  // Switch to m == 2 -> queries current_scope (materializes empty scope), then second run reuses it
  mode.set(2)
  assert_true(queried_scope_some.val)
  let created_after_q1 = rt.diagnostics().created_scopes
  let q_scope1_idx = rt.effects[h.id().index].eval_scope_idx
  let q_scope1_gen = rt.effects[h.id().index].eval_scope_gen
  assert_true(q_scope1_idx >= 0)
  a.set(3)
  assert_eq(rt.diagnostics().created_scopes, created_after_q1)
  assert_eq(rt.effects[h.id().index].eval_scope_idx, q_scope1_idx)
  assert_eq(rt.effects[h.id().index].eval_scope_gen, q_scope1_gen)
  assert_diagnostics_consistent(rt)

  h.dispose()
  assert_eq(rt.diagnostics().active_scopes, 0)
  assert_diagnostics_consistent(rt)

  // 4. Passing an EMPTY initial_eval_scope to attach_probed_autorun_plain recycles it immediately
  let empty_sc = rt.create_detached_scope()
  let empty_sc_idx = empty_sc.id().index
  let h_empty = rt.attach_probed_autorun_plain(
    initial_eval_scope=empty_sc,
    [a.id().unwrap()],
    fn() { ignore(a.get()) },
  )
  assert_false(empty_sc.is_alive())
  assert_eq(rt.effects[h_empty.id().index].eval_scope_idx, -1)
  assert_eq(rt.diagnostics().active_scopes, 0)
  assert_true(array_contains(rt.free_scopes, empty_sc_idx))
  assert_diagnostics_consistent(rt)
  h_empty.dispose()

  // 5. Self-disposing inside run_tracked_autorun_lazy before calling on_cleanup/Atom::new never leaks a scope
  let leaked_cleanup = Ref(false)
  let post_dispose_atom : Ref[Atom[Int32]?] = Ref(None)
  let h_self_ref : Ref[EffectHandle?] = Ref(None)
  let h_self = rt.attach_probed_autorun_plain([a.id().unwrap()], fn() {
    ignore(a.get())
    match h_self_ref.val {
      Some(handle) => handle.dispose()
      None => ()
    }
    rt.on_cleanup(fn() { leaked_cleanup.val = true })
    post_dispose_atom.val = Some(Atom::new(rt, 7))
  })
  h_self_ref.val = Some(h_self)
  a.set(4)
  assert_false(h_self.is_alive())
  assert_false(leaked_cleanup.val)
  assert_eq(rt.diagnostics().active_scopes, 0)
  let pa = post_dispose_atom.val.unwrap()
  assert_true(pa.is_alive())
  pa.dispose()
  assert_diagnostics_consistent(rt)

  a.dispose()
  b.dispose()
  mode.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: merged #6+#7+#9 lazy scope isolation across notify_signal_slot, flush, dispose_scope, and notify_kind re-entry" {
  let rt = Runtime::new()
  let spawned : Array[Atom[Int32]] = []
  let observed_scopes : Array[ScopeId?] = []

  // 1. Single-effect, linear-chain, multi-effect, batch flush, and dispose_scope
  //    triggered inside an unmaterialized enter_lazy_scope() must isolate it so
  //    the caller's lazy scope stays None and spawned atoms remain detached.
  let a_single = Atom::new(rt, 0)
  let e_single = rt.create_manual_effect_for_signal(a_single.id().unwrap(), fn() {
    observed_scopes.push(rt.current_scope())
    spawned.push(Atom::new(rt, a_single.peek()))
  })

  let a_chain = Atom::new(rt, 0)
  let c_chain = Computed::new(rt, fn() { a_chain.get() + 1 })
  let e_chain = rt.create_manual_effect_for_signal(c_chain.id(), fn() {
    observed_scopes.push(rt.current_scope())
    spawned.push(Atom::new(rt, c_chain.peek()))
  })

  let a_multi = Atom::new(rt, 0)
  let e_m1 = rt.create_manual_effect_for_signal(a_multi.id().unwrap(), fn() {
    observed_scopes.push(rt.current_scope())
    spawned.push(Atom::new(rt, 1))
  })
  let e_m2 = rt.create_manual_effect_for_signal(a_multi.id().unwrap(), fn() {
    observed_scopes.push(rt.current_scope())
    spawned.push(Atom::new(rt, 2))
  })

  let cl_scope = rt.create_detached_scope()
  cl_scope.on_cleanup(fn() {
    observed_scopes.push(rt.current_scope())
    spawned.push(Atom::new(rt, 99))
  })

  let created_scopes_before = rt.diagnostics().created_scopes
  rt.enter_lazy_scope()
  a_single.set(1)
  a_chain.set(1)
  a_multi.set(1)
  rt.batch(fn() {
    a_single.set(2)
    a_multi.set(2)
  })
  cl_scope.dispose()
  let materialized = rt.exit_lazy_scope()
  assert_true(materialized is None)
  assert_eq(rt.diagnostics().created_scopes, created_scopes_before)
  assert_eq(observed_scopes.length(), 8)
  for i = 0; i < observed_scopes.length(); i = i + 1 {
    assert_eq(observed_scopes[i], None)
  }
  assert_eq(spawned.length(), 8)
  for i = 0; i < spawned.length(); i = i + 1 {
    let sid = spawned[i].id().unwrap()
    assert_eq(rt.signals[sid.index].owner_idx, -1)
    spawned[i].dispose()
  }

  // 2. Autorun & attach_probed_autorun_plain (notify_kind != MANUAL) re-entry
  //    via run_effect_guarded_active + notify_signal_slot + QueueScheduler.
  let counter = Atom::new(rt, 0)
  let seen_auto : Array[Int32] = []
  let h_auto = autorun(rt, fn() {
    let v = counter.get()
    seen_auto.push(v)
    if v == 1 {
      counter.set(2)
    }
  })
  counter.set(1)
  assert_eq(seen_auto, [0, 1, 2])

  let q = QueueScheduler::new()
  let q_atom = Atom::new(rt, 0)
  let seen_probed : Array[Int32] = []
  let probe_deps : Array[SignalId] = []
  rt.enter_lazy_scope()
  rt.enter_dep_probe(probe_deps)
  seen_probed.push(q_atom.get())
  rt.exit_dep_probe()
  let probe_sc = rt.exit_lazy_scope()
  assert_true(probe_sc is None)
  let h_probed = rt.attach_probed_autorun_plain(scheduler=q, probe_deps, fn() {
    let v = q_atom.get()
    seen_probed.push(v)
    if v == 1 {
      q_atom.set(2)
    }
  })
  q_atom.set(1)
  q.flush()
  assert_eq(seen_probed, [0, 1, 2])

  h_probed.dispose()
  q_atom.dispose()
  h_auto.dispose()
  counter.dispose()
  rt.dispose_effect(e_m2)
  rt.dispose_effect(e_m1)
  a_multi.dispose()
  rt.dispose_effect(e_chain)
  c_chain.dispose()
  a_chain.dispose()
  rt.dispose_effect(e_single)
  a_single.dispose()
  assert_diagnostics_consistent(rt)
  assert_true(rt.diagnostics().is_clean())
}
