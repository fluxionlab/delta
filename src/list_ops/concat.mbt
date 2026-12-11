///|
priv enum ConcatPatch[T] {
  SourcePatch(Int32, @patch.ListPatch[T])
}

///|
/// Incrementally concatenates `lists` (0, 1, or more sources, including empty
/// lists and duplicate references to the same `RxList`) into a read-only
/// derived `RxList[T]`.
///
/// - Tracks each source slot's live length independently so multi-source
///   same-batch updates and repeated source entries (`concat(a, [a])`) always
///   compute exact offsets without requiring `T : Eq`.
/// - Handles all 5 `ListPatch` variants incrementally by translating indices
///   by the source slot's current prefix offset.
pub fn[T] concat_all(
  rt : @core.Runtime,
  lists : Array[@list.RxList[T]],
  scheduler? : &@core.Scheduler,
) -> @list.RxList[T] {
  let sources = lists.copy()
  let lengths : Array[Int32] = []
  let clear_lengths = fn() -> Unit { clear_and_release(lengths) }
  @list.RxList::derived(
    rt,
    scheduler?,
    compute=fn(ctx, _writer) {
      clear_lengths()
      ctx.on_cleanup(clear_lengths)
      let merged : Array[T] = []
      for i = 0; i < sources.length(); i = i + 1 {
        let slot_idx = i
        let src = sources[slot_idx]
        ctx.track_channel(src.patch_channel(), fn(p) {
          ConcatPatch::SourcePatch(slot_idx, p)
        })
        let items = src.peek_array()
        lengths.push(items.length())
        for j = 0; j < items.length(); j = j + 1 {
          merged.push(items[j])
        }
      }
      merged
    },
    apply_patch=fn(_ctx, writer, patches) {
      for p_idx = 0; p_idx < patches.length(); p_idx = p_idx + 1 {
        if !writer.is_alive() {
          return @patch.PatchApplyResult::Applied
        }
        let ConcatPatch::SourcePatch(slot_idx, patch) = patches[p_idx]
        let mut offset : Int32 = 0
        for i = 0; i < slot_idx; i = i + 1 {
          offset += lengths[i]
        }
        let src_len = lengths[slot_idx]
        match patch {
          @patch.ListPatch::Splice(start~, delete_count=_, deleted~, inserted~) => {
            let actual_del = deleted.length()
            let ins_len = inserted.length()
            if actual_del == 0 && ins_len == 0 {
              continue
            }
            lengths[slot_idx] = src_len - actual_del + ins_len
            ignore(writer.splice(offset + start, actual_del, inserted~))
          }
          @patch.ListPatch::SetAt(index~, old_value=_, new_value~) =>
            writer.set(offset + index, new_value)
          @patch.ListPatch::Reorder(info) => {
            if info.moved_count == 0 {
              continue
            }
            if offset == 0 {
              writer.reorder_with_info(info)
            } else if info.is_canonical_reposition() {
              match (info.start, info.new_start, info.limit) {
                (Some(st), Some(nst), Some(lim)) =>
                  writer.reorder_with_info(
                    @patch.ReorderInfo::from_reposition(
                      offset + st,
                      offset + nst,
                      lim,
                    ),
                  )
                _ => ()
              }
            } else if info.is_canonical_swap() {
              match (info.start, info.new_start, info.limit) {
                (Some(st), Some(nst), Some(lim)) =>
                  writer.reorder_with_info(
                    @patch.ReorderInfo::from_swap(
                      offset + st,
                      offset + nst,
                      lim,
                    ),
                  )
                _ => ()
              }
            } else {
              let shifted_moves : Array[(Int32, Int32)] = []
              info.for_each_move(fn(old_idx, new_idx) {
                shifted_moves.push((offset + old_idx, offset + new_idx))
              })
              let shifted_start = match info.start {
                Some(v) => Some(offset + v)
                None => None
              }
              let shifted_new_start = match info.new_start {
                Some(v) => Some(offset + v)
                None => None
              }
              let shifted_info = @patch.ReorderInfo::from_moves_owned(
                info.kind,
                shifted_moves,
                start?=shifted_start,
                new_start?=shifted_new_start,
                limit?=info.limit,
              )
              writer.reorder_with_info(shifted_info)
            }
          }
          @patch.ListPatch::Clear(deleted=_) => {
            if src_len == 0 {
              continue
            }
            lengths[slot_idx] = 0
            if offset == 0 && writer.peek_length() == src_len {
              writer.clear()
            } else {
              ignore(writer.splice(offset, src_len))
            }
          }
          @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
            let new_len = new_items.length()
            if src_len == 0 && new_len == 0 {
              continue
            }
            lengths[slot_idx] = new_len
            if sources.length() == 1 {
              writer.replace_data(new_items)
            } else {
              ignore(writer.splice(offset, src_len, inserted=new_items))
            }
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
/// Incrementally concatenates `first` followed by all lists in `others` into a
/// read-only derived `RxList[T]`.
pub fn[T] concat(
  first : @list.RxList[T],
  others : Array[@list.RxList[T]],
  scheduler? : &@core.Scheduler,
) -> @list.RxList[T] {
  let all : Array[@list.RxList[T]] = Array(capacity=1 + others.length())
  all.push(first)
  for i = 0; i < others.length(); i = i + 1 {
    all.push(others[i])
  }
  concat_all(first.runtime(), all, scheduler?)
}
