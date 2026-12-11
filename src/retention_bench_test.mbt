// Issue #10: churn that crosses the slot-pool trim threshold, steady reload
// churn that must keep pooling, and fill/clear cycles through list operators.

///|
test "issue10_01_rows_10k_create_dispose" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  b.bench(fn() {
    let scope = rt.create_scope()
    let mut acc = 0
    scope.with_scope(fn() {
      for k = 0; k < 10000; k = k + 1 {
        let row = rt.create_scope()
        row.with_scope(fn() {
          let a = @delta.atom(rt, k)
          ignore(@delta.autorun(rt, fn() { acc += a.get() }))
        })
      }
    })
    scope.dispose()
    b.keep(acc)
  })
}

///|
test "issue10_02_rows_2k_reload" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let mut acc = 0
  let make_rows = fn() -> @delta.OwnerScope {
    let scope = rt.create_scope()
    scope.with_scope(fn() {
      for k = 0; k < 2000; k = k + 1 {
        let row = rt.create_scope()
        row.with_scope(fn() {
          let a = @delta.atom(rt, k)
          ignore(@delta.autorun(rt, fn() { acc += a.get() }))
        })
      }
    })
    scope
  }
  let mut current = make_rows()
  b.bench(fn() {
    let next = make_rows()
    current.dispose()
    current = next
    b.keep(acc)
  })
  current.dispose()
}

///|
test "issue10_03_filter_reactive_1k_fill_clear" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let threshold = @delta.atom(rt, 500)
    let items : Array[Int32] = Array::makei(1000, fn(i) { i })
    let list : @delta.RxList[Int32] = @delta.rx_list_empty(rt)
    let filtered = @delta.filter(list, fn(x) { x < threshold.get() })
    let total = @delta.reduce_to_atom(filtered, 0, fn(acc, x, _i) { acc + x })
    b.bench(fn() {
      list.push_all(items)
      let t = total.peek()
      list.clear()
      b.keep(t)
    })
  })
  scope.dispose()
}

///|
test "issue10_04_pinned_tail_trim_burst" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let root = rt.create_scope()
  let scope_burst = rt.create_scope()
  scope_burst.with_scope(fn() {
    for k = 0; k < 50000; k = k + 1 {
      ignore(@delta.atom(rt, k))
    }
  })
  let pinned = root.with_scope(fn() { @delta.atom(rt, 1) })
  scope_burst.dispose()
  b.bench(fn() {
    let sc = root.with_scope(fn() { rt.create_scope() })
    sc.with_scope(fn() {
      for k = 0; k < 200; k = k + 1 {
        ignore(@delta.atom(rt, k))
      }
    })
    sc.dispose()
    b.keep(pinned.peek())
  })
  root.dispose()
}
