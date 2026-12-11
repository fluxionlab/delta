///|
#derive(Eq, Hash, Debug)
priv struct ScoreItem {
  id : Int32
  score : Int32
}

///|
#derive(Eq, Hash)
priv struct NamedItem {
  name : String
}

///|
/// Non-Eq, non-Hash item verifying `create_index_key_selection` imposes no
/// `Hash` or `Eq` bound on element type `T`.
priv struct OpaqueItem {
  label : String
}

///|
fn read_bool_computeds(
  list : @list.RxList[@core.Computed[Bool]],
) -> Array[Bool] {
  list.to_array().map(fn(c) { c.get() })
}

///|
fn read_pair_computeds(
  list : @list.RxList[@core.Computed[(Bool, Bool)]],
) -> Array[(Bool, Bool)] {
  list.to_array().map(fn(c) { c.get() })
}

///|
fn[T] read_selection_flags(
  list : @list.RxList[(T, @core.Atom[Bool])],
) -> Array[Bool] {
  list.peek_array().map(fn(entry) { entry.1.peek() })
}

///|
// Spec 1 (createSelection.spec.ts:9-51): createMultiMatch using object item as key
test "spec 1: createMultiMatch using object item as key" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let item1 : ScoreItem = { id: 1, score: 1, }
    let item2 : ScoreItem = { id: 2, score: 2, }
    let item3 : ScoreItem = { id: 3, score: 3, }
    let item4 : ScoreItem = { id: 4, score: 4, }
    let list = @list.RxList::new(rt, [item1, item2, item3, item4])

    let inner_runs = Ref(0)
    let selected = @set.RxSet::new(rt, [list.at(0).unwrap()])
    let unique_match = @selection.create_selection(
      list,
      @selection.SelectionSource::Multi(selected),
      auto_reset=true,
    )
    let selected_list = @list_ops.map(unique_match, fn(entry) {
      let (_, sel) = entry
      @core.Computed::new(rt, fn() {
        inner_runs.val = inner_runs.val + 1
        sel.get()
      })
    })
    assert_eq(read_bool_computeds(selected_list), [true, false, false, false])
    assert_eq(inner_runs.val, 4)

    // Add
    selected.add(list.at(1).unwrap())
    assert_eq(read_bool_computeds(selected_list), [true, true, false, false])
    assert_eq(inner_runs.val, 5)

    // Add again
    selected.add(list.at(2).unwrap())
    assert_eq(read_bool_computeds(selected_list), [true, true, true, false])
    assert_eq(inner_runs.val, 6)

    // Delete
    selected.delete(list.at(1).unwrap())
    assert_eq(read_bool_computeds(selected_list), [true, false, true, false])
    assert_eq(inner_runs.val, 7)

    // Source removes first item -> auto_reset removes it from selected with 0 extra runs
    ignore(list.splice(0, 1))
    assert_eq(read_bool_computeds(selected_list), [false, true, false])
    assert_eq(selected.to_array(), [list.at(1).unwrap()])
    assert_eq(inner_runs.val, 7)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Spec 2 (createSelection.spec.ts:53-98): create unique selection using object as key
test "spec 2: create unique selection using object as key" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let item1 : ScoreItem = { id: 1, score: 1, }
    let item2 : ScoreItem = { id: 2, score: 2, }
    let item3 : ScoreItem = { id: 3, score: 3, }
    let item4 : ScoreItem = { id: 4, score: 4, }
    let list = @list.RxList::new(rt, [item1, item2, item3, item4])

    let inner_runs = Ref(0)
    let selected = @core.Atom::new(rt, Some(list.at(0).unwrap()))
    let unique_match = @selection.create_selection(
      list,
      @selection.SelectionSource::Single(selected),
      auto_reset=true,
    )
    let selected_list = @list_ops.map(unique_match, fn(entry) {
      let (_, sel) = entry
      @core.Computed::new(rt, fn() {
        inner_runs.val = inner_runs.val + 1
        sel.get()
      })
    })
    assert_eq(read_bool_computeds(selected_list), [true, false, false, false])
    assert_eq(inner_runs.val, 4)

    selected.set(Some(list.at(1).unwrap()))
    assert_eq(read_bool_computeds(selected_list), [false, true, false, false])
    assert_eq(inner_runs.val, 6)

    selected.set(Some(list.at(2).unwrap()))
    assert_eq(read_bool_computeds(selected_list), [false, false, true, false])
    assert_eq(inner_runs.val, 8)

    selected.set(None)
    assert_eq(read_bool_computeds(selected_list), [false, false, false, false])
    assert_eq(inner_runs.val, 9)

    let first = list.at(0).unwrap()
    selected.set(Some(first))
    assert_eq(read_bool_computeds(selected_list), [true, false, false, false])
    assert_eq(inner_runs.val, 10)

    ignore(list.splice(0, 1))
    assert_eq(read_bool_computeds(selected_list), [false, false, false])
    assert_eq(selected.raw(), None)
    assert_eq(inner_runs.val, 10)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Spec 3 (createSelection.spec.ts:100-131): create unique selection using object as key with value not reset
test "spec 3: create unique selection using object as key with value not reset" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let item1 : ScoreItem = { id: 1, score: 1, }
    let item2 : ScoreItem = { id: 2, score: 2, }
    let item3 : ScoreItem = { id: 3, score: 3, }
    let item4 : ScoreItem = { id: 4, score: 4, }
    let list = @list.RxList::new(rt, [item1, item2, item3, item4])

    let inner_runs = Ref(0)
    let selected = @core.Atom::new(rt, Some(list.at(0).unwrap()))
    let unique_match = @selection.create_single_selection(
      list,
      selected,
      auto_reset=false,
    )
    let selected_list = @list_ops.map(unique_match, fn(entry) {
      let (_, sel) = entry
      @core.Computed::new(rt, fn() {
        inner_runs.val = inner_runs.val + 1
        sel.get()
      })
    })
    assert_eq(read_bool_computeds(selected_list), [true, false, false, false])
    assert_eq(inner_runs.val, 4)

    let first = list.at(0).unwrap()
    selected.set(Some(first))
    ignore(list.splice(0, 1))
    assert_eq(read_bool_computeds(selected_list), [false, false, false])
    assert_eq(selected.raw(), Some(first))

    // Explicit key set re-introduces `first` -> indicator initializes to true
    list.set(1, first)
    assert_eq(read_bool_computeds(selected_list), [false, true, false])
    assert_eq(inner_runs.val, 5)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Spec 4 (createSelection.spec.ts:133-164): create unique selection using primitive value as key with value not reset
test "spec 4: create unique selection using primitive value as key with value not reset" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let list = @list.RxList::new(rt, ["a", "b", "c", "d"])

    let inner_runs = Ref(0)
    let selected = @core.Atom::new(rt, Some("b"))
    let unique_match = @selection.create_single_selection(list, selected)
    let selected_list = @list_ops.map(unique_match, fn(entry) {
      let (_, sel) = entry
      @core.Computed::new(rt, fn() {
        inner_runs.val = inner_runs.val + 1
        sel.get()
      })
    })
    assert_eq(read_bool_computeds(selected_list), [false, true, false, false])
    assert_eq(inner_runs.val, 4)

    selected.set(Some("a"))
    assert_eq(read_bool_computeds(selected_list), [true, false, false, false])
    assert_eq(inner_runs.val, 6)

    ignore(list.splice(0, 1))
    assert_eq(read_bool_computeds(selected_list), [false, false, false])
    assert_eq(inner_runs.val, 6)
    assert_eq(selected.raw(), Some("a"))

    list.set(1, "a")
    assert_eq(read_bool_computeds(selected_list), [false, true, false])
    assert_eq(inner_runs.val, 7)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Spec 5 (createSelection.spec.ts:167-203): create unique selection using object value as key with value not reset
test "spec 5: create unique selection using object value as key with value not reset" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let a : NamedItem = { name: "a", }
    let b : NamedItem = { name: "b", }
    let c : NamedItem = { name: "c", }
    let d : NamedItem = { name: "d", }
    let list = @list.RxList::new(rt, [a, b, c])

    let inner_runs = Ref(0)
    let selected = @core.Atom::new(rt, Some(b))
    let unique_match = @selection.create_single_selection(list, selected)
    let selected_list = @list_ops.map(unique_match, fn(entry) {
      let (_, sel) = entry
      @core.Computed::new(rt, fn() {
        inner_runs.val = inner_runs.val + 1
        sel.get()
      })
    })

    // Same-value write short-circuits
    selected.set(Some(b))
    assert_eq(read_bool_computeds(selected_list), [false, true, false])
    assert_eq(inner_runs.val, 3)

    // Full splice replacement [b, c, d]
    ignore(list.splice(0, 100, inserted=[b, c, d]))
    assert_eq(read_bool_computeds(selected_list), [true, false, false])
    assert_eq(inner_runs.val, 6)

    selected.set(Some(d))
    assert_eq(read_bool_computeds(selected_list), [false, false, true])
    assert_eq(inner_runs.val, 8)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Spec 6 (createSelection.spec.ts:205-236): create multiple selection at once
test "spec 6: create multiple selection at once" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let item1 : ScoreItem = { id: 1, score: 1, }
    let item2 : ScoreItem = { id: 2, score: 2, }
    let item3 : ScoreItem = { id: 3, score: 3, }
    let item4 : ScoreItem = { id: 4, score: 4, }
    let list = @list.RxList::new(rt, [item1, item2, item3, item4])

    let inner_runs = Ref(0)
    let selected_item = @core.Atom::new(rt, Some(list.at(0).unwrap()))
    let selected_items = @set.RxSet::empty(rt)
    let unique_match = @selection.create_selections(list, [
      (@selection.SelectionSource::Single(selected_item), false),
      (@selection.SelectionSource::Multi(selected_items), false),
    ])
    let selected_list = @list_ops.map(unique_match, fn(entry) {
      let (_, sels) = entry
      let s0 = sels[0]
      let s1 = sels[1]
      @core.Computed::new(rt, fn() {
        inner_runs.val = inner_runs.val + 1
        (s0.get(), s1.get())
      })
    })
    assert_eq(read_pair_computeds(selected_list), [
      (true, false),
      (false, false),
      (false, false),
      (false, false),
    ])
    assert_eq(inner_runs.val, 4)

    ignore(list.splice(0, 1))
    assert_eq(read_pair_computeds(selected_list), [
      (false, false),
      (false, false),
      (false, false),
    ])
    assert_eq(inner_runs.val, 4)

    selected_items.add(list.at(1).unwrap())
    assert_eq(read_pair_computeds(selected_list), [
      (false, false),
      (false, true),
      (false, false),
    ])
    assert_eq(inner_runs.val, 5)

    selected_item.set(Some(list.at(2).unwrap()))
    assert_eq(read_pair_computeds(selected_list), [
      (false, false),
      (false, true),
      (true, false),
    ])
    assert_eq(inner_runs.val, 6)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Spec 7 (createSelection.spec.ts:240-283): createMultiMatch using index key
test "spec 7: createMultiMatch using index key" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let item1 : ScoreItem = { id: 1, score: 1, }
    let item2 : ScoreItem = { id: 2, score: 2, }
    let item3 : ScoreItem = { id: 3, score: 3, }
    let item4 : ScoreItem = { id: 4, score: 4, }
    let list = @list.RxList::new(rt, [item1, item2, item3, item4])

    let inner_runs = Ref(0)
    let selected = @set.RxSet::new(rt, [0])
    let unique_match = @selection.create_index_key_selection(
      list,
      @selection.SelectionSource::Multi(selected),
      auto_reset=true,
    )
    let selected_list = @list_ops.map(unique_match, fn(entry) {
      let (_, sel) = entry
      @core.Computed::new(rt, fn() {
        inner_runs.val = inner_runs.val + 1
        sel.get()
      })
    })
    assert_eq(read_bool_computeds(selected_list), [true, false, false, false])
    assert_eq(inner_runs.val, 4)

    selected.add(1)
    assert_eq(read_bool_computeds(selected_list), [true, true, false, false])
    assert_eq(inner_runs.val, 5)

    selected.add(2)
    assert_eq(read_bool_computeds(selected_list), [true, true, true, false])
    assert_eq(inner_runs.val, 6)

    selected.delete(1)
    assert_eq(read_bool_computeds(selected_list), [true, false, true, false])
    assert_eq(inner_runs.val, 7)

    // Source splice(0, 1): indices 0 & 2 remain selected on the shifted list
    ignore(list.splice(0, 1))
    assert_eq(read_bool_computeds(selected_list), [true, false, true])
    assert_eq(inner_runs.val, 10)

    // Unshift: new index 0 is true, shifted 1 & 3 clear, index 2 turns true
    list.unshift({ id: 0, score: 0, })
    assert_eq(read_bool_computeds(selected_list), [true, false, true, false])
    assert_eq(inner_runs.val, 14)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Spec 8 (createSelection.spec.ts:286-324): createUniqueMatch using index key
test "spec 8: createUniqueMatch using index key" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let item1 : ScoreItem = { id: 1, score: 1, }
    let item2 : ScoreItem = { id: 2, score: 2, }
    let item3 : ScoreItem = { id: 3, score: 3, }
    let item4 : ScoreItem = { id: 4, score: 4, }
    let list = @list.RxList::new(rt, [item1, item2, item3, item4])

    let inner_runs = Ref(0)
    let selected_value = @core.Atom::new(rt, Some(0))
    let unique_match = @selection.create_index_key_selection(
      list,
      @selection.SelectionSource::Single(selected_value),
      auto_reset=true,
    )
    let selected_list = @list_ops.map(unique_match, fn(entry) {
      let (_, sel) = entry
      @core.Computed::new(rt, fn() {
        inner_runs.val = inner_runs.val + 1
        sel.get()
      })
    })
    assert_eq(read_bool_computeds(selected_list), [true, false, false, false])
    assert_eq(inner_runs.val, 4)

    selected_value.set(Some(1))
    assert_eq(read_bool_computeds(selected_list), [false, true, false, false])
    assert_eq(inner_runs.val, 6)

    selected_value.set(Some(2))
    assert_eq(read_bool_computeds(selected_list), [false, false, true, false])
    assert_eq(inner_runs.val, 8)

    list.push({ id: 5, score: 5, })
    assert_eq(read_bool_computeds(selected_list), [
      false, false, true, false, false,
    ])
    assert_eq(inner_runs.val, 9)

    list.unshift({ id: 0, score: 0, })
    assert_eq(read_bool_computeds(selected_list), [
      false, false, true, false, false, false,
    ])

    selected_value.set(None)
    assert_eq(read_bool_computeds(selected_list), [
      false, false, false, false, false, false,
    ])
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// rxList.spec.ts:957-988: chained with createSelection (derived read-only RxSet + to_map_with_eq)
test "rxList spec: chained with createSelection, derived RxSet Replace, and to_map_with_eq" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let show_more = @core.Atom::new(rt, false)
    let selected = @set.RxSet::derived(
      rt,
      compute=fn(ctx, _writer) {
        ctx.track_atom_with(show_more, fn() { () })
        if show_more.peek() {
          [1, 2, 3, 4, 5]
        } else {
          [1, 2, 3]
        }
      },
      apply_patch=fn(_ctx, writer, _patches) {
        if show_more.peek() {
          writer.replace([1, 2, 3, 4, 5])
        } else {
          writer.replace([1, 2, 3])
        }
        @patch.PatchApplyResult::Applied
      },
    )
    let list = @list.RxList::new(rt, [1, 2, 3, 4, 5, 6, 7])
    let selection_list = @selection.create_multi_selection(list, selected)
    let computed_list = @list_ops.map(selection_list, fn(entry) { entry.1 })
    let item_to_selected = @relational.to_map_with_eq(selection_list, eq=fn(
      a,
      b,
    ) {
      physical_equal(a, b)
    })

    assert_eq(computed_list.to_array().map(fn(a) { a.get() }), [
      true, true, true, false, false, false, false,
    ])
    assert_true(item_to_selected.get(1).unwrap().get())
    assert_true(item_to_selected.get(2).unwrap().get())
    assert_true(item_to_selected.get(3).unwrap().get())
    assert_false(item_to_selected.get(4).unwrap().get())

    show_more.set(true)
    assert_eq(computed_list.to_array().map(fn(a) { a.get() }), [
      true, true, true, true, true, false, false,
    ])
    assert_true(item_to_selected.get(1).unwrap().get())
    assert_true(item_to_selected.get(2).unwrap().get())
    assert_true(item_to_selected.get(3).unwrap().get())
    assert_true(item_to_selected.get(4).unwrap().get())
    assert_true(item_to_selected.get(5).unwrap().get())
    assert_false(item_to_selected.get(6).unwrap().get())

    // Shrink back via SetPatch::Replace deleted path
    show_more.set(false)
    assert_eq(computed_list.to_array().map(fn(a) { a.get() }), [
      true, true, true, false, false, false, false,
    ])
    assert_false(item_to_selected.get(4).unwrap().get())
    assert_false(item_to_selected.get(5).unwrap().get())
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Cross-package integration: create_selection -> to_map_with_eq + intersection(to_set)
test "rxList spec: create_selection + to_map_with_eq + intersection(to_set) allSelected chain" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let tasks = @list.RxList::new(rt, [
      { id: 10, score: 1, },
      { id: 20, score: 2, },
    ])
    let selected_ids = @set.RxSet::empty(rt)
    let task_ids = @list_ops.map(tasks, fn(t : ScoreItem) { t.id })
    let task_ids_sel = @selection.create_multi_selection(task_ids, selected_ids)
    let id_to_sel = @relational.to_map_with_eq(task_ids_sel, eq=fn(a, b) {
      physical_equal(a, b)
    })
    let current_selected = selected_ids.intersection(
      @relational.to_set(task_ids),
    )
    let all_selected = @core.Computed::new(rt, fn() {
      let len = task_ids.length().get()
      len > 0 && current_selected.size().get() == len
    })
    let obs1 = Ref(false)
    let obs2 = Ref(false)
    ignore(@core.autorun(rt, fn() { obs1.val = all_selected.get() }))
    ignore(@core.autorun(rt, fn() { obs2.val = all_selected.get() }))
    assert_false(obs1.val)
    assert_false(obs2.val)
    assert_false(id_to_sel.get(10).unwrap().get())

    selected_ids.add(10)
    assert_true(id_to_sel.get(10).unwrap().get())
    assert_false(obs1.val)

    selected_ids.add(20)
    assert_true(id_to_sel.get(20).unwrap().get())
    assert_true(obs1.val)
    assert_true(obs2.val)

    // Adding an unselected task turns all_selected back to false
    tasks.push({ id: 30, score: 3, })
    assert_false(obs1.val)
    assert_false(id_to_sel.get(30).unwrap().get())

    selected_ids.add(30)
    assert_true(obs1.val)
    assert_true(obs2.val)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// R-06: N >= 100 O(1) local notification, zero-flicker batch, and auto_reset 0 extra recomputes
test "R-06: N=100 single and multi selection O(1) local notification, zero-flicker batch, and auto_reset" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let n = 100
    let items : Array[Int32] = Array(capacity=n)
    let per_item_runs : Array[Int32] = Array(capacity=n)
    for i = 0; i < n; i = i + 1 {
      items.push(i)
      per_item_runs.push(0)
    }

    // 1. Single selection on 100 items
    let source = @list.RxList::new(rt, items)
    let selected = @core.Atom::new(rt, Some(0))
    let sel_list = @selection.create_single_selection(
      source,
      selected,
      auto_reset=true,
    )
    let total_runs = Ref(0)
    let mapped = @list_ops.map(sel_list, fn(entry) {
      let (item, flag) = entry
      @core.Computed::new(rt, fn() {
        total_runs.val = total_runs.val + 1
        per_item_runs[item] = per_item_runs[item] + 1
        flag.get()
      })
    })
    let init_vals = read_bool_computeds(mapped)
    assert_eq(init_vals.length(), 100)
    assert_true(init_vals[0])
    assert_false(init_vals[50])
    assert_eq(total_runs.val, 100)

    // Switch 0 -> 50: strictly +2, all 98 unaffected items have 0 extra runs
    selected.set(Some(50))
    let vals1 = read_bool_computeds(mapped)
    assert_false(vals1[0])
    assert_true(vals1[50])
    assert_eq(total_runs.val, 102)
    for i = 0; i < n; i = i + 1 {
      if i == 0 || i == 50 {
        assert_eq(per_item_runs[i], 2)
      } else {
        assert_eq(per_item_runs[i], 1)
      }
    }

    // Chained switch in a single batch: 50 -> 10 -> 99 (intermediate 10 has 0 flicker!)
    rt.batch(fn() {
      selected.set(Some(10))
      selected.set(Some(99))
    })
    let vals2 = read_bool_computeds(mapped)
    assert_false(vals2[50])
    assert_false(vals2[10])
    assert_true(vals2[99])
    assert_eq(total_runs.val, 104)
    assert_eq(per_item_runs[10], 1)
    assert_eq(per_item_runs[50], 3)
    assert_eq(per_item_runs[99], 2)

    // Round-trip switch in a single batch: 99 -> 25 -> 99 (strictly 0 extra runs!)
    rt.batch(fn() {
      selected.set(Some(25))
      selected.set(Some(99))
    })
    assert_true(read_bool_computeds(mapped)[99])
    assert_eq(total_runs.val, 104)
    assert_eq(per_item_runs[25], 1)

    // auto_reset deleting selected item 99: remaining 99 items have strictly 0 runs!
    ignore(source.splice(99, 1))
    assert_eq(selected.peek(), None)
    let vals3 = read_bool_computeds(mapped)
    assert_eq(vals3.length(), 99)
    assert_eq(total_runs.val, 104)

    // 2. Multi selection on 100 items
    let m_source = @list.RxList::new(rt, items)
    let m_selected = @set.RxSet::new(rt, [5])
    let m_sel_list = @selection.create_multi_selection(
      m_source,
      m_selected,
      auto_reset=true,
    )
    let m_total = Ref(0)
    let m_per : Array[Int32] = Array::make(n, 0)
    let m_mapped = @list_ops.map(m_sel_list, fn(entry) {
      let (item, flag) = entry
      @core.Computed::new(rt, fn() {
        m_total.val = m_total.val + 1
        m_per[item] = m_per[item] + 1
        flag.get()
      })
    })
    assert_true(read_bool_computeds(m_mapped)[5])
    assert_eq(m_total.val, 100)

    // Single add -> strictly +1 (99 items strictly 0)
    m_selected.add(77)
    assert_true(read_bool_computeds(m_mapped)[77])
    assert_eq(m_total.val, 101)
    for i = 0; i < n; i = i + 1 {
      if i == 77 {
        assert_eq(m_per[i], 2)
      } else {
        assert_eq(m_per[i], 1)
      }
    }

    // Single delete -> strictly +1
    m_selected.delete(5)
    assert_false(read_bool_computeds(m_mapped)[5])
    assert_eq(m_total.val, 102)
    assert_eq(m_per[5], 2)

    // Round-trip add + delete in one batch -> strictly +0
    rt.batch(fn() {
      m_selected.add(33)
      m_selected.delete(33)
    })
    assert_false(read_bool_computeds(m_mapped)[33])
    assert_eq(m_total.val, 102)
    assert_eq(m_per[33], 1)

    // auto_reset deleting selected item 77 -> removed from RxSet, 0 extra runs on remaining 99 items
    ignore(m_source.splice(77, 1))
    assert_false(m_selected.peek_has(77))
    assert_eq(read_bool_computeds(m_mapped).length(), 99)
    assert_eq(m_total.val, 102)

    // 3. Index-key selection on 100 items
    let i_source = @list.RxList::new(rt, items)
    let i_selected = @core.Atom::new(rt, Some(0))
    let i_sel_list = @selection.create_single_index_key_selection(
      i_source,
      i_selected,
      auto_reset=true,
    )
    let i_total = Ref(0)
    let i_mapped = @list_ops.map(i_sel_list, fn(entry) {
      let (_, flag) = entry
      @core.Computed::new(rt, fn() {
        i_total.val = i_total.val + 1
        flag.get()
      })
    })
    assert_true(read_bool_computeds(i_mapped)[0])
    assert_eq(i_total.val, 100)
    i_selected.set(Some(99))
    assert_true(read_bool_computeds(i_mapped)[99])
    assert_eq(i_total.val, 102)
    // Pop index 99 with auto_reset: resets i_selected, 0 extra runs on remaining 99 items
    ignore(i_source.pop())
    assert_eq(i_selected.peek(), None)
    assert_eq(read_bool_computeds(i_mapped).length(), 99)
    assert_eq(i_total.val, 102)

    // 4. Multi index-key selection on 100 items (+1 single toggle, +0 batch round-trip)
    let mi_source = @list.RxList::new(rt, items)
    let mi_selected = @set.RxSet::new(rt, [10])
    let mi_sel_list = @selection.create_multi_index_key_selection(
      mi_source,
      mi_selected,
      auto_reset=true,
    )
    let mi_total = Ref(0)
    let mi_mapped = @list_ops.map(mi_sel_list, fn(entry) {
      let (_, flag) = entry
      @core.Computed::new(rt, fn() {
        mi_total.val = mi_total.val + 1
        flag.get()
      })
    })
    assert_true(read_bool_computeds(mi_mapped)[10])
    assert_eq(mi_total.val, 100)
    mi_selected.add(99)
    assert_true(read_bool_computeds(mi_mapped)[99])
    assert_eq(mi_total.val, 101)
    rt.batch(fn() {
      mi_selected.add(42)
      mi_selected.delete(42)
    })
    assert_false(read_bool_computeds(mi_mapped)[42])
    assert_eq(mi_total.val, 101)
    ignore(mi_source.pop())
    assert_false(mi_selected.peek_has(99))
    assert_eq(read_bool_computeds(mi_mapped).length(), 99)
    assert_eq(mi_total.val, 101)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// B-01: Concurrent batch (selected + source) across ALL Single + auto_reset paths in D-05 and D-06
test "B-01: concurrent batch Single + auto_reset has zero stale true across Splice/SetAt/Clear/ReplaceAll" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    // D-05 Splice path
    let src1 = @list.RxList::new(rt, ["a", "b", "c"])
    let sel1 = @core.Atom::new(rt, Some("a"))
    let view1 = @selection.create_single_selection(src1, sel1, auto_reset=true)
    assert_eq(read_selection_flags(view1), [true, false, false])
    rt.batch(fn() {
      sel1.set(Some("b"))
      ignore(src1.splice(1, 1))
    })
    assert_eq(sel1.peek(), None)
    assert_eq(read_selection_flags(view1), [false, false])

    // D-05 SetAt path
    let src2 = @list.RxList::new(rt, ["a", "b", "c"])
    let sel2 = @core.Atom::new(rt, Some("a"))
    let view2 = @selection.create_single_selection(src2, sel2, auto_reset=true)
    rt.batch(fn() {
      sel2.set(Some("b"))
      src2.set(1, "x")
    })
    assert_eq(sel2.peek(), None)
    assert_eq(read_selection_flags(view2), [false, false, false])

    // D-05 Clear path
    let src3 = @list.RxList::new(rt, ["a", "b"])
    let sel3 = @core.Atom::new(rt, Some("a"))
    let view3 = @selection.create_single_selection(src3, sel3, auto_reset=true)
    rt.batch(fn() {
      sel3.set(Some("b"))
      src3.clear()
    })
    assert_eq(sel3.peek(), None)
    assert_eq(read_selection_flags(view3), [])
    // Re-inserting "a" after Clear must NOT be selected
    src3.push("a")
    assert_eq(read_selection_flags(view3), [false])

    // D-05 ReplaceAll path (keeps "a" while replacing "b" -> "d")
    let src4 = @list.RxList::new(rt, ["a", "b"])
    let sel4 = @core.Atom::new(rt, Some("a"))
    let view4 = @selection.create_single_selection(src4, sel4, auto_reset=true)
    rt.batch(fn() {
      sel4.set(Some("b"))
      src4.replace_data(["a", "d"])
    })
    assert_eq(sel4.peek(), None)
    assert_eq(read_selection_flags(view4), [false, false])

    // D-05 reverse order in batch: delete old selected while moving selection to surviving item
    let src5 = @list.RxList::new(rt, ["a", "b", "c"])
    let sel5 = @core.Atom::new(rt, Some("a"))
    let view5 = @selection.create_single_selection(src5, sel5, auto_reset=true)
    rt.batch(fn() {
      ignore(src5.splice(0, 1))
      sel5.set(Some("b"))
    })
    assert_eq(sel5.peek(), Some("b"))
    assert_eq(read_selection_flags(view5), [true, false])

    // D-05 Multi concurrent batch paths
    let src6 = @list.RxList::new(rt, ["a", "b", "c"])
    let sel6 = @set.RxSet::new(rt, ["a"])
    let view6 = @selection.create_multi_selection(src6, sel6, auto_reset=true)
    rt.batch(fn() {
      sel6.add("b")
      ignore(src6.splice(1, 1))
    })
    assert_eq(sel6.peek_array(), ["a"])
    assert_eq(read_selection_flags(view6), [true, false])
    rt.batch(fn() {
      ignore(src6.splice(1, 1))
      sel6.add("c")
    })
    assert_eq(sel6.peek_array(), ["a"])
    assert_eq(read_selection_flags(view6), [true])

    // D-06 Index-key Splice concurrent batch
    let idx_src1 = @list.RxList::new(rt, [10, 20, 30])
    let idx_sel1 = @core.Atom::new(rt, Some(0))
    let idx_view1 = @selection.create_single_index_key_selection(
      idx_src1,
      idx_sel1,
      auto_reset=true,
    )
    rt.batch(fn() {
      idx_sel1.set(Some(2))
      ignore(idx_src1.splice(2, 1))
    })
    assert_eq(idx_sel1.peek(), None)
    assert_eq(read_selection_flags(idx_view1), [false, false])

    // D-06 Index-key Clear concurrent batch
    let idx_src2 = @list.RxList::new(rt, [10, 20])
    let idx_sel2 = @core.Atom::new(rt, Some(0))
    let idx_view2 = @selection.create_single_index_key_selection(
      idx_src2,
      idx_sel2,
      auto_reset=true,
    )
    rt.batch(fn() {
      idx_sel2.set(Some(1))
      idx_src2.clear()
    })
    assert_eq(idx_sel2.peek(), None)
    assert_eq(read_selection_flags(idx_view2), [])
    idx_src2.push(99)
    assert_eq(read_selection_flags(idx_view2), [false])

    // D-06 Index-key ReplaceAll concurrent batch
    let idx_src3 = @list.RxList::new(rt, [10, 20, 30])
    let idx_sel3 = @core.Atom::new(rt, Some(0))
    let idx_view3 = @selection.create_single_index_key_selection(
      idx_src3,
      idx_sel3,
      auto_reset=true,
    )
    rt.batch(fn() {
      idx_sel3.set(Some(2))
      idx_src3.replace_data([100, 200])
    })
    assert_eq(idx_sel3.peek(), None)
    assert_eq(read_selection_flags(idx_view3), [false, false])

    // D-06 Index-key Multi concurrent batch: splice + delete in same batch
    let idx_src4 = @list.RxList::new(rt, [10, 20, 30, 40])
    let idx_sel4 = @set.RxSet::new(rt, [0, 2])
    let idx_view4 = @selection.create_multi_index_key_selection(
      idx_src4,
      idx_sel4,
      auto_reset=true,
    )
    rt.batch(fn() {
      ignore(idx_src4.splice(0, 1))
      idx_sel4.delete(2)
    })
    assert_eq(idx_sel4.peek_array(), [0])
    assert_eq(read_selection_flags(idx_view4), [true, false, false])
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// B-02: Out-of-bounds and negative selected indices grow/shrink safely without panic
test "B-02: create_index_key_selection handles out-of-bounds and negative indices safely" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    // Single OOB index with auto_reset=false
    let src1 = @list.RxList::new(rt, ["a", "b"])
    let sel1 = @core.Atom::new(rt, Some(2))
    let view1 = @selection.create_single_index_key_selection(
      src1,
      sel1,
      auto_reset=false,
    )
    assert_eq(read_selection_flags(view1), [false, false])

    // Grow via push -> index 2 enters range and lights up!
    src1.push("c")
    assert_eq(read_selection_flags(view1), [false, false, true])

    // Shrink via pop -> index 2 leaves range without panic
    ignore(src1.pop())
    assert_eq(read_selection_flags(view1), [false, false])
    assert_eq(sel1.peek(), Some(2))

    // Unshift while OOB -> index 2 enters range again!
    src1.unshift("z")
    assert_eq(read_selection_flags(view1), [false, false, true])

    // Negative index safety
    sel1.set(Some(-1))
    assert_eq(read_selection_flags(view1), [false, false, false])
    src1.unshift("y")
    assert_eq(read_selection_flags(view1), [false, false, false, false])
    ignore(src1.splice(0, 2))
    assert_eq(read_selection_flags(view1), [false, false])

    // Multi OOB + negative + valid mix
    let src2 = @list.RxList::new(rt, ["a", "b", "c"])
    let sel2 = @set.RxSet::new(rt, [-5, 0, 2, 3, 10])
    let view2 = @selection.create_multi_index_key_selection(
      src2,
      sel2,
      auto_reset=false,
    )
    assert_eq(read_selection_flags(view2), [true, false, true])

    // Unshift: indices 0, 2, 3 are now in range!
    src2.unshift("x")
    assert_eq(read_selection_flags(view2), [true, false, true, true])

    // Mid-splice shrink from 4 to 2: only index 0 stays in range
    ignore(src2.splice(0, 2))
    assert_eq(read_selection_flags(view2), [true, false])

    // Multi with auto_reset=true clears all idx >= new_len on shrink
    let src3 = @list.RxList::new(rt, ["a", "b", "c", "d"])
    let sel3 = @set.RxSet::new(rt, [0, 2, 3])
    let view3 = @selection.create_multi_index_key_selection(
      src3,
      sel3,
      auto_reset=true,
    )
    assert_eq(read_selection_flags(view3), [true, false, true, true])
    ignore(src3.splice(2, 2))
    assert_eq(sel3.peek_array(), [0])
    assert_eq(read_selection_flags(view3), [true, false])
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// N-02(1): Duplicate source elements preserve sibling indicators and defer auto_reset until last copy removed
test "N-02(1): duplicate source elements handle Splice, SetAt, Reorder, and auto_reset safely" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let source = @list.RxList::new(rt, ["a", "b", "a", "c", "a"])
    let selected = @core.Atom::new(rt, Some("a"))
    let view = @selection.create_single_selection(
      source,
      selected,
      auto_reset=true,
    )
    assert_eq(read_selection_flags(view), [true, false, true, false, true])

    // Delete first "a": remaining two "a"s stay true, auto_reset does NOT fire
    ignore(source.splice(0, 1))
    assert_eq(selected.peek(), Some("a"))
    assert_eq(read_selection_flags(view), [false, true, false, true])

    // Reorder (swap index 1 "a" with index 0 "b"), then delete index 0 ("a")
    source.swap(0, 1)
    assert_eq(read_selection_flags(view), [true, false, false, true])
    ignore(source.splice(0, 1))
    assert_eq(selected.peek(), Some("a"))
    assert_eq(read_selection_flags(view), [false, false, true])

    // SetAt replacing last remaining "a" at index 2 with "d" -> triggers auto_reset!
    source.set(2, "d")
    assert_eq(selected.peek(), None)
    assert_eq(read_selection_flags(view), [false, false, false])

    // Duplicate selection switching flips all duplicate copies together
    source.push("d")
    selected.set(Some("d"))
    assert_eq(read_selection_flags(view), [false, false, true, true])
    selected.set(Some("b"))
    assert_eq(read_selection_flags(view), [true, false, false, false])
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// All 5 ListPatch kinds on create_selection, create_selections, and create_index_key_selection (with non-Eq OpaqueItem)
test "all 5 ListPatch kinds across create_selection, create_selections, and non-Eq create_index_key_selection" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    // 1. create_selection Reorder = 0 downstream recomputations
    let src = @list.RxList::new(rt, [1, 2, 3, 4])
    let sel = @core.Atom::new(rt, Some(2))
    let view = @selection.create_single_selection(src, sel, auto_reset=true)
    let runs = Ref(0)
    let mapped = @list_ops.map(view, fn(entry) {
      let (_, flag) = entry
      @core.Computed::new(rt, fn() {
        runs.val = runs.val + 1
        flag.get()
      })
    })
    assert_eq(read_bool_computeds(mapped), [false, true, false, false])
    assert_eq(runs.val, 4)

    src.swap(1, 3)
    assert_eq(read_bool_computeds(mapped), [false, false, false, true])
    assert_eq(runs.val, 4)
    src.reposition(3, 0)
    assert_eq(read_bool_computeds(mapped), [true, false, false, false])
    assert_eq(runs.val, 4)
    src.sort_self(fn(a, b) { a.compare(b) })
    assert_eq(read_bool_computeds(mapped), [false, true, false, false])
    assert_eq(runs.val, 4)

    // ReplaceAll retaining selected item 2 -> auto_reset does NOT clear
    src.replace_data([10, 2, 20])
    assert_eq(sel.peek(), Some(2))
    assert_eq(read_bool_computeds(mapped), [false, true, false])

    // Clear -> auto_reset clears selected
    src.clear()
    assert_eq(sel.peek(), None)
    assert_eq(read_bool_computeds(mapped), [])

    // 2. create_selections with empty specs and mixed auto_reset specs across all 5 patches
    let msrc = @list.RxList::new(rt, ["a", "b", "c"])
    let empty_view = @selection.create_selections(msrc, [])
    assert_eq(empty_view.peek_length(), 3)
    assert_eq(empty_view.peek_at(0).unwrap().1.length(), 0)

    let ms1 = @core.Atom::new(rt, Some("a"))
    let ms2 = @set.RxSet::new(rt, ["b", "c"])
    let mview = @selection.create_selections(msrc, [
      (@selection.SelectionSource::Single(ms1), true),
      (@selection.SelectionSource::Multi(ms2), true),
    ])
    msrc.set(0, "x")
    assert_eq(ms1.peek(), None)
    msrc.swap(0, 2)
    assert_eq(
      mview.peek_array().map(fn(e) { (e.0, e.1[0].peek(), e.1[1].peek()) }),
      [("c", false, true), ("b", false, true), ("x", false, false)],
    )
    msrc.replace_data(["b", "y"])
    assert_eq(ms2.peek_array(), ["b"])
    msrc.clear()
    assert_eq(ms2.peek_array(), [])
    assert_eq(empty_view.peek_length(), 0)

    // 3. create_index_key_selection on non-Eq, non-Hash OpaqueItem across all 5 patches
    let osrc : @list.RxList[OpaqueItem] = @list.RxList::new(rt, [
      { label: "zero", },
      { label: "one", },
      { label: "two", },
      { label: "three", },
    ])
    let osel = @core.Atom::new(rt, Some(1))
    let oview = @selection.create_single_index_key_selection(
      osrc,
      osel,
      auto_reset=true,
    )
    assert_eq(read_selection_flags(oview), [false, true, false, false])

    // SetAt reuses indicator at same index!
    let ind1_before = oview.peek_at(1).unwrap().1
    osrc.set(1, { label: "ONE", })
    let ind1_after = oview.peek_at(1).unwrap().1
    assert_true(physical_equal(ind1_before, ind1_after))
    assert_eq(oview.peek_at(1).unwrap().0.label, "ONE")
    assert_eq(read_selection_flags(oview), [false, true, false, false])

    // Reorder (swap 1 and 3): index 1 stays selected (now holds "three"), index 3 becomes false (holds "ONE")
    osrc.swap(1, 3)
    assert_eq(oview.peek_at(1).unwrap().0.label, "three")
    assert_eq(read_selection_flags(oview), [false, true, false, false])

    // Reposition 0 -> 2
    osrc.reposition(0, 2)
    assert_eq(read_selection_flags(oview), [false, true, false, false])

    // ReplaceAll shrinking to 1 element -> auto_reset clears Some(1)
    osrc.replace_data([{ label: "only", }])
    assert_eq(osel.peek(), None)
    assert_eq(read_selection_flags(oview), [false])

    // Clear
    osel.set(Some(0))
    assert_eq(read_selection_flags(oview), [true])
    osrc.clear()
    assert_eq(osel.peek(), None)
    assert_eq(read_selection_flags(oview), [])
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// QueueScheduler: deferred coalesced flush & disposal before flush leaves zero residuals
test "QueueScheduler defers selection updates and cleans up when disposed before flush" {
  let rt = @core.Runtime::new()
  let q = @core.QueueScheduler::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let source = @list.RxList::new(rt, [1, 2, 3])
    let selected = @core.Atom::new(rt, Some(1))
    let idx_sel = @set.RxSet::new(rt, [0])

    let v1 = @selection.create_single_selection(
      source,
      selected,
      auto_reset=true,
      scheduler=q,
    )
    let v2 = @selection.create_multi_index_key_selection(
      source,
      idx_sel,
      auto_reset=true,
      scheduler=q,
    )

    // Mutate without flushing
    selected.set(Some(2))
    selected.set(Some(3))
    source.push(4)
    idx_sel.add(3)
    assert_eq(read_selection_flags(v1), [true, false, false])
    assert_eq(read_selection_flags(v2), [true, false, false])

    // Flush coalesces everything cleanly
    q.flush()
    assert_eq(read_selection_flags(v1), [false, false, true, false])
    assert_eq(read_selection_flags(v2), [true, false, false, true])

    // Queue more mutations and dispose BEFORE flushing
    source.splice(0, 2) |> ignore
    selected.set(Some(4))
    idx_sel.add(1)
  })
  scope.dispose()
  // Flushing stale scheduled tasks after dispose must be a safe no-op
  q.flush()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic create_selection rejects cross-Runtime RxSet" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let source = @list.RxList::new(rt1, [1, 2])
  let foreign_set = @set.RxSet::new(rt2, [1])
  ignore(@selection.create_multi_selection(source, foreign_set))
}

///|
test "panic create_selection rejects read-only RxSet with auto_reset=true" {
  let rt = @core.Runtime::new()
  let source = @list.RxList::new(rt, [1, 2, 3])
  let readonly_set = @relational.to_set(source)
  ignore(
    @selection.create_multi_selection(source, readonly_set, auto_reset=true),
  )
}

///|
test "panic create_selections rejects read-only RxSet with auto_reset=true" {
  let rt = @core.Runtime::new()
  let source = @list.RxList::new(rt, [1, 2, 3])
  let readonly_set = @relational.to_set(source)
  ignore(
    @selection.create_selections(source, [
      (@selection.SelectionSource::Multi(readonly_set), true),
    ]),
  )
}

///|
test "panic create_index_key_selection rejects cross-Runtime RxSet" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let source = @list.RxList::new(rt1, ["a", "b"])
  let foreign_set = @set.RxSet::new(rt2, [0])
  ignore(@selection.create_multi_index_key_selection(source, foreign_set))
}

///|
test "panic create_index_key_selection rejects read-only RxSet with auto_reset=true" {
  let rt = @core.Runtime::new()
  let idx_source = @list.RxList::new(rt, [0, 1])
  let readonly_idx_set = @relational.to_set(idx_source)
  let source = @list.RxList::new(rt, ["a", "b"])
  ignore(
    @selection.create_multi_index_key_selection(
      source,
      readonly_idx_set,
      auto_reset=true,
    ),
  )
}

///|
test "panic mutating read-only create_selection output aborts" {
  let rt = @core.Runtime::new()
  let source = @list.RxList::new(rt, [1, 2])
  let selected = @core.Atom::new(rt, Some(1))
  let view = @selection.create_single_selection(source, selected)
  view.clear()
}

///|
test "issue-8: auto_reset preserves absent selected values across Splice/SetAt/ReplaceAll/Clear" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    // 1. Single selection with absent value
    let src = @list.RxList::new(rt, ["a", "b", "c"])
    let sel : @core.Atom[String?] = @core.Atom::new(rt, Some("external"))
    let view = @selection.create_single_selection(src, sel, auto_reset=true)
    assert_eq(read_selection_flags(view), [false, false, false])

    ignore(src.splice(0, 1))
    assert_eq(sel.peek(), Some("external"))
    src.set(0, "x")
    assert_eq(sel.peek(), Some("external"))
    src.replace_data(["p", "q"])
    assert_eq(sel.peek(), Some("external"))
    src.clear()
    assert_eq(sel.peek(), Some("external"))

    // Once "external" enters the list, it lights up; subsequent clear resets it.
    src.push("external")
    assert_eq(read_selection_flags(view), [true])
    src.clear()
    assert_eq(sel.peek(), None)

    // 2. Multi selection preserving absent values while resetting removed source values
    let msrc = @list.RxList::new(rt, ["a", "b", "c"])
    let msel = @set.RxSet::new(rt, ["a", "b", "external"])
    let mview = @selection.create_multi_selection(msrc, msel, auto_reset=true)
    assert_eq(read_selection_flags(mview), [true, true, false])

    // ReplaceAll retains "a", removes "b", leaves "external" untouched
    msrc.replace_data(["a", "d"])
    assert_true(msel.peek_has("a"))
    assert_false(msel.peek_has("b"))
    assert_true(msel.peek_has("external"))
    assert_eq(read_selection_flags(mview), [true, false])

    // Clear removes "a", keeps "external"
    msrc.clear()
    assert_false(msel.peek_has("a"))
    assert_true(msel.peek_has("external"))
    assert_eq(msel.peek_size(), 1)

    // 3. create_selections mixed Single + Multi with absent values
    let ssrc = @list.RxList::new(rt, ["k1", "k2"])
    let ss1 : @core.Atom[String?] = @core.Atom::new(rt, Some("ghost"))
    let ss2 = @set.RxSet::new(rt, ["k1", "ghost"])
    let sview = @selection.create_selections(ssrc, [
      (@selection.SelectionSource::Single(ss1), true),
      (@selection.SelectionSource::Multi(ss2), true),
    ])
    ssrc.clear()
    assert_eq(ss1.peek(), Some("ghost"))
    assert_false(ss2.peek_has("k1"))
    assert_true(ss2.peek_has("ghost"))
    assert_eq(sview.peek_length(), 0)
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "issue-8: bulk empty-to-200 push_all, full splice clear/replace, Multi small-vs-large auto_reset" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let batch1 : Array[Int32] = Array(capacity=200)
    let batch2 : Array[Int32] = Array(capacity=200)
    for i = 0; i < 200; i = i + 1 {
      batch1.push(i)
      batch2.push(i + 100)
    }

    // Single selection starting from empty source
    let src = @list.RxList::empty(rt)
    let sel : @core.Atom[Int32?] = @core.Atom::new(rt, Some(150))
    let view = @selection.create_single_selection(src, sel, auto_reset=true)
    src.push_all(batch1)
    assert_eq(view.peek_length(), 200)
    assert_true(view.peek_at(150).unwrap().1.peek())
    assert_false(view.peek_at(50).unwrap().1.peek())

    // ReplaceAll retaining 150 -> does NOT reset, indicator stays synced
    src.replace_data(batch2)
    assert_eq(sel.peek(), Some(150))
    assert_true(view.peek_at(50).unwrap().1.peek())

    // Full-range splice replacing entire list without 150 -> resets to None
    ignore(src.splice(0, 200, inserted=[1, 2, 3]))
    assert_eq(sel.peek(), None)
    assert_eq(read_selection_flags(view), [false, false, false])

    // Full-range splice deleting entire list (ins_len == 0)
    sel.set(Some(2))
    assert_eq(read_selection_flags(view), [false, true, false])
    ignore(src.splice(0, 3))
    assert_eq(sel.peek(), None)
    assert_eq(view.peek_length(), 0)

    // Multi selection: |set| < |deleted| (2 selected out of 200) on ReplaceAll & Clear
    let msrc = @list.RxList::new(rt, batch1)
    let msel = @set.RxSet::new(rt, [10, 150, 999])
    let mview = @selection.create_multi_selection(msrc, msel, auto_reset=true)
    msrc.replace_data(batch2)
    assert_false(msel.peek_has(10))
    assert_true(msel.peek_has(150))
    assert_true(msel.peek_has(999))
    assert_true(mview.peek_at(50).unwrap().1.peek())

    // Multi selection: |set| > |deleted| (50 selected, deleting 1 item)
    for i = 100; i < 150; i = i + 1 {
      msel.add(i)
    }
    ignore(msrc.splice(0, 1))
    assert_false(msel.peek_has(100))
    assert_true(msel.peek_has(101))
    assert_true(msel.peek_has(150))

    msrc.clear()
    assert_eq(msel.peek_size(), 1)
    assert_true(msel.peek_has(999))
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "issue-8: multi-element Swap and Reposition (overlapping & non-overlapping) keep slots synced" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    let src = @list.RxList::new(rt, [0, 1, 2, 3, 4, 5, 6, 7])
    let sel = @core.Atom::new(rt, Some(2))
    let view = @selection.create_single_selection(src, sel, auto_reset=true)
    let idx_sel = @core.Atom::new(rt, Some(2))
    let idx_view = @selection.create_single_index_key_selection(
      src,
      idx_sel,
      auto_reset=true,
    )
    let runs = Ref(0)
    let mapped = @list_ops.map(view, fn(entry) {
      let (_, flag) = entry
      @core.Computed::new(rt, fn() {
        runs.val += 1
        flag.get()
      })
    })
    assert_eq(read_bool_computeds(mapped), [
      false, false, true, false, false, false, false, false,
    ])
    assert_eq(runs.val, 8)

    // Multi-element swap: [1,2,3] <-> [5,6,7]
    src.swap(1, 5, limit=3)
    assert_eq(src.peek_array(), [0, 5, 6, 7, 4, 1, 2, 3])
    assert_eq(read_bool_computeds(mapped), [
      false, false, false, false, false, false, true, false,
    ])
    assert_eq(runs.val, 8)
    assert_eq(read_selection_flags(idx_view), [
      false, false, true, false, false, false, false, false,
    ])

    // Multi-element overlapping backward reposition: [4,1,2] at 4..7 -> 2..5
    src.reposition(4, 2, limit=3)
    assert_eq(src.peek_array(), [0, 5, 4, 1, 2, 6, 7, 3])
    assert_eq(read_bool_computeds(mapped), [
      false, false, false, false, true, false, false, false,
    ])
    assert_eq(runs.val, 8)
    assert_eq(read_selection_flags(idx_view), [
      false, false, true, false, false, false, false, false,
    ])

    // Multi-element overlapping forward reposition: [5,4,1] at 1..4 -> 2..5
    src.reposition(1, 2, limit=3)
    assert_eq(src.peek_array(), [0, 2, 5, 4, 1, 6, 7, 3])
    assert_eq(read_bool_computeds(mapped), [
      false, true, false, false, false, false, false, false,
    ])
    assert_eq(runs.val, 8)
    assert_eq(read_selection_flags(idx_view), [
      false, false, true, false, false, false, false, false,
    ])

    // Delete moved selected element at index 1 -> proves slot_indicators stayed aligned!
    ignore(src.splice(1, 1))
    assert_eq(sel.peek(), None)
    assert_eq(read_selection_flags(view), [
      false, false, false, false, false, false, false,
    ])
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "issue-8: re-entrant source and selection mutation during reconcile_single" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(() => {
    // Case 1: subscriber on old indicator removes the newly selected item re-entrantly
    let src1 = @list.RxList::new(rt, ["a", "b", "c"])
    let sel1 = @core.Atom::new(rt, Some("a"))
    let view1 = @selection.create_single_selection(src1, sel1, auto_reset=true)
    let flag_a = view1.peek_at(0).unwrap().1
    let triggered1 = Ref(false)
    ignore(
      @core.autorun(rt, fn() {
        if !flag_a.get() && !triggered1.val {
          triggered1.val = true
          // Delete "b" while switching "a" -> "b"
          ignore(src1.splice(1, 1))
        }
      }),
    )
    sel1.set(Some("b"))
    assert_eq(sel1.peek(), None)
    assert_eq(read_selection_flags(view1), [false, false])

    // Case 2: subscriber on old indicator pushes a duplicate of newly selected item
    let src2 = @list.RxList::new(rt, ["a", "b"])
    let sel2 = @core.Atom::new(rt, Some("a"))
    let view2 = @selection.create_single_selection(src2, sel2, auto_reset=true)
    let flag_a2 = view2.peek_at(0).unwrap().1
    let triggered2 = Ref(false)
    ignore(
      @core.autorun(rt, fn() {
        if !flag_a2.get() && !triggered2.val {
          triggered2.val = true
          src2.push("b")
        }
      }),
    )
    sel2.set(Some("b"))
    assert_eq(sel2.peek(), Some("b"))
    assert_eq(read_selection_flags(view2), [false, true, true])
    sel2.set(Some("a"))
    assert_eq(read_selection_flags(view2), [true, false, false])

    // Case 3: subscriber on old indicator re-entrantly switches selected to "c"
    let src3 = @list.RxList::new(rt, ["a", "b", "c"])
    let sel3 = @core.Atom::new(rt, Some("a"))
    let view3 = @selection.create_single_selection(src3, sel3, auto_reset=true)
    let flag_a3 = view3.peek_at(0).unwrap().1
    let triggered3 = Ref(false)
    ignore(
      @core.autorun(rt, fn() {
        if !flag_a3.get() && !triggered3.val {
          triggered3.val = true
          sel3.set(Some("c"))
        }
      }),
    )
    sel3.set(Some("b"))
    assert_eq(sel3.peek(), Some("c"))
    assert_eq(read_selection_flags(view3), [false, false, true])

    // Case 4: Multi selection with duplicate copies defers auto_reset until last copy removed
    let msrc = @list.RxList::new(rt, ["a", "b", "a", "c"])
    let msel = @set.RxSet::new(rt, ["a", "b"])
    let mview = @selection.create_multi_selection(msrc, msel, auto_reset=true)
    assert_eq(read_selection_flags(mview), [true, true, true, false])
    // Remove primary copy of "a": second copy remains true, "a" stays in msel
    ignore(msrc.splice(0, 1))
    assert_true(msel.peek_has("a"))
    assert_eq(read_selection_flags(mview), [true, true, false])
    // Toggle "a" off and on in msel via promoted primary indicator
    msel.delete("a")
    assert_eq(read_selection_flags(mview), [true, false, false])
    msel.add("a")
    assert_eq(read_selection_flags(mview), [true, true, false])
    // Remove last remaining copy of "a" -> auto_reset deletes "a" from msel
    ignore(msrc.splice(1, 1))
    assert_false(msel.peek_has("a"))
    assert_true(msel.peek_has("b"))
    assert_eq(read_selection_flags(mview), [true, false])
  })
  scope.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "create_selection issue #12: single-pass monotone splice compaction preserves surviving indicators and auto_reset" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let src = root.with_scope(fn() {
    @list.RxList::new(rt, Array::makei(100, fn(i) { i }))
  })
  let selected = root.with_scope(fn() { @core.Atom::new(rt, Some(10)) })
  let sel_list = root.with_scope(fn() {
    @selection.create_single_selection(src, selected, auto_reset=true)
  })
  // Capture surviving indicator handle for item 10 and item 50
  let ind10_before = sel_list.peek_at(10).unwrap().1
  let ind50_before = sel_list.peek_at(50).unwrap().1
  assert_true(ind10_before.peek())
  assert_false(ind50_before.peek())

  let shadow : Array[Int32] = Array::makei(100, fn(i) { i })
  let mut batch_count : Int32 = 0
  let mut mismatch = false
  root.with_scope(fn() {
    ignore(
      sel_list.on_change(fn(patches) {
        batch_count += 1
        for p in patches {
          match p {
            @patch.ListPatch::Splice(start~, delete_count~, deleted~, inserted~) => {
              if deleted.length() != delete_count {
                mismatch = true
              }
              for _k = 0; _k < delete_count; _k = _k + 1 {
                ignore(shadow.remove(start))
              }
              for k = 0; k < inserted.length(); k = k + 1 {
                shadow.insert(start + k, inserted[k].0)
              }
            }
            _ => ()
          }
        }
      }),
    )
  })

  // Emit 25 monotone splices in one batch (removes odd indices 1,3,5,...,49 and inserts 1000+k at some points)
  rt.batch(fn() {
    let mut offset : Int32 = 0
    for i = 1; i < 50; i = i + 2 {
      ignore(src.splice(i - offset, 1))
      offset += 1
    }
    ignore(src.splice(50 - offset, 0, inserted=[1000, 1001]))
  })
  assert_false(mismatch)
  assert_eq(batch_count, 1)
  assert_eq(sel_list.peek_length(), 77)
  assert_eq(sel_list.peek_array().map(fn(p) { p.0 }), shadow)
  // Surviving indicators kept exact object identity!
  assert_true(physical_equal(sel_list.peek_at(5).unwrap().1, ind10_before))
  assert_true(ind10_before.peek())
  assert_true(physical_equal(sel_list.peek_at(27).unwrap().1, ind50_before))
  assert_eq(selected.peek(), Some(10))

  // Now remove item 10 along with other items in a monotone splice batch -> auto_reset fires!
  rt.batch(fn() {
    ignore(src.splice(0, 1))
    ignore(src.splice(4, 1)) // item 10 was at index 5, now index 4
    ignore(src.splice(10, 1))
  })
  assert_eq(selected.peek(), None)
  assert_false(ind10_before.is_alive())
  assert_eq(sel_list.peek_array().map(fn(p) { p.0 }), shadow)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "create_multi_selection issue #12: monotone splice compaction with Multi auto_reset" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let src = root.with_scope(fn() {
    @list.RxList::new(rt, Array::makei(40, fn(i) { i }))
  })
  let selected = root.with_scope(fn() { @set.RxSet::new(rt, [2, 10, 20, 35]) })
  let sel_list = root.with_scope(fn() {
    @selection.create_multi_selection(src, selected, auto_reset=true)
  })
  let ind20 = sel_list.peek_at(20).unwrap().1
  assert_true(ind20.peek())

  // Delete indices 2, 10, 35 in a monotone batch (keeping 20)
  rt.batch(fn() {
    ignore(src.splice(2, 1)) // removes 2
    ignore(src.splice(9, 1)) // removes 10
    ignore(src.splice(33, 1)) // removes 35
  })
  assert_eq(sel_list.peek_length(), 37)
  assert_false(selected.peek_has(2))
  assert_false(selected.peek_has(10))
  assert_true(selected.peek_has(20))
  assert_false(selected.peek_has(35))
  assert_true(ind20.is_alive())
  assert_true(ind20.peek())

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
