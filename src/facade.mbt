///|
pub using @core {
  type Runtime,
  type OwnerScope,
  type ScopeId,
  type SignalId,
  type EffectId,
  type EffectHandle,
  type Atom,
  type Computed,
  type TrackContext,
  type CoreError,
  type RetainedDiagnostics,
  type SyncScheduler,
  type QueueScheduler,
  type ScopedCell,
  type ScopedCallback,
  type ScopedAction,
  trait Scheduler,
  autorun,
  autorun_with_options,
  once,
  once_with_options,
  on_change,
  batch,
  untrack,
}

///|
pub using @patch {
  type ReorderKind,
  type ReorderInfo,
  type ListPatch,
  type MapPatch,
  type SetPatch,
  type PatchPhase,
  type PatchOutcome,
  type PatchApplyResult,
  type PatchChannel,
  type PatchSubscription,
  type PatchTrackContext,
  type PatchableComputed,
}

///|
pub using @list {type RxList, type RxListWriter}

///|
pub using @list_ops {
  type MapContext,
  map,
  map_with_index,
  filter,
  to_sorted,
  slice,
  concat,
  concat_all,
  reduce_to_atom,
  reduce_to_atom_with_eq,
  find,
  find_with_eq,
  find_index,
  every,
  some,
}

///|
pub using @map {type RxMap, type RxMapWriter}

///|
pub using @set {type RxSet, type RxSetWriter}

///|
pub using @time {type TimerId, type VirtualClock, type RxTime, trait Clock}

///|
pub using @relational {
  group_by,
  index_by,
  index_by_with_eq,
  to_map,
  to_map_with_eq,
  to_set,
}

///|
pub using @selection {
  type SelectionSource,
  type Selector,
  create_selection,
  create_single_selection,
  create_multi_selection,
  create_selections,
  create_index_key_selection,
  create_single_index_key_selection,
  create_multi_index_key_selection,
  create_selector,
  create_value_selector,
  create_multi_selector,
}

///|
/// Creates a reactive `Atom[T]` using `Eq::equal` for change deduplication.
pub fn[T : Eq] atom(rt : Runtime, initial : T) -> Atom[T] {
  Atom::new(rt, initial)
}

///|
/// Creates a reactive `Atom[T]` with a custom equality predicate `eq`.
pub fn[T] atom_with_eq(
  rt : Runtime,
  initial : T,
  eq : (T, T) -> Bool,
) -> Atom[T] {
  Atom::new_with_eq(rt, initial, eq)
}

///|
/// Wraps a constant value as a non-allocating `Atom[T]` with no Arena slot.
pub fn[T] fixed_atom(value : T) -> Atom[T] {
  Atom::fixed(value)
}

///|
/// Wraps a lazy getter as a non-allocating `Atom[T]` evaluated on read.
pub fn[T] lazy_atom(getter : () -> T) -> Atom[T] {
  Atom::from_lazy(getter)
}

///|
/// Creates a `Computed[T]` using `Eq::equal` for early-cutoff comparison.
pub fn[T : Eq] computed(rt : Runtime, getter : () -> T) -> Computed[T] {
  Computed::new(rt, getter)
}

///|
/// Creates a `Computed[T]` with a custom equality predicate `eq`.
pub fn[T] computed_with_eq(
  rt : Runtime,
  getter : () -> T,
  eq : (T, T) -> Bool,
) -> Computed[T] {
  Computed::new_with_eq(rt, getter, eq)
}

///|
/// Creates a mutable `RxList[T]` initialized with `items`.
pub fn[T] rx_list(rt : Runtime, items : Array[T]) -> RxList[T] {
  RxList::new(rt, items)
}

///|
/// Creates an empty mutable `RxList[T]`.
pub fn[T] rx_list_empty(rt : Runtime) -> RxList[T] {
  RxList::empty(rt)
}

///|
/// Creates a read-only `RxList[T]` derived from an automatically tracked
/// synchronous `getter`.
///
/// Evaluates `getter` once per reactive update wave (coalesced within `batch`
/// and honouring optional `scheduler?`) and binds the backing `Computed` to the
/// returned list's own `OwnerScope` so both independent `list.dispose()` and
/// enclosing `OwnerScope::dispose()` release all Arena nodes and edges cleanly.
pub fn[T] rx_list_computed(
  rt : Runtime,
  scheduler? : &Scheduler,
  getter : () -> Array[T],
) -> RxList[T] {
  let comp : Computed[Array[T]] = rt.without_owner(fn() {
    Computed::new_with_options(rt, eq=fn(_, _) { false }, scheduler?, fn(_tc) {
      getter()
    })
  })
  let list = RxList::derived(
    rt,
    compute=fn(ctx : PatchTrackContext[Unit], _writer) {
      ctx.track_computed_with(comp, fn() { () })
      comp.peek()
    },
    apply_patch=fn(
      _ctx : PatchTrackContext[Unit],
      writer,
      _patches : Array[Unit],
    ) {
      writer.replace_data(comp.peek())
      PatchApplyResult::Applied
    },
    scheduler?,
  )
  if list.is_alive() {
    list.scope().on_cleanup(fn() { comp.dispose() })
  } else {
    comp.dispose()
  }
  list
}

///|
/// Creates a mutable `RxMap[K, V]` initialized with `entries`.
pub fn[K : Hash + Eq, V : Eq] rx_map(
  rt : Runtime,
  entries : Array[(K, V)],
) -> RxMap[K, V] {
  RxMap::new(rt, entries)
}

///|
/// Creates an empty mutable `RxMap[K, V]`.
pub fn[K : Hash + Eq, V : Eq] rx_map_empty(rt : Runtime) -> RxMap[K, V] {
  RxMap::empty(rt)
}

///|
/// Creates a mutable `RxSet[T]` initialized with `items`.
pub fn[T : Hash + Eq] rx_set(rt : Runtime, items : Array[T]) -> RxSet[T] {
  RxSet::new(rt, items)
}

///|
/// Creates an empty mutable `RxSet[T]`.
pub fn[T : Hash + Eq] rx_set_empty(rt : Runtime) -> RxSet[T] {
  RxSet::empty(rt)
}

///|
/// Creates a linear-time `RxTime` expression backed by `clock`.
pub fn rx_time(rt : Runtime, clock : &Clock) -> RxTime {
  RxTime::new(rt, clock)
}
