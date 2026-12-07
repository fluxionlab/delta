///|
struct NonEqItem {
  label : String
}

///|
struct KeyedTag {
  key : Int32
  tag : String
}

///|
test "constructors, defensive copies, non-Eq payloads, and basic accessors" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let init : Array[Int32] = [10, 20, 30]
  let (list, empty) : (@list.RxList[Int32], @list.RxList[Int32]) = root.with_scope(fn() {
      (@list.RxList::new(rt, init), @list.RxList::empty(rt))
    },
  )
  // Mutating input array after construction does not affect list
  init.push(999)
  assert_eq(list.peek_array(), [10, 20, 30])
  assert_eq(list.peek_length(), 3)
  assert_eq(list.peek_at(0), Some(10))
  assert_eq(list.peek_at(2), Some(30))
  assert_eq(list.peek_at(-1), None)
  assert_eq(list.peek_at(3), None)
  assert_false(list.is_readonly())
  assert_true(list.is_alive())
  assert_true(physical_equal(list.runtime(), rt))
  assert_true(list.scope().is_alive())
  assert_true(list.patch_channel().is_alive())

  // Defensive copies on peek_array and to_array
  let snap1 = list.peek_array()
  snap1.push(777)
  let snap2 = list.to_array()
  snap2[0] = -1
  assert_eq(list.peek_array(), [10, 20, 30])

  assert_eq(empty.peek_length(), 0)
  assert_eq(empty.peek_array(), [])
  assert_eq(empty.peek_at(0), None)

  // Non-Eq elements work cleanly across mutations
  let items = root.with_scope(fn() {
    @list.RxList::new(rt, [{ label: "a", }, { label: "b", }])
  })
  items.push({ label: "c", })
  items.set(1, { label: "B", })
  items.swap(0, 2)
  assert_eq(items.peek_at(0).map(fn(x) { x.label }), Some("c"))
  assert_eq(items.peek_at(1).map(fn(x) { x.label }), Some("B"))
  assert_eq(items.peek_at(2).map(fn(x) { x.label }), Some("a"))

  // Dispose is idempotent
  list.dispose()
  list.dispose()
  assert_false(list.is_alive())
  assert_false(list.scope().is_alive())
  assert_false(list.patch_channel().is_alive())

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "push, push_all, pop, shift, unshift, unshift_all and exact ListPatch emissions" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches : Array[@patch.ListPatch[Int32]] = []
  let list = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::empty(rt)
    ignore(
      l.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          patches.push(batch[i])
        }
      }),
    )
    l
  })

  // Empty pop / shift / push_all([]) / unshift_all([]) are no-ops
  assert_eq(list.pop(), None)
  assert_eq(list.shift(), None)
  list.push_all([])
  list.unshift_all([])
  assert_eq(patches.length(), 0)

  list.push(2)
  let extra = [3, 4]
  list.push_all(extra)
  extra.push(999)
  list.unshift(1)
  let head_items = [-1, 0]
  list.unshift_all(head_items)
  head_items.push(888)
  assert_eq(list.peek_array(), [-1, 0, 1, 2, 3, 4])

  assert_eq(list.pop(), Some(4))
  assert_eq(list.shift(), Some(-1))
  assert_eq(list.peek_array(), [0, 1, 2, 3])

  assert_eq(patches, [
    @patch.ListPatch::Splice(start=0, delete_count=0, deleted=[], inserted=[2]),
    @patch.ListPatch::Splice(start=1, delete_count=0, deleted=[], inserted=[
      3, 4,
    ]),
    @patch.ListPatch::Splice(start=0, delete_count=0, deleted=[], inserted=[1]),
    @patch.ListPatch::Splice(start=0, delete_count=0, deleted=[], inserted=[
      -1, 0,
    ]),
    @patch.ListPatch::Splice(start=5, delete_count=1, deleted=[4], inserted=[]),
    @patch.ListPatch::Splice(start=0, delete_count=1, deleted=[-1], inserted=[]),
  ])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "splice full boundaries: negative, clamp, grow, shrink, same-len, pure append/clear, no-op" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches : Array[@patch.ListPatch[Int32]] = []
  let list = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    ignore(
      l.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          patches.push(batch[i])
        }
      }),
    )
    l
  })

  // No-op variants
  assert_eq(list.splice(2, 0), [])
  assert_eq(list.splice(2, -3), [])
  assert_eq(list.splice(100, 5), [])
  assert_eq(patches.length(), 0)

  // Negative start and returned deleted defensive copy
  let d1 = list.splice(-2, 1)
  assert_eq(d1, [4])
  d1.push(999)
  assert_eq(list.peek_array(), [1, 2, 3, 5])

  // Extreme negative start clamps to 0; negative delete_count clamps to 0 but inserts
  assert_eq(list.splice(-100, -5, inserted=[0]), [])
  assert_eq(list.peek_array(), [0, 1, 2, 3, 5])

  // Grow in middle (delete 1, insert 3)
  assert_eq(list.splice(2, 1, inserted=[20, 21, 22]), [2])
  assert_eq(list.peek_array(), [0, 1, 20, 21, 22, 3, 5])

  // Shrink in middle (delete 3, insert 1)
  assert_eq(list.splice(2, 3, inserted=[200]), [20, 21, 22])
  assert_eq(list.peek_array(), [0, 1, 200, 3, 5])

  // Same-length replace in middle (delete 2, insert 2)
  assert_eq(list.splice(1, 2, inserted=[10, 20]), [1, 200])
  assert_eq(list.peek_array(), [0, 10, 20, 3, 5])

  // Out-of-range start clamps to len (pure append)
  assert_eq(list.splice(999, 5, inserted=[6, 7]), [])
  assert_eq(list.peek_array(), [0, 10, 20, 3, 5, 6, 7])

  // Excessive delete_count clamps to remaining tail
  assert_eq(list.splice(5, 100), [6, 7])
  assert_eq(list.peek_array(), [0, 10, 20, 3, 5])

  // Pure clear via splice(0, 999)
  assert_eq(list.splice(0, 999), [0, 10, 20, 3, 5])
  assert_eq(list.peek_array(), [])

  // Empty list splice delete is no-op
  assert_eq(list.splice(0, 10), [])

  assert_eq(patches, [
    @patch.ListPatch::Splice(start=3, delete_count=1, deleted=[4], inserted=[]),
    @patch.ListPatch::Splice(start=0, delete_count=0, deleted=[], inserted=[0]),
    @patch.ListPatch::Splice(start=2, delete_count=1, deleted=[2], inserted=[
      20, 21, 22,
    ]),
    @patch.ListPatch::Splice(start=2, delete_count=3, deleted=[20, 21, 22], inserted=[
      200,
    ]),
    @patch.ListPatch::Splice(start=1, delete_count=2, deleted=[1, 200], inserted=[
      10, 20,
    ]),
    @patch.ListPatch::Splice(start=5, delete_count=0, deleted=[], inserted=[
      6, 7,
    ]),
    @patch.ListPatch::Splice(start=5, delete_count=2, deleted=[6, 7], inserted=[]),
    @patch.ListPatch::Splice(
      start=0,
      delete_count=5,
      deleted=[0, 10, 20, 3, 5],
      inserted=[],
    ),
  ])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "set, replace_data, and clear emit exact patches and respect no-ops" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let patches : Array[@patch.ListPatch[Int32]] = []
  let len_runs = Ref(0)
  let list = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::empty(rt)
    ignore(
      l.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          patches.push(batch[i])
        }
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        len_runs.val += 1
        ignore(l.length().get())
      }),
    )
    l
  })
  assert_eq(len_runs.val, 1)

  // Empty clear and empty replace_data([]) are no-ops
  list.clear()
  list.replace_data([])
  assert_eq(patches.length(), 0)
  assert_eq(len_runs.val, 1)

  // replace_data from empty -> non-empty
  let src = [10, 20, 30]
  list.replace_data(src)
  src[0] = -1
  assert_eq(list.peek_array(), [10, 20, 30])
  assert_eq(list.length().peek(), 3)
  assert_eq(len_runs.val, 2)

  // set does NOT trigger length_atom
  list.set(1, 200)
  assert_eq(list.peek_array(), [10, 200, 30])
  assert_eq(len_runs.val, 2)

  // replace_data same length does NOT trigger length_atom
  list.replace_data([1, 2, 3])
  assert_eq(list.peek_array(), [1, 2, 3])
  assert_eq(len_runs.val, 2)

  // clear emits Clear(deleted~) and updates length
  list.clear()
  assert_eq(list.peek_array(), [])
  assert_eq(list.length().peek(), 0)
  assert_eq(len_runs.val, 3)

  // Second clear is no-op
  list.clear()
  assert_eq(len_runs.val, 3)

  assert_eq(patches, [
    @patch.ListPatch::ReplaceAll(old_items=[], new_items=[10, 20, 30]),
    @patch.ListPatch::SetAt(index=1, old_value=20, new_value=200),
    @patch.ListPatch::ReplaceAll(old_items=[10, 200, 30], new_items=[1, 2, 3]),
    @patch.ListPatch::Clear(deleted=[1, 2, 3]),
  ])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "reposition, swap, reorder, reorder_with_info, and sort_self boundaries + stability" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let received : Array[@patch.ReorderInfo] = []
  let list = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    ignore(
      l.on_change(fn(batch) {
        for i = 0; i < batch.length(); i = i + 1 {
          match batch[i] {
            @patch.ListPatch::Reorder(info) => received.push(info)
            _ => abort("unexpected non-reorder patch")
          }
        }
      }),
    )
    l
  })

  // reposition forward single: [1,2,3,4,5] -> [1,3,4,2,5]
  list.reposition(1, 3)
  assert_eq(list.peek_array(), [1, 3, 4, 2, 5])
  assert_eq(received.length(), 1)
  assert_eq(received[0].kind, @patch.ReorderKind::Reposition)
  assert_eq(received[0].affected_range, Some((1, 3)))
  assert_eq(received[0].moved_count, 3)
  assert_eq(received[0].start, Some(1))
  assert_eq(received[0].new_start, Some(3))
  assert_eq(received[0].limit, Some(1))
  assert_eq(received[0].new_index_of(1), Some(3))

  // reposition backward single: [1,3,4,2,5] -> [1,2,3,4,5]
  list.reposition(3, 1)
  assert_eq(list.peek_array(), [1, 2, 3, 4, 5])

  // reposition head -> tail & tail -> head
  list.reposition(0, 4)
  assert_eq(list.peek_array(), [2, 3, 4, 5, 1])
  list.reposition(4, 0)
  assert_eq(list.peek_array(), [1, 2, 3, 4, 5])

  // reposition start == new_start is no-op
  let before_noop = received.length()
  list.reposition(2, 2)
  list.reposition(1, 1, limit=3)
  assert_eq(received.length(), before_noop)

  // swap single and head-with-tail
  list.swap(1, 3)
  assert_eq(list.peek_array(), [1, 4, 3, 2, 5])
  let swap_info = received[received.length() - 1]
  assert_eq(swap_info.kind, @patch.ReorderKind::Swap)
  assert_eq(swap_info.affected_range, Some((1, 3)))
  assert_eq(swap_info.moved_count, 2)
  assert_eq(swap_info.start, Some(1))
  assert_eq(swap_info.new_start, Some(3))
  assert_eq(swap_info.limit, Some(1))
  assert_eq(swap_info.new_index_of(1), Some(3))
  assert_eq(swap_info.new_index_of(3), Some(1))

  list.swap(4, 0)
  assert_eq(list.peek_array(), [5, 4, 3, 2, 1])

  // swap start == new_start is no-op
  let before_swap_noop = received.length()
  list.swap(2, 2)
  list.swap(0, 0, limit=2)
  assert_eq(received.length(), before_swap_noop)

  // reorder: empty & identity permutations are no-ops (N-03 contract)
  list.reorder([])
  list.reorder([(0, 0), (1, 1), (2, 2)])
  assert_eq(received.length(), before_swap_noop)

  // reorder partial permutation with stationary + moved entries
  list.reorder([(0, 0), (1, 3), (3, 1)])
  assert_eq(list.peek_array(), [5, 2, 3, 4, 1])
  let reo_info = received[received.length() - 1]
  assert_eq(reo_info.kind, @patch.ReorderKind::Reorder)
  assert_eq(reo_info.affected_range, Some((1, 3)))
  assert_eq(reo_info.moved_count, 2)

  // reorder_with_info preserves caller metadata verbatim and short-circuits identity
  let custom_info = @patch.ReorderInfo::from_moves(
    Reposition,
    [(0, 4), (4, 0)],
    start=0,
    new_start=4,
    limit=1,
  )
  list.reorder_with_info(custom_info)
  assert_eq(list.peek_array(), [1, 2, 3, 4, 5])
  assert_eq(received[received.length() - 1], custom_info)

  let ident_info = @patch.ReorderInfo::from_moves(Sort, [(0, 0), (1, 1)])
  let before_ident = received.length()
  list.reorder_with_info(ident_info)
  assert_eq(received.length(), before_ident)

  // sort_self on already-sorted list is a no-op (N-03 contract)
  list.sort_self(fn(a, b) { a - b })
  assert_eq(list.peek_array(), [1, 2, 3, 4, 5])
  assert_eq(received.length(), before_ident)

  // sort_self descending emits Reorder(kind=Sort)
  list.sort_self(fn(a, b) { b - a })
  assert_eq(list.peek_array(), [5, 4, 3, 2, 1])
  let sort_info = received[received.length() - 1]
  assert_eq(sort_info.kind, @patch.ReorderKind::Sort)
  assert_eq(sort_info.moved_count, 4)
  assert_eq(sort_info.affected_range, Some((0, 4)))
  assert_eq(sort_info.new_index_of(2), Some(2))

  // Multi-item block reposition and swap
  let block = root.with_scope(fn() {
    @list.RxList::new(rt, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
  })
  block.reposition(1, 3, limit=5)
  assert_eq(block.peek_array(), [1, 7, 8, 2, 3, 4, 5, 6, 9, 10])
  block.reposition(3, 1, limit=5)
  assert_eq(block.peek_array(), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
  block.swap(1, 3, limit=2)
  assert_eq(block.peek_array(), [1, 4, 5, 2, 3, 6, 7, 8, 9, 10])

  // Block-to-tail and tail-block-to-head
  let six = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3, 4, 5, 6]) })
  six.reposition(1, 4, limit=2)
  assert_eq(six.peek_array(), [1, 4, 5, 6, 2, 3])
  six.reposition(4, 0, limit=2)
  assert_eq(six.peek_array(), [2, 3, 1, 4, 5, 6])

  // Deterministic stable sort on keyed elements (non-power-of-two length = 9)
  let keyed = root.with_scope(fn() {
    @list.RxList::new(rt, [
      { key: 3, tag: "3a", },
      { key: 1, tag: "1a", },
      { key: 2, tag: "2a", },
      { key: 3, tag: "3b", },
      { key: 1, tag: "1b", },
      { key: 2, tag: "2b", },
      { key: 1, tag: "1c", },
      { key: 3, tag: "3c", },
      { key: 2, tag: "2c", },
    ])
  })
  keyed.sort_self(fn(a, b) { a.key - b.key })
  let tags = keyed.peek_array().map(fn(x) { x.tag })
  assert_eq(tags, ["1a", "1b", "1c", "2a", "2b", "2c", "3a", "3b", "3c"])

  // Empty & single-element sort_self are no-ops
  let empty_patches : Array[@patch.ListPatch[Int32]] = []
  let single = root.with_scope(fn() {
    let s = @list.RxList::new(rt, [42])
    ignore(
      s.on_change(fn(b) {
        for i = 0; i < b.length(); i = i + 1 {
          empty_patches.push(b[i])
        }
      }),
    )
    s
  })
  single.sort_self(fn(a, b) { a - b })
  single.clear()
  single.sort_self(fn(a, b) { a - b })
  assert_eq(empty_patches, [@patch.ListPatch::Clear(deleted=[42])])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "fine-grained at(index): zero misfires on unrelated mutations, OOB growth, and shrink wake-up" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let runs0 = Ref(0)
  let runs3 = Ref(0)
  let runs5 = Ref(0)
  let (list, c0, c3, c5) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [10, 20, 30, 40])
    let c0 = @core.Computed::new(rt, fn() {
      runs0.val += 1
      l.at(0)
    })
    let c3 = @core.Computed::new(rt, fn() {
      runs3.val += 1
      l.at(3)
    })
    let c5 = @core.Computed::new(rt, fn() {
      runs5.val += 1
      l.at(5)
    })
    (l, c0, c3, c5)
  })
  assert_eq(c0.get(), Some(10))
  assert_eq(c3.get(), Some(40))
  assert_eq(c5.get(), None)
  assert_eq(runs0.val, 1)
  assert_eq(runs3.val, 1)
  assert_eq(runs5.val, 1)

  // Mutating index 3 does NOT trigger index 0 or index 5
  list.set(3, 400)
  assert_eq(c3.get(), Some(400))
  assert_eq(c0.get(), Some(10))
  assert_eq(c5.get(), None)
  assert_eq(runs0.val, 1)
  assert_eq(runs3.val, 2)
  assert_eq(runs5.val, 1)

  // Tail push at index 4 does NOT trigger index 0, 3, or 5
  list.push(50)
  assert_eq(c0.get(), Some(10))
  assert_eq(c3.get(), Some(400))
  assert_eq(c5.get(), None)
  assert_eq(runs0.val, 1)
  assert_eq(runs3.val, 2)
  assert_eq(runs5.val, 1)

  // Tail push at index 5 wakes OOB watcher c5 (None -> Some(60)), not c0 or c3
  list.push(60)
  assert_eq(c5.get(), Some(60))
  assert_eq(c0.get(), Some(10))
  assert_eq(c3.get(), Some(400))
  assert_eq(runs0.val, 1)
  assert_eq(runs3.val, 2)
  assert_eq(runs5.val, 2)

  // Swap unrelated indices (1, 2) does NOT trigger 0, 3, or 5
  list.swap(1, 2)
  assert_eq(c0.get(), Some(10))
  assert_eq(c3.get(), Some(400))
  assert_eq(c5.get(), Some(60))
  assert_eq(runs0.val, 1)
  assert_eq(runs3.val, 2)
  assert_eq(runs5.val, 2)

  // Reposition unrelated indices (1, 2) does NOT trigger 0, 3, or 5
  list.reposition(1, 2)
  assert_eq(c0.get(), Some(10))
  assert_eq(c3.get(), Some(400))
  assert_eq(c5.get(), Some(60))
  assert_eq(runs0.val, 1)
  assert_eq(runs3.val, 2)
  assert_eq(runs5.val, 2)

  // Same-length splice at [1, 3) does NOT trigger 0, 3, or 5
  ignore(list.splice(1, 2, inserted=[25, 35]))
  assert_eq(c0.get(), Some(10))
  assert_eq(c3.get(), Some(400))
  assert_eq(c5.get(), Some(60))
  assert_eq(runs0.val, 1)
  assert_eq(runs3.val, 2)
  assert_eq(runs5.val, 2)

  // sort_self where index 0 (10) stays at 0, index 5 (60 -> 400) changes, index 3 (400 -> 50) changes
  // Current array: [10, 25, 35, 400, 50, 60] -> sorted: [10, 25, 35, 50, 60, 400]
  list.sort_self(fn(a, b) { a - b })
  assert_eq(c0.get(), Some(10))
  assert_eq(c3.get(), Some(50))
  assert_eq(c5.get(), Some(400))
  assert_eq(runs0.val, 1)
  assert_eq(runs3.val, 3)
  assert_eq(runs5.val, 3)

  // Shrink via pop() wakes deleted tail index 5 (Some(400) -> None), not 0 or 3
  assert_eq(list.pop(), Some(400))
  assert_eq(c5.get(), None)
  assert_eq(c0.get(), Some(10))
  assert_eq(c3.get(), Some(50))
  assert_eq(runs0.val, 1)
  assert_eq(runs3.val, 3)
  assert_eq(runs5.val, 4)

  // Shrink via splice(2, 3) wakes deleted tail index 3 (Some(50) -> None), not 0 or already-None 5
  assert_eq(list.splice(2, 3), [35, 50, 60])
  assert_eq(c3.get(), None)
  assert_eq(c0.get(), Some(10))
  assert_eq(c5.get(), None)
  assert_eq(runs0.val, 1)
  assert_eq(runs3.val, 4)
  assert_eq(runs5.val, 4)

  // Clear wakes index 0 (Some(10) -> None), not already-None 3 or 5
  list.clear()
  assert_eq(c0.get(), None)
  assert_eq(c3.get(), None)
  assert_eq(c5.get(), None)
  assert_eq(runs0.val, 2)
  assert_eq(runs3.val, 4)
  assert_eq(runs5.val, 4)

  // replace_data growth and shrink wake only indices in [0, max(old_len, new_len))
  list.replace_data([100, 200, 300, 400])
  assert_eq(c0.get(), Some(100))
  assert_eq(c3.get(), Some(400))
  assert_eq(c5.get(), None)
  assert_eq(runs0.val, 3)
  assert_eq(runs3.val, 5)
  assert_eq(runs5.val, 4)

  list.replace_data([1, 2])
  assert_eq(c0.get(), Some(1))
  assert_eq(c3.get(), None)
  assert_eq(c5.get(), None)
  assert_eq(runs0.val, 4)
  assert_eq(runs3.val, 6)
  assert_eq(runs5.val, 4)

  list.replace_data([1, 2, 3, 4, 5, 6])
  assert_eq(c5.get(), Some(6))
  assert_eq(runs5.val, 5)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "lazy length() owned by list scope survives transient autorun reruns/disposal and works with once" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let trigger = root.with_scope(fn() { @core.Atom::new(rt, 0) })
  let list = root.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3, 4, 5]) })
  let observed : Array[Int32] = []

  // First access to list.length() happens inside a transient autorun
  let temp_eff = @core.autorun(rt, fn() {
    let _ = trigger.get()
    observed.push(list.length().get())
  })
  assert_eq(observed, [5])

  // Re-running temp_eff tears down temp_eff's eval_scope, must NOT kill list.length()
  trigger.set(1)
  assert_eq(observed, [5, 5])
  assert_true(list.length().is_alive())

  // Disposing temp_eff must NOT kill list.length()
  temp_eff.dispose()
  assert_true(list.length().is_alive())

  // Subsequent mutations still update list.length() and wake once()
  let once_hits = Ref(0)
  let h1 = root.with_scope(fn() {
    @core.once(rt, fn() {
      if list.length().get() != 5 {
        once_hits.val += 1
        true
      } else {
        false
      }
    })
  })
  assert_true(h1.is_alive())
  ignore(list.pop())
  assert_eq(once_hits.val, 1)
  assert_false(h1.is_alive())
  assert_eq(list.length().peek(), 4)

  let h2 = root.with_scope(fn() {
    @core.once(rt, fn() {
      if list.length().get() == 3 {
        once_hits.val += 1
        true
      } else {
        false
      }
    })
  })
  ignore(list.pop())
  assert_eq(once_hits.val, 2)
  assert_false(h2.is_alive())
  assert_eq(list.length().peek(), 3)

  // Calling length() on a disposed list returns fixed atom and allocates 0 Arena atoms
  list.dispose()
  let before_atoms = rt.diagnostics().created_atoms
  let fixed_len = list.length()
  assert_eq(fixed_len.get(), 3)
  assert_eq(fixed_len.peek(), 3)
  assert_eq(rt.diagnostics().created_atoms, before_atoms)

  // Calling length() and at() first under without_owner / pause_collect_child
  // still binds their internal signals to list.own_scope (zero leaks on dispose)
  let list2 = root.with_scope(fn() { @list.RxList::new(rt, [10, 20]) })
  let c_detached = root.with_scope(fn() {
    @core.Computed::new(rt, fn() {
      rt.without_owner(fn() {
        let len_val = list2.length().get()
        match list2.at(0) {
          Some(v) => v + len_val
          None => len_val
        }
      })
    })
  })
  assert_eq(c_detached.get(), 12)
  list2.push(30)
  assert_eq(c_detached.get(), 13)
  list2.dispose()

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "batch coalescing, QueueScheduler on_change, each snapshot, and re-entrant mutation" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let batches : Array[Array[@patch.ListPatch[Int32]]] = []
  let arr_snapshots : Array[Array[Int32]] = []
  let q = @core.QueueScheduler::new()
  let q_batches : Array[Array[@patch.ListPatch[Int32]]] = []
  let list = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2])
    ignore(l.on_change(fn(b) { batches.push(b) }))
    ignore(l.on_change(scheduler=q, fn(b) { q_batches.push(b) }))
    ignore(@core.autorun(rt, fn() { arr_snapshots.push(l.to_array()) }))
    l
  })
  assert_eq(arr_snapshots, [[1, 2]])

  // Multiple mutations in one batch coalesce into a single on_change call and one autorun flush
  rt.batch(fn() {
    list.push(3)
    list.push(4)
    list.set(0, 10)
  })
  assert_eq(batches.length(), 1)
  assert_eq(batches[0], [
    @patch.ListPatch::Splice(start=2, delete_count=0, deleted=[], inserted=[3]),
    @patch.ListPatch::Splice(start=3, delete_count=0, deleted=[], inserted=[4]),
    @patch.ListPatch::SetAt(index=0, old_value=1, new_value=10),
  ])
  assert_eq(arr_snapshots, [[1, 2], [10, 2, 3, 4]])

  // QueueScheduler defers delivery until flush
  assert_eq(q_batches.length(), 0)
  q.flush()
  assert_eq(q_batches.length(), 1)
  assert_eq(q_batches[0].length(), 3)

  // each iterates over a defensive snapshot safely even if callback mutates list
  let visited : Array[(Int32, Int32)] = []
  list.each(fn(v, idx) {
    visited.push((idx, v))
    if idx == 0 {
      list.push(99)
    }
  })
  assert_eq(visited, [(0, 10), (1, 2), (2, 3), (3, 4)])
  assert_eq(list.peek_array(), [10, 2, 3, 4, 99])

  // Re-entrant on_change capping list length <= 3
  let capped = root.with_scope(fn() {
    let c = @list.RxList::new(rt, [1, 2])
    ignore(c.on_change(fn(_b) { if c.peek_length() > 3 { ignore(c.shift()) } }))
    c
  })
  capped.push_all([3, 4, 5])
  assert_eq(capped.peek_array(), [3, 4, 5])

  q.flush()
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "scope detachment: without_owner, pause_collect_child, autorun pause_collect_child, and disposed safety" {
  let rt = @core.Runtime::new()

  // 1. without_owner detaches list from outer scope
  let outer1 = rt.create_scope()
  let detached1 = outer1.with_scope(fn() {
    rt.without_owner(fn() { @list.RxList::new(rt, [1, 2]) })
  })
  let hits1 = Ref(0)
  let sub1 = detached1.on_change(fn(_b) { hits1.val += 1 })
  outer1.dispose()
  assert_true(detached1.is_alive())
  detached1.push(3)
  assert_eq(hits1.val, 1)
  assert_eq(detached1.peek_array(), [1, 2, 3])
  sub1.dispose()
  detached1.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 2. rt.pause_collect_child() detaches list from outer scope
  let outer2 = rt.create_scope()
  let detached2 = outer2.with_scope(fn() {
    rt.pause_collect_child()
    let l = @list.RxList::new(rt, [10, 20])
    rt.resume_collect_child()
    l
  })
  let hits2 = Ref(0)
  let sub2 = detached2.on_change(fn(_b) { hits2.val += 1 })
  ignore(detached2.length().get())
  outer2.dispose()
  assert_true(detached2.is_alive())
  assert_true(detached2.length().is_alive())
  detached2.push(30)
  assert_eq(hits2.val, 1)
  assert_eq(detached2.length().peek(), 3)
  sub2.dispose()
  detached2.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 3. autorun_with_options ctx.pause_collect_child() survives autorun rerun & disposal
  let outer3 = rt.create_scope()
  let tick = outer3.with_scope(fn() { @core.Atom::new(rt, 0) })
  let created : Array[@list.RxList[Int32]] = []
  let eff = outer3.with_scope(fn() {
    @core.autorun_with_options(rt, fn(ctx) {
      let n = tick.get()
      if n == 0 {
        ctx.pause_collect_child()
        created.push(@list.RxList::new(rt, [7, 8]))
        ctx.resume_collect_child()
      }
    })
  })
  let detached3 = created[0]
  let hits3 = Ref(0)
  let sub3 = detached3.on_change(fn(_b) { hits3.val += 1 })
  tick.set(1)
  eff.dispose()
  outer3.dispose()
  assert_true(detached3.is_alive())
  detached3.push(9)
  assert_eq(hits3.val, 1)
  assert_eq(detached3.peek_array(), [7, 8, 9])
  sub3.dispose()
  detached3.dispose()
  assert_true(rt.diagnostics().is_clean())

  // 4. Disposed list: all mutations are safe no-ops and allocate zero Arena resources
  let parent = rt.create_scope()
  let list = parent.with_scope(fn() { @list.RxList::new(rt, [1, 2, 3]) })
  list.dispose()
  let before = rt.diagnostics()
  list.push(4)
  list.push_all([5, 6])
  assert_eq(list.pop(), None)
  assert_eq(list.shift(), None)
  list.unshift(0)
  list.unshift_all([-2, -1])
  assert_eq(list.splice(0, 1, inserted=[9]), [])
  list.set(0, 99)
  list.replace_data([100])
  list.clear()
  list.reorder([(0, 1), (1, 0)])
  list.reposition(0, 1)
  list.swap(0, 1)
  list.sort_self(fn(a, b) { b - a })
  let dead_sub = list.on_change(fn(_b) { abort("must not run") })
  assert_false(dead_sub.is_alive())
  let after = rt.diagnostics()
  assert_eq(after.created_scopes, before.created_scopes)
  assert_eq(after.created_atoms, before.created_atoms)
  assert_eq(after.created_custom_signals, before.created_custom_signals)
  assert_eq(after.created_effects, before.created_effects)
  assert_eq(list.peek_array(), [1, 2, 3])

  parent.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "integration: RxList patch_channel drives PatchableComputed incrementally with zero residue" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let full_runs = Ref(0)
  let patch_runs = Ref(0)
  let (list, sum) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3])
    let s : @patch.PatchableComputed[Int32, @patch.ListPatch[Int32]] = @patch.PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        full_runs.val += 1
        ctx.track_channel_same(l.patch_channel())
        let mut total = 0
        for v in l.peek_array() {
          total += v
        }
        total
      },
      apply_patch=fn(_ctx, current, patches) {
        patch_runs.val += 1
        let mut total = current
        for p in patches {
          match p {
            @patch.ListPatch::Splice(deleted~, inserted~, ..) => {
              for x in deleted {
                total -= x
              }
              for x in inserted {
                total += x
              }
            }
            @patch.ListPatch::SetAt(old_value~, new_value~, ..) =>
              total = total - old_value + new_value
            @patch.ListPatch::Clear(..) => total = 0
            @patch.ListPatch::Reorder(_) => ()
            @patch.ListPatch::ReplaceAll(..) =>
              return @patch.PatchOutcome::FallbackFullRecompute
          }
        }
        @patch.PatchOutcome::Applied(total)
      },
    )
    (l, s)
  })
  assert_eq(sum.get(), 6)
  assert_eq(full_runs.val, 1)
  assert_eq(patch_runs.val, 0)

  list.push(4)
  assert_eq(sum.get(), 10)
  assert_eq(full_runs.val, 1)
  assert_eq(patch_runs.val, 1)

  list.set(0, 10)
  assert_eq(sum.get(), 19)
  assert_eq(patch_runs.val, 2)

  list.swap(0, 3)
  assert_eq(sum.get(), 19)
  assert_eq(patch_runs.val, 3)

  list.clear()
  assert_eq(sum.get(), 0)
  assert_eq(patch_runs.val, 4)

  // ReplaceAll triggers fallback full recompute
  list.replace_data([100, 200])
  assert_eq(sum.get(), 300)
  assert_eq(full_runs.val, 2)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic set: negative index aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.set(-1, 9)
}

///|
test "panic set: out of range index aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.set(3, 9)
}

///|
test "panic reposition: negative start aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reposition(-1, 0)
}

///|
test "panic reposition: zero limit aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reposition(0, 1, limit=0)
}

///|
test "panic reposition: newStart out of range aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reposition(0, 3)
}

///|
test "panic swap: start out of range aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.swap(3, 0)
}

///|
test "panic swap: newStart out of range aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.swap(0, 3)
}

///|
test "panic swap: overlapping block forward aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3, 4, 5])
  list.swap(1, 2, limit=2)
}

///|
test "panic swap: overlapping block backward aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3, 4, 5])
  list.swap(2, 1, limit=2)
}

///|
test "panic reorder: index out of range aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reorder([(0, 3), (3, 0)])
}

///|
test "panic reorder: duplicate index aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reorder([(0, 1), (0, 2)])
}

///|
test "panic reorder: non-permutation aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reorder([(0, 1)])
}

///|
test "panic reorder: duplicate identity index still aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reorder([(0, 0), (0, 0)])
}

///|
test "panic reorder_with_info: out of range aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  let info = @patch.ReorderInfo::from_moves(Swap, [(0, 4), (4, 0)])
  list.reorder_with_info(info)
}

///|
test "panic reposition: empty list start == new_start aborts" {
  let rt = @core.Runtime::new()
  let list : @list.RxList[Int32] = @list.RxList::empty(rt)
  list.reposition(0, 0)
}

///|
test "panic reposition: Int32 max start == new_start must abort (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reposition(2147483647, 2147483647)
}

///|
test "panic swap: Int32 max start == new_start must abort (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.swap(2147483647, 2147483647)
}

///|
test "panic reposition: Int32 max limit must abort without loop (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reposition(1, 2, limit=2147483647)
}

///|
test "panic swap: Int32 max limit must abort without loop (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.swap(1, 2, limit=2147483647)
}

///|
test "panic reposition: Int32 max newStart must abort (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reposition(0, 2147483647)
}

///|
test "panic swap: Int32 max newStart must abort (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.swap(0, 2147483647)
}

///|
test "panic reposition: start == new_start == 0 with Int32 max limit must abort (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reposition(0, 0, limit=2147483647)
}

///|
test "panic swap: start == new_start == 0 with Int32 max limit must abort (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.swap(0, 0, limit=2147483647)
}

///|
test "panic reposition: Int32 min limit must abort (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reposition(0, 1, limit=-2147483648)
}

///|
test "panic swap: Int32 min limit must abort (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.swap(0, 1, limit=-2147483648)
}

///|
test "panic reposition: negative newStart aborts (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reposition(0, -1)
}

///|
test "panic reposition: newStart + limit exceeds len aborts (DEF-02)" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  list.reposition(0, 2, limit=2)
}

///|
test "issue4: stable_sort_indices deterministic stability across run boundaries (len 16, 17, 32, 33, 65, 100)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let lengths : Array[Int32] = [16, 17, 31, 32, 33, 64, 65, 100]
  for li = 0; li < lengths.length(); li = li + 1 {
    let n = lengths[li]
    // Pattern A: mixed keys with heavy duplicates (keys in 0..5)
    let items : Array[(Int32, Int32)] = Array(capacity=n)
    for i = 0; i < n; i = i + 1 {
      let key = (i * 7 + 3) % 5
      items.push((key, i))
    }
    let list = root.with_scope(fn() { @list.RxList::new(rt, items) })
    let patches : Array[@patch.ReorderInfo] = []
    root.with_scope(fn() {
      ignore(
        list.on_change(fn(batch) {
          for k = 0; k < batch.length(); k = k + 1 {
            match batch[k] {
              @patch.ListPatch::Reorder(info) => patches.push(info)
              _ => abort("expected Reorder")
            }
          }
        }),
      )
    })
    list.sort_self(fn(a, b) { a.0 - b.0 })
    let sorted = list.peek_array()
    for i = 1; i < n; i = i + 1 {
      let (k_prev, id_prev) = sorted[i - 1]
      let (k_cur, id_cur) = sorted[i]
      assert_true(k_prev <= k_cur)
      if k_prev == k_cur {
        // Strict stability: original index must strictly increase
        assert_true(id_prev < id_cur)
      }
    }
    assert_eq(patches.length(), 1)
    assert_eq(patches[0].kind, @patch.ReorderKind::Sort)
    // Verify emitted ReorderInfo replays the exact same array
    let replay = items.copy()
    patches[0].apply_to_array(replay)
    assert_eq(replay, sorted)

    // Pattern B: already sorted must be a no-op
    list.sort_self(fn(a, b) { a.0 - b.0 })
    assert_eq(patches.length(), 1)

    // Pattern C: descending with duplicates preserves stability (must NOT blindly reverse!)
    list.sort_self(fn(a, b) { b.0 - a.0 })
    let desc_dup = list.peek_array()
    for i = 1; i < n; i = i + 1 {
      let (k_prev, id_prev) = desc_dup[i - 1]
      let (k_cur, id_cur) = desc_dup[i]
      assert_true(k_prev >= k_cur)
      if k_prev == k_cur {
        assert_true(id_prev < id_cur)
      }
    }

    // Pattern D: strictly descending unique values (odd and even lengths)
    let desc_unique : Array[Int32] = Array(capacity=n)
    for i = 0; i < n; i = i + 1 {
      desc_unique.push(n - i)
    }
    let ulist = root.with_scope(fn() { @list.RxList::new(rt, desc_unique) })
    let upatches : Array[@patch.ReorderInfo] = []
    root.with_scope(fn() {
      ignore(
        ulist.on_change(fn(batch) {
          for k = 0; k < batch.length(); k = k + 1 {
            match batch[k] {
              @patch.ListPatch::Reorder(info) => upatches.push(info)
              _ => abort("expected Reorder")
            }
          }
        }),
      )
    })
    ulist.sort_self(fn(a, b) { a - b })
    let usorted = ulist.peek_array()
    for i = 0; i < n; i = i + 1 {
      assert_eq(usorted[i], i + 1)
    }
    assert_eq(upatches.length(), 1)
    let expected_moved = if n % 2 == 1 { n - 1 } else { n }
    assert_eq(upatches[0].moved_count, expected_moved)
    assert_eq(upatches[0].affected_range, Some((0, n - 1)))
    if n % 2 == 1 {
      assert_eq(upatches[0].new_index_of(n / 2), Some(n / 2))
    }
    assert_eq(upatches[0].new_index_of(0), Some(n - 1))
    assert_eq(upatches[0].new_index_of(n - 1), Some(0))
  }
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "issue4: fine-grained index notifications and observer modes for reposition, swap, sort_self, reorder" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  // Zero-observer fast path correctness
  let bare = root.with_scope(fn() {
    @list.RxList::new(rt, [1, 2, 3, 4, 5, 6, 7])
  })
  bare.reposition(0, 6)
  assert_eq(bare.peek_array(), [2, 3, 4, 5, 6, 7, 1])
  bare.reposition(6, 0)
  assert_eq(bare.peek_array(), [1, 2, 3, 4, 5, 6, 7])
  bare.reposition(1, 2, limit=4)
  assert_eq(bare.peek_array(), [1, 6, 2, 3, 4, 5, 7])
  bare.reposition(2, 1, limit=4)
  assert_eq(bare.peek_array(), [1, 2, 3, 4, 5, 6, 7])
  bare.swap(0, 5, limit=2)
  assert_eq(bare.peek_array(), [6, 7, 3, 4, 5, 1, 2])
  bare.sort_self(fn(a, b) { b - a })
  assert_eq(bare.peek_array(), [7, 6, 5, 4, 3, 2, 1])
  bare.sort_self(fn(a, b) { a - b })
  assert_eq(bare.peek_array(), [1, 2, 3, 4, 5, 6, 7])

  // Fine-grained index_sigs precision: stationary indices must NOT re-run
  let list = root.with_scope(fn() {
    @list.RxList::new(rt, [10, 20, 30, 40, 50])
  })
  let runs : Array[Int32] = [0, 0, 0, 0, 0]
  root.with_scope(fn() {
    for idx = 0; idx < 5; idx = idx + 1 {
      let i = idx
      ignore(
        @core.autorun(rt, fn() {
          ignore(list.at(i))
          runs[i] += 1
        }),
      )
    }
  })
  assert_eq(runs, [1, 1, 1, 1, 1])

  // swap(1, 3): only indices 1 and 3 fire
  list.swap(1, 3)
  assert_eq(runs, [1, 2, 1, 2, 1])

  // reposition(1, 3): indices 1, 2, 3 fire; 0 and 4 stay quiet
  list.reposition(1, 3)
  assert_eq(runs, [1, 3, 2, 3, 1])

  // Restore to strictly descending [50, 40, 30, 20, 10] then sort ascending:
  // middle index 2 (30) stays fixed and must NOT fire!
  list.replace_data([50, 40, 30, 20, 10])
  let before_desc_sort = runs.copy()
  list.sort_self(fn(a, b) { a - b })
  assert_eq(list.peek_array(), [10, 20, 30, 40, 50])
  assert_eq(runs[0], before_desc_sort[0] + 1)
  assert_eq(runs[1], before_desc_sort[1] + 1)
  assert_eq(runs[2], before_desc_sort[2])
  assert_eq(runs[3], before_desc_sort[3] + 1)
  assert_eq(runs[4], before_desc_sort[4] + 1)

  // Sparse index_sigs (< span) on strictly descending sort_self
  let sparse = root.with_scope(fn() { @list.RxList::new(rt, [5, 4, 3, 2, 1]) })
  let mid_runs : Ref[Int32] = Ref(0)
  let edge_runs : Ref[Int32] = Ref(0)
  root.with_scope(fn() {
    ignore(
      @core.autorun(rt, fn() {
        ignore(sparse.at(2))
        mid_runs.val += 1
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        ignore(sparse.at(0))
        edge_runs.val += 1
      }),
    )
  })
  sparse.sort_self(fn(a, b) { a - b })
  assert_eq(mid_runs.val, 1)
  assert_eq(edge_runs.val, 2)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "peek_for_each and peek_for_eachi: untracked iteration, derived writer, non-Eq, disposed" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let autorun_hits = Ref(0)
  let collected_vals : Array[Int32] = []
  let collected_pairs : Array[(Int32, Int32)] = []
  let list = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [10, 20, 30])
    ignore(
      @core.autorun(rt, fn() {
        autorun_hits.val += 1
        l.peek_for_each(fn(v) { collected_vals.push(v) })
        l.peek_for_eachi(fn(i, v) { collected_pairs.push((i, v)) })
      }),
    )
    l
  })
  assert_eq(autorun_hits.val, 1)
  assert_eq(collected_vals, [10, 20, 30])
  assert_eq(collected_pairs, [(0, 10), (1, 20), (2, 30)])

  // Mutations must NOT re-trigger the autorun because peek_for_each/peek_for_eachi are untracked
  list.push(40)
  list.replace_data([1, 2])
  list.clear()
  assert_eq(autorun_hits.val, 1)

  // Empty list runs callback 0 times
  let empty_hits = Ref(0)
  list.peek_for_each(fn(_v) { empty_hits.val += 1 })
  list.peek_for_eachi(fn(_i, _v) { empty_hits.val += 1 })
  assert_eq(empty_hits.val, 0)

  // Works with stored function values and non-Eq items
  let labels : Array[String] = []
  let indexed_labels : Array[(Int32, String)] = []
  let non_eq = root.with_scope(fn() {
    @list.RxList::new(rt, [{ label: "x", }, { label: "y", }])
  })
  let push_label : (NonEqItem) -> Unit = fn(it) { labels.push(it.label) }
  let push_indexed : (Int32, NonEqItem) -> Unit = fn(i, it) {
    indexed_labels.push((i, it.label))
  }
  non_eq.peek_for_each(push_label)
  non_eq.peek_for_eachi(push_indexed)
  assert_eq(labels, ["x", "y"])
  assert_eq(indexed_labels, [(0, "x"), (1, "y")])

  // Works on derived RxList and RxListWriter
  let writer_seen : Array[(Int32, Int32)] = []
  let writer_vals : Array[Int32] = []
  let src = root.with_scope(fn() { @list.RxList::new(rt, [5, 6]) })
  let der = root.with_scope(fn() {
    @list.RxList::derived(
      rt,
      compute=fn(ctx, _w) {
        ctx.track_channel_same(src.patch_channel())
        let out : Array[Int32] = []
        src.peek_for_each(fn(v) { out.push(v * 2) })
        out
      },
      apply_patch=fn(_ctx, w, patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            Splice(start~, delete_count~, deleted=_, inserted~) =>
              ignore(
                w.splice(
                  start,
                  delete_count,
                  inserted=inserted.map(fn(v) { v * 2 }),
                ),
              )
            _ => return @patch.PatchApplyResult::FallbackFullRecompute
          }
        }
        w.peek_for_each(fn(v) { writer_vals.push(v) })
        w.peek_for_eachi(fn(idx, v) { writer_seen.push((idx, v)) })
        @patch.PatchApplyResult::Applied
      },
    )
  })
  src.push(7)
  assert_eq(writer_vals, [10, 12, 14])
  assert_eq(writer_seen, [(0, 10), (1, 12), (2, 14)])
  let der_vals : Array[Int32] = []
  der.peek_for_each(fn(v) { der_vals.push(v) })
  assert_eq(der_vals, [10, 12, 14])

  // Disposed list remains safely readable via peek_for_each/peek_for_eachi
  der.dispose()
  let after_dispose : Array[(Int32, Int32)] = []
  der.peek_for_eachi(fn(i, v) { after_dispose.push((i, v)) })
  assert_eq(after_dispose, [(0, 10), (1, 12), (2, 14)])

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic reorder_with_info: canonical reposition out of bounds aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  let info = @patch.ReorderInfo::from_reposition(0, 5, 1)
  list.reorder_with_info(info)
}

///|
test "panic reorder_with_info: canonical swap out of bounds aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  let info = @patch.ReorderInfo::from_swap(0, 5, 1)
  list.reorder_with_info(info)
}

///|
test "panic reorder_with_info: permutation longer than list aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3])
  let info = @patch.ReorderInfo::from_permutation(Sort, [3, 2, 1, 0])
  list.reorder_with_info(info)
}

///|
test "panic reorder: 3-move non-permutation aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3, 4])
  list.reorder([(0, 1), (1, 2), (2, 3)])
}

///|
test "panic reorder: 3-move duplicate new_idx aborts" {
  let rt = @core.Runtime::new()
  let list = @list.RxList::new(rt, [1, 2, 3, 4])
  list.reorder([(0, 1), (1, 2), (2, 2)])
}

///|
test "push_all, replace_data, clear fast paths: 0-observer, patch-only, partial-observer, and defensive isolation" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 1. 0-observer fast paths: fresh cap=0 push_all -> clear -> capacity-reused push_all -> replace_data -> clear
  let l0 = root.with_scope(fn() { @list.RxList::empty(rt) })
  let in1 = [1, 2, 3]
  l0.push_all(in1)
  in1[0] = -1
  in1.push(999)
  assert_eq(l0.peek_array(), [1, 2, 3])

  l0.clear()
  assert_eq(l0.peek_array(), [])
  l0.clear() // idempotent no-op
  let in2 = [4, 5]
  l0.push_all(in2)
  in2[1] = -2
  assert_eq(l0.peek_array(), [4, 5])

  // Non-empty push_all on 0-observer list
  let in3 = [6, 7, 8]
  l0.push_all(in3)
  in3[0] = -3
  assert_eq(l0.peek_array(), [4, 5, 6, 7, 8])

  // replace_data 0-observer: same len (cap reuse), shrink, grow, empty, no-op empty->empty
  let r1 = [10, 20, 30, 40, 50]
  l0.replace_data(r1)
  r1[0] = -10
  assert_eq(l0.peek_array(), [10, 20, 30, 40, 50])
  let r2 = [11, 22]
  l0.replace_data(r2)
  r2[1] = -22
  assert_eq(l0.peek_array(), [11, 22])
  let r3 = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
  l0.replace_data(r3)
  r3[9] = -99
  assert_eq(l0.peek_array(), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
  l0.replace_data([])
  assert_eq(l0.peek_array(), [])
  l0.replace_data([])
  assert_eq(l0.peek_array(), [])

  // 2. Patch-only fast path with strict defensive isolation (mutating input, list, AND retained patch arrays)
  let retained_batches : Array[Array[@patch.ListPatch[Int32]]] = []
  let lp = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::empty(rt)
    // Pre-warm buffer with 0-observer push_all + clear before attaching patch observer
    l.push_all([90, 91, 92, 93])
    l.clear()
    ignore(l.on_change(fn(b) { retained_batches.push(b) }))
    l
  })
  // Empty -> non-empty replace_data when backing array has non-zero capacity must still emit old_items=[]
  let p_in1 = [10, 20]
  lp.replace_data(p_in1)
  p_in1[0] = -1
  let p_in2 = [30, 40]
  lp.push_all(p_in2)
  p_in2[0] = -2
  let p_in3 = [100, 200, 300]
  lp.replace_data(p_in3)
  p_in3[2] = -3
  lp.set(0, 999)
  lp.clear()
  lp.push_all([7, 8])

  assert_eq(retained_batches.length(), 6)
  assert_eq(retained_batches[0], [
    @patch.ListPatch::ReplaceAll(old_items=[], new_items=[10, 20]),
  ])
  assert_eq(retained_batches[1], [
    @patch.ListPatch::Splice(start=2, delete_count=0, deleted=[], inserted=[
      30, 40,
    ]),
  ])
  assert_eq(retained_batches[2], [
    @patch.ListPatch::ReplaceAll(old_items=[10, 20, 30, 40], new_items=[
      100, 200, 300,
    ]),
  ])
  assert_eq(retained_batches[3], [
    @patch.ListPatch::SetAt(index=0, old_value=100, new_value=999),
  ])
  assert_eq(retained_batches[4], [
    @patch.ListPatch::Clear(deleted=[999, 200, 300]),
  ])
  assert_eq(retained_batches[5], [
    @patch.ListPatch::Splice(start=0, delete_count=0, deleted=[], inserted=[
      7, 8,
    ]),
  ])

  // Mutating retained patch payload arrays must NOT corrupt lp
  match retained_batches[4][0] {
    Clear(deleted~) => deleted.push(777)
    _ => fail("expected Clear")
  }
  match retained_batches[5][0] {
    Splice(inserted~, ..) => inserted[0] = -777
    _ => fail("expected Splice")
  }
  assert_eq(lp.peek_array(), [7, 8])

  // 3. No-patch partial observers (length, iterate, per-index only — no on_change)
  let len_hits = Ref(0)
  let iter_hits = Ref(0)
  let idx0_hits = Ref(0)
  let idx2_hits = Ref(0)
  let idx5_hits = Ref(0)
  let (lo, c0, c2, c5) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2])
    ignore(
      @core.autorun(rt, fn() {
        len_hits.val += 1
        ignore(l.length().get())
      }),
    )
    ignore(
      @core.autorun(rt, fn() {
        iter_hits.val += 1
        ignore(l.to_array())
      }),
    )
    let c0 = @core.Computed::new(rt, fn() {
      idx0_hits.val += 1
      l.at(0)
    })
    let c2 = @core.Computed::new(rt, fn() {
      idx2_hits.val += 1
      l.at(2)
    })
    let c5 = @core.Computed::new(rt, fn() {
      idx5_hits.val += 1
      l.at(5)
    })
    (l, c0, c2, c5)
  })
  assert_eq(c0.get(), Some(1))
  assert_eq(c2.get(), None)
  assert_eq(c5.get(), None)
  assert_eq(len_hits.val, 1)
  assert_eq(iter_hits.val, 1)

  // push_all wakes index 2 (in [2, 4)), not 0 or 5
  lo.push_all([3, 4])
  assert_eq(lo.length().peek(), 4)
  assert_eq(len_hits.val, 2)
  assert_eq(iter_hits.val, 2)
  assert_eq(c0.get(), Some(1))
  assert_eq(c2.get(), Some(3))
  assert_eq(c5.get(), None)
  assert_eq(idx0_hits.val, 1)
  assert_eq(idx2_hits.val, 2)
  assert_eq(idx5_hits.val, 1)

  // Same-length replace_data does NOT wake length_atom, wakes iter & indices [0, 4)
  lo.replace_data([10, 20, 30, 40])
  assert_eq(len_hits.val, 2)
  assert_eq(iter_hits.val, 3)
  assert_eq(c0.get(), Some(10))
  assert_eq(c2.get(), Some(30))
  assert_eq(c5.get(), None)
  assert_eq(idx0_hits.val, 2)
  assert_eq(idx2_hits.val, 3)
  assert_eq(idx5_hits.val, 1)

  // clear wakes length_atom, iter, and indices [0, 4) (not 5)
  lo.clear()
  assert_eq(lo.length().peek(), 0)
  assert_eq(len_hits.val, 3)
  assert_eq(iter_hits.val, 4)
  assert_eq(c0.get(), None)
  assert_eq(c2.get(), None)
  assert_eq(c5.get(), None)
  assert_eq(idx0_hits.val, 3)
  assert_eq(idx2_hits.val, 4)
  assert_eq(idx5_hits.val, 1)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "splice all branches across 0-observer, patch-only, and full-observer paths with defensive isolation" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  // 1. 0-observer coverage of every internal branch
  let l0 = root.with_scope(fn() { @list.RxList::empty(rt) })
  // pure append on fresh cap=0
  let ins_a = [1, 2, 3, 4, 5, 6]
  assert_eq(l0.splice(0, 0, inserted=ins_a), [])
  ins_a[0] = -1
  assert_eq(l0.peek_array(), [1, 2, 3, 4, 5, 6])
  // single remove
  assert_eq(l0.splice(1, 1), [2])
  assert_eq(l0.peek_array(), [1, 3, 4, 5, 6])
  // single insert
  let ins_single = [2]
  assert_eq(l0.splice(1, 0, inserted=ins_single), [])
  ins_single[0] = -2
  assert_eq(l0.peek_array(), [1, 2, 3, 4, 5, 6])
  // drain multi-delete (ins_len == 0, norm_delete > 1) in middle and at tail
  assert_eq(l0.splice(1, 3), [2, 3, 4])
  assert_eq(l0.peek_array(), [1, 5, 6])
  assert_eq(l0.splice(1, 2), [5, 6])
  assert_eq(l0.peek_array(), [1])
  // pure append on non-empty
  assert_eq(l0.splice(1, 0, inserted=[2, 3, 4, 5]), [])
  assert_eq(l0.peek_array(), [1, 2, 3, 4, 5])
  // same-length replace
  let ins_same = [20, 30]
  assert_eq(l0.splice(1, 2, inserted=ins_same), [2, 3])
  ins_same[0] = -20
  assert_eq(l0.peek_array(), [1, 20, 30, 4, 5])
  // grow with tail_len > 0 (exceeds existing capacity)
  let ins_grow = [100, 101, 102, 103, 104, 105, 106, 107]
  assert_eq(l0.splice(2, 1, inserted=ins_grow), [30])
  ins_grow[0] = -100
  assert_eq(l0.peek_array(), [
    1, 20, 100, 101, 102, 103, 104, 105, 106, 107, 4, 5,
  ])
  // grow with tail_len == 0 (delete tail 1, insert 3)
  assert_eq(l0.splice(11, 1, inserted=[50, 51, 52]), [5])
  assert_eq(l0.peek_array(), [
    1, 20, 100, 101, 102, 103, 104, 105, 106, 107, 4, 50, 51, 52,
  ])
  // shrink with tail_len > 0 (delete 6, insert 2)
  assert_eq(l0.splice(2, 6, inserted=[77, 88]), [100, 101, 102, 103, 104, 105])
  assert_eq(l0.peek_array(), [1, 20, 77, 88, 106, 107, 4, 50, 51, 52])
  // shrink with tail_len == 0 (delete last 4, insert 1)
  assert_eq(l0.splice(6, 4, inserted=[99]), [4, 50, 51, 52])
  assert_eq(l0.peek_array(), [1, 20, 77, 88, 106, 107, 99])
  // pure clear via splice(0, len) — mutate returned deleted, push new, verify isolation
  let cleared = l0.splice(0, 7)
  assert_eq(cleared, [1, 20, 77, 88, 106, 107, 99])
  cleared[0] = -999
  cleared.push(888)
  assert_eq(l0.peek_array(), [])
  l0.push(42)
  assert_eq(l0.peek_array(), [42])
  assert_eq(cleared[0], -999)

  // 2. Patch-only isolation: mutating returned deleted & input inserted must not corrupt retained patches
  let patches : Array[@patch.ListPatch[Int32]] = []
  let lp = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [1, 2, 3, 4, 5])
    ignore(
      l.on_change(fn(b) {
        for i = 0; i < b.length(); i = i + 1 {
          patches.push(b[i])
        }
      }),
    )
    l
  })
  let d_drain = lp.splice(1, 3)
  d_drain[0] = -1
  d_drain.push(999)
  let ins_g = [10, 20, 30, 40]
  let d_grow = lp.splice(1, 1, inserted=ins_g)
  d_grow[0] = -2
  ins_g[0] = -3
  let d_clear = lp.splice(0, 100)
  d_clear[0] = -4
  assert_eq(patches, [
    @patch.ListPatch::Splice(start=1, delete_count=3, deleted=[2, 3, 4], inserted=[]),
    @patch.ListPatch::Splice(start=1, delete_count=1, deleted=[5], inserted=[
      10, 20, 30, 40,
    ]),
    @patch.ListPatch::Splice(
      start=0,
      delete_count=5,
      deleted=[1, 10, 20, 30, 40],
      inserted=[],
    ),
  ])

  // 3. Same-length splice with length() + at(i) + on_change: length() does not misfire, only affected index range fires
  let len_runs = Ref(0)
  let r0 = Ref(0)
  let r1 = Ref(0)
  let r3 = Ref(0)
  let (lf, c0, c1, c3) = root.with_scope(fn() {
    let l = @list.RxList::new(rt, [10, 20, 30, 40])
    ignore(
      @core.autorun(rt, fn() {
        len_runs.val += 1
        ignore(l.length().get())
      }),
    )
    let c0 = @core.Computed::new(rt, fn() {
      r0.val += 1
      l.at(0)
    })
    let c1 = @core.Computed::new(rt, fn() {
      r1.val += 1
      l.at(1)
    })
    let c3 = @core.Computed::new(rt, fn() {
      r3.val += 1
      l.at(3)
    })
    (l, c0, c1, c3)
  })
  assert_eq(c0.get(), Some(10))
  assert_eq(c1.get(), Some(20))
  assert_eq(c3.get(), Some(40))
  assert_eq(len_runs.val, 1)
  assert_eq(lf.splice(1, 2, inserted=[200, 300]), [20, 30])
  assert_eq(len_runs.val, 1)
  assert_eq(c0.get(), Some(10))
  assert_eq(c1.get(), Some(200))
  assert_eq(c3.get(), Some(40))
  assert_eq(r0.val, 1)
  assert_eq(r1.val, 2)
  assert_eq(r3.val, 1)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
