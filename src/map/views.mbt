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
/// Returns a reactive `@core.Atom[Int32]` reflecting this map's entry count.
///
/// Lazily created on first access inside this map's own `OwnerScope` (never
/// owned by a caller's transient `autorun` or `Computed` evaluation scope).
/// Rebuilds on demand if externally disposed while this map is still alive.
/// Returns `@core.Atom::fixed(len)` with zero Arena allocations when disposed.
pub fn[K, V] RxMap::size(self : RxMap[K, V]) -> @core.Atom[Int32] {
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
fn[K : Hash + Eq, V] RxMap::build_keys_view(
  self : RxMap[K, V],
) -> @list.RxList[K] {
  let keys_order : Array[K] = []
  let key_to_idx : Ref[Map[K, Int32]] = Ref(Map([]))
  @list.RxList::derived(
    self.rt,
    compute=fn(ctx, _writer) {
      keys_order.clear()
      keys_order.shrink_to_fit()
      key_to_idx.val = Map([])
      self.data.each(fn(k, _v) {
        key_to_idx.val.set(k, keys_order.length())
        keys_order.push(k)
      })
      ctx.on_cleanup(fn() {
        keys_order.clear()
        keys_order.shrink_to_fit()
        key_to_idx.val = Map([])
      })
      ctx.track_channel_same(self.patch_channel)
      keys_order.copy()
    },
    apply_patch=fn(_ctx, writer, patches) {
      for i = 0; i < patches.length(); i = i + 1 {
        match patches[i] {
          @patch.MapPatch::Add(key~, value=_) =>
            if !key_to_idx.val.contains(key) {
              key_to_idx.val.set(key, keys_order.length())
              keys_order.push(key)
              writer.push(key)
            }
          @patch.MapPatch::Update(key=_, old_value=_, new_value=_) => ()
          @patch.MapPatch::Delete(key~, old_value=_) =>
            match key_to_idx.val.get(key) {
              Some(idx) => {
                key_to_idx.val.remove(key)
                ignore(keys_order.remove(idx))
                if keys_order.is_empty() {
                  key_to_idx.val = Map([])
                  keys_order.shrink_to_fit()
                } else {
                  for j = idx; j < keys_order.length(); j = j + 1 {
                    key_to_idx.val.set(keys_order[j], j)
                  }
                  if keys_order.capacity() > 64 &&
                    keys_order.length() * 4 <= keys_order.capacity() {
                    keys_order.shrink_to_fit()
                  }
                }
                ignore(writer.splice(idx, 1))
              }
              None => ()
            }
          @patch.MapPatch::Clear(deleted=_) =>
            if !keys_order.is_empty() {
              keys_order.clear()
              keys_order.shrink_to_fit()
              key_to_idx.val = Map([])
              writer.clear()
            }
          @patch.MapPatch::Replace(added~, updated=_, deleted~) =>
            if !added.is_empty() || !deleted.is_empty() {
              let deleted_set : Map[K, Unit] = Map([])
              for j = 0; j < deleted.length(); j = j + 1 {
                deleted_set.set(deleted[j].0, ())
              }
              let next_keys : Array[K] = []
              let next_idx : Map[K, Int32] = Map([])
              for j = 0; j < keys_order.length(); j = j + 1 {
                let k = keys_order[j]
                if !deleted_set.contains(k) {
                  next_idx.set(k, next_keys.length())
                  next_keys.push(k)
                }
              }
              for j = 0; j < added.length(); j = j + 1 {
                let k = added[j].0
                if !next_idx.contains(k) {
                  next_idx.set(k, next_keys.length())
                  next_keys.push(k)
                }
              }
              keys_order.clear()
              if next_keys.is_empty() {
                keys_order.shrink_to_fit()
              }
              key_to_idx.val = Map([])
              for j = 0; j < next_keys.length(); j = j + 1 {
                let k = next_keys[j]
                key_to_idx.val.set(k, j)
                keys_order.push(k)
              }
              if !keys_order.is_empty() &&
                keys_order.capacity() > 64 &&
                keys_order.length() * 4 <= keys_order.capacity() {
                keys_order.shrink_to_fit()
              }
              writer.replace_data(keys_order)
            }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
fn[K : Hash + Eq, V] RxMap::build_values_view(
  self : RxMap[K, V],
) -> @list.RxList[V] {
  let keys_order : Array[K] = []
  let vals_order : Array[V] = []
  let key_to_idx : Ref[Map[K, Int32]] = Ref(Map([]))
  @list.RxList::derived(
    self.rt,
    compute=fn(ctx, _writer) {
      keys_order.clear()
      keys_order.shrink_to_fit()
      vals_order.clear()
      vals_order.shrink_to_fit()
      key_to_idx.val = Map([])
      self.data.each(fn(k, v) {
        key_to_idx.val.set(k, keys_order.length())
        keys_order.push(k)
        vals_order.push(v)
      })
      ctx.on_cleanup(fn() {
        keys_order.clear()
        keys_order.shrink_to_fit()
        vals_order.clear()
        vals_order.shrink_to_fit()
        key_to_idx.val = Map([])
      })
      ctx.track_channel_same(self.patch_channel)
      vals_order.copy()
    },
    apply_patch=fn(_ctx, writer, patches) {
      for i = 0; i < patches.length(); i = i + 1 {
        match patches[i] {
          @patch.MapPatch::Add(key~, value~) =>
            match key_to_idx.val.get(key) {
              Some(idx) => {
                vals_order[idx] = value
                writer.set(idx, value)
              }
              None => {
                key_to_idx.val.set(key, keys_order.length())
                keys_order.push(key)
                vals_order.push(value)
                writer.push(value)
              }
            }
          @patch.MapPatch::Update(key~, old_value=_, new_value~) =>
            match key_to_idx.val.get(key) {
              Some(idx) => {
                vals_order[idx] = new_value
                writer.set(idx, new_value)
              }
              None => ()
            }
          @patch.MapPatch::Delete(key~, old_value=_) =>
            match key_to_idx.val.get(key) {
              Some(idx) => {
                key_to_idx.val.remove(key)
                ignore(keys_order.remove(idx))
                ignore(vals_order.remove(idx))
                if keys_order.is_empty() {
                  key_to_idx.val = Map([])
                  keys_order.shrink_to_fit()
                  vals_order.shrink_to_fit()
                } else {
                  for j = idx; j < keys_order.length(); j = j + 1 {
                    key_to_idx.val.set(keys_order[j], j)
                  }
                  if keys_order.capacity() > 64 &&
                    keys_order.length() * 4 <= keys_order.capacity() {
                    keys_order.shrink_to_fit()
                    vals_order.shrink_to_fit()
                  }
                }
                ignore(writer.splice(idx, 1))
              }
              None => ()
            }
          @patch.MapPatch::Clear(deleted=_) =>
            if !keys_order.is_empty() {
              keys_order.clear()
              keys_order.shrink_to_fit()
              vals_order.clear()
              vals_order.shrink_to_fit()
              key_to_idx.val = Map([])
              writer.clear()
            }
          @patch.MapPatch::Replace(added~, updated~, deleted~) =>
            if !added.is_empty() || !updated.is_empty() || !deleted.is_empty() {
              let deleted_set : Map[K, Unit] = Map([])
              for j = 0; j < deleted.length(); j = j + 1 {
                deleted_set.set(deleted[j].0, ())
              }
              let updated_map : Map[K, V] = Map([])
              for j = 0; j < updated.length(); j = j + 1 {
                let (k, _old_v, new_v) = updated[j]
                updated_map.set(k, new_v)
              }
              let next_keys : Array[K] = []
              let next_vals : Array[V] = []
              let next_idx : Map[K, Int32] = Map([])
              for j = 0; j < keys_order.length(); j = j + 1 {
                let k = keys_order[j]
                if !deleted_set.contains(k) {
                  let v = match updated_map.get(k) {
                    Some(nv) => nv
                    None => vals_order[j]
                  }
                  next_idx.set(k, next_keys.length())
                  next_keys.push(k)
                  next_vals.push(v)
                }
              }
              for j = 0; j < added.length(); j = j + 1 {
                let (k, v) = added[j]
                if !next_idx.contains(k) {
                  next_idx.set(k, next_keys.length())
                  next_keys.push(k)
                  next_vals.push(v)
                }
              }
              keys_order.clear()
              vals_order.clear()
              if next_keys.is_empty() {
                keys_order.shrink_to_fit()
                vals_order.shrink_to_fit()
              }
              key_to_idx.val = Map([])
              for j = 0; j < next_keys.length(); j = j + 1 {
                let k = next_keys[j]
                key_to_idx.val.set(k, j)
                keys_order.push(k)
                vals_order.push(next_vals[j])
              }
              if !keys_order.is_empty() &&
                keys_order.capacity() > 64 &&
                keys_order.length() * 4 <= keys_order.capacity() {
                keys_order.shrink_to_fit()
                vals_order.shrink_to_fit()
              }
              writer.replace_data(vals_order)
            }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
fn[K : Hash + Eq, V] RxMap::build_entries_view(
  self : RxMap[K, V],
) -> @list.RxList[(K, V)] {
  let keys_order : Array[K] = []
  let entries_order : Array[(K, V)] = []
  let key_to_idx : Ref[Map[K, Int32]] = Ref(Map([]))
  @list.RxList::derived(
    self.rt,
    compute=fn(ctx, _writer) {
      keys_order.clear()
      keys_order.shrink_to_fit()
      entries_order.clear()
      entries_order.shrink_to_fit()
      key_to_idx.val = Map([])
      self.data.each(fn(k, v) {
        key_to_idx.val.set(k, keys_order.length())
        keys_order.push(k)
        entries_order.push((k, v))
      })
      ctx.on_cleanup(fn() {
        keys_order.clear()
        keys_order.shrink_to_fit()
        entries_order.clear()
        entries_order.shrink_to_fit()
        key_to_idx.val = Map([])
      })
      ctx.track_channel_same(self.patch_channel)
      entries_order.copy()
    },
    apply_patch=fn(_ctx, writer, patches) {
      for i = 0; i < patches.length(); i = i + 1 {
        match patches[i] {
          @patch.MapPatch::Add(key~, value~) =>
            match key_to_idx.val.get(key) {
              Some(idx) => {
                let pair = (key, value)
                entries_order[idx] = pair
                writer.set(idx, pair)
              }
              None => {
                let pair = (key, value)
                key_to_idx.val.set(key, keys_order.length())
                keys_order.push(key)
                entries_order.push(pair)
                writer.push(pair)
              }
            }
          @patch.MapPatch::Update(key~, old_value=_, new_value~) =>
            match key_to_idx.val.get(key) {
              Some(idx) => {
                let pair = (key, new_value)
                entries_order[idx] = pair
                writer.set(idx, pair)
              }
              None => ()
            }
          @patch.MapPatch::Delete(key~, old_value=_) =>
            match key_to_idx.val.get(key) {
              Some(idx) => {
                key_to_idx.val.remove(key)
                ignore(keys_order.remove(idx))
                ignore(entries_order.remove(idx))
                if keys_order.is_empty() {
                  key_to_idx.val = Map([])
                  keys_order.shrink_to_fit()
                  entries_order.shrink_to_fit()
                } else {
                  for j = idx; j < keys_order.length(); j = j + 1 {
                    key_to_idx.val.set(keys_order[j], j)
                  }
                  if keys_order.capacity() > 64 &&
                    keys_order.length() * 4 <= keys_order.capacity() {
                    keys_order.shrink_to_fit()
                    entries_order.shrink_to_fit()
                  }
                }
                ignore(writer.splice(idx, 1))
              }
              None => ()
            }
          @patch.MapPatch::Clear(deleted=_) =>
            if !keys_order.is_empty() {
              keys_order.clear()
              keys_order.shrink_to_fit()
              entries_order.clear()
              entries_order.shrink_to_fit()
              key_to_idx.val = Map([])
              writer.clear()
            }
          @patch.MapPatch::Replace(added~, updated~, deleted~) =>
            if !added.is_empty() || !updated.is_empty() || !deleted.is_empty() {
              let deleted_set : Map[K, Unit] = Map([])
              for j = 0; j < deleted.length(); j = j + 1 {
                deleted_set.set(deleted[j].0, ())
              }
              let updated_map : Map[K, V] = Map([])
              for j = 0; j < updated.length(); j = j + 1 {
                let (k, _old_v, new_v) = updated[j]
                updated_map.set(k, new_v)
              }
              let next_keys : Array[K] = []
              let next_entries : Array[(K, V)] = []
              let next_idx : Map[K, Int32] = Map([])
              for j = 0; j < keys_order.length(); j = j + 1 {
                let k = keys_order[j]
                if !deleted_set.contains(k) {
                  let pair = match updated_map.get(k) {
                    Some(nv) => (k, nv)
                    None => entries_order[j]
                  }
                  next_idx.set(k, next_keys.length())
                  next_keys.push(k)
                  next_entries.push(pair)
                }
              }
              for j = 0; j < added.length(); j = j + 1 {
                let (k, v) = added[j]
                if !next_idx.contains(k) {
                  next_idx.set(k, next_keys.length())
                  next_keys.push(k)
                  next_entries.push((k, v))
                }
              }
              keys_order.clear()
              entries_order.clear()
              if next_keys.is_empty() {
                keys_order.shrink_to_fit()
                entries_order.shrink_to_fit()
              }
              key_to_idx.val = Map([])
              for j = 0; j < next_keys.length(); j = j + 1 {
                let k = next_keys[j]
                key_to_idx.val.set(k, j)
                keys_order.push(k)
                entries_order.push(next_entries[j])
              }
              if !keys_order.is_empty() &&
                keys_order.capacity() > 64 &&
                keys_order.length() * 4 <= keys_order.capacity() {
                keys_order.shrink_to_fit()
                entries_order.shrink_to_fit()
              }
              writer.replace_data(entries_order)
            }
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
/// Returns a lazily initialized, incrementally maintained read-only
/// `@list.RxList[K]` of this map's keys in insertion order, owned by this map's
/// `OwnerScope` (never killed when a caller's transient `autorun` reruns or
/// disposes). Rebuilds on demand if explicitly disposed while this map is alive.
pub fn[K : Hash + Eq, V] RxMap::keys(self : RxMap[K, V]) -> @list.RxList[K] {
  match self.keys_view.val {
    Some(list) =>
      if list.is_alive() {
        return list
      } else {
        self.keys_view.val = None
      }
    None => ()
  }
  if !self.is_alive() {
    return disposed_list_snapshot(self.rt, self.peek_keys())
  }
  self.rt.untrack(fn() {
    self.own_scope.with_scope(fn() {
      match self.rt.current_scope() {
        Some(_) => {
          let list = self.build_keys_view()
          self.keys_view.val = Some(list)
          list
        }
        None => disposed_list_snapshot(self.rt, self.peek_keys())
      }
    })
  })
}

///|
/// Returns a lazily initialized, incrementally maintained read-only
/// `@list.RxList[V]` of this map's values in insertion order, owned by this
/// map's `OwnerScope`. Rebuilds on demand if explicitly disposed while this
/// map is alive.
pub fn[K : Hash + Eq, V] RxMap::values(self : RxMap[K, V]) -> @list.RxList[V] {
  match self.values_view.val {
    Some(list) =>
      if list.is_alive() {
        return list
      } else {
        self.values_view.val = None
      }
    None => ()
  }
  if !self.is_alive() {
    return disposed_list_snapshot(self.rt, self.peek_values())
  }
  self.rt.untrack(fn() {
    self.own_scope.with_scope(fn() {
      match self.rt.current_scope() {
        Some(_) => {
          let list = self.build_values_view()
          self.values_view.val = Some(list)
          list
        }
        None => disposed_list_snapshot(self.rt, self.peek_values())
      }
    })
  })
}

///|
/// Returns a lazily initialized, incrementally maintained read-only
/// `@list.RxList[(K, V)]` of this map's `(key, value)` pairs in insertion
/// order, owned by this map's `OwnerScope`. Rebuilds on demand if explicitly
/// disposed while this map is alive.
pub fn[K : Hash + Eq, V] RxMap::entries(
  self : RxMap[K, V],
) -> @list.RxList[(K, V)] {
  match self.entries_view.val {
    Some(list) =>
      if list.is_alive() {
        return list
      } else {
        self.entries_view.val = None
      }
    None => ()
  }
  if !self.is_alive() {
    return disposed_list_snapshot(self.rt, self.peek_entries())
  }
  self.rt.untrack(fn() {
    self.own_scope.with_scope(fn() {
      match self.rt.current_scope() {
        Some(_) => {
          let list = self.build_entries_view()
          self.entries_view.val = Some(list)
          list
        }
        None => disposed_list_snapshot(self.rt, self.peek_entries())
      }
    })
  })
}
