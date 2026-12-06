///|
/// In-place array splice helper shared by incremental relational operators.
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
/// Applies a permutation described by `(old_index, new_index)` move pairs to
/// `arr` in place.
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
