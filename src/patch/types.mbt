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
/// Structured metadata describing an in-place permutation of a list.
///
/// Always constructed via `ReorderInfo::from_moves` so `affected_range`,
/// `moved_count`, and `old_to_new` remain consistent with `moves`.
#derive(Eq, Debug)
pub struct ReorderInfo {
  kind : ReorderKind
  moves : Array[(Int32, Int32)]
  affected_range : (Int32, Int32)?
  moved_count : Int32
  old_to_new : Map[Int32, Int32]
  start : Int32?
  new_start : Int32?
  limit : Int32?
}

///|
/// Builds a `ReorderInfo` from `(old_index, new_index)` move pairs, computing
/// `affected_range`, `moved_count`, and `old_to_new` in a single pass.
pub fn ReorderInfo::from_moves(
  kind : ReorderKind,
  moves : Array[(Int32, Int32)],
  start? : Int32,
  new_start? : Int32,
  limit? : Int32,
) -> ReorderInfo {
  let moves_copy = moves.copy()
  let old_to_new : Map[Int32, Int32] = Map([])
  let mut moved_count = 0
  let mut has_moved = false
  let mut min_idx = 0
  let mut max_idx = 0
  for i = 0; i < moves_copy.length(); i = i + 1 {
    let (old_idx, new_idx) = moves_copy[i]
    old_to_new.set(old_idx, new_idx)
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
    moves: moves_copy,
    affected_range,
    moved_count,
    old_to_new,
    start,
    new_start,
    limit,
  }
}

///|
/// Looks up the destination index of `old_index` in `old_to_new`.
pub fn ReorderInfo::new_index_of(
  self : ReorderInfo,
  old_index : Int32,
) -> Int32? {
  self.old_to_new.get(old_index)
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
