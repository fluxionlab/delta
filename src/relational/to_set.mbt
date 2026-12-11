///|
/// Incrementally converts `source` into a read-only derived `RxSet[T]` using
/// multiset reference counts so duplicate elements are handled accurately.
///
/// - Deleting one copy of a duplicated element decrements its count without
///   prematurely removing it from the `RxSet`.
/// - Emits `SetPatch::Add` / `SetPatch::Delete` strictly on `0 <-> 1` count
///   crossings; net-zero `Splice` replacements and `Reorder` emit zero
///   `SetPatch`.
pub fn[T : Hash + Eq] to_set(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
) -> @set.RxSet[T] {
  let rt = source.runtime()
  let counts : Ref[Map[T, Int32]] = Ref(Map([]))
  @set.RxSet::derived(
    rt,
    scheduler?,
    compute=fn(ctx, _writer) {
      counts.val = Map([])
      ctx.track_channel_same(source.patch_channel())
      ctx.on_cleanup(fn() { counts.val = Map([]) })
      let items = source.peek_array()
      let len = items.length()
      let distinct : Array[T] = []
      for i = 0; i < len; i = i + 1 {
        let x = items[i]
        match counts.val.get(x) {
          Some(c) => counts.val.set(x, c + 1)
          None => {
            counts.val.set(x, 1)
            distinct.push(x)
          }
        }
      }
      distinct
    },
    apply_patch=fn(_ctx, writer, patches) {
      for p_idx = 0; p_idx < patches.length(); p_idx = p_idx + 1 {
        if !writer.is_alive() {
          return @patch.PatchApplyResult::Applied
        }
        match patches[p_idx] {
          @patch.ListPatch::Splice(start=_, delete_count=_, deleted~, inserted~) => {
            let deltas : Map[T, Int32] = Map([])
            let touched : Array[T] = []
            for i = 0; i < deleted.length(); i = i + 1 {
              let x = deleted[i]
              match deltas.get(x) {
                Some(d) => deltas.set(x, d - 1)
                None => {
                  deltas.set(x, -1)
                  touched.push(x)
                }
              }
            }
            for i = 0; i < inserted.length(); i = i + 1 {
              let x = inserted[i]
              match deltas.get(x) {
                Some(d) => deltas.set(x, d + 1)
                None => {
                  deltas.set(x, 1)
                  touched.push(x)
                }
              }
            }
            for i = 0; i < touched.length(); i = i + 1 {
              let x = touched[i]
              let delta = deltas.get(x).unwrap_or(0)
              if delta == 0 {
                continue
              }
              let old_c = counts.val.get(x).unwrap_or(0)
              let new_c = old_c + delta
              if new_c <= 0 {
                counts.val.remove(x)
                if old_c > 0 {
                  writer.delete(x)
                }
              } else {
                counts.val.set(x, new_c)
                if old_c == 0 {
                  writer.add(x)
                }
              }
            }
          }
          @patch.ListPatch::SetAt(index=_, old_value~, new_value~) =>
            if old_value != new_value {
              let old_c = counts.val.get(old_value).unwrap_or(0)
              if old_c <= 1 {
                counts.val.remove(old_value)
                if old_c > 0 {
                  writer.delete(old_value)
                }
              } else {
                counts.val.set(old_value, old_c - 1)
              }
              let new_c = counts.val.get(new_value).unwrap_or(0)
              counts.val.set(new_value, new_c + 1)
              if new_c == 0 {
                writer.add(new_value)
              }
            }
          @patch.ListPatch::Reorder(_) => ()
          @patch.ListPatch::Clear(deleted=_) => {
            counts.val = Map([])
            writer.clear()
          }
          @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
            counts.val = Map([])
            let distinct : Array[T] = []
            for i = 0; i < new_items.length(); i = i + 1 {
              let x = new_items[i]
              match counts.val.get(x) {
                Some(c) => counts.val.set(x, c + 1)
                None => {
                  counts.val.set(x, 1)
                  distinct.push(x)
                }
              }
            }
            writer.replace(distinct)
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}
