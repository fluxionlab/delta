///|
const FILTER_SHARED_DEP_THRESHOLD : Int32 = 8

///|
priv struct FilterSlot[T] {
  item : T
  mut src_idx : Int32
  mut matched : Bool
  mut pending_matched : Bool
  mut flip_queued : Bool
  mut alive : Bool
  mut effect : @core.EffectId?
  mut dep0 : @core.SignalId?
  mut extra_deps : Array[@core.SignalId]?
  mut item_scope : @core.OwnerScope?
}

///|
fn[T] count_matched_before(
  slots : Array[FilterSlot[T]],
  src_idx : Int32,
) -> Int32 {
  let mut count : Int32 = 0
  for i = 0; i < src_idx; i = i + 1 {
    if slots[i].matched {
      count += 1
    }
  }
  count
}

///|
fn dec_dep_count(
  dep_counts : Ref[Map[@core.SignalId, Int32]],
  sig : @core.SignalId,
) -> Unit {
  match dep_counts.val.get(sig) {
    Some(c) =>
      if c <= 1 {
        dep_counts.val.remove(sig)
        if dep_counts.val.is_empty() {
          dep_counts.val = Map([])
        }
      } else {
        dep_counts.val.set(sig, c - 1)
      }
    None => ()
  }
}

///|
fn[T] detach_slot_local_deps(
  rt : @core.Runtime,
  slot : FilterSlot[T],
  dep_counts : Ref[Map[@core.SignalId, Int32]],
  reactive_slot_count : Ref[Int32],
  update_counts : Bool,
) -> Unit {
  if update_counts {
    match slot.dep0 {
      Some(d0) => dec_dep_count(dep_counts, d0)
      None => ()
    }
    match slot.extra_deps {
      Some(extra) =>
        for i = 0; i < extra.length(); i = i + 1 {
          dec_dep_count(dep_counts, extra[i])
        }
      None => ()
    }
  }
  slot.dep0 = None
  slot.extra_deps = None
  match slot.effect {
    Some(eff) => {
      slot.effect = None
      reactive_slot_count.val -= 1
      rt.dispose_effect(eff)
    }
    None => ()
  }
}

///|
fn[T] dispose_filter_slot(
  rt : @core.Runtime,
  slot : FilterSlot[T],
  dep_counts : Ref[Map[@core.SignalId, Int32]],
  reactive_slot_count : Ref[Int32],
  custom_scope_count : Ref[Int32],
) -> Unit {
  slot.alive = false
  slot.flip_queued = false
  detach_slot_local_deps(rt, slot, dep_counts, reactive_slot_count, true)
  match slot.item_scope {
    Some(sc) => {
      slot.item_scope = None
      custom_scope_count.val -= 1
      sc.dispose()
    }
    None => ()
  }
}

///|
/// Reconciles `slots[i].matched` -> `slots[i].pending_matched` against
/// `writer` in a single $O(N)$ pass, merging adjacent changes (even across
/// unmatched gaps) into minimal strictly-monotone `ListPatch::Splice` runs
/// with zero `Array::remove` / `Array::insert` shifts.
fn[T] commit_filter_diff(
  slots : Array[FilterSlot[T]],
  writer : @list.RxListWriter[T],
) -> Unit {
  let n = slots.length()
  let mut any_changed = false
  for i = 0; i < n; i = i + 1 {
    if slots[i].matched != slots[i].pending_matched {
      any_changed = true
      break
    }
  }
  if !any_changed {
    for i = 0; i < n; i = i + 1 {
      slots[i].flip_queued = false
    }
    return
  }
  let want_patches = writer.has_patch_observers()
  let new_data : Array[T] = []
  let patches : Array[@patch.ListPatch[T]] = []
  let mut out_idx : Int32 = 0
  let mut first_changed : Int32 = -1
  let mut run_start : Int32 = -1
  let mut run_ins_cnt : Int32 = 0
  let mut run_del : Array[T] = []
  let mut run_ins : Array[T] = []
  for i = 0; i < n; i = i + 1 {
    let s = slots[i]
    let old_m = s.matched
    let new_m = s.pending_matched
    s.matched = new_m
    s.flip_queued = false
    if old_m && new_m {
      if run_start >= 0 {
        if want_patches {
          patches.push(
            @patch.ListPatch::Splice(
              start=run_start,
              delete_count=run_del.length(),
              deleted=run_del,
              inserted=run_ins,
            ),
          )
          run_del = []
          run_ins = []
        }
        out_idx = run_start + run_ins_cnt
        run_start = -1
        run_ins_cnt = 0
      }
      new_data.push(s.item)
      out_idx += 1
    } else if old_m && !new_m {
      if first_changed < 0 {
        first_changed = out_idx
      }
      if run_start < 0 {
        run_start = out_idx
      }
      if want_patches {
        run_del.push(s.item)
      }
    } else if !old_m && new_m {
      if first_changed < 0 {
        first_changed = out_idx
      }
      if run_start < 0 {
        run_start = out_idx
      }
      new_data.push(s.item)
      run_ins_cnt += 1
      if want_patches {
        run_ins.push(s.item)
      }
    }
  }
  if run_start >= 0 && want_patches {
    patches.push(
      @patch.ListPatch::Splice(
        start=run_start,
        delete_count=run_del.length(),
        deleted=run_del,
        inserted=run_ins,
      ),
    )
  }
  if new_data.is_empty() {
    writer.clear()
  } else {
    writer.commit_patches(new_data, patches, first_changed_idx=first_changed)
  }
}

///|
/// Incrementally filters elements of `source` into a read-only derived
/// `RxList[T]` strictly preserving source order.
pub fn[T] filter(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
  predicate : (T) -> Bool,
) -> @list.RxList[T] {
  filter_with_slots(source, scheduler, predicate, [])
}

///|
/// `filter` over a caller-provided (empty) per-element slot table, which
/// white-box tests inspect for retained elements.
fn[T] filter_with_slots(
  source : @list.RxList[T],
  scheduler : &@core.Scheduler?,
  predicate : (T) -> Bool,
  slots : Array[FilterSlot[T]],
) -> @list.RxList[T] {
  let rt = source.runtime()
  let in_initial_compute : Ref[Bool] = Ref(false)
  let reactive_slot_count : Ref[Int32] = Ref(0)
  let custom_scope_count : Ref[Int32] = Ref(0)
  let items_scope : Ref[@core.OwnerScope?] = Ref(None)
  let probe_scope : Ref[@core.OwnerScope?] = Ref(None)
  let probe_deps : Array[@core.SignalId] = []
  let local_deps_scratch : Array[@core.SignalId] = []
  let shared_deps : Ref[Map[@core.SignalId, Unit]] = Ref(Map([]))
  let shared_seen : Ref[Map[@core.SignalId, Bool]] = Ref(Map([]))
  let dep_counts : Ref[Map[@core.SignalId, Int32]] = Ref(Map([]))
  let shared_effect : Ref[@core.EffectId?] = Ref(None)
  let reconcile_sig : Ref[@core.SignalId?] = Ref(None)
  let reconcile_effect : Ref[@core.EffectId?] = Ref(None)
  let flipped_slots : Array[FilterSlot[T]] = []
  let current_eval_scope : Ref[@core.OwnerScope?] = Ref(None)
  let current_writer : Ref[@list.RxListWriter[T]?] = Ref(None)
  let staging_slots : Ref[Array[FilterSlot[T]]?] = Ref(None)
  let in_shared_pass : Ref[Bool] = Ref(false)

  let dispose_all_slots = fn() -> Unit {
    match probe_scope.val {
      Some(ps) => {
        probe_scope.val = None
        ps.dispose()
      }
      None => ()
    }
    match shared_effect.val {
      Some(eff) => {
        shared_effect.val = None
        rt.dispose_effect(eff)
      }
      None => ()
    }
    match reconcile_effect.val {
      Some(eff) => {
        reconcile_effect.val = None
        rt.dispose_effect(eff)
      }
      None => ()
    }
    match reconcile_sig.val {
      Some(sig) => {
        reconcile_sig.val = None
        rt.dispose_signal(sig)
      }
      None => ()
    }
    clear_and_release(probe_deps)
    clear_and_release(local_deps_scratch)
    clear_and_release(flipped_slots)
    shared_deps.val = Map([])
    shared_seen.val = Map([])
    dep_counts.val = Map([])
    if slots.is_empty() {
      match items_scope.val {
        Some(isc) => {
          items_scope.val = None
          isc.dispose()
        }
        None => ()
      }
      return
    }
    if custom_scope_count.val > 0 {
      match items_scope.val {
        Some(isc) => {
          items_scope.val = None
          isc.dispose()
        }
        None => ()
      }
      let snapshot = slots.copy()
      clear_and_release(slots)
      for i = 0; i < snapshot.length(); i = i + 1 {
        let s = snapshot[i]
        s.alive = false
        s.effect = None
        s.dep0 = None
        s.extra_deps = None
        s.flip_queued = false
        match s.item_scope {
          Some(sc) => {
            s.item_scope = None
            sc.dispose()
          }
          None => ()
        }
      }
    } else {
      clear_and_release(slots)
      match items_scope.val {
        Some(isc) => {
          items_scope.val = None
          isc.dispose()
        }
        None => ()
      }
    }
    custom_scope_count.val = 0
    reactive_slot_count.val = 0
  }

  let get_probe_scope = fn(eval_scope : @core.OwnerScope) -> @core.OwnerScope {
    match probe_scope.val {
      Some(ps) =>
        if ps.is_alive() {
          ps
        } else {
          rt.enter_scope(eval_scope)
          let ns = rt.create_scope()
          rt.exit_scope()
          probe_scope.val = Some(ns)
          ns
        }
      None => {
        rt.enter_scope(eval_scope)
        let ns = rt.create_scope()
        rt.exit_scope()
        probe_scope.val = Some(ns)
        ns
      }
    }
  }

  let get_items_scope = fn(eval_scope : @core.OwnerScope) -> @core.OwnerScope {
    match items_scope.val {
      Some(isc) =>
        if isc.is_alive() {
          isc
        } else {
          rt.enter_scope(eval_scope)
          let ns = rt.create_scope()
          rt.exit_scope()
          items_scope.val = Some(ns)
          ns
        }
      None => {
        rt.enter_scope(eval_scope)
        let ns = rt.create_scope()
        rt.exit_scope()
        items_scope.val = Some(ns)
        ns
      }
    }
  }

  let flush_pending_flips = fn(writer : @list.RxListWriter[T]) -> Unit {
    let flen = flipped_slots.length()
    if flen == 0 {
      return
    }
    if !writer.is_alive() {
      clear_and_release(flipped_slots)
      return
    }
    if flen == 1 {
      let s = flipped_slots[0]
      flipped_slots.clear()
      s.flip_queued = false
      if !s.alive || s.pending_matched == s.matched {
        return
      }
      let out_idx = count_matched_before(slots, s.src_idx)
      s.matched = s.pending_matched
      rt.enter_untrack()
      if s.matched {
        writer.insert_at(out_idx, s.item)
      } else {
        writer.remove_at(out_idx)
      }
      rt.exit_untrack()
      return
    }
    flipped_slots.clear()
    if flipped_slots.capacity() > 64 {
      flipped_slots.shrink_to_fit()
    }
    rt.enter_untrack()
    commit_filter_diff(slots, writer)
    rt.exit_untrack()
  }

  let ensure_reconcile_effect = fn(
    eval_scope : @core.OwnerScope,
    writer : @list.RxListWriter[T],
  ) -> @core.SignalId {
    match reconcile_sig.val {
      Some(sig) => sig
      None => {
        rt.enter_scope(eval_scope)
        let sig = rt.create_custom_signal()
        let eff = rt.create_manual_effect_for_signal(scheduler?, sig, fn() {
          flush_pending_flips(writer)
        })
        rt.exit_scope()
        reconcile_sig.val = Some(sig)
        reconcile_effect.val = Some(eff)
        sig
      }
    }
  }

  let queue_slot_flip = fn(
    eval_scope : @core.OwnerScope,
    writer : @list.RxListWriter[T],
    slot : FilterSlot[T],
    next_matched : Bool,
  ) -> Unit {
    slot.pending_matched = next_matched
    if !slot.flip_queued {
      slot.flip_queued = true
      let was_empty = flipped_slots.is_empty()
      flipped_slots.push(slot)
      if was_empty {
        let sig = ensure_reconcile_effect(eval_scope, writer)
        rt.notify_signal(sig)
      }
    }
  }

  // Forward-declared ref so `attach_local_deps` and `promote_shared_dep` can
  // both invoke the shared re-evaluation callback cleanly.
  let run_shared_pass_ref : Ref[(() -> Unit)?] = Ref(None)

  let ensure_shared_effect = fn(
    eval_scope : @core.OwnerScope,
  ) -> @core.EffectId {
    match shared_effect.val {
      Some(eff) => eff
      None => {
        rt.enter_scope(eval_scope)
        let eff = rt.create_manual_effect(scheduler?, fn() {
          match run_shared_pass_ref.val {
            Some(f) => f()
            None => ()
          }
        })
        rt.exit_scope()
        shared_effect.val = Some(eff)
        eff
      }
    }
  }

  // Forward-declared ref for attaching/updating a slot's item-local deps.
  let sync_slot_local_deps_ref : Ref[
    ((
      @core.OwnerScope,
      @list.RxListWriter[T],
      FilterSlot[T],
      Array[@core.SignalId],
    ) -> Unit)?,
  ] = Ref(None)

  let strip_shared_from_array = fn(
    arr : Array[FilterSlot[T]],
    sig : @core.SignalId,
  ) -> Unit {
    for i = 0; i < arr.length(); i = i + 1 {
      let s = arr[i]
      if !s.alive {
        continue
      }
      let d0 = match s.dep0 {
        Some(d) => d
        None => continue
      }
      if s.extra_deps is None {
        if d0 == sig {
          s.dep0 = None
          match s.effect {
            Some(eff) => {
              s.effect = None
              reactive_slot_count.val -= 1
              rt.dispose_effect(eff)
            }
            None => ()
          }
        }
      } else {
        let mut found = d0 == sig
        let extra = s.extra_deps.unwrap()
        if !found {
          for j = 0; j < extra.length(); j = j + 1 {
            if extra[j] == sig {
              found = true
              break
            }
          }
        }
        if found {
          let remaining : Array[@core.SignalId] = []
          if d0 != sig {
            remaining.push(d0)
          }
          for j = 0; j < extra.length(); j = j + 1 {
            if extra[j] != sig {
              remaining.push(extra[j])
            }
          }
          if remaining.is_empty() {
            s.dep0 = None
            s.extra_deps = None
            match s.effect {
              Some(eff) => {
                s.effect = None
                reactive_slot_count.val -= 1
                rt.dispose_effect(eff)
              }
              None => ()
            }
          } else {
            s.dep0 = Some(remaining[0])
            if remaining.length() == 1 {
              s.extra_deps = None
            } else {
              let next_extra : Array[@core.SignalId] = Array(
                capacity=remaining.length() - 1,
              )
              for j = 1; j < remaining.length(); j = j + 1 {
                next_extra.push(remaining[j])
              }
              s.extra_deps = Some(next_extra)
            }
            match s.effect {
              Some(eff) => {
                rt.clear_effect_deps(eff)
                for j = 0; j < remaining.length(); j = j + 1 {
                  rt.manual_track(eff, remaining[j])
                }
              }
              None => ()
            }
          }
        }
      }
    }
  }

  let strip_shared_from_existing_slots = fn(sig : @core.SignalId) -> Unit {
    strip_shared_from_array(slots, sig)
    match staging_slots.val {
      Some(st) => strip_shared_from_array(st, sig)
      None => ()
    }
  }

  let promote_shared_dep = fn(
    eval_scope : @core.OwnerScope,
    sig : @core.SignalId,
  ) -> Unit {
    if shared_deps.val.contains(sig) {
      return
    }
    shared_deps.val.set(sig, ())
    if in_shared_pass.val {
      shared_seen.val.set(sig, true)
    }
    dep_counts.val.remove(sig)
    if dep_counts.val.is_empty() {
      dep_counts.val = Map([])
    }
    let eff = ensure_shared_effect(eval_scope)
    rt.manual_track(eff, sig)
    strip_shared_from_existing_slots(sig)
  }

  let eval_slot_predicate = fn(
    eval_scope : @core.OwnerScope,
    writer : @list.RxListWriter[T],
    slot : FilterSlot[T],
    allow_queue_flip : Bool,
  ) -> Bool {
    if !slot.alive || !writer.is_alive() {
      return false
    }
    match slot.item_scope {
      Some(sc) => {
        slot.item_scope = None
        custom_scope_count.val -= 1
        sc.dispose()
        if !slot.alive || !writer.is_alive() {
          return false
        }
      }
      None => ()
    }
    let ps = get_probe_scope(eval_scope)
    probe_deps.clear()
    rt.enter_scope(ps)
    rt.enter_dep_probe(probe_deps)
    let next_matched = predicate(slot.item)
    rt.exit_dep_probe()
    rt.exit_scope()
    if !slot.alive || !writer.is_alive() {
      if !rt.is_scope_empty(ps.id()) || !ps.is_alive() {
        probe_scope.val = None
        ps.dispose()
      }
      probe_deps.clear()
      return false
    }
    if !rt.is_scope_empty(ps.id()) || !ps.is_alive() {
      probe_scope.val = None
      slot.item_scope = Some(ps)
      custom_scope_count.val += 1
    }
    // Separate shared deps from item-local deps.
    local_deps_scratch.clear()
    let has_shared = !shared_deps.val.is_empty()
    let track_seen = in_shared_pass.val
    for i = 0; i < probe_deps.length(); i = i + 1 {
      let d = probe_deps[i]
      if has_shared && shared_deps.val.contains(d) {
        if track_seen {
          shared_seen.val.set(d, true)
        }
      } else {
        local_deps_scratch.push(d)
      }
    }
    probe_deps.clear()
    match sync_slot_local_deps_ref.val {
      Some(sync_fn) => sync_fn(eval_scope, writer, slot, local_deps_scratch)
      None => ()
    }
    local_deps_scratch.clear()
    if in_initial_compute.val {
      slot.matched = next_matched
      slot.pending_matched = next_matched
    } else if allow_queue_flip {
      if next_matched != slot.pending_matched {
        queue_slot_flip(eval_scope, writer, slot, next_matched)
      }
    } else {
      slot.pending_matched = next_matched
    }
    true
  }

  let sync_slot_local_deps = fn(
    eval_scope : @core.OwnerScope,
    writer : @list.RxListWriter[T],
    slot : FilterSlot[T],
    local_deps : Array[@core.SignalId],
  ) -> Unit {
    let llen = local_deps.length()
    if llen == 0 {
      if slot.dep0 is Some(_) || slot.effect is Some(_) {
        detach_slot_local_deps(rt, slot, dep_counts, reactive_slot_count, true)
      }
      return
    }
    // Fast path: 1 local dep unchanged -> 0 graph mutations, 0 map ops!
    if llen == 1 && slot.extra_deps is None && slot.effect is Some(_) {
      match slot.dep0 {
        Some(prev_d0) => if prev_d0 == local_deps[0] { return }
        None => ()
      }
    }
    // Fast path: exact match for multiple local deps -> 0 graph mutations.
    if llen > 1 && slot.effect is Some(_) {
      match (slot.dep0, slot.extra_deps) {
        (Some(prev_d0), Some(extra)) =>
          if extra.length() == llen - 1 && prev_d0 == local_deps[0] {
            let mut same = true
            for i = 1; i < llen; i = i + 1 {
              if extra[i - 1] != local_deps[i] {
                same = false
                break
              }
            }
            if same {
              return
            }
          }
        _ => ()
      }
    }
    // Check if any local dep crosses the shared promotion threshold.
    // First remove old dep_counts for this slot.
    match slot.dep0 {
      Some(prev_d0) => dec_dep_count(dep_counts, prev_d0)
      None => ()
    }
    match slot.extra_deps {
      Some(extra) =>
        for i = 0; i < extra.length(); i = i + 1 {
          dec_dep_count(dep_counts, extra[i])
        }
      None => ()
    }
    let filtered_local : Array[@core.SignalId] = Array(capacity=llen)
    for i = 0; i < llen; i = i + 1 {
      let d = local_deps[i]
      if shared_deps.val.contains(d) {
        continue
      }
      let next_c = dep_counts.val.get(d).unwrap_or(0) + 1
      if next_c >= FILTER_SHARED_DEP_THRESHOLD {
        promote_shared_dep(eval_scope, d)
      } else {
        dep_counts.val.set(d, next_c)
        filtered_local.push(d)
      }
    }
    let flen = filtered_local.length()
    if flen == 0 {
      slot.dep0 = None
      slot.extra_deps = None
      match slot.effect {
        Some(eff) => {
          slot.effect = None
          reactive_slot_count.val -= 1
          rt.dispose_effect(eff)
        }
        None => ()
      }
      return
    }
    let d0 = filtered_local[0]
    slot.dep0 = Some(d0)
    if flen == 1 {
      slot.extra_deps = None
    } else {
      let extra : Array[@core.SignalId] = Array(capacity=flen - 1)
      for i = 1; i < flen; i = i + 1 {
        extra.push(filtered_local[i])
      }
      slot.extra_deps = Some(extra)
    }
    match slot.effect {
      Some(eff) => {
        rt.clear_effect_deps(eff)
        for i = 0; i < flen; i = i + 1 {
          rt.manual_track(eff, filtered_local[i])
        }
      }
      None => {
        let isc = get_items_scope(eval_scope)
        rt.enter_scope(isc)
        let eff = if flen == 1 {
          rt.create_manual_effect_for_signal(scheduler?, d0, fn() {
            ignore(eval_slot_predicate(eval_scope, writer, slot, true))
          })
        } else {
          let e = rt.create_manual_effect(scheduler?, fn() {
            ignore(eval_slot_predicate(eval_scope, writer, slot, true))
          })
          for i = 0; i < flen; i = i + 1 {
            rt.manual_track(e, filtered_local[i])
          }
          e
        }
        rt.exit_scope()
        slot.effect = Some(eff)
        reactive_slot_count.val += 1
      }
    }
  }
  sync_slot_local_deps_ref.val = Some(sync_slot_local_deps)

  let run_shared_pass = fn() -> Unit {
    let writer = match current_writer.val {
      Some(w) => w
      None => return
    }
    let eval_scope = match current_eval_scope.val {
      Some(sc) => sc
      None => return
    }
    if !writer.is_alive() || slots.is_empty() {
      return
    }
    // Discard stale per-item queued flips since we re-evaluate every slot fresh.
    if !flipped_slots.is_empty() {
      for i = 0; i < flipped_slots.length(); i = i + 1 {
        flipped_slots[i].flip_queued = false
      }
      flipped_slots.clear()
    }
    shared_seen.val = Map([])
    in_shared_pass.val = true
    let n = slots.length()
    for i = 0; i < n; i = i + 1 {
      if !writer.is_alive() {
        in_shared_pass.val = false
        shared_seen.val = Map([])
        return
      }
      slots[i].src_idx = i
      if !eval_slot_predicate(eval_scope, writer, slots[i], false) {
        if !writer.is_alive() {
          in_shared_pass.val = false
          shared_seen.val = Map([])
          return
        }
      }
    }
    in_shared_pass.val = false
    // Prune any shared dep no longer read by any slot.
    let mut pruned = false
    let keep_shared : Array[@core.SignalId] = []
    for k, _ in shared_deps.val {
      if shared_seen.val.contains(k) {
        keep_shared.push(k)
      } else {
        pruned = true
      }
    }
    shared_seen.val = Map([])
    if pruned {
      shared_deps.val = Map([])
      for i = 0; i < keep_shared.length(); i = i + 1 {
        shared_deps.val.set(keep_shared[i], ())
      }
      match shared_effect.val {
        Some(eff) =>
          if keep_shared.is_empty() {
            shared_effect.val = None
            rt.dispose_effect(eff)
          } else {
            rt.clear_effect_deps(eff)
            for i = 0; i < keep_shared.length(); i = i + 1 {
              rt.manual_track(eff, keep_shared[i])
            }
          }
        None => ()
      }
    }
    rt.enter_untrack()
    commit_filter_diff(slots, writer)
    rt.exit_untrack()
  }
  run_shared_pass_ref.val = Some(run_shared_pass)

  let make_slot = fn(
    eval_scope : @core.OwnerScope,
    writer : @list.RxListWriter[T],
    item : T,
    initial_src_idx : Int32,
  ) -> FilterSlot[T] {
    let ps = get_probe_scope(eval_scope)
    probe_deps.clear()
    rt.enter_scope(ps)
    rt.enter_dep_probe(probe_deps)
    let matched = predicate(item)
    rt.exit_dep_probe()
    rt.exit_scope()
    let is_empty = rt.is_scope_empty(ps.id())
    let alive = ps.is_alive()
    let item_scope : @core.OwnerScope? = if is_empty && alive {
      None
    } else {
      probe_scope.val = None
      custom_scope_count.val += 1
      Some(ps)
    }
    let slot : FilterSlot[T] = {
      item,
      src_idx: initial_src_idx,
      matched,
      pending_matched: matched,
      flip_queued: false,
      alive,
      effect: None,
      dep0: None,
      extra_deps: None,
      item_scope,
    }
    if !probe_deps.is_empty() && alive {
      local_deps_scratch.clear()
      let has_shared = !shared_deps.val.is_empty()
      for i = 0; i < probe_deps.length(); i = i + 1 {
        let d = probe_deps[i]
        if !(has_shared && shared_deps.val.contains(d)) {
          local_deps_scratch.push(d)
        }
      }
      probe_deps.clear()
      if !local_deps_scratch.is_empty() {
        sync_slot_local_deps(eval_scope, writer, slot, local_deps_scratch)
        local_deps_scratch.clear()
      }
    } else {
      probe_deps.clear()
    }
    slot
  }

  @list.RxList::derived(
    rt,
    scheduler?,
    compute=fn(ctx, writer) {
      dispose_all_slots()
      ctx.track_channel_same(source.patch_channel())
      ctx.on_cleanup(fn() {
        current_eval_scope.val = None
        current_writer.val = None
        dispose_all_slots()
      })
      let eval_scope = ctx.scope()
      current_eval_scope.val = Some(eval_scope)
      current_writer.val = Some(writer)
      let items = source.peek_array()
      let len = items.length()
      in_initial_compute.val = true
      defer {
        in_initial_compute.val = false
      }
      let result : Array[T] = []
      for i = 0; i < len; i = i + 1 {
        if !writer.is_alive() {
          break
        }
        let slot = make_slot(eval_scope, writer, items[i], i)
        if !writer.is_alive() {
          dispose_filter_slot(
            rt, slot, dep_counts, reactive_slot_count, custom_scope_count,
          )
          break
        }
        slots.push(slot)
        if slot.matched {
          result.push(slot.item)
        }
      }
      result
    },
    apply_patch=fn(ctx, writer, patches) {
      let eval_scope = ctx.scope()
      current_eval_scope.val = Some(eval_scope)
      current_writer.val = Some(writer)
      if !flipped_slots.is_empty() {
        flush_pending_flips(writer)
      }
      for p_idx = 0; p_idx < patches.length(); p_idx = p_idx + 1 {
        if !writer.is_alive() {
          return @patch.PatchApplyResult::Applied
        }
        match patches[p_idx] {
          @patch.ListPatch::Splice(start~, delete_count=_, deleted~, inserted~) => {
            let actual_del = deleted.length()
            let ins_len = inserted.length()
            let cur_len = slots.length()
            // Fast path 1: tail push / append (zero intermediate array).
            if actual_del == 0 && start == cur_len {
              if ins_len == 1 {
                let slot = make_slot(eval_scope, writer, inserted[0], cur_len)
                if !writer.is_alive() {
                  dispose_filter_slot(
                    rt, slot, dep_counts, reactive_slot_count, custom_scope_count,
                  )
                  return @patch.PatchApplyResult::Applied
                }
                slots.push(slot)
                if slot.matched {
                  writer.push(slot.item)
                }
              } else if ins_len > 1 {
                let new_matched : Array[T] = []
                for i = 0; i < ins_len; i = i + 1 {
                  let slot = make_slot(
                    eval_scope,
                    writer,
                    inserted[i],
                    cur_len + i,
                  )
                  if !writer.is_alive() {
                    dispose_filter_slot(
                      rt, slot, dep_counts, reactive_slot_count, custom_scope_count,
                    )
                    return @patch.PatchApplyResult::Applied
                  }
                  slots.push(slot)
                  if slot.matched {
                    new_matched.push(slot.item)
                  }
                }
                if !new_matched.is_empty() {
                  ignore(
                    writer.splice(writer.peek_length(), 0, inserted=new_matched),
                  )
                }
              }
              continue
            }
            // Fast path 2: single tail pop.
            if actual_del == 1 && ins_len == 0 && start == cur_len - 1 {
              let removed = pop_released(slots).unwrap()
              let was_matched = removed.matched
              dispose_filter_slot(
                rt, removed, dep_counts, reactive_slot_count, custom_scope_count,
              )
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
              if was_matched {
                ignore(writer.pop())
              }
              continue
            }
            // Fast path 3: full splice-to-empty (e.g. `splice(0, len)`).
            if start == 0 && actual_del == cur_len && ins_len == 0 {
              let prev_out_len = writer.peek_length()
              dispose_all_slots()
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
              if prev_out_len > 0 {
                ignore(writer.splice(0, prev_out_len))
              }
              continue
            }
            let out_start = if start == cur_len {
              writer.peek_length()
            } else {
              count_matched_before(slots, start)
            }
            let del_end = start + actual_del
            let mut del_matched : Int32 = 0
            if actual_del > 0 {
              let deleted_slots : Array[FilterSlot[T]] = Array(
                capacity=actual_del,
              )
              for i = start; i < del_end; i = i + 1 {
                if slots[i].matched {
                  del_matched += 1
                }
                deleted_slots.push(slots[i])
              }
              for i = 0; i < deleted_slots.length(); i = i + 1 {
                dispose_filter_slot(
                  rt,
                  deleted_slots[i],
                  dep_counts,
                  reactive_slot_count,
                  custom_scope_count,
                )
              }
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
            }
            let new_slots : Array[FilterSlot[T]] = Array(capacity=ins_len)
            let new_matched : Array[T] = []
            staging_slots.val = Some(new_slots)
            for i = 0; i < ins_len; i = i + 1 {
              if !writer.is_alive() {
                break
              }
              let slot = make_slot(eval_scope, writer, inserted[i], start + i)
              new_slots.push(slot)
              if slot.matched {
                new_matched.push(slot.item)
              }
            }
            staging_slots.val = None
            if !writer.is_alive() {
              for i = 0; i < new_slots.length(); i = i + 1 {
                dispose_filter_slot(
                  rt,
                  new_slots[i],
                  dep_counts,
                  reactive_slot_count,
                  custom_scope_count,
                )
              }
              return @patch.PatchApplyResult::Applied
            }
            splice_array(slots, start, actual_del, new_slots)
            if ins_len != actual_del && reactive_slot_count.val > 0 {
              for i = start + ins_len; i < slots.length(); i = i + 1 {
                slots[i].src_idx = i
              }
            }
            if del_matched > 0 || !new_matched.is_empty() {
              ignore(
                writer.splice(out_start, del_matched, inserted=new_matched),
              )
            }
          }
          @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
            let old_matched = slots[index].matched
            dispose_filter_slot(
              rt,
              slots[index],
              dep_counts,
              reactive_slot_count,
              custom_scope_count,
            )
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            let new_slot = make_slot(eval_scope, writer, new_value, index)
            if !writer.is_alive() {
              dispose_filter_slot(
                rt, new_slot, dep_counts, reactive_slot_count, custom_scope_count,
              )
              return @patch.PatchApplyResult::Applied
            }
            slots[index] = new_slot
            match (old_matched, new_slot.matched) {
              (true, true) => {
                let out_idx = count_matched_before(slots, index)
                writer.set(out_idx, new_value)
              }
              (true, false) => {
                let out_idx = count_matched_before(slots, index)
                writer.remove_at(out_idx)
              }
              (false, true) => {
                let out_idx = count_matched_before(slots, index)
                writer.insert_at(out_idx, new_value)
              }
              (false, false) => ()
            }
          }
          @patch.ListPatch::Reorder(info) => {
            let len = slots.length()
            let old_out : Array[Int32] = Array(capacity=len)
            let mut matched_cnt : Int32 = 0
            for i = 0; i < len; i = i + 1 {
              if slots[i].matched {
                old_out.push(matched_cnt)
                matched_cnt += 1
              } else {
                old_out.push(-1)
              }
            }
            info.apply_to_array(slots)
            info.apply_to_array(old_out)
            info.for_each_moved_dest(fn(new_idx) {
              slots[new_idx].src_idx = new_idx
            })
            if matched_cnt >= 2 {
              let filtered_moves : Array[(Int32, Int32)] = []
              let mut new_out : Int32 = 0
              for i = 0; i < len; i = i + 1 {
                if slots[i].matched {
                  let old_pos = old_out[i]
                  if old_pos != new_out {
                    filtered_moves.push((old_pos, new_out))
                  }
                  new_out += 1
                }
              }
              if !filtered_moves.is_empty() {
                writer.reorder(filtered_moves)
              }
            }
          }
          @patch.ListPatch::Clear(deleted=_) => {
            dispose_all_slots()
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            writer.clear()
          }
          @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
            dispose_all_slots()
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            let new_len = new_items.length()
            let new_matched : Array[T] = []
            for i = 0; i < new_len; i = i + 1 {
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
              let slot = make_slot(eval_scope, writer, new_items[i], i)
              if !writer.is_alive() {
                dispose_filter_slot(
                  rt, slot, dep_counts, reactive_slot_count, custom_scope_count,
                )
                return @patch.PatchApplyResult::Applied
              }
              slots.push(slot)
              if slot.matched {
                new_matched.push(slot.item)
              }
            }
            writer.replace_data(new_matched)
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}
