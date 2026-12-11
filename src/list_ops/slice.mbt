///|
/// Normalizes JS `Array.prototype.slice` bounds `(start, end)` against `len`
/// using `Int64` arithmetic so extreme `Int32` inputs (`Int32::min` /
/// `Int32::max`) never overflow or wrap around.
///
/// Always returns `(s, e)` with `0 <= s <= e <= len`.
fn normalize_slice_bounds(
  len : Int32,
  start : Int32,
  end : Int32?,
) -> (Int32, Int32) {
  let len64 = len.to_int64()
  let start64 = start.to_int64()
  let s64 = if start64 < 0L {
    let shifted = len64 + start64
    if shifted < 0L {
      0L
    } else {
      shifted
    }
  } else if start64 > len64 {
    len64
  } else {
    start64
  }
  let e64 = match end {
    None => len64
    Some(e) => {
      let end64 = e.to_int64()
      if end64 < 0L {
        let shifted = len64 + end64
        if shifted < 0L {
          0L
        } else {
          shifted
        }
      } else if end64 > len64 {
        len64
      } else {
        end64
      }
    }
  }
  let s = s64.to_int()
  let e = e64.to_int()
  if s >= e {
    (s, s)
  } else {
    (s, e)
  }
}

///|
fn[T] copy_range(arr : Array[T], start : Int32, end : Int32) -> Array[T] {
  if start >= end {
    return []
  }
  let out : Array[T] = Array(capacity=end - start)
  for i = start; i < end; i = i + 1 {
    out.push(arr[i])
  }
  out
}

///|
fn min_i32(a : Int32, b : Int32) -> Int32 {
  if a < b {
    a
  } else {
    b
  }
}

///|
fn max_i32(a : Int32, b : Int32) -> Int32 {
  if a > b {
    a
  } else {
    b
  }
}

///|
/// Incrementally slices `source` into a read-only derived `RxList[T]` matching
/// JavaScript `Array.prototype.slice(start, end)` semantics.
///
/// - Supports positive, negative, omitted, out-of-range, and extreme `Int32`
///   bounds without integer overflow.
/// - Replays batched `ListPatch[T]` entries strictly in order against a
///   lightweight mirror array:
///   - Changes completely outside the active window emit 0 downstream writes.
///   - `Splice` preserves surviving head/tail segments in place and emits only
///     minimal boundary/middle splices.
///   - `SetAt` updates in-window indices via `writer.set` and ignores outside
///     indices.
///   - `Reorder` emits 0 writes when disjoint from the window, forwards shifted
///     `Reorder` metadata when all moved elements stay within the window, and
///     updates only changed in-window slots via `writer.set` when moves cross
///     the window boundary.
///   - `Clear` and `ReplaceAll` converge cleanly without requiring `T : Eq`.
pub fn[T] slice(
  source : @list.RxList[T],
  start~ : Int32 = 0,
  end? : Int32,
  scheduler? : &@core.Scheduler,
) -> @list.RxList[T] {
  slice_with_mirror(source, start, end, scheduler, [])
}

///|
/// `slice` over a caller-supplied (empty) `mirror` buffer, so white-box tests
/// can observe what the operator keeps in it.
fn[T] slice_with_mirror(
  source : @list.RxList[T],
  start : Int32,
  end : Int32?,
  scheduler : &@core.Scheduler?,
  mirror : Array[T],
) -> @list.RxList[T] {
  let rt = source.runtime()
  let win_start : Ref[Int32] = Ref(0)
  let win_end : Ref[Int32] = Ref(0)
  let clear_mirror = fn() -> Unit {
    clear_and_release(mirror)
    win_start.val = 0
    win_end.val = 0
  }
  @list.RxList::derived(
    rt,
    scheduler?,
    compute=fn(ctx, _writer) {
      clear_mirror()
      ctx.track_channel_same(source.patch_channel())
      ctx.on_cleanup(clear_mirror)
      let items = source.peek_array()
      for i = 0; i < items.length(); i = i + 1 {
        mirror.push(items[i])
      }
      let (s, e) = normalize_slice_bounds(mirror.length(), start, end)
      win_start.val = s
      win_end.val = e
      copy_range(mirror, s, e)
    },
    apply_patch=fn(_ctx, writer, patches) {
      for p_idx = 0; p_idx < patches.length(); p_idx = p_idx + 1 {
        if !writer.is_alive() {
          return @patch.PatchApplyResult::Applied
        }
        match patches[p_idx] {
          @patch.ListPatch::Splice(
            start=sp_start,
            delete_count=_,
            deleted~,
            inserted~,
          ) => {
            let actual_del = deleted.length()
            let ins_len = inserted.length()
            if actual_del == 0 && ins_len == 0 {
              continue
            }
            let old_s = win_start.val
            let old_e = win_end.val
            let old_win_len = old_e - old_s
            let del_end = sp_start + actual_del
            let delta = ins_len - actual_del
            splice_array(mirror, sp_start, actual_del, inserted)
            let (new_s, new_e) = normalize_slice_bounds(
              mirror.length(),
              start,
              end,
            )
            win_start.val = new_s
            win_end.val = new_e
            let new_win_len = new_e - new_s

            // Head surviving segment H: old [old_s, min(old_e, sp_start)) -> same source indices
            let h_old_e = min_i32(old_e, sp_start)
            let (has_h, hs, he) = if old_s < h_old_e {
              let hs = max_i32(old_s, new_s)
              let he = min_i32(h_old_e, new_e)
              if hs < he {
                (true, hs, he)
              } else {
                (false, 0, 0)
              }
            } else {
              (false, 0, 0)
            }

            // Tail surviving segment T: old [max(old_s, del_end), old_e) -> shifted by +delta
            let t_old_s = max_i32(old_s, del_end)
            let (has_t, ts, te) = if t_old_s < old_e {
              let ts = max_i32(t_old_s + delta, new_s)
              let te = min_i32(old_e + delta, new_e)
              if ts < te {
                (true, ts, te)
              } else {
                (false, 0, 0)
              }
            } else {
              (false, 0, 0)
            }

            match (has_h, has_t) {
              (false, false) =>
                if old_win_len > 0 || new_win_len > 0 {
                  ignore(
                    writer.splice(
                      0,
                      old_win_len,
                      inserted=copy_range(mirror, new_s, new_e),
                    ),
                  )
                }
              (true, false) => {
                let h_out_old_s = hs - old_s
                let h_out_old_e = he - old_s
                let old_suf = old_win_len - h_out_old_e
                let new_suf = new_e - he
                if old_suf > 0 || new_suf > 0 {
                  ignore(
                    writer.splice(
                      h_out_old_e,
                      old_suf,
                      inserted=copy_range(mirror, he, new_e),
                    ),
                  )
                  if !writer.is_alive() {
                    return @patch.PatchApplyResult::Applied
                  }
                }
                let new_pre = hs - new_s
                if h_out_old_s > 0 || new_pre > 0 {
                  ignore(
                    writer.splice(
                      0,
                      h_out_old_s,
                      inserted=copy_range(mirror, new_s, hs),
                    ),
                  )
                }
              }
              (false, true) => {
                let t_out_old_s = ts - delta - old_s
                let t_out_old_e = te - delta - old_s
                let old_suf = old_win_len - t_out_old_e
                let new_suf = new_e - te
                if old_suf > 0 || new_suf > 0 {
                  ignore(
                    writer.splice(
                      t_out_old_e,
                      old_suf,
                      inserted=copy_range(mirror, te, new_e),
                    ),
                  )
                  if !writer.is_alive() {
                    return @patch.PatchApplyResult::Applied
                  }
                }
                let new_pre = ts - new_s
                if t_out_old_s > 0 || new_pre > 0 {
                  ignore(
                    writer.splice(
                      0,
                      t_out_old_s,
                      inserted=copy_range(mirror, new_s, ts),
                    ),
                  )
                }
              }
              (true, true) => {
                let h_out_old_s = hs - old_s
                let h_out_old_e = he - old_s
                let t_out_old_s = ts - delta - old_s
                let t_out_old_e = te - delta - old_s
                // Apply right-to-left so earlier output indices remain exact.
                let old_suf = old_win_len - t_out_old_e
                let new_suf = new_e - te
                if old_suf > 0 || new_suf > 0 {
                  ignore(
                    writer.splice(
                      t_out_old_e,
                      old_suf,
                      inserted=copy_range(mirror, te, new_e),
                    ),
                  )
                  if !writer.is_alive() {
                    return @patch.PatchApplyResult::Applied
                  }
                }
                let old_mid = t_out_old_s - h_out_old_e
                let new_mid = ts - he
                if old_mid > 0 || new_mid > 0 {
                  ignore(
                    writer.splice(
                      h_out_old_e,
                      old_mid,
                      inserted=copy_range(mirror, he, ts),
                    ),
                  )
                  if !writer.is_alive() {
                    return @patch.PatchApplyResult::Applied
                  }
                }
                let new_pre = hs - new_s
                if h_out_old_s > 0 || new_pre > 0 {
                  ignore(
                    writer.splice(
                      0,
                      h_out_old_s,
                      inserted=copy_range(mirror, new_s, hs),
                    ),
                  )
                }
              }
            }
          }
          @patch.ListPatch::SetAt(index~, old_value=_, new_value~) => {
            mirror[index] = new_value
            let s = win_start.val
            let e = win_end.val
            if index >= s && index < e {
              writer.set(index - s, new_value)
            }
          }
          @patch.ListPatch::Reorder(info) => {
            info.apply_to_array(mirror)
            let s = win_start.val
            let e = win_end.val
            if s >= e {
              continue
            }
            match info.affected_range {
              None => ()
              Some((min_idx, max_idx)) => {
                if max_idx < s || min_idx >= e {
                  continue
                }
                if min_idx >= s && max_idx < e {
                  if info.is_canonical_reposition() {
                    match (info.start, info.new_start, info.limit) {
                      (Some(st), Some(nst), Some(lim)) =>
                        writer.reorder_with_info(
                          @patch.ReorderInfo::from_reposition(
                            st - s,
                            nst - s,
                            lim,
                          ),
                        )
                      _ => ()
                    }
                  } else if info.is_canonical_swap() {
                    match (info.start, info.new_start, info.limit) {
                      (Some(st), Some(nst), Some(lim)) =>
                        writer.reorder_with_info(
                          @patch.ReorderInfo::from_swap(st - s, nst - s, lim),
                        )
                      _ => ()
                    }
                  } else {
                    let shifted_moves : Array[(Int32, Int32)] = []
                    info.for_each_move(fn(old_idx, new_idx) {
                      if old_idx != new_idx && old_idx >= s && old_idx < e {
                        shifted_moves.push((old_idx - s, new_idx - s))
                      }
                    })
                    if !shifted_moves.is_empty() {
                      let shifted_start = match info.start {
                        Some(v) => Some(v - s)
                        None => None
                      }
                      let shifted_new_start = match info.new_start {
                        Some(v) => Some(v - s)
                        None => None
                      }
                      let shifted_info = @patch.ReorderInfo::from_moves_owned(
                        info.kind,
                        shifted_moves,
                        start?=shifted_start,
                        new_start?=shifted_new_start,
                        limit?=info.limit,
                      )
                      writer.reorder_with_info(shifted_info)
                    }
                  }
                } else {
                  let mut touches_win = false
                  let mut crosses_boundary = false
                  info.for_each_move(fn(old_idx, new_idx) {
                    if old_idx != new_idx {
                      let old_in = old_idx >= s && old_idx < e
                      let new_in = new_idx >= s && new_idx < e
                      if old_in || new_in {
                        touches_win = true
                        if old_in != new_in {
                          crosses_boundary = true
                        }
                      }
                    }
                  })
                  if !touches_win {
                    continue
                  }
                  if !crosses_boundary {
                    let shifted_moves : Array[(Int32, Int32)] = []
                    info.for_each_move(fn(old_idx, new_idx) {
                      if old_idx != new_idx && old_idx >= s && old_idx < e {
                        shifted_moves.push((old_idx - s, new_idx - s))
                      }
                    })
                    if !shifted_moves.is_empty() {
                      writer.reorder(shifted_moves)
                    }
                  } else {
                    info.for_each_move(fn(old_idx, new_idx) {
                      if old_idx != new_idx &&
                        new_idx >= s &&
                        new_idx < e &&
                        writer.is_alive() {
                        writer.set(new_idx - s, mirror[new_idx])
                      }
                    })
                    if !writer.is_alive() {
                      return @patch.PatchApplyResult::Applied
                    }
                  }
                }
              }
            }
          }
          @patch.ListPatch::Clear(deleted=_) => {
            let old_win_len = win_end.val - win_start.val
            clear_mirror()
            if old_win_len > 0 {
              writer.clear()
            }
          }
          @patch.ListPatch::ReplaceAll(old_items=_, new_items~) => {
            let old_win_len = win_end.val - win_start.val
            mirror.clear()
            for i = 0; i < new_items.length(); i = i + 1 {
              mirror.push(new_items[i])
            }
            release_stale_tail(mirror)
            let (new_s, new_e) = normalize_slice_bounds(
              mirror.length(),
              start,
              end,
            )
            win_start.val = new_s
            win_end.val = new_e
            if old_win_len > 0 || new_s < new_e {
              writer.replace_data(copy_range(mirror, new_s, new_e))
            }
          }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}
