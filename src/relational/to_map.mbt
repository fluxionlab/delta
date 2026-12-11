///|
/// Incrementally converts a list of `(K, V)` pairs into a read-only derived
/// `RxMap[K, V]` using a custom value equality predicate `eq`.
///
/// - Designed to compose seamlessly with non-`Eq` value types such as
///   `@core.Atom[Bool]` (from `create_selection`) or `@core.Atom[Int32]`
///   (from `map_with_index`).
/// - Aborts with `"to_map: duplicate key"` whenever two live pairs share the
///   same key.
/// - Same-key `SetAt` or `Splice` replacement emits a single in-place
///   `MapPatch::Update` (preserving key order); `Reorder` emits zero
///   `MapPatch`.
pub fn[K : Hash + Eq, V] to_map_with_eq(
  source : @list.RxList[(K, V)],
  eq~ : (V, V) -> Bool,
  scheduler? : &@core.Scheduler,
) -> @map.RxMap[K, V] {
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
      let entries : Array[(K, V)] = Array(capacity=len)
      for i = 0; i < len; i = i + 1 {
        let (k, v) = items[i]
        if seen.contains(k) {
          abort("to_map: duplicate key")
        }
        seen.set(k, ())
        slot_keys.push(k)
        entries.push((k, v))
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
              let (k, _) = inserted[i]
              if ins_seen.contains(k) {
                abort("to_map: duplicate key")
              }
              if !del_set.contains(k) && writer.peek_has(k) {
                abort("to_map: duplicate key")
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
              let (k, v) = inserted[i]
              writer.set(k, v)
            }
            splice_array(slot_keys, start, actual_del, ins_keys)
          }
          @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
            let old_key = slot_keys[index]
            let (new_key, new_val) = new_value
            if new_key == old_key {
              writer.set(new_key, new_val)
            } else {
              if writer.peek_has(new_key) {
                abort("to_map: duplicate key")
              }
              slot_keys[index] = new_key
              writer.delete(old_key)
              writer.set(new_key, new_val)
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
            let entries : Array[(K, V)] = Array(capacity=new_len)
            for i = 0; i < new_len; i = i + 1 {
              let (k, v) = new_items[i]
              if seen.contains(k) {
                abort("to_map: duplicate key")
              }
              seen.set(k, ())
              new_keys.push(k)
              entries.push((k, v))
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
/// Incrementally converts a list of `(K, V)` pairs into a read-only derived
/// `RxMap[K, V]` using default `V : Eq` equality.
pub fn[K : Hash + Eq, V : Eq] to_map(
  source : @list.RxList[(K, V)],
  scheduler? : &@core.Scheduler,
) -> @map.RxMap[K, V] {
  to_map_with_eq(source, eq=fn(a, b) { a == b }, scheduler?)
}
