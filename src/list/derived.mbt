///|
/// Internal write handle passed to `RxList::derived`'s `compute` and
/// `apply_patch` callbacks (and capturable by per-item reactive effects
/// attached to `ctx.scope()`).
///
/// Grants full mutation access to the read-only derived list's backing storage
/// with fine-grained index notifications, `length()` synchronization, and
/// structured `ListPatch[T]` emission, plus untracked reads (`peek_*`) and
/// liveness queries.
pub struct RxListWriter[T] {
  priv list : RxList[T]
}

///|
/// Appends a single `item` to the derived list. Safe no-op if disposed.
pub fn[T] RxListWriter::push(self : RxListWriter[T], item : T) -> Unit {
  self.list.push_unchecked(item)
}

///|
/// Appends all elements of `items` to the derived list in one `batch`.
/// Safe no-op if disposed or `items` is empty.
pub fn[T] RxListWriter::push_all(
  self : RxListWriter[T],
  items : Array[T],
) -> Unit {
  self.list.push_all_unchecked(items)
}

///|
/// Removes and returns the last element of the derived list, or `None` if
/// empty or disposed.
pub fn[T] RxListWriter::pop(self : RxListWriter[T]) -> T? {
  self.list.pop_unchecked()
}

///|
/// Removes and returns the first element of the derived list, or `None` if
/// empty or disposed.
pub fn[T] RxListWriter::shift(self : RxListWriter[T]) -> T? {
  self.list.shift_unchecked()
}

///|
/// Prepends a single `item` to the derived list. Safe no-op if disposed.
pub fn[T] RxListWriter::unshift(self : RxListWriter[T], item : T) -> Unit {
  self.list.unshift_unchecked(item)
}

///|
/// Prepends all elements of `items` to the derived list in one `batch`.
/// Safe no-op if disposed or `items` is empty.
pub fn[T] RxListWriter::unshift_all(
  self : RxListWriter[T],
  items : Array[T],
) -> Unit {
  self.list.unshift_all_unchecked(items)
}

///|
/// Splices the derived list in place, returning removed elements.
/// Safe no-op returning `[]` if disposed.
pub fn[T] RxListWriter::splice(
  self : RxListWriter[T],
  start : Int32,
  delete_count : Int32,
  inserted~ : Array[T] = [],
) -> Array[T] {
  self.list.splice_unchecked(start, delete_count, inserted)
}

///|
/// Inserts a single `item` at `index` in the derived list without allocating
/// temporary slice arrays when no patch observers are attached.
pub fn[T] RxListWriter::insert_at(
  self : RxListWriter[T],
  index : Int32,
  item : T,
) -> Unit {
  self.list.insert_at_unchecked(index, item)
}

///|
/// Removes a single element at `index` from the derived list without allocating
/// temporary deleted arrays when no patch observers are attached.
pub fn[T] RxListWriter::remove_at(
  self : RxListWriter[T],
  index : Int32,
) -> Unit {
  self.list.remove_at_unchecked(index)
}

///|
/// Replaces the element at `index` in the derived list. Safe no-op if
/// disposed; aborts with `"index out of range"` if `index` is out of bounds.
pub fn[T] RxListWriter::set(
  self : RxListWriter[T],
  index : Int32,
  value : T,
) -> Unit {
  self.list.set_unchecked(index, value)
}

///|
/// Replaces all contents of the derived list with a defensive copy of `items`,
/// emitting `ListPatch::ReplaceAll`. Safe no-op if disposed or both old and
/// new arrays are empty.
pub fn[T] RxListWriter::replace_data(
  self : RxListWriter[T],
  items : Array[T],
) -> Unit {
  self.list.replace_data_unchecked(items)
}

///|
/// Clears all elements from the derived list, emitting `ListPatch::Clear`.
/// Safe no-op if disposed or already empty.
pub fn[T] RxListWriter::clear(self : RxListWriter[T]) -> Unit {
  self.list.clear_unchecked()
}

///|
/// Applies an in-place permutation to the derived list.
pub fn[T] RxListWriter::reorder(
  self : RxListWriter[T],
  moves : Array[(Int32, Int32)],
) -> Unit {
  self.list.reorder_unchecked(moves)
}

///|
/// Applies an in-place permutation using a prebuilt `@patch.ReorderInfo`,
/// forwarding its `kind`, `start`, `new_start`, `limit`, and `affected_range`
/// metadata to downstream subscribers.
pub fn[T] RxListWriter::reorder_with_info(
  self : RxListWriter[T],
  info : @patch.ReorderInfo,
) -> Unit {
  self.list.reorder_with_info_unchecked(info)
}

///|
/// Moves a contiguous block `[start, start + limit)` to `new_start` in the
/// derived list.
pub fn[T] RxListWriter::reposition(
  self : RxListWriter[T],
  start : Int32,
  new_start : Int32,
  limit~ : Int32 = 1,
) -> Unit {
  self.list.reposition_unchecked(start, new_start, limit)
}

///|
/// Swaps two non-overlapping contiguous blocks `[start, start + limit)` and
/// `[new_start, new_start + limit)` in the derived list.
pub fn[T] RxListWriter::swap(
  self : RxListWriter[T],
  start : Int32,
  new_start : Int32,
  limit~ : Int32 = 1,
) -> Unit {
  self.list.swap_unchecked(start, new_start, limit)
}

///|
/// Deterministically stable-sorts the derived list in place.
pub fn[T] RxListWriter::sort_self(
  self : RxListWriter[T],
  compare : (T, T) -> Int32,
) -> Unit {
  self.list.sort_self_unchecked(compare)
}

///|
/// Reads the element at `index` without tracking or allocating index signals.
pub fn[T] RxListWriter::peek_at(self : RxListWriter[T], index : Int32) -> T? {
  self.list.peek_at(index)
}

///|
/// Returns the current length of the derived list without tracking.
pub fn[T] RxListWriter::peek_length(self : RxListWriter[T]) -> Int32 {
  self.list.peek_length()
}

///|
/// Iterates over all current elements of the derived list without tracking or
/// copying the backing array.
#locals(f)
pub fn[T] RxListWriter::peek_for_each(
  self : RxListWriter[T],
  f : (T) -> Unit,
) -> Unit {
  let data = self.list.data
  for v in data {
    f(v)
  }
}

///|
/// Iterates over all current `(index, item)` pairs of the derived list without
/// tracking or copying the backing array.
#locals(f)
pub fn[T] RxListWriter::peek_for_eachi(
  self : RxListWriter[T],
  f : (Int32, T) -> Unit,
) -> Unit {
  let data = self.list.data
  for i, v in data {
    f(i, v)
  }
}

///|
/// Returns a defensive snapshot of the derived list's elements without
/// tracking.
pub fn[T] RxListWriter::peek_array(self : RxListWriter[T]) -> Array[T] {
  self.list.peek_array()
}

///|
/// Returns `true` if any downstream patch observer is subscribed to this
/// derived list.
pub fn[T] RxListWriter::has_patch_observers(self : RxListWriter[T]) -> Bool {
  self.list.has_patch_observers()
}

///|
/// Appends elements `[start, end_exclusive)` from the derived list's backing
/// array into `dst` without tracking or `Option` wrapping.
pub fn[T] RxListWriter::copy_range_to(
  self : RxListWriter[T],
  start : Int32,
  end_exclusive : Int32,
  dst : Array[T],
) -> Unit {
  let data = self.list.data
  let len = data.length()
  let s = if start < 0 { 0 } else if start > len { len } else { start }
  let e = if end_exclusive < s {
    s
  } else if end_exclusive > len {
    len
  } else {
    end_exclusive
  }
  for i = s; i < e; i = i + 1 {
    dst.push(data[i])
  }
}

///|
/// Atomically replaces the derived list's backing storage with `new_data` and
/// emits pre-computed `patches` in order, synchronizing `length()`,
/// `iterate_sig`, and per-index signals starting at `first_changed_idx` in a
/// single batch without per-patch array shifts.
pub fn[T] RxListWriter::commit_patches(
  self : RxListWriter[T],
  new_data : Array[T],
  patches : Array[@patch.ListPatch[T]],
  first_changed_idx~ : Int32 = 0,
) -> Unit {
  self.list.commit_patches_unchecked(new_data, patches, first_changed_idx)
}

///|
/// Returns `true` if the backing derived list has not been disposed.
pub fn[T] RxListWriter::is_alive(self : RxListWriter[T]) -> Bool {
  self.list.is_alive()
}

///|
/// Creates a read-only derived `RxList[T]` driven by a two-phase
/// `@patch.PatchableComputed[Unit, P]` owned by the list's own `OwnerScope`.
///
/// - Initial `compute(ctx, writer)` runs synchronously once to establish
///   upstream subscriptions and populate the initial elements without emitting
///   a redundant initial `ListPatch`.
/// - Subsequent upstream patches of polymorphic type `P` are delivered in
///   batches to `apply_patch(ctx, writer, patches)` inside a `batch`
///   transaction; returning `PatchApplyResult::Applied` stays in incremental
///   `Patch` phase, while returning `PatchApplyResult::FallbackFullRecompute`
///   (or triggering a tracked fallback signal, or calling `force_recompute()`)
///   tears down the previous evaluation scope, re-runs `compute`, and replaces
///   the list via `ReplaceAll`.
/// - External mutation calls on the returned list abort with
///   `"Cannot mutate read-only derived RxList"`.
pub fn[T, P] RxList::derived(
  rt : @core.Runtime,
  compute~ : (@patch.PatchTrackContext[P], RxListWriter[T]) -> Array[T],
  apply_patch~ : (@patch.PatchTrackContext[P], RxListWriter[T], Array[P]) -> @patch.PatchApplyResult,
  scheduler? : &@core.Scheduler,
) -> RxList[T] {
  let list : RxList[T] = RxList::new_internal(rt, [], true)
  let writer : RxListWriter[T] = { list, }
  let is_initial : Ref[Bool] = Ref(true)
  let pending_replace : Ref[Array[T]?] = Ref(None)
  list.own_scope.on_cleanup(fn() { pending_replace.val = None })
  let pc : @patch.PatchableComputed[Unit, P] = list.own_scope.with_scope(fn() {
    @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        let items = compute(ctx, writer)
        if !list.is_alive() {
          return ()
        }
        if is_initial.val {
          is_initial.val = false
          list.data = items.copy()
          list.sync_length()
        } else {
          pending_replace.val = Some(items)
        }
      },
      apply_patch=fn(ctx, _cur, patches) {
        if !list.is_alive() {
          return @patch.PatchOutcome::Unchanged
        }
        rt.enter_batch()
        let res = apply_patch(ctx, writer, patches)
        rt.exit_batch()
        match res {
          Applied => @patch.PatchOutcome::Unchanged
          FallbackFullRecompute => @patch.PatchOutcome::FallbackFullRecompute
        }
      },
      on_replace=fn(_old, _next) {
        match pending_replace.val {
          Some(items) => {
            pending_replace.val = None
            list.replace_data_unchecked(items)
          }
          None => ()
        }
      },
      scheduler?,
    )
  })
  if list.is_alive() {
    list.force_recompute_fn.val = Some(fn() { pc.force_recompute() })
  }
  list
}

///|
/// For a derived `RxList`, discards any queued upstream patches and triggers a
/// full recomputation (rebuilding dependencies and emitting
/// `ListPatch::ReplaceAll`). Safe no-op for mutable or disposed lists.
pub fn[T] RxList::force_recompute(self : RxList[T]) -> Unit {
  if !self.is_alive() {
    return
  }
  match self.force_recompute_fn.val {
    Some(f) => f()
    None => ()
  }
}
