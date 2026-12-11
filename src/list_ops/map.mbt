///|
/// Per-item execution context passed to `map_with_index` callbacks.
///
/// Provides lifecycle cleanup registration (`on_cleanup`) and access to the
/// element's dedicated `OwnerScope` (`scope`).
pub struct MapContext {
  priv item_scope : @core.OwnerScope
  priv track_ctx : @core.TrackContext?
}

///|
/// Registers a cleanup callback for the current mapped item evaluation.
///
/// Under reactive item tracking (`map_with_index`), registered cleanups run in
/// LIFO order before the item's next reactive re-evaluation as well as when
/// the item is removed, replaced, cleared, or the derived list is disposed.
pub fn MapContext::on_cleanup(self : MapContext, cb : () -> Unit) -> Unit {
  match self.track_ctx {
    Some(tctx) => tctx.on_cleanup(cb)
    None => self.item_scope.on_cleanup(cb)
  }
}

///|
/// Returns the dedicated `OwnerScope` owning this mapped item slot.
pub fn MapContext::scope(self : MapContext) -> @core.OwnerScope {
  self.item_scope
}

///|
priv struct MapSlot[T, U] {
  item : T
  mut idx : Int32
  mut alive : Bool
  mut has_effect : Bool
  mut effect : @core.EffectHandle?
  mut value : U?
  mut item_scope : @core.OwnerScope?
  index_atom : @core.Atom[Int32]?
}

///|
fn[T, U] dispose_map_slot(
  rt : @core.Runtime,
  slot : MapSlot[T, U],
  reactive_slot_count : Ref[Int32],
  custom_scope_count : Ref[Int32],
  on_cleanup : ((U) -> Unit)?,
) -> Unit {
  let prev_val = slot.value
  slot.value = None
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
  match (prev_val, on_cleanup) {
    (Some(u), Some(cb)) => {
      rt.enter_untrack()
      cb(u)
      rt.exit_untrack()
    }
    _ => ()
  }
}

///|
fn[T, U] map_impl(
  source : @list.RxList[T],
  with_index : Bool,
  skip_item_effect : Bool,
  on_cleanup : ((U) -> Unit)?,
  before_patch : ((@patch.ListPatch[T]) -> Unit)?,
  scheduler : &@core.Scheduler?,
  slots : Array[MapSlot[T, U]],
  eval_fn : (T, @core.Atom[Int32]?, MapContext) -> U,
) -> @list.RxList[U] {
  let rt = source.runtime()
  let in_initial_compute : Ref[Bool] = Ref(false)
  let initial_results : Ref[Array[U]] = Ref([])
  let reactive_slot_count : Ref[Int32] = Ref(0)
  let custom_scope_count : Ref[Int32] = Ref(0)
  let items_scope : Ref[@core.OwnerScope?] = Ref(None)
  let pure_mode : Ref[Bool] = Ref(!with_index && on_cleanup is None)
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
    pure_mode.val = !with_index && on_cleanup is None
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
    if custom_scope_count.val > 0 || on_cleanup is Some(_) {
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
        let prev_val = s.value
        s.value = None
        s.alive = false
        s.has_effect = false
        s.effect = None
        match s.item_scope {
          Some(sc) => {
            s.item_scope = None
            sc.dispose()
          }
          None => ()
        }
        match (prev_val, on_cleanup) {
          (Some(u), Some(cb)) => {
            rt.enter_untrack()
            cb(u)
            rt.exit_untrack()
          }
          _ => ()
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
    writer : @list.RxListWriter[U],
    item : T,
    initial_idx : Int32,
  ) -> (MapSlot[T, U], U) {
    if !with_index {
      let ps = get_probe_scope(eval_scope)
      if skip_item_effect {
        rt.enter_untrack()
        rt.enter_scope(ps)
        let val = eval_fn(item, None, { item_scope: ps, track_ctx: None, })
        rt.exit_scope()
        rt.exit_untrack()
        let is_empty = rt.is_scope_empty(ps.id())
        let owned_scope : @core.OwnerScope? = if is_empty && ps.is_alive() {
          None
        } else {
          probe_scope.val = None
          custom_scope_count.val += 1
          Some(ps)
        }
        let alive = ps.is_alive()
        let slot : MapSlot[T, U] = {
          item,
          idx: initial_idx,
          alive,
          has_effect: false,
          effect: None,
          value: if alive {
            Some(val)
          } else {
            None
          },
          item_scope: owned_scope,
          index_atom: None,
        }
        (slot, val)
      } else {
        probe_deps.clear()
        rt.enter_scope(ps)
        rt.enter_dep_probe(probe_deps)
        let val = eval_fn(item, None, { item_scope: ps, track_ctx: None, })
        rt.exit_dep_probe()
        rt.exit_scope()
        let has_deps = !probe_deps.is_empty()
        let is_empty = rt.is_scope_empty(ps.id())
        let alive = ps.is_alive()
        if !has_deps && is_empty && alive {
          let slot : MapSlot[T, U] = {
            item,
            idx: initial_idx,
            alive: true,
            has_effect: false,
            effect: None,
            value: Some(val),
            item_scope: None,
            index_atom: None,
          }
          (slot, val)
        } else if has_deps && is_empty && alive {
          let slot : MapSlot[T, U] = {
            item,
            idx: initial_idx,
            alive: true,
            has_effect: true,
            effect: None,
            value: Some(val),
            item_scope: None,
            index_atom: None,
          }
          reactive_slot_count.val += 1
          let isc = get_items_scope(eval_scope)
          rt.enter_scope(isc)
          let eff = rt.attach_probed_autorun_plain(scheduler?, probe_deps, fn() {
            if !slot.alive || !writer.is_alive() {
              return
            }
            let next_u = eval_fn(slot.item, None, {
              item_scope: isc,
              track_ctx: None,
            })
            if !slot.alive || !writer.is_alive() {
              match on_cleanup {
                Some(cb) => {
                  rt.enter_untrack()
                  cb(next_u)
                  rt.exit_untrack()
                }
                None => ()
              }
              return
            }
            let prev_u = slot.value
            slot.value = Some(next_u)
            rt.enter_untrack()
            if in_initial_compute.val {
              if slot.idx >= 0 && slot.idx < initial_results.val.length() {
                initial_results.val[slot.idx] = next_u
              }
            } else {
              writer.set(slot.idx, next_u)
            }
            match (prev_u, on_cleanup) {
              (Some(old_u), Some(cb)) => cb(old_u)
              _ => ()
            }
            rt.exit_untrack()
          })
          rt.exit_scope()
          slot.effect = Some(eff)
          probe_deps.clear()
          (slot, val)
        } else {
          probe_scope.val = None
          custom_scope_count.val += 1
          let slot : MapSlot[T, U] = {
            item,
            idx: initial_idx,
            alive,
            has_effect: false,
            effect: None,
            value: if alive {
              Some(val)
            } else {
              None
            },
            item_scope: Some(ps),
            index_atom: None,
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
                  let next_u = eval_fn(slot.item, None, {
                    item_scope,
                    track_ctx: None,
                  })
                  if !slot.alive || !writer.is_alive() {
                    match on_cleanup {
                      Some(cb) => {
                        rt.enter_untrack()
                        cb(next_u)
                        rt.exit_untrack()
                      }
                      None => ()
                    }
                    return
                  }
                  let prev_u = slot.value
                  slot.value = Some(next_u)
                  rt.enter_untrack()
                  if in_initial_compute.val {
                    if slot.idx >= 0 && slot.idx < initial_results.val.length() {
                      initial_results.val[slot.idx] = next_u
                    }
                  } else {
                    writer.set(slot.idx, next_u)
                  }
                  match (prev_u, on_cleanup) {
                    (Some(old_u), Some(cb)) => cb(old_u)
                    _ => ()
                  }
                  rt.exit_untrack()
                },
              ),
            )
            rt.exit_scope()
          }
          probe_deps.clear()
          (slot, val)
        }
      }
    } else {
      rt.enter_scope(eval_scope)
      let item_scope = rt.create_scope()
      rt.exit_scope()
      rt.enter_scope(item_scope)
      let index_atom : @core.Atom[Int32]? = Some(
        @core.Atom::new(rt, initial_idx),
      )
      rt.exit_scope()
      let slot : MapSlot[T, U] = {
        item,
        idx: initial_idx,
        alive: true,
        has_effect: true,
        effect: None,
        value: None,
        item_scope: Some(item_scope),
        index_atom,
      }
      custom_scope_count.val += 1
      reactive_slot_count.val += 1
      let is_first : Ref[Bool] = Ref(true)
      let initial_val : Ref[U?] = Ref(None)
      rt.enter_scope(item_scope)
      ignore(
        @core.autorun_with_options(rt, scheduler?, fn(track_ctx) {
          if is_first.val {
            is_first.val = false
            let ctx : MapContext = { item_scope, track_ctx: Some(track_ctx), }
            let u = eval_fn(slot.item, slot.index_atom, ctx)
            if !item_scope.is_alive() {
              slot.alive = false
            } else {
              slot.value = Some(u)
            }
            initial_val.val = Some(u)
          } else {
            if !slot.alive || !writer.is_alive() {
              return
            }
            let ctx : MapContext = { item_scope, track_ctx: Some(track_ctx), }
            let next_u = eval_fn(slot.item, slot.index_atom, ctx)
            if !slot.alive || !writer.is_alive() {
              match on_cleanup {
                Some(cb) => {
                  rt.enter_untrack()
                  cb(next_u)
                  rt.exit_untrack()
                }
                None => ()
              }
              return
            }
            let prev_u = slot.value
            slot.value = Some(next_u)
            rt.enter_untrack()
            if in_initial_compute.val {
              if slot.idx >= 0 && slot.idx < initial_results.val.length() {
                initial_results.val[slot.idx] = next_u
              }
            } else {
              writer.set(slot.idx, next_u)
            }
            match (prev_u, on_cleanup) {
              (Some(old_u), Some(cb)) => cb(old_u)
              _ => ()
            }
            rt.exit_untrack()
          }
        }),
      )
      rt.exit_scope()
      let val = match initial_val.val {
        Some(u) => u
        None => abort("map item initialization failed")
      }
      (slot, val)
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
      let result : Array[U] = Array(capacity=len)
      initial_results.val = result
      in_initial_compute.val = true
      defer {
        in_initial_compute.val = false
        initial_results.val = []
      }
      for i = 0; i < len; i = i + 1 {
        if !writer.is_alive() {
          break
        }
        if pure_mode.val {
          let ps = get_probe_scope(eval_scope)
          let item = items[i]
          if skip_item_effect {
            rt.enter_untrack()
            rt.enter_scope(ps)
            let val = eval_fn(item, None, { item_scope: ps, track_ctx: None, })
            rt.exit_scope()
            rt.exit_untrack()
            if rt.is_scope_empty(ps.id()) && ps.is_alive() {
              result.push(val)
              continue
            }
            // Promote out of pure_mode: backfill prior slots and add this slot.
            pure_mode.val = false
            probe_scope.val = None
            custom_scope_count.val += 1
            for k = 0; k < i; k = k + 1 {
              slots.push({
                item: items[k],
                idx: k,
                alive: true,
                has_effect: false,
                effect: None,
                value: Some(result[k]),
                item_scope: None,
                index_atom: None,
              })
            }
            let alive = ps.is_alive()
            let slot : MapSlot[T, U] = {
              item,
              idx: i,
              alive,
              has_effect: false,
              effect: None,
              value: if alive {
                Some(val)
              } else {
                None
              },
              item_scope: Some(ps),
              index_atom: None,
            }
            if !writer.is_alive() {
              dispose_map_slot(
                rt, slot, reactive_slot_count, custom_scope_count, on_cleanup,
              )
              break
            }
            slots.push(slot)
            result.push(val)
            continue
          } else {
            probe_deps.clear()
            rt.enter_scope(ps)
            rt.enter_dep_probe(probe_deps)
            let val = eval_fn(item, None, { item_scope: ps, track_ctx: None, })
            rt.exit_dep_probe()
            rt.exit_scope()
            let has_deps = !probe_deps.is_empty()
            let is_empty = rt.is_scope_empty(ps.id())
            let alive = ps.is_alive()
            if !has_deps && is_empty && alive {
              result.push(val)
              continue
            }
            // Promote out of pure_mode.
            pure_mode.val = false
            for k = 0; k < i; k = k + 1 {
              slots.push({
                item: items[k],
                idx: k,
                alive: true,
                has_effect: false,
                effect: None,
                value: Some(result[k]),
                item_scope: None,
                index_atom: None,
              })
            }
            let slot : MapSlot[T, U] = if has_deps && is_empty && alive {
              let s : MapSlot[T, U] = {
                item,
                idx: i,
                alive: true,
                has_effect: true,
                effect: None,
                value: Some(val),
                item_scope: None,
                index_atom: None,
              }
              reactive_slot_count.val += 1
              let isc = get_items_scope(eval_scope)
              rt.enter_scope(isc)
              let eff = rt.attach_probed_autorun_plain(scheduler?, probe_deps, fn() {
                if !s.alive || !writer.is_alive() {
                  return
                }
                let next_u = eval_fn(s.item, None, {
                  item_scope: isc,
                  track_ctx: None,
                })
                if !s.alive || !writer.is_alive() {
                  return
                }
                s.value = Some(next_u)
                rt.enter_untrack()
                if in_initial_compute.val {
                  if s.idx >= 0 && s.idx < initial_results.val.length() {
                    initial_results.val[s.idx] = next_u
                  }
                } else {
                  writer.set(s.idx, next_u)
                }
                rt.exit_untrack()
              })
              rt.exit_scope()
              s.effect = Some(eff)
              s
            } else {
              probe_scope.val = None
              custom_scope_count.val += 1
              let s : MapSlot[T, U] = {
                item,
                idx: i,
                alive,
                has_effect: false,
                effect: None,
                value: if alive {
                  Some(val)
                } else {
                  None
                },
                item_scope: Some(ps),
                index_atom: None,
              }
              if has_deps && alive {
                rt.enter_scope(eval_scope)
                let item_scope = rt.create_scope()
                rt.exit_scope()
                s.item_scope = Some(item_scope)
                s.has_effect = true
                reactive_slot_count.val += 1
                rt.enter_scope(item_scope)
                ignore(
                  rt.attach_probed_autorun_plain(
                    scheduler?,
                    initial_eval_scope=ps,
                    probe_deps,
                    fn() {
                      if !s.alive || !writer.is_alive() {
                        return
                      }
                      let next_u = eval_fn(s.item, None, {
                        item_scope,
                        track_ctx: None,
                      })
                      if !s.alive || !writer.is_alive() {
                        return
                      }
                      s.value = Some(next_u)
                      rt.enter_untrack()
                      if in_initial_compute.val {
                        if s.idx >= 0 && s.idx < initial_results.val.length() {
                          initial_results.val[s.idx] = next_u
                        }
                      } else {
                        writer.set(s.idx, next_u)
                      }
                      rt.exit_untrack()
                    },
                  ),
                )
                rt.exit_scope()
              }
              s
            }
            probe_deps.clear()
            if !writer.is_alive() {
              dispose_map_slot(
                rt, slot, reactive_slot_count, custom_scope_count, on_cleanup,
              )
              break
            }
            slots.push(slot)
            result.push(val)
            continue
          }
        }
        let (slot, val) = make_slot(eval_scope, writer, items[i], i)
        if !writer.is_alive() {
          dispose_map_slot(
            rt, slot, reactive_slot_count, custom_scope_count, on_cleanup,
          )
          break
        }
        slots.push(slot)
        result.push(val)
      }
      result
    },
    apply_patch=fn(ctx, writer, patches) {
      let eval_scope = ctx.scope()
      for p_idx = 0; p_idx < patches.length(); p_idx = p_idx + 1 {
        if !writer.is_alive() {
          return @patch.PatchApplyResult::Applied
        }
        let patch = patches[p_idx]
        match before_patch {
          Some(cb) => {
            rt.enter_untrack()
            cb(patch)
            rt.exit_untrack()
          }
          None => ()
        }
        if !writer.is_alive() {
          return @patch.PatchApplyResult::Applied
        }
        // Pure zero-slot fast paths (no item scopes, no item effects, no on_cleanup, no index).
        if pure_mode.val {
          match patch {
            @patch.ListPatch::Splice(
              start~,
              delete_count=_,
              deleted~,
              inserted~,
            ) => {
              let actual_del = deleted.length()
              let ins_len = inserted.length()
              let cur_len = writer.peek_length()
              if actual_del == 1 && ins_len == 0 && start == cur_len - 1 {
                ignore(writer.pop())
                continue
              }
              if actual_del == 1 && ins_len == 0 && start == 0 {
                ignore(writer.shift())
                continue
              }
              if actual_del == 0 &&
                ins_len == 1 &&
                (start == cur_len || start == 0) {
                let ps = get_probe_scope(eval_scope)
                let item = inserted[0]
                let mut still_pure = false
                let mut val_opt : U? = None
                if skip_item_effect {
                  rt.enter_untrack()
                  rt.enter_scope(ps)
                  let v = eval_fn(item, None, {
                    item_scope: ps,
                    track_ctx: None,
                  })
                  rt.exit_scope()
                  rt.exit_untrack()
                  if rt.is_scope_empty(ps.id()) && ps.is_alive() {
                    still_pure = true
                    val_opt = Some(v)
                  }
                } else {
                  probe_deps.clear()
                  rt.enter_scope(ps)
                  rt.enter_dep_probe(probe_deps)
                  let v = eval_fn(item, None, {
                    item_scope: ps,
                    track_ctx: None,
                  })
                  rt.exit_dep_probe()
                  rt.exit_scope()
                  if probe_deps.is_empty() &&
                    rt.is_scope_empty(ps.id()) &&
                    ps.is_alive() {
                    still_pure = true
                    val_opt = Some(v)
                  }
                }
                if still_pure {
                  if !writer.is_alive() {
                    return @patch.PatchApplyResult::Applied
                  }
                  let v = val_opt.unwrap()
                  if start == cur_len {
                    writer.push(v)
                  } else {
                    writer.unshift(v)
                  }
                  continue
                }
                // Promoted mid-patch: backfill existing slots from writer/source, then fall through via rebuild.
                probe_scope.val = None
                ps.dispose()
                probe_deps.clear()
                pure_mode.val = false
                let src_arr = source.peek_array()
                let out_arr = writer.peek_array()
                // Backfill slots matching pre-splice writer length using source items (shifted if unshift)
                for k = 0; k < cur_len; k = k + 1 {
                  let src_k = if start == 0 { k + 1 } else { k }
                  let it = if src_k < src_arr.length() {
                    src_arr[src_k]
                  } else {
                    inserted[0]
                  }
                  slots.push({
                    item: it,
                    idx: k,
                    alive: true,
                    has_effect: false,
                    effect: None,
                    value: Some(out_arr[k]),
                    item_scope: None,
                    index_atom: None,
                  })
                }
              } else if ins_len == 0 {
                ignore(writer.splice(start, actual_del))
                continue
              } else {
                // Multi-item insert in pure mode: try pure mapping first.
                let new_vals : Array[U] = Array(capacity=ins_len)
                let mut all_pure = true
                for i = 0; i < ins_len; i = i + 1 {
                  let ps = get_probe_scope(eval_scope)
                  let item = inserted[i]
                  if skip_item_effect {
                    rt.enter_untrack()
                    rt.enter_scope(ps)
                    let v = eval_fn(item, None, {
                      item_scope: ps,
                      track_ctx: None,
                    })
                    rt.exit_scope()
                    rt.exit_untrack()
                    if rt.is_scope_empty(ps.id()) && ps.is_alive() {
                      new_vals.push(v)
                    } else {
                      probe_scope.val = None
                      ps.dispose()
                      all_pure = false
                      break
                    }
                  } else {
                    probe_deps.clear()
                    rt.enter_scope(ps)
                    rt.enter_dep_probe(probe_deps)
                    let v = eval_fn(item, None, {
                      item_scope: ps,
                      track_ctx: None,
                    })
                    rt.exit_dep_probe()
                    rt.exit_scope()
                    if probe_deps.is_empty() &&
                      rt.is_scope_empty(ps.id()) &&
                      ps.is_alive() {
                      new_vals.push(v)
                    } else {
                      probe_scope.val = None
                      ps.dispose()
                      probe_deps.clear()
                      all_pure = false
                      break
                    }
                  }
                }
                if all_pure {
                  if !writer.is_alive() {
                    return @patch.PatchApplyResult::Applied
                  }
                  ignore(writer.splice(start, actual_del, inserted=new_vals))
                  continue
                }
                // Fallback to full recompute when an arbitrary splice promotes a scope/effect
                return @patch.PatchApplyResult::FallbackFullRecompute
              }
            }
            @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
              let ps = get_probe_scope(eval_scope)
              if skip_item_effect {
                rt.enter_untrack()
                rt.enter_scope(ps)
                let v = eval_fn(new_value, None, {
                  item_scope: ps,
                  track_ctx: None,
                })
                rt.exit_scope()
                rt.exit_untrack()
                if rt.is_scope_empty(ps.id()) && ps.is_alive() {
                  if writer.is_alive() {
                    writer.set(index, v)
                  }
                  continue
                }
                probe_scope.val = None
                ps.dispose()
                return @patch.PatchApplyResult::FallbackFullRecompute
              } else {
                probe_deps.clear()
                rt.enter_scope(ps)
                rt.enter_dep_probe(probe_deps)
                let v = eval_fn(new_value, None, {
                  item_scope: ps,
                  track_ctx: None,
                })
                rt.exit_dep_probe()
                rt.exit_scope()
                if probe_deps.is_empty() &&
                  rt.is_scope_empty(ps.id()) &&
                  ps.is_alive() {
                  if writer.is_alive() {
                    writer.set(index, v)
                  }
                  continue
                }
                probe_scope.val = None
                ps.dispose()
                probe_deps.clear()
                return @patch.PatchApplyResult::FallbackFullRecompute
              }
            }
            @patch.ListPatch::Reorder(info) => {
              writer.reorder_with_info(info)
              continue
            }
            @patch.ListPatch::Clear(deleted=_) => {
              writer.clear()
              continue
            }
            @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
              let new_len = new_items.length()
              let new_vals : Array[U] = Array(capacity=new_len)
              let mut all_pure = true
              for i = 0; i < new_len; i = i + 1 {
                let ps = get_probe_scope(eval_scope)
                let item = new_items[i]
                if skip_item_effect {
                  rt.enter_untrack()
                  rt.enter_scope(ps)
                  let v = eval_fn(item, None, {
                    item_scope: ps,
                    track_ctx: None,
                  })
                  rt.exit_scope()
                  rt.exit_untrack()
                  if rt.is_scope_empty(ps.id()) && ps.is_alive() {
                    new_vals.push(v)
                  } else {
                    probe_scope.val = None
                    ps.dispose()
                    all_pure = false
                    break
                  }
                } else {
                  probe_deps.clear()
                  rt.enter_scope(ps)
                  rt.enter_dep_probe(probe_deps)
                  let v = eval_fn(item, None, {
                    item_scope: ps,
                    track_ctx: None,
                  })
                  rt.exit_dep_probe()
                  rt.exit_scope()
                  if probe_deps.is_empty() &&
                    rt.is_scope_empty(ps.id()) &&
                    ps.is_alive() {
                    new_vals.push(v)
                  } else {
                    probe_scope.val = None
                    ps.dispose()
                    probe_deps.clear()
                    all_pure = false
                    break
                  }
                }
              }
              if all_pure {
                if writer.is_alive() {
                  writer.replace_data(new_vals)
                }
                continue
              }
              return @patch.PatchApplyResult::FallbackFullRecompute
            }
          }
        }
        match patch {
          @patch.ListPatch::Splice(start~, delete_count=_, deleted~, inserted~) => {
            let actual_del = deleted.length()
            let ins_len = inserted.length()
            let cur_len = slots.length()
            // Fast path 1: single tail push.
            if actual_del == 0 && ins_len == 1 && start == cur_len {
              let (slot, val) = make_slot(
                eval_scope,
                writer,
                inserted[0],
                cur_len,
              )
              if !writer.is_alive() {
                dispose_map_slot(
                  rt, slot, reactive_slot_count, custom_scope_count, on_cleanup,
                )
                return @patch.PatchApplyResult::Applied
              }
              slots.push(slot)
              writer.push(val)
              continue
            }
            // Fast path 2: single tail pop.
            if actual_del == 1 && ins_len == 0 && start == cur_len - 1 {
              let removed = pop_released(slots).unwrap()
              dispose_map_slot(
                rt, removed, reactive_slot_count, custom_scope_count, on_cleanup,
              )
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
              ignore(writer.pop())
              continue
            }
            // Fast path 3: single head unshift.
            if actual_del == 0 && ins_len == 1 && start == 0 {
              let (slot, val) = make_slot(eval_scope, writer, inserted[0], 0)
              if !writer.is_alive() {
                dispose_map_slot(
                  rt, slot, reactive_slot_count, custom_scope_count, on_cleanup,
                )
                return @patch.PatchApplyResult::Applied
              }
              slots.insert(0, slot)
              if reactive_slot_count.val > 0 || with_index {
                for i = 1; i < slots.length(); i = i + 1 {
                  slots[i].idx = i
                }
              }
              writer.unshift(val)
              if with_index {
                for i = 1; i < slots.length(); i = i + 1 {
                  match slots[i].index_atom {
                    Some(ia) => ia.set(i)
                    None => ()
                  }
                }
              }
              continue
            }
            // Fast path 4: single head shift.
            if actual_del == 1 && ins_len == 0 && start == 0 {
              let removed = slots.remove(0)
              release_vacated(slots)
              dispose_map_slot(
                rt, removed, reactive_slot_count, custom_scope_count, on_cleanup,
              )
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
              if reactive_slot_count.val > 0 || with_index {
                for i = 0; i < slots.length(); i = i + 1 {
                  slots[i].idx = i
                }
              }
              ignore(writer.shift())
              if with_index {
                for i = 0; i < slots.length(); i = i + 1 {
                  match slots[i].index_atom {
                    Some(ia) => ia.set(i)
                    None => ()
                  }
                }
              }
              continue
            }
            let del_end = start + actual_del
            if actual_del > 0 {
              let deleted_slots : Array[MapSlot[T, U]] = Array(
                capacity=actual_del,
              )
              for i = start; i < del_end; i = i + 1 {
                deleted_slots.push(slots[i])
              }
              for i = 0; i < deleted_slots.length(); i = i + 1 {
                dispose_map_slot(
                  rt,
                  deleted_slots[i],
                  reactive_slot_count,
                  custom_scope_count,
                  on_cleanup,
                )
              }
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
            }
            let new_slots : Array[MapSlot[T, U]] = Array(capacity=ins_len)
            let new_vals : Array[U] = Array(capacity=ins_len)
            for i = 0; i < ins_len; i = i + 1 {
              if !writer.is_alive() {
                break
              }
              let (slot, val) = make_slot(
                eval_scope,
                writer,
                inserted[i],
                start + i,
              )
              new_slots.push(slot)
              new_vals.push(val)
            }
            if !writer.is_alive() {
              for i = 0; i < new_slots.length(); i = i + 1 {
                dispose_map_slot(
                  rt,
                  new_slots[i],
                  reactive_slot_count,
                  custom_scope_count,
                  on_cleanup,
                )
              }
              return @patch.PatchApplyResult::Applied
            }
            splice_array(slots, start, actual_del, new_slots)
            let suffix_start = start + ins_len
            if ins_len != actual_del &&
              (reactive_slot_count.val > 0 || with_index) {
              for i = suffix_start; i < slots.length(); i = i + 1 {
                slots[i].idx = i
              }
            }
            ignore(writer.splice(start, actual_del, inserted=new_vals))
            if with_index && ins_len != actual_del {
              for i = suffix_start; i < slots.length(); i = i + 1 {
                match slots[i].index_atom {
                  Some(ia) => ia.set(i)
                  None => ()
                }
              }
            }
          }
          @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
            dispose_map_slot(
              rt,
              slots[index],
              reactive_slot_count,
              custom_scope_count,
              on_cleanup,
            )
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            let (new_slot, new_val) = make_slot(
              eval_scope, writer, new_value, index,
            )
            if !writer.is_alive() {
              dispose_map_slot(
                rt, new_slot, reactive_slot_count, custom_scope_count, on_cleanup,
              )
              return @patch.PatchApplyResult::Applied
            }
            slots[index] = new_slot
            writer.set(index, new_val)
          }
          @patch.ListPatch::Reorder(info) => {
            info.apply_to_array(slots)
            if info.is_canonical_swap() {
              match (info.start, info.new_start, info.limit) {
                (Some(s0), Some(s1), Some(lim)) => {
                  for i = 0; i < lim; i = i + 1 {
                    let a = s0 + i
                    let b = s1 + i
                    slots[a].idx = a
                    slots[b].idx = b
                  }
                  writer.reorder_with_info(info)
                  if with_index {
                    for i = 0; i < lim; i = i + 1 {
                      let a = s0 + i
                      let b = s1 + i
                      match slots[a].index_atom {
                        Some(ia) => ia.set(a)
                        None => ()
                      }
                      match slots[b].index_atom {
                        Some(ia) => ia.set(b)
                        None => ()
                      }
                    }
                  }
                }
                _ => ()
              }
            } else if info.is_canonical_reposition() {
              match info.affected_range {
                Some((lo, hi)) => {
                  for i = lo; i <= hi; i = i + 1 {
                    slots[i].idx = i
                  }
                  writer.reorder_with_info(info)
                  if with_index {
                    for i = lo; i <= hi; i = i + 1 {
                      match slots[i].index_atom {
                        Some(ia) => ia.set(i)
                        None => ()
                      }
                    }
                  }
                }
                None => ()
              }
            } else {
              info.for_each_moved_dest(fn(new_idx) {
                slots[new_idx].idx = new_idx
              })
              writer.reorder_with_info(info)
              if with_index {
                info.for_each_moved_dest(fn(new_idx) {
                  match slots[new_idx].index_atom {
                    Some(ia) => ia.set(new_idx)
                    None => ()
                  }
                })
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
            let new_vals : Array[U] = Array(capacity=new_len)
            for i = 0; i < new_len; i = i + 1 {
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
              let (slot, val) = make_slot(eval_scope, writer, new_items[i], i)
              if !writer.is_alive() {
                dispose_map_slot(
                  rt, slot, reactive_slot_count, custom_scope_count, on_cleanup,
                )
                return @patch.PatchApplyResult::Applied
              }
              slots.push(slot)
              new_vals.push(val)
            }
            writer.replace_data(new_vals)
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
/// Incrementally maps each element of `source` into a read-only derived
/// `RxList[U]`.
pub fn[T, U] map(
  source : @list.RxList[T],
  skip_item_effect~ : Bool = false,
  on_cleanup? : (U) -> Unit,
  before_patch? : (@patch.ListPatch[T]) -> Unit,
  scheduler? : &@core.Scheduler,
  map_fn : (T) -> U,
) -> @list.RxList[U] {
  map_impl(
    source,
    false,
    skip_item_effect,
    on_cleanup,
    before_patch,
    scheduler,
    [],
    fn(item, _idx, _ctx) { map_fn(item) },
  )
}

///|
/// Incrementally maps each element of `source` into a read-only derived
/// `RxList[U]`, providing a per-item reactive index `Atom[Int32]` and a
/// `MapContext` for per-evaluation cleanup registration.
pub fn[T, U] map_with_index(
  source : @list.RxList[T],
  on_cleanup? : (U) -> Unit,
  before_patch? : (@patch.ListPatch[T]) -> Unit,
  scheduler? : &@core.Scheduler,
  map_fn : (T, @core.Atom[Int32], MapContext) -> U,
) -> @list.RxList[U] {
  map_impl(source, true, false, on_cleanup, before_patch, scheduler, [], fn(
    item,
    idx_opt,
    ctx,
  ) {
    match idx_opt {
      Some(idx_atom) => map_fn(item, idx_atom, ctx)
      None => abort("map_with_index missing index atom")
    }
  })
}
