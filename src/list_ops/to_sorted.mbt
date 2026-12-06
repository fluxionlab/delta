///|
priv struct SortEntry[T] {
  mut src_idx : Int32
  mut sorted_idx : Int32
  value : T
}

///|
fn[T] compare_entries(
  a : SortEntry[T],
  b : SortEntry[T],
  compare : (T, T) -> Int32,
) -> Int32 {
  let c = compare(a.value, b.value)
  if c != 0 {
    c
  } else if a.src_idx < b.src_idx {
    -1
  } else if a.src_idx > b.src_idx {
    1
  } else {
    0
  }
}

///|
/// Deterministic bottom-up stable merge sort returning a newly sorted copy.
/// Compares `(left, right)` in original order so ties preserve relative order
/// identically across `native`, `js`, and `wasm-gc`.
fn[T] stable_merge_sort(items : Array[T], cmp : (T, T) -> Int32) -> Array[T] {
  let len = items.length()
  if len <= 1 {
    return items.copy()
  }
  let mut src = items.copy()
  let mut dst = items.copy()
  let mut width : Int32 = 1
  while width < len {
    let mut left : Int32 = 0
    while left < len {
      let mid = if left + width < len { left + width } else { len }
      let right = if left + width * 2 < len { left + width * 2 } else { len }
      let mut i = left
      let mut j = mid
      let mut k = left
      while i < mid && j < right {
        if cmp(src[i], src[j]) <= 0 {
          dst[k] = src[i]
          i += 1
        } else {
          dst[k] = src[j]
          j += 1
        }
        k += 1
      }
      while i < mid {
        dst[k] = src[i]
        i += 1
        k += 1
      }
      while j < right {
        dst[k] = src[j]
        j += 1
        k += 1
      }
      left += width * 2
    }
    let tmp = src
    src = dst
    dst = tmp
    width = width * 2
  }
  src
}

///|
/// Binary searches `by_sorted` for the exact insertion position of `entry`
/// under the stable total order `(compare(a.value, b.value), a.src_idx)`.
fn[T] binary_search_insert(
  by_sorted : Array[SortEntry[T]],
  entry : SortEntry[T],
  compare : (T, T) -> Int32,
) -> Int32 {
  let mut low : Int32 = 0
  let mut high : Int32 = by_sorted.length()
  while low < high {
    let mid = low + (high - low) / 2
    if compare_entries(by_sorted[mid], entry, compare) <= 0 {
      low = mid + 1
    } else {
      high = mid
    }
  }
  low
}

///|
fn[T] rebuild_sorted_tables(
  items : Array[T],
  by_source : Array[SortEntry[T]],
  by_sorted : Array[SortEntry[T]],
  compare : (T, T) -> Int32,
) -> Array[T] {
  by_source.clear()
  by_sorted.clear()
  let len = items.length()
  for i = 0; i < len; i = i + 1 {
    by_source.push({ src_idx: i, sorted_idx: i, value: items[i], })
  }
  let sorted = stable_merge_sort(by_source, fn(a, b) {
    compare(a.value, b.value)
  })
  let result : Array[T] = Array(capacity=len)
  for j = 0; j < len; j = j + 1 {
    let entry = sorted[j]
    entry.sorted_idx = j
    by_sorted.push(entry)
    result.push(entry.value)
  }
  result
}

///|
/// Incrementally maintains a deterministically stable-sorted read-only derived
/// `RxList[T]` of `source` according to `compare`.
///
/// - Equal keys break ties by ascending source index across all targets
///   (`native`, `js`, `wasm-gc`).
/// - Handles all 5 `ListPatch` variants incrementally without requiring
///   `T : Eq`:
///   - `Splice`: deletes removed items in O(1) lookup via dual source/sorted
///     tables and inserts new items via binary search (`O(log N)` comparisons).
///   - `SetAt`: locates the replaced entry directly, emitting `writer.set`
///     in-place when its sorted position is unchanged, or removing and
///     binary-search inserting otherwise.
///   - `Reorder`: syncs source indices, emits zero downstream writes for
///     unique-key lists, and locally reorders equal-key runs only when their
///     relative source order reverses.
///   - `Clear`: clears internal tables and emits `Clear` with 0 `compare`
///     calls.
///   - `ReplaceAll`: rebuilds both tables stably and emits `ReplaceAll`.
pub fn[T] to_sorted(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
  compare : (T, T) -> Int32,
) -> @list.RxList[T] {
  let rt = source.runtime()
  let by_source : Array[SortEntry[T]] = []
  let by_sorted : Array[SortEntry[T]] = []
  let clear_tables = fn() -> Unit {
    by_source.clear()
    by_sorted.clear()
  }
  @list.RxList::derived(
    rt,
    scheduler?,
    compute=fn(ctx, _writer) {
      clear_tables()
      ctx.track_channel_same(source.patch_channel())
      ctx.on_cleanup(clear_tables)
      let items = source.peek_array()
      rebuild_sorted_tables(items, by_source, by_sorted, compare)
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
            if actual_del == 0 && ins_len == 0 {
              continue
            }
            // 1. Remove deleted entries from by_sorted in descending sorted_idx order.
            if actual_del > 0 {
              let del_sorted : Array[Int32] = Array(capacity=actual_del)
              for i = start; i < start + actual_del; i = i + 1 {
                del_sorted.push(by_source[i].sorted_idx)
              }
              let desc = if del_sorted.length() > 1 {
                stable_merge_sort(del_sorted, fn(a, b) {
                  if a > b {
                    -1
                  } else if a < b {
                    1
                  } else {
                    0
                  }
                })
              } else {
                del_sorted
              }
              let min_removed = desc[desc.length() - 1]
              for i = 0; i < desc.length(); i = i + 1 {
                let s_idx = desc[i]
                splice_array(by_sorted, s_idx, 1, [])
                if !writer.is_alive() {
                  return @patch.PatchApplyResult::Applied
                }
                ignore(writer.splice(s_idx, 1))
              }
              for j = min_removed; j < by_sorted.length(); j = j + 1 {
                by_sorted[j].sorted_idx = j
              }
            }
            // 2. Update by_source & surviving suffix src_idx before binary search
            // so tie-breaking compares true post-splice source indices.
            let new_entries : Array[SortEntry[T]] = Array(capacity=ins_len)
            for i = 0; i < ins_len; i = i + 1 {
              new_entries.push({
                src_idx: start + i,
                sorted_idx: 0,
                value: inserted[i],
              })
            }
            splice_array(by_source, start, actual_del, new_entries)
            if ins_len != actual_del {
              for i = start + ins_len; i < by_source.length(); i = i + 1 {
                by_source[i].src_idx = i
              }
            }
            // 3. Binary-search insert each new entry into by_sorted and writer.
            if ins_len > 0 {
              let mut min_ins = by_sorted.length()
              for i = 0; i < ins_len; i = i + 1 {
                if !writer.is_alive() {
                  return @patch.PatchApplyResult::Applied
                }
                let entry = new_entries[i]
                let pos = binary_search_insert(by_sorted, entry, compare)
                if pos < min_ins {
                  min_ins = pos
                }
                splice_array(by_sorted, pos, 0, [entry])
                ignore(writer.splice(pos, 0, inserted=[entry.value]))
              }
              for j = min_ins; j < by_sorted.length(); j = j + 1 {
                by_sorted[j].sorted_idx = j
              }
            }
          }
          @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
            let old_entry = by_source[index]
            let old_s_idx = old_entry.sorted_idx
            let new_entry : SortEntry[T] = {
              src_idx: index,
              sorted_idx: old_s_idx,
              value: new_value,
            }
            by_source[index] = new_entry
            splice_array(by_sorted, old_s_idx, 1, [])
            let new_s_idx = binary_search_insert(by_sorted, new_entry, compare)
            splice_array(by_sorted, new_s_idx, 0, [new_entry])
            if new_s_idx == old_s_idx {
              new_entry.sorted_idx = old_s_idx
              writer.set(old_s_idx, new_value)
            } else {
              let lo = if old_s_idx < new_s_idx { old_s_idx } else { new_s_idx }
              let hi = if old_s_idx > new_s_idx { old_s_idx } else { new_s_idx }
              for j = lo; j <= hi; j = j + 1 {
                by_sorted[j].sorted_idx = j
              }
              ignore(writer.splice(old_s_idx, 1))
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
              ignore(writer.splice(new_s_idx, 0, inserted=[new_value]))
            }
          }
          @patch.ListPatch::Reorder(info) => {
            let moves = info.moves
            let moved_entries : Array[SortEntry[T]] = Array(
              capacity=moves.length(),
            )
            let moved_sorted_pos : Array[Int32] = []
            for i = 0; i < moves.length(); i = i + 1 {
              let (old_idx, new_idx) = moves[i]
              let entry = by_source[old_idx]
              moved_entries.push(entry)
              if old_idx != new_idx {
                moved_sorted_pos.push(entry.sorted_idx)
              }
            }
            for i = 0; i < moves.length(); i = i + 1 {
              let (old_idx, new_idx) = moves[i]
              let entry = moved_entries[i]
              by_source[new_idx] = entry
              if old_idx != new_idx {
                entry.src_idx = new_idx
              }
            }
            let len = by_sorted.length()
            if len <= 1 || moved_sorted_pos.is_empty() {
              continue
            }
            let sorted_pos = if moved_sorted_pos.length() > 1 {
              stable_merge_sort(moved_sorted_pos, fn(a, b) {
                if a < b {
                  -1
                } else if a > b {
                  1
                } else {
                  0
                }
              })
            } else {
              moved_sorted_pos
            }
            let mut last_run_end : Int32 = -1
            let reorder_moves : Array[(Int32, Int32)] = []
            for i = 0; i < sorted_pos.length(); i = i + 1 {
              let p = sorted_pos[i]
              if p <= last_run_end {
                continue
              }
              let pivot = by_sorted[p].value
              let has_left_eq = p > 0 &&
                compare(by_sorted[p - 1].value, pivot) == 0
              let has_right_eq = p + 1 < len &&
                compare(pivot, by_sorted[p + 1].value) == 0
              if !has_left_eq && !has_right_eq {
                last_run_end = p
                continue
              }
              let mut l = p
              if has_left_eq {
                l -= 1
                while l > 0 && compare(by_sorted[l - 1].value, pivot) == 0 {
                  l -= 1
                }
              }
              let mut r = p
              if has_right_eq {
                r += 1
                while r + 1 < len && compare(pivot, by_sorted[r + 1].value) == 0 {
                  r += 1
                }
              }
              last_run_end = r
              let mut is_ordered = true
              for j = l; j < r; j = j + 1 {
                if by_sorted[j].src_idx > by_sorted[j + 1].src_idx {
                  is_ordered = false
                  break
                }
              }
              if !is_ordered {
                let run_len = r - l + 1
                let run : Array[SortEntry[T]] = Array(capacity=run_len)
                for j = l; j <= r; j = j + 1 {
                  run.push(by_sorted[j])
                }
                let sorted_run = stable_merge_sort(run, fn(a, b) {
                  if a.src_idx < b.src_idx {
                    -1
                  } else if a.src_idx > b.src_idx {
                    1
                  } else {
                    0
                  }
                })
                for k = 0; k < run_len; k = k + 1 {
                  let entry = sorted_run[k]
                  let old_pos = entry.sorted_idx
                  let new_pos = l + k
                  by_sorted[new_pos] = entry
                  entry.sorted_idx = new_pos
                  if old_pos != new_pos {
                    reorder_moves.push((old_pos, new_pos))
                  }
                }
              }
            }
            if !reorder_moves.is_empty() {
              writer.reorder(reorder_moves)
            }
          }
          @patch.ListPatch::Clear(deleted=_) => {
            clear_tables()
            writer.clear()
          }
          @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
            let result = rebuild_sorted_tables(
              new_items, by_source, by_sorted, compare,
            )
            writer.replace_data(result)
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}
