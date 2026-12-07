///|
priv enum IndexSelectionPatch[T] {
  Source(@patch.ListPatch[T])
  SingleChanged
  MultiChanged(@patch.SetPatch[Int32])
}

///|
fn set_indicator_at(
  indicators : Array[@core.Atom[Bool]],
  idx : Int32,
  flag : Bool,
) -> Unit {
  if idx >= 0 && idx < indicators.length() {
    indicators[idx].set(flag)
  }
}

///|
/// Creates a read-only derived `RxList[(T, @core.Atom[Bool])]` pairing each
/// slot of `source` with a reactive boolean indicator atom that tracks whether
/// that slot's 0-based index is currently selected by `selected`.
///
/// - Does not require `T : Hash + Eq`.
/// - Selection changes update only the affected index indicators in O(1)
///   (O(|delta|) for multi-selection `Replace`).
/// - Source `Splice` shifts only the indicators of selected indices in
///   O(|selected| + |deleted| + |inserted|) and safely ignores out-of-bounds
///   or negative selected indices.
/// - When `auto_reset` is `true`, shrinking `source` automatically clears
///   out-of-bounds selected indices (`idx >= new_len`).
pub fn[T] create_index_key_selection(
  source : @list.RxList[T],
  selected : SelectionSource[Int32],
  auto_reset~ : Bool = false,
  scheduler? : &@core.Scheduler,
) -> @list.RxList[(T, @core.Atom[Bool])] {
  let rt = source.runtime()
  validate_selection_source(
    rt, selected, auto_reset, "create_index_key_selection",
  )
  let indicators : Array[@core.Atom[Bool]] = []
  let applied_single : Ref[Int32?] = Ref(None)
  let applied_multi : Map[Int32, Unit] = Map([])
  let is_applied_selected = fn(idx : Int32) -> Bool {
    match selected {
      Single(_) =>
        match applied_single.val {
          Some(v) => v == idx
          None => false
        }
      Multi(_) => applied_multi.contains(idx)
    }
  }
  let reconcile_single = fn(next : Int32?) -> Unit {
    let prev = applied_single.val
    if prev == next {
      return
    }
    match prev {
      Some(old_idx) => set_indicator_at(indicators, old_idx, false)
      None => ()
    }
    applied_single.val = next
    match next {
      Some(new_idx) => set_indicator_at(indicators, new_idx, true)
      None => ()
    }
  }
  let maybe_auto_reset = fn(new_len : Int32) -> Unit {
    if !auto_reset {
      return
    }
    match selected {
      Single(atom) =>
        match atom.peek() {
          Some(idx) =>
            if idx >= new_len {
              atom.set(None)
              reconcile_single(None)
            }
          None => ()
        }
      Multi(set) =>
        if set.peek_size() > 0 {
          let cur = set.peek_array()
          for i = 0; i < cur.length(); i = i + 1 {
            let idx = cur[i]
            if idx >= new_len {
              set.delete(idx)
            }
          }
        }
    }
  }
  let clear_state = fn() -> Unit {
    indicators.clear()
    applied_single.val = None
    applied_multi.clear()
  }
  @list.RxList::derived(
    rt,
    scheduler?,
    compute=fn(ctx, _writer) {
      clear_state()
      match selected {
        Single(atom) => {
          applied_single.val = atom.peek()
          ctx.track_atom_with(atom, fn() { IndexSelectionPatch::SingleChanged })
        }
        Multi(set) => {
          let cur = set.peek_array()
          for i = 0; i < cur.length(); i = i + 1 {
            applied_multi.set(cur[i], ())
          }
          ctx.track_channel(set.patch_channel(), fn(p) {
            IndexSelectionPatch::MultiChanged(p)
          })
        }
      }
      ctx.track_channel(source.patch_channel(), fn(p) {
        IndexSelectionPatch::Source(p)
      })
      ctx.on_cleanup(fn() { clear_state() })
      let items = source.peek_array()
      let len = items.length()
      indicators.reserve_capacity(len)
      let entries : Array[(T, @core.Atom[Bool])] = Array(capacity=len)
      for i = 0; i < len; i = i + 1 {
        let ind = @core.Atom::new_with_eq(rt, is_applied_selected(i), bool_eq)
        indicators.push(ind)
        entries.push((items[i], ind))
      }
      entries
    },
    apply_patch=fn(_ctx, writer, patches) {
      let mut p_idx = 0
      while p_idx < patches.length() {
        if !writer.is_alive() {
          return @patch.PatchApplyResult::Applied
        }
        match patches[p_idx] {
          IndexSelectionPatch::Source(list_patch) => {
            match list_patch {
              @patch.ListPatch::Splice(
                start~,
                delete_count=_,
                deleted~,
                inserted~,
              ) => {
                let old_len = indicators.length()
                let del_len = deleted.length()
                let ins_len = inserted.length()
                for i = 0; i < del_len; i = i + 1 {
                  indicators[start + i].dispose()
                }
                let new_inds : Array[@core.Atom[Bool]] = Array(capacity=ins_len)
                let entries : Array[(T, @core.Atom[Bool])] = Array(
                  capacity=ins_len,
                )
                for i = 0; i < ins_len; i = i + 1 {
                  let ind = @core.Atom::new_with_eq(
                    rt,
                    is_applied_selected(start + i),
                    bool_eq,
                  )
                  new_inds.push(ind)
                  entries.push((inserted[i], ind))
                }
                splice_array(indicators, start, del_len, new_inds)
                ignore(writer.splice(start, del_len, inserted=entries))
                let new_len = indicators.length()
                if del_len != ins_len {
                  // Snapshot selected indices from `applied_*` (not live source)
                  // so concurrent `batch` edits settle in exact patch order.
                  match selected {
                    Single(_) =>
                      match applied_single.val {
                        Some(s) => {
                          if s >= start + del_len && s < old_len {
                            let shifted = s - del_len + ins_len
                            if !is_applied_selected(shifted) {
                              indicators[shifted].set(false)
                            }
                          }
                          if s >= start + ins_len && s < new_len {
                            indicators[s].set(true)
                          }
                        }
                        None => ()
                      }
                    Multi(_) => {
                      let sel_keys : Array[Int32] = []
                      for s, _ in applied_multi {
                        sel_keys.push(s)
                      }
                      // Pass 1: clear old shifted slots that are no longer selected.
                      for i = 0; i < sel_keys.length(); i = i + 1 {
                        let s = sel_keys[i]
                        if s >= start + del_len && s < old_len {
                          let shifted = s - del_len + ins_len
                          if !is_applied_selected(shifted) {
                            indicators[shifted].set(false)
                          }
                        }
                      }
                      // Pass 2: light up slots newly occupying selected indices.
                      for i = 0; i < sel_keys.length(); i = i + 1 {
                        let s = sel_keys[i]
                        if s >= start + ins_len && s < new_len {
                          indicators[s].set(true)
                        }
                      }
                    }
                  }
                }
                if new_len < old_len {
                  maybe_auto_reset(new_len)
                }
              }
              @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
                let ind = indicators[index]
                writer.set(index, (new_value, ind))
              }
              @patch.ListPatch::Reorder(info) => {
                apply_reorder_info(indicators, info)
                writer.reorder_with_info(info)
                let len = indicators.length()
                match (info.kind, info.start, info.new_start, info.limit) {
                  (@patch.ReorderKind::Swap, Some(s), Some(ns), Some(lim)) => {
                    let dist = if s > ns { s - ns } else { ns - s }
                    if s >= 0 &&
                      s < len &&
                      ns >= 0 &&
                      ns < len &&
                      lim > 0 &&
                      lim <= len - s &&
                      lim <= len - ns &&
                      (s == ns || dist >= lim) {
                      if s != ns {
                        for i = 0; i < lim; i = i + 1 {
                          indicators[s + i].set(is_applied_selected(s + i))
                          indicators[ns + i].set(is_applied_selected(ns + i))
                        }
                      }
                    } else {
                      for i = 0; i < info.moves.length(); i = i + 1 {
                        let (_, new_idx) = info.moves[i]
                        indicators[new_idx].set(is_applied_selected(new_idx))
                      }
                    }
                  }
                  (@patch.ReorderKind::Reposition, Some(s), Some(ns), Some(lim)) =>
                    if s >= 0 &&
                      s < len &&
                      ns >= 0 &&
                      ns < len &&
                      lim > 0 &&
                      lim <= len - s &&
                      lim <= len - ns {
                      if s != ns {
                        let lo = if s < ns { s } else { ns }
                        let hi = (if s > ns { s } else { ns }) + lim
                        for idx = lo; idx < hi; idx = idx + 1 {
                          indicators[idx].set(is_applied_selected(idx))
                        }
                      }
                    } else {
                      for i = 0; i < info.moves.length(); i = i + 1 {
                        let (_, new_idx) = info.moves[i]
                        indicators[new_idx].set(is_applied_selected(new_idx))
                      }
                    }
                  _ =>
                    for i = 0; i < info.moves.length(); i = i + 1 {
                      let (_, new_idx) = info.moves[i]
                      indicators[new_idx].set(is_applied_selected(new_idx))
                    }
                }
              }
              @patch.ListPatch::Clear(deleted=_) => {
                for i = 0; i < indicators.length(); i = i + 1 {
                  indicators[i].dispose()
                }
                indicators.clear()
                writer.clear()
                maybe_auto_reset(0)
              }
              @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
                for i = 0; i < indicators.length(); i = i + 1 {
                  indicators[i].dispose()
                }
                indicators.clear()
                let new_len = new_items.length()
                indicators.reserve_capacity(new_len)
                let entries : Array[(T, @core.Atom[Bool])] = Array(
                  capacity=new_len,
                )
                for i = 0; i < new_len; i = i + 1 {
                  let ind = @core.Atom::new_with_eq(
                    rt,
                    is_applied_selected(i),
                    bool_eq,
                  )
                  indicators.push(ind)
                  entries.push((new_items[i], ind))
                }
                writer.replace_data(entries)
                maybe_auto_reset(new_len)
              }
            }
            p_idx = p_idx + 1
          }
          IndexSelectionPatch::SingleChanged => {
            match selected {
              Single(atom) => reconcile_single(atom.peek())
              Multi(_) => ()
            }
            p_idx = p_idx + 1
          }
          IndexSelectionPatch::MultiChanged(set_patch) => {
            let run : Array[@patch.SetPatch[Int32]] = [set_patch]
            p_idx = p_idx + 1
            while p_idx < patches.length() {
              match patches[p_idx] {
                IndexSelectionPatch::MultiChanged(next_patch) => {
                  run.push(next_patch)
                  p_idx = p_idx + 1
                }
                _ => break
              }
            }
            if run.length() == 1 {
              match run[0] {
                @patch.SetPatch::Add(idx) => {
                  applied_multi.set(idx, ())
                  set_indicator_at(indicators, idx, true)
                }
                @patch.SetPatch::Delete(idx) => {
                  applied_multi.remove(idx)
                  set_indicator_at(indicators, idx, false)
                }
                @patch.SetPatch::Replace(added~, deleted~) => {
                  for i = 0; i < deleted.length(); i = i + 1 {
                    let d = deleted[i]
                    applied_multi.remove(d)
                    set_indicator_at(indicators, d, false)
                  }
                  for i = 0; i < added.length(); i = i + 1 {
                    let a = added[i]
                    applied_multi.set(a, ())
                    set_indicator_at(indicators, a, true)
                  }
                }
              }
            } else {
              let prev_state : Map[Int32, Bool] = Map([])
              let touched : Array[Int32] = []
              let record_prev = fn(idx : Int32) -> Unit {
                if !prev_state.contains(idx) {
                  prev_state.set(idx, applied_multi.contains(idx))
                  touched.push(idx)
                }
              }
              for i = 0; i < run.length(); i = i + 1 {
                match run[i] {
                  @patch.SetPatch::Add(idx) => {
                    record_prev(idx)
                    applied_multi.set(idx, ())
                  }
                  @patch.SetPatch::Delete(idx) => {
                    record_prev(idx)
                    applied_multi.remove(idx)
                  }
                  @patch.SetPatch::Replace(added~, deleted~) => {
                    for j = 0; j < deleted.length(); j = j + 1 {
                      let d = deleted[j]
                      record_prev(d)
                      applied_multi.remove(d)
                    }
                    for j = 0; j < added.length(); j = j + 1 {
                      let a = added[j]
                      record_prev(a)
                      applied_multi.set(a, ())
                    }
                  }
                }
              }
              for i = 0; i < touched.length(); i = i + 1 {
                let idx = touched[i]
                let was_sel = prev_state.get(idx).unwrap_or(false)
                let now_sel = applied_multi.contains(idx)
                if now_sel != was_sel {
                  set_indicator_at(indicators, idx, now_sel)
                }
              }
            }
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
/// Convenience constructor for single-index selection backed by `@core.Atom[Int32?]`.
pub fn[T] create_single_index_key_selection(
  source : @list.RxList[T],
  selected : @core.Atom[Int32?],
  auto_reset~ : Bool = false,
  scheduler? : &@core.Scheduler,
) -> @list.RxList[(T, @core.Atom[Bool])] {
  create_index_key_selection(
    source,
    SelectionSource::Single(selected),
    auto_reset~,
    scheduler?,
  )
}

///|
/// Convenience constructor for multi-index selection backed by `@set.RxSet[Int32]`.
pub fn[T] create_multi_index_key_selection(
  source : @list.RxList[T],
  selected : @set.RxSet[Int32],
  auto_reset~ : Bool = false,
  scheduler? : &@core.Scheduler,
) -> @list.RxList[(T, @core.Atom[Bool])] {
  create_index_key_selection(
    source,
    SelectionSource::Multi(selected),
    auto_reset~,
    scheduler?,
  )
}
