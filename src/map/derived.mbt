///|
/// Internal write handle passed to `RxMap::derived` / `RxMap::derived_with_eq`
/// callbacks (`compute` and `apply_patch`), granting full mutation access to
/// the read-only derived map's backing storage with per-key notifications,
/// `size()` synchronization, and `MapPatch[K, V]` emission, plus untracked
/// reads and liveness queries.
pub struct RxMapWriter[K, V] {
  priv map : RxMap[K, V]
}

///|
/// Inserts or updates `key` with `value` in the derived map. Safe no-op if
/// disposed or equal under the map's equality predicate.
pub fn[K : Hash + Eq, V] RxMapWriter::set(
  self : RxMapWriter[K, V],
  key : K,
  value : V,
) -> Unit {
  self.map.set_unchecked(key, value)
}

///|
/// Removes `key` from the derived map if present. Safe no-op if absent or
/// disposed.
pub fn[K : Hash + Eq, V] RxMapWriter::delete(
  self : RxMapWriter[K, V],
  key : K,
) -> Unit {
  self.map.delete_unchecked(key)
}

///|
/// Clears all entries from the derived map. Safe no-op if already empty or
/// disposed.
pub fn[K : Hash + Eq, V] RxMapWriter::clear(self : RxMapWriter[K, V]) -> Unit {
  self.map.clear_unchecked()
}

///|
/// Replaces all entries of the derived map with `entries` (deduplicated
/// last-wins), emitting `MapPatch::Replace` when there is an effective diff.
pub fn[K : Hash + Eq, V] RxMapWriter::replace(
  self : RxMapWriter[K, V],
  entries : Array[(K, V)],
) -> Unit {
  self.map.replace_unchecked(entries)
}

///|
/// Reads the value for `key` without tracking or allocating per-key signals.
pub fn[K : Hash + Eq, V] RxMapWriter::peek_get(
  self : RxMapWriter[K, V],
  key : K,
) -> V? {
  self.map.peek_get(key)
}

///|
/// Checks whether `key` is present without tracking or allocating per-key
/// signals.
pub fn[K : Hash + Eq, V] RxMapWriter::peek_has(
  self : RxMapWriter[K, V],
  key : K,
) -> Bool {
  self.map.peek_has(key)
}

///|
/// Returns the current entry count without tracking.
pub fn[K, V] RxMapWriter::peek_size(self : RxMapWriter[K, V]) -> Int32 {
  self.map.peek_size()
}

///|
/// Returns a defensive snapshot of all keys without tracking.
pub fn[K, V] RxMapWriter::peek_keys(self : RxMapWriter[K, V]) -> Array[K] {
  self.map.peek_keys()
}

///|
/// Returns a defensive snapshot of all values without tracking.
pub fn[K, V] RxMapWriter::peek_values(self : RxMapWriter[K, V]) -> Array[V] {
  self.map.peek_values()
}

///|
/// Returns a defensive snapshot of all `(key, value)` pairs without tracking.
pub fn[K, V] RxMapWriter::peek_entries(
  self : RxMapWriter[K, V],
) -> Array[(K, V)] {
  self.map.peek_entries()
}

///|
/// Returns `true` if the backing derived map has not been disposed.
pub fn[K, V] RxMapWriter::is_alive(self : RxMapWriter[K, V]) -> Bool {
  self.map.is_alive()
}

///|
/// Creates a read-only derived `RxMap[K, V]` with a custom value equality
/// predicate `eq`, driven by a two-phase `@patch.PatchableComputed[Unit, P]`
/// owned by the map's own `OwnerScope`.
///
/// - Initial `compute(ctx, writer)` runs synchronously once to register
///   upstream dependencies and populate initial entries without emitting a
///   redundant initial `MapPatch`.
/// - Subsequent upstream patches of polymorphic type `P` are delivered in
///   batches to `apply_patch(ctx, writer, patches)` inside a `batch`.
///   Returning `PatchApplyResult::Applied` stays in incremental `Patch` phase;
///   returning `PatchApplyResult::FallbackFullRecompute` (or triggering a
///   fallback dependency, or calling `force_recompute()`) tears down the
///   previous evaluation scope, re-runs `compute`, and diffs via `replace`.
/// - External mutation calls on the returned map abort with
///   `"Cannot mutate read-only derived RxMap"`.
pub fn[K : Hash + Eq, V, P] RxMap::derived_with_eq(
  rt : @core.Runtime,
  eq~ : (V, V) -> Bool,
  compute~ : (@patch.PatchTrackContext[P], RxMapWriter[K, V]) -> Array[(K, V)],
  apply_patch~ : (@patch.PatchTrackContext[P], RxMapWriter[K, V], Array[P]) -> @patch.PatchApplyResult,
  scheduler? : &@core.Scheduler,
) -> RxMap[K, V] {
  let map : RxMap[K, V] = RxMap::new_internal(rt, [], eq, true)
  let writer : RxMapWriter[K, V] = { map, }
  let is_initial : Ref[Bool] = Ref(true)
  let pending_replace : Ref[Array[(K, V)]?] = Ref(None)
  map.own_scope.on_cleanup(fn() { pending_replace.val = None })
  let pc : @patch.PatchableComputed[Unit, P] = map.own_scope.with_scope(fn() {
    @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        let entries = compute(ctx, writer)
        if !map.is_alive() {
          return ()
        }
        if is_initial.val {
          is_initial.val = false
          map.data.clear()
          for i = 0; i < entries.length(); i = i + 1 {
            let (k, v) = entries[i]
            map.data.set(k, v)
          }
          map.sync_size()
        } else {
          pending_replace.val = Some(entries)
        }
      },
      apply_patch=fn(ctx, _cur, patches) {
        if !map.is_alive() {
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
          Some(entries) => {
            pending_replace.val = None
            map.replace_unchecked(entries)
          }
          None => ()
        }
      },
      scheduler?,
    )
  })
  if map.is_alive() {
    map.force_recompute_fn.val = Some(fn() { pc.force_recompute() })
  }
  map
}

///|
/// Creates a read-only derived `RxMap[K, V]` using default `V : Eq` equality.
pub fn[K : Hash + Eq, V : Eq, P] RxMap::derived(
  rt : @core.Runtime,
  compute~ : (@patch.PatchTrackContext[P], RxMapWriter[K, V]) -> Array[(K, V)],
  apply_patch~ : (@patch.PatchTrackContext[P], RxMapWriter[K, V], Array[P]) -> @patch.PatchApplyResult,
  scheduler? : &@core.Scheduler,
) -> RxMap[K, V] {
  RxMap::derived_with_eq(
    rt,
    eq=fn(a, b) { a == b },
    compute~,
    apply_patch~,
    scheduler?,
  )
}

///|
/// For a derived `RxMap`, discards any queued upstream patches and triggers a
/// full recomputation (rebuilding dependencies and diffing via `replace`).
/// Safe no-op for mutable or disposed maps.
pub fn[K, V] RxMap::force_recompute(self : RxMap[K, V]) -> Unit {
  if !self.is_alive() {
    return
  }
  match self.force_recompute_fn.val {
    Some(f) => f()
    None => ()
  }
}
