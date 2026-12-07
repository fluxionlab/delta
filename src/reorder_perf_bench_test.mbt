///|
test "issue4_01_reposition_head_to_tail_1k_patch_only" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array(capacity=1000)
    for k = 0; k < 1000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let mut patch_count = 0
    ignore(
      list.on_change(fn(patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @delta.ListPatch::Reorder(info) => patch_count += info.moved_count
            _ => ()
          }
        }
      }),
    )
    b.bench(fn() {
      list.reposition(0, 999)
      b.keep(patch_count)
    })
  })
  scope.dispose()
}

///|
test "issue4_02_reposition_tail_to_head_1k_patch_only" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array(capacity=1000)
    for k = 0; k < 1000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let mut patch_count = 0
    ignore(
      list.on_change(fn(patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @delta.ListPatch::Reorder(info) => patch_count += info.moved_count
            _ => ()
          }
        }
      }),
    )
    b.bench(fn() {
      list.reposition(999, 0)
      b.keep(patch_count)
    })
  })
  scope.dispose()
}

///|
test "issue4_03_reposition_block_100_1k_patch_only" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array(capacity=1000)
    for k = 0; k < 1000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let mut patch_count = 0
    ignore(
      list.on_change(fn(patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @delta.ListPatch::Reorder(info) => patch_count += info.moved_count
            _ => ()
          }
        }
      }),
    )
    let mut forward = true
    b.bench(fn() {
      if forward {
        list.reposition(100, 700, limit=100)
      } else {
        list.reposition(700, 100, limit=100)
      }
      forward = !forward
      b.keep(patch_count)
    })
  })
  scope.dispose()
}

///|
test "issue4_04_swap_2_1k_patch_only" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array(capacity=1000)
    for k = 0; k < 1000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let mut patch_count = 0
    ignore(
      list.on_change(fn(patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @delta.ListPatch::Reorder(info) => patch_count += info.moved_count
            _ => ()
          }
        }
      }),
    )
    b.bench(fn() {
      list.swap(1, 998)
      b.keep(patch_count)
    })
  })
  scope.dispose()
}

///|
test "issue4_05_sort_self_1k_toggle_asc_desc" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array(capacity=1000)
    for k = 0; k < 1000; k = k + 1 {
      init.push(k * 37 % 1000)
    }
    let list = @delta.rx_list(rt, init)
    let mut patch_count = 0
    ignore(
      list.on_change(fn(patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @delta.ListPatch::Reorder(info) => patch_count += info.moved_count
            _ => ()
          }
        }
      }),
    )
    let mut asc = true
    b.bench(fn() {
      if asc {
        list.sort_self(fn(a, b) { a - b })
      } else {
        list.sort_self(fn(a, b) { b - a })
      }
      asc = !asc
      b.keep(patch_count)
    })
  })
  scope.dispose()
}

///|
test "issue4_06_sort_self_1k_pseudo_random" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array(capacity=1000)
    for k = 0; k < 1000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let mut patch_count = 0
    ignore(
      list.on_change(fn(patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @delta.ListPatch::Reorder(info) => patch_count += info.moved_count
            _ => ()
          }
        }
      }),
    )
    let mut salt : Int32 = 1
    b.bench(fn() {
      salt = (salt * 1103515245 + 12345) & 0x7fffffff
      let mask = salt
      list.sort_self(fn(a, b) { (a ^ mask) - (b ^ mask) })
      b.keep(patch_count)
    })
  })
  scope.dispose()
}

///|
test "issue4_07_reorder_explicit_1k_rotation" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array(capacity=1000)
    let moves : Array[(Int32, Int32)] = Array(capacity=1000)
    for k = 0; k < 1000; k = k + 1 {
      init.push(k)
      moves.push((k, (k + 1) % 1000))
    }
    let list = @delta.rx_list(rt, init)
    let mut patch_count = 0
    ignore(
      list.on_change(fn(patches) {
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @delta.ListPatch::Reorder(info) => patch_count += info.moved_count
            _ => ()
          }
        }
      }),
    )
    b.bench(fn() {
      list.reorder(moves)
      b.keep(patch_count)
    })
  })
  scope.dispose()
}

///|
test "issue4_08_reposition_with_selection_1k" (b : @bench.T) {
  let rt = @delta.Runtime::new()
  let scope = rt.create_scope()
  scope.with_scope(fn() {
    let init : Array[Int32] = Array(capacity=1000)
    for k = 0; k < 1000; k = k + 1 {
      init.push(k)
    }
    let list = @delta.rx_list(rt, init)
    let sel : @delta.Atom[Int32?] = @delta.atom(rt, Some(500))
    let view = @delta.create_single_selection(list, sel, auto_reset=true)
    b.bench(fn() {
      list.reposition(0, 999)
      b.keep(view.peek_length())
    })
  })
  scope.dispose()
}
