///|
test "issue5_01_push_all_clear_1000_0obs" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let items : Array[Int32] = Array::makei(1000, fn(i) { i })
    let list : @delta.RxList[Int32] = @delta.rx_list_empty(rt)
    b.bench(fn() {
      list.push_all(items)
      let len = list.peek_length()
      list.clear()
      b.keep(len)
    })
  })
  scope.dispose()
}

///|
test "issue5_02_push_all_clear_1000_patch_only" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let items : Array[Int32] = Array::makei(1000, fn(i) { i })
    let list : @delta.RxList[Int32] = @delta.rx_list_empty(rt)
    let mut seen = 0
    ignore(list.on_change(fn(patches) { seen += patches.length() }))
    b.bench(fn() {
      list.push_all(items)
      list.clear()
      b.keep(seen)
    })
  })
  scope.dispose()
}

///|
test "issue5_03_replace_data_1000_0obs" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let items_a : Array[Int32] = Array::makei(1000, fn(i) { i })
    let items_b : Array[Int32] = Array::makei(1000, fn(i) { i + 1000 })
    let list = @delta.rx_list(rt, items_a)
    let mut toggle = false
    b.bench(fn() {
      toggle = !toggle
      list.replace_data(if toggle { items_b } else { items_a })
      b.keep(list.peek_at(500))
    })
  })
  scope.dispose()
}

///|
test "issue5_04_replace_data_1000_patch_only" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let items_a : Array[Int32] = Array::makei(1000, fn(i) { i })
    let items_b : Array[Int32] = Array::makei(1000, fn(i) { i + 1000 })
    let list = @delta.rx_list(rt, items_a)
    let mut seen = 0
    ignore(list.on_change(fn(patches) { seen += patches.length() }))
    let mut toggle = false
    b.bench(fn() {
      toggle = !toggle
      list.replace_data(if toggle { items_b } else { items_a })
      b.keep(seen)
    })
  })
  scope.dispose()
}

///|
test "issue5_05_splice_remove_100_0obs" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array::makei(1000, fn(i) { i })
    let refill : Array[Int32] = Array::makei(100, fn(i) { i })
    let list = @delta.rx_list(rt, init)
    b.bench(fn() {
      let del = list.splice(200, 100)
      list.push_all(refill)
      b.keep(del.length())
    })
  })
  scope.dispose()
}

///|
test "issue5_06_splice_remove_100_patch_only" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array::makei(1000, fn(i) { i })
    let refill : Array[Int32] = Array::makei(100, fn(i) { i })
    let list = @delta.rx_list(rt, init)
    let mut seen = 0
    ignore(list.on_change(fn(patches) { seen += patches.length() }))
    b.bench(fn() {
      let del = list.splice(200, 100)
      list.push_all(refill)
      b.keep(del.length() + seen)
    })
  })
  scope.dispose()
}

///|
test "issue5_07_splice_single_patch_only" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array::makei(1000, fn(i) { i })
    let one : Array[Int32] = [42]
    let list = @delta.rx_list(rt, init)
    let mut seen = 0
    ignore(list.on_change(fn(patches) { seen += patches.length() }))
    b.bench(fn() {
      let del = list.splice(500, 1)
      ignore(list.splice(500, 0, inserted=one))
      b.keep(del.length() + seen)
    })
  })
  scope.dispose()
}

///|
test "issue5_08_splice_shrink_grow_patch_only" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array::makei(1000, fn(i) { i })
    let small : Array[Int32] = Array::makei(20, fn(i) { i })
    let large : Array[Int32] = Array::makei(100, fn(i) { i })
    let list = @delta.rx_list(rt, init)
    let mut seen = 0
    ignore(list.on_change(fn(patches) { seen += patches.length() }))
    b.bench(fn() {
      let d1 = list.splice(200, 100, inserted=small)
      let d2 = list.splice(200, 20, inserted=large)
      b.keep(d1.length() + d2.length() + seen)
    })
  })
  scope.dispose()
}

///|
test "issue5_09_peek_array_iter_1000" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array::makei(1000, fn(i) { i })
    let list = @delta.rx_list(rt, init)
    b.bench(fn() {
      let arr = list.peek_array()
      let mut sum : Int32 = 0
      for i = 0; i < arr.length(); i = i + 1 {
        sum += arr[i]
      }
      b.keep(sum)
    })
  })
  scope.dispose()
}

///|
test "issue5_09b_peek_for_each_1000" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array::makei(1000, fn(i) { i })
    let list = @delta.rx_list(rt, init)
    b.bench(fn() {
      let mut sum : Int32 = 0
      list.peek_for_each(fn(x) { sum += x })
      b.keep(sum)
    })
  })
  scope.dispose()
}

///|
test "issue5_09c_peek_for_eachi_1000" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array::makei(1000, fn(i) { i })
    let list = @delta.rx_list(rt, init)
    b.bench(fn() {
      let mut sum : Int32 = 0
      list.peek_for_eachi(fn(i, x) { sum += i + x })
      b.keep(sum)
    })
  })
  scope.dispose()
}

///|
test "issue5_10_patch_channel_on_patch_single" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let ch : @delta.PatchChannel[Int32] = @delta.PatchChannel::new(rt)
    let mut sum : Int32 = 0
    ignore(
      ch.on_patch(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          sum += ps[i]
        }
      }),
    )
    let mut n : Int32 = 0
    b.bench(fn() {
      n += 1
      ch.emit(n)
      b.keep(sum)
    })
  })
  scope.dispose()
}

///|
test "issue5_11_patch_channel_on_patch_batch10" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let ch : @delta.PatchChannel[Int32] = @delta.PatchChannel::new(rt)
    let mut sum : Int32 = 0
    ignore(
      ch.on_patch(fn(ps) {
        for i = 0; i < ps.length(); i = i + 1 {
          sum += ps[i]
        }
      }),
    )
    let mut n : Int32 = 0
    b.bench(fn() {
      n += 1
      @delta.batch(rt, fn() {
        for k = 0; k < 10; k = k + 1 {
          ch.emit(n + k)
        }
      })
      b.keep(sum)
    })
  })
  scope.dispose()
}
