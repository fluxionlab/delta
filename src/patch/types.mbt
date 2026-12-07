///|
/// Kind of reorder operation recorded in `ReorderInfo`.
#derive(Eq, Debug)
pub(all) enum ReorderKind {
  Reorder
  Reposition
  Swap
  Sort
}

///|
const REORDER_REPR_EXPLICIT : Int32 = 0

///|
const REORDER_REPR_REPOSITION : Int32 = 1

///|
const REORDER_REPR_SWAP : Int32 = 2

///|
const REORDER_REPR_PERM : Int32 = 3

///|
/// Structured metadata describing an in-place permutation of a list.
///
/// Constructed via `ReorderInfo::from_moves`, `ReorderInfo::from_moves_owned`,
/// `ReorderInfo::from_reposition`, `ReorderInfo::from_swap`,
/// `ReorderInfo::from_permutation`, or `ReorderInfo::from_permutation_owned` so
/// `affected_range`, `moved_count`, `moves()`, and `new_index_of(...)` remain
/// consistent.
///
/// For `Reposition`, `Swap`, and `Sort` permutations, `moves()` and
/// `new_index_of(...)` are computed arithmetically or lazily without eager
/// O(N) `Map` or tuple-array allocations.
pub struct ReorderInfo {
  kind : ReorderKind
  affected_range : (Int32, Int32)?
  moved_count : Int32
  start : Int32?
  new_start : Int32?
  limit : Int32?
  priv repr : Int32
  priv perm : FixedArray[Int32]?
  priv mut moves_cache : Array[(Int32, Int32)]?
  priv mut old_to_new_cache : Map[Int32, Int32]?
  priv mut dense_old_to_new : FixedArray[Int32]?
  priv mut dense_base : Int32
}

///|
#derive(Debug)
priv struct ReorderInfoDebugView {
  kind : ReorderKind
  moves : Array[(Int32, Int32)]
  affected_range : (Int32, Int32)?
  moved_count : Int32
  start : Int32?
  new_start : Int32?
  limit : Int32?
}

///|
pub impl Eq for ReorderInfo with fn equal(self, other) {
  if self.kind != other.kind ||
    self.moved_count != other.moved_count ||
    self.affected_range != other.affected_range ||
    self.start != other.start ||
    self.new_start != other.new_start ||
    self.limit != other.limit {
    return false
  }
  if self.repr == REORDER_REPR_REPOSITION &&
    other.repr == REORDER_REPR_REPOSITION {
    return true
  }
  if self.repr == REORDER_REPR_SWAP && other.repr == REORDER_REPR_SWAP {
    return true
  }
  if self.repr == REORDER_REPR_PERM && other.repr == REORDER_REPR_PERM {
    return self.perm == other.perm
  }
  self.moves() == other.moves()
}

///|
pub impl Debug for ReorderInfo with fn to_repr(self) {
  let view : ReorderInfoDebugView = {
    kind: self.kind,
    moves: self.moves(),
    affected_range: self.affected_range,
    moved_count: self.moved_count,
    start: self.start,
    new_start: self.new_start,
    limit: self.limit,
  }
  Debug::to_repr(view)
}

///|
/// Builds a `ReorderInfo` taking ownership of a freshly constructed `moves`
/// array without defensive copying and without eagerly allocating an
/// `old_to_new` lookup map.
pub fn ReorderInfo::from_moves_owned(
  kind : ReorderKind,
  moves : Array[(Int32, Int32)],
  start? : Int32,
  new_start? : Int32,
  limit? : Int32,
) -> ReorderInfo {
  let mut moved_count : Int32 = 0
  let mut has_moved = false
  let mut min_idx : Int32 = 0
  let mut max_idx : Int32 = 0
  let mlen = moves.length()
  for i = 0; i < mlen; i = i + 1 {
    let (old_idx, new_idx) = moves[i]
    if old_idx != new_idx {
      moved_count += 1
      let lo = if old_idx < new_idx { old_idx } else { new_idx }
      let hi = if old_idx > new_idx { old_idx } else { new_idx }
      if !has_moved {
        has_moved = true
        min_idx = lo
        max_idx = hi
      } else {
        if lo < min_idx {
          min_idx = lo
        }
        if hi > max_idx {
          max_idx = hi
        }
      }
    }
  }
  let affected_range = if has_moved { Some((min_idx, max_idx)) } else { None }
  {
    kind,
    affected_range,
    moved_count,
    start,
    new_start,
    limit,
    repr: REORDER_REPR_EXPLICIT,
    perm: None,
    moves_cache: Some(moves),
    old_to_new_cache: None,
    dense_old_to_new: None,
    dense_base: 0,
  }
}

///|
/// Builds a `ReorderInfo` from `(old_index, new_index)` move pairs with a
/// defensive copy of `moves`, computing `affected_range` and `moved_count` in
/// a single pass. Lookup structures for `new_index_of` are built lazily.
pub fn ReorderInfo::from_moves(
  kind : ReorderKind,
  moves : Array[(Int32, Int32)],
  start? : Int32,
  new_start? : Int32,
  limit? : Int32,
) -> ReorderInfo {
  ReorderInfo::from_moves_owned(kind, moves.copy(), start?, new_start?, limit?)
}

///|
/// Builds a `ReorderInfo` for a contiguous block reposition
/// `[start, start + limit) -> [new_start, new_start + limit)` in O(1) time and
/// O(1) space without eagerly allocating `moves` or `old_to_new`.
pub fn ReorderInfo::from_reposition(
  start : Int32,
  new_start : Int32,
  limit : Int32,
) -> ReorderInfo {
  if start < 0 || new_start < 0 {
    abort("reposition index out of range")
  }
  if limit <= 0 || start == new_start {
    return {
      kind: Reposition,
      affected_range: None,
      moved_count: 0,
      start: Some(start),
      new_start: Some(new_start),
      limit: Some(limit),
      repr: REORDER_REPR_EXPLICIT,
      perm: None,
      moves_cache: Some([]),
      old_to_new_cache: None,
      dense_old_to_new: None,
      dense_base: 0,
    }
  }
  let lo = if start < new_start { start } else { new_start }
  let hi_start = if start > new_start { start } else { new_start }
  if hi_start > 2147483647 - limit {
    abort("reposition range overflow")
  }
  let hi = hi_start + limit - 1
  let moved_count = hi - lo + 1
  {
    kind: Reposition,
    affected_range: Some((lo, hi)),
    moved_count,
    start: Some(start),
    new_start: Some(new_start),
    limit: Some(limit),
    repr: REORDER_REPR_REPOSITION,
    perm: None,
    moves_cache: None,
    old_to_new_cache: None,
    dense_old_to_new: None,
    dense_base: 0,
  }
}

///|
/// Builds a `ReorderInfo` for a non-overlapping block swap between
/// `[start, start + limit)` and `[new_start, new_start + limit)` in O(1) time
/// and O(1) space without eagerly allocating `moves` or `old_to_new`.
pub fn ReorderInfo::from_swap(
  start : Int32,
  new_start : Int32,
  limit : Int32,
) -> ReorderInfo {
  if start < 0 || new_start < 0 {
    abort("swap index out of range")
  }
  if limit <= 0 || start == new_start {
    return {
      kind: Swap,
      affected_range: None,
      moved_count: 0,
      start: Some(start),
      new_start: Some(new_start),
      limit: Some(limit),
      repr: REORDER_REPR_EXPLICIT,
      perm: None,
      moves_cache: Some([]),
      old_to_new_cache: None,
      dense_old_to_new: None,
      dense_base: 0,
    }
  }
  let lo = if start < new_start { start } else { new_start }
  let hi_start = if start > new_start { start } else { new_start }
  let dist = hi_start - lo
  if limit > 1 && dist < limit {
    abort("swap ranges overlap")
  }
  if hi_start > 2147483647 - limit || limit > 1073741823 {
    abort("swap range overflow")
  }
  let hi = hi_start + limit - 1
  {
    kind: Swap,
    affected_range: Some((lo, hi)),
    moved_count: limit * 2,
    start: Some(start),
    new_start: Some(new_start),
    limit: Some(limit),
    repr: REORDER_REPR_SWAP,
    perm: None,
    moves_cache: None,
    old_to_new_cache: None,
    dense_old_to_new: None,
    dense_base: 0,
  }
}

///|
/// Builds a `ReorderInfo` taking ownership of a full permutation array `perm`
/// where `perm[new_index] = old_index` for `0 <= new_index < perm.length()`.
/// Validates that `perm` is a valid bijection of `0 ..< perm.length()` in-place
/// with zero extra heap allocations.
pub fn ReorderInfo::from_permutation_owned(
  kind : ReorderKind,
  perm : FixedArray[Int32],
) -> ReorderInfo {
  let n = perm.length()
  for i = 0; i < n; i = i + 1 {
    let v = perm[i]
    if v < 0 || v >= n {
      abort("reorder index out of range")
    }
  }
  for i = 0; i < n; i = i + 1 {
    let raw = perm[i]
    let v = if raw < 0 { -(raw + 1) } else { raw }
    let target = perm[v]
    if target < 0 {
      abort("duplicate reorder index")
    }
    perm[v] = -(target + 1)
  }
  let mut moved_count : Int32 = 0
  let mut min_idx : Int32 = n
  let mut max_idx : Int32 = -1
  for i = 0; i < n; i = i + 1 {
    let v = -(perm[i] + 1)
    perm[i] = v
    if v != i {
      moved_count += 1
      if i < min_idx {
        min_idx = i
      }
      if i > max_idx {
        max_idx = i
      }
    }
  }
  let affected_range = if moved_count > 0 {
    Some((min_idx, max_idx))
  } else {
    None
  }
  {
    kind,
    affected_range,
    moved_count,
    start: None,
    new_start: None,
    limit: None,
    repr: REORDER_REPR_PERM,
    perm: Some(perm),
    moves_cache: None,
    old_to_new_cache: None,
    dense_old_to_new: None,
    dense_base: 0,
  }
}

///|
/// Builds a `ReorderInfo` from a defensive copy of a full permutation array
/// `perm` (`perm[new_index] = old_index`).
pub fn ReorderInfo::from_permutation(
  kind : ReorderKind,
  perm : FixedArray[Int32],
) -> ReorderInfo {
  ReorderInfo::from_permutation_owned(kind, perm.copy())
}

///|
/// Returns `true` if this `ReorderInfo` represents a canonical contiguous block
/// reposition (`from_reposition` with `moved_count > 0`).
pub fn ReorderInfo::is_canonical_reposition(self : ReorderInfo) -> Bool {
  self.repr == REORDER_REPR_REPOSITION
}

///|
/// Returns `true` if this `ReorderInfo` represents a canonical non-overlapping
/// block swap (`from_swap` with `moved_count > 0`).
pub fn ReorderInfo::is_canonical_swap(self : ReorderInfo) -> Bool {
  self.repr == REORDER_REPR_SWAP
}

///|
/// Returns `true` if this `ReorderInfo` is backed by a validated full
/// permutation array (`from_permutation` / `from_permutation_owned`).
pub fn ReorderInfo::is_permutation(self : ReorderInfo) -> Bool {
  self.repr == REORDER_REPR_PERM
}

///|
/// Returns the length of the backing permutation if `is_permutation()` is
/// `true`, or `0` otherwise.
pub fn ReorderInfo::permutation_length(self : ReorderInfo) -> Int32 {
  match self.perm {
    Some(p) => p.length()
    None => 0
  }
}

///|
/// Returns the `(old_index, new_index)` move pairs describing this reorder.
/// For `Reposition`, `Swap`, and `Sort` permutations, materializes and caches
/// the array lazily on first call.
pub fn ReorderInfo::moves(self : ReorderInfo) -> Array[(Int32, Int32)] {
  match self.moves_cache {
    Some(arr) => return arr
    None => ()
  }
  let arr : Array[(Int32, Int32)] = if self.repr == REORDER_REPR_REPOSITION {
    match (self.start, self.new_start, self.limit) {
      (Some(start), Some(new_start), Some(limit)) => {
        let dist = if new_start < start {
          start - new_start
        } else {
          new_start - start
        }
        let out : Array[(Int32, Int32)] = Array(capacity=limit + dist)
        for i = 0; i < limit; i = i + 1 {
          out.push((start + i, new_start + i))
        }
        if new_start < start {
          for i = new_start; i < start; i = i + 1 {
            out.push((i, i + limit))
          }
        } else {
          for i = start + limit; i < new_start + limit; i = i + 1 {
            out.push((i, i - limit))
          }
        }
        out
      }
      _ => []
    }
  } else if self.repr == REORDER_REPR_SWAP {
    match (self.start, self.new_start, self.limit) {
      (Some(start), Some(new_start), Some(limit)) => {
        let out : Array[(Int32, Int32)] = Array(capacity=limit * 2)
        for i = 0; i < limit; i = i + 1 {
          out.push((start + i, new_start + i))
          out.push((new_start + i, start + i))
        }
        out
      }
      _ => []
    }
  } else if self.repr == REORDER_REPR_PERM {
    match self.perm {
      Some(p) => {
        let n = p.length()
        let out : Array[(Int32, Int32)] = Array(capacity=n)
        for new_idx = 0; new_idx < n; new_idx = new_idx + 1 {
          out.push((p[new_idx], new_idx))
        }
        out
      }
      None => []
    }
  } else {
    []
  }
  self.moves_cache = Some(arr)
  arr
}

///|
/// Iterates every `(old_index, new_index)` pair in the same order as `moves()`
/// without allocating a tuple array.
pub fn ReorderInfo::for_each_move(
  self : ReorderInfo,
  f : (Int32, Int32) -> Unit,
) -> Unit {
  if self.repr == REORDER_REPR_REPOSITION {
    match (self.start, self.new_start, self.limit) {
      (Some(start), Some(new_start), Some(limit)) => {
        for i = 0; i < limit; i = i + 1 {
          f(start + i, new_start + i)
        }
        if new_start < start {
          for i = new_start; i < start; i = i + 1 {
            f(i, i + limit)
          }
        } else {
          for i = start + limit; i < new_start + limit; i = i + 1 {
            f(i, i - limit)
          }
        }
      }
      _ => ()
    }
  } else if self.repr == REORDER_REPR_SWAP {
    match (self.start, self.new_start, self.limit) {
      (Some(start), Some(new_start), Some(limit)) =>
        for i = 0; i < limit; i = i + 1 {
          f(start + i, new_start + i)
          f(new_start + i, start + i)
        }
      _ => ()
    }
  } else if self.repr == REORDER_REPR_PERM {
    match self.perm {
      Some(p) => {
        let n = p.length()
        for new_idx = 0; new_idx < n; new_idx = new_idx + 1 {
          f(p[new_idx], new_idx)
        }
      }
      None => ()
    }
  } else {
    match self.moves_cache {
      Some(moves) =>
        for i = 0; i < moves.length(); i = i + 1 {
          let (old_idx, new_idx) = moves[i]
          f(old_idx, new_idx)
        }
      None => ()
    }
  }
}

///|
/// Iterates every destination index `new_index` whose element actually moved
/// (`old_index != new_index`) without allocating a tuple array.
pub fn ReorderInfo::for_each_moved_dest(
  self : ReorderInfo,
  f : (Int32) -> Unit,
) -> Unit {
  if self.moved_count == 0 {
    return
  }
  if self.repr == REORDER_REPR_REPOSITION {
    match self.affected_range {
      Some((lo, hi)) =>
        for i = lo; i <= hi; i = i + 1 {
          f(i)
        }
      None => ()
    }
  } else if self.repr == REORDER_REPR_SWAP {
    match (self.start, self.new_start, self.limit) {
      (Some(start), Some(new_start), Some(limit)) =>
        for i = 0; i < limit; i = i + 1 {
          f(new_start + i)
          f(start + i)
        }
      _ => ()
    }
  } else if self.repr == REORDER_REPR_PERM {
    match (self.perm, self.affected_range) {
      (Some(p), Some((lo, hi))) =>
        for i = lo; i <= hi; i = i + 1 {
          if p[i] != i {
            f(i)
          }
        }
      _ => ()
    }
  } else {
    match self.moves_cache {
      Some(moves) =>
        for i = 0; i < moves.length(); i = i + 1 {
          let (old_idx, new_idx) = moves[i]
          if old_idx != new_idx {
            f(new_idx)
          }
        }
      None => ()
    }
  }
}

///|
/// Applies this reorder permutation to `arr` in place using O(1) / O(min(limit, dist))
/// fast paths for `Reposition` and `Swap` and zero-allocation in-place cycle
/// permutation for `Sort` permutations.
pub fn[T] ReorderInfo::apply_to_array(
  self : ReorderInfo,
  arr : Array[T],
) -> Unit {
  if self.moved_count == 0 {
    return
  }
  if self.repr == REORDER_REPR_REPOSITION {
    match (self.start, self.new_start, self.limit) {
      (Some(start), Some(new_start), Some(limit)) =>
        if limit == 1 {
          let moved = arr[start]
          if new_start < start {
            for i = start; i > new_start; i = i - 1 {
              arr[i] = arr[i - 1]
            }
          } else {
            for i = start; i < new_start; i = i + 1 {
              arr[i] = arr[i + 1]
            }
          }
          arr[new_start] = moved
        } else {
          let dist = if new_start < start {
            start - new_start
          } else {
            new_start - start
          }
          if dist == 1 {
            if new_start < start {
              let saved = arr[new_start]
              for i = 0; i < limit; i = i + 1 {
                arr[new_start + i] = arr[start + i]
              }
              arr[new_start + limit] = saved
            } else {
              let saved = arr[start + limit]
              for i = limit - 1; i >= 0; i = i - 1 {
                arr[new_start + i] = arr[start + i]
              }
              arr[start] = saved
            }
          } else if limit <= dist {
            let buf : Array[T] = Array(capacity=limit)
            for i = 0; i < limit; i = i + 1 {
              buf.push(arr[start + i])
            }
            if new_start < start {
              for i = start - 1; i >= new_start; i = i - 1 {
                arr[i + limit] = arr[i]
              }
            } else {
              for i = start + limit; i < new_start + limit; i = i + 1 {
                arr[i - limit] = arr[i]
              }
            }
            for i = 0; i < limit; i = i + 1 {
              arr[new_start + i] = buf[i]
            }
          } else {
            let buf : Array[T] = Array(capacity=dist)
            if new_start < start {
              for i = new_start; i < start; i = i + 1 {
                buf.push(arr[i])
              }
              for i = 0; i < limit; i = i + 1 {
                arr[new_start + i] = arr[start + i]
              }
              for i = 0; i < dist; i = i + 1 {
                arr[new_start + limit + i] = buf[i]
              }
            } else {
              for i = start + limit; i < new_start + limit; i = i + 1 {
                buf.push(arr[i])
              }
              for i = limit - 1; i >= 0; i = i - 1 {
                arr[new_start + i] = arr[start + i]
              }
              for i = 0; i < dist; i = i + 1 {
                arr[start + i] = buf[i]
              }
            }
          }
        }
      _ => ()
    }
  } else if self.repr == REORDER_REPR_SWAP {
    match (self.start, self.new_start, self.limit) {
      (Some(start), Some(new_start), Some(limit)) =>
        for i = 0; i < limit; i = i + 1 {
          let a = start + i
          let b = new_start + i
          let tmp = arr[a]
          arr[a] = arr[b]
          arr[b] = tmp
        }
      _ => ()
    }
  } else if self.repr == REORDER_REPR_PERM {
    match (self.perm, self.affected_range) {
      (Some(p), Some((min_idx, max_idx))) => {
        if p.length() > arr.length() {
          abort("reorder index out of range")
        }
        if self.moved_count == 2 {
          let tmp = arr[min_idx]
          arr[min_idx] = arr[max_idx]
          arr[max_idx] = tmp
          return
        }
        for i = min_idx; i <= max_idx; i = i + 1 {
          let first_src = p[i]
          if first_src < 0 || first_src == i {
            continue
          }
          let saved = arr[i]
          let mut cur = i
          let mut src = first_src
          while src != i {
            arr[cur] = arr[src]
            p[cur] = -(src + 1)
            cur = src
            src = p[cur]
          }
          arr[cur] = saved
          p[cur] = -(src + 1)
        }
        for i = min_idx; i <= max_idx; i = i + 1 {
          if p[i] < 0 {
            p[i] = -(p[i] + 1)
          }
        }
      }
      _ => ()
    }
  } else {
    match self.moves_cache {
      Some(moves) => {
        let mlen = moves.length()
        if mlen == 0 {
          return
        }
        if mlen == 2 {
          let (o0, n0) = moves[0]
          let (o1, n1) = moves[1]
          if o0 == n1 && o1 == n0 {
            let tmp = arr[o0]
            arr[o0] = arr[o1]
            arr[o1] = tmp
            return
          }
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
      None => ()
    }
  }
}

///|
/// Looks up the destination index of `old_index`.
/// Uses O(1) arithmetic for `Reposition` and `Swap`, and lazy dense/map lookup
/// for `Sort` and explicit `Reorder` permutations.
pub fn ReorderInfo::new_index_of(
  self : ReorderInfo,
  old_index : Int32,
) -> Int32? {
  if self.repr == REORDER_REPR_REPOSITION {
    match (self.start, self.new_start, self.limit) {
      (Some(start), Some(new_start), Some(limit)) =>
        if old_index >= start && old_index < start + limit {
          Some(new_start + (old_index - start))
        } else if new_start < start {
          if old_index >= new_start && old_index < start {
            Some(old_index + limit)
          } else {
            None
          }
        } else if old_index >= start + limit && old_index < new_start + limit {
          Some(old_index - limit)
        } else {
          None
        }
      _ => None
    }
  } else if self.repr == REORDER_REPR_SWAP {
    match (self.start, self.new_start, self.limit) {
      (Some(start), Some(new_start), Some(limit)) =>
        if old_index >= start && old_index < start + limit {
          Some(new_start + (old_index - start))
        } else if old_index >= new_start && old_index < new_start + limit {
          Some(start + (old_index - new_start))
        } else {
          None
        }
      _ => None
    }
  } else if self.repr == REORDER_REPR_PERM {
    match self.dense_old_to_new {
      Some(inv) =>
        if old_index < 0 || old_index >= inv.length() {
          None
        } else {
          Some(inv[old_index])
        }
      None =>
        match self.perm {
          Some(p) => {
            let n = p.length()
            if n == 0 {
              return None
            }
            let inv : FixedArray[Int32] = FixedArray::make(n, -1)
            for new_idx = 0; new_idx < n; new_idx = new_idx + 1 {
              inv[p[new_idx]] = new_idx
            }
            self.dense_old_to_new = Some(inv)
            self.dense_base = 0
            if old_index < 0 || old_index >= n {
              None
            } else {
              Some(inv[old_index])
            }
          }
          None => None
        }
    }
  } else {
    match self.dense_old_to_new {
      Some(table) => {
        if old_index < self.dense_base {
          return None
        }
        let idx = old_index - self.dense_base
        if idx >= table.length() {
          return None
        }
        let v = table[idx]
        return if v < 0 { None } else { Some(v) }
      }
      None => ()
    }
    match self.old_to_new_cache {
      Some(m) => return m.get(old_index)
      None => ()
    }
    match self.moves_cache {
      Some(moves) => {
        let mlen = moves.length()
        if mlen == 0 {
          return None
        }
        if mlen <= 8 {
          for i = mlen - 1; i >= 0; i = i - 1 {
            let (o, n) = moves[i]
            if o == old_index {
              return Some(n)
            }
          }
          return None
        }
        let (o0, n0) = moves[0]
        let mut min_old = o0
        let mut max_old = o0
        let mut all_non_neg_dest = n0 >= 0
        for i = 1; i < mlen; i = i + 1 {
          let (o, n) = moves[i]
          if o < min_old {
            min_old = o
          }
          if o > max_old {
            max_old = o
          }
          if n < 0 {
            all_non_neg_dest = false
          }
        }
        let span_i64 = max_old.to_int64() - min_old.to_int64() + 1L
        if all_non_neg_dest &&
          min_old >= 0 &&
          span_i64 <= 65536L &&
          span_i64 <= mlen.to_int64() * 2L {
          let span = span_i64.to_int()
          let table : FixedArray[Int32] = FixedArray::make(span, -1)
          for i = 0; i < mlen; i = i + 1 {
            let (o, n) = moves[i]
            table[o - min_old] = n
          }
          self.dense_old_to_new = Some(table)
          self.dense_base = min_old
          if old_index < min_old || old_index > max_old {
            None
          } else {
            let v = table[old_index - min_old]
            if v < 0 {
              None
            } else {
              Some(v)
            }
          }
        } else {
          let m : Map[Int32, Int32] = Map([], capacity=mlen)
          for i = 0; i < mlen; i = i + 1 {
            let (o, n) = moves[i]
            m.set(o, n)
          }
          self.old_to_new_cache = Some(m)
          m.get(old_index)
        }
      }
      None => None
    }
  }
}

///|
/// Structured incremental change protocol for ordered lists (`RxList[T]`).
#derive(Eq, Debug)
pub(all) enum ListPatch[T] {
  Splice(
    start~ : Int32,
    delete_count~ : Int32,
    deleted~ : Array[T],
    inserted~ : Array[T],
  )
  SetAt(index~ : Int32, old_value~ : T, new_value~ : T)
  ReplaceAll(old_items~ : Array[T], new_items~ : Array[T])
  Clear(deleted~ : Array[T])
  Reorder(ReorderInfo)
}

///|
/// Structured incremental change protocol for associative maps (`RxMap[K, V]`).
#derive(Eq, Debug)
pub(all) enum MapPatch[K, V] {
  Add(key~ : K, value~ : V)
  Update(key~ : K, old_value~ : V, new_value~ : V)
  Delete(key~ : K, old_value~ : V)
  Replace(
    added~ : Array[(K, V)],
    updated~ : Array[(K, V, V)],
    deleted~ : Array[(K, V)],
  )
  Clear(deleted~ : Array[(K, V)])
}

///|
/// Structured incremental change protocol for sets (`RxSet[T]`).
#derive(Eq, Debug)
pub(all) enum SetPatch[T] {
  Add(T)
  Delete(T)
  Replace(added~ : Array[T], deleted~ : Array[T])
}

///|
/// Current execution phase of a `PatchableComputed`.
#derive(Eq, Debug)
pub(all) enum PatchPhase {
  FullRecompute
  Patch
}

///|
/// Result returned by `PatchableComputed`'s `apply_patch` callback.
#derive(Eq, Debug)
pub(all) enum PatchOutcome[T] {
  Applied(T)
  Unchanged
  FallbackFullRecompute
}

///|
/// Result returned by in-place patch handlers (such as derived collections).
#derive(Eq, Debug)
pub(all) enum PatchApplyResult {
  Applied
  FallbackFullRecompute
}
