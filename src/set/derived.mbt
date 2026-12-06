///|
/// Internal write handle passed to `RxSet::derived` callbacks (`compute` and
/// `apply_patch`), granting full mutation access to the read-only derived
/// set's backing storage with per-item `has(v)` synchronization, `size()`
/// updates, and `SetPatch[T]` emission, plus untracked reads and liveness
/// queries.
pub struct RxSetWriter[T] {
  priv set : RxSet[T]
}

///|
/// Inserts `value` into the derived set. Safe no-op if already present or
/// disposed.
pub fn[T : Hash + Eq] RxSetWriter::add(
  self : RxSetWriter[T],
  value : T,
) -> Unit {
  self.set.add_unchecked(value)
}

///|
/// Removes `value` from the derived set if present. Safe no-op if absent or
/// disposed.
pub fn[T : Hash + Eq] RxSetWriter::delete(
  self : RxSetWriter[T],
  value : T,
) -> Unit {
  self.set.delete_unchecked(value)
}

///|
/// Clears all elements from the derived set. Safe no-op if already empty or
/// disposed.
pub fn[T : Hash + Eq] RxSetWriter::clear(self : RxSetWriter[T]) -> Unit {
  self.set.clear_unchecked()
}

///|
/// Replaces all elements of the derived set with `items` (deduplicated),
/// emitting `SetPatch::Replace` when there is an effective diff.
pub fn[T : Hash + Eq] RxSetWriter::replace(
  self : RxSetWriter[T],
  items : Array[T],
) -> Unit {
  self.set.replace_unchecked(items)
}

///|
/// Checks whether `value` is present without tracking or allocating
/// `item_atoms`.
pub fn[T : Hash + Eq] RxSetWriter::peek_has(
  self : RxSetWriter[T],
  value : T,
) -> Bool {
  self.set.peek_has(value)
}

///|
/// Returns the current element count without tracking.
pub fn[T] RxSetWriter::peek_size(self : RxSetWriter[T]) -> Int32 {
  self.set.peek_size()
}

///|
/// Returns a defensive snapshot of all elements without tracking.
pub fn[T] RxSetWriter::peek_array(self : RxSetWriter[T]) -> Array[T] {
  self.set.peek_array()
}

///|
/// Returns `true` if the backing derived set has not been disposed.
pub fn[T] RxSetWriter::is_alive(self : RxSetWriter[T]) -> Bool {
  self.set.is_alive()
}

///|
/// Creates a read-only derived `RxSet[T]` driven by a two-phase
/// `@patch.PatchableComputed[Unit, P]` owned by the set's own `OwnerScope`.
///
/// - Initial `compute(ctx, writer)` runs synchronously once to register
///   upstream dependencies and populate initial elements without emitting a
///   redundant initial `SetPatch`.
/// - Subsequent upstream patches of polymorphic type `P` are delivered in
///   batches to `apply_patch(ctx, writer, patches)` inside a `batch`.
///   Returning `PatchApplyResult::Applied` stays in incremental `Patch` phase;
///   returning `PatchApplyResult::FallbackFullRecompute` (or triggering a
///   fallback dependency, or calling `force_recompute()`) tears down the
///   previous evaluation scope, re-runs `compute`, and diffs via `replace`.
/// - External mutation calls on the returned set abort with
///   `"Cannot mutate read-only derived RxSet"`.
pub fn[T : Hash + Eq, P] RxSet::derived(
  rt : @core.Runtime,
  compute~ : (@patch.PatchTrackContext[P], RxSetWriter[T]) -> Array[T],
  apply_patch~ : (@patch.PatchTrackContext[P], RxSetWriter[T], Array[P]) -> @patch.PatchApplyResult,
  scheduler? : &@core.Scheduler,
) -> RxSet[T] {
  let set : RxSet[T] = RxSet::new_internal(rt, [], true)
  let writer : RxSetWriter[T] = { set, }
  let is_initial : Ref[Bool] = Ref(true)
  let pending_replace : Ref[Array[T]?] = Ref(None)
  set.own_scope.on_cleanup(fn() { pending_replace.val = None })
  let pc : @patch.PatchableComputed[Unit, P] = set.own_scope.with_scope(fn() {
    @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        set.compute_count.val += 1
        let items = compute(ctx, writer)
        if !set.is_alive() {
          return ()
        }
        if is_initial.val {
          is_initial.val = false
          set.data.clear()
          for i = 0; i < items.length(); i = i + 1 {
            let x = items[i]
            if !set.data.contains(x) {
              set.data.set(x, ())
            }
          }
          set.sync_size()
        } else {
          pending_replace.val = Some(items)
        }
      },
      apply_patch=fn(ctx, _cur, patches) {
        if !set.is_alive() {
          return @patch.PatchOutcome::Unchanged
        }
        let res = rt.batch(fn() { apply_patch(ctx, writer, patches) })
        match res {
          Applied => @patch.PatchOutcome::Unchanged
          FallbackFullRecompute => @patch.PatchOutcome::FallbackFullRecompute
        }
      },
      on_replace=fn(_old, _next) {
        match pending_replace.val {
          Some(items) => {
            pending_replace.val = None
            set.replace_unchecked(items)
          }
          None => ()
        }
      },
      scheduler?,
    )
  })
  if set.is_alive() {
    set.force_recompute_fn.val = Some(fn() { pc.force_recompute() })
    set.phase_fn.val = Some(fn() { pc.phase() })
  }
  set
}

///|
/// For a derived `RxSet`, discards any queued upstream patches and triggers a
/// full recomputation (rebuilding dependencies and diffing via `replace`).
/// Safe no-op for mutable or disposed sets.
pub fn[T] RxSet::force_recompute(self : RxSet[T]) -> Unit {
  if !self.is_alive() {
    return
  }
  match self.force_recompute_fn.val {
    Some(f) => f()
    None => ()
  }
}
