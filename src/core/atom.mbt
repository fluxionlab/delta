///|
priv enum AtomRepr[T] {
  Mutable(Runtime, SignalId, Ref[T], (T, T) -> Bool)
  Fixed(T)
  Lazy(() -> T)
}

///|
/// Reactive atomic value container.
///
/// Mutable atoms hold a one-way handle to their `Runtime` and Arena `SignalId`
/// (with zero back-reference from `Runtime` to `Atom[T]`). `Fixed` and `Lazy`
/// atoms are lightweight read-only wrappers that allocate no Arena slots.
pub struct Atom[T] {
  priv repr : AtomRepr[T]
}

///|
/// Creates a mutable `Atom[T]` using `Eq::equal` for equality short-circuiting.
/// Automatically attaches to the currently active `OwnerScope`, if any.
pub fn[T : Eq] Atom::new(rt : Runtime, initial : T) -> Atom[T] {
  Atom::new_with_eq(rt, initial, fn(a, b) { a == b })
}

///|
/// Creates a mutable `Atom[T]` using a custom equality predicate `eq`.
/// Automatically attaches to the currently active `OwnerScope`, if any.
pub fn[T] Atom::new_with_eq(
  rt : Runtime,
  initial : T,
  eq : (T, T) -> Bool,
) -> Atom[T] {
  let id = rt.alloc_signal(Atom)
  { repr: Mutable(rt, id, Ref(initial), eq), }
}

///|
/// Creates a constant read-only `Atom[T]` without allocating an Arena slot.
pub fn[T] Atom::fixed(value : T) -> Atom[T] {
  { repr: Fixed(value), }
}

///|
/// Creates a lazily evaluated read-only `Atom[T]` without allocating an Arena
/// slot. `get`, `peek`, and `raw` invoke `getter()` directly.
pub fn[T] Atom::from_lazy(getter : () -> T) -> Atom[T] {
  { repr: Lazy(getter), }
}

///|
/// Reads the current value of the atom. For mutable atoms, records a dependency
/// edge only when called inside an active tracking frame; external reads take
/// the fast path and skip tracking.
pub fn[T] Atom::get(self : Atom[T]) -> T {
  match self.repr {
    Mutable(rt, id, cell, _) => {
      if rt.tracking_stack.length() > 0 {
        rt.track_signal(id)
      }
      cell.val
    }
    Fixed(v) => v
    Lazy(getter) => getter()
  }
}

///|
/// Reads the current value without tracking any dependency on this atom.
pub fn[T] Atom::peek(self : Atom[T]) -> T {
  match self.repr {
    Mutable(_, _, cell, _) => cell.val
    Fixed(v) => v
    Lazy(getter) => getter()
  }
}

///|
/// Untracked read alias matching `data0`'s `.raw` semantics.
pub fn[T] Atom::raw(self : Atom[T]) -> T {
  self.peek()
}

///|
/// Writes `next` to a mutable atom. Short-circuits without notifying
/// subscribers when the equality predicate reports the value is unchanged.
/// Safe no-op on `Fixed`, `Lazy`, or disposed atoms.
pub fn[T] Atom::set(self : Atom[T], next : T) -> Unit {
  match self.repr {
    Mutable(rt, id, cell, eq) => {
      if !rt.is_signal_alive(id) {
        return
      }
      if eq(cell.val, next) {
        return
      }
      cell.val = next
      rt.notify_signal(id)
    }
    Fixed(_) | Lazy(_) => ()
  }
}

///|
/// Updates a mutable atom by computing the next value from its current value
/// (without tracking) and writing it via equality-short-circuited `set`.
/// Safe no-op on `Fixed`, `Lazy`, or disposed atoms.
pub fn[T] Atom::update(self : Atom[T], f : (T) -> T) -> Unit {
  match self.repr {
    Mutable(rt, id, cell, eq) => {
      if !rt.is_signal_alive(id) {
        return
      }
      let next = f(cell.val)
      if !rt.is_signal_alive(id) {
        return
      }
      if eq(cell.val, next) {
        return
      }
      cell.val = next
      rt.notify_signal(id)
    }
    Fixed(_) | Lazy(_) => ()
  }
}

///|
/// Returns `Some(SignalId)` for mutable atoms, or `None` for `Fixed`/`Lazy`
/// atoms.
pub fn[T] Atom::id(self : Atom[T]) -> SignalId? {
  match self.repr {
    Mutable(_, id, _, _) => Some(id)
    Fixed(_) | Lazy(_) => None
  }
}

///|
/// Returns `true` if a mutable atom's Arena slot is still alive, or `true` for
/// stateless `Fixed`/`Lazy` atoms.
pub fn[T] Atom::is_alive(self : Atom[T]) -> Bool {
  match self.repr {
    Mutable(rt, id, _, _) => rt.is_signal_alive(id)
    Fixed(_) | Lazy(_) => true
  }
}

///|
/// Idempotently disposes a mutable atom's Arena slot and detaches all edges.
/// Safe no-op on `Fixed`, `Lazy`, or already-disposed atoms.
pub fn[T] Atom::dispose(self : Atom[T]) -> Unit {
  match self.repr {
    Mutable(rt, id, _, _) => rt.dispose_signal(id)
    Fixed(_) | Lazy(_) => ()
  }
}
