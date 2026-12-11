///|
priv struct FilterSlot[T] {
  item : T
  mut src_idx : Int32
  mut matched : Bool
  mut alive : Bool
  mut has_effect : Bool
  mut effect : @core.EffectHandle?
  mut item_scope : @core.OwnerScope?
}

///|
fn[T] dispose_filter_slot(
  slot : FilterSlot[T],
  reactive_slot_count : Ref[Int32],
  custom_scope_count : Ref[Int32],
) -> Unit {
  slot.alive = false
  if slot.has_effect {
    slot.has_effect = false
    reactive_slot_count.val -= 1
  }
  match slot.effect {
    Some(eff) => {
      slot.effect = None
      eff.dispose()
    }
    None => ()
  }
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
  let dispose_all_slots = fn() -> Unit {
    match probe_scope.val {
      Some(ps) => {
        probe_scope.val = None
        ps.dispose()
      }
      None => ()
    }
    clear_and_release(probe_deps)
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
        s.has_effect = false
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
    let has_deps = !probe_deps.is_empty()
    let is_empty = rt.is_scope_empty(ps.id())
    let alive = ps.is_alive()
    if !has_deps && is_empty && alive {
      {
        item,
        src_idx: initial_src_idx,
        matched,
        alive: true,
        has_effect: false,
        effect: None,
        item_scope: None,
      }
    } else if has_deps && is_empty && alive {
      let slot : FilterSlot[T] = {
        item,
        src_idx: initial_src_idx,
        matched,
        alive: true,
        has_effect: true,
        effect: None,
        item_scope: None,
      }
      reactive_slot_count.val += 1
      let isc = get_items_scope(eval_scope)
      rt.enter_scope(isc)
      let eff = rt.attach_probed_autorun_plain(scheduler?, probe_deps, fn() {
        if !slot.alive || !writer.is_alive() {
          return
        }
        let next_matched = predicate(slot.item)
        if !slot.alive || !writer.is_alive() {
          return
        }
        if next_matched == slot.matched {
          return
        }
        if in_initial_compute.val {
          slot.matched = next_matched
          return
        }
        let out_idx = count_matched_before(slots, slot.src_idx)
        slot.matched = next_matched
        rt.enter_untrack()
        if next_matched {
          ignore(writer.splice(out_idx, 0, inserted=[slot.item]))
        } else {
          ignore(writer.splice(out_idx, 1))
        }
        rt.exit_untrack()
      })
      rt.exit_scope()
      slot.effect = Some(eff)
      probe_deps.clear()
      slot
    } else {
      probe_scope.val = None
      custom_scope_count.val += 1
      let slot : FilterSlot[T] = {
        item,
        src_idx: initial_src_idx,
        matched,
        alive,
        has_effect: false,
        effect: None,
        item_scope: Some(ps),
      }
      if has_deps && alive {
        rt.enter_scope(eval_scope)
        let item_scope = rt.create_scope()
        rt.exit_scope()
        slot.item_scope = Some(item_scope)
        slot.has_effect = true
        reactive_slot_count.val += 1
        rt.enter_scope(item_scope)
        ignore(
          rt.attach_probed_autorun_plain(
            scheduler?,
            initial_eval_scope=ps,
            probe_deps,
            fn() {
              if !slot.alive || !writer.is_alive() {
                return
              }
              let next_matched = predicate(slot.item)
              if !slot.alive || !writer.is_alive() {
                return
              }
              if next_matched == slot.matched {
                return
              }
              if in_initial_compute.val {
                slot.matched = next_matched
                return
              }
              let out_idx = count_matched_before(slots, slot.src_idx)
              slot.matched = next_matched
              rt.enter_untrack()
              if next_matched {
                ignore(writer.splice(out_idx, 0, inserted=[slot.item]))
              } else {
                ignore(writer.splice(out_idx, 1))
              }
              rt.exit_untrack()
            },
          ),
        )
        rt.exit_scope()
      }
      probe_deps.clear()
      slot
    }
  }
  @list.RxList::derived(
    rt,
    scheduler?,
    compute=fn(ctx, writer) {
      dispose_all_slots()
      ctx.track_channel_same(source.patch_channel())
      ctx.on_cleanup(dispose_all_slots)
      let eval_scope = ctx.scope()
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
          dispose_filter_slot(slot, reactive_slot_count, custom_scope_count)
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
                    slot, reactive_slot_count, custom_scope_count,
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
                      slot, reactive_slot_count, custom_scope_count,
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
                removed, reactive_slot_count, custom_scope_count,
              )
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
              if was_matched {
                ignore(writer.pop())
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
                  deleted_slots[i],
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
            if !writer.is_alive() {
              for i = 0; i < new_slots.length(); i = i + 1 {
                dispose_filter_slot(
                  new_slots[i],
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
              slots[index],
              reactive_slot_count,
              custom_scope_count,
            )
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            let new_slot = make_slot(eval_scope, writer, new_value, index)
            if !writer.is_alive() {
              dispose_filter_slot(
                new_slot, reactive_slot_count, custom_scope_count,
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
                ignore(writer.splice(out_idx, 1))
              }
              (false, true) => {
                let out_idx = count_matched_before(slots, index)
                ignore(writer.splice(out_idx, 0, inserted=[new_value]))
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
                  slot, reactive_slot_count, custom_scope_count,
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
