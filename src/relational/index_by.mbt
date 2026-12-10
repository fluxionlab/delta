///|
/// Incrementally indexes elements of `source` into a read-only derived
/// `RxMap[K, T]` using a custom value equality predicate `eq`.
///
/// - Caches per-slot keys so deletions, `SetAt` old-value lookups, and
///   `Reorder` invoke `get_key` strictly `0` times.
/// - Aborts with `"index_by: duplicate key"` whenever two live elements map
///   to the same key.
/// - Emits a single in-place `MapPatch::Update` when `SetAt` or a `Splice`
///   replaces a value under the same key (avoiding redundant `Delete` + `Add`
///   and preserving key order).
/// - `Reorder` permutes only the cached slot keys and emits zero `MapPatch`.
pub fn[T, K : Hash + Eq] index_by_with_eq(
  source : @list.RxList[T],
  eq~ : (T, T) -> Bool,
  scheduler? : &@core.Scheduler,
  get_key : (T) -> K,
) -> @map.RxMap[K, T] {
  let rt = source.runtime()
  let slot_keys : Array[K] = []
  @map.RxMap::derived_with_eq(
    rt,
    eq~,
    scheduler?,
    compute=fn(ctx, _writer) {
      clear_and_release(slot_keys)
      ctx.track_channel_same(source.patch_channel())
      ctx.on_cleanup(fn() { clear_and_release(slot_keys) })
      let items = source.peek_array()
      let len = items.length()
      let seen : Map[K, Unit] = Map([])
      let entries : Array[(K, T)] = Array(capacity=len)
      for i = 0; i < len; i = i + 1 {
        let item = items[i]
        let k = get_key(item)
        if seen.contains(k) {
          abort("index_by: duplicate key")
        }
        seen.set(k, ())
        slot_keys.push(k)
        entries.push((k, item))
      }
      entries
    },
    apply_patch=fn(_ctx, writer, patches) {
      for p_idx = 0; p_idx < patches.length(); p_idx = p_idx + 1 {
        if !writer.is_alive() {
          return @patch.PatchApplyResult::Applied
        }
        match patches[p_idx] {
          @patch.ListPatch::Splice(start~, delete_count=_, deleted~, inserted~) => {
            let actual_del = deleted.length()
            let ins_len = inserted.length()
            let del_set : Map[K, Unit] = Map([])
            let del_keys : Array[K] = Array(capacity=actual_del)
            for i = start; i < start + actual_del; i = i + 1 {
              let k = slot_keys[i]
              del_set.set(k, ())
              del_keys.push(k)
            }
            let ins_seen : Map[K, Unit] = Map([])
            let ins_keys : Array[K] = Array(capacity=ins_len)
            for i = 0; i < ins_len; i = i + 1 {
              let k = get_key(inserted[i])
              if ins_seen.contains(k) {
                abort("index_by: duplicate key")
              }
              if !del_set.contains(k) && writer.peek_has(k) {
                abort("index_by: duplicate key")
              }
              ins_seen.set(k, ())
              ins_keys.push(k)
            }
            for i = 0; i < del_keys.length(); i = i + 1 {
              let k = del_keys[i]
              if !ins_seen.contains(k) {
                writer.delete(k)
              }
            }
            for i = 0; i < ins_len; i = i + 1 {
              writer.set(ins_keys[i], inserted[i])
            }
            splice_array(slot_keys, start, actual_del, ins_keys)
          }
          @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
            let old_key = slot_keys[index]
            let new_key = get_key(new_value)
            if new_key == old_key {
              writer.set(new_key, new_value)
            } else {
              if writer.peek_has(new_key) {
                abort("index_by: duplicate key")
              }
              slot_keys[index] = new_key
              writer.delete(old_key)
              writer.set(new_key, new_value)
            }
          }
          @patch.ListPatch::Reorder(info) => info.apply_to_array(slot_keys)
          @patch.ListPatch::Clear(deleted=_) => {
            clear_and_release(slot_keys)
            writer.clear()
          }
          @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
            let new_len = new_items.length()
            let seen : Map[K, Unit] = Map([])
            let new_keys : Array[K] = Array(capacity=new_len)
            let entries : Array[(K, T)] = Array(capacity=new_len)
            for i = 0; i < new_len; i = i + 1 {
              let item = new_items[i]
              let k = get_key(item)
              if seen.contains(k) {
                abort("index_by: duplicate key")
              }
              seen.set(k, ())
              new_keys.push(k)
              entries.push((k, item))
            }
            slot_keys.clear()
            for i = 0; i < new_keys.length(); i = i + 1 {
              slot_keys.push(new_keys[i])
            }
            release_stale_tail(slot_keys)
            writer.replace(entries)
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
/// Incrementally indexes elements of `source` into a read-only derived
/// `RxMap[K, T]` using default `T : Eq` equality.
pub fn[T : Eq, K : Hash + Eq] index_by(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
  get_key : (T) -> K,
) -> @map.RxMap[K, T] {
  index_by_with_eq(source, eq=fn(a, b) { a == b }, scheduler?, get_key)
}
