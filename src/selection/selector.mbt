///|
priv struct SelectorEntry {
  sig : @core.SignalId
  mut ref_count : Int32
}

///|
priv enum SelectorBacking[K] {
  OptAtom(@core.Atom[K?], Ref[K?], Bool)
  ValAtom(@core.Atom[K], Ref[K], Bool)
  MultiSet(@set.RxSet[K], Ref[Map[K, Unit]])
}

///|
/// Keyed reactive selector over a standalone `@core.Atom[K?]`, `@core.Atom[K]`,
/// or `@set.RxSet[K]` (without requiring an `@list.RxList`).
///
/// Each key queried inside a tracking frame subscribes to its own fine-grained
/// signal, so changing the underlying selection notifies only the previously
/// matching and newly matching keys ($O(1)$ for single selection, $O(|\Delta|)$
/// for multi-selection) instead of all $N$ subscribers. Per-key signals are
/// automatically reference-counted via `on_cleanup` and disposed as soon as
/// their subscribers unmount.
pub struct Selector[K] {
  priv rt : @core.Runtime
  priv own_scope : @core.OwnerScope
  priv backing : SelectorBacking[K]
  priv entries : Ref[Map[K, SelectorEntry]]
  priv alive : Ref[Bool]
  priv scheduled : Bool
}

///|
fn[K : Hash + Eq] Selector::notify_key_if_present(
  self : Selector[K],
  key : K,
) -> Unit {
  match self.entries.val.get(key) {
    Some(entry) =>
      if self.rt.is_signal_alive(entry.sig) {
        self.rt.notify_signal(entry.sig)
      }
    None => ()
  }
}

///|
fn[K : Hash + Eq] Selector::track_key(self : Selector[K], key : K) -> Unit {
  if !self.alive.val || !self.rt.is_tracking() {
    return
  }
  let entry = match self.entries.val.get(key) {
    Some(existing) =>
      if self.rt.is_signal_alive(existing.sig) {
        existing
      } else {
        self.rt.enter_scope(self.own_scope)
        let sig = self.rt.create_custom_signal()
        self.rt.exit_scope()
        let e : SelectorEntry = { sig, ref_count: 0, }
        self.entries.val.set(key, e)
        e
      }
    None => {
      self.rt.enter_scope(self.own_scope)
      let sig = self.rt.create_custom_signal()
      self.rt.exit_scope()
      let e : SelectorEntry = { sig, ref_count: 0, }
      self.entries.val.set(key, e)
      e
    }
  }
  self.rt.track_signal(entry.sig)
  if self.rt.current_scope() is Some(_) {
    entry.ref_count += 1
    let alive = self.alive
    let entries = self.entries
    let rt = self.rt
    rt.on_cleanup(fn() {
      if !alive.val {
        return
      }
      entry.ref_count -= 1
      if entry.ref_count <= 0 {
        match entries.val.get(key) {
          Some(cur) =>
            if cur.sig == entry.sig {
              entries.val.remove(key)
              if entries.val.is_empty() {
                entries.val = Map([])
              }
            }
          None => ()
        }
        rt.dispose_signal(entry.sig)
      }
    })
  }
}

///|
/// Creates a keyed `Selector[K]` backed by an optional selection `@core.Atom[K?]`.
/// Attached to the currently active `OwnerScope`, if any.
pub fn[K : Hash + Eq] Selector::from_option(
  rt : @core.Runtime,
  source : @core.Atom[K?],
  scheduler? : &@core.Scheduler,
) -> Selector[K] {
  let own_scope = rt.create_scope()
  let applied : Ref[K?] = Ref(source.peek())
  let entries : Ref[Map[K, SelectorEntry]] = Ref(Map([]))
  let alive : Ref[Bool] = Ref(true)
  let is_mutable = source.id() is Some(_)
  let sel : Selector[K] = {
    rt,
    own_scope,
    backing: OptAtom(source, applied, is_mutable),
    entries,
    alive,
    scheduled: scheduler is Some(_),
  }
  own_scope.on_cleanup(fn() {
    alive.val = false
    entries.val = Map([])
    applied.val = None
  })
  match source.id() {
    Some(sig_id) => {
      rt.enter_scope(own_scope)
      ignore(
        rt.create_manual_effect_for_signal(scheduler?, sig_id, fn() {
          if !alive.val {
            return
          }
          let prev = applied.val
          let next = source.peek()
          if prev == next {
            return
          }
          applied.val = next
          let prev_sig : @core.SignalId? = match prev {
            Some(old_k) =>
              match entries.val.get(old_k) {
                Some(e) => Some(e.sig)
                None => None
              }
            None => None
          }
          let next_sig : @core.SignalId? = match next {
            Some(new_k) =>
              match entries.val.get(new_k) {
                Some(e) => Some(e.sig)
                None => None
              }
            None => None
          }
          match (prev_sig, next_sig) {
            (Some(s1), Some(s2)) => {
              rt.enter_batch()
              rt.notify_signal(s1)
              rt.notify_signal(s2)
              rt.exit_batch()
            }
            (Some(s1), None) => rt.notify_signal(s1)
            (None, Some(s2)) => rt.notify_signal(s2)
            (None, None) => ()
          }
        }),
      )
      rt.exit_scope()
    }
    None => ()
  }
  sel
}

///|
/// Creates a keyed `Selector[K]` backed by a non-optional `@core.Atom[K]`.
/// Attached to the currently active `OwnerScope`, if any.
pub fn[K : Hash + Eq] Selector::new(
  rt : @core.Runtime,
  source : @core.Atom[K],
  scheduler? : &@core.Scheduler,
) -> Selector[K] {
  let own_scope = rt.create_scope()
  let applied : Ref[K] = Ref(source.peek())
  let entries : Ref[Map[K, SelectorEntry]] = Ref(Map([]))
  let alive : Ref[Bool] = Ref(true)
  let is_mutable = source.id() is Some(_)
  let sel : Selector[K] = {
    rt,
    own_scope,
    backing: ValAtom(source, applied, is_mutable),
    entries,
    alive,
    scheduled: scheduler is Some(_),
  }
  own_scope.on_cleanup(fn() {
    alive.val = false
    entries.val = Map([])
  })
  match source.id() {
    Some(sig_id) => {
      rt.enter_scope(own_scope)
      ignore(
        rt.create_manual_effect_for_signal(scheduler?, sig_id, fn() {
          if !alive.val {
            return
          }
          let prev = applied.val
          let next = source.peek()
          if prev == next {
            return
          }
          applied.val = next
          let prev_sig : @core.SignalId? = match entries.val.get(prev) {
            Some(e) => Some(e.sig)
            None => None
          }
          let next_sig : @core.SignalId? = match entries.val.get(next) {
            Some(e) => Some(e.sig)
            None => None
          }
          match (prev_sig, next_sig) {
            (Some(s1), Some(s2)) => {
              rt.enter_batch()
              rt.notify_signal(s1)
              rt.notify_signal(s2)
              rt.exit_batch()
            }
            (Some(s1), None) => rt.notify_signal(s1)
            (None, Some(s2)) => rt.notify_signal(s2)
            (None, None) => ()
          }
        }),
      )
      rt.exit_scope()
    }
    None => ()
  }
  sel
}

///|
/// Creates a keyed `Selector[K]` backed by a multi-selection `@set.RxSet[K]`.
/// Attached to the currently active `OwnerScope`, if any.
pub fn[K : Hash + Eq] Selector::from_multi(
  rt : @core.Runtime,
  source : @set.RxSet[K],
  scheduler? : &@core.Scheduler,
) -> Selector[K] {
  if !physical_equal(rt, source.runtime()) {
    abort("Selector::from_multi: selected RxSet belongs to a different Runtime")
  }
  let own_scope = rt.create_scope()
  let applied : Ref[Map[K, Unit]] = Ref(Map([]))
  let cur = source.peek_array()
  for i = 0; i < cur.length(); i = i + 1 {
    applied.val.set(cur[i], ())
  }
  let entries : Ref[Map[K, SelectorEntry]] = Ref(Map([]))
  let alive : Ref[Bool] = Ref(true)
  let scheduled = scheduler is Some(_)
  let sel : Selector[K] = {
    rt,
    own_scope,
    backing: MultiSet(source, applied),
    entries,
    alive,
    scheduled,
  }
  own_scope.on_cleanup(fn() {
    alive.val = false
    entries.val = Map([])
    applied.val = Map([])
  })
  rt.enter_scope(own_scope)
  ignore(
    source.on_change(scheduler?, fn(patches) {
      if !alive.val || patches.is_empty() {
        return
      }
      if patches.length() == 1 {
        match patches[0] {
          @patch.SetPatch::Add(k) => {
            applied.val.set(k, ())
            sel.notify_key_if_present(k)
          }
          @patch.SetPatch::Delete(k) => {
            applied.val.remove(k)
            if applied.val.is_empty() {
              applied.val = Map([])
            }
            sel.notify_key_if_present(k)
          }
          @patch.SetPatch::Replace(added~, deleted~) => {
            let to_notify : Array[@core.SignalId] = []
            for i = 0; i < deleted.length(); i = i + 1 {
              let d = deleted[i]
              applied.val.remove(d)
              match entries.val.get(d) {
                Some(e) => to_notify.push(e.sig)
                None => ()
              }
            }
            for i = 0; i < added.length(); i = i + 1 {
              let a = added[i]
              applied.val.set(a, ())
              match entries.val.get(a) {
                Some(e) => to_notify.push(e.sig)
                None => ()
              }
            }
            if applied.val.is_empty() {
              applied.val = Map([])
            }
            if !to_notify.is_empty() {
              rt.enter_batch()
              for i = 0; i < to_notify.length(); i = i + 1 {
                rt.notify_signal(to_notify[i])
              }
              rt.exit_batch()
            }
          }
        }
        return
      }
      // Coalesce multi-patch batches so round-trip add/delete emits 0 notifications.
      let prev_state : Map[K, Bool] = Map([])
      let touched : Array[K] = []
      let record_prev = fn(k : K) -> Unit {
        if !prev_state.contains(k) {
          prev_state.set(k, applied.val.contains(k))
          touched.push(k)
        }
      }
      for i = 0; i < patches.length(); i = i + 1 {
        match patches[i] {
          @patch.SetPatch::Add(k) => {
            record_prev(k)
            applied.val.set(k, ())
          }
          @patch.SetPatch::Delete(k) => {
            record_prev(k)
            applied.val.remove(k)
          }
          @patch.SetPatch::Replace(added~, deleted~) => {
            for j = 0; j < deleted.length(); j = j + 1 {
              let d = deleted[j]
              record_prev(d)
              applied.val.remove(d)
            }
            for j = 0; j < added.length(); j = j + 1 {
              let a = added[j]
              record_prev(a)
              applied.val.set(a, ())
            }
          }
        }
      }
      if applied.val.is_empty() {
        applied.val = Map([])
      }
      let to_notify : Array[@core.SignalId] = []
      for i = 0; i < touched.length(); i = i + 1 {
        let k = touched[i]
        let was_sel = prev_state.get(k).unwrap_or(false)
        let now_sel = applied.val.contains(k)
        if now_sel != was_sel {
          match entries.val.get(k) {
            Some(e) => to_notify.push(e.sig)
            None => ()
          }
        }
      }
      if !to_notify.is_empty() {
        rt.enter_batch()
        for i = 0; i < to_notify.length(); i = i + 1 {
          rt.notify_signal(to_notify[i])
        }
        rt.exit_batch()
      }
    }),
  )
  rt.exit_scope()
  sel
}

///|
/// Creates a keyed `Selector[K]` from a `SelectionSource[K]` (`Single` or `Multi`).
pub fn[K : Hash + Eq] Selector::from_selection(
  rt : @core.Runtime,
  source : SelectionSource[K],
  scheduler? : &@core.Scheduler,
) -> Selector[K] {
  match source {
    Single(atom) => Selector::from_option(rt, atom, scheduler?)
    Multi(set) => Selector::from_multi(rt, set, scheduler?)
  }
}

///|
/// Reads whether `key` is currently selected, tracking only `key`'s
/// fine-grained per-key signal when called inside a reactive tracking frame.
pub fn[K : Hash + Eq] Selector::is_selected(
  self : Selector[K],
  key : K,
) -> Bool {
  match self.backing {
    OptAtom(atom, applied, is_mutable) => {
      if !is_mutable {
        return atom.get() == Some(key)
      }
      self.track_key(key)
      if self.scheduled {
        applied.val == Some(key)
      } else {
        atom.peek() == Some(key)
      }
    }
    ValAtom(atom, applied, is_mutable) => {
      if !is_mutable {
        return atom.get() == key
      }
      self.track_key(key)
      if self.scheduled {
        applied.val == key
      } else {
        atom.peek() == key
      }
    }
    MultiSet(set, applied) => {
      self.track_key(key)
      if self.scheduled {
        applied.val.contains(key)
      } else {
        set.peek_has(key)
      }
    }
  }
}

///|
/// Reads whether `key` is currently selected without tracking or allocating
/// any per-key signal.
pub fn[K : Hash + Eq] Selector::peek(self : Selector[K], key : K) -> Bool {
  match self.backing {
    OptAtom(atom, applied, _) =>
      if self.scheduled {
        applied.val == Some(key)
      } else {
        atom.peek() == Some(key)
      }
    ValAtom(atom, applied, _) =>
      if self.scheduled {
        applied.val == key
      } else {
        atom.peek() == key
      }
    MultiSet(set, applied) =>
      if self.scheduled {
        applied.val.contains(key)
      } else {
        set.peek_has(key)
      }
  }
}

///|
/// Returns `true` if this selector has not been disposed.
pub fn[K] Selector::is_alive(self : Selector[K]) -> Bool {
  self.alive.val
}

///|
/// Idempotently disposes this selector, releasing its `OwnerScope`, source
/// subscription, and all per-key signals.
pub fn[K] Selector::dispose(self : Selector[K]) -> Unit {
  self.own_scope.dispose()
}

///|
/// Creates a keyed selector function `(K) -> Bool` over an optional selection
/// `@core.Atom[K?]`, attached to the currently active `OwnerScope`.
///
/// Calling the returned function inside an `autorun` or `Computed` subscribes
/// only to that specific key, so updating `source` notifies at most 2 keys
/// (the previous and new selection) instead of all subscribers.
pub fn[K : Hash + Eq] create_selector(
  rt : @core.Runtime,
  source : @core.Atom[K?],
  scheduler? : &@core.Scheduler,
) -> (K) -> Bool {
  let sel = Selector::from_option(rt, source, scheduler?)
  fn(key) { sel.is_selected(key) }
}

///|
/// Creates a keyed selector function `(K) -> Bool` over a non-optional
/// `@core.Atom[K]`, attached to the currently active `OwnerScope`.
pub fn[K : Hash + Eq] create_value_selector(
  rt : @core.Runtime,
  source : @core.Atom[K],
  scheduler? : &@core.Scheduler,
) -> (K) -> Bool {
  let sel = Selector::new(rt, source, scheduler?)
  fn(key) { sel.is_selected(key) }
}

///|
/// Creates a keyed selector function `(K) -> Bool` over a multi-selection
/// `@set.RxSet[K]`, attached to the currently active `OwnerScope`.
pub fn[K : Hash + Eq] create_multi_selector(
  rt : @core.Runtime,
  source : @set.RxSet[K],
  scheduler? : &@core.Scheduler,
) -> (K) -> Bool {
  let sel = Selector::from_multi(rt, source, scheduler?)
  fn(key) { sel.is_selected(key) }
}
