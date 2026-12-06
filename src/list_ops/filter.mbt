///|
priv struct FilterSlot[T] {
  item : T
  mut src_idx : Int32
  mut matched : Bool
  mut alive : Bool
  item_scope : @core.OwnerScope
}

///|
fn[T] dispose_filter_slot(slot : FilterSlot[T]) -> Unit {
  slot.alive = false
  slot.item_scope.dispose()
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
///
/// - Supports both pure predicates and dynamic predicates reading external or
///   item-internal reactive signals.
/// - Maintains an independent child `OwnerScope` per source element and
///   disposes it cleanly on removal, replacement, clear, or list disposal.
/// - Incrementally handles all 5 `ListPatch` variants without requiring
///   `T : Eq`: `Splice` evaluates `predicate` only on inserted items, and
///   `Reorder` invokes `predicate` 0 times while emitting the induced reorder
///   permutation when matched items change relative order.
pub fn[T] filter(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
  predicate : (T) -> Bool,
) -> @list.RxList[T] {
  let rt = source.runtime()
  let slots : Array[FilterSlot[T]] = []
  let in_initial_compute : Ref[Bool] = Ref(false)
  let dispose_all_slots = fn() -> Unit {
    if slots.is_empty() {
      return
    }
    let snapshot = slots.copy()
    slots.clear()
    for i = 0; i < snapshot.length(); i = i + 1 {
      dispose_filter_slot(snapshot[i])
    }
  }
  let make_slot = fn(
    eval_scope : @core.OwnerScope,
    writer : @list.RxListWriter[T],
    item : T,
    initial_src_idx : Int32,
  ) -> FilterSlot[T] {
    let item_scope = eval_scope.with_scope(fn() { rt.create_scope() })
    let slot : FilterSlot[T] = {
      item,
      src_idx: initial_src_idx,
      matched: false,
      alive: true,
      item_scope,
    }
    let is_first : Ref[Bool] = Ref(true)
    item_scope.with_scope(fn() {
      ignore(
        @core.autorun_with_options(rt, scheduler?, fn(_track_ctx) {
          if is_first.val {
            is_first.val = false
            slot.matched = predicate(slot.item)
            if !item_scope.is_alive() {
              slot.alive = false
            }
          } else {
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
            rt.untrack(fn() {
              if next_matched {
                ignore(writer.splice(out_idx, 0, inserted=[slot.item]))
              } else {
                ignore(writer.splice(out_idx, 1))
              }
            })
          }
        }),
      )
    })
    slot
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
      for i = 0; i < len; i = i + 1 {
        if !writer.is_alive() {
          break
        }
        let slot = make_slot(eval_scope, writer, items[i], i)
        if !writer.is_alive() {
          dispose_filter_slot(slot)
          break
        }
        slots.push(slot)
      }
      let result : Array[T] = []
      for i = 0; i < slots.length(); i = i + 1 {
        if slots[i].matched {
          result.push(slots[i].item)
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
            let out_start = if start == slots.length() {
              writer.peek_length()
            } else {
              count_matched_before(slots, start)
            }
            let del_end = start + actual_del
            let deleted_slots : Array[FilterSlot[T]] = Array(
              capacity=actual_del,
            )
            let mut del_matched : Int32 = 0
            for i = start; i < del_end; i = i + 1 {
              if slots[i].matched {
                del_matched += 1
              }
              deleted_slots.push(slots[i])
            }
            for i = 0; i < deleted_slots.length(); i = i + 1 {
              dispose_filter_slot(deleted_slots[i])
            }
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            let ins_len = inserted.length()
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
                dispose_filter_slot(new_slots[i])
              }
              return @patch.PatchApplyResult::Applied
            }
            splice_array(slots, start, actual_del, new_slots)
            if ins_len != actual_del {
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
            let out_idx = count_matched_before(slots, index)
            let old_matched = slots[index].matched
            dispose_filter_slot(slots[index])
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            let new_slot = make_slot(eval_scope, writer, new_value, index)
            if !writer.is_alive() {
              dispose_filter_slot(new_slot)
              return @patch.PatchApplyResult::Applied
            }
            slots[index] = new_slot
            match (old_matched, new_slot.matched) {
              (true, true) => writer.set(out_idx, new_value)
              (true, false) => ignore(writer.splice(out_idx, 1))
              (false, true) =>
                ignore(writer.splice(out_idx, 0, inserted=[new_value]))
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
            let moves = info.moves
            let moved_slots : Array[FilterSlot[T]] = Array(
              capacity=moves.length(),
            )
            let moved_old_out : Array[Int32] = Array(capacity=moves.length())
            for i = 0; i < moves.length(); i = i + 1 {
              let (old_idx, _) = moves[i]
              moved_slots.push(slots[old_idx])
              moved_old_out.push(old_out[old_idx])
            }
            for i = 0; i < moves.length(); i = i + 1 {
              let (old_idx, new_idx) = moves[i]
              let slot = moved_slots[i]
              slots[new_idx] = slot
              old_out[new_idx] = moved_old_out[i]
              if old_idx != new_idx {
                slot.src_idx = new_idx
              }
            }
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
                dispose_filter_slot(slot)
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
