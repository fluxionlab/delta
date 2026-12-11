///|
priv struct GroupSlot[T, K] {
  item : T
  mut src_idx : Int32
  mut key : K?
  mut bucket_pos : Int32
  mut alive : Bool
  mut effect : @core.EffectHandle?
  mut item_scope : @core.OwnerScope?
}

///|
priv struct GroupBucket[T, K] {
  scope : @core.OwnerScope
  list : @list.RxList[T]
  slots : Array[GroupSlot[T, K]]
}

///|
fn[T, K] dispose_group_slot(
  slot : GroupSlot[T, K],
  custom_scope_count : Ref[Int32],
) -> Unit {
  slot.alive = false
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
      custom_scope_count.val = custom_scope_count.val - 1
      sc.dispose()
    }
    None => ()
  }
}

///|
/// Finds the insertion position in `bucket_slots` (strictly sorted by
/// `src_idx` ascending) for a slot with source index `target_src_idx`.
/// Uses O(1) fast paths for empty, append, and prepend; otherwise O(log |B|).
fn[T, K] find_bucket_insert_pos(
  bucket_slots : Array[GroupSlot[T, K]],
  target_src_idx : Int32,
) -> Int32 {
  let len = bucket_slots.length()
  if len == 0 {
    return 0
  }
  if target_src_idx > bucket_slots[len - 1].src_idx {
    return len
  }
  if target_src_idx < bucket_slots[0].src_idx {
    return 0
  }
  let mut lo : Int32 = 0
  let mut hi : Int32 = len
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if bucket_slots[mid].src_idx < target_src_idx {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
fn[T, K] reindex_bucket_slots(
  bucket_slots : Array[GroupSlot[T, K]],
  from_pos : Int32,
) -> Unit {
  for i = from_pos; i < bucket_slots.length(); i = i + 1 {
    bucket_slots[i].bucket_pos = i
  }
}

///|
/// Incrementally groups elements of `source` into a read-only derived
/// `RxMap[K, RxList[T]]`.
///
/// - Supports both pure key functions and dynamic key functions reading
///   reactive `Atom`/`Computed` signals; each source element owns an
///   independent child `OwnerScope` that migrates only that element when its
///   computed key changes.
/// - Each non-empty bucket owns an independent child `OwnerScope` and
///   `RxList[T]` whose elements strictly preserve source list order (without
///   requiring `T : Eq`, safely handling duplicates).
/// - Empty buckets are automatically removed from the outer `RxMap` and their
///   child `OwnerScope` is immediately disposed.
/// - Incrementally handles all 5 `ListPatch` variants: `Splice`, `SetAt`,
///   `Reorder` (0 calls to `get_key`, induced reorder forwarded to affected
///   buckets, 0 outer `MapPatch`), `Clear`, and `ReplaceAll`.
pub fn[T, K : Hash + Eq] group_by(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
  get_key : (T) -> K,
) -> @map.RxMap[K, @list.RxList[T]] {
  group_by_with_slots(source, scheduler, get_key, [])
}

///|
/// `group_by` over a caller-supplied (empty) `all_slots` buffer, so white-box
/// tests can observe what the operator keeps in it.
fn[T, K : Hash + Eq] group_by_with_slots(
  source : @list.RxList[T],
  scheduler : &@core.Scheduler?,
  get_key : (T) -> K,
  all_slots : Array[GroupSlot[T, K]],
) -> @map.RxMap[K, @list.RxList[T]] {
  let rt = source.runtime()
  let buckets : Ref[Map[K, GroupBucket[T, K]]] = Ref(Map([]))
  let in_initial_compute : Ref[Bool] = Ref(false)
  let items_scope : Ref[@core.OwnerScope?] = Ref(None)
  let custom_scope_count : Ref[Int32] = Ref(0)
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
    if all_slots.is_empty() {
      match items_scope.val {
        Some(isc) => {
          items_scope.val = None
          isc.dispose()
        }
        None => ()
      }
      return
    }
    if custom_scope_count.val == 0 {
      for i = 0; i < all_slots.length(); i = i + 1 {
        let slot = all_slots[i]
        slot.alive = false
        slot.effect = None
      }
      clear_and_release(all_slots)
      match items_scope.val {
        Some(isc) => {
          items_scope.val = None
          isc.dispose()
        }
        None => ()
      }
      return
    }
    match items_scope.val {
      Some(isc) => {
        items_scope.val = None
        isc.dispose()
      }
      None => ()
    }
    let snapshot = all_slots.copy()
    clear_and_release(all_slots)
    for i = 0; i < snapshot.length(); i = i + 1 {
      dispose_group_slot(snapshot[i], custom_scope_count)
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
  let dispose_all_buckets = fn() -> Unit {
    if buckets.val.is_empty() {
      buckets.val = Map([])
      return
    }
    let scopes : Array[@core.OwnerScope] = []
    buckets.val.each(fn(_k, bucket) { scopes.push(bucket.scope) })
    buckets.val = Map([])
    for i = 0; i < scopes.length(); i = i + 1 {
      scopes[i].dispose()
    }
  }
  let create_bucket = fn(
    eval_scope : @core.OwnerScope,
    writer : @map.RxMapWriter[K, @list.RxList[T]],
    key : K,
    bucket_slots : Array[GroupSlot[T, K]],
    items : Array[T],
  ) -> Unit {
    let bucket_scope = eval_scope.with_scope(fn() { rt.create_scope() })
    let bucket_list = bucket_scope.with_scope(fn() {
      @list.RxList::new(rt, items)
    })
    for i = 0; i < bucket_slots.length(); i = i + 1 {
      bucket_slots[i].bucket_pos = i
    }
    buckets.val.set(key, {
      scope: bucket_scope,
      list: bucket_list,
      slots: bucket_slots,
    })
    writer.set(key, bucket_list)
  }
  let remove_from_bucket = fn(
    writer : @map.RxMapWriter[K, @list.RxList[T]],
    key : K,
    pos : Int32,
  ) -> Unit {
    match buckets.val.get(key) {
      Some(bucket) => {
        let last_idx = bucket.slots.length() - 1
        if pos == last_idx {
          ignore(pop_released(bucket.slots))
          if bucket.slots.is_empty() {
            buckets.val.remove(key)
            if buckets.val.is_empty() {
              buckets.val = Map([])
            }
            writer.delete(key)
            bucket.scope.dispose()
          } else {
            ignore(bucket.list.pop())
          }
        } else {
          ignore(bucket.slots.remove(pos))
          release_vacated(bucket.slots)
          if bucket.slots.is_empty() {
            buckets.val.remove(key)
            if buckets.val.is_empty() {
              buckets.val = Map([])
            }
            writer.delete(key)
            bucket.scope.dispose()
          } else {
            reindex_bucket_slots(bucket.slots, pos)
            ignore(bucket.list.splice(pos, 1))
          }
        }
      }
      None => ()
    }
  }
  let insert_into_bucket = fn(
    eval_scope : @core.OwnerScope,
    writer : @map.RxMapWriter[K, @list.RxList[T]],
    key : K,
    slot : GroupSlot[T, K],
  ) -> Unit {
    match buckets.val.get(key) {
      Some(bucket) => {
        let len = bucket.slots.length()
        let pos = find_bucket_insert_pos(bucket.slots, slot.src_idx)
        if pos == len {
          slot.bucket_pos = len
          bucket.slots.push(slot)
          bucket.list.push(slot.item)
        } else {
          bucket.slots.insert(pos, slot)
          reindex_bucket_slots(bucket.slots, pos)
          ignore(bucket.list.splice(pos, 0, inserted=[slot.item]))
        }
      }
      None => create_bucket(eval_scope, writer, key, [slot], [slot.item])
    }
  }
  let make_slot = fn(
    eval_scope : @core.OwnerScope,
    writer : @map.RxMapWriter[K, @list.RxList[T]],
    item : T,
    initial_src_idx : Int32,
  ) -> GroupSlot[T, K] {
    let ps = get_probe_scope(eval_scope)
    probe_deps.clear()
    rt.enter_scope(ps)
    rt.enter_dep_probe(probe_deps)
    let k = get_key(item)
    rt.exit_dep_probe()
    rt.exit_scope()
    let has_deps = !probe_deps.is_empty()
    let is_empty = rt.is_scope_empty(ps.id())
    if !has_deps && is_empty && ps.is_alive() {
      {
        item,
        src_idx: initial_src_idx,
        key: Some(k),
        bucket_pos: -1,
        alive: true,
        effect: None,
        item_scope: None,
      }
    } else if has_deps && is_empty && ps.is_alive() {
      let slot : GroupSlot[T, K] = {
        item,
        src_idx: initial_src_idx,
        key: Some(k),
        bucket_pos: -1,
        alive: true,
        effect: None,
        item_scope: None,
      }
      let isc = get_items_scope(eval_scope)
      rt.enter_scope(isc)
      let eff = rt.attach_probed_autorun_plain(scheduler?, probe_deps, fn() {
        if !slot.alive || !writer.is_alive() {
          return
        }
        let next_key = get_key(slot.item)
        if !slot.alive || !writer.is_alive() {
          return
        }
        match slot.key {
          Some(old_key) => {
            if next_key == old_key {
              return
            }
            if in_initial_compute.val {
              slot.key = Some(next_key)
              return
            }
            let old_pos = slot.bucket_pos
            slot.key = Some(next_key)
            rt.enter_untrack()
            rt.enter_batch()
            remove_from_bucket(writer, old_key, old_pos)
            if slot.alive && writer.is_alive() {
              insert_into_bucket(eval_scope, writer, next_key, slot)
            }
            rt.exit_batch()
            rt.exit_untrack()
          }
          None => ()
        }
      })
      rt.exit_scope()
      slot.effect = Some(eff)
      probe_deps.clear()
      slot
    } else {
      probe_scope.val = None
      let alive = ps.is_alive()
      let slot : GroupSlot[T, K] = {
        item,
        src_idx: initial_src_idx,
        key: Some(k),
        bucket_pos: -1,
        alive,
        effect: None,
        item_scope: Some(ps),
      }
      custom_scope_count.val = custom_scope_count.val + 1
      if has_deps && alive {
        rt.enter_scope(eval_scope)
        let item_scope = rt.create_scope()
        rt.exit_scope()
        slot.item_scope = Some(item_scope)
        rt.enter_scope(item_scope)
        let eff = rt.attach_probed_autorun_plain(
          scheduler?,
          initial_eval_scope=ps,
          probe_deps,
          fn() {
            if !slot.alive || !writer.is_alive() {
              return
            }
            let next_key = get_key(slot.item)
            if !slot.alive || !writer.is_alive() {
              return
            }
            match slot.key {
              Some(old_key) => {
                if next_key == old_key {
                  return
                }
                if in_initial_compute.val {
                  slot.key = Some(next_key)
                  return
                }
                let old_pos = slot.bucket_pos
                slot.key = Some(next_key)
                rt.enter_untrack()
                rt.enter_batch()
                remove_from_bucket(writer, old_key, old_pos)
                if slot.alive && writer.is_alive() {
                  insert_into_bucket(eval_scope, writer, next_key, slot)
                }
                rt.exit_batch()
                rt.exit_untrack()
              }
              None => ()
            }
          },
        )
        rt.exit_scope()
        slot.effect = Some(eff)
      }
      probe_deps.clear()
      slot
    }
  }
  @map.RxMap::derived_with_eq(
    rt,
    eq=fn(a, b) { physical_equal(a, b) },
    scheduler?,
    compute=fn(ctx, writer) {
      dispose_all_slots()
      dispose_all_buckets()
      ctx.track_channel_same(source.patch_channel())
      ctx.on_cleanup(fn() {
        dispose_all_slots()
        dispose_all_buckets()
      })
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
          dispose_group_slot(slot, custom_scope_count)
          break
        }
        all_slots.push(slot)
      }
      if !writer.is_alive() {
        dispose_all_slots()
        return []
      }
      let grouped_slots : Map[K, (Array[GroupSlot[T, K]], Array[T])] = Map([])
      let key_order : Array[K] = []
      for i = 0; i < all_slots.length(); i = i + 1 {
        let slot = all_slots[i]
        match slot.key {
          Some(k) =>
            match grouped_slots.get(k) {
              Some((gslots, gitems)) => {
                gslots.push(slot)
                gitems.push(slot.item)
              }
              None => {
                grouped_slots.set(k, ([slot], [slot.item]))
                key_order.push(k)
              }
            }
          None => ()
        }
      }
      let entries : Array[(K, @list.RxList[T])] = Array(
        capacity=key_order.length(),
      )
      for i = 0; i < key_order.length(); i = i + 1 {
        let k = key_order[i]
        match grouped_slots.get(k) {
          Some((gslots, gitems)) => {
            let bucket_scope = eval_scope.with_scope(fn() { rt.create_scope() })
            let bucket_list = bucket_scope.with_scope(fn() {
              @list.RxList::new(rt, gitems)
            })
            for j = 0; j < gslots.length(); j = j + 1 {
              gslots[j].bucket_pos = j
            }
            buckets.val.set(k, {
              scope: bucket_scope,
              list: bucket_list,
              slots: gslots,
            })
            entries.push((k, bucket_list))
          }
          None => ()
        }
      }
      entries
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
            let del_end = start + actual_del
            let del_by_key : Map[K, (Int32, Int32)] = Map([])
            let del_keys : Array[K] = []
            let deleted_slots : Array[GroupSlot[T, K]] = Array(
              capacity=actual_del,
            )
            for i = start; i < del_end; i = i + 1 {
              let slot = all_slots[i]
              deleted_slots.push(slot)
              match slot.key {
                Some(k) =>
                  match del_by_key.get(k) {
                    Some((first_pos, cnt)) =>
                      del_by_key.set(k, (first_pos, cnt + 1))
                    None => {
                      del_by_key.set(k, (slot.bucket_pos, 1))
                      del_keys.push(k)
                    }
                  }
                None => ()
              }
            }
            for i = 0; i < deleted_slots.length(); i = i + 1 {
              dispose_group_slot(deleted_slots[i], custom_scope_count)
            }
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            let ins_len = inserted.length()
            let new_slots : Array[GroupSlot[T, K]] = Array(capacity=ins_len)
            for i = 0; i < ins_len; i = i + 1 {
              if !writer.is_alive() {
                break
              }
              let slot = make_slot(eval_scope, writer, inserted[i], start + i)
              new_slots.push(slot)
            }
            if !writer.is_alive() {
              for i = 0; i < new_slots.length(); i = i + 1 {
                dispose_group_slot(new_slots[i], custom_scope_count)
              }
              return @patch.PatchApplyResult::Applied
            }
            splice_array(all_slots, start, actual_del, new_slots)
            if ins_len != actual_del {
              for i = start + ins_len; i < all_slots.length(); i = i + 1 {
                all_slots[i].src_idx = i
              }
            }
            let ins_by_key : Map[K, (Array[GroupSlot[T, K]], Array[T])] = Map([])
            let ins_keys : Array[K] = []
            for i = 0; i < new_slots.length(); i = i + 1 {
              let slot = new_slots[i]
              match slot.key {
                Some(k) =>
                  match ins_by_key.get(k) {
                    Some((gslots, gitems)) => {
                      gslots.push(slot)
                      gitems.push(slot.item)
                    }
                    None => {
                      ins_by_key.set(k, ([slot], [slot.item]))
                      ins_keys.push(k)
                    }
                  }
                None => ()
              }
            }
            for i = 0; i < del_keys.length(); i = i + 1 {
              let k = del_keys[i]
              match (del_by_key.get(k), buckets.val.get(k)) {
                (Some((first_pos, del_cnt)), Some(bucket)) =>
                  match ins_by_key.get(k) {
                    Some((gslots, gitems)) => {
                      ins_by_key.remove(k)
                      splice_array(bucket.slots, first_pos, del_cnt, gslots)
                      reindex_bucket_slots(bucket.slots, first_pos)
                      ignore(
                        bucket.list.splice(first_pos, del_cnt, inserted=gitems),
                      )
                    }
                    None => {
                      splice_array(bucket.slots, first_pos, del_cnt, [])
                      if bucket.slots.is_empty() {
                        buckets.val.remove(k)
                        if buckets.val.is_empty() {
                          buckets.val = Map([])
                        }
                        writer.delete(k)
                        bucket.scope.dispose()
                      } else {
                        reindex_bucket_slots(bucket.slots, first_pos)
                        ignore(bucket.list.splice(first_pos, del_cnt))
                      }
                    }
                  }
                _ => ()
              }
            }
            for i = 0; i < ins_keys.length(); i = i + 1 {
              let k = ins_keys[i]
              match ins_by_key.get(k) {
                Some((gslots, gitems)) =>
                  match buckets.val.get(k) {
                    Some(bucket) => {
                      let insert_pos = find_bucket_insert_pos(
                        bucket.slots,
                        start,
                      )
                      splice_array(bucket.slots, insert_pos, 0, gslots)
                      reindex_bucket_slots(bucket.slots, insert_pos)
                      ignore(bucket.list.splice(insert_pos, 0, inserted=gitems))
                    }
                    None => create_bucket(eval_scope, writer, k, gslots, gitems)
                  }
                None => ()
              }
            }
          }
          @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
            let old_slot = all_slots[index]
            let old_key_opt = old_slot.key
            let old_bucket_pos = old_slot.bucket_pos
            dispose_group_slot(old_slot, custom_scope_count)
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            let new_slot = make_slot(eval_scope, writer, new_value, index)
            if !writer.is_alive() {
              dispose_group_slot(new_slot, custom_scope_count)
              return @patch.PatchApplyResult::Applied
            }
            all_slots[index] = new_slot
            match (old_key_opt, new_slot.key) {
              (Some(old_key), Some(new_key)) =>
                if new_key == old_key {
                  match buckets.val.get(old_key) {
                    Some(bucket) => {
                      new_slot.bucket_pos = old_bucket_pos
                      bucket.slots[old_bucket_pos] = new_slot
                      bucket.list.set(old_bucket_pos, new_value)
                    }
                    None =>
                      create_bucket(eval_scope, writer, new_key, [new_slot], [
                        new_value,
                      ])
                  }
                } else {
                  remove_from_bucket(writer, old_key, old_bucket_pos)
                  if !writer.is_alive() {
                    return @patch.PatchApplyResult::Applied
                  }
                  insert_into_bucket(eval_scope, writer, new_key, new_slot)
                }
              (None, Some(new_key)) =>
                insert_into_bucket(eval_scope, writer, new_key, new_slot)
              (Some(old_key), None) =>
                remove_from_bucket(writer, old_key, old_bucket_pos)
              (None, None) => ()
            }
          }
          @patch.ListPatch::Reorder(info) => {
            let affected_keys_set : Map[K, Unit] = Map([])
            let affected_keys : Array[K] = []
            info.for_each_move(fn(old_idx, new_idx) {
              if old_idx != new_idx {
                match all_slots[old_idx].key {
                  Some(k) =>
                    if !affected_keys_set.contains(k) {
                      affected_keys_set.set(k, ())
                      affected_keys.push(k)
                    }
                  None => ()
                }
              }
            })
            info.apply_to_array(all_slots)
            info.for_each_moved_dest(fn(new_idx) {
              all_slots[new_idx].src_idx = new_idx
            })
            for i = 0; i < affected_keys.length(); i = i + 1 {
              let k = affected_keys[i]
              match buckets.val.get(k) {
                Some(bucket) => {
                  let blen = bucket.slots.length()
                  if blen < 2 {
                    continue
                  }
                  let mut sorted = true
                  for j = 1; j < blen; j = j + 1 {
                    if bucket.slots[j - 1].src_idx > bucket.slots[j].src_idx {
                      sorted = false
                      break
                    }
                  }
                  if sorted {
                    continue
                  }
                  bucket.slots.sort_by(fn(a, b) { a.src_idx.compare(b.src_idx) })
                  let induced_moves : Array[(Int32, Int32)] = []
                  for new_pos = 0; new_pos < blen; new_pos = new_pos + 1 {
                    let old_pos = bucket.slots[new_pos].bucket_pos
                    if old_pos != new_pos {
                      induced_moves.push((old_pos, new_pos))
                    }
                    bucket.slots[new_pos].bucket_pos = new_pos
                  }
                  if !induced_moves.is_empty() {
                    bucket.list.reorder(induced_moves)
                  }
                }
                None => ()
              }
            }
          }
          @patch.ListPatch::Clear(deleted=_) => {
            dispose_all_slots()
            let old_scopes : Array[@core.OwnerScope] = []
            buckets.val.each(fn(_k, bucket) { old_scopes.push(bucket.scope) })
            buckets.val = Map([])
            if writer.is_alive() {
              writer.clear()
            }
            for i = 0; i < old_scopes.length(); i = i + 1 {
              old_scopes[i].dispose()
            }
          }
          @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
            dispose_all_slots()
            let old_scopes : Array[@core.OwnerScope] = []
            buckets.val.each(fn(_k, bucket) { old_scopes.push(bucket.scope) })
            buckets.val = Map([])
            if !writer.is_alive() {
              for i = 0; i < old_scopes.length(); i = i + 1 {
                old_scopes[i].dispose()
              }
              return @patch.PatchApplyResult::Applied
            }
            let new_len = new_items.length()
            in_initial_compute.val = true
            defer {
              in_initial_compute.val = false
            }
            for i = 0; i < new_len; i = i + 1 {
              if !writer.is_alive() {
                break
              }
              let slot = make_slot(eval_scope, writer, new_items[i], i)
              if !writer.is_alive() {
                dispose_group_slot(slot, custom_scope_count)
                break
              }
              all_slots.push(slot)
            }
            if !writer.is_alive() {
              dispose_all_slots()
              for i = 0; i < old_scopes.length(); i = i + 1 {
                old_scopes[i].dispose()
              }
              return @patch.PatchApplyResult::Applied
            }
            let grouped_slots : Map[K, (Array[GroupSlot[T, K]], Array[T])] = Map([],
            )
            let key_order : Array[K] = []
            for i = 0; i < all_slots.length(); i = i + 1 {
              let slot = all_slots[i]
              match slot.key {
                Some(k) =>
                  match grouped_slots.get(k) {
                    Some((gslots, gitems)) => {
                      gslots.push(slot)
                      gitems.push(slot.item)
                    }
                    None => {
                      grouped_slots.set(k, ([slot], [slot.item]))
                      key_order.push(k)
                    }
                  }
                None => ()
              }
            }
            let entries : Array[(K, @list.RxList[T])] = Array(
              capacity=key_order.length(),
            )
            for i = 0; i < key_order.length(); i = i + 1 {
              let k = key_order[i]
              match grouped_slots.get(k) {
                Some((gslots, gitems)) => {
                  let bucket_scope = eval_scope.with_scope(fn() {
                    rt.create_scope()
                  })
                  let bucket_list = bucket_scope.with_scope(fn() {
                    @list.RxList::new(rt, gitems)
                  })
                  for j = 0; j < gslots.length(); j = j + 1 {
                    gslots[j].bucket_pos = j
                  }
                  buckets.val.set(k, {
                    scope: bucket_scope,
                    list: bucket_list,
                    slots: gslots,
                  })
                  entries.push((k, bucket_list))
                }
                None => ()
              }
            }
            writer.replace(entries)
            for i = 0; i < old_scopes.length(); i = i + 1 {
              old_scopes[i].dispose()
            }
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}
