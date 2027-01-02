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
/// Pre-mutation auto-reset plan captured while `item_to_indicator` still
/// reflects the pre-mutation source multiset, enabling O(1) `Single` auto-reset
/// and O(min(|deleted|, |set|)) `Multi` auto-reset with exact absent-value
/// semantics.
priv enum AutoResetPlan[T] {
  NoOp
  SingleCandidate(T)
  MultiCandidates(Array[T])
  MultiScanDeleted(Array[T])
}

///|
/// Per-spec state storing the primary indicator directly in `item_to_indicator`
/// (zero per-item `Array` or enum-tag wrapper allocations for unique items) and
/// lazily allocating `item_to_extra` only when duplicate equal items exist.
priv struct SelectionSpecState[T] {
  source : SelectionSource[T]
  auto_reset : Bool
  mut slots_scope : @core.OwnerScope?
  mut item_to_indicator : Map[T, @core.Atom[Bool]]
  mut item_to_extra : Map[T, Array[@core.Atom[Bool]]]?
  mut map_capacity_hint : Int32
  mut slot_indicators : Array[@core.Atom[Bool]]
  mut applied_single : T?
  mut applied_single_indicator : @core.Atom[Bool]?
  mut applied_single_extra : Array[@core.Atom[Bool]]?
  mut applied_multi : Map[T, Unit]
}

///|
let dead_indicator_atom : @core.Atom[Bool] = @core.Atom::fixed(false)

///|
/// Package-private in-place array splice helper shared by selection operators.
/// Assumes `0 <= start <= arr.length()` and `0 <= delete_count <= arr.length() - start`.
fn[T] splice_array(
  arr : Array[T],
  start : Int32,
  delete_count : Int32,
  inserted : Array[T],
  placeholder? : T,
) -> Unit {
  let origin_len = arr.length()
  let ins_len = inserted.length()
  if delete_count == 0 && ins_len == 0 {
    return
  }
  if delete_count == 0 && start == origin_len {
    arr.reserve_capacity(origin_len + ins_len)
    for i = 0; i < ins_len; i = i + 1 {
      arr.push(inserted[i])
    }
    return
  }
  let tail_start = start + delete_count
  let tail_len = origin_len - tail_start
  let new_len = origin_len - delete_count + ins_len
  if new_len > origin_len {
    arr.reserve_capacity(new_len)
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
    if arr.is_empty() ||
      (arr.capacity() > 64 && arr.length() * 4 <= arr.capacity()) {
      arr.shrink_to_fit()
    } else if arr.length() < arr.capacity() {
      let ph = match placeholder {
        Some(v) => v
        None => arr[0]
      }
      arr.release_unused(placeholder=ph)
    }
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
    slots_scope: None,
    item_to_indicator: Map([]),
    item_to_extra: None,
    map_capacity_hint: 4,
    slot_indicators: [],
    applied_single: None,
    applied_single_indicator: None,
    applied_single_extra: None,
    applied_multi: Map([]),
  }
}

///|
fn[T] SelectionSpecState::ensure_slots_scope(
  self : SelectionSpecState[T],
  rt : @core.Runtime,
) -> @core.OwnerScope {
  match self.slots_scope {
    Some(sc) =>
      if sc.is_alive() {
        sc
      } else {
        let ns = rt.create_scope()
        self.slots_scope = Some(ns)
        ns
      }
    None => {
      let ns = rt.create_scope()
      self.slots_scope = Some(ns)
      ns
    }
  }
}

///|
fn[T : Hash + Eq] SelectionSpecState::clear_state(
  self : SelectionSpecState[T],
) -> Unit {
  match self.slots_scope {
    Some(sc) => {
      self.slots_scope = None
      if sc.is_alive() {
        sc.dispose()
      }
    }
    None => ()
  }
  self.item_to_indicator = Map([])
  self.map_capacity_hint = 4
  self.item_to_extra = None
  self.slot_indicators.clear()
  self.slot_indicators.shrink_to_fit()
  self.applied_single = None
  self.applied_single_indicator = None
  self.applied_single_extra = None
  self.applied_multi = Map([])
}

///|
fn[T : Hash + Eq] SelectionSpecState::prepare_bulk_capacity(
  self : SelectionSpecState[T],
  len : Int32,
) -> Unit {
  if self.item_to_indicator.is_empty() && len > self.map_capacity_hint {
    self.item_to_indicator = Map([], capacity=len)
    self.map_capacity_hint = len
  }
  if self.slot_indicators.capacity() < len {
    self.slot_indicators.reserve_capacity(len)
  }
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
      self.applied_single = atom.peek()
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
fn[T : Hash + Eq] SelectionSpecState::has_item_fast(
  self : SelectionSpecState[T],
  item : T,
) -> Bool {
  match self.applied_single {
    Some(cur) =>
      if cur == item {
        return self.applied_single_indicator is Some(_)
      }
    None => ()
  }
  self.item_to_indicator.contains(item)
}

///|
fn[T : Hash + Eq] SelectionSpecState::insert_indicator(
  self : SelectionSpecState[T],
  item : T,
  ind : @core.Atom[Bool],
  update_single_cache : Bool,
) -> Unit {
  let stored = self.item_to_indicator.get_or_init(item, fn() { ind })
  if physical_equal(stored, ind) {
    if update_single_cache {
      self.applied_single_indicator = Some(ind)
    }
  } else {
    let extra = match self.item_to_extra {
      Some(m) => m
      None => {
        let m : Map[T, Array[@core.Atom[Bool]]] = Map([])
        self.item_to_extra = Some(m)
        m
      }
    }
    match extra.get(item) {
      Some(arr) => arr.push(ind)
      None => {
        let arr = [ind]
        extra.set(item, arr)
        if update_single_cache {
          self.applied_single_extra = Some(arr)
        }
      }
    }
  }
}

///|

///|
fn bool_eq(a : Bool, b : Bool) -> Bool {
  a == b
}

///|
fn[T : Hash + Eq] SelectionSpecState::register_indicator(
  self : SelectionSpecState[T],
  rt : @core.Runtime,
  item : T,
) -> @core.Atom[Bool] {
  let sc = self.ensure_slots_scope(rt)
  rt.enter_scope(sc)
  let ind = match self.source {
    Single(_) => {
      let is_sel = match self.applied_single {
        Some(v) => v == item
        None => false
      }
      let ind = @core.Atom::new_with_eq(rt, is_sel, bool_eq)
      self.insert_indicator(item, ind, is_sel)
      ind
    }
    Multi(_) => {
      let is_sel = !self.applied_multi.is_empty() &&
        self.applied_multi.contains(item)
      let ind = @core.Atom::new_with_eq(rt, is_sel, bool_eq)
      self.insert_indicator(item, ind, false)
      ind
    }
  }
  rt.exit_scope()
  ind
}

///|
fn[T : Hash + Eq] SelectionSpecState::register_and_append_entries(
  self : SelectionSpecState[T],
  rt : @core.Runtime,
  items : Array[T],
) -> Array[(T, @core.Atom[Bool])] {
  let len = items.length()
  let entries : Array[(T, @core.Atom[Bool])] = Array(capacity=len)
  if len == 0 {
    return entries
  }
  self.slot_indicators.reserve_capacity(self.slot_indicators.length() + len)
  let sc = self.ensure_slots_scope(rt)
  rt.enter_scope(sc)
  match self.source {
    Single(_) =>
      match self.applied_single {
        None =>
          for i = 0; i < len; i = i + 1 {
            let item = items[i]
            let ind = @core.Atom::new_with_eq(rt, false, bool_eq)
            self.insert_indicator(item, ind, false)
            self.slot_indicators.push(ind)
            entries.push((item, ind))
          }
        Some(sel_val) =>
          for i = 0; i < len; i = i + 1 {
            let item = items[i]
            let is_sel = item == sel_val
            let ind = @core.Atom::new_with_eq(rt, is_sel, bool_eq)
            self.insert_indicator(item, ind, is_sel)
            self.slot_indicators.push(ind)
            entries.push((item, ind))
          }
      }
    Multi(_) =>
      if self.applied_multi.is_empty() {
        for i = 0; i < len; i = i + 1 {
          let item = items[i]
          let ind = @core.Atom::new_with_eq(rt, false, bool_eq)
          self.insert_indicator(item, ind, false)
          self.slot_indicators.push(ind)
          entries.push((item, ind))
        }
      } else {
        for i = 0; i < len; i = i + 1 {
          let item = items[i]
          let ind = @core.Atom::new_with_eq(
            rt,
            self.applied_multi.contains(item),
            bool_eq,
          )
          self.insert_indicator(item, ind, false)
          self.slot_indicators.push(ind)
          entries.push((item, ind))
        }
      }
  }
  rt.exit_scope()
  entries
}

///|
fn[T : Hash + Eq] SelectionSpecState::unregister_and_dispose(
  self : SelectionSpecState[T],
  item : T,
  ind : @core.Atom[Bool],
) -> Unit {
  match self.item_to_extra {
    None =>
      match self.item_to_indicator.remove_and_get(item) {
        Some(existing) =>
          if physical_equal(existing, ind) {
            match self.applied_single_indicator {
              Some(cached) =>
                if physical_equal(cached, ind) {
                  self.applied_single_indicator = None
                }
              None => ()
            }
          } else {
            self.item_to_indicator.set(item, existing)
          }
        None => ()
      }
    Some(extra) =>
      match self.item_to_indicator.get(item) {
        Some(primary) =>
          if physical_equal(primary, ind) {
            match extra.get(item) {
              Some(arr) => {
                let promoted = arr.pop().unwrap()
                self.item_to_indicator.set(item, promoted)
                let extra_became_empty = arr.is_empty()
                if extra_became_empty {
                  extra.remove(item)
                  if extra.is_empty() {
                    self.item_to_extra = None
                  }
                } else if arr.capacity() > 64 &&
                  arr.length() * 4 <= arr.capacity() {
                  arr.shrink_to_fit()
                } else {
                  arr.release_unused(placeholder=dead_indicator_atom)
                }
                match self.applied_single_indicator {
                  Some(cached) =>
                    if physical_equal(cached, ind) {
                      self.applied_single_indicator = Some(promoted)
                      if extra_became_empty {
                        self.applied_single_extra = None
                      }
                    }
                  None => ()
                }
              }
              None => {
                self.item_to_indicator.remove(item)
                match self.applied_single_indicator {
                  Some(cached) =>
                    if physical_equal(cached, ind) {
                      self.applied_single_indicator = None
                    }
                  None => ()
                }
              }
            }
          } else {
            match extra.get(item) {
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
                  extra.remove(item)
                  if extra.is_empty() {
                    self.item_to_extra = None
                  }
                  match self.applied_single {
                    Some(cur) =>
                      if cur == item {
                        self.applied_single_extra = None
                      }
                    None => ()
                  }
                } else if arr.capacity() > 64 &&
                  arr.length() * 4 <= arr.capacity() {
                  arr.shrink_to_fit()
                } else {
                  arr.release_unused(placeholder=dead_indicator_atom)
                }
              }
              None => ()
            }
          }
        None => ()
      }
  }
  ind.dispose()
}

///|
fn[T : Hash + Eq] SelectionSpecState::set_item_indicators(
  self : SelectionSpecState[T],
  item : T,
  flag : Bool,
) -> Unit {
  match self.item_to_indicator.get(item) {
    Some(ind) => {
      ind.set(flag)
      match self.item_to_extra {
        Some(extra) =>
          match extra.get(item) {
            Some(arr) =>
              for i = 0; i < arr.length(); i = i + 1 {
                arr[i].set(flag)
              }
            None => ()
          }
        None => ()
      }
    }
    None => ()
  }
}

///|
/// Sole writer for `applied_single`, `applied_single_indicator`, and
/// `applied_single_extra`. Clears any previously selected alive indicator(s) in
/// O(1) via the cached handle(s) (zero map lookups) before transitioning to
/// `next`.
fn[T : Hash + Eq] SelectionSpecState::reconcile_single(
  self : SelectionSpecState[T],
  next : T?,
) -> Unit {
  if self.applied_single == next {
    return
  }
  let prev_ind = self.applied_single_indicator
  let prev_extra = self.applied_single_extra
  self.applied_single = next
  match next {
    Some(new_item) =>
      match self.item_to_indicator.get(new_item) {
        Some(ind) => {
          self.applied_single_indicator = Some(ind)
          self.applied_single_extra = match self.item_to_extra {
            Some(extra) => extra.get(new_item)
            None => None
          }
        }
        None => {
          self.applied_single_indicator = None
          self.applied_single_extra = None
        }
      }
    None => {
      self.applied_single_indicator = None
      self.applied_single_extra = None
    }
  }
  match prev_ind {
    Some(ind) => ind.set(false)
    None => ()
  }
  match prev_extra {
    Some(arr) =>
      for i = 0; i < arr.length(); i = i + 1 {
        arr[i].set(false)
      }
    None => ()
  }
  match self.applied_single_indicator {
    Some(ind) => ind.set(true)
    None => ()
  }
  match self.applied_single_extra {
    Some(arr) =>
      for i = 0; i < arr.length(); i = i + 1 {
        arr[i].set(true)
      }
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
      if self.applied_multi.is_empty() {
        self.applied_multi = Map([])
      }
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
      if self.applied_multi.is_empty() {
        self.applied_multi = Map([])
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
  if self.applied_multi.is_empty() {
    self.applied_multi = Map([])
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
  match self.source {
    Single(atom) =>
      match atom.peek() {
        Some(cur) =>
          if cur == item && !self.has_item_fast(item) {
            atom.set(None)
            self.reconcile_single(None)
          }
        None => ()
      }
    Multi(set) =>
      if set.peek_size() > 0 &&
        set.peek_has(item) &&
        !self.item_to_indicator.contains(item) {
        set.delete(item)
      }
  }
}

///|
/// Captures a pre-mutation auto-reset plan while `item_to_indicator` still
/// contains the pre-mutation source multiset:
/// - `Single`: O(1) (0 hash lookups when `atom.peek() == applied_single`).
/// - `Multi`: O(min(|deleted|, |set|)).
fn[T : Hash + Eq] SelectionSpecState::prepare_auto_reset(
  self : SelectionSpecState[T],
  deleted : Array[T],
) -> AutoResetPlan[T] {
  if !self.auto_reset || deleted.is_empty() {
    return NoOp
  }
  match self.source {
    Single(atom) =>
      match atom.peek() {
        Some(cur) =>
          if self.has_item_fast(cur) {
            SingleCandidate(cur)
          } else {
            NoOp
          }
        None => NoOp
      }
    Multi(set) => {
      let set_len = set.peek_size()
      if set_len == 0 {
        NoOp
      } else if set_len < deleted.length() {
        let cur = set.peek_array()
        let cands : Array[T] = []
        for i = 0; i < cur.length(); i = i + 1 {
          let v = cur[i]
          if self.item_to_indicator.contains(v) {
            cands.push(v)
          }
        }
        if cands.is_empty() {
          NoOp
        } else {
          MultiCandidates(cands)
        }
      } else {
        MultiScanDeleted(deleted)
      }
    }
  }
}

///|
/// Executes a pre-captured `AutoResetPlan` after `item_to_indicator` and the
/// output list have been updated. When `is_clear` is `true`, skips post-checks
/// against the now-empty `item_to_indicator` map.
fn[T : Hash + Eq] SelectionSpecState::finish_auto_reset(
  self : SelectionSpecState[T],
  plan : AutoResetPlan[T],
  is_clear~ : Bool = false,
) -> Unit {
  match plan {
    NoOp => ()
    SingleCandidate(cur) =>
      match self.source {
        Single(atom) =>
          match atom.peek() {
            Some(now) =>
              if now == cur && (is_clear || !self.has_item_fast(cur)) {
                atom.set(None)
                self.reconcile_single(None)
              }
            None => ()
          }
        Multi(_) => ()
      }
    MultiCandidates(cands) =>
      match self.source {
        Multi(set) =>
          for i = 0; i < cands.length(); i = i + 1 {
            let v = cands[i]
            if (is_clear || !self.item_to_indicator.contains(v)) &&
              set.peek_has(v) {
              set.delete(v)
            }
          }
        Single(_) => ()
      }
    MultiScanDeleted(deleted) =>
      match self.source {
        Multi(set) =>
          for i = 0; i < deleted.length(); i = i + 1 {
            let v = deleted[i]
            if set.peek_has(v) &&
              (is_clear || !self.item_to_indicator.contains(v)) {
              set.delete(v)
            }
          }
        Single(_) => ()
      }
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
  if ins_len > 0 {
    let sc = self.ensure_slots_scope(rt)
    rt.enter_scope(sc)
    match self.source {
      Single(_) =>
        match self.applied_single {
          None =>
            for i = 0; i < ins_len; i = i + 1 {
              let ind = @core.Atom::new_with_eq(rt, false, bool_eq)
              self.insert_indicator(inserted[i], ind, false)
              new_inds.push(ind)
            }
          Some(sel_val) =>
            for i = 0; i < ins_len; i = i + 1 {
              let item = inserted[i]
              let is_sel = item == sel_val
              let ind = @core.Atom::new_with_eq(rt, is_sel, bool_eq)
              self.insert_indicator(item, ind, is_sel)
              new_inds.push(ind)
            }
        }
      Multi(_) =>
        if self.applied_multi.is_empty() {
          for i = 0; i < ins_len; i = i + 1 {
            let ind = @core.Atom::new_with_eq(rt, false, bool_eq)
            self.insert_indicator(inserted[i], ind, false)
            new_inds.push(ind)
          }
        } else {
          for i = 0; i < ins_len; i = i + 1 {
            let item = inserted[i]
            let ind = @core.Atom::new_with_eq(
              rt,
              self.applied_multi.contains(item),
              bool_eq,
            )
            self.insert_indicator(item, ind, false)
            new_inds.push(ind)
          }
        }
    }
    rt.exit_scope()
  }
  splice_array(
    self.slot_indicators,
    start,
    del_len,
    new_inds,
    placeholder=dead_indicator_atom,
  )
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
/// Registers indicator atoms for `inserted` while `slots_scope` is already
/// active on `rt`, appending them to `dst_inds`, `(item, ind)` pairs to
/// `dst_entries`, and optionally to `patch_ins` when patch observers exist.
fn[T : Hash + Eq] SelectionSpecState::register_batch_inserted(
  self : SelectionSpecState[T],
  rt : @core.Runtime,
  inserted : Array[T],
  dst_inds : Array[@core.Atom[Bool]],
  dst_entries : Array[(T, @core.Atom[Bool])],
  patch_ins : Array[(T, @core.Atom[Bool])]?,
) -> Unit {
  let ins_len = inserted.length()
  if ins_len == 0 {
    return
  }
  match self.source {
    Single(_) =>
      match self.applied_single {
        None =>
          for i = 0; i < ins_len; i = i + 1 {
            let item = inserted[i]
            let ind = @core.Atom::new_with_eq(rt, false, bool_eq)
            self.insert_indicator(item, ind, false)
            dst_inds.push(ind)
            let pair = (item, ind)
            dst_entries.push(pair)
            match patch_ins {
              Some(p) => p.push(pair)
              None => ()
            }
          }
        Some(sel_val) =>
          for i = 0; i < ins_len; i = i + 1 {
            let item = inserted[i]
            let is_sel = item == sel_val
            let ind = @core.Atom::new_with_eq(rt, is_sel, bool_eq)
            self.insert_indicator(item, ind, is_sel)
            dst_inds.push(ind)
            let pair = (item, ind)
            dst_entries.push(pair)
            match patch_ins {
              Some(p) => p.push(pair)
              None => ()
            }
          }
      }
    Multi(_) =>
      if self.applied_multi.is_empty() {
        for i = 0; i < ins_len; i = i + 1 {
          let item = inserted[i]
          let ind = @core.Atom::new_with_eq(rt, false, bool_eq)
          self.insert_indicator(item, ind, false)
          dst_inds.push(ind)
          let pair = (item, ind)
          dst_entries.push(pair)
          match patch_ins {
            Some(p) => p.push(pair)
            None => ()
          }
        }
      } else {
        for i = 0; i < ins_len; i = i + 1 {
          let item = inserted[i]
          let ind = @core.Atom::new_with_eq(
            rt,
            self.applied_multi.contains(item),
            bool_eq,
          )
          self.insert_indicator(item, ind, false)
          dst_inds.push(ind)
          let pair = (item, ind)
          dst_entries.push(pair)
          match patch_ins {
            Some(p) => p.push(pair)
            None => ()
          }
        }
      }
  }
}

///|
/// Scans forward from `p_idx` for a maximal run of strictly non-overlapping
/// monotone `SelectionPatch::Source(ListPatch::Splice(...))` patches.
/// Returns `(run_end, total_del, total_ins)` where `run_end - p_idx >= 2`
/// indicates the single-pass compaction path should be used.
fn[T] scan_monotone_splice_run(
  patches : Array[SelectionPatch[T]],
  p_idx : Int32,
  origin_len : Int32,
) -> (Int32, Int32, Int32) {
  let plen = patches.length()
  let mut cursor : Int32 = 0
  let mut old_cursor : Int32 = 0
  let mut total_del : Int32 = 0
  let mut total_ins : Int32 = 0
  let mut end_idx = p_idx
  while end_idx < plen {
    match patches[end_idx] {
      SelectionPatch::Source(
        @patch.ListPatch::Splice(start~, delete_count=_, deleted~, inserted~),
      ) => {
        if start < cursor {
          break
        }
        let keep = start - cursor
        let del_len = deleted.length()
        if old_cursor + keep + del_len > origin_len {
          break
        }
        let ins_len = inserted.length()
        old_cursor += keep + del_len
        cursor = start + ins_len
        total_del += del_len
        total_ins += ins_len
        end_idx += 1
      }
      _ => break
    }
  }
  (end_idx, total_del, total_ins)
}

///|
/// Captures a pre-mutation `AutoResetPlan` for a batched splice run in O(1) for
/// `Single` or O(min(total_del, |set|)) for `Multi`.
fn[T : Hash + Eq] SelectionSpecState::prepare_auto_reset_splice_run(
  self : SelectionSpecState[T],
  patches : Array[SelectionPatch[T]],
  p_idx : Int32,
  run_end : Int32,
  total_del : Int32,
) -> AutoResetPlan[T] {
  if !self.auto_reset || total_del == 0 {
    return NoOp
  }
  match self.source {
    Single(atom) =>
      match atom.peek() {
        Some(cur) =>
          if self.has_item_fast(cur) {
            SingleCandidate(cur)
          } else {
            NoOp
          }
        None => NoOp
      }
    Multi(set) => {
      let set_len = set.peek_size()
      if set_len == 0 {
        NoOp
      } else if set_len < total_del {
        let cur = set.peek_array()
        let cands : Array[T] = []
        for i = 0; i < cur.length(); i = i + 1 {
          let v = cur[i]
          if self.item_to_indicator.contains(v) {
            cands.push(v)
          }
        }
        if cands.is_empty() {
          NoOp
        } else {
          MultiCandidates(cands)
        }
      } else {
        let all_del : Array[T] = Array(capacity=total_del)
        for j = p_idx; j < run_end; j = j + 1 {
          match patches[j] {
            SelectionPatch::Source(@patch.ListPatch::Splice(deleted~, ..)) =>
              for k = 0; k < deleted.length(); k = k + 1 {
                all_del.push(deleted[k])
              }
            _ => ()
          }
        }
        MultiScanDeleted(all_del)
      }
    }
  }
}

///|
/// Applies a monotone non-overlapping run of `Splice` patches in a single
/// $O(N + \sum |\text{ins}|)$ compaction pass with zero per-patch `Array::remove`
/// / `Array::insert` shifts.
fn[T : Hash + Eq] SelectionSpecState::apply_monotone_splice_run(
  self : SelectionSpecState[T],
  rt : @core.Runtime,
  writer : @list.RxListWriter[(T, @core.Atom[Bool])],
  patches : Array[SelectionPatch[T]],
  p_idx : Int32,
  run_end : Int32,
  total_del : Int32,
  total_ins : Int32,
) -> Unit {
  let old_inds = self.slot_indicators
  let old_len = old_inds.length()
  let new_len = old_len - total_del + total_ins
  let plan = self.prepare_auto_reset_splice_run(
    patches, p_idx, run_end, total_del,
  )
  let new_inds : Array[@core.Atom[Bool]] = Array(capacity=new_len)
  let new_entries : Array[(T, @core.Atom[Bool])] = Array(capacity=new_len)
  let want_patches = writer.has_patch_observers()
  let out_patches : Array[@patch.ListPatch[(T, @core.Atom[Bool])]] = if want_patches {
    Array(capacity=run_end - p_idx)
  } else {
    []
  }
  if total_ins > 0 {
    let sc = self.ensure_slots_scope(rt)
    rt.enter_scope(sc)
  }
  let mut old_pos : Int32 = 0
  let mut new_pos : Int32 = 0
  let mut first_changed : Int32 = -1
  for j = p_idx; j < run_end; j = j + 1 {
    match patches[j] {
      SelectionPatch::Source(
        @patch.ListPatch::Splice(start~, delete_count=_, deleted~, inserted~),
      ) => {
        if first_changed < 0 {
          first_changed = start
        }
        let keep = start - new_pos
        if keep > 0 {
          for k = 0; k < keep; k = k + 1 {
            new_inds.push(old_inds[old_pos + k])
          }
          writer.copy_range_to(old_pos, old_pos + keep, new_entries)
          old_pos += keep
          new_pos += keep
        }
        let del_len = deleted.length()
        let del_entries : Array[(T, @core.Atom[Bool])] = if want_patches &&
          del_len > 0 {
          let a : Array[(T, @core.Atom[Bool])] = Array(capacity=del_len)
          writer.copy_range_to(old_pos, old_pos + del_len, a)
          a
        } else {
          []
        }
        for k = 0; k < del_len; k = k + 1 {
          self.unregister_and_dispose(deleted[k], old_inds[old_pos + k])
        }
        old_pos += del_len
        let ins_len = inserted.length()
        let ins_entries_opt : Array[(T, @core.Atom[Bool])]? = if want_patches &&
          ins_len > 0 {
          Some(Array(capacity=ins_len))
        } else {
          None
        }
        self.register_batch_inserted(
          rt, inserted, new_inds, new_entries, ins_entries_opt,
        )
        new_pos += ins_len
        if want_patches {
          let patch_ins = match ins_entries_opt {
            Some(a) => a
            None => []
          }
          out_patches.push(
            @patch.ListPatch::Splice(
              start~,
              delete_count=del_len,
              deleted=del_entries,
              inserted=patch_ins,
            ),
          )
        }
      }
      _ => ()
    }
  }
  if total_ins > 0 {
    rt.exit_scope()
  }
  if old_pos < old_len {
    for k = old_pos; k < old_len; k = k + 1 {
      new_inds.push(old_inds[k])
    }
    writer.copy_range_to(old_pos, old_len, new_entries)
  }
  self.slot_indicators = new_inds
  if new_len == 0 {
    self.item_to_indicator = Map([])
    self.item_to_extra = None
    self.map_capacity_hint = 4
  }
  writer.commit_patches(
    new_entries,
    out_patches,
    first_changed_idx=if first_changed < 0 { 0 } else { first_changed },
  )
  self.finish_auto_reset(plan, is_clear=new_len == 0)
}

///|
fn[T : Hash + Eq] SelectionSpecState::dispose_all_slots(
  self : SelectionSpecState[T],
) -> Unit {
  match self.slots_scope {
    Some(sc) => {
      self.slots_scope = None
      if sc.is_alive() {
        sc.dispose()
      } else {
        for i = 0; i < self.slot_indicators.length(); i = i + 1 {
          self.slot_indicators[i].dispose()
        }
      }
    }
    None =>
      for i = 0; i < self.slot_indicators.length(); i = i + 1 {
        self.slot_indicators[i].dispose()
      }
  }
  self.slot_indicators.clear()
  self.slot_indicators.shrink_to_fit()
  self.item_to_indicator = Map([])
  self.item_to_extra = None
  self.map_capacity_hint = 4
  self.applied_single_indicator = None
  self.applied_single_extra = None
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
            spec.applied_single = atom.peek()
            match atom.id() {
              Some(sig) => {
                rt.enter_scope(ctx.scope())
                let eff = rt.create_manual_effect(fn() {
                  if source_pending.val == 0 {
                    rt.enter_untrack()
                    spec.reconcile_single(atom.peek())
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
      spec.prepare_bulk_capacity(items.length())
      spec.register_and_append_entries(rt, items)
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
                let origin_len = spec.slot_indicators.length()
                if p_idx + 1 < patches.length() {
                  let (run_end, total_del, total_ins) = scan_monotone_splice_run(
                    patches, p_idx, origin_len,
                  )
                  if run_end - p_idx >= 2 {
                    if use_direct_single {
                      let dec = run_end - p_idx - 1
                      source_pending.val = if source_pending.val > dec {
                        source_pending.val - dec
                      } else {
                        0
                      }
                    }
                    spec.apply_monotone_splice_run(
                      rt, writer, patches, p_idx, run_end, total_del, total_ins,
                    )
                    p_idx = run_end
                    continue
                  }
                }
                let del_len = deleted.length()
                let ins_len = inserted.length()
                if del_len == 0 && start == origin_len {
                  if ins_len == 1 {
                    let item = inserted[0]
                    let ind = spec.register_indicator(rt, item)
                    spec.slot_indicators.push(ind)
                    writer.push((item, ind))
                  } else if ins_len > 1 {
                    if origin_len == 0 {
                      spec.prepare_bulk_capacity(ins_len)
                    }
                    let entries = spec.register_and_append_entries(rt, inserted)
                    ignore(writer.splice(start, 0, inserted=entries))
                  }
                } else if del_len == 1 && ins_len == 0 {
                  let plan = spec.prepare_auto_reset(deleted)
                  spec.unregister_and_dispose(
                    deleted[0],
                    spec.slot_indicators[start],
                  )
                  if start == origin_len - 1 {
                    ignore(spec.slot_indicators.pop())
                    ignore(writer.pop())
                  } else {
                    ignore(spec.slot_indicators.remove(start))
                    writer.remove_at(start)
                  }
                  if spec.slot_indicators.is_empty() ||
                    (
                      spec.slot_indicators.capacity() > 64 &&
                      spec.slot_indicators.length() * 4 <=
                      spec.slot_indicators.capacity()
                    ) {
                    spec.slot_indicators.shrink_to_fit()
                  } else {
                    spec.slot_indicators.release_unused(
                      placeholder=dead_indicator_atom,
                    )
                  }
                  spec.finish_auto_reset(plan)
                } else if del_len == 0 && ins_len == 1 {
                  let item = inserted[0]
                  let ind = spec.register_indicator(rt, item)
                  spec.slot_indicators.insert(start, ind)
                  writer.insert_at(start, (item, ind))
                } else if start == 0 && del_len == origin_len {
                  let plan = spec.prepare_auto_reset(deleted)
                  spec.dispose_all_slots()
                  if ins_len == 0 {
                    ignore(writer.splice(0, del_len, inserted=[]))
                    spec.finish_auto_reset(plan, is_clear=true)
                  } else {
                    spec.prepare_bulk_capacity(ins_len)
                    let entries = spec.register_and_append_entries(rt, inserted)
                    ignore(writer.splice(0, del_len, inserted=entries))
                    spec.finish_auto_reset(plan)
                  }
                } else {
                  let plan = spec.prepare_auto_reset(deleted)
                  let new_inds = spec.apply_splice(rt, start, deleted, inserted)
                  let entries : Array[(T, @core.Atom[Bool])] = Array(
                    capacity=ins_len,
                  )
                  for i = 0; i < ins_len; i = i + 1 {
                    entries.push((inserted[i], new_inds[i]))
                  }
                  ignore(writer.splice(start, del_len, inserted=entries))
                  spec.finish_auto_reset(plan)
                }
              }
              @patch.ListPatch::SetAt(index~, old_value~, new_value~) => {
                let new_ind = spec.apply_set_at(rt, index, old_value, new_value)
                writer.set(index, (new_value, new_ind))
                spec.auto_reset_deleted_item(old_value)
              }
              @patch.ListPatch::Reorder(info) => {
                info.apply_to_array(spec.slot_indicators)
                writer.reorder_with_info(info)
              }
              @patch.ListPatch::Clear(deleted~) => {
                let plan = spec.prepare_auto_reset(deleted)
                spec.dispose_all_slots()
                writer.clear()
                spec.finish_auto_reset(plan, is_clear=true)
              }
              @patch.ListPatch::ReplaceAll(old_items~, new_items~) => {
                let plan = spec.prepare_auto_reset(old_items)
                spec.dispose_all_slots()
                spec.prepare_bulk_capacity(new_items.length())
                let entries = spec.register_and_append_entries(rt, new_items)
                writer.replace_data(entries)
                spec.finish_auto_reset(plan)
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
  let mut has_any_auto_reset = false
  for k = 0; k < spec_count; k = k + 1 {
    let (sel, auto_reset) = specs[k]
    if auto_reset {
      has_any_auto_reset = true
    }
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
      for k = 0; k < spec_count; k = k + 1 {
        states[k].prepare_bulk_capacity(len)
      }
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
                let plans : Array[AutoResetPlan[T]] = if has_any_auto_reset &&
                  del_len > 0 {
                  let arr : Array[AutoResetPlan[T]] = Array(capacity=spec_count)
                  for k = 0; k < spec_count; k = k + 1 {
                    arr.push(states[k].prepare_auto_reset(deleted))
                  }
                  arr
                } else {
                  []
                }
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
                if !plans.is_empty() {
                  for k = 0; k < spec_count; k = k + 1 {
                    states[k].finish_auto_reset(plans[k])
                  }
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
                if has_any_auto_reset {
                  for k = 0; k < spec_count; k = k + 1 {
                    states[k].auto_reset_deleted_item(old_value)
                  }
                }
              }
              @patch.ListPatch::Reorder(info) => {
                for k = 0; k < spec_count; k = k + 1 {
                  info.apply_to_array(states[k].slot_indicators)
                }
                writer.reorder_with_info(info)
              }
              @patch.ListPatch::Clear(deleted~) => {
                let plans : Array[AutoResetPlan[T]] = if has_any_auto_reset {
                  let arr : Array[AutoResetPlan[T]] = Array(capacity=spec_count)
                  for k = 0; k < spec_count; k = k + 1 {
                    arr.push(states[k].prepare_auto_reset(deleted))
                  }
                  arr
                } else {
                  []
                }
                for k = 0; k < spec_count; k = k + 1 {
                  states[k].dispose_all_slots()
                }
                writer.clear()
                if !plans.is_empty() {
                  for k = 0; k < spec_count; k = k + 1 {
                    states[k].finish_auto_reset(plans[k], is_clear=true)
                  }
                }
              }
              @patch.ListPatch::ReplaceAll(old_items~, new_items~) => {
                let plans : Array[AutoResetPlan[T]] = if has_any_auto_reset {
                  let arr : Array[AutoResetPlan[T]] = Array(capacity=spec_count)
                  for k = 0; k < spec_count; k = k + 1 {
                    arr.push(states[k].prepare_auto_reset(old_items))
                  }
                  arr
                } else {
                  []
                }
                let len = new_items.length()
                for k = 0; k < spec_count; k = k + 1 {
                  states[k].dispose_all_slots()
                  states[k].prepare_bulk_capacity(len)
                }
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
                if !plans.is_empty() {
                  for k = 0; k < spec_count; k = k + 1 {
                    states[k].finish_auto_reset(plans[k])
                  }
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
