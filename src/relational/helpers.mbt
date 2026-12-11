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
    truncate_released(arr, new_len)
  }
}

///|
/// Empties `arr` and hands its backing buffer back, so cleared operator state
/// keeps none of the removed elements (or the user items they hold)
/// reachable. `Array::clear` alone leaves every element in the buffer.
fn[T] clear_and_release(arr : Array[T]) -> Unit {
  arr.clear()
  arr.shrink_to_fit()
}

///|
/// Called after elements were removed from `arr` without going through
/// `pop_released`/`truncate_released` (for example `Array::remove`): release
/// the buffer once `arr` is empty, or move the survivors into an exact-size
/// buffer once at most a quarter of a larger buffer is in use. Unused capacity
/// is thereby bounded by `max(64, 3 * length)` and is zero for an empty array,
/// at amortized O(1) cost per removal.
fn[T] release_vacated(arr : Array[T]) -> Unit {
  let len = arr.length()
  let cap = arr.capacity()
  if len == 0 {
    if cap > 0 {
      arr.shrink_to_fit()
    }
  } else if cap > 64 && len * 4 <= cap {
    arr.shrink_to_fit()
  }
}

///|
/// Shortens `arr` to `new_len` without leaving the removed elements in its
/// buffer: the vacated slots are first overwritten with the first (surviving)
/// element, then the capacity is bounded by `release_vacated`. Costs O(removed)
/// like the pops it replaces. An array truncated to empty releases its buffer.
fn[T] truncate_released(arr : Array[T], new_len : Int32) -> Unit {
  let len = arr.length()
  if new_len >= len {
    return
  }
  if new_len <= 0 {
    clear_and_release(arr)
    return
  }
  let keep = arr[0]
  for i = new_len; i < len; i = i + 1 {
    arr[i] = keep
  }
  arr.truncate(new_len)
  release_vacated(arr)
}

///|
/// `Array::pop` that does not leave the popped element in the buffer (see
/// `truncate_released`).
fn[T] pop_released(arr : Array[T]) -> T? {
  let len = arr.length()
  if len == 0 {
    return None
  }
  let last = arr[len - 1]
  truncate_released(arr, len - 1)
  Some(last)
}

///|
/// Called after `arr` was refilled in place (cleared, then pushed to): the
/// slots past the new length may still hold the previous contents, so release
/// them as well. Bounds the capacity like `release_vacated`, then overwrites the
/// remaining unused slots with the first element, which costs at most
/// `max(64, 3 * length)` writes on top of the O(length) refill.
fn[T] release_stale_tail(arr : Array[T]) -> Unit {
  release_vacated(arr)
  let len = arr.length()
  if len > 0 && arr.capacity() > len {
    arr.release_unused(placeholder=arr[0])
  }
}
