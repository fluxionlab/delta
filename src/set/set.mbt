///|
/// Reactive insertion-ordered set container (`RxSet[T]`) supporting:
/// - insertion-ordered storage backed by MoonBit `Map[T, Unit]`
/// - fine-grained per-item membership atoms (`has(v) -> @core.Atom[Bool]`)
///   lazily allocated in this set's own `OwnerScope` with zero spurious wakes
///   on unrelated elements
/// - coarse iteration tracking (`to_array`, `each`) without allocating
///   `item_atoms`
/// - lazy `own_scope`-owned `size() -> @core.Atom[Int32]` and incremental
///   `to_list() -> @list.RxList[T]` that survive transient `autorun`/`Computed`
///   reruns and disposal
/// - structured `SetPatch[T]` emission on `PatchChannel`
/// - read-only derived sets (`RxSet::derived`) and incremental set algebra
///
/// All reactive resources are owned by `own_scope`, ensuring deterministic,
/// cycle-free teardown under Perceus reference counting.
pub struct RxSet[T] {
  priv rt : @core.Runtime
  priv own_scope : @core.OwnerScope
  priv mut data : Map[T, Unit]
  priv iterate_sig : @core.SignalId
  priv patch_channel : @patch.PatchChannel[@patch.SetPatch[T]]
  priv item_atoms : Ref[Map[T, @core.Atom[Bool]]]
  priv size_atom : Ref[@core.Atom[Int32]?]
  priv list_view : Ref[@list.RxList[T]?]
  priv read_only : Bool
  priv alive : Ref[Bool]
  priv force_recompute_fn : Ref[(() -> Unit)?]
  priv compute_count : Ref[Int32]
  priv phase_fn : Ref[(() -> @patch.PatchPhase)?]
}

///|
/// Creates an immediately-disposed snapshot `RxList[T]` outside any active
/// owner scope or tracking context, leaving zero active Arena slots.
fn[T] disposed_list_snapshot(
  rt : @core.Runtime,
  items : Array[T],
) -> @list.RxList[T] {
  rt.untrack(fn() {
    rt.without_owner(fn() {
      let list = @list.RxList::new(rt, items)
      list.dispose()
      list
    })
  })
}

///|
/// Internal constructor shared by mutable and derived `RxSet` constructors.
fn[T : Hash + Eq] RxSet::new_internal(
  rt : @core.Runtime,
  initial : Array[T],
  read_only : Bool,
) -> RxSet[T] {
  let own_scope = rt.create_scope()
  let data : Map[T, Unit] = Map([])
  for i = 0; i < initial.length(); i = i + 1 {
    let x = initial[i]
    if !data.contains(x) {
      data.set(x, ())
    }
  }
  let (iterate_sig, patch_channel) = own_scope.with_scope(fn() {
    let sig = rt.create_custom_signal()
    let ch : @patch.PatchChannel[@patch.SetPatch[T]] = @patch.PatchChannel::new(
      rt,
    )
    (sig, ch)
  })
  let item_atoms : Ref[Map[T, @core.Atom[Bool]]] = Ref(Map([]))
  let size_atom : Ref[@core.Atom[Int32]?] = Ref(None)
  let list_view : Ref[@list.RxList[T]?] = Ref(None)
  let force_recompute_fn : Ref[(() -> Unit)?] = Ref(None)
  let compute_count : Ref[Int32] = Ref(0)
  let phase_fn : Ref[(() -> @patch.PatchPhase)?] = Ref(None)
  let alive = Ref(true)
  own_scope.on_cleanup(fn() {
    alive.val = false
    item_atoms.val = Map([])
    size_atom.val = None
    list_view.val = None
    force_recompute_fn.val = None
    phase_fn.val = None
  })
  {
    rt,
    own_scope,
    data,
    iterate_sig,
    patch_channel,
    item_atoms,
    size_atom,
    list_view,
    read_only,
    alive,
    force_recompute_fn,
    compute_count,
    phase_fn,
  }
}

///|
/// Creates a mutable `RxSet[T]` initialized from `initial` (deduplicated
/// preserving first-seen order), attached to the currently active non-paused
/// `OwnerScope` (or detached under `without_owner` / `pause_collect_child`).
pub fn[T : Hash + Eq] RxSet::new(
  rt : @core.Runtime,
  initial : Array[T],
) -> RxSet[T] {
  RxSet::new_internal(rt, initial, false)
}

///|
/// Creates an empty mutable `RxSet[T]`.
pub fn[T : Hash + Eq] RxSet::empty(rt : @core.Runtime) -> RxSet[T] {
  RxSet::new_internal(rt, [], false)
}

///|
/// Returns the `@core.Runtime` owning this set.
pub fn[T] RxSet::runtime(self : RxSet[T]) -> @core.Runtime {
  self.rt
}

///|
/// Returns the `OwnerScope` owning this set's reactive resources and views.
pub fn[T] RxSet::scope(self : RxSet[T]) -> @core.OwnerScope {
  self.own_scope
}

///|
/// Returns the typed `PatchChannel[SetPatch[T]]` emitting structured patches
/// for every effective mutation on this set.
pub fn[T] RxSet::patch_channel(
  self : RxSet[T],
) -> @patch.PatchChannel[@patch.SetPatch[T]] {
  self.patch_channel
}

///|
/// Returns `true` if this set is a read-only derived set.
pub fn[T] RxSet::is_readonly(self : RxSet[T]) -> Bool {
  self.read_only
}

///|
/// Returns `true` if this set has not been disposed.
pub fn[T] RxSet::is_alive(self : RxSet[T]) -> Bool {
  self.alive.val
}

///|
/// Idempotently disposes this set, releasing its `OwnerScope`, backing
/// signals, `PatchChannel`, `size` atom, per-item `has` atoms, and lazy
/// `to_list` view.
pub fn[T] RxSet::dispose(self : RxSet[T]) -> Unit {
  self.own_scope.dispose()
}

///|
fn[T] RxSet::assert_mutable(self : RxSet[T]) -> Unit {
  if self.read_only {
    abort("Cannot mutate read-only derived RxSet")
  }
}

///|
fn[T] RxSet::sync_size(self : RxSet[T]) -> Unit {
  match self.size_atom.val {
    Some(atom) =>
      if atom.is_alive() {
        atom.set(self.data.length())
      } else {
        self.size_atom.val = None
      }
    None => ()
  }
}

///|
fn[T : Hash + Eq] RxSet::sync_item_atom(
  self : RxSet[T],
  value : T,
  present : Bool,
) -> Unit {
  match self.item_atoms.val.get(value) {
    Some(atom) =>
      if atom.is_alive() {
        atom.set(present)
      } else {
        self.item_atoms.val.remove(value)
      }
    None => ()
  }
}

///|
/// Returns a fine-grained `@core.Atom[Bool]` tracking whether `value` is a
/// member of this set.
///
/// Lazily created on first access inside this set's own `OwnerScope` (never
/// owned by a caller's transient `autorun` or `Computed` evaluation scope), so
/// modifying unrelated elements triggers zero recomputations on subscribers of
/// `has(value)`. Rebuilds on demand if explicitly disposed while this set is
/// alive. Returns `@core.Atom::fixed(present)` with zero Arena slots when
/// disposed.
pub fn[T : Hash + Eq] RxSet::has(
  self : RxSet[T],
  value : T,
) -> @core.Atom[Bool] {
  match self.item_atoms.val.get(value) {
    Some(atom) =>
      if atom.is_alive() {
        return atom
      } else {
        self.item_atoms.val.remove(value)
      }
    None => ()
  }
  if !self.is_alive() {
    return @core.Atom::fixed(self.data.contains(value))
  }
  self.rt.untrack(fn() {
    self.own_scope.with_scope(fn() {
      match self.rt.current_scope() {
        Some(_) => {
          let atom = @core.Atom::new(self.rt, self.data.contains(value))
          self.item_atoms.val.set(value, atom)
          atom
        }
        None => @core.Atom::fixed(self.data.contains(value))
      }
    })
  })
}

///|
/// Returns a reactive `@core.Atom[Int32]` reflecting this set's element count.
///
/// Lazily created on first access inside this set's own `OwnerScope` (never
/// owned by a caller's transient `autorun` or `Computed` evaluation scope).
/// Rebuilds on demand if explicitly disposed while this set is alive.
/// Returns `@core.Atom::fixed(len)` with zero Arena allocations when disposed.
pub fn[T] RxSet::size(self : RxSet[T]) -> @core.Atom[Int32] {
  match self.size_atom.val {
    Some(atom) =>
      if atom.is_alive() {
        return atom
      } else {
        self.size_atom.val = None
      }
    None => ()
  }
  if !self.is_alive() {
    return @core.Atom::fixed(self.data.length())
  }
  self.rt.untrack(fn() {
    self.own_scope.with_scope(fn() {
      match self.rt.current_scope() {
        Some(_) => {
          let atom = @core.Atom::new(self.rt, self.data.length())
          self.size_atom.val = Some(atom)
          atom
        }
        None => @core.Atom::fixed(self.data.length())
      }
    })
  })
}

///|
fn[T : Hash + Eq] RxSet::build_list_view(self : RxSet[T]) -> @list.RxList[T] {
  let items_order : Array[T] = []
  let item_to_idx : Ref[Map[T, Int32]] = Ref(Map([]))
  @list.RxList::derived(
    self.rt,
    compute=fn(ctx, _writer) {
      items_order.clear()
      items_order.shrink_to_fit()
      item_to_idx.val = Map([])
      self.data.each(fn(x, _u) {
        item_to_idx.val.set(x, items_order.length())
        items_order.push(x)
      })
      ctx.on_cleanup(fn() {
        items_order.clear()
        items_order.shrink_to_fit()
        item_to_idx.val = Map([])
      })
      ctx.track_channel_same(self.patch_channel)
      items_order.copy()
    },
    apply_patch=fn(_ctx, writer, patches) {
      for i = 0; i < patches.length(); i = i + 1 {
        match patches[i] {
          @patch.SetPatch::Add(item) =>
            if !item_to_idx.val.contains(item) {
              item_to_idx.val.set(item, items_order.length())
              items_order.push(item)
              writer.push(item)
            }
          @patch.SetPatch::Delete(item) =>
            match item_to_idx.val.get(item) {
              Some(idx) => {
                item_to_idx.val.remove(item)
                ignore(items_order.remove(idx))
                if items_order.is_empty() {
                  item_to_idx.val = Map([])
                  items_order.shrink_to_fit()
                } else {
                  for j = idx; j < items_order.length(); j = j + 1 {
                    item_to_idx.val.set(items_order[j], j)
                  }
                  if items_order.capacity() > 64 &&
                    items_order.length() * 4 <= items_order.capacity() {
                    items_order.shrink_to_fit()
                  }
                }
                ignore(writer.splice(idx, 1))
              }
              None => ()
            }
          @patch.SetPatch::Replace(added~, deleted~) =>
            if !added.is_empty() || !deleted.is_empty() {
              let deleted_set : Map[T, Unit] = Map([])
              for j = 0; j < deleted.length(); j = j + 1 {
                deleted_set.set(deleted[j], ())
              }
              let next_items : Array[T] = []
              let next_idx : Map[T, Int32] = Map([])
              for j = 0; j < items_order.length(); j = j + 1 {
                let x = items_order[j]
                if !deleted_set.contains(x) {
                  next_idx.set(x, next_items.length())
                  next_items.push(x)
                }
              }
              for j = 0; j < added.length(); j = j + 1 {
                let x = added[j]
                if !next_idx.contains(x) {
                  next_idx.set(x, next_items.length())
                  next_items.push(x)
                }
              }
              items_order.clear()
              item_to_idx.val = Map([])
              for j = 0; j < next_items.length(); j = j + 1 {
                let x = next_items[j]
                item_to_idx.val.set(x, j)
                items_order.push(x)
              }
              if items_order.is_empty() {
                items_order.shrink_to_fit()
                writer.clear()
              } else {
                if items_order.capacity() > 64 &&
                  items_order.length() * 4 <= items_order.capacity() {
                  items_order.shrink_to_fit()
                }
                writer.replace_data(items_order)
              }
            }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
/// Returns a lazily initialized, incrementally maintained read-only
/// `@list.RxList[T]` of this set's elements in insertion order, owned by this
/// set's `OwnerScope` (never killed when a caller's transient `autorun` or
/// `Computed` reruns or disposes). Rebuilds on demand if explicitly disposed
/// while this set is alive.
pub fn[T : Hash + Eq] RxSet::to_list(self : RxSet[T]) -> @list.RxList[T] {
  match self.list_view.val {
    Some(list) =>
      if list.is_alive() {
        return list
      } else {
        self.list_view.val = None
      }
    None => ()
  }
  if !self.is_alive() {
    return disposed_list_snapshot(self.rt, self.peek_array())
  }
  self.rt.untrack(fn() {
    self.own_scope.with_scope(fn() {
      match self.rt.current_scope() {
        Some(_) => {
          let list = self.build_list_view()
          self.list_view.val = Some(list)
          list
        }
        None => disposed_list_snapshot(self.rt, self.peek_array())
      }
    })
  })
}

///|
/// Returns a defensive snapshot of all elements in insertion order, tracking
/// only the coarse iteration signal (never allocating per-item `item_atoms`).
pub fn[T] RxSet::to_array(self : RxSet[T]) -> Array[T] {
  if self.rt.is_tracking() && self.is_alive() {
    self.rt.track_signal(self.iterate_sig)
  }
  self.peek_array()
}

///|
/// Iterates over a defensive snapshot of all elements in insertion order,
/// tracking only the coarse iteration signal (never allocating `item_atoms`).
pub fn[T] RxSet::each(self : RxSet[T], f : (T) -> Unit) -> Unit {
  if self.rt.is_tracking() && self.is_alive() {
    self.rt.track_signal(self.iterate_sig)
  }
  let snapshot = self.peek_array()
  for i = 0; i < snapshot.length(); i = i + 1 {
    f(snapshot[i])
  }
}

///|
/// Checks element membership without tracking or allocating `item_atoms`.
pub fn[T : Hash + Eq] RxSet::peek_has(self : RxSet[T], value : T) -> Bool {
  self.data.contains(value)
}

///|
/// Returns the current element count without tracking or allocating `size()`.
pub fn[T] RxSet::peek_size(self : RxSet[T]) -> Int32 {
  self.data.length()
}

///|
/// Returns a defensive array of all elements in insertion order without
/// tracking.
pub fn[T] RxSet::peek_array(self : RxSet[T]) -> Array[T] {
  let out : Array[T] = Array(capacity=self.data.length())
  self.data.each(fn(x, _u) { out.push(x) })
  out
}

///|
/// Subscribes `handler` to batched `SetPatch[T]` notifications emitted by this
/// set. Attached to the caller's active `OwnerScope` and individually
/// disposable via the returned `@patch.PatchSubscription`.
pub fn[T] RxSet::on_change(
  self : RxSet[T],
  scheduler? : &@core.Scheduler,
  handler : (Array[@patch.SetPatch[T]]) -> Unit,
) -> @patch.PatchSubscription {
  self.patch_channel.on_patch(scheduler?, handler)
}

///|
fn[T] RxSet::has_patch_observers(self : RxSet[T]) -> Bool {
  self.patch_channel.subscriber_count() > 0 ||
  self.rt.has_subscribers(self.patch_channel.signal_id())
}

///|
fn[T : Hash + Eq] RxSet::add_unchecked(self : RxSet[T], value : T) -> Unit {
  if !self.is_alive() || self.data.contains(value) {
    return
  }
  self.data.set(value, ())
  let has_size = self.size_atom.val is Some(_)
  let has_item = !self.item_atoms.val.is_empty()
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_patch = self.has_patch_observers()
  if !has_size && !has_item && !has_iter && !has_patch {
    return
  }
  if !has_size && !has_item && !has_iter {
    self.patch_channel.emit(@patch.SetPatch::Add(value))
    return
  }
  self.rt.enter_batch()
  if has_size {
    self.sync_size()
  }
  if has_item {
    self.sync_item_atom(value, true)
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_patch {
    self.patch_channel.emit(@patch.SetPatch::Add(value))
  }
  self.rt.exit_batch()
}

///|
fn[T : Hash + Eq] RxSet::delete_unchecked(self : RxSet[T], value : T) -> Unit {
  if !self.is_alive() || !self.data.contains(value) {
    return
  }
  self.data.remove(value)
  if self.data.is_empty() {
    self.data = Map([])
  }
  let has_size = self.size_atom.val is Some(_)
  let has_item = !self.item_atoms.val.is_empty()
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_patch = self.has_patch_observers()
  if !has_size && !has_item && !has_iter && !has_patch {
    return
  }
  if !has_size && !has_item && !has_iter {
    self.patch_channel.emit(@patch.SetPatch::Delete(value))
    return
  }
  self.rt.enter_batch()
  if has_size {
    self.sync_size()
  }
  if has_item {
    self.sync_item_atom(value, false)
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_patch {
    self.patch_channel.emit(@patch.SetPatch::Delete(value))
  }
  self.rt.exit_batch()
}

///|
fn[T : Hash + Eq] RxSet::clear_unchecked(self : RxSet[T]) -> Unit {
  if !self.is_alive() || self.data.is_empty() {
    return
  }
  self.rt.batch(fn() {
    let deleted = self.peek_array()
    self.data = Map([])
    self.sync_size()
    if !self.item_atoms.val.is_empty() {
      for i = 0; i < deleted.length(); i = i + 1 {
        self.sync_item_atom(deleted[i], false)
      }
    }
    self.rt.notify_signal(self.iterate_sig)
    self.patch_channel.emit(@patch.SetPatch::Replace(added=[], deleted~))
  })
}

///|
fn[T : Hash + Eq] RxSet::replace_unchecked(
  self : RxSet[T],
  items : Array[T],
) -> Unit {
  if !self.is_alive() {
    return
  }
  let dedup : Map[T, Unit] = Map([])
  for i = 0; i < items.length(); i = i + 1 {
    let x = items[i]
    if !dedup.contains(x) {
      dedup.set(x, ())
    }
  }
  let added : Array[T] = []
  let deleted : Array[T] = []
  dedup.each(fn(x, _u) { if !self.data.contains(x) { added.push(x) } })
  self.data.each(fn(x, _u) { if !dedup.contains(x) { deleted.push(x) } })
  if added.is_empty() && deleted.is_empty() {
    return
  }
  self.rt.batch(fn() {
    for i = 0; i < deleted.length(); i = i + 1 {
      self.data.remove(deleted[i])
    }
    for i = 0; i < added.length(); i = i + 1 {
      self.data.set(added[i], ())
    }
    if self.data.is_empty() {
      self.data = Map([])
    }
    self.sync_size()
    if !self.item_atoms.val.is_empty() {
      for i = 0; i < deleted.length(); i = i + 1 {
        self.sync_item_atom(deleted[i], false)
      }
      for i = 0; i < added.length(); i = i + 1 {
        self.sync_item_atom(added[i], true)
      }
    }
    self.rt.notify_signal(self.iterate_sig)
    self.patch_channel.emit(@patch.SetPatch::Replace(added~, deleted~))
  })
}

///|
/// Inserts `value` inside a `batch`, emitting `SetPatch::Add`. Short-circuits
/// as a no-op when `value` is already present or the set is disposed.
pub fn[T : Hash + Eq] RxSet::add(self : RxSet[T], value : T) -> Unit {
  self.assert_mutable()
  self.add_unchecked(value)
}

///|
/// Removes `value` inside a `batch`, emitting `SetPatch::Delete`.
/// Short-circuits as a no-op when `value` is absent or the set is disposed.
pub fn[T : Hash + Eq] RxSet::delete(self : RxSet[T], value : T) -> Unit {
  self.assert_mutable()
  self.delete_unchecked(value)
}

///|
/// Removes all elements inside a `batch`, emitting
/// `SetPatch::Replace(added=[], deleted~)`. Short-circuits as a no-op when
/// already empty or disposed.
pub fn[T : Hash + Eq] RxSet::clear(self : RxSet[T]) -> Unit {
  self.assert_mutable()
  self.clear_unchecked()
}

///|
/// Replaces the set's contents with `items` (deduplicated preserving
/// first-seen order) inside a `batch`, keeping retained old elements in their
/// original relative order, appending newly added elements in order, updating
/// only affected `has(v)` atoms, and emitting `SetPatch::Replace`.
/// Short-circuits when there is no effective membership diff.
pub fn[T : Hash + Eq] RxSet::replace(self : RxSet[T], items : Array[T]) -> Unit {
  self.assert_mutable()
  self.replace_unchecked(items)
}
