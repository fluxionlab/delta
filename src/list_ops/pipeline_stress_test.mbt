///|
priv struct PipeItem {
  p_id : Int32
  p_weight : @core.Atom[Int32]
  p_active : @core.Atom[Bool]
}

///|
priv struct PipeMapped {
  pm_id : Int32
  pm_score : Int32
}

///|
priv struct PipeAcc {
  pa_sum : Int32
  pa_count : Int32
}

///|
fn oracle_slice_bounds(
  len : Int32,
  start : Int32,
  end : Int32,
) -> (Int32, Int32) {
  let s0 = if start < 0 { len + start } else { start }
  let s = if s0 < 0 { 0 } else if s0 > len { len } else { s0 }
  let e0 = if end < 0 { len + end } else { end }
  let e1 = if e0 < 0 { 0 } else if e0 > len { len } else { e0 }
  let e = if e1 < s { s } else { e1 }
  (s, e)
}

///|
fn oracle_stable_sort_mapped(items : Array[PipeMapped]) -> Array[PipeMapped] {
  let indexed : Array[(PipeMapped, Int32)] = Array(capacity=items.length())
  for i = 0; i < items.length(); i = i + 1 {
    indexed.push((items[i], i))
  }
  // Insertion sort is trivially deterministic and stable across all targets
  for i = 1; i < indexed.length(); i = i + 1 {
    let key = indexed[i]
    let mut j = i - 1
    while j >= 0 {
      let cur = indexed[j]
      let cmp = cur.0.pm_score - key.0.pm_score
      if cmp > 0 || (cmp == 0 && cur.1 > key.1) {
        indexed[j + 1] = cur
        j -= 1
      } else {
        break
      }
    }
    indexed[j + 1] = key
  }
  indexed.map(fn(p) { p.0 })
}

///|
test "stress: >=100-item full 11-operator cascading pipeline matches linear oracle across 80 compound mutations with zero residue" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  let min_weight = root.with_scope(fn() { @core.Atom::new(rt, 20) })
  let bonus = root.with_scope(fn() { @core.Atom::new(rt, 5) })
  let target_val = root.with_scope(fn() { @core.Atom::new(rt, 90) })

  let mut next_id : Int32 = 1
  let make_item = fn(w : Int32, act : Bool) -> PipeItem {
    let id = next_id
    next_id += 1
    root.with_scope(fn() {
      {
        p_id: id,
        p_weight: @core.Atom::new(rt, w),
        p_active: @core.Atom::new(rt, act),
      }
    })
  }

  // Initialize >=100 items (120 items in src_main, 12 in src_side)
  let init_main : Array[PipeItem] = Array(capacity=120)
  for i = 0; i < 120; i = i + 1 {
    init_main.push(make_item(i * 17 % 100, i % 5 != 0))
  }
  let init_side : Array[Int32] = Array(capacity=12)
  for i = 0; i < 12; i = i + 1 {
    init_side.push(i * 7 + 3)
  }

  let mut opt_cleanups : Int32 = 0
  let mut eval_cleanups : Int32 = 0

  let (
    src_main,
    src_side,
    filtered,
    mapped_idx,
    sorted,
    static_scores,
    sliced,
    side_mapped,
    combined,
    combined_all,
    sum_atom,
    sum_eq_atom,
    fi_atom,
    f_atom,
    feq_atom,
    some_atom,
    every_atom,
  ) = root.with_scope(fn() {
    let sm = @list.RxList::new(rt, init_main)
    let ss = @list.RxList::new(rt, init_side)

    // Stage 1: filter (reads item-internal + external reactive atoms)
    let flt = @list_ops.filter(sm, fn(it : PipeItem) {
      it.p_active.get() && it.p_weight.get() >= min_weight.get()
    })

    // Stage 2: map_with_index (reads item-internal, external atom, index atom, and registers cleanups)
    let midx = @list_ops.map_with_index(
      flt,
      on_cleanup=fn(_m) { opt_cleanups += 1 },
      fn(it : PipeItem, idx, ctx) {
        ctx.on_cleanup(fn() { eval_cleanups += 1 })
        {
          pm_id: it.p_id,
          pm_score: it.p_weight.get() + bonus.get() + idx.get() % 7,
        }
      },
    )

    // Stage 3: to_sorted (stable sort on non-Eq PipeMapped by pm_score)
    let srt = @list_ops.to_sorted(midx, fn(a : PipeMapped, b : PipeMapped) {
      a.pm_score - b.pm_score
    })

    // Stage 4: map(skip_item_effect=true) extracting score projection
    let st_scores = @list_ops.map(srt, skip_item_effect=true, fn(
      m : PipeMapped,
    ) {
      m.pm_score
    })

    // Stage 5: slice with positive start & negative end
    let slc = @list_ops.slice(st_scores, start=5, end=-5)

    // Side branch: reactive map over src_side
    let side_m = @list_ops.map(ss, fn(x) { x * 2 + bonus.get() })

    // Stage 6: concat & concat_all (with duplicate source `slc`)
    let comb = @list_ops.concat(slc, [side_m])
    let comb_all = @list_ops.concat_all(rt, [slc, side_m, slc])

    // Stage 7: all scalar Atom operators on `combined`
    let red = @list_ops.reduce_to_atom(comb, 0, fn(acc, x, idx) {
      acc + x + idx
    })
    let red_eq = @list_ops.reduce_to_atom_with_eq(
      comb,
      { pa_sum: 0, pa_count: 0, },
      eq=fn(a : PipeAcc, b : PipeAcc) {
        a.pa_sum == b.pa_sum && a.pa_count == b.pa_count
      },
      fn(acc, x, _idx) {
        { pa_sum: acc.pa_sum + x, pa_count: acc.pa_count + 1, }
      },
    )
    let fi = @list_ops.find_index(comb, fn(x) { x > target_val.get() })
    let f = @list_ops.find(comb, fn(x) { x > target_val.get() })
    let feq = @list_ops.find_with_eq(comb, eq=fn(a, b) { a == b }, fn(x) {
      x > target_val.get()
    })
    let any_hi = @list_ops.some(comb, fn(x) { x > target_val.get() })
    let all_nonneg = @list_ops.every(comb, fn(x) { x >= 0 })

    (
      sm, ss, flt, midx, srt, st_scores, slc, side_m, comb, comb_all, red, red_eq,
      fi, f, feq, any_hi, all_nonneg,
    )
  })

  let check_oracle = fn() -> Unit raise {
    let raw_main = src_main.peek_array()
    let raw_side = src_side.peek_array()
    let mw = min_weight.peek()
    let bn = bonus.peek()
    let tv = target_val.peek()

    // Oracle Stage 1: filter
    let exp_flt : Array[PipeItem] = []
    for i = 0; i < raw_main.length(); i = i + 1 {
      let it = raw_main[i]
      if it.p_active.peek() && it.p_weight.peek() >= mw {
        exp_flt.push(it)
      }
    }
    assert_eq(
      filtered.peek_array().map(fn(x) { x.p_id }),
      exp_flt.map(fn(x) { x.p_id }),
    )

    // Oracle Stage 2: map_with_index
    let exp_mapped : Array[PipeMapped] = Array(capacity=exp_flt.length())
    for i = 0; i < exp_flt.length(); i = i + 1 {
      let it = exp_flt[i]
      exp_mapped.push({
        pm_id: it.p_id,
        pm_score: it.p_weight.peek() + bn + i % 7,
      })
    }
    assert_eq(
      mapped_idx.peek_array().map(fn(m) { (m.pm_id, m.pm_score) }),
      exp_mapped.map(fn(m) { (m.pm_id, m.pm_score) }),
    )

    // Oracle Stage 3 & 4: stable sort + static score projection
    let exp_sorted = oracle_stable_sort_mapped(exp_mapped)
    assert_eq(
      sorted.peek_array().map(fn(m) { (m.pm_id, m.pm_score) }),
      exp_sorted.map(fn(m) { (m.pm_id, m.pm_score) }),
    )
    let exp_scores = exp_sorted.map(fn(m) { m.pm_score })
    assert_eq(static_scores.peek_array(), exp_scores)

    // Oracle Stage 5: slice(5, -5)
    let (s_lo, s_hi) = oracle_slice_bounds(exp_scores.length(), 5, -5)
    let exp_sliced : Array[Int32] = Array(capacity=s_hi - s_lo)
    for i = s_lo; i < s_hi; i = i + 1 {
      exp_sliced.push(exp_scores[i])
    }
    assert_eq(sliced.peek_array(), exp_sliced)

    // Oracle Side + Stage 6: concat & concat_all
    let exp_side : Array[Int32] = raw_side.map(fn(x) { x * 2 + bn })
    assert_eq(side_mapped.peek_array(), exp_side)

    let exp_comb : Array[Int32] = []
    for i = 0; i < exp_sliced.length(); i = i + 1 {
      exp_comb.push(exp_sliced[i])
    }
    for i = 0; i < exp_side.length(); i = i + 1 {
      exp_comb.push(exp_side[i])
    }
    assert_eq(combined.peek_array(), exp_comb)

    let exp_comb_all : Array[Int32] = []
    for i = 0; i < exp_comb.length(); i = i + 1 {
      exp_comb_all.push(exp_comb[i])
    }
    for i = 0; i < exp_sliced.length(); i = i + 1 {
      exp_comb_all.push(exp_sliced[i])
    }
    assert_eq(combined_all.peek_array(), exp_comb_all)

    // Oracle Stage 7: scalar Atom operators
    let mut exp_weighted_sum : Int32 = 0
    let mut exp_plain_sum : Int32 = 0
    let mut exp_fi : Int32 = -1
    let mut exp_f : Int32? = None
    let mut exp_every = true
    for i = 0; i < exp_comb.length(); i = i + 1 {
      let x = exp_comb[i]
      exp_weighted_sum += x + i
      exp_plain_sum += x
      if exp_fi == -1 && x > tv {
        exp_fi = i
        exp_f = Some(x)
      }
      if x < 0 {
        exp_every = false
      }
    }
    assert_eq(sum_atom.peek(), exp_weighted_sum)
    let got_eq_acc = sum_eq_atom.peek()
    assert_eq(got_eq_acc.pa_sum, exp_plain_sum)
    assert_eq(got_eq_acc.pa_count, exp_comb.length())
    assert_eq(fi_atom.peek(), exp_fi)
    assert_eq(f_atom.peek(), exp_f)
    assert_eq(feq_atom.peek(), exp_f)
    assert_eq(some_atom.peek(), exp_fi != -1)
    assert_eq(every_atom.peek(), exp_every)
  }

  check_oracle()

  let mut seed : Int32 = 135792468
  let next_rand = fn() -> Int32 {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff
    seed
  }

  for step = 0; step < 80; step = step + 1 {
    let op = step % 13
    let mlen = src_main.peek_length()
    let slen = src_side.peek_length()
    if op == 0 {
      // push
      src_main.push(make_item(next_rand() % 120 - 10, next_rand() % 4 != 0))
    } else if op == 1 {
      // unshift
      src_main.unshift(make_item(next_rand() % 120 - 10, true))
    } else if op == 2 && mlen >= 4 {
      // splice delete + insert
      let idx = next_rand() % mlen
      let del = next_rand() % 4
      let ins = [
        make_item(next_rand() % 110, true),
        make_item(next_rand() % 110, false),
      ]
      ignore(src_main.splice(idx, del, inserted=ins))
    } else if op == 3 && mlen > 0 {
      // set
      let idx = next_rand() % mlen
      src_main.set(idx, make_item(next_rand() % 120 - 5, next_rand() % 3 != 0))
    } else if op == 4 && mlen >= 2 {
      // swap
      let i = next_rand() % mlen
      let j = next_rand() % mlen
      src_main.swap(i, j)
    } else if op == 5 && mlen >= 6 {
      // multi-item block reposition
      let from = next_rand() % (mlen - 3)
      let to = next_rand() % (mlen - 3)
      src_main.reposition(from, to, limit=3)
    } else if op == 6 && mlen >= 2 {
      // sort_self
      if step % 2 == 0 {
        src_main.sort_self(fn(a, b) { a.p_weight.peek() - b.p_weight.peek() })
      } else {
        src_main.sort_self(fn(a, b) { b.p_id - a.p_id })
      }
    } else if op == 7 && mlen > 0 {
      // item-internal reactive signal mutations
      let idx1 = next_rand() % mlen
      let idx2 = next_rand() % mlen
      let it1 = src_main.peek_at(idx1).unwrap()
      let it2 = src_main.peek_at(idx2).unwrap()
      it1.p_weight.set(next_rand() % 120 - 15)
      it2.p_active.set(!it2.p_active.peek())
    } else if op == 8 {
      // external reactive signal mutations
      min_weight.set(next_rand() % 50)
      bonus.set(next_rand() % 20 - 5)
      target_val.set(next_rand() % 110)
    } else if op == 9 {
      // src_side structural mutations
      if slen > 2 {
        ignore(src_side.splice(1, 1, inserted=[next_rand() % 60 - 10]))
        src_side.swap(0, src_side.peek_length() - 1)
      } else {
        src_side.push_all([next_rand() % 50, next_rand() % 50, -3])
      }
    } else if op == 10 && mlen >= 5 {
      // Compound concurrent batch: structural patches on BOTH sources + item-internal + external signals
      rt.batch(fn() {
        let idx = next_rand() % mlen
        src_main.peek_at(idx).unwrap().p_weight.set(next_rand() % 130 - 10)
        ignore(
          src_main.splice(0, 2, inserted=[make_item(next_rand() % 110, true)]),
        )
        src_main.swap(0, src_main.peek_length() - 1)
        src_side.push(next_rand() % 80 - 5)
        min_weight.set(next_rand() % 40)
        bonus.set(next_rand() % 15)
        target_val.set(next_rand() % 100)
      })
    } else if op == 11 {
      // Clear both sources -> verify empty pipeline state, then refill >=100 items on next step or immediately
      src_main.clear()
      src_side.clear()
      check_oracle()
      let refill_main : Array[PipeItem] = Array(capacity=105)
      for i = 0; i < 105; i = i + 1 {
        refill_main.push(make_item(next_rand() % 120 - 5, next_rand() % 5 != 0))
      }
      src_main.replace_data(refill_main)
      src_side.replace_data([10, 20, -2, 30, 40])
    } else {
      // replace_data with >=100 fresh items
      let fresh : Array[PipeItem] = Array(capacity=110)
      for i = 0; i < 110; i = i + 1 {
        fresh.push(make_item(next_rand() % 120, next_rand() % 4 != 0))
      }
      src_main.replace_data(fresh)
    }
    check_oracle()
  }

  assert_true(opt_cleanups > 0)
  assert_true(eval_cleanups > 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "stress: >=100-item cascading pipeline preserves strict O(|Delta|), O(log N), and O(0) incremental bounds" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  let init_src : Array[Int32] = Array(capacity=120)
  for i = 0; i < 120; i = i + 1 {
    init_src.push(i)
  }
  let init_side : Array[Int32] = [1000, 1001, 1002, 1003, 1004]

  let mut filter_calls : Int32 = 0
  let mut map_idx_calls : Int32 = 0
  let mut static_map_calls : Int32 = 0
  let mut sort_cmp_calls : Int32 = 0
  let mut slice_patches : Int32 = 0
  let mut concat_patches : Int32 = 0
  let mut reduce_calls : Int32 = 0
  let mut find_idx_calls : Int32 = 0
  let mut find_calls : Int32 = 0
  let mut some_calls : Int32 = 0
  let mut every_calls : Int32 = 0

  let (src, side, combined, sum_atom, fi_atom, f_atom, s_atom, e_atom) = root.with_scope(fn() {
      let l = @list.RxList::new(rt, init_src)
      let sd = @list.RxList::new(rt, init_side)
      let flt = @list_ops.filter(l, fn(x) {
        filter_calls += 1
        x >= 0
      })
      let midx = @list_ops.map_with_index(flt, fn(x, _idx, _ctx) {
        map_idx_calls += 1
        x * 2
      })
      let srt = @list_ops.to_sorted(midx, fn(a, b) {
        sort_cmp_calls += 1
        a - b
      })
      let smap = @list_ops.map(srt, skip_item_effect=true, fn(x) {
        static_map_calls += 1
        x
      })
      let slc = @list_ops.slice(smap, start=10, end=40)
      ignore(slc.on_change(fn(ps) { slice_patches += ps.length() }))

      let comb = @list_ops.concat(slc, [sd])
      ignore(comb.on_change(fn(ps) { concat_patches += ps.length() }))

      // Target 24 sits at index 2 of `slc` (values [20, 22, 24, ..., 78])
      let red = @list_ops.reduce_to_atom(comb, 0, fn(acc, x, _idx) {
        reduce_calls += 1
        acc + x
      })
      let fi = @list_ops.find_index(comb, fn(x) {
        find_idx_calls += 1
        x == 24
      })
      let f = @list_ops.find(comb, fn(x) {
        find_calls += 1
        x == 24
      })
      let s = @list_ops.some(comb, fn(x) {
        some_calls += 1
        x == 24
      })
      let e = @list_ops.every(comb, fn(x) {
        every_calls += 1
        x != 24
      })
      (l, sd, comb, red, fi, f, s, e)
    },
  )

  assert_eq(combined.peek_length(), 35)
  assert_eq(fi_atom.peek(), 2)
  assert_eq(f_atom.peek(), Some(24))
  assert_eq(s_atom.peek(), true)
  assert_eq(e_atom.peek(), false)

  // 1. Push 1 large item (200 -> mapped 400, sorts past slice(10,40)) onto 120-item `src`:
  //    - filter: strictly +1
  //    - map_with_index: strictly +1
  //    - to_sorted: O(log N) <= 8 comparisons
  //    - static map: strictly +1
  //    - slice, concat, reduce, find_index, find, some, every: strictly 0!
  let f0 = filter_calls
  let m0 = map_idx_calls
  let sm0 = static_map_calls
  let c0 = sort_cmp_calls
  let sl0 = slice_patches
  let cc0 = concat_patches
  let r0 = reduce_calls
  let fi0 = find_idx_calls
  let fn0 = find_calls
  let so0 = some_calls
  let ev0 = every_calls

  src.push(200)
  assert_eq(filter_calls - f0, 1)
  assert_eq(map_idx_calls - m0, 1)
  assert_eq(static_map_calls - sm0, 1)
  assert_true(sort_cmp_calls - c0 <= 8)
  assert_eq(slice_patches - sl0, 0)
  assert_eq(concat_patches - cc0, 0)
  assert_eq(reduce_calls - r0, 0)
  assert_eq(find_idx_calls - fi0, 0)
  assert_eq(find_calls - fn0, 0)
  assert_eq(some_calls - so0, 0)
  assert_eq(every_calls - ev0, 0)

  // 2. Push 1 item onto `side` (tail append on `combined`, strictly after match index 2):
  //    - upstream filter/map/sort/static/slice: strictly 0!
  //    - concat: strictly 1 localized Splice!
  //    - reduce_to_atom: strictly +1 via tail-append fast path!
  //    - find_index/find/some/every: strictly 0!
  let sum_before = sum_atom.peek()
  let f1 = filter_calls
  let m1 = map_idx_calls
  let sm1 = static_map_calls
  let c1 = sort_cmp_calls
  let sl1 = slice_patches
  let cc1 = concat_patches
  let r1 = reduce_calls
  let fi1 = find_idx_calls
  let fn1 = find_calls
  let so1 = some_calls
  let ev1 = every_calls

  side.push(2000)
  assert_eq(filter_calls - f1, 0)
  assert_eq(map_idx_calls - m1, 0)
  assert_eq(static_map_calls - sm1, 0)
  assert_eq(sort_cmp_calls - c1, 0)
  assert_eq(slice_patches - sl1, 0)
  assert_eq(concat_patches - cc1, 1)
  assert_eq(reduce_calls - r1, 1)
  assert_eq(sum_atom.peek(), sum_before + 2000)
  assert_eq(find_idx_calls - fi1, 0)
  assert_eq(find_calls - fn1, 0)
  assert_eq(some_calls - so1, 0)
  assert_eq(every_calls - ev1, 0)

  // 3. Reorder on 121-item `src` (swap(0, 120)):
  //    - filter: 0 predicate calls!
  //    - map_with_index (not reading index atom): 0 calls!
  //    - static map: 0 calls!
  //    - slice/concat/reduce/find/some/every: 0 writes & 0 calls (unique keys preserve sorted order)!
  let f2 = filter_calls
  let m2 = map_idx_calls
  let sm2 = static_map_calls
  let sl2 = slice_patches
  let r2 = reduce_calls
  let fi2 = find_idx_calls

  src.swap(0, 120)
  assert_eq(filter_calls - f2, 0)
  assert_eq(map_idx_calls - m2, 0)
  assert_eq(static_map_calls - sm2, 0)
  assert_eq(slice_patches - sl2, 0)
  assert_eq(reduce_calls - r2, 0)
  assert_eq(find_idx_calls - fi2, 0)

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
