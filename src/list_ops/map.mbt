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
  mut value : U?
  item_scope : @core.OwnerScope
  index_atom : @core.Atom[Int32]?
}

///|
fn[T, U] dispose_map_slot(
  rt : @core.Runtime,
  slot : MapSlot[T, U],
  on_cleanup : ((U) -> Unit)?,
) -> Unit {
  let prev_val = slot.value
  slot.value = None
  slot.alive = false
  slot.item_scope.dispose()
  match (prev_val, on_cleanup) {
    (Some(u), Some(cb)) => rt.untrack(fn() { cb(u) })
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
  eval_fn : (T, @core.Atom[Int32]?, MapContext) -> U,
) -> @list.RxList[U] {
  let rt = source.runtime()
  let slots : Array[MapSlot[T, U]] = []
  let in_initial_compute : Ref[Bool] = Ref(false)
  let initial_results : Ref[Array[U]] = Ref([])
  let dispose_all_slots = fn() -> Unit {
    if slots.is_empty() {
      return
    }
    let snapshot = slots.copy()
    slots.clear()
    for i = 0; i < snapshot.length(); i = i + 1 {
      dispose_map_slot(rt, snapshot[i], on_cleanup)
    }
  }
  let make_slot = fn(
    eval_scope : @core.OwnerScope,
    writer : @list.RxListWriter[U],
    item : T,
    initial_idx : Int32,
  ) -> (MapSlot[T, U], U) {
    let item_scope = eval_scope.with_scope(fn() { rt.create_scope() })
    let index_atom : @core.Atom[Int32]? = if with_index {
      Some(item_scope.with_scope(fn() { @core.Atom::new(rt, initial_idx) }))
    } else {
      None
    }
    let slot : MapSlot[T, U] = {
      item,
      idx: initial_idx,
      alive: true,
      value: None,
      item_scope,
      index_atom,
    }
    if skip_item_effect {
      let val = rt.untrack(fn() {
        item_scope.with_scope(fn() {
          eval_fn(item, None, { item_scope, track_ctx: None, })
        })
      })
      if !item_scope.is_alive() {
        slot.alive = false
      } else {
        slot.value = Some(val)
      }
      (slot, val)
    } else {
      let is_first : Ref[Bool] = Ref(true)
      let initial_val : Ref[U?] = Ref(None)
      item_scope.with_scope(fn() {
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
                  Some(cb) => rt.untrack(fn() { cb(next_u) })
                  None => ()
                }
                return
              }
              let prev_u = slot.value
              slot.value = Some(next_u)
              rt.untrack(fn() {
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
              })
            }
          }),
        )
      })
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
        let (slot, val) = make_slot(eval_scope, writer, items[i], i)
        if !writer.is_alive() {
          dispose_map_slot(rt, slot, on_cleanup)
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
          Some(cb) => rt.untrack(fn() { cb(patch) })
          None => ()
        }
        if !writer.is_alive() {
          return @patch.PatchApplyResult::Applied
        }
        match patch {
          @patch.ListPatch::Splice(start~, delete_count=_, deleted~, inserted~) => {
            let actual_del = deleted.length()
            let del_end = start + actual_del
            let deleted_slots : Array[MapSlot[T, U]] = Array(
              capacity=actual_del,
            )
            for i = start; i < del_end; i = i + 1 {
              deleted_slots.push(slots[i])
            }
            for i = 0; i < deleted_slots.length(); i = i + 1 {
              dispose_map_slot(rt, deleted_slots[i], on_cleanup)
            }
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            let ins_len = inserted.length()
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
                dispose_map_slot(rt, new_slots[i], on_cleanup)
              }
              return @patch.PatchApplyResult::Applied
            }
            splice_array(slots, start, actual_del, new_slots)
            let suffix_start = start + ins_len
            if ins_len != actual_del {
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
            dispose_map_slot(rt, slots[index], on_cleanup)
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            let (new_slot, new_val) = make_slot(
              eval_scope, writer, new_value, index,
            )
            if !writer.is_alive() {
              dispose_map_slot(rt, new_slot, on_cleanup)
              return @patch.PatchApplyResult::Applied
            }
            slots[index] = new_slot
            writer.set(index, new_val)
          }
          @patch.ListPatch::Reorder(info) => {
            let moves = info.moves
            let moved_slots : Array[MapSlot[T, U]] = Array(
              capacity=moves.length(),
            )
            for i = 0; i < moves.length(); i = i + 1 {
              let (old_idx, _) = moves[i]
              moved_slots.push(slots[old_idx])
            }
            for i = 0; i < moves.length(); i = i + 1 {
              let (old_idx, new_idx) = moves[i]
              let slot = moved_slots[i]
              slots[new_idx] = slot
              if old_idx != new_idx {
                slot.idx = new_idx
              }
            }
            writer.reorder_with_info(info)
            if with_index {
              for i = 0; i < moves.length(); i = i + 1 {
                let (old_idx, new_idx) = moves[i]
                if old_idx != new_idx {
                  match slots[new_idx].index_atom {
                    Some(ia) => ia.set(new_idx)
                    None => ()
                  }
                }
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
                dispose_map_slot(rt, slot, on_cleanup)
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
///
/// - Each element executes inside its own child `OwnerScope` (supporting
///   `rt.on_cleanup` and child `Computed`/`OwnerScope` disposal on item
///   removal, replacement, clear, or list disposal).
/// - By default (`skip_item_effect = false`), each element is tracked by a
///   per-item reactive effect so external or item-internal signal changes
///   re-evaluate only that slot via `writer.set`.
/// - When `skip_item_effect = true`, per-item reactive effects are skipped for
///   zero per-item Effect overhead while preserving per-item `OwnerScope`
///   cleanup.
/// - Handles all 5 `ListPatch` variants incrementally (forwarding `ReorderInfo`
///   metadata on `Reorder` without re-invoking `map_fn`), and does not require
///   `T : Eq` or `U : Eq`.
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
    fn(item, _idx, _ctx) { map_fn(item) },
  )
}

///|
/// Incrementally maps each element of `source` into a read-only derived
/// `RxList[U]`, providing a per-item reactive index `Atom[Int32]` and a
/// `MapContext` for per-evaluation cleanup registration.
///
/// - `Reorder` reuses existing mapped slots, forwards `ReorderInfo` metadata,
///   and updates only the `Atom[Int32]` handles of moved indices (`old != new`).
/// - Does not accept `skip_item_effect` (preventing misuse with reactive
///   indexes at compile time) and does not require `T : Eq` or `U : Eq`.
pub fn[T, U] map_with_index(
  source : @list.RxList[T],
  on_cleanup? : (U) -> Unit,
  before_patch? : (@patch.ListPatch[T]) -> Unit,
  scheduler? : &@core.Scheduler,
  map_fn : (T, @core.Atom[Int32], MapContext) -> U,
) -> @list.RxList[U] {
  map_impl(source, true, false, on_cleanup, before_patch, scheduler, fn(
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
