///|
const SORT_BLOCK_TARGET : Int32 = 64

///|
const SORT_BLOCK_SPLIT : Int32 = 128

///|
priv struct SortEntry[T] {
  mut src_idx : Int32
  mut block_id : Int32
  value : T
}

///|
/// Cycle-free chunked sorted block table (`blocks` of ~64 entries each).
///
/// - Insert: O(log N) comparisons (binary search over block maxima + binary
///   search inside target block), O(sqrt(N)) shifting inside a single 64-entry
///   block instead of shifting the full array or updating O(N) `sorted_idx`
///   fields.
/// - Delete: strictly **0 comparisons** (O(1) block lookup via `block_id` ->
///   `id_to_block`, physical equality scan inside the <=128-entry block).
priv struct SortedBlocks[T] {
  blocks : Array[Array[SortEntry[T]]]
  block_ids : Array[Int32]
  id_to_block : Array[Int32]
  free_ids : Array[Int32]
}

///|
fn[T] SortedBlocks::new() -> SortedBlocks[T] {
  { blocks: [], block_ids: [], id_to_block: [], free_ids: [], }
}

///|
fn[T] SortedBlocks::clear(self : SortedBlocks[T]) -> Unit {
  clear_and_release(self.blocks)
  clear_and_release(self.block_ids)
  clear_and_release(self.id_to_block)
  clear_and_release(self.free_ids)
}

///|
fn[T] SortedBlocks::alloc_block_id(
  self : SortedBlocks[T],
  pos : Int32,
) -> Int32 {
  match self.free_ids.pop() {
    Some(id) => {
      self.id_to_block[id] = pos
      id
    }
    None => {
      let id = self.id_to_block.length()
      self.id_to_block.push(pos)
      id
    }
  }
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
fn[T] binary_search_in_block(
  blk : Array[SortEntry[T]],
  entry : SortEntry[T],
  compare : (T, T) -> Int32,
) -> Int32 {
  let mut low : Int32 = 0
  let mut high : Int32 = blk.length()
  while low < high {
    let mid = low + (high - low) / 2
    if compare_entries(blk[mid], entry, compare) <= 0 {
      low = mid + 1
    } else {
      high = mid
    }
  }
  low
}

///|
/// Inserts `entry` into its sorted position and returns its global sorted index.
fn[T] SortedBlocks::insert_entry(
  self : SortedBlocks[T],
  entry : SortEntry[T],
  compare : (T, T) -> Int32,
) -> Int32 {
  let nb = self.blocks.length()
  if nb == 0 {
    let bid = self.alloc_block_id(0)
    entry.block_id = bid
    self.blocks.push([entry])
    self.block_ids.push(bid)
    return 0
  }
  // Binary search over block maxima (0 comparisons when nb == 1).
  let mut b : Int32 = 0
  if nb > 1 {
    let mut lo : Int32 = 0
    let mut hi : Int32 = nb - 1
    while lo < hi {
      let mid = lo + (hi - lo) / 2
      let mblk = self.blocks[mid]
      if compare_entries(mblk[mblk.length() - 1], entry, compare) < 0 {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    b = lo
  }
  let blk = self.blocks[b]
  let local_pos = binary_search_in_block(blk, entry, compare)
  let mut global_pos : Int32 = local_pos
  for i = 0; i < b; i = i + 1 {
    global_pos += self.blocks[i].length()
  }
  entry.block_id = self.block_ids[b]
  blk.insert(local_pos, entry)
  if blk.length() > SORT_BLOCK_SPLIT {
    let split_at = blk.length() / 2
    let right_len = blk.length() - split_at
    let right : Array[SortEntry[T]] = Array(capacity=right_len)
    let new_pos = b + 1
    let right_bid = self.alloc_block_id(new_pos)
    for k = split_at; k < blk.length(); k = k + 1 {
      let e = blk[k]
      e.block_id = right_bid
      right.push(e)
    }
    truncate_released(blk, split_at)
    self.blocks.insert(new_pos, right)
    self.block_ids.insert(new_pos, right_bid)
    for i = new_pos + 1; i < self.block_ids.length(); i = i + 1 {
      self.id_to_block[self.block_ids[i]] = i
    }
  }
  global_pos
}

///|
/// Locates `entry`'s global sorted index with **0 `compare` calls**.
fn[T] SortedBlocks::locate_entry(
  self : SortedBlocks[T],
  entry : SortEntry[T],
) -> Int32 {
  let bid = entry.block_id
  if bid < 0 || bid >= self.id_to_block.length() {
    return -1
  }
  let b = self.id_to_block[bid]
  if b < 0 || b >= self.blocks.length() {
    return -1
  }
  let blk = self.blocks[b]
  let mut local_pos : Int32 = -1
  for i = 0; i < blk.length(); i = i + 1 {
    if physical_equal(blk[i], entry) {
      local_pos = i
      break
    }
  }
  if local_pos < 0 {
    return -1
  }
  let mut global_pos : Int32 = local_pos
  for i = 0; i < b; i = i + 1 {
    global_pos += self.blocks[i].length()
  }
  global_pos
}

///|
/// Removes `entry` with **0 `compare` calls** and returns its former global
/// sorted index.
fn[T] SortedBlocks::remove_entry(
  self : SortedBlocks[T],
  entry : SortEntry[T],
) -> Int32 {
  let bid = entry.block_id
  if bid < 0 || bid >= self.id_to_block.length() {
    return -1
  }
  let b = self.id_to_block[bid]
  if b < 0 || b >= self.blocks.length() {
    return -1
  }
  let blk = self.blocks[b]
  let mut local_pos : Int32 = -1
  for i = 0; i < blk.length(); i = i + 1 {
    if physical_equal(blk[i], entry) {
      local_pos = i
      break
    }
  }
  if local_pos < 0 {
    return -1
  }
  let mut global_pos : Int32 = local_pos
  for i = 0; i < b; i = i + 1 {
    global_pos += self.blocks[i].length()
  }
  if local_pos == blk.length() - 1 {
    ignore(pop_released(blk))
  } else {
    ignore(blk.remove(local_pos))
    release_vacated(blk)
  }
  entry.block_id = -1
  if blk.is_empty() {
    if b == self.blocks.length() - 1 {
      ignore(pop_released(self.blocks))
    } else {
      ignore(self.blocks.remove(b))
      release_vacated(self.blocks)
    }
    ignore(self.block_ids.remove(b))
    self.id_to_block[bid] = -1
    self.free_ids.push(bid)
    for i = b; i < self.block_ids.length(); i = i + 1 {
      self.id_to_block[self.block_ids[i]] = i
    }
  }
  global_pos
}

///|
/// Flattens all entries in sorted order into an array (used only on `Reorder`).
fn[T] SortedBlocks::to_flat(self : SortedBlocks[T]) -> Array[SortEntry[T]] {
  let mut total : Int32 = 0
  for i = 0; i < self.blocks.length(); i = i + 1 {
    total += self.blocks[i].length()
  }
  let out : Array[SortEntry[T]] = Array(capacity=total)
  for i = 0; i < self.blocks.length(); i = i + 1 {
    let blk = self.blocks[i]
    for j = 0; j < blk.length(); j = j + 1 {
      out.push(blk[j])
    }
  }
  out
}

///|
/// Replaces the block layout from an already-sorted flat array `sorted`.
fn[T] SortedBlocks::load_sorted(
  self : SortedBlocks[T],
  sorted : Array[SortEntry[T]],
) -> Unit {
  self.clear()
  let len = sorted.length()
  if len == 0 {
    return
  }
  let mut i : Int32 = 0
  while i < len {
    let end = if i + SORT_BLOCK_TARGET < len {
      i + SORT_BLOCK_TARGET
    } else {
      len
    }
    let pos = self.blocks.length()
    let bid = self.alloc_block_id(pos)
    let blk : Array[SortEntry[T]] = Array(capacity=end - i)
    for k = i; k < end; k = k + 1 {
      let e = sorted[k]
      e.block_id = bid
      blk.push(e)
    }
    self.blocks.push(blk)
    self.block_ids.push(bid)
    i = end
  }
}

///|
fn[T] rebuild_sorted_tables(
  items : Array[T],
  by_source : Array[SortEntry[T]],
  sorted_blocks : SortedBlocks[T],
  compare : (T, T) -> Int32,
) -> Array[T] {
  by_source.clear()
  let len = items.length()
  for i = 0; i < len; i = i + 1 {
    by_source.push({ src_idx: i, block_id: -1, value: items[i], })
  }
  release_stale_tail(by_source)
  let sorted = stable_merge_sort(by_source, fn(a, b) {
    compare(a.value, b.value)
  })
  sorted_blocks.load_sorted(sorted)
  let result : Array[T] = Array(capacity=len)
  for j = 0; j < len; j = j + 1 {
    result.push(sorted[j].value)
  }
  result
}

///|
/// Incrementally maintains a deterministically stable-sorted read-only derived
/// `RxList[T]` of `source` according to `compare`.
pub fn[T] to_sorted(
  source : @list.RxList[T],
  scheduler? : &@core.Scheduler,
  compare : (T, T) -> Int32,
) -> @list.RxList[T] {
  to_sorted_with_tables(source, scheduler, compare, [], SortedBlocks::new())
}

///|
/// `to_sorted` over caller-supplied (empty) tables, so white-box tests can
/// observe what the operator keeps in them.
fn[T] to_sorted_with_tables(
  source : @list.RxList[T],
  scheduler : &@core.Scheduler?,
  compare : (T, T) -> Int32,
  by_source : Array[SortEntry[T]],
  sorted_blocks : SortedBlocks[T],
) -> @list.RxList[T] {
  let rt = source.runtime()
  let clear_tables = fn() -> Unit {
    clear_and_release(by_source)
    sorted_blocks.clear()
  }
  @list.RxList::derived(
    rt,
    scheduler?,
    compute=fn(ctx, _writer) {
      clear_tables()
      ctx.track_channel_same(source.patch_channel())
      ctx.on_cleanup(clear_tables)
      let items = source.peek_array()
      rebuild_sorted_tables(items, by_source, sorted_blocks, compare)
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
            // Fast path 1: single tail push.
            if actual_del == 0 && ins_len == 1 && start == by_source.length() {
              let entry : SortEntry[T] = {
                src_idx: start,
                block_id: -1,
                value: inserted[0],
              }
              by_source.push(entry)
              let pos = sorted_blocks.insert_entry(entry, compare)
              writer.insert_at(pos, entry.value)
              continue
            }
            // Fast path 2: single tail pop (0 comparisons).
            if actual_del == 1 &&
              ins_len == 0 &&
              start == by_source.length() - 1 {
              let removed = pop_released(by_source).unwrap()
              let s_idx = sorted_blocks.remove_entry(removed)
              if s_idx >= 0 {
                writer.remove_at(s_idx)
              }
              continue
            }
            // 1. Remove deleted entries (0 comparisons each).
            if actual_del > 0 {
              for i = start; i < start + actual_del; i = i + 1 {
                if !writer.is_alive() {
                  return @patch.PatchApplyResult::Applied
                }
                let s_idx = sorted_blocks.remove_entry(by_source[i])
                if s_idx >= 0 {
                  writer.remove_at(s_idx)
                }
              }
            }
            // 2. Update by_source & surviving suffix src_idx before binary search
            // so tie-breaking compares true post-splice source indices.
            let new_entries : Array[SortEntry[T]] = Array(capacity=ins_len)
            for i = 0; i < ins_len; i = i + 1 {
              new_entries.push({
                src_idx: start + i,
                block_id: -1,
                value: inserted[i],
              })
            }
            splice_array(by_source, start, actual_del, new_entries)
            if ins_len != actual_del {
              for i = start + ins_len; i < by_source.length(); i = i + 1 {
                by_source[i].src_idx = i
              }
            }
            // 3. Binary-search insert each new entry into sorted_blocks and writer.
            for i = 0; i < ins_len; i = i + 1 {
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
              let entry = new_entries[i]
              let pos = sorted_blocks.insert_entry(entry, compare)
              writer.insert_at(pos, entry.value)
            }
          }
          @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
            let old_entry = by_source[index]
            let old_s_idx = sorted_blocks.remove_entry(old_entry)
            let new_entry : SortEntry[T] = {
              src_idx: index,
              block_id: -1,
              value: new_value,
            }
            by_source[index] = new_entry
            let new_s_idx = sorted_blocks.insert_entry(new_entry, compare)
            if new_s_idx == old_s_idx {
              writer.set(old_s_idx, new_value)
            } else {
              writer.remove_at(old_s_idx)
              if !writer.is_alive() {
                return @patch.PatchApplyResult::Applied
              }
              writer.insert_at(new_s_idx, new_value)
            }
          }
          @patch.ListPatch::Reorder(info) => {
            let moved_sorted_pos : Array[Int32] = []
            info.for_each_move(fn(old_idx, new_idx) {
              if old_idx != new_idx {
                moved_sorted_pos.push(
                  sorted_blocks.locate_entry(by_source[old_idx]),
                )
              }
            })
            info.apply_to_array(by_source)
            info.for_each_moved_dest(fn(new_idx) {
              by_source[new_idx].src_idx = new_idx
            })
            if !moved_sorted_pos.is_empty() {
              let flat = sorted_blocks.to_flat()
              let len = flat.length()
              let asc_pos = if moved_sorted_pos.length() > 1 {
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
              let sorted_moves : Array[(Int32, Int32)] = []
              let mut last_run_end : Int32 = -1
              for i = 0; i < asc_pos.length(); i = i + 1 {
                let p = asc_pos[i]
                if p < last_run_end {
                  continue
                }
                let mut run_start = p
                while run_start > 0 &&
                      compare(flat[run_start - 1].value, flat[p].value) == 0 {
                  run_start -= 1
                }
                let mut run_end = p + 1
                while run_end < len &&
                      compare(flat[run_end].value, flat[p].value) == 0 {
                  run_end += 1
                }
                last_run_end = run_end
                if run_end - run_start <= 1 {
                  continue
                }
                let mut in_order = true
                for k = run_start + 1; k < run_end; k = k + 1 {
                  if flat[k - 1].src_idx > flat[k].src_idx {
                    in_order = false
                    break
                  }
                }
                if in_order {
                  continue
                }
                let run_len = run_end - run_start
                let indexed : Array[(SortEntry[T], Int32)] = Array(
                  capacity=run_len,
                )
                for k = 0; k < run_len; k = k + 1 {
                  indexed.push((flat[run_start + k], run_start + k))
                }
                let fixed = stable_merge_sort(indexed, fn(a, b) {
                  if a.0.src_idx < b.0.src_idx {
                    -1
                  } else if a.0.src_idx > b.0.src_idx {
                    1
                  } else {
                    0
                  }
                })
                for k = 0; k < run_len; k = k + 1 {
                  let (entry, old_pos) = fixed[k]
                  let new_pos = run_start + k
                  flat[new_pos] = entry
                  if old_pos != new_pos {
                    sorted_moves.push((old_pos, new_pos))
                  }
                }
              }
              if !sorted_moves.is_empty() {
                sorted_blocks.load_sorted(flat)
                writer.reorder(sorted_moves)
              }
            }
          }
          @patch.ListPatch::Clear(deleted=_) => {
            clear_tables()
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            writer.clear()
          }
          @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
            let next = rebuild_sorted_tables(
              new_items, by_source, sorted_blocks, compare,
            )
            if !writer.is_alive() {
              return @patch.PatchApplyResult::Applied
            }
            writer.replace_data(next)
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}
