///|
/// Selection source for `create_selection`, `create_selections`, and
/// `create_index_key_selection`.
///
/// - `Single(atom)`: at most one selected value (`Some(v)` or `None`).
/// - `Multi(set)`: zero or more selected values stored in an `RxSet`.
pub(all) enum SelectionSource[T] {
  Single(@core.Atom[T?])
  Multi(@set.RxSet[T])
}

///|
priv enum SelectionPatch[T] {
  Source(@patch.ListPatch[T])
  SingleChanged(Int32)
  MultiChanged(Int32, @patch.SetPatch[T])
}

///|
priv struct SelectionSpecState[T] {
  source : SelectionSource[T]
  auto_reset : Bool
  item_to_indicators : Map[T, Array[@core.Atom[Bool]]]
  slot_indicators : Array[@core.Atom[Bool]]
  applied_single : Ref[T?]
  applied_multi : Map[T, Unit]
}

///|
/// Package-private in-place array splice helper shared by selection operators.
/// Assumes `0 <= start <= arr.length()` and `0 <= delete_count <= arr.length() - start`.
fn[T] splice_array(
  arr : Array[T],
  start : Int32,
  delete_count : Int32,
  inserted : Array[T],
) -> Unit {
  let origin_len = arr.length()
  let ins_len = inserted.length()
  if delete_count == 0 && ins_len == 0 {
    return
  }
  if delete_count == 0 && start == origin_len {
    for i = 0; i < ins_len; i = i + 1 {
      arr.push(inserted[i])
    }
    return
  }
  let tail_start = start + delete_count
  let tail_len = origin_len - tail_start
  let new_len = origin_len - delete_count + ins_len
  if new_len > origin_len {
    let extra = new_len - origin_len
    for _i = 0; _i < extra; _i = _i + 1 {
      arr.push(inserted[0])
    }
    for i = tail_len - 1; i >= 0; i = i - 1 {
      arr[start + ins_len + i] = arr[tail_start + i]
    }
    for i = 0; i < ins_len; i = i + 1 {
      arr[start + i] = inserted[i]
    }
  } else {
    for i = 0; i < ins_len; i = i + 1 {
      arr[start + i] = inserted[i]
    }
    for i = 0; i < tail_len; i = i + 1 {
      arr[start + ins_len + i] = arr[tail_start + i]
    }
    while arr.length() > new_len {
      ignore(arr.pop())
    }
  }
}

///|
/// Package-private permutation helper applying `(old_index, new_index)` move
/// pairs to `arr` in place.
fn[T] apply_reorder(arr : Array[T], moves : Array[(Int32, Int32)]) -> Unit {
  let mlen = moves.length()
  if mlen == 0 {
    return
  }
  let snapshot : Array[T] = Array(capacity=mlen)
  for i = 0; i < mlen; i = i + 1 {
    let (old_idx, _) = moves[i]
    snapshot.push(arr[old_idx])
  }
  for i = 0; i < mlen; i = i + 1 {
    let (_, new_idx) = moves[i]
    arr[new_idx] = snapshot[i]
  }
}

///|
fn[T] validate_selection_source(
  rt : @core.Runtime,
  selected : SelectionSource[T],
  auto_reset : Bool,
  op_name : String,
) -> Unit {
  match selected {
    Single(_) => ()
    Multi(set) => {
      if !physical_equal(rt, set.runtime()) {
        abort(op_name + ": selected RxSet belongs to a different Runtime")
      }
      if auto_reset && set.is_readonly() {
        abort(op_name + ": auto_reset requires a mutable RxSet")
      }
    }
  }
}

///|
fn[T : Hash + Eq] SelectionSpecState::new(
  rt : @core.Runtime,
  selected : SelectionSource[T],
  auto_reset : Bool,
  op_name : String,
) -> SelectionSpecState[T] {
  validate_selection_source(rt, selected, auto_reset, op_name)
  {
    source: selected,
    auto_reset,
    item_to_indicators: Map([]),
    slot_indicators: [],
    applied_single: Ref(None),
    applied_multi: Map([]),
  }
}

///|
fn[T] SelectionSpecState::clear_state(self : SelectionSpecState[T]) -> Unit {
  self.item_to_indicators.clear()
  self.slot_indicators.clear()
  self.applied_single.val = None
  self.applied_multi.clear()
}

///|
fn[T : Hash + Eq] SelectionSpecState::init_and_track(
  self : SelectionSpecState[T],
  ctx : @patch.PatchTrackContext[SelectionPatch[T]],
  spec_idx : Int32,
) -> Unit {
  self.clear_state()
  match self.source {
    Single(atom) => {
      self.applied_single.val = atom.peek()
      ctx.track_atom_with(atom, fn() { SelectionPatch::SingleChanged(spec_idx) })
    }
    Multi(set) => {
      let cur = set.peek_array()
      for i = 0; i < cur.length(); i = i + 1 {
        self.applied_multi.set(cur[i], ())
      }
      ctx.track_channel(set.patch_channel(), fn(p) {
        SelectionPatch::MultiChanged(spec_idx, p)
      })
    }
  }
}

///|
fn[T : Hash + Eq] SelectionSpecState::is_applied_selected(
  self : SelectionSpecState[T],
  item : T,
) -> Bool {
  match self.source {
    Single(_) =>
      match self.applied_single.val {
        Some(v) => v == item
        None => false
      }
    Multi(_) => self.applied_multi.contains(item)
  }
}

///|
fn[T : Hash + Eq] SelectionSpecState::register_indicator(
  self : SelectionSpecState[T],
  rt : @core.Runtime,
  item : T,
) -> @core.Atom[Bool] {
  let ind = @core.Atom::new(rt, self.is_applied_selected(item))
  match self.item_to_indicators.get(item) {
    Some(arr) => arr.push(ind)
    None => self.item_to_indicators.set(item, [ind])
  }
  ind
}

///|
fn[T : Hash + Eq] SelectionSpecState::unregister_and_dispose(
  self : SelectionSpecState[T],
  item : T,
  ind : @core.Atom[Bool],
) -> Unit {
  match self.item_to_indicators.get(item) {
    Some(arr) => {
      let len = arr.length()
      for i = 0; i < len; i = i + 1 {
        if physical_equal(arr[i], ind) {
          let last = len - 1
          if i != last {
            arr[i] = arr[last]
          }
          ignore(arr.pop())
          break
        }
      }
      if arr.is_empty() {
        self.item_to_indicators.remove(item)
      }
    }
    None => ()
  }
  ind.dispose()
}

///|
fn[T : Hash + Eq] SelectionSpecState::set_item_indicators(
  self : SelectionSpecState[T],
  item : T,
  flag : Bool,
) -> Unit {
  match self.item_to_indicators.get(item) {
    Some(arr) =>
      for i = 0; i < arr.length(); i = i + 1 {
        arr[i].set(flag)
      }
    None => ()
  }
}

///|
/// Sole writer for `applied_single`. Ensures any previously selected alive
/// indicator is cleared before transitioning to `next` (closing B-01 across
/// `SingleChanged` and all `auto_reset` paths).
fn[T : Hash + Eq] SelectionSpecState::reconcile_single(
  self : SelectionSpecState[T],
  next : T?,
) -> Unit {
  let prev = self.applied_single.val
  if prev == next {
    return
  }
  match prev {
    Some(old_item) => self.set_item_indicators(old_item, false)
    None => ()
  }
  self.applied_single.val = next
  match next {
    Some(new_item) => self.set_item_indicators(new_item, true)
    None => ()
  }
}

///|
fn[T : Hash + Eq] SelectionSpecState::apply_single_changed(
  self : SelectionSpecState[T],
) -> Unit {
  match self.source {
    Single(atom) => self.reconcile_single(atom.peek())
    Multi(_) => ()
  }
}

///|
fn[T : Hash + Eq] SelectionSpecState::apply_multi_patch(
  self : SelectionSpecState[T],
  patch : @patch.SetPatch[T],
) -> Unit {
  match patch {
    @patch.SetPatch::Add(item) => {
      self.applied_multi.set(item, ())
      self.set_item_indicators(item, true)
    }
    @patch.SetPatch::Delete(item) => {
      self.applied_multi.remove(item)
      self.set_item_indicators(item, false)
    }
    @patch.SetPatch::Replace(added~, deleted~) => {
      for i = 0; i < deleted.length(); i = i + 1 {
        let d = deleted[i]
        self.applied_multi.remove(d)
        self.set_item_indicators(d, false)
      }
      for i = 0; i < added.length(); i = i + 1 {
        let a = added[i]
        self.applied_multi.set(a, ())
        self.set_item_indicators(a, true)
      }
    }
  }
}

///|
/// Coalesces a contiguous run of `MultiChanged` patches for this spec so
/// round-trip `add`/`delete` pairs inside the same `batch` emit zero indicator
/// writes and zero downstream recomputations.
fn[T : Hash + Eq] SelectionSpecState::apply_multi_patch_run(
  self : SelectionSpecState[T],
  patches : Array[@patch.SetPatch[T]],
) -> Unit {
  let len = patches.length()
  if len == 0 {
    return
  }
  if len == 1 {
    self.apply_multi_patch(patches[0])
    return
  }
  let prev_state : Map[T, Bool] = Map([])
  let touched : Array[T] = []
  let record_prev = fn(item : T) -> Unit {
    if !prev_state.contains(item) {
      prev_state.set(item, self.applied_multi.contains(item))
      touched.push(item)
    }
  }
  for i = 0; i < len; i = i + 1 {
    match patches[i] {
      @patch.SetPatch::Add(item) => {
        record_prev(item)
        self.applied_multi.set(item, ())
      }
      @patch.SetPatch::Delete(item) => {
        record_prev(item)
        self.applied_multi.remove(item)
      }
      @patch.SetPatch::Replace(added~, deleted~) => {
        for j = 0; j < deleted.length(); j = j + 1 {
          let d = deleted[j]
          record_prev(d)
          self.applied_multi.remove(d)
        }
        for j = 0; j < added.length(); j = j + 1 {
          let a = added[j]
          record_prev(a)
          self.applied_multi.set(a, ())
        }
      }
    }
  }
  for i = 0; i < touched.length(); i = i + 1 {
    let item = touched[i]
    let was_sel = prev_state.get(item).unwrap_or(false)
    let now_sel = self.applied_multi.contains(item)
    if now_sel != was_sel {
      self.set_item_indicators(item, now_sel)
    }
  }
}

///|
fn[T : Hash + Eq] SelectionSpecState::auto_reset_deleted_item(
  self : SelectionSpecState[T],
  item : T,
) -> Unit {
  if !self.auto_reset {
    return
  }
  if self.item_to_indicators.contains(item) {
    return
  }
  match self.source {
    Single(atom) =>
      match atom.peek() {
        Some(cur) =>
          if cur == item {
            atom.set(None)
            self.reconcile_single(None)
          }
        None => ()
      }
    Multi(set) => if set.peek_has(item) { set.delete(item) }
  }
}

///|
fn[T : Hash + Eq] SelectionSpecState::auto_reset_deleted_items(
  self : SelectionSpecState[T],
  deleted : Array[T],
) -> Unit {
  if !self.auto_reset {
    return
  }
  for i = 0; i < deleted.length(); i = i + 1 {
    self.auto_reset_deleted_item(deleted[i])
  }
}

///|
fn[T : Hash + Eq] SelectionSpecState::apply_splice(
  self : SelectionSpecState[T],
  rt : @core.Runtime,
  start : Int32,
  deleted : Array[T],
  inserted : Array[T],
) -> Array[@core.Atom[Bool]] {
  let del_len = deleted.length()
  for i = 0; i < del_len; i = i + 1 {
    self.unregister_and_dispose(deleted[i], self.slot_indicators[start + i])
  }
  let ins_len = inserted.length()
  let new_inds : Array[@core.Atom[Bool]] = Array(capacity=ins_len)
  for i = 0; i < ins_len; i = i + 1 {
    new_inds.push(self.register_indicator(rt, inserted[i]))
  }
  splice_array(self.slot_indicators, start, del_len, new_inds)
  new_inds
}

///|
fn[T : Hash + Eq] SelectionSpecState::apply_set_at(
  self : SelectionSpecState[T],
  rt : @core.Runtime,
  index : Int32,
  old_value : T,
  new_value : T,
) -> @core.Atom[Bool] {
  self.unregister_and_dispose(old_value, self.slot_indicators[index])
  let new_ind = self.register_indicator(rt, new_value)
  self.slot_indicators[index] = new_ind
  new_ind
}

///|
fn[T] SelectionSpecState::dispose_all_slots(
  self : SelectionSpecState[T],
) -> Unit {
  for i = 0; i < self.slot_indicators.length(); i = i + 1 {
    self.slot_indicators[i].dispose()
  }
  self.slot_indicators.clear()
  self.item_to_indicators.clear()
}

///|
/// Creates a read-only derived `RxList[(T, @core.Atom[Bool])]` pairing each
/// element of `source` with a reactive boolean indicator atom that tracks
/// whether the element is currently selected by `selected`.
///
/// - Selection changes update only the affected indicator atoms in O(1)
///   (O(|delta|) for multi-selection `Replace`), leaving unaffected items with
///   zero downstream recomputations.
/// - When `auto_reset` is `true`, removing the last copy of a selected element
///   from `source` automatically clears `Single(atom)` to `None` or deletes the
///   element from `Multi(set)`.
pub fn[T : Hash + Eq] create_selection(
  source : @list.RxList[T],
  selected : SelectionSource[T],
  auto_reset~ : Bool = false,
  scheduler? : &@core.Scheduler,
) -> @list.RxList[(T, @core.Atom[Bool])] {
  let rt = source.runtime()
  let spec = SelectionSpecState::new(
    rt, selected, auto_reset, "create_selection",
  )
  let source_pending : Ref[Int32] = Ref(0)
  let deferred_single : Ref[Bool] = Ref(false)
  let use_direct_single = scheduler is None &&
    (match selected {
      Single(_) => true
      Multi(_) => false
    })
  @list.RxList::derived(
    rt,
    scheduler?,
    compute=fn(ctx, _writer) {
      source_pending.val = 0
      deferred_single.val = false
      if use_direct_single {
        spec.clear_state()
        match selected {
          Single(atom) => {
            spec.applied_single.val = atom.peek()
            match atom.id() {
              Some(sig) => {
                rt.enter_scope(ctx.scope())
                let eff = rt.create_manual_effect(fn() {
                  if source_pending.val == 0 {
                    rt.enter_untrack()
                    spec.apply_single_changed()
                    rt.exit_untrack()
                  } else {
                    deferred_single.val = true
                  }
                })
                rt.manual_track(eff, sig)
                rt.exit_scope()
              }
              None => ()
            }
          }
          Multi(_) => ()
        }
        ctx.track_channel(source.patch_channel(), fn(p) {
          source_pending.val += 1
          SelectionPatch::Source(p)
        })
      } else {
        spec.init_and_track(ctx, 0)
        ctx.track_channel(source.patch_channel(), fn(p) {
          SelectionPatch::Source(p)
        })
      }
      ctx.on_cleanup(fn() {
        source_pending.val = 0
        deferred_single.val = false
        spec.clear_state()
      })
      let items = source.peek_array()
      let len = items.length()
      let entries : Array[(T, @core.Atom[Bool])] = Array(capacity=len)
      for i = 0; i < len; i = i + 1 {
        let item = items[i]
        let ind = spec.register_indicator(rt, item)
        spec.slot_indicators.push(ind)
        entries.push((item, ind))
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
          SelectionPatch::Source(list_patch) => {
            if use_direct_single && source_pending.val > 0 {
              source_pending.val -= 1
            }
            match list_patch {
              @patch.ListPatch::Splice(
                start~,
                delete_count=_,
                deleted~,
                inserted~,
              ) => {
                let del_len = deleted.length()
                let new_inds = spec.apply_splice(rt, start, deleted, inserted)
                let ins_len = inserted.length()
                let entries : Array[(T, @core.Atom[Bool])] = Array(
                  capacity=ins_len,
                )
                for i = 0; i < ins_len; i = i + 1 {
                  entries.push((inserted[i], new_inds[i]))
                }
                ignore(writer.splice(start, del_len, inserted=entries))
                spec.auto_reset_deleted_items(deleted)
              }
              @patch.ListPatch::SetAt(index~, old_value~, new_value~) => {
                let new_ind = spec.apply_set_at(rt, index, old_value, new_value)
                writer.set(index, (new_value, new_ind))
                spec.auto_reset_deleted_item(old_value)
              }
              @patch.ListPatch::Reorder(info) => {
                apply_reorder(spec.slot_indicators, info.moves)
                writer.reorder_with_info(info)
              }
              @patch.ListPatch::Clear(deleted~) => {
                spec.dispose_all_slots()
                writer.clear()
                spec.auto_reset_deleted_items(deleted)
              }
              @patch.ListPatch::ReplaceAll(old_items~, new_items~) => {
                spec.dispose_all_slots()
                let len = new_items.length()
                let entries : Array[(T, @core.Atom[Bool])] = Array(capacity=len)
                for i = 0; i < len; i = i + 1 {
                  let item = new_items[i]
                  let ind = spec.register_indicator(rt, item)
                  spec.slot_indicators.push(ind)
                  entries.push((item, ind))
                }
                writer.replace_data(entries)
                spec.auto_reset_deleted_items(old_items)
              }
            }
            p_idx = p_idx + 1
          }
          SelectionPatch::SingleChanged(_) => {
            spec.apply_single_changed()
            p_idx = p_idx + 1
          }
          SelectionPatch::MultiChanged(_, set_patch) => {
            let run : Array[@patch.SetPatch[T]] = [set_patch]
            p_idx = p_idx + 1
            while p_idx < patches.length() {
              match patches[p_idx] {
                SelectionPatch::MultiChanged(_, next_patch) => {
                  run.push(next_patch)
                  p_idx = p_idx + 1
                }
                _ => break
              }
            }
            spec.apply_multi_patch_run(run)
          }
        }
      }
      if use_direct_single && deferred_single.val {
        deferred_single.val = false
        spec.apply_single_changed()
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
/// Convenience constructor for single-item selection backed by `@core.Atom[T?]`.
pub fn[T : Hash + Eq] create_single_selection(
  source : @list.RxList[T],
  selected : @core.Atom[T?],
  auto_reset~ : Bool = false,
  scheduler? : &@core.Scheduler,
) -> @list.RxList[(T, @core.Atom[Bool])] {
  create_selection(
    source,
    SelectionSource::Single(selected),
    auto_reset~,
    scheduler?,
  )
}

///|
/// Convenience constructor for multi-item selection backed by `@set.RxSet[T]`.
pub fn[T : Hash + Eq] create_multi_selection(
  source : @list.RxList[T],
  selected : @set.RxSet[T],
  auto_reset~ : Bool = false,
  scheduler? : &@core.Scheduler,
) -> @list.RxList[(T, @core.Atom[Bool])] {
  create_selection(
    source,
    SelectionSource::Multi(selected),
    auto_reset~,
    scheduler?,
  )
}

///|
/// Combines multiple independent selection sources (single or multi, each with
/// its own `auto_reset` flag) over `source` into a single read-only derived
/// `RxList[(T, Array[@core.Atom[Bool]])]`.
pub fn[T : Hash + Eq] create_selections(
  source : @list.RxList[T],
  specs : Array[(SelectionSource[T], Bool)],
  scheduler? : &@core.Scheduler,
) -> @list.RxList[(T, Array[@core.Atom[Bool]])] {
  let rt = source.runtime()
  let spec_count = specs.length()
  let states : Array[SelectionSpecState[T]] = Array(capacity=spec_count)
  for k = 0; k < spec_count; k = k + 1 {
    let (sel, auto_reset) = specs[k]
    states.push(
      SelectionSpecState::new(rt, sel, auto_reset, "create_selections"),
    )
  }
  @list.RxList::derived(
    rt,
    scheduler?,
    compute=fn(ctx, _writer) {
      for k = 0; k < spec_count; k = k + 1 {
        states[k].init_and_track(ctx, k)
      }
      ctx.track_channel(source.patch_channel(), fn(p) {
        SelectionPatch::Source(p)
      })
      ctx.on_cleanup(fn() {
        for k = 0; k < spec_count; k = k + 1 {
          states[k].clear_state()
        }
      })
      let items = source.peek_array()
      let len = items.length()
      let entries : Array[(T, Array[@core.Atom[Bool]])] = Array(capacity=len)
      for i = 0; i < len; i = i + 1 {
        let item = items[i]
        let inds : Array[@core.Atom[Bool]] = Array(capacity=spec_count)
        for k = 0; k < spec_count; k = k + 1 {
          let ind = states[k].register_indicator(rt, item)
          states[k].slot_indicators.push(ind)
          inds.push(ind)
        }
        entries.push((item, inds))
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
          SelectionPatch::Source(list_patch) => {
            match list_patch {
              @patch.ListPatch::Splice(
                start~,
                delete_count=_,
                deleted~,
                inserted~,
              ) => {
                let del_len = deleted.length()
                let ins_len = inserted.length()
                let per_spec_new : Array[Array[@core.Atom[Bool]]] = Array(
                  capacity=spec_count,
                )
                for k = 0; k < spec_count; k = k + 1 {
                  per_spec_new.push(
                    states[k].apply_splice(rt, start, deleted, inserted),
                  )
                }
                let entries : Array[(T, Array[@core.Atom[Bool]])] = Array(
                  capacity=ins_len,
                )
                for i = 0; i < ins_len; i = i + 1 {
                  let inds : Array[@core.Atom[Bool]] = Array(
                    capacity=spec_count,
                  )
                  for k = 0; k < spec_count; k = k + 1 {
                    inds.push(per_spec_new[k][i])
                  }
                  entries.push((inserted[i], inds))
                }
                ignore(writer.splice(start, del_len, inserted=entries))
                for k = 0; k < spec_count; k = k + 1 {
                  states[k].auto_reset_deleted_items(deleted)
                }
              }
              @patch.ListPatch::SetAt(index~, old_value~, new_value~) => {
                let inds : Array[@core.Atom[Bool]] = Array(capacity=spec_count)
                for k = 0; k < spec_count; k = k + 1 {
                  inds.push(
                    states[k].apply_set_at(rt, index, old_value, new_value),
                  )
                }
                writer.set(index, (new_value, inds))
                for k = 0; k < spec_count; k = k + 1 {
                  states[k].auto_reset_deleted_item(old_value)
                }
              }
              @patch.ListPatch::Reorder(info) => {
                for k = 0; k < spec_count; k = k + 1 {
                  apply_reorder(states[k].slot_indicators, info.moves)
                }
                writer.reorder_with_info(info)
              }
              @patch.ListPatch::Clear(deleted~) => {
                for k = 0; k < spec_count; k = k + 1 {
                  states[k].dispose_all_slots()
                }
                writer.clear()
                for k = 0; k < spec_count; k = k + 1 {
                  states[k].auto_reset_deleted_items(deleted)
                }
              }
              @patch.ListPatch::ReplaceAll(old_items~, new_items~) => {
                for k = 0; k < spec_count; k = k + 1 {
                  states[k].dispose_all_slots()
                }
                let len = new_items.length()
                let entries : Array[(T, Array[@core.Atom[Bool]])] = Array(
                  capacity=len,
                )
                for i = 0; i < len; i = i + 1 {
                  let item = new_items[i]
                  let inds : Array[@core.Atom[Bool]] = Array(
                    capacity=spec_count,
                  )
                  for k = 0; k < spec_count; k = k + 1 {
                    let ind = states[k].register_indicator(rt, item)
                    states[k].slot_indicators.push(ind)
                    inds.push(ind)
                  }
                  entries.push((item, inds))
                }
                writer.replace_data(entries)
                for k = 0; k < spec_count; k = k + 1 {
                  states[k].auto_reset_deleted_items(old_items)
                }
              }
            }
            p_idx = p_idx + 1
          }
          SelectionPatch::SingleChanged(spec_idx) => {
            states[spec_idx].apply_single_changed()
            p_idx = p_idx + 1
          }
          SelectionPatch::MultiChanged(spec_idx, set_patch) => {
            let run : Array[@patch.SetPatch[T]] = [set_patch]
            p_idx = p_idx + 1
            while p_idx < patches.length() {
              match patches[p_idx] {
                SelectionPatch::MultiChanged(next_spec, next_patch) =>
                  if next_spec == spec_idx {
                    run.push(next_patch)
                    p_idx = p_idx + 1
                  } else {
                    break
                  }
                _ => break
              }
            }
            states[spec_idx].apply_multi_patch_run(run)
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}
