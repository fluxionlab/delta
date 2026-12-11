///|
/// Reactive ordered list container (`RxList[T]`) supporting fine-grained
/// per-index tracking, lazy scope-owned `length()`, structured `ListPatch[T]`
/// emission on `PatchChannel`, and append/clear fast paths when no index
/// slots are explicitly watched.
///
/// All reactive resources (`iterate_sig`, `patch_channel`, lazily allocated
/// `index_sigs`, and `length_atom`) are owned by `own_scope`, ensuring
/// deterministic, cycle-free teardown under Perceus reference counting.
pub struct RxList[T] {
  priv rt : @core.Runtime
  priv own_scope : @core.OwnerScope
  priv mut data : Array[T]
  priv iterate_sig : @core.SignalId
  priv patch_channel : @patch.PatchChannel[@patch.ListPatch[T]]
  priv index_sigs : Map[Int32, @core.SignalId]
  priv length_atom : Ref[@core.Atom[Int32]?]
  priv read_only : Bool
  priv alive : Ref[Bool]
  priv force_recompute_fn : Ref[(() -> Unit)?]
}

///|
/// Internal constructor shared by mutable constructors and (in M-02-S2)
/// derived read-only list constructors.
fn[T] RxList::new_internal(
  rt : @core.Runtime,
  initial : Array[T],
  read_only : Bool,
) -> RxList[T] {
  let own_scope = rt.create_scope()
  let data = initial.copy()
  let (iterate_sig, patch_channel) = own_scope.with_scope(fn() {
    let sig = rt.create_custom_signal()
    let ch : @patch.PatchChannel[@patch.ListPatch[T]] = @patch.PatchChannel::new(
      rt,
    )
    (sig, ch)
  })
  let index_sigs : Map[Int32, @core.SignalId] = Map([])
  let length_atom : Ref[@core.Atom[Int32]?] = Ref(None)
  let force_recompute_fn : Ref[(() -> Unit)?] = Ref(None)
  let alive = Ref(true)
  own_scope.on_cleanup(fn() {
    alive.val = false
    index_sigs.clear()
    length_atom.val = None
    force_recompute_fn.val = None
  })
  {
    rt,
    own_scope,
    data,
    iterate_sig,
    patch_channel,
    index_sigs,
    length_atom,
    read_only,
    alive,
    force_recompute_fn,
  }
}

///|
/// Creates a mutable `RxList[T]` initialized with a defensive copy of
/// `initial`, attached to the currently active non-paused `OwnerScope` (or
/// detached under `without_owner` / `pause_collect_child`).
pub fn[T] RxList::new(rt : @core.Runtime, initial : Array[T]) -> RxList[T] {
  RxList::new_internal(rt, initial, false)
}

///|
/// Creates an empty mutable `RxList[T]`.
pub fn[T] RxList::empty(rt : @core.Runtime) -> RxList[T] {
  RxList::new_internal(rt, [], false)
}

///|
/// Returns the `@core.Runtime` owning this list.
pub fn[T] RxList::runtime(self : RxList[T]) -> @core.Runtime {
  self.rt
}

///|
/// Returns the `OwnerScope` owning this list's reactive resources.
pub fn[T] RxList::scope(self : RxList[T]) -> @core.OwnerScope {
  self.own_scope
}

///|
/// Returns the typed `PatchChannel[ListPatch[T]]` emitting structured patches
/// for every effective mutation on this list.
pub fn[T] RxList::patch_channel(
  self : RxList[T],
) -> @patch.PatchChannel[@patch.ListPatch[T]] {
  self.patch_channel
}

///|
/// Returns `true` if this list is a read-only derived list.
pub fn[T] RxList::is_readonly(self : RxList[T]) -> Bool {
  self.read_only
}

///|
/// Returns `true` if this list has not been disposed.
pub fn[T] RxList::is_alive(self : RxList[T]) -> Bool {
  self.alive.val
}

///|
/// Idempotently disposes this list, releasing its `OwnerScope`, backing
/// signals, `PatchChannel`, `length` atom, and all per-index signals.
pub fn[T] RxList::dispose(self : RxList[T]) -> Unit {
  self.own_scope.dispose()
}

///|
fn[T] RxList::assert_mutable(self : RxList[T]) -> Unit {
  if self.read_only {
    abort("Cannot mutate read-only derived RxList")
  }
}

///|
fn[T] RxList::alloc_index_sig(
  self : RxList[T],
  index : Int32,
) -> @core.SignalId? {
  self.own_scope.with_scope(fn() {
    match self.rt.current_scope() {
      Some(_) => {
        let sig = self.rt.create_custom_signal()
        self.index_sigs.set(index, sig)
        Some(sig)
      }
      None => None
    }
  })
}

///|
fn[T] RxList::sync_length(self : RxList[T]) -> Unit {
  match self.length_atom.val {
    Some(atom) => atom.set(self.data.length())
    None => ()
  }
}

///|
fn[T] RxList::notify_index_range(
  self : RxList[T],
  start : Int32,
  end_exclusive : Int32,
) -> Unit {
  if self.index_sigs.is_empty() || start >= end_exclusive {
    return
  }
  let span = end_exclusive - start
  if self.index_sigs.length() < span {
    self.index_sigs.each(fn(idx, sig) {
      if idx >= start && idx < end_exclusive && self.rt.is_signal_alive(sig) {
        self.rt.notify_signal(sig)
      }
    })
  } else {
    for i = start; i < end_exclusive; i = i + 1 {
      match self.index_sigs.get(i) {
        Some(sig) =>
          if self.rt.is_signal_alive(sig) {
            self.rt.notify_signal(sig)
          }
        None => ()
      }
    }
  }
}

///|
fn[T] RxList::notify_index(self : RxList[T], index : Int32) -> Unit {
  match self.index_sigs.get(index) {
    Some(sig) => if self.rt.is_signal_alive(sig) { self.rt.notify_signal(sig) }
    None => ()
  }
}

///|
/// Reads the element at `index` with fine-grained per-index tracking.
///
/// Outside a tracking context (or when `index < 0` or disposed), no per-index
/// signal slot is allocated. Inside a tracking context with `index >= 0`
/// (including out-of-bounds indices `index >= len`), lazily allocates and
/// tracks a dedicated signal owned by this list's `OwnerScope`.
pub fn[T] RxList::at(self : RxList[T], index : Int32) -> T? {
  if index >= 0 && self.rt.is_tracking() && self.is_alive() {
    let sig = match self.index_sigs.get(index) {
      Some(existing) =>
        if self.rt.is_signal_alive(existing) {
          Some(existing)
        } else {
          self.alloc_index_sig(index)
        }
      None => self.alloc_index_sig(index)
    }
    match sig {
      Some(s) => self.rt.track_signal(s)
      None => ()
    }
  }
  self.peek_at(index)
}

///|
/// Returns a reactive `@core.Atom[Int32]` reflecting this list's length.
///
/// Lazily created on first access inside this list's own `OwnerScope` (never
/// owned by a caller's transient `autorun` or `Computed` evaluation scope).
/// When called on a disposed list, returns a fixed atom without allocating any
/// Arena slot.
pub fn[T] RxList::length(self : RxList[T]) -> @core.Atom[Int32] {
  match self.length_atom.val {
    Some(atom) => return atom
    None => ()
  }
  if !self.is_alive() {
    return @core.Atom::fixed(self.data.length())
  }
  self.own_scope.with_scope(fn() {
    match self.rt.current_scope() {
      Some(_) => {
        let atom = @core.Atom::new(self.rt, self.data.length())
        self.length_atom.val = Some(atom)
        atom
      }
      None => @core.Atom::fixed(self.data.length())
    }
  })
}

///|
/// Returns a defensive array snapshot of all elements, tracking the list's
/// coarse iteration signal (without allocating per-index signal slots).
pub fn[T] RxList::to_array(self : RxList[T]) -> Array[T] {
  if self.rt.is_tracking() && self.is_alive() {
    self.rt.track_signal(self.iterate_sig)
  }
  self.data.copy()
}

///|
/// Iterates over a defensive snapshot of all `(item, index)` pairs, tracking
/// only the list's coarse iteration signal (without allocating per-index
/// signal slots).
pub fn[T] RxList::each(self : RxList[T], f : (T, Int32) -> Unit) -> Unit {
  if self.rt.is_tracking() && self.is_alive() {
    self.rt.track_signal(self.iterate_sig)
  }
  let snapshot = self.data.copy()
  for i = 0; i < snapshot.length(); i = i + 1 {
    f(snapshot[i], i)
  }
}

///|
/// Reads the element at `index` without tracking or allocating index signals.
pub fn[T] RxList::peek_at(self : RxList[T], index : Int32) -> T? {
  if index < 0 || index >= self.data.length() {
    None
  } else {
    Some(self.data[index])
  }
}

///|
/// Returns the current list length without tracking or allocating `length()`.
pub fn[T] RxList::peek_length(self : RxList[T]) -> Int32 {
  self.data.length()
}

///|
/// Folds over all current elements without tracking or copying the backing array.
#locals(f)
pub fn[T, U] RxList::peek_fold(
  self : RxList[T],
  initial : U,
  f : (U, T, Int32) -> U,
) -> U {
  let mut acc = initial
  let data = self.data
  for i, v in data {
    acc = f(acc, v, i)
  }
  acc
}

///|
/// Iterates over all current elements in order without tracking or copying the
/// backing array.
#locals(f)
pub fn[T] RxList::peek_for_each(self : RxList[T], f : (T) -> Unit) -> Unit {
  let data = self.data
  for v in data {
    f(v)
  }
}

///|
/// Iterates over all current `(index, item)` pairs in order without tracking
/// or copying the backing array.
#locals(f)
pub fn[T] RxList::peek_for_eachi(
  self : RxList[T],
  f : (Int32, T) -> Unit,
) -> Unit {
  let data = self.data
  for i, v in data {
    f(i, v)
  }
}

///|
/// Returns a defensive snapshot of all elements without tracking.
pub fn[T] RxList::peek_array(self : RxList[T]) -> Array[T] {
  self.data.copy()
}

///|
/// Subscribes `handler` to batched `ListPatch[T]` notifications emitted by
/// this list. Attached to the caller's active `OwnerScope` and individually
/// disposable via the returned `@patch.PatchSubscription`.
pub fn[T] RxList::on_change(
  self : RxList[T],
  scheduler? : &@core.Scheduler,
  handler : (Array[@patch.ListPatch[T]]) -> Unit,
) -> @patch.PatchSubscription {
  self.patch_channel.on_patch(scheduler?, handler)
}

///|
fn[T] RxList::has_patch_observers(self : RxList[T]) -> Bool {
  self.patch_channel.subscriber_count() > 0 ||
  self.rt.has_subscribers(self.patch_channel.signal_id())
}

///|
fn[T] RxList::push_unchecked(self : RxList[T], item : T) -> Unit {
  if !self.is_alive() {
    return
  }
  let start = self.data.length()
  self.data.push(item)
  let has_len = self.length_atom.val is Some(_)
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_len && !has_iter && !has_idx && !has_patch {
    return
  }
  if !has_len && !has_iter && !has_idx {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start~, delete_count=0, deleted=[], inserted=[
        item,
      ]),
    )
    return
  }
  self.rt.enter_batch()
  if has_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_index(start)
  }
  if has_patch {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start~, delete_count=0, deleted=[], inserted=[
        item,
      ]),
    )
  }
  self.rt.exit_batch()
}

///|
fn[T] RxList::push_all_unchecked(self : RxList[T], items : Array[T]) -> Unit {
  if !self.is_alive() || items.is_empty() {
    return
  }
  let start = self.data.length()
  if start == 0 && self.data.capacity() == 0 {
    self.data = items.copy()
  } else {
    self.data.append(items)
  }
  let has_len = self.length_atom.val is Some(_)
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_len && !has_iter && !has_idx && !has_patch {
    return
  }
  if !has_len && !has_iter && !has_idx {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(
        start~,
        delete_count=0,
        deleted=[],
        inserted=items.copy(),
      ),
    )
    return
  }
  self.rt.enter_batch()
  if has_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_index_range(start, self.data.length())
  }
  if has_patch {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(
        start~,
        delete_count=0,
        deleted=[],
        inserted=items.copy(),
      ),
    )
  }
  self.rt.exit_batch()
}

///|
fn[T] RxList::splice_unchecked(
  self : RxList[T],
  start : Int32,
  delete_count : Int32,
  inserted : Array[T],
) -> Array[T] {
  if !self.is_alive() {
    return []
  }
  let origin_len = self.data.length()
  let norm_start = if start < 0 {
    let shifted = origin_len + start
    if shifted < 0 {
      0
    } else {
      shifted
    }
  } else if start > origin_len {
    origin_len
  } else {
    start
  }
  let max_delete = origin_len - norm_start
  let norm_delete = if delete_count <= 0 {
    0
  } else if delete_count > max_delete {
    max_delete
  } else {
    delete_count
  }
  let ins_len = inserted.length()
  if norm_delete == 0 && ins_len == 0 {
    return []
  }
  let is_pure_append = norm_start == origin_len && norm_delete == 0
  let is_pure_clear = norm_start == 0 &&
    norm_delete == origin_len &&
    ins_len == 0
  let deleted : Array[T] = if is_pure_append {
    if origin_len == 0 && self.data.capacity() == 0 {
      self.data = inserted.copy()
    } else {
      self.data.append(inserted)
    }
    []
  } else if is_pure_clear {
    let old = self.data
    self.data = []
    old
  } else if norm_delete == 1 && ins_len == 0 {
    [remove_scrubbed(self.data, norm_start)]
  } else if norm_delete == 0 && ins_len == 1 {
    self.data.insert(norm_start, inserted[0])
    []
  } else if ins_len == 0 && origin_len - norm_start >= 2 * norm_delete {
    // The tail shifted down covers every deleted slot, so the vacated slots
    // only hold copies of survivors.
    let del = self.data.drain(norm_start, norm_start + norm_delete)
    bound_unused_capacity(self.data)
    del
  } else if ins_len == 0 {
    let tail_start = norm_start + norm_delete
    let new_len = origin_len - norm_delete
    let del = self.data[norm_start:tail_start].to_owned()
    if tail_start < origin_len {
      self.data[tail_start:origin_len].blit_to(self.data, dst_offset=norm_start)
    }
    truncate_scrubbed(
      self.data,
      new_len,
      if new_len > norm_start {
        new_len
      } else {
        norm_start
      },
      tail_start,
    )
    del
  } else {
    let del : Array[T] = if norm_delete == 0 {
      []
    } else {
      self.data[norm_start:norm_start + norm_delete].to_owned()
    }
    if norm_delete == ins_len {
      inserted[:].blit_to(self.data, dst_offset=norm_start)
    } else {
      let tail_start = norm_start + norm_delete
      let tail_len = origin_len - tail_start
      let new_len = origin_len - norm_delete + ins_len
      if new_len > origin_len {
        self.data.resize(new_len, inserted[0])
        if tail_len > 0 {
          self.data[tail_start:origin_len].blit_to(
            self.data,
            dst_offset=norm_start + ins_len,
          )
        }
        inserted[:].blit_to(self.data, dst_offset=norm_start)
      } else {
        inserted[:].blit_to(self.data, dst_offset=norm_start)
        if tail_len > 0 {
          self.data[tail_start:origin_len].blit_to(
            self.data,
            dst_offset=norm_start + ins_len,
          )
        }
        // `new_len > norm_start` here, since `ins_len > 0`.
        truncate_scrubbed(self.data, new_len, new_len, tail_start)
      }
    }
    del
  }
  let new_len = self.data.length()
  let need_len = self.length_atom.val is Some(_) && new_len != origin_len
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !need_len && !has_iter && !has_idx && !has_patch {
    return deleted
  }
  if !need_len && !has_iter && !has_idx {
    let patch_deleted : Array[T] = if norm_delete == 0 {
      []
    } else if norm_delete == 1 {
      [deleted[0]]
    } else {
      deleted.copy()
    }
    let patch_inserted : Array[T] = if ins_len == 0 {
      []
    } else {
      inserted.copy()
    }
    self.patch_channel.emit(
      @patch.ListPatch::Splice(
        start=norm_start,
        delete_count=norm_delete,
        deleted=patch_deleted,
        inserted=patch_inserted,
      ),
    )
    return deleted
  }
  self.rt.enter_batch()
  if need_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    if new_len == origin_len {
      self.notify_index_range(norm_start, norm_start + ins_len)
    } else {
      let end_idx = if origin_len > new_len { origin_len } else { new_len }
      self.notify_index_range(norm_start, end_idx)
    }
  }
  if has_patch {
    let patch_deleted : Array[T] = if norm_delete == 0 {
      []
    } else if norm_delete == 1 {
      [deleted[0]]
    } else {
      deleted.copy()
    }
    let patch_inserted : Array[T] = if ins_len == 0 {
      []
    } else {
      inserted.copy()
    }
    self.patch_channel.emit(
      @patch.ListPatch::Splice(
        start=norm_start,
        delete_count=norm_delete,
        deleted=patch_deleted,
        inserted=patch_inserted,
      ),
    )
  }
  self.rt.exit_batch()
  deleted
}

///|
fn[T] RxList::pop_unchecked(self : RxList[T]) -> T? {
  if !self.is_alive() || self.data.is_empty() {
    return None
  }
  let start = self.data.length() - 1
  let item = if start == 0 {
    let only = self.data[0]
    self.data = []
    only
  } else {
    pop_scrubbed(self.data)
  }
  let has_len = self.length_atom.val is Some(_)
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_len && !has_iter && !has_idx && !has_patch {
    return Some(item)
  }
  if !has_len && !has_iter && !has_idx {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start~, delete_count=1, deleted=[item], inserted=[]),
    )
    return Some(item)
  }
  self.rt.enter_batch()
  if has_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_index(start)
  }
  if has_patch {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start~, delete_count=1, deleted=[item], inserted=[]),
    )
  }
  self.rt.exit_batch()
  Some(item)
}

///|
fn[T] RxList::shift_unchecked(self : RxList[T]) -> T? {
  if !self.is_alive() || self.data.is_empty() {
    return None
  }
  let origin_len = self.data.length()
  let item = if origin_len == 1 {
    let only = self.data[0]
    self.data = []
    only
  } else {
    let first = self.data.remove(0)
    bound_unused_capacity(self.data)
    first
  }
  let has_len = self.length_atom.val is Some(_)
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_len && !has_iter && !has_idx && !has_patch {
    return Some(item)
  }
  if !has_len && !has_iter && !has_idx {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start=0, delete_count=1, deleted=[item], inserted=[]),
    )
    return Some(item)
  }
  self.rt.enter_batch()
  if has_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_index_range(0, origin_len)
  }
  if has_patch {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start=0, delete_count=1, deleted=[item], inserted=[]),
    )
  }
  self.rt.exit_batch()
  Some(item)
}

///|
fn[T] RxList::unshift_unchecked(self : RxList[T], item : T) -> Unit {
  if !self.is_alive() {
    return
  }
  self.data.insert(0, item)
  let new_len = self.data.length()
  let has_len = self.length_atom.val is Some(_)
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_len && !has_iter && !has_idx && !has_patch {
    return
  }
  if !has_len && !has_iter && !has_idx {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start=0, delete_count=0, deleted=[], inserted=[
        item,
      ]),
    )
    return
  }
  self.rt.enter_batch()
  if has_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_index_range(0, new_len)
  }
  if has_patch {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start=0, delete_count=0, deleted=[], inserted=[
        item,
      ]),
    )
  }
  self.rt.exit_batch()
}

///|
fn[T] RxList::unshift_all_unchecked(self : RxList[T], items : Array[T]) -> Unit {
  if !self.is_alive() || items.is_empty() {
    return
  }
  ignore(self.splice_unchecked(0, 0, items))
}

///|
fn[T] RxList::insert_at_unchecked(
  self : RxList[T],
  index : Int32,
  item : T,
) -> Unit {
  if !self.is_alive() {
    return
  }
  let origin_len = self.data.length()
  let norm_start = if index < 0 {
    0
  } else if index > origin_len {
    origin_len
  } else {
    index
  }
  self.data.insert(norm_start, item)
  let new_len = self.data.length()
  let has_len = self.length_atom.val is Some(_)
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_len && !has_iter && !has_idx && !has_patch {
    return
  }
  if !has_len && !has_iter && !has_idx {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start=norm_start, delete_count=0, deleted=[], inserted=[
        item,
      ]),
    )
    return
  }
  self.rt.enter_batch()
  if has_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_index_range(norm_start, new_len)
  }
  if has_patch {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start=norm_start, delete_count=0, deleted=[], inserted=[
        item,
      ]),
    )
  }
  self.rt.exit_batch()
}

///|
fn[T] RxList::remove_at_unchecked(self : RxList[T], index : Int32) -> Unit {
  if !self.is_alive() {
    return
  }
  let origin_len = self.data.length()
  if index < 0 || index >= origin_len {
    return
  }
  let removed = if origin_len == 1 {
    let only = self.data[0]
    self.data = []
    only
  } else {
    remove_scrubbed(self.data, index)
  }
  let has_len = self.length_atom.val is Some(_)
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_len && !has_iter && !has_idx && !has_patch {
    return
  }
  if !has_len && !has_iter && !has_idx {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start=index, delete_count=1, deleted=[removed], inserted=[]),
    )
    return
  }
  self.rt.enter_batch()
  if has_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_index_range(index, origin_len)
  }
  if has_patch {
    self.patch_channel.emit(
      @patch.ListPatch::Splice(start=index, delete_count=1, deleted=[removed], inserted=[]),
    )
  }
  self.rt.exit_batch()
}

///|
fn[T] RxList::set_unchecked(self : RxList[T], index : Int32, value : T) -> Unit {
  if !self.is_alive() {
    return
  }
  if index < 0 || index >= self.data.length() {
    abort("index out of range")
  }
  let old_value = self.data[index]
  self.data[index] = value
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_iter && !has_idx && !has_patch {
    return
  }
  if !has_iter && !has_idx {
    self.patch_channel.emit(
      @patch.ListPatch::SetAt(index~, old_value~, new_value=value),
    )
    return
  }
  self.rt.enter_batch()
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_index(index)
  }
  if has_patch {
    self.patch_channel.emit(
      @patch.ListPatch::SetAt(index~, old_value~, new_value=value),
    )
  }
  self.rt.exit_batch()
}

///|
fn[T] RxList::commit_patches_unchecked(
  self : RxList[T],
  new_data : Array[T],
  patches : Array[@patch.ListPatch[T]],
  first_changed_idx : Int32,
) -> Unit {
  if !self.is_alive() {
    return
  }
  let origin_len = self.data.length()
  let new_len = new_data.length()
  self.data = if new_len == 0 { [] } else { new_data }
  let need_len = self.length_atom.val is Some(_) && new_len != origin_len
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = !patches.is_empty() && self.has_patch_observers()
  if !need_len && !has_iter && !has_idx && !has_patch {
    return
  }
  if !need_len && !has_iter && !has_idx {
    if patches.length() == 1 {
      self.patch_channel.emit(patches[0])
    } else {
      self.patch_channel.emit_batch(patches)
    }
    return
  }
  self.rt.enter_batch()
  if need_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    let start_idx = if first_changed_idx < 0 { 0 } else { first_changed_idx }
    let end_idx = if origin_len > new_len { origin_len } else { new_len }
    self.notify_index_range(start_idx, end_idx)
  }
  if has_patch {
    for i = 0; i < patches.length(); i = i + 1 {
      self.patch_channel.emit(patches[i])
    }
  }
  self.rt.exit_batch()
}

///|
fn[T] RxList::replace_data_unchecked(
  self : RxList[T],
  items : Array[T],
) -> Unit {
  if !self.is_alive() {
    return
  }
  let old_len = self.data.length()
  let new_len = items.length()
  if old_len == 0 && new_len == 0 {
    return
  }
  let need_len = self.length_atom.val is Some(_) && new_len != old_len
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_patch {
    if new_len == 0 {
      self.data = []
    } else if self.data.capacity() >= new_len {
      // Overwrite the slots past the new length first, so the replaced
      // elements do not stay reachable from the reused buffer.
      for i = new_len; i < old_len; i = i + 1 {
        self.data[i] = items[0]
      }
      self.data.clear()
      self.data.append(items)
      bound_unused_capacity(self.data)
    } else {
      self.data = items.copy()
    }
    if !need_len && !has_iter && !has_idx {
      return
    }
    self.rt.enter_batch()
    if need_len {
      self.sync_length()
    }
    if has_iter {
      self.rt.notify_signal(self.iterate_sig)
    }
    if has_idx {
      let max_len = if old_len > new_len { old_len } else { new_len }
      self.notify_index_range(0, max_len)
    }
    self.rt.exit_batch()
    return
  }
  let old_items : Array[T] = if old_len == 0 {
    if new_len > 0 {
      if self.data.capacity() >= new_len {
        self.data.append(items)
      } else {
        self.data = items.copy()
      }
    }
    []
  } else {
    let prev = self.data
    self.data = items.copy()
    prev
  }
  let patch_new_items = items.copy()
  if !need_len && !has_iter && !has_idx {
    self.patch_channel.emit(
      @patch.ListPatch::ReplaceAll(old_items~, new_items=patch_new_items),
    )
    return
  }
  self.rt.enter_batch()
  if need_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    let max_len = if old_len > new_len { old_len } else { new_len }
    self.notify_index_range(0, max_len)
  }
  self.patch_channel.emit(
    @patch.ListPatch::ReplaceAll(old_items~, new_items=patch_new_items),
  )
  self.rt.exit_batch()
}

///|
fn[T] RxList::clear_unchecked(self : RxList[T]) -> Unit {
  if !self.is_alive() || self.data.is_empty() {
    return
  }
  let origin_len = self.data.length()
  let has_len = self.length_atom.val is Some(_)
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_patch {
    self.data = []
    if !has_len && !has_iter && !has_idx {
      return
    }
    self.rt.enter_batch()
    if has_len {
      self.sync_length()
    }
    if has_iter {
      self.rt.notify_signal(self.iterate_sig)
    }
    if has_idx {
      self.notify_index_range(0, origin_len)
    }
    self.rt.exit_batch()
    return
  }
  let deleted = self.data
  self.data = []
  if !has_len && !has_iter && !has_idx {
    self.patch_channel.emit(@patch.ListPatch::Clear(deleted~))
    return
  }
  self.rt.enter_batch()
  if has_len {
    self.sync_length()
  }
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_index_range(0, origin_len)
  }
  self.patch_channel.emit(@patch.ListPatch::Clear(deleted~))
  self.rt.exit_batch()
}

///|
fn validate_reorder_moves(moves : Array[(Int32, Int32)], len : Int32) -> Unit {
  let mlen = moves.length()
  if mlen == 0 {
    return
  }
  if mlen == 1 {
    let (old_idx, new_idx) = moves[0]
    if old_idx < 0 || old_idx >= len || new_idx < 0 || new_idx >= len {
      abort("reorder index out of range")
    }
    if old_idx != new_idx {
      abort("reorder moves must form a permutation")
    }
    return
  }
  if mlen == 2 {
    let (o0, n0) = moves[0]
    let (o1, n1) = moves[1]
    if o0 < 0 ||
      o0 >= len ||
      n0 < 0 ||
      n0 >= len ||
      o1 < 0 ||
      o1 >= len ||
      n1 < 0 ||
      n1 >= len {
      abort("reorder index out of range")
    }
    if o0 == o1 || n0 == n1 {
      abort("duplicate reorder index")
    }
    if !((n0 == o0 || n0 == o1) && (n1 == o0 || n1 == o1)) {
      abort("reorder moves must form a permutation")
    }
    return
  }
  let mut min_idx : Int32 = len
  let mut max_idx : Int32 = -1
  for i = 0; i < mlen; i = i + 1 {
    let (old_idx, new_idx) = moves[i]
    if old_idx < 0 || old_idx >= len || new_idx < 0 || new_idx >= len {
      abort("reorder index out of range")
    }
    let lo = if old_idx < new_idx { old_idx } else { new_idx }
    let hi = if old_idx > new_idx { old_idx } else { new_idx }
    if lo < min_idx {
      min_idx = lo
    }
    if hi > max_idx {
      max_idx = hi
    }
  }
  let span = max_idx - min_idx + 1
  // Bit 1: seen as old_idx; Bit 2: seen as new_idx. Zero hashing, zero Map growth.
  let flags : FixedArray[Int32] = FixedArray::make(span, 0)
  for i = 0; i < mlen; i = i + 1 {
    let (old_idx, new_idx) = moves[i]
    let oi = old_idx - min_idx
    let ni = new_idx - min_idx
    if (flags[oi] & 1) != 0 {
      abort("duplicate reorder index")
    }
    flags[oi] = flags[oi] | 1
    if (flags[ni] & 2) != 0 {
      abort("duplicate reorder index")
    }
    flags[ni] = flags[ni] | 2
  }
  for i = 0; i < mlen; i = i + 1 {
    let (_, new_idx) = moves[i]
    if (flags[new_idx - min_idx] & 1) == 0 {
      abort("reorder moves must form a permutation")
    }
  }
}

///|
fn[T] RxList::notify_reorder_indices(
  self : RxList[T],
  info : @patch.ReorderInfo,
) -> Unit {
  if self.index_sigs.is_empty() || info.moved_count == 0 {
    return
  }
  if info.is_canonical_reposition() {
    match info.affected_range {
      Some((lo, hi)) => self.notify_index_range(lo, hi + 1)
      None => ()
    }
  } else if info.is_canonical_swap() {
    match (info.start, info.new_start, info.limit) {
      (Some(start), Some(new_start), Some(limit)) => {
        self.notify_index_range(start, start + limit)
        self.notify_index_range(new_start, new_start + limit)
      }
      _ => ()
    }
  } else {
    info.for_each_moved_dest(fn(new_idx) { self.notify_index(new_idx) })
  }
}

///|
fn[T] RxList::reorder_with_info_trusted(
  self : RxList[T],
  info : @patch.ReorderInfo,
) -> Unit {
  info.apply_to_array(self.data)
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_iter && !has_idx && !has_patch {
    return
  }
  if !has_iter && !has_idx {
    self.patch_channel.emit(@patch.ListPatch::Reorder(info))
    return
  }
  self.rt.enter_batch()
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_reorder_indices(info)
  }
  if has_patch {
    self.patch_channel.emit(@patch.ListPatch::Reorder(info))
  }
  self.rt.exit_batch()
}

///|
fn[T] RxList::reorder_with_info_unchecked(
  self : RxList[T],
  info : @patch.ReorderInfo,
) -> Unit {
  if !self.is_alive() {
    return
  }
  let len = self.data.length()
  if info.is_canonical_reposition() {
    match (info.start, info.new_start, info.limit) {
      (Some(start), Some(new_start), Some(limit)) =>
        validate_block_range(start, new_start, limit, len)
      _ => validate_reorder_moves(info.moves(), len)
    }
  } else if info.is_canonical_swap() {
    match (info.start, info.new_start, info.limit) {
      (Some(start), Some(new_start), Some(limit)) => {
        validate_block_range(start, new_start, limit, len)
        let dist = if start > new_start {
          start - new_start
        } else {
          new_start - start
        }
        if limit > 1 && dist < limit {
          abort("swap ranges overlap")
        }
      }
      _ => validate_reorder_moves(info.moves(), len)
    }
  } else if info.is_permutation() {
    if info.permutation_length() > len {
      abort("reorder index out of range")
    }
  } else {
    validate_reorder_moves(info.moves(), len)
  }
  if info.moved_count == 0 {
    return
  }
  self.reorder_with_info_trusted(info)
}

///|
fn[T] RxList::reorder_unchecked(
  self : RxList[T],
  moves : Array[(Int32, Int32)],
) -> Unit {
  if !self.is_alive() {
    return
  }
  validate_reorder_moves(moves, self.data.length())
  let mut any_moved = false
  for i = 0; i < moves.length(); i = i + 1 {
    let (old_idx, new_idx) = moves[i]
    if old_idx != new_idx {
      any_moved = true
      break
    }
  }
  if !any_moved {
    return
  }
  let info = @patch.ReorderInfo::from_moves(Reorder, moves)
  self.reorder_with_info_trusted(info)
}

///|
/// Overflow-free range validation shared by `reposition_unchecked` and
/// `swap_unchecked`. Uses `limit > len - start` after bounding `0 <= start < len`
/// so arbitrary `Int32` inputs (including `2147483647`) can never wrap around.
fn validate_block_range(
  start : Int32,
  new_start : Int32,
  limit : Int32,
  len : Int32,
) -> Unit {
  if start < 0 || limit <= 0 || start >= len || limit > len - start {
    abort("start index out of range")
  }
  if new_start < 0 || new_start >= len || limit > len - new_start {
    abort("newStart index out of range")
  }
}

///|
fn[T] shift_block_in_place(
  data : Array[T],
  start : Int32,
  new_start : Int32,
  limit : Int32,
) -> Unit {
  if limit == 1 {
    let moved = data[start]
    if new_start < start {
      for i = start; i > new_start; i = i - 1 {
        data[i] = data[i - 1]
      }
    } else {
      for i = start; i < new_start; i = i + 1 {
        data[i] = data[i + 1]
      }
    }
    data[new_start] = moved
    return
  }
  let dist = if new_start < start {
    start - new_start
  } else {
    new_start - start
  }
  if dist == 1 {
    if new_start < start {
      let saved = data[new_start]
      for i = 0; i < limit; i = i + 1 {
        data[new_start + i] = data[start + i]
      }
      data[new_start + limit] = saved
    } else {
      let saved = data[start + limit]
      for i = limit - 1; i >= 0; i = i - 1 {
        data[new_start + i] = data[start + i]
      }
      data[start] = saved
    }
  } else if limit <= dist {
    let buf : Array[T] = Array(capacity=limit)
    for i = 0; i < limit; i = i + 1 {
      buf.push(data[start + i])
    }
    if new_start < start {
      for i = start - 1; i >= new_start; i = i - 1 {
        data[i + limit] = data[i]
      }
    } else {
      for i = start + limit; i < new_start + limit; i = i + 1 {
        data[i - limit] = data[i]
      }
    }
    for i = 0; i < limit; i = i + 1 {
      data[new_start + i] = buf[i]
    }
  } else {
    let buf : Array[T] = Array(capacity=dist)
    if new_start < start {
      for i = new_start; i < start; i = i + 1 {
        buf.push(data[i])
      }
      for i = 0; i < limit; i = i + 1 {
        data[new_start + i] = data[start + i]
      }
      for i = 0; i < dist; i = i + 1 {
        data[new_start + limit + i] = buf[i]
      }
    } else {
      for i = start + limit; i < new_start + limit; i = i + 1 {
        buf.push(data[i])
      }
      for i = limit - 1; i >= 0; i = i - 1 {
        data[new_start + i] = data[start + i]
      }
      for i = 0; i < dist; i = i + 1 {
        data[start + i] = buf[i]
      }
    }
  }
}

///|
fn[T] RxList::reposition_unchecked(
  self : RxList[T],
  start : Int32,
  new_start : Int32,
  limit : Int32,
) -> Unit {
  if !self.is_alive() {
    return
  }
  validate_block_range(start, new_start, limit, self.data.length())
  if start == new_start {
    return
  }
  shift_block_in_place(self.data, start, new_start, limit)
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_iter && !has_idx && !has_patch {
    return
  }
  if !has_iter && !has_idx {
    let info = @patch.ReorderInfo::from_reposition(start, new_start, limit)
    self.patch_channel.emit(@patch.ListPatch::Reorder(info))
    return
  }
  self.rt.enter_batch()
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    let lo = if start < new_start { start } else { new_start }
    let hi_start = if start > new_start { start } else { new_start }
    self.notify_index_range(lo, hi_start + limit)
  }
  if has_patch {
    let info = @patch.ReorderInfo::from_reposition(start, new_start, limit)
    self.patch_channel.emit(@patch.ListPatch::Reorder(info))
  }
  self.rt.exit_batch()
}

///|
fn[T] RxList::swap_unchecked(
  self : RxList[T],
  start : Int32,
  new_start : Int32,
  limit : Int32,
) -> Unit {
  if !self.is_alive() {
    return
  }
  validate_block_range(start, new_start, limit, self.data.length())
  if start == new_start {
    return
  }
  let dist = if start > new_start {
    start - new_start
  } else {
    new_start - start
  }
  if limit > 1 && dist < limit {
    abort("swap ranges overlap")
  }
  for i = 0; i < limit; i = i + 1 {
    let a = start + i
    let b = new_start + i
    let tmp = self.data[a]
    self.data[a] = self.data[b]
    self.data[b] = tmp
  }
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  if !has_iter && !has_idx && !has_patch {
    return
  }
  if !has_iter && !has_idx {
    let info = @patch.ReorderInfo::from_swap(start, new_start, limit)
    self.patch_channel.emit(@patch.ListPatch::Reorder(info))
    return
  }
  self.rt.enter_batch()
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    self.notify_index_range(start, start + limit)
    self.notify_index_range(new_start, new_start + limit)
  }
  if has_patch {
    let info = @patch.ReorderInfo::from_swap(start, new_start, limit)
    self.patch_channel.emit(@patch.ListPatch::Reorder(info))
  }
  self.rt.exit_batch()
}

///|
/// Deterministic hybrid insertion + bottom-up stable merge sort over element
/// indices `0 ..< len`. Always compares `(left, right)` in original order so
/// equal elements keep their relative order identically across `native`, `js`,
/// and `wasm-gc`.
fn[T] stable_sort_indices(
  data : Array[T],
  compare : (T, T) -> Int32,
) -> FixedArray[Int32] {
  let len = data.length()
  let mut src : FixedArray[Int32] = FixedArray::make(len, 0)
  for i = 0; i < len; i = i + 1 {
    src[i] = i
  }
  let run = 16
  let mut start = 0
  while start < len {
    let end = if start + run < len { start + run } else { len }
    for i = start + 1; i < end; i = i + 1 {
      let idx = src[i]
      let val = data[idx]
      let mut j = i
      while j > start && compare(data[src[j - 1]], val) > 0 {
        src[j] = src[j - 1]
        j -= 1
      }
      src[j] = idx
    }
    start = end
  }
  if len <= run {
    return src
  }
  let mut dst : FixedArray[Int32] = FixedArray::make(len, 0)
  let mut width = run
  while width < len {
    let step = width * 2
    let mut left = 0
    while left < len {
      let mid = left + width
      if mid >= len {
        for k = left; k < len; k = k + 1 {
          dst[k] = src[k]
        }
        break
      }
      let right = if len - left > step { left + step } else { len }
      if compare(data[src[mid - 1]], data[src[mid]]) <= 0 {
        for k = left; k < right; k = k + 1 {
          dst[k] = src[k]
        }
      } else if compare(data[src[left]], data[src[right - 1]]) > 0 {
        let mut k = left
        for j = mid; j < right; j = j + 1 {
          dst[k] = src[j]
          k += 1
        }
        for i = left; i < mid; i = i + 1 {
          dst[k] = src[i]
          k += 1
        }
      } else {
        let mut i = left
        let mut j = mid
        let mut k = left
        let mut li = src[i]
        let mut lv = data[li]
        let mut rj = src[j]
        let mut rv = data[rj]
        while true {
          if compare(lv, rv) <= 0 {
            dst[k] = li
            k += 1
            i += 1
            if i >= mid {
              break
            }
            li = src[i]
            lv = data[li]
          } else {
            dst[k] = rj
            k += 1
            j += 1
            if j >= right {
              break
            }
            rj = src[j]
            rv = data[rj]
          }
        }
        while i < mid {
          dst[k] = src[i]
          i += 1
          k += 1
        }
        while j < right {
          dst[k] = src[j]
          j += 1
          k += 1
        }
      }
      left += step
    }
    let tmp = src
    src = dst
    dst = tmp
    width = step
  }
  src
}

///|
fn[T] apply_perm_in_place(
  data : Array[T],
  perm : FixedArray[Int32],
  min_idx : Int32,
  max_idx : Int32,
  moved_count : Int32,
  restore_perm : Bool,
) -> Unit {
  if moved_count == 2 {
    let tmp = data[min_idx]
    data[min_idx] = data[max_idx]
    data[max_idx] = tmp
    return
  }
  for i = min_idx; i <= max_idx; i = i + 1 {
    let first_src = perm[i]
    if first_src < 0 || first_src == i {
      continue
    }
    let saved = data[i]
    let mut cur = i
    let mut src = first_src
    while src != i {
      data[cur] = data[src]
      perm[cur] = -(src + 1)
      cur = src
      src = perm[cur]
    }
    data[cur] = saved
    perm[cur] = -(src + 1)
  }
  if restore_perm {
    for i = min_idx; i <= max_idx; i = i + 1 {
      if perm[i] < 0 {
        perm[i] = -(perm[i] + 1)
      }
    }
  }
}

///|
fn[T] RxList::sort_self_unchecked(
  self : RxList[T],
  compare : (T, T) -> Int32,
) -> Unit {
  let len = self.data.length()
  if !self.is_alive() || len <= 1 {
    return
  }
  let data = self.data
  let c0 = compare(data[0], data[1])
  if c0 <= 0 {
    let mut sorted = true
    for i = 2; i < len; i = i + 1 {
      if compare(data[i - 1], data[i]) > 0 {
        sorted = false
        break
      }
    }
    if sorted {
      return
    }
  } else {
    let mut strictly_desc = true
    for i = 2; i < len; i = i + 1 {
      if compare(data[i - 1], data[i]) <= 0 {
        strictly_desc = false
        break
      }
    }
    if strictly_desc {
      let mut lo = 0
      let mut hi = len - 1
      while lo < hi {
        let tmp = data[lo]
        data[lo] = data[hi]
        data[hi] = tmp
        lo += 1
        hi -= 1
      }
      let has_iter = self.rt.has_subscribers(self.iterate_sig)
      let has_idx = !self.index_sigs.is_empty()
      let has_patch = self.has_patch_observers()
      if !has_iter && !has_idx && !has_patch {
        return
      }
      if !has_iter && !has_idx {
        let sorted_old : FixedArray[Int32] = FixedArray::make(len, 0)
        for i = 0; i < len; i = i + 1 {
          sorted_old[i] = len - 1 - i
        }
        let info = @patch.ReorderInfo::from_permutation_owned(Sort, sorted_old)
        self.patch_channel.emit(@patch.ListPatch::Reorder(info))
        return
      }
      self.rt.enter_batch()
      if has_iter {
        self.rt.notify_signal(self.iterate_sig)
      }
      if has_idx {
        let mid = if len % 2 == 1 { len / 2 } else { -1 }
        if self.index_sigs.length() < len {
          self.index_sigs.each(fn(idx, sig) {
            if idx >= 0 &&
              idx < len &&
              idx != mid &&
              self.rt.is_signal_alive(sig) {
              self.rt.notify_signal(sig)
            }
          })
        } else {
          for i = 0; i < len; i = i + 1 {
            if i != mid {
              self.notify_index(i)
            }
          }
        }
      }
      if has_patch {
        let sorted_old : FixedArray[Int32] = FixedArray::make(len, 0)
        for i = 0; i < len; i = i + 1 {
          sorted_old[i] = len - 1 - i
        }
        let info = @patch.ReorderInfo::from_permutation_owned(Sort, sorted_old)
        self.patch_channel.emit(@patch.ListPatch::Reorder(info))
      }
      self.rt.exit_batch()
      return
    }
  }
  let sorted_old = stable_sort_indices(data, compare)
  let mut moved_count : Int32 = 0
  let mut min_idx : Int32 = len
  let mut max_idx : Int32 = -1
  for i = 0; i < len; i = i + 1 {
    if sorted_old[i] != i {
      moved_count += 1
      if i < min_idx {
        min_idx = i
      }
      if i > max_idx {
        max_idx = i
      }
    }
  }
  if moved_count == 0 {
    return
  }
  let has_iter = self.rt.has_subscribers(self.iterate_sig)
  let has_idx = !self.index_sigs.is_empty()
  let has_patch = self.has_patch_observers()
  apply_perm_in_place(
    data,
    sorted_old,
    min_idx,
    max_idx,
    moved_count,
    has_idx || has_patch,
  )
  if !has_iter && !has_idx && !has_patch {
    return
  }
  if !has_iter && !has_idx {
    let info = @patch.ReorderInfo::from_permutation_owned(Sort, sorted_old)
    self.patch_channel.emit(@patch.ListPatch::Reorder(info))
    return
  }
  self.rt.enter_batch()
  if has_iter {
    self.rt.notify_signal(self.iterate_sig)
  }
  if has_idx {
    let span = max_idx - min_idx + 1
    if self.index_sigs.length() < span {
      self.index_sigs.each(fn(idx, sig) {
        if idx >= min_idx &&
          idx <= max_idx &&
          sorted_old[idx] != idx &&
          self.rt.is_signal_alive(sig) {
          self.rt.notify_signal(sig)
        }
      })
    } else {
      for i = min_idx; i <= max_idx; i = i + 1 {
        if sorted_old[i] != i {
          self.notify_index(i)
        }
      }
    }
  }
  if has_patch {
    let info = @patch.ReorderInfo::from_permutation_owned(Sort, sorted_old)
    self.patch_channel.emit(@patch.ListPatch::Reorder(info))
  }
  self.rt.exit_batch()
}

///|
/// Appends a single `item` to the end of the list, emitting
/// `ListPatch::Splice`. Uses the zero-index-loop fast path when no per-index
/// signal is active.
pub fn[T] RxList::push(self : RxList[T], item : T) -> Unit {
  self.assert_mutable()
  self.push_unchecked(item)
}

///|
/// Appends all elements of `items` to the end of the list in one `batch`,
/// emitting a single `ListPatch::Splice`. No-op when `items` is empty.
pub fn[T] RxList::push_all(self : RxList[T], items : Array[T]) -> Unit {
  self.assert_mutable()
  self.push_all_unchecked(items)
}

///|
/// Removes and returns the last element, or `None` if empty.
pub fn[T] RxList::pop(self : RxList[T]) -> T? {
  self.assert_mutable()
  self.pop_unchecked()
}

///|
/// Removes and returns the first element, or `None` if empty.
pub fn[T] RxList::shift(self : RxList[T]) -> T? {
  self.assert_mutable()
  self.shift_unchecked()
}

///|
/// Prepends a single `item` to the beginning of the list.
pub fn[T] RxList::unshift(self : RxList[T], item : T) -> Unit {
  self.assert_mutable()
  self.unshift_unchecked(item)
}

///|
/// Prepends all elements of `items` (preserving their order) to the beginning
/// of the list in one `batch`. No-op when `items` is empty.
pub fn[T] RxList::unshift_all(self : RxList[T], items : Array[T]) -> Unit {
  self.assert_mutable()
  self.unshift_all_unchecked(items)
}

///|
/// Removes `delete_count` elements starting at `start` (normalizing negative
/// and out-of-range indices) and inserts `inserted`, returning the removed
/// elements. No-op when normalized `delete_count == 0` and `inserted` is empty.
pub fn[T] RxList::splice(
  self : RxList[T],
  start : Int32,
  delete_count : Int32,
  inserted~ : Array[T] = [],
) -> Array[T] {
  self.assert_mutable()
  self.splice_unchecked(start, delete_count, inserted)
}

///|
/// Replaces the element at `index` with `value`, notifying only `iterate_sig`,
/// `index_sigs[index]` (if watched), and emitting `ListPatch::SetAt`. Aborts
/// with `"index out of range"` if `index` is out of bounds.
pub fn[T] RxList::set(self : RxList[T], index : Int32, value : T) -> Unit {
  self.assert_mutable()
  self.set_unchecked(index, value)
}

///|
/// Replaces the entire list contents with a defensive copy of `items`,
/// emitting `ListPatch::ReplaceAll(old_items~, new_items~)`. No-op when both
/// current list and `items` are empty.
pub fn[T] RxList::replace_data(self : RxList[T], items : Array[T]) -> Unit {
  self.assert_mutable()
  self.replace_data_unchecked(items)
}

///|
/// Removes all elements from the list, emitting `ListPatch::Clear(deleted~)`.
/// Uses the fast path skipping index notifications when no per-index signal is
/// active. No-op when already empty.
pub fn[T] RxList::clear(self : RxList[T]) -> Unit {
  self.assert_mutable()
  self.clear_unchecked()
}

///|
/// Applies an in-place permutation described by `(old_index, new_index)` pairs.
/// Validates bounds, uniqueness, and bijection. Short-circuits as a no-op when
/// no element actually changes position (`moved_count == 0`).
pub fn[T] RxList::reorder(
  self : RxList[T],
  moves : Array[(Int32, Int32)],
) -> Unit {
  self.assert_mutable()
  self.reorder_unchecked(moves)
}

///|
/// Applies an in-place permutation using a prebuilt `@patch.ReorderInfo`,
/// preserving its `kind`, `start`, `new_start`, `limit`, and `affected_range`
/// metadata in the emitted `ListPatch::Reorder(info)`.
pub fn[T] RxList::reorder_with_info(
  self : RxList[T],
  info : @patch.ReorderInfo,
) -> Unit {
  self.assert_mutable()
  self.reorder_with_info_unchecked(info)
}

///|
/// Moves a contiguous block `[start, start + limit)` to start at `new_start`,
/// shifting intervening elements accordingly and emitting
/// `ListPatch::Reorder` with `ReorderKind::Reposition`.
pub fn[T] RxList::reposition(
  self : RxList[T],
  start : Int32,
  new_start : Int32,
  limit~ : Int32 = 1,
) -> Unit {
  self.assert_mutable()
  self.reposition_unchecked(start, new_start, limit)
}

///|
/// Swaps two non-overlapping contiguous blocks `[start, start + limit)` and
/// `[new_start, new_start + limit)`, emitting `ListPatch::Reorder` with
/// `ReorderKind::Swap`.
pub fn[T] RxList::swap(
  self : RxList[T],
  start : Int32,
  new_start : Int32,
  limit~ : Int32 = 1,
) -> Unit {
  self.assert_mutable()
  self.swap_unchecked(start, new_start, limit)
}

///|
/// Sorts the list in place using a deterministic stable sort, emitting
/// `ListPatch::Reorder` with `ReorderKind::Sort`. Short-circuits as a no-op
/// when the list is already sorted (`moved_count == 0`).
pub fn[T] RxList::sort_self(
  self : RxList[T],
  compare : (T, T) -> Int32,
) -> Unit {
  self.assert_mutable()
  self.sort_self_unchecked(compare)
}

///|
/// Shortens `data` to `new_len` (at least 1) without leaving removed elements
/// in its buffer. `[scrub_start, scrub_end)` are the vacated slots that still
/// hold removed elements; they are overwritten with the first element first.
/// (When survivors were shifted down over the removed range, the other vacated
/// slots hold copies of survivors, which `bound_unused_capacity` accounts for.)
/// Costs O(scrub_end - scrub_start).
fn[T] truncate_scrubbed(
  data : Array[T],
  new_len : Int32,
  scrub_start : Int32,
  scrub_end : Int32,
) -> Unit {
  if scrub_start < scrub_end {
    let keep = data[0]
    for i = scrub_start; i < scrub_end; i = i + 1 {
      data[i] = keep
    }
  }
  data.truncate(new_len)
  bound_unused_capacity(data)
}

///|
/// Moves the elements of `data` into an exact-size buffer once at most a
/// quarter of a buffer larger than 64 slots is in use, as `list_ops` does for
/// its operator buffers. Slots past the length can still hold an element that
/// was removed later on (a placeholder written by `truncate_scrubbed`, or a
/// copy left behind when survivors were shifted down), so this bounds
/// how many of them a shrunk list keeps to `max(64, 3 * length)`, at
/// amortized O(1) per removal.
fn[T] bound_unused_capacity(data : Array[T]) -> Unit {
  let cap = data.capacity()
  if cap > 64 && data.length() * 4 <= cap {
    data.shrink_to_fit()
  }
}

///|
/// `Array::pop` for an array of at least two elements that does not leave the
/// popped element in the buffer: its slot is overwritten with the first
/// element (see `truncate_scrubbed`).
fn[T] pop_scrubbed(data : Array[T]) -> T {
  let last = data.length() - 1
  let item = data[last]
  data[last] = data[0]
  data.truncate(last)
  bound_unused_capacity(data)
  item
}

///|
/// `Array::remove` for an array of at least two elements that does not leave
/// the removed element in the buffer: a removal before the end shifts a
/// survivor over it, and the last element is popped with `pop_scrubbed`.
/// Either way the capacity is bounded afterwards.
fn[T] remove_scrubbed(data : Array[T], index : Int32) -> T {
  if index == data.length() - 1 {
    pop_scrubbed(data)
  } else {
    let item = data.remove(index)
    bound_unused_capacity(data)
    item
  }
}
