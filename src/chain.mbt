///|
/// Zero-overhead `#valtype` fluent pipeline wrapper over `RxList[T]`.
///
/// All transformation and terminal methods delegate 1:1 to the underlying
/// incremental operators in `list_ops`, `relational`, and `selection` without
/// introducing extra allocations or degrading $O(|\Delta|)$ patch complexity.
#valtype
pub struct ListChain[T] {
  priv inner : RxList[T]
}

///|
/// Wraps `list` in a zero-allocation `ListChain[T]` for dot-chained pipeline
/// composition (alternative to native `|>` piping).
pub fn[T] chain(list : RxList[T]) -> ListChain[T] {
  { inner: list, }
}

///|
/// Unwraps the underlying `RxList[T]`.
pub fn[T] ListChain::list(self : ListChain[T]) -> RxList[T] {
  self.inner
}

///|
/// Reads all elements with full-list dependency tracking.
pub fn[T] ListChain::to_array(self : ListChain[T]) -> Array[T] {
  self.inner.to_array()
}

///|
/// Reads a snapshot of all elements without tracking.
pub fn[T] ListChain::peek_array(self : ListChain[T]) -> Array[T] {
  self.inner.peek_array()
}

///|
/// Returns the reactive `length` `Atom[Int32]` of the underlying list.
pub fn[T] ListChain::length(self : ListChain[T]) -> Atom[Int32] {
  self.inner.length()
}

///|
/// Reads the element at `index` with fine-grained index dependency tracking.
pub fn[T] ListChain::at(self : ListChain[T], index : Int32) -> T? {
  self.inner.at(index)
}

///|
/// Incrementally filters elements matching `predicate`.
pub fn[T] ListChain::filter(
  self : ListChain[T],
  scheduler? : &Scheduler,
  predicate : (T) -> Bool,
) -> ListChain[T] {
  { inner: filter(self.inner, scheduler?, predicate), }
}

///|
/// Incrementally maps each element with per-item child `OwnerScope` lifecycle.
pub fn[T, U] ListChain::map(
  self : ListChain[T],
  skip_item_effect? : Bool,
  on_cleanup? : (U) -> Unit,
  before_patch? : (ListPatch[T]) -> Unit,
  scheduler? : &Scheduler,
  mapper : (T) -> U,
) -> ListChain[U] {
  {
    inner: map(
      self.inner,
      skip_item_effect?,
      on_cleanup?,
      before_patch?,
      scheduler?,
      mapper,
    ),
  }
}

///|
/// Incrementally maps each element with a reactive index `Atom[Int32]` and
/// per-item `MapContext`.
pub fn[T, U] ListChain::map_with_index(
  self : ListChain[T],
  on_cleanup? : (U) -> Unit,
  before_patch? : (ListPatch[T]) -> Unit,
  scheduler? : &Scheduler,
  mapper : (T, Atom[Int32], MapContext) -> U,
) -> ListChain[U] {
  {
    inner: map_with_index(
      self.inner,
      on_cleanup?,
      before_patch?,
      scheduler?,
      mapper,
    ),
  }
}

///|
/// Incrementally maintains a sorted view according to `compare`.
pub fn[T] ListChain::to_sorted(
  self : ListChain[T],
  scheduler? : &Scheduler,
  compare : (T, T) -> Int32,
) -> ListChain[T] {
  { inner: to_sorted(self.inner, scheduler?, compare), }
}

///|
/// Incrementally slices elements in `[start, end)`.
pub fn[T] ListChain::slice(
  self : ListChain[T],
  start? : Int32,
  end? : Int32,
  scheduler? : &Scheduler,
) -> ListChain[T] {
  { inner: slice(self.inner, start?, end?, scheduler?), }
}

///|
/// Incrementally concatenates `self` with `others`.
pub fn[T] ListChain::concat(
  self : ListChain[T],
  others : Array[RxList[T]],
  scheduler? : &Scheduler,
) -> ListChain[T] {
  { inner: concat(self.inner, others, scheduler?), }
}

///|
/// Reduces the list into a reactive `Atom[U]` using `Eq::equal`.
pub fn[T, U : Eq] ListChain::reduce_to_atom(
  self : ListChain[T],
  initial : U,
  scheduler? : &Scheduler,
  reducer : (U, T, Int32) -> U,
) -> Atom[U] {
  reduce_to_atom(self.inner, initial, scheduler?, reducer)
}

///|
/// Reduces the list into a reactive `Atom[U]` using custom equality `eq`.
pub fn[T, U] ListChain::reduce_to_atom_with_eq(
  self : ListChain[T],
  initial : U,
  eq~ : (U, U) -> Bool,
  scheduler? : &Scheduler,
  reducer : (U, T, Int32) -> U,
) -> Atom[U] {
  reduce_to_atom_with_eq(self.inner, initial, eq~, scheduler?, reducer)
}

///|
/// Incrementally tracks the first element matching `predicate`.
pub fn[T] ListChain::find(
  self : ListChain[T],
  scheduler? : &Scheduler,
  predicate : (T) -> Bool,
) -> Atom[T?] {
  find(self.inner, scheduler?, predicate)
}

///|
/// Incrementally tracks the first element matching `predicate` using `eq`.
pub fn[T] ListChain::find_with_eq(
  self : ListChain[T],
  eq~ : (T, T) -> Bool,
  scheduler? : &Scheduler,
  predicate : (T) -> Bool,
) -> Atom[T?] {
  find_with_eq(self.inner, eq~, scheduler?, predicate)
}

///|
/// Incrementally tracks the index of the first element matching `predicate`
/// (or `-1` if none).
pub fn[T] ListChain::find_index(
  self : ListChain[T],
  scheduler? : &Scheduler,
  predicate : (T) -> Bool,
) -> Atom[Int32] {
  find_index(self.inner, scheduler?, predicate)
}

///|
/// Incrementally tracks whether all elements satisfy `predicate`.
pub fn[T] ListChain::every(
  self : ListChain[T],
  scheduler? : &Scheduler,
  predicate : (T) -> Bool,
) -> Atom[Bool] {
  every(self.inner, scheduler?, predicate)
}

///|
/// Incrementally tracks whether at least one element satisfies `predicate`.
pub fn[T] ListChain::some(
  self : ListChain[T],
  scheduler? : &Scheduler,
  predicate : (T) -> Bool,
) -> Atom[Bool] {
  some(self.inner, scheduler?, predicate)
}

///|
/// Incrementally groups elements by `key_fn` into `RxMap[K, RxList[T]]`.
pub fn[T, K : Hash + Eq] ListChain::group_by(
  self : ListChain[T],
  scheduler? : &Scheduler,
  key_fn : (T) -> K,
) -> RxMap[K, RxList[T]] {
  group_by(self.inner, scheduler?, key_fn)
}

///|
/// Incrementally indexes elements by `key_fn` into `RxMap[K, T]`.
pub fn[T : Eq, K : Hash + Eq] ListChain::index_by(
  self : ListChain[T],
  scheduler? : &Scheduler,
  key_fn : (T) -> K,
) -> RxMap[K, T] {
  index_by(self.inner, scheduler?, key_fn)
}

///|
/// Incrementally indexes elements by `key_fn` into `RxMap[K, T]` using `eq`.
pub fn[T, K : Hash + Eq] ListChain::index_by_with_eq(
  self : ListChain[T],
  eq~ : (T, T) -> Bool,
  scheduler? : &Scheduler,
  key_fn : (T) -> K,
) -> RxMap[K, T] {
  index_by_with_eq(self.inner, eq~, scheduler?, key_fn)
}

///|
/// Incrementally converts a list of `(K, V)` pairs into `RxMap[K, V]`.
pub fn[K : Hash + Eq, V : Eq] ListChain::to_map(
  self : ListChain[(K, V)],
  scheduler? : &Scheduler,
) -> RxMap[K, V] {
  to_map(self.inner, scheduler?)
}

///|
/// Incrementally converts a list of `(K, V)` pairs into `RxMap[K, V]` using `eq`.
pub fn[K : Hash + Eq, V] ListChain::to_map_with_eq(
  self : ListChain[(K, V)],
  eq~ : (V, V) -> Bool,
  scheduler? : &Scheduler,
) -> RxMap[K, V] {
  to_map_with_eq(self.inner, eq~, scheduler?)
}

///|
/// Incrementally converts the list into a deduplicated `RxSet[T]`.
pub fn[T : Hash + Eq] ListChain::to_set(
  self : ListChain[T],
  scheduler? : &Scheduler,
) -> RxSet[T] {
  to_set(self.inner, scheduler?)
}

///|
/// Attaches an $O(1)$ reactive selection indicator `Atom[Bool]` to each item.
pub fn[T : Hash + Eq] ListChain::create_selection(
  self : ListChain[T],
  source : SelectionSource[T],
  auto_reset? : Bool,
  scheduler? : &Scheduler,
) -> RxList[(T, Atom[Bool])] {
  create_selection(self.inner, source, auto_reset?, scheduler?)
}

///|
/// Attaches an $O(1)$ single-selection indicator backed by `Atom[T?]`.
pub fn[T : Hash + Eq] ListChain::create_single_selection(
  self : ListChain[T],
  selected : Atom[T?],
  auto_reset? : Bool,
  scheduler? : &Scheduler,
) -> RxList[(T, Atom[Bool])] {
  create_single_selection(self.inner, selected, auto_reset?, scheduler?)
}

///|
/// Attaches an $O(1)$ multi-selection indicator backed by `RxSet[T]`.
pub fn[T : Hash + Eq] ListChain::create_multi_selection(
  self : ListChain[T],
  selected : RxSet[T],
  auto_reset? : Bool,
  scheduler? : &Scheduler,
) -> RxList[(T, Atom[Bool])] {
  create_multi_selection(self.inner, selected, auto_reset?, scheduler?)
}

///|
/// Attaches multiple $O(1)$ selection indicators to each item.
pub fn[T : Hash + Eq] ListChain::create_selections(
  self : ListChain[T],
  sources : Array[(SelectionSource[T], Bool)],
  scheduler? : &Scheduler,
) -> RxList[(T, Array[Atom[Bool]])] {
  create_selections(self.inner, sources, scheduler?)
}

///|
/// Attaches an $O(1)$ index-keyed selection indicator backed by
/// `SelectionSource[Int32]`.
pub fn[T] ListChain::create_index_key_selection(
  self : ListChain[T],
  source : SelectionSource[Int32],
  auto_reset? : Bool,
  scheduler? : &Scheduler,
) -> RxList[(T, Atom[Bool])] {
  create_index_key_selection(self.inner, source, auto_reset?, scheduler?)
}

///|
/// Attaches an $O(1)$ index-keyed single-selection indicator backed by
/// `Atom[Int32?]`.
pub fn[T] ListChain::create_single_index_key_selection(
  self : ListChain[T],
  selected : Atom[Int32?],
  auto_reset? : Bool,
  scheduler? : &Scheduler,
) -> RxList[(T, Atom[Bool])] {
  create_single_index_key_selection(
    self.inner,
    selected,
    auto_reset?,
    scheduler?,
  )
}

///|
/// Attaches an $O(1)$ index-keyed multi-selection indicator backed by
/// `RxSet[Int32]`.
pub fn[T] ListChain::create_multi_index_key_selection(
  self : ListChain[T],
  selected : RxSet[Int32],
  auto_reset? : Bool,
  scheduler? : &Scheduler,
) -> RxList[(T, Atom[Bool])] {
  create_multi_index_key_selection(
    self.inner,
    selected,
    auto_reset?,
    scheduler?,
  )
}
