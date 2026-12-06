///|
priv struct CandSlot[T] {
  item : T
  mut matched : Bool
  mut alive : Bool
  mut dirty : Bool
  mut effect : @core.EffectHandle?
}

///|
priv enum FindPatch[T] {
  List(@patch.ListPatch[T])
  CandDirty
}

///|
fn[T] dispose_cand_slot(slot : CandSlot[T]) -> Unit {
  slot.alive = false
  slot.dirty = false
  match slot.effect {
    Some(eh) => {
      slot.effect = None
      eh.dispose()
    }
    None => ()
  }
}

///|
/// Shared glitch-free incremental prefix-search engine backing `find_index`,
/// `find`, `find_with_eq`, `some`, and `every`.
///
/// Maintains:
/// - `mirror`: exact element snapshot replayed across batched `ListPatch`es.
/// - `slots`: prefix candidate slots `0 ..= found` (or `0 ..< mirror.length()`
///   when `found == -1`), each attaching a reactive `autorun` directly to
///   `PatchableComputed`'s `eval_scope` (strictly shallower than `driver_inner`),
///   so all dirty candidates coalesce before `apply_patch` runs once and
///   short-circuits in ascending source-index order.
/// - Atomically writes the single output `@core.Atom[R]` at the end of each
///   reconciliation wave, eliminating cross-phase glitches and redundant
///   notifications.
fn[T, R] find_engine(
  source : @list.RxList[T],
  predicate : (T) -> Bool,
  project : (Int32, T?) -> R,
  eq : (R, R) -> Bool,
  same_item_short_circuit : Bool,
  scheduler? : &@core.Scheduler,
) -> @core.Atom[R] {
  let rt = source.runtime()
  let op_scope = rt.create_scope()
  op_scope.with_scope(fn() {
    let initial_val = project(-1, None)
    let out = @core.Atom::new_with_eq(rt, initial_val, eq)
    let cand_ch : @patch.PatchChannel[FindPatch[T]] = @patch.PatchChannel::new(
      rt,
    )
    let mirror : Array[T] = []
    let slots : Array[CandSlot[T]?] = []
    let found : Ref[Int32] = Ref(-1)
    let dispose_all_slots = fn() -> Unit {
      if !slots.is_empty() {
        let snap = slots.copy()
        slots.clear()
        for i = 0; i < snap.length(); i = i + 1 {
          match snap[i] {
            Some(s) => dispose_cand_slot(s)
            None => ()
          }
        }
      }
      mirror.clear()
      found.val = -1
    }
    let attach_watcher = fn(
      eval_scope : @core.OwnerScope,
      slot : CandSlot[T],
    ) -> Unit {
      match slot.effect {
        Some(old_eh) => {
          slot.effect = None
          old_eh.dispose()
        }
        None => ()
      }
      slot.dirty = false
      let is_first : Ref[Bool] = Ref(true)
      let eh = eval_scope.with_scope(fn() {
        @core.autorun(rt, fn() {
          if is_first.val {
            is_first.val = false
            slot.matched = predicate(slot.item)
          } else {
            if !out.is_alive() {
              rt.untrack(fn() { op_scope.dispose() })
              return
            }
            if !slot.alive {
              return
            }
            if !slot.dirty {
              slot.dirty = true
              rt.untrack(fn() { cand_ch.emit(FindPatch::CandDirty) })
            }
          }
        })
      })
      if slot.alive && out.is_alive() {
        slot.effect = Some(eh)
      } else {
        eh.dispose()
      }
    }
    let create_slot = fn(
      eval_scope : @core.OwnerScope,
      item : T,
    ) -> CandSlot[T] {
      let slot : CandSlot[T] = {
        item,
        matched: false,
        alive: true,
        dirty: false,
        effect: None,
      }
      attach_watcher(eval_scope, slot)
      slot
    }
    let truncate_slots = fn(keep_len : Int32) -> Unit {
      while slots.length() > keep_len {
        match slots.pop() {
          Some(Some(s)) => dispose_cand_slot(s)
          _ => ()
        }
      }
    }
    ignore(
      @patch.PatchableComputed::new(
        rt,
        scheduler?,
        compute=fn(ctx) {
          dispose_all_slots()
          if !out.is_alive() {
            op_scope.dispose()
            return initial_val
          }
          ctx.track_channel(source.patch_channel(), fn(p) { FindPatch::List(p) })
          ctx.track_channel_same(cand_ch)
          ctx.on_cleanup(dispose_all_slots)
          let items = source.peek_array()
          for i = 0; i < items.length(); i = i + 1 {
            mirror.push(items[i])
          }
          let eval_scope = ctx.scope()
          let mut new_found : Int32 = -1
          for k = 0; k < mirror.length(); k = k + 1 {
            let slot = create_slot(eval_scope, mirror[k])
            slots.push(Some(slot))
            if !out.is_alive() {
              op_scope.dispose()
              return initial_val
            }
            if slot.matched {
              new_found = k
              break
            }
          }
          found.val = new_found
          let matched_item : T? = if new_found >= 0 {
            Some(mirror[new_found])
          } else {
            None
          }
          let next = project(new_found, matched_item)
          out.set(next)
          next
        },
        apply_patch=fn(ctx, _current, patches) {
          if !out.is_alive() {
            op_scope.dispose()
            return @patch.PatchOutcome::Unchanged
          }
          if patches.is_empty() {
            return @patch.PatchOutcome::Unchanged
          }
          let old_found = found.val
          let old_matched_slot : CandSlot[T]? = if old_found >= 0 &&
            old_found < slots.length() {
            slots[old_found]
          } else {
            None
          }
          let mut prefix_touched = false
          // Step 1: Replay all structural ListPatches onto `mirror` and `slots`
          // without invoking `predicate`.
          for p_idx = 0; p_idx < patches.length(); p_idx = p_idx + 1 {
            match patches[p_idx] {
              FindPatch::CandDirty => prefix_touched = true
              FindPatch::List(list_patch) =>
                match list_patch {
                  @patch.ListPatch::Splice(
                    start~,
                    delete_count=_,
                    deleted~,
                    inserted~,
                  ) => {
                    let actual_del = deleted.length()
                    let ins_len = inserted.length()
                    if actual_del == 0 && ins_len == 0 {
                      continue
                    }
                    splice_array(mirror, start, actual_del, inserted)
                    if start < slots.length() {
                      prefix_touched = true
                      let remaining = slots.length() - start
                      let del_in_slots = if actual_del < remaining {
                        actual_del
                      } else {
                        remaining
                      }
                      for i = 0; i < del_in_slots; i = i + 1 {
                        match slots[start + i] {
                          Some(s) => dispose_cand_slot(s)
                          None => ()
                        }
                      }
                      let nones : Array[CandSlot[T]?] = Array(capacity=ins_len)
                      for _i = 0; _i < ins_len; _i = _i + 1 {
                        nones.push(None)
                      }
                      splice_array(slots, start, del_in_slots, nones)
                    }
                  }
                  @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
                    mirror[index] = new_value
                    if index < slots.length() {
                      prefix_touched = true
                      match slots[index] {
                        Some(s) => dispose_cand_slot(s)
                        None => ()
                      }
                      slots[index] = None
                    }
                  }
                  @patch.ListPatch::Reorder(info) => {
                    if info.moved_count == 0 {
                      continue
                    }
                    let moves = info.moves
                    let moved_items : Array[T] = Array(capacity=moves.length())
                    for i = 0; i < moves.length(); i = i + 1 {
                      let (old_idx, _) = moves[i]
                      moved_items.push(mirror[old_idx])
                    }
                    for i = 0; i < moves.length(); i = i + 1 {
                      let (_, new_idx) = moves[i]
                      mirror[new_idx] = moved_items[i]
                    }
                    let affects_slots = match info.affected_range {
                      Some((min_idx, _)) => min_idx < slots.length()
                      None => false
                    }
                    if affects_slots {
                      prefix_touched = true
                      let old_slots_len = slots.length()
                      let moved_slots : Array[CandSlot[T]?] = Array(
                        capacity=moves.length(),
                      )
                      let mut max_dest_with_some : Int32 = -1
                      for i = 0; i < moves.length(); i = i + 1 {
                        let (old_idx, new_idx) = moves[i]
                        if old_idx < old_slots_len {
                          let s = slots[old_idx]
                          moved_slots.push(s)
                          if s is Some(_) && new_idx > max_dest_with_some {
                            max_dest_with_some = new_idx
                          }
                        } else {
                          moved_slots.push(None)
                        }
                      }
                      while slots.length() <= max_dest_with_some {
                        slots.push(None)
                      }
                      for i = 0; i < moves.length(); i = i + 1 {
                        let (_, new_idx) = moves[i]
                        if new_idx < slots.length() {
                          slots[new_idx] = moved_slots[i]
                        }
                      }
                    }
                  }
                  @patch.ListPatch::Clear(deleted=_) => {
                    prefix_touched = true
                    for i = 0; i < slots.length(); i = i + 1 {
                      match slots[i] {
                        Some(s) => dispose_cand_slot(s)
                        None => ()
                      }
                    }
                    slots.clear()
                    mirror.clear()
                  }
                  @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
                    prefix_touched = true
                    for i = 0; i < slots.length(); i = i + 1 {
                      match slots[i] {
                        Some(s) => dispose_cand_slot(s)
                        None => ()
                      }
                    }
                    slots.clear()
                    mirror.clear()
                    for i = 0; i < new_items.length(); i = i + 1 {
                      mirror.push(new_items[i])
                    }
                  }
                }
            }
          }
          // O(1) fast path when every mutation occurred strictly past the
          // current match.
          if !prefix_touched && old_found >= 0 {
            return @patch.PatchOutcome::Unchanged
          }
          // Step 2: Reconcile prefix candidates in ascending source-index order,
          // evaluating only dirty or unevaluated slots and short-circuiting on
          // the first match.
          let eval_scope = ctx.scope()
          let n = mirror.length()
          let start_k : Int32 = if !prefix_touched { slots.length() } else { 0 }
          let mut new_found : Int32 = -1
          let mut new_matched_slot : CandSlot[T]? = None
          for k = start_k; k < n; k = k + 1 {
            if !out.is_alive() {
              op_scope.dispose()
              return @patch.PatchOutcome::Unchanged
            }
            if k < slots.length() {
              match slots[k] {
                Some(slot) => {
                  if slot.dirty {
                    attach_watcher(eval_scope, slot)
                    if !out.is_alive() {
                      op_scope.dispose()
                      return @patch.PatchOutcome::Unchanged
                    }
                  }
                  if slot.matched {
                    new_found = k
                    new_matched_slot = Some(slot)
                    break
                  }
                }
                None => {
                  let slot = create_slot(eval_scope, mirror[k])
                  slots[k] = Some(slot)
                  if !out.is_alive() {
                    op_scope.dispose()
                    return @patch.PatchOutcome::Unchanged
                  }
                  if slot.matched {
                    new_found = k
                    new_matched_slot = Some(slot)
                    break
                  }
                }
              }
            } else {
              let slot = create_slot(eval_scope, mirror[k])
              slots.push(Some(slot))
              if !out.is_alive() {
                op_scope.dispose()
                return @patch.PatchOutcome::Unchanged
              }
              if slot.matched {
                new_found = k
                new_matched_slot = Some(slot)
                break
              }
            }
          }
          // Step 3: Immediately dispose any suffix candidate slots past new_found.
          let keep_len = if new_found >= 0 { new_found + 1 } else { n }
          truncate_slots(keep_len)
          found.val = new_found
          let matched_item : T? = if new_found >= 0 {
            Some(mirror[new_found])
          } else {
            None
          }
          let next = project(new_found, matched_item)
          let same_item_preserved = match (old_matched_slot, new_matched_slot) {
            (Some(a), Some(b)) => physical_equal(a, b)
            _ => false
          }
          if !(same_item_short_circuit && same_item_preserved) {
            out.set(next)
          }
          @patch.PatchOutcome::Applied(next)
        },
      ),
    )
    out
  })
}

///|
/// Incrementally finds the index of the first element in `source` satisfying
/// `predicate`, returning `-1` when no element matches.
///
/// - Does not require `T : Eq`.
/// - Maintains reactive listeners only on prefix candidates `0 ..= found`;
///   mutations after `found` invoke `predicate` 0 times, earlier matches
///   immediately dispose trailing listeners, and same-batch dirty candidates
///   short-circuit in ascending source-index order.
pub fn[T] find_index(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
  predicate : (T) -> Bool,
) -> @core.Atom[Int32] {
  find_engine(
    source,
    predicate,
    fn(idx, _) { idx },
    fn(a, b) { a == b },
    false,
    scheduler?,
  )
}

///|
/// Incrementally finds the first element in `source` satisfying `predicate`,
/// returning `None` when no element matches.
///
/// - Does not require `T : Eq`.
/// - Updates its single output `@core.Atom[T?]` atomically in one wave with
///   zero cross-phase glitches and skips redundant notifications when the same
///   matched element merely shifts index.
pub fn[T] find(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
  predicate : (T) -> Bool,
) -> @core.Atom[T?] {
  find_engine(
    source,
    predicate,
    fn(_, item) { item },
    fn(a, b) {
      match (a, b) {
        (None, None) => true
        _ => false
      }
    },
    true,
    scheduler?,
  )
}

///|
/// Incrementally finds the first element in `source` satisfying `predicate`,
/// using custom equality `eq` to additionally short-circuit notifications when
/// a newly matched element equals the previous match.
///
/// Does not require `T : Eq`.
pub fn[T] find_with_eq(
  source : @list.RxList[T],
  eq~ : (T, T) -> Bool,
  scheduler? : &@core.Scheduler,
  predicate : (T) -> Bool,
) -> @core.Atom[T?] {
  find_engine(
    source,
    predicate,
    fn(_, item) { item },
    fn(a, b) {
      match (a, b) {
        (None, None) => true
        (Some(x), Some(y)) => eq(x, y)
        _ => false
      }
    },
    true,
    scheduler?,
  )
}

///|
/// Incrementally computes whether at least one element in `source` satisfies
/// `predicate`, returning `false` for an empty list.
///
/// Does not require `T : Eq`.
pub fn[T] some(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
  predicate : (T) -> Bool,
) -> @core.Atom[Bool] {
  find_engine(
    source,
    predicate,
    fn(idx, _) { idx != -1 },
    fn(a, b) { a == b },
    false,
    scheduler?,
  )
}

///|
/// Incrementally computes whether every element in `source` satisfies
/// `predicate`, returning `true` for an empty list.
///
/// Does not require `T : Eq`.
pub fn[T] every(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
  predicate : (T) -> Bool,
) -> @core.Atom[Bool] {
  find_engine(
    source,
    fn(item) { !predicate(item) },
    fn(idx, _) { idx == -1 },
    fn(a, b) { a == b },
    false,
    scheduler?,
  )
}
