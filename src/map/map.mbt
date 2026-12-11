///|
/// Reactive key-value map container (`RxMap[K, V]`) supporting:
/// - insertion-ordered storage backed by MoonBit `Map[K, V]`
/// - pluggable value equality (`eq : (V, V) -> Bool`) so non-`Eq` value types
///   (such as `@list.RxList[T]`) work without `V : Eq` bounds on operations
/// - fine-grained per-key tracking (`get`, `has`) with zero spurious wakes on
///   unrelated keys
/// - coarse iteration tracking (`to_array`, `each`) without allocating per-key
///   signals
/// - lazy `own_scope`-owned incremental metadata views (`keys`, `values`,
///   `entries`, `size`) that survive transient `autorun` reruns and disposal
/// - structured `MapPatch[K, V]` emission on `PatchChannel`
/// - read-only derived maps (`RxMap::derived` / `derived_with_eq`)
///
/// All reactive resources are owned by `own_scope`, ensuring deterministic,
/// cycle-free teardown under Perceus reference counting.
pub struct RxMap[K, V] {
  priv rt : @core.Runtime
  priv own_scope : @core.OwnerScope
  priv mut data : Map[K, V]
  priv eq : (V, V) -> Bool
  priv iterate_sig : @core.SignalId
  priv patch_channel : @patch.PatchChannel[@patch.MapPatch[K, V]]
  priv key_sigs : Ref[Map[K, @core.SignalId]]
  priv size_atom : Ref[@core.Atom[Int32]?]
  priv keys_view : Ref[@list.RxList[K]?]
  priv values_view : Ref[@list.RxList[V]?]
  priv entries_view : Ref[@list.RxList[(K, V)]?]
  priv read_only : Bool
  priv alive : Ref[Bool]
  priv force_recompute_fn : Ref[(() -> Unit)?]
}

///|
/// Internal constructor shared by mutable and derived `RxMap` constructors.
fn[K : Hash + Eq, V] RxMap::new_internal(
  rt : @core.Runtime,
  initial : Array[(K, V)],
  eq : (V, V) -> Bool,
  read_only : Bool,
) -> RxMap[K, V] {
  let own_scope = rt.create_scope()
  let data : Map[K, V] = Map([])
  for i = 0; i < initial.length(); i = i + 1 {
    let (k, v) = initial[i]
    data.set(k, v)
  }
  let (iterate_sig, patch_channel) = own_scope.with_scope(fn() {
    let sig = rt.create_custom_signal()
    let ch : @patch.PatchChannel[@patch.MapPatch[K, V]] = @patch.PatchChannel::new(
      rt,
    )
    (sig, ch)
  })
  let key_sigs : Ref[Map[K, @core.SignalId]] = Ref(Map([]))
  let size_atom : Ref[@core.Atom[Int32]?] = Ref(None)
  let keys_view : Ref[@list.RxList[K]?] = Ref(None)
  let values_view : Ref[@list.RxList[V]?] = Ref(None)
  let entries_view : Ref[@list.RxList[(K, V)]?] = Ref(None)
  let force_recompute_fn : Ref[(() -> Unit)?] = Ref(None)
  let alive = Ref(true)
  own_scope.on_cleanup(fn() {
    alive.val = false
    key_sigs.val = Map([])
    size_atom.val = None
    keys_view.val = None
    values_view.val = None
    entries_view.val = None
    force_recompute_fn.val = None
  })
  {
    rt,
    own_scope,
    data,
    eq,
    iterate_sig,
    patch_channel,
    key_sigs,
    size_atom,
    keys_view,
    values_view,
    entries_view,
    read_only,
    alive,
    force_recompute_fn,
  }
}

///|
/// Creates a mutable `RxMap[K, V]` using default `V : Eq` equality, initialized
/// from `initial` (last-wins on duplicate keys), attached to the currently
/// active non-paused `OwnerScope` (or detached under `without_owner` /
/// `pause_collect_child`).
pub fn[K : Hash + Eq, V : Eq] RxMap::new(
  rt : @core.Runtime,
  initial : Array[(K, V)],
) -> RxMap[K, V] {
  RxMap::new_internal(rt, initial, fn(a, b) { a == b }, false)
}

///|
/// Creates an empty mutable `RxMap[K, V]` using default `V : Eq` equality.
pub fn[K : Hash + Eq, V : Eq] RxMap::empty(rt : @core.Runtime) -> RxMap[K, V] {
  RxMap::new_internal(rt, [], fn(a, b) { a == b }, false)
}

///|
/// Creates a mutable `RxMap[K, V]` with a custom value equality predicate `eq`,
/// supporting arbitrary value types without requiring `V : Eq`.
pub fn[K : Hash + Eq, V] RxMap::new_with_eq(
  rt : @core.Runtime,
  initial : Array[(K, V)],
  eq : (V, V) -> Bool,
) -> RxMap[K, V] {
  RxMap::new_internal(rt, initial, eq, false)
}

///|
/// Creates an empty mutable `RxMap[K, V]` with a custom value equality
/// predicate `eq`.
pub fn[K : Hash + Eq, V] RxMap::empty_with_eq(
  rt : @core.Runtime,
  eq : (V, V) -> Bool,
) -> RxMap[K, V] {
  RxMap::new_internal(rt, [], eq, false)
}

///|
/// Returns the `@core.Runtime` owning this map.
pub fn[K, V] RxMap::runtime(self : RxMap[K, V]) -> @core.Runtime {
  self.rt
}

///|
/// Returns the `OwnerScope` owning this map's reactive resources and views.
pub fn[K, V] RxMap::scope(self : RxMap[K, V]) -> @core.OwnerScope {
  self.own_scope
}

///|
/// Returns the typed `PatchChannel[MapPatch[K, V]]` emitting structured patches
/// for every effective mutation on this map.
pub fn[K, V] RxMap::patch_channel(
  self : RxMap[K, V],
) -> @patch.PatchChannel[@patch.MapPatch[K, V]] {
  self.patch_channel
}

///|
/// Returns `true` if this map is a read-only derived map.
pub fn[K, V] RxMap::is_readonly(self : RxMap[K, V]) -> Bool {
  self.read_only
}

///|
/// Returns `true` if this map has not been disposed.
pub fn[K, V] RxMap::is_alive(self : RxMap[K, V]) -> Bool {
  self.alive.val
}

///|
/// Idempotently disposes this map, releasing its `OwnerScope`, backing
/// signals, `PatchChannel`, `size` atom, per-key signals, and lazy metadata
/// views (`keys`, `values`, `entries`).
pub fn[K, V] RxMap::dispose(self : RxMap[K, V]) -> Unit {
  self.own_scope.dispose()
}

///|
fn[K, V] RxMap::assert_mutable(self : RxMap[K, V]) -> Unit {
  if self.read_only {
    abort("Cannot mutate read-only derived RxMap")
  }
}

///|
fn[K : Hash + Eq, V] RxMap::alloc_key_sig(
  self : RxMap[K, V],
  key : K,
) -> @core.SignalId? {
  self.rt.untrack(fn() {
    self.own_scope.with_scope(fn() {
      match self.rt.current_scope() {
        Some(_) => {
          let sig = self.rt.create_custom_signal()
          self.key_sigs.val.set(key, sig)
          Some(sig)
        }
        None => None
      }
    })
  })
}

///|
fn[K : Hash + Eq, V] RxMap::track_key(self : RxMap[K, V], key : K) -> Unit {
  if self.rt.is_tracking() && self.is_alive() {
    let sig = match self.key_sigs.val.get(key) {
      Some(existing) =>
        if self.rt.is_signal_alive(existing) {
          Some(existing)
        } else {
          self.alloc_key_sig(key)
        }
      None => self.alloc_key_sig(key)
    }
    match sig {
      Some(s) => self.rt.track_signal(s)
      None => ()
    }
  }
}

///|
fn[K : Hash + Eq, V] RxMap::notify_key(self : RxMap[K, V], key : K) -> Unit {
  match self.key_sigs.val.get(key) {
    Some(sig) => if self.rt.is_signal_alive(sig) { self.rt.notify_signal(sig) }
    None => ()
  }
}

///|
fn[K, V] RxMap::sync_size(self : RxMap[K, V]) -> Unit {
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
/// Reads the value associated with `key` with fine-grained per-key tracking.
///
/// Outside a tracking context (or when disposed), no per-key signal slot is
/// allocated. Inside a tracking context, lazily allocates and tracks a
/// dedicated signal owned by this map's `OwnerScope` (including for keys not
/// yet present in the map, waking precisely when `key` is later added).
pub fn[K : Hash + Eq, V] RxMap::get(self : RxMap[K, V], key : K) -> V? {
  self.track_key(key)
  self.data.get(key)
}

///|
/// Returns whether `key` is present in this map with fine-grained per-key
/// tracking. Shares the per-key signal with `get(key)` and allocates nothing
/// outside a tracking context.
pub fn[K : Hash + Eq, V] RxMap::has(self : RxMap[K, V], key : K) -> Bool {
  self.track_key(key)
  self.data.contains(key)
}

///|
/// Returns a defensive snapshot of all `(key, value)` pairs in insertion order,
/// tracking only the coarse iteration signal (never allocating per-key signal
/// slots).
pub fn[K, V] RxMap::to_array(self : RxMap[K, V]) -> Array[(K, V)] {
  if self.rt.is_tracking() && self.is_alive() {
    self.rt.track_signal(self.iterate_sig)
  }
  self.peek_entries()
}

///|
/// Iterates over a defensive snapshot of all `(key, value)` pairs in insertion
/// order, tracking only the coarse iteration signal (never allocating per-key
/// signal slots).
pub fn[K, V] RxMap::each(self : RxMap[K, V], f : (K, V) -> Unit) -> Unit {
  if self.rt.is_tracking() && self.is_alive() {
    self.rt.track_signal(self.iterate_sig)
  }
  let snapshot = self.peek_entries()
  for i = 0; i < snapshot.length(); i = i + 1 {
    let (k, v) = snapshot[i]
    f(k, v)
  }
}

///|
/// Reads the value for `key` without tracking or allocating per-key signals.
pub fn[K : Hash + Eq, V] RxMap::peek_get(self : RxMap[K, V], key : K) -> V? {
  self.data.get(key)
}

///|
/// Checks key membership without tracking or allocating per-key signals.
pub fn[K : Hash + Eq, V] RxMap::peek_has(self : RxMap[K, V], key : K) -> Bool {
  self.data.contains(key)
}

///|
/// Returns the current entry count without tracking or allocating `size()`.
pub fn[K, V] RxMap::peek_size(self : RxMap[K, V]) -> Int32 {
  self.data.length()
}

///|
/// Returns a defensive array of all keys in insertion order without tracking.
pub fn[K, V] RxMap::peek_keys(self : RxMap[K, V]) -> Array[K] {
  let out : Array[K] = Array(capacity=self.data.length())
  self.data.each(fn(k, _v) { out.push(k) })
  out
}

///|
/// Returns a defensive array of all values in insertion order without tracking.
pub fn[K, V] RxMap::peek_values(self : RxMap[K, V]) -> Array[V] {
  let out : Array[V] = Array(capacity=self.data.length())
  self.data.each(fn(_k, v) { out.push(v) })
  out
}

///|
/// Returns a defensive array of all `(key, value)` pairs in insertion order
/// without tracking.
pub fn[K, V] RxMap::peek_entries(self : RxMap[K, V]) -> Array[(K, V)] {
  let out : Array[(K, V)] = Array(capacity=self.data.length())
  self.data.each(fn(k, v) { out.push((k, v)) })
  out
}

///|
/// Subscribes `handler` to batched `MapPatch[K, V]` notifications emitted by
/// this map. Attached to the caller's active `OwnerScope` and individually
/// disposable via the returned `@patch.PatchSubscription`.
pub fn[K, V] RxMap::on_change(
  self : RxMap[K, V],
  scheduler? : &@core.Scheduler,
  handler : (Array[@patch.MapPatch[K, V]]) -> Unit,
) -> @patch.PatchSubscription {
  self.patch_channel.on_patch(scheduler?, handler)
}

///|
fn[K, V] RxMap::has_patch_observers(self : RxMap[K, V]) -> Bool {
  self.patch_channel.subscriber_count() > 0 ||
  self.rt.has_subscribers(self.patch_channel.signal_id())
}

///|
fn[K : Hash + Eq, V] RxMap::set_unchecked(
  self : RxMap[K, V],
  key : K,
  value : V,
) -> Unit {
  if !self.is_alive() {
    return
  }
  match self.data.get(key) {
    Some(old_value) => {
      if (self.eq)(old_value, value) {
        return
      }
      self.data.set(key, value)
      let has_iter = self.rt.has_subscribers(self.iterate_sig)
      let has_patch = self.has_patch_observers()
      if !has_iter && !has_patch {
        if !self.key_sigs.val.is_empty() {
          self.notify_key(key)
        }
        return
      }
      self.rt.enter_batch()
      if has_iter {
        self.rt.notify_signal(self.iterate_sig)
      }
      if !self.key_sigs.val.is_empty() {
        self.notify_key(key)
      }
      if has_patch {
        self.patch_channel.emit(
          @patch.MapPatch::Update(key~, old_value~, new_value=value),
        )
      }
      self.rt.exit_batch()
    }
    None => {
      self.data.set(key, value)
      let has_size = self.size_atom.val is Some(_)
      let has_iter = self.rt.has_subscribers(self.iterate_sig)
      let has_keys = !self.key_sigs.val.is_empty()
      let has_patch = self.has_patch_observers()
      if !has_size && !has_iter && !has_keys && !has_patch {
        return
      }
      if !has_size && !has_iter && !has_keys {
        self.patch_channel.emit(@patch.MapPatch::Add(key~, value~))
        return
      }
      self.rt.enter_batch()
      if has_size {
        self.sync_size()
      }
      if has_iter {
        self.rt.notify_signal(self.iterate_sig)
      }
      if has_keys {
        self.notify_key(key)
      }
      if has_patch {
        self.patch_channel.emit(@patch.MapPatch::Add(key~, value~))
      }
      self.rt.exit_batch()
    }
  }
}

///|
fn[K : Hash + Eq, V] RxMap::delete_unchecked(
  self : RxMap[K, V],
  key : K,
) -> Unit {
  if !self.is_alive() {
    return
  }
  match self.data.get(key) {
    Some(old_value) => {
      self.data.remove(key)
      if self.data.is_empty() {
        self.data = Map([])
      }
      let has_size = self.size_atom.val is Some(_)
      let has_iter = self.rt.has_subscribers(self.iterate_sig)
      let has_keys = !self.key_sigs.val.is_empty()
      let has_patch = self.has_patch_observers()
      if !has_size && !has_iter && !has_keys && !has_patch {
        return
      }
      if !has_size && !has_iter && !has_keys {
        self.patch_channel.emit(@patch.MapPatch::Delete(key~, old_value~))
        return
      }
      self.rt.enter_batch()
      if has_size {
        self.sync_size()
      }
      if has_iter {
        self.rt.notify_signal(self.iterate_sig)
      }
      if has_keys {
        self.notify_key(key)
      }
      if has_patch {
        self.patch_channel.emit(@patch.MapPatch::Delete(key~, old_value~))
      }
      self.rt.exit_batch()
    }
    None => ()
  }
}

///|
fn[K : Hash + Eq, V] RxMap::clear_unchecked(self : RxMap[K, V]) -> Unit {
  if !self.is_alive() || self.data.is_empty() {
    return
  }
  self.rt.batch(fn() {
    let deleted = self.peek_entries()
    self.data = Map([])
    self.sync_size()
    self.rt.notify_signal(self.iterate_sig)
    if !self.key_sigs.val.is_empty() {
      for i = 0; i < deleted.length(); i = i + 1 {
        self.notify_key(deleted[i].0)
      }
    }
    self.patch_channel.emit(@patch.MapPatch::Clear(deleted~))
  })
}

///|
fn[K : Hash + Eq, V] RxMap::replace_unchecked(
  self : RxMap[K, V],
  entries : Array[(K, V)],
) -> Unit {
  if !self.is_alive() {
    return
  }
  let dedup : Map[K, V] = Map([])
  for i = 0; i < entries.length(); i = i + 1 {
    let (k, v) = entries[i]
    dedup.set(k, v)
  }
  let added : Array[(K, V)] = []
  let updated : Array[(K, V, V)] = []
  let deleted : Array[(K, V)] = []
  dedup.each(fn(k, next_v) {
    match self.data.get(k) {
      Some(old_v) =>
        if !(self.eq)(old_v, next_v) {
          updated.push((k, old_v, next_v))
        }
      None => added.push((k, next_v))
    }
  })
  self.data.each(fn(k, old_v) {
    if !dedup.contains(k) {
      deleted.push((k, old_v))
    }
  })
  if added.is_empty() && updated.is_empty() && deleted.is_empty() {
    return
  }
  self.rt.batch(fn() {
    for i = 0; i < updated.length(); i = i + 1 {
      let (k, _old_v, next_v) = updated[i]
      self.data.set(k, next_v)
    }
    for i = 0; i < deleted.length(); i = i + 1 {
      self.data.remove(deleted[i].0)
    }
    for i = 0; i < added.length(); i = i + 1 {
      let (k, next_v) = added[i]
      self.data.set(k, next_v)
    }
    if self.data.is_empty() {
      self.data = Map([])
    }
    self.sync_size()
    self.rt.notify_signal(self.iterate_sig)
    if !self.key_sigs.val.is_empty() {
      for i = 0; i < updated.length(); i = i + 1 {
        self.notify_key(updated[i].0)
      }
      for i = 0; i < deleted.length(); i = i + 1 {
        self.notify_key(deleted[i].0)
      }
      for i = 0; i < added.length(); i = i + 1 {
        self.notify_key(added[i].0)
      }
    }
    self.patch_channel.emit(
      @patch.MapPatch::Replace(added~, updated~, deleted~),
    )
  })
}

///|
/// Inserts or updates `key` with `value` inside a `batch`. Short-circuits when
/// `key` already holds a value equal under this map's equality predicate.
/// Emits `MapPatch::Add` for new keys or `MapPatch::Update` for modified keys.
pub fn[K : Hash + Eq, V] RxMap::set(
  self : RxMap[K, V],
  key : K,
  value : V,
) -> Unit {
  self.assert_mutable()
  self.set_unchecked(key, value)
}

///|
/// Removes `key` if present inside a `batch`, emitting `MapPatch::Delete`.
/// Short-circuits as a no-op when `key` is absent or the map is disposed.
pub fn[K : Hash + Eq, V] RxMap::delete(self : RxMap[K, V], key : K) -> Unit {
  self.assert_mutable()
  self.delete_unchecked(key)
}

///|
/// Removes all entries inside a `batch`, emitting `MapPatch::Clear`.
/// Short-circuits as a no-op when already empty or disposed.
pub fn[K : Hash + Eq, V] RxMap::clear(self : RxMap[K, V]) -> Unit {
  self.assert_mutable()
  self.clear_unchecked()
}

///|
/// Replaces the map's contents with `entries` (deduplicated last-wins) inside a
/// `batch`, preserving the relative order of retained keys, appending newly
/// added keys in order, notifying only affected keys and `iterate_sig`, and
/// emitting `MapPatch::Replace`. Short-circuits when there is no effective diff.
pub fn[K : Hash + Eq, V] RxMap::replace(
  self : RxMap[K, V],
  entries : Array[(K, V)],
) -> Unit {
  self.assert_mutable()
  self.replace_unchecked(entries)
}
