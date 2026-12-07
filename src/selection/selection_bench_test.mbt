///|
#derive(Eq, Hash)
priv struct BenchRow {
  id : Int32
  label : String
}

///|
fn make_bench_rows(start : Int32, count : Int32) -> Array[BenchRow] {
  let out : Array[BenchRow] = Array(capacity=count)
  for i = 0; i < count; i = i + 1 {
    let id = start + i
    out.push({ id, label: "row-" + id.to_string(), })
  }
  out
}

///|
test "bench: sel_create_dispose_1000" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let rows = make_bench_rows(0, 1000)
  b.bench(fn() {
    let scope = rt.create_scope()
    let len = scope.with_scope(fn() {
      let source = @list.RxList::new(rt, rows)
      let selected : @core.Atom[BenchRow?] = @core.Atom::new(rt, None)
      let view = @selection.create_single_selection(
        source,
        selected,
        auto_reset=true,
      )
      view.peek_length()
    })
    scope.dispose()
    b.keep(len)
  })
}

///|
test "bench: sel_replace_1000_single_autoreset" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let rows_a = make_bench_rows(0, 1000)
  let rows_b = make_bench_rows(1000, 1000)
  scope.with_scope(fn() {
    let source = @list.RxList::new(rt, rows_a)
    let selected : @core.Atom[BenchRow?] = @core.Atom::new(
      rt,
      Some(rows_a[500]),
    )
    let view = @selection.create_single_selection(
      source,
      selected,
      auto_reset=true,
    )
    let mut flip = false
    b.bench(fn() {
      flip = !flip
      if flip {
        selected.set(Some(rows_a[500]))
        source.replace_data(rows_b)
      } else {
        selected.set(Some(rows_b[500]))
        source.replace_data(rows_a)
      }
      b.keep(view.peek_length())
    })
  })
  scope.dispose()
}

///|
test "bench: sel_append_pop_1000_single_autoreset" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let rows_a = make_bench_rows(0, 1000)
  let rows_b = make_bench_rows(1000, 1000)
  scope.with_scope(fn() {
    let source = @list.RxList::new(rt, rows_a)
    let selected : @core.Atom[BenchRow?] = @core.Atom::new(rt, Some(rows_a[10]))
    let view = @selection.create_single_selection(
      source,
      selected,
      auto_reset=true,
    )
    b.bench(fn() {
      source.push_all(rows_b)
      let len = view.peek_length()
      ignore(source.splice(1000, 1000))
      b.keep(len)
    })
  })
  scope.dispose()
}

///|
test "bench: sel_clear_refill_1000_single_autoreset" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let rows = make_bench_rows(0, 1000)
  scope.with_scope(fn() {
    let source = @list.RxList::new(rt, rows)
    let selected : @core.Atom[BenchRow?] = @core.Atom::new(rt, Some(rows[500]))
    let view = @selection.create_single_selection(
      source,
      selected,
      auto_reset=true,
    )
    b.bench(fn() {
      selected.set(Some(rows[500]))
      source.clear()
      let cleared_len = view.peek_length()
      source.replace_data(rows)
      b.keep(cleared_len)
    })
  })
  scope.dispose()
}

///|
test "bench: sel_toggle_200x_struct_key" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let rows = make_bench_rows(0, 1000)
  scope.with_scope(fn() {
    let source = @list.RxList::new(rt, rows)
    let selected : @core.Atom[BenchRow?] = @core.Atom::new(rt, Some(rows[0]))
    let view = @selection.create_single_selection(
      source,
      selected,
      auto_reset=true,
    )
    let mut hits = 0
    for k = 0; k < 1000; k = k + 1 {
      let (_, flag) = view.peek_at(k).unwrap()
      ignore(@core.autorun(rt, fn() { if flag.get() { hits += 1 } }))
    }
    let mut cursor = 0
    b.bench(fn() {
      for _step = 0; _step < 200; _step = _step + 1 {
        cursor = (cursor + 7) % 1000
        selected.set(Some(rows[cursor]))
      }
      b.keep(hits)
    })
  })
  scope.dispose()
}

///|
test "bench: sel_reposition_1000_limit1" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let init : Array[Int32] = Array(capacity=1000)
  for k = 0; k < 1000; k = k + 1 {
    init.push(k)
  }
  scope.with_scope(fn() {
    let source = @list.RxList::new(rt, init)
    let selected : @core.Atom[Int32?] = @core.Atom::new(rt, Some(500))
    let view = @selection.create_single_selection(
      source,
      selected,
      auto_reset=true,
    )
    let mut flip = false
    b.bench(fn() {
      flip = !flip
      if flip {
        source.reposition(0, 999)
      } else {
        source.reposition(999, 0)
      }
      b.keep(view.peek_at(0).unwrap().0)
    })
  })
  scope.dispose()
}

///|
test "bench: sel_reposition_1000_limit100" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let init : Array[Int32] = Array(capacity=1000)
  for k = 0; k < 1000; k = k + 1 {
    init.push(k)
  }
  scope.with_scope(fn() {
    let source = @list.RxList::new(rt, init)
    let selected : @core.Atom[Int32?] = @core.Atom::new(rt, Some(500))
    let view = @selection.create_single_selection(
      source,
      selected,
      auto_reset=true,
    )
    let mut flip = false
    b.bench(fn() {
      flip = !flip
      if flip {
        source.reposition(0, 500, limit=100)
      } else {
        source.reposition(500, 0, limit=100)
      }
      b.keep(view.peek_at(500).unwrap().0)
    })
  })
  scope.dispose()
}

///|
test "bench: sel_swap_1000" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let init : Array[Int32] = Array(capacity=1000)
  for k = 0; k < 1000; k = k + 1 {
    init.push(k)
  }
  scope.with_scope(fn() {
    let source = @list.RxList::new(rt, init)
    let selected : @core.Atom[Int32?] = @core.Atom::new(rt, Some(1))
    let view = @selection.create_single_selection(
      source,
      selected,
      auto_reset=true,
    )
    b.bench(fn() {
      source.swap(1, 998)
      b.keep(view.peek_at(1).unwrap().0)
    })
  })
  scope.dispose()
}

///|
test "bench: sel_multi_replace_1000_autoreset" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let rows_a = make_bench_rows(0, 1000)
  let rows_b = make_bench_rows(1000, 1000)
  scope.with_scope(fn() {
    let source = @list.RxList::new(rt, rows_a)
    let selected : @set.RxSet[BenchRow] = @set.RxSet::new(rt, [
      rows_a[10],
      rows_a[500],
      rows_a[990],
    ])
    let view = @selection.create_multi_selection(
      source,
      selected,
      auto_reset=true,
    )
    let mut flip = false
    b.bench(fn() {
      flip = !flip
      if flip {
        selected.add(rows_a[10])
        selected.add(rows_a[500])
        selected.add(rows_a[990])
        source.replace_data(rows_b)
      } else {
        selected.add(rows_b[10])
        selected.add(rows_b[500])
        selected.add(rows_b[990])
        source.replace_data(rows_a)
      }
      b.keep(view.peek_length())
    })
  })
  scope.dispose()
}
