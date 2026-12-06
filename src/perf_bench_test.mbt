///|
test "01_atom_rw" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let a = @delta.atom(rt, 0)
    let mut i = 0
    b.bench(fn() {
      i += 1
      a.set(i)
      b.keep(a.get())
    })
  })
  scope.dispose()
}

///|
test "02_computed_chain_20" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let root = @delta.atom(rt, 0)
    let mut prev = @delta.computed(rt, fn() { root.get() + 1 })
    for _k = 1; _k < 20; _k = _k + 1 {
      let p = prev
      prev = @delta.computed(rt, fn() { p.get() + 1 })
    }
    let tail = prev
    let mut sink = 0
    ignore(@delta.autorun(rt, fn() { sink = tail.get() }))
    let mut i = 0
    b.bench(fn() {
      i += 1
      root.set(i)
      b.keep(sink)
    })
  })
  scope.dispose()
}

///|
test "03_diamond_50" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let root = @delta.atom(rt, 0)
    let mids : Array[@delta.Computed[Int32]] = []
    for k = 0; k < 50; k = k + 1 {
      let offset = k
      mids.push(@delta.computed(rt, fn() { root.get() + offset }))
    }
    let agg = @delta.computed(rt, fn() {
      let mut sum = 0
      for k = 0; k < mids.length(); k = k + 1 {
        sum += mids[k].get()
      }
      sum
    })
    let mut sink = 0
    ignore(@delta.autorun(rt, fn() { sink = agg.get() }))
    let mut i = 0
    b.bench(fn() {
      i += 1
      root.set(i)
      b.keep(sink)
    })
  })
  scope.dispose()
}

///|
test "04_batch_100_atoms" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let atoms : Array[@delta.Atom[Int32]] = []
    for k = 0; k < 100; k = k + 1 {
      atoms.push(@delta.atom(rt, k))
    }
    let total = @delta.computed(rt, fn() {
      let mut sum = 0
      for k = 0; k < atoms.length(); k = k + 1 {
        sum += atoms[k].get()
      }
      sum
    })
    let mut sink = 0
    ignore(@delta.autorun(rt, fn() { sink = total.get() }))
    let mut step = 0
    b.bench(fn() {
      step += 1
      @delta.batch(rt, fn() {
        for k = 0; k < 100; k = k + 1 {
          atoms[k].set(k + step)
        }
      })
      b.keep(sink)
    })
  })
  scope.dispose()
}

///|
test "05_dynamic_branch_20" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let flag = @delta.atom(rt, true)
    let a : Array[@delta.Atom[Int32]] = []
    let b_arr : Array[@delta.Atom[Int32]] = []
    for k = 0; k < 20; k = k + 1 {
      a.push(@delta.atom(rt, k))
      b_arr.push(@delta.atom(rt, k + 100))
    }
    let out = @delta.computed(rt, fn() {
      let arr = if flag.get() { a } else { b_arr }
      let mut sum = 0
      for k = 0; k < arr.length(); k = k + 1 {
        sum += arr[k].get()
      }
      sum
    })
    let mut sink = 0
    ignore(@delta.autorun(rt, fn() { sink = out.get() }))
    let mut step = 0
    b.bench(fn() {
      step += 1
      flag.set(step % 2 == 0)
      b.keep(sink)
    })
  })
  scope.dispose()
}

///|
test "06_list_map_push_pop_10k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = []
    for k = 0; k < 10000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let mapped = @delta.map(list, fn(x) { x + 1 })
    let mut i = 0
    b.bench(fn() {
      i += 1
      list.push(i)
      let v = mapped.peek_at(10000).unwrap_or(0)
      ignore(list.pop())
      b.keep(v)
    })
  })
  scope.dispose()
}

///|
test "07_list_map_skip_push_pop_10k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = []
    for k = 0; k < 10000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let mapped = @delta.map(list, skip_item_effect=true, fn(x) { x + 1 })
    let mut i = 0
    b.bench(fn() {
      i += 1
      list.push(i)
      let v = mapped.peek_at(10000).unwrap_or(0)
      ignore(list.pop())
      b.keep(v)
    })
  })
  scope.dispose()
}

///|
test "08_list_map_unshift_shift_1k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = []
    for k = 0; k < 1000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let mapped = @delta.map(list, fn(x) { x + 1 })
    let mut i = 0
    b.bench(fn() {
      i += 1
      list.unshift(i)
      let v = mapped.peek_at(0).unwrap_or(0)
      ignore(list.shift())
      b.keep(v)
    })
  })
  scope.dispose()
}

///|
test "09_list_map_reactive_item_1k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let factor = @delta.atom(rt, 0)
    let init : Array[Int32] = []
    for k = 0; k < 1000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let mapped = @delta.map(list, fn(x) { x + factor.get() })
    let mut i = 0
    b.bench(fn() {
      i += 1
      factor.set(i)
      b.keep(mapped.peek_at(999).unwrap_or(0))
    })
  })
  scope.dispose()
}

///|
test "10_list_pipeline_2k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = []
    for k = 0; k < 2000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let sum = @delta.chain(list)
      .filter(fn(x) { x % 2 == 0 })
      .map(skip_item_effect=true, fn(x) { x * 3 })
      .reduce_to_atom(0, fn(acc, v, _idx) { acc + v })
    let mut i = 0
    b.bench(fn() {
      i += 1
      list.push(i * 2)
      list.set(1000, i * 2 + 2)
      ignore(list.pop())
      b.keep(sum.peek())
    })
  })
  scope.dispose()
}

///|
test "11_list_to_sorted_2k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = []
    for k = 0; k < 2000; k = k + 1 {
      init.push(k * 37 % 2000)
    }
    let list = @delta.rx_list(rt, init)
    let sorted = @delta.to_sorted(list, fn(a, b) { a - b })
    let mut i = 0
    b.bench(fn() {
      i += 1
      list.push(i * 53 % 2000)
      let v = sorted.peek_at(1000).unwrap_or(0)
      ignore(list.pop())
      b.keep(v)
    })
  })
  scope.dispose()
}

///|
test "12_list_map_swap_2k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = []
    for k = 0; k < 2000; k = k + 1 {
      init.push(k * 10)
    }
    let list = @delta.rx_list(rt, init)
    let mapped = @delta.map_with_index(list, fn(x, idx, _ctx) { x + idx.get() })
    b.bench(fn() {
      list.swap(100, 1900)
      b.keep(
        mapped.peek_at(100).unwrap_or(0) + mapped.peek_at(1900).unwrap_or(0),
      )
    })
  })
  scope.dispose()
}

///|
test "13_map_fine_grained_1k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let entries : Array[(Int32, Int32)] = []
    for k = 0; k < 1000; k = k + 1 {
      entries.push((k, k * 2))
    }
    let m = @delta.rx_map(rt, entries)
    let watchers : Array[@delta.Computed[Int32]] = []
    for k = 0; k < 100; k = k + 1 {
      let key = k
      watchers.push(@delta.computed(rt, fn() { m.get(key).unwrap_or(0) }))
    }
    let mut i = 0
    b.bench(fn() {
      i += 1
      let key = i % 100
      m.set(key, i)
      m.set(500, i)
      b.keep(watchers[key].peek())
    })
  })
  scope.dispose()
}

///|
test "14_set_algebra_1k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let a_init : Array[Int32] = []
    let b_init : Array[Int32] = []
    for k = 0; k < 1000; k = k + 1 {
      a_init.push(k)
      b_init.push(k + 500)
    }
    let sa = @delta.rx_set(rt, a_init)
    let sb = @delta.rx_set(rt, b_init)
    let u = sa.union(sb)
    let inter = sa.intersection(sb)
    let diff = sa.difference(sb)
    let mut i = 0
    b.bench(fn() {
      i += 1
      let v1 = 2000 + i % 500
      let v2 = i % 500
      sa.add(v1)
      sb.add(v2)
      let s = u.peek_size() + inter.peek_size() + diff.peek_size()
      sa.delete(v1)
      sb.delete(v2)
      b.keep(s)
    })
  })
  scope.dispose()
}

///|
test "15_group_by_1k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = []
    for k = 0; k < 1000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let grouped = @delta.group_by(list, fn(x) { x % 10 })
    let mut i = 0
    b.bench(fn() {
      i += 1
      list.push(1000 + i)
      let target = i % 10
      list.set(10, target)
      let n = match grouped.peek_get(target) {
        Some(bucket) => bucket.peek_length()
        None => 0
      }
      ignore(list.pop())
      b.keep(n)
    })
  })
  scope.dispose()
}

///|
test "16_selection_switch_5k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = []
    for k = 0; k < 5000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let sel : @delta.Atom[Int32?] = @delta.atom(rt, Some(0))
    let view = @delta.create_single_selection(list, sel, auto_reset=true)
    let mut count = 0
    for k = 0; k < 5000; k = k + 1 {
      let (_, flag) = view.peek_at(k).unwrap()
      ignore(@delta.autorun(rt, fn() { if flag.get() { count += 1 } }))
    }
    let mut i = 0
    b.bench(fn() {
      i = (i + 1) % 5000
      sel.set(Some(i))
      b.keep(count)
    })
  })
  scope.dispose()
}

///|
test "17_lifecycle_create_dispose" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  b.bench(fn() {
    let scope = rt.create_scope()
    let mut acc = 0
    scope.with_scope(fn() {
      let init : Array[Int32] = []
      for k = 0; k < 100; k = k + 1 {
        init.push(k)
      }
      let list = @delta.rx_list(rt, init)
      let filtered = @delta.filter(list, fn(x) { x % 2 == 0 })
      let mapped = @delta.map(filtered, fn(x) { x * 2 })
      let grouped = @delta.group_by(list, fn(x) { x % 5 })
      let sel : @delta.Atom[Int32?] = @delta.atom(rt, Some(0))
      let selection = @delta.create_single_selection(list, sel, auto_reset=true)
      let len_c = @delta.computed(rt, fn() { mapped.length().get() })
      let mut last_len = 0
      ignore(@delta.autorun(rt, fn() { last_len = len_c.get() }))
      for step = 0; step < 5; step = step + 1 {
        list.push(200 + step * 2)
        sel.set(Some(step))
        ignore(list.pop())
      }
      acc = last_len + grouped.peek_size() + selection.peek_length()
    })
    scope.dispose()
    b.keep(acc)
  })
}
