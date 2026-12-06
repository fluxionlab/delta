///|
struct SelDiffRng {
  mut state : UInt32
}

///|
fn SelDiffRng::new(seed : UInt32) -> SelDiffRng {
  { state: seed, }
}

///|
fn SelDiffRng::next_u32(self : SelDiffRng) -> UInt32 {
  self.state = self.state * 1664525U + 1013904223U
  self.state
}

///|
fn SelDiffRng::next_int(self : SelDiffRng, bound : Int32) -> Int32 {
  if bound <= 0 {
    0
  } else {
    ((self.next_u32() >> 4) % bound.reinterpret_as_uint()).reinterpret_as_int()
  }
}

///|
struct OpaqueRecord {
  id : Int32
  token : @core.Atom[Int32]
}

///|
fn assert_single_sel_matches(
  source : @list.RxList[Int32],
  selected : @core.Atom[Int32?],
  out : @list.RxList[(Int32, @core.Atom[Bool])],
  expected_selected : Int32?,
) -> Unit raise {
  let src = source.peek_array()
  let got = out.peek_array()
  assert_eq(selected.peek(), expected_selected)
  assert_eq(got.length(), src.length())
  for i = 0; i < src.length(); i = i + 1 {
    let (item, flag) = got[i]
    assert_eq(item, src[i])
    assert_eq(flag.peek(), expected_selected == Some(item))
  }
}

///|
fn assert_multi_sel_matches(
  source : @list.RxList[Int32],
  selected : @set.RxSet[Int32],
  out : @list.RxList[(Int32, @core.Atom[Bool])],
  expected_set : Map[Int32, Unit],
  domain : Int32,
) -> Unit raise {
  let src = source.peek_array()
  let got = out.peek_array()
  assert_eq(selected.peek_size(), expected_set.length())
  for v = 0; v < domain; v = v + 1 {
    assert_eq(selected.peek_has(v), expected_set.contains(v))
  }
  assert_eq(got.length(), src.length())
  for i = 0; i < src.length(); i = i + 1 {
    let (item, flag) = got[i]
    assert_eq(item, src[i])
    assert_eq(flag.peek(), expected_set.contains(item))
  }
}

///|
fn apply_ref_auto_reset_value(
  removed : Array[Int32],
  post_source : Array[Int32],
  ref_single : Ref[Int32?],
  ref_multi : Map[Int32, Unit],
) -> Unit {
  let live_counts : Map[Int32, Int32] = Map([])
  for i = 0; i < post_source.length(); i = i + 1 {
    let v = post_source[i]
    live_counts.set(v, live_counts.get(v).unwrap_or(0) + 1)
  }
  for i = 0; i < removed.length(); i = i + 1 {
    let v = removed[i]
    if !live_counts.contains(v) {
      if ref_single.val == Some(v) {
        ref_single.val = None
      }
      ref_multi.remove(v)
    }
  }
}

///|
fn run_create_selection_fuzz(
  seed : UInt32,
  steps : Int32,
  use_queue : Bool,
) -> Unit raise {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rng = SelDiffRng::new(seed)
  let q = @core.QueueScheduler::new()
  let domain : Int32 = 6

  let (
    source,
    s_keep,
    s_reset,
    m_keep,
    m_reset,
    out_s_keep,
    out_s_reset,
    out_m_keep,
    out_m_reset,
  ) = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [0, 1, 1, 2, 3])
    let sk : @core.Atom[Int32?] = @core.Atom::new(rt, Some(1))
    let sr : @core.Atom[Int32?] = @core.Atom::new(rt, Some(1))
    let mk : @set.RxSet[Int32] = @set.RxSet::new(rt, [0, 2])
    let mr : @set.RxSet[Int32] = @set.RxSet::new(rt, [0, 2])
    let osk = if use_queue {
      @selection.create_single_selection(l, sk, auto_reset=false, scheduler=q)
    } else {
      @selection.create_single_selection(l, sk, auto_reset=false)
    }
    let osr = if use_queue {
      @selection.create_single_selection(l, sr, auto_reset=true, scheduler=q)
    } else {
      @selection.create_single_selection(l, sr, auto_reset=true)
    }
    let omk = if use_queue {
      @selection.create_multi_selection(l, mk, auto_reset=false, scheduler=q)
    } else {
      @selection.create_multi_selection(l, mk, auto_reset=false)
    }
    let omr = if use_queue {
      @selection.create_multi_selection(l, mr, auto_reset=true, scheduler=q)
    } else {
      @selection.create_multi_selection(l, mr, auto_reset=true)
    }
    (l, sk, sr, mk, mr, osk, osr, omk, omr)
  })

  let ref_sk : Ref[Int32?] = Ref(Some(1))
  let ref_sr : Ref[Int32?] = Ref(Some(1))
  let ref_mk : Map[Int32, Unit] = Map([(0, ()), (2, ())])
  let ref_mr : Map[Int32, Unit] = Map([(0, ()), (2, ())])

  let check_all = fn() -> Unit raise {
    assert_single_sel_matches(source, s_keep, out_s_keep, ref_sk.val)
    assert_single_sel_matches(source, s_reset, out_s_reset, ref_sr.val)
    assert_multi_sel_matches(source, m_keep, out_m_keep, ref_mk, domain)
    assert_multi_sel_matches(source, m_reset, out_m_reset, ref_mr, domain)
  }
  check_all()

  for step = 0; step < steps; step = step + 1 {
    let op = rng.next_int(11)
    let len = source.peek_length()
    if op == 0 || op == 1 {
      // Splice (may duplicate values)
      let start = if len == 0 { 0 } else { rng.next_int(len + 1) }
      let max_del = if len - start > 3 { 3 } else { len - start }
      let del_count = if max_del == 0 { 0 } else { rng.next_int(max_del + 1) }
      let ins_count = rng.next_int(4)
      let ins : Array[Int32] = []
      for i = 0; i < ins_count; i = i + 1 {
        ins.push(rng.next_int(domain))
      }
      let deleted = source.splice(start, del_count, inserted=ins)
      apply_ref_auto_reset_value(deleted, source.peek_array(), ref_sr, ref_mr)
    } else if op == 2 && len > 0 {
      // SetAt
      let idx = rng.next_int(len)
      let old_v = source.peek_at(idx).unwrap()
      let new_v = rng.next_int(domain)
      source.set(idx, new_v)
      if old_v != new_v {
        apply_ref_auto_reset_value([old_v], source.peek_array(), ref_sr, ref_mr)
      }
    } else if op == 3 && len >= 2 {
      // Reorder
      let sub = rng.next_int(3)
      if sub == 0 {
        source.swap(rng.next_int(len), rng.next_int(len))
      } else if sub == 1 {
        source.reposition(rng.next_int(len), rng.next_int(len))
      } else {
        source.sort_self(fn(a, b) { a.compare(b) })
      }
    } else if op == 4 {
      // Clear
      let old_all = source.peek_array()
      source.clear()
      apply_ref_auto_reset_value(old_all, [], ref_sr, ref_mr)
    } else if op == 5 {
      // ReplaceAll
      let old_all = source.peek_array()
      let n = rng.next_int(7)
      let next_arr : Array[Int32] = []
      for i = 0; i < n; i = i + 1 {
        next_arr.push(rng.next_int(domain))
      }
      source.replace_data(next_arr)
      apply_ref_auto_reset_value(old_all, next_arr, ref_sr, ref_mr)
    } else if op == 6 {
      // Single selection set (Some or None, possibly outside current list)
      let next_v : Int32? = if rng.next_int(5) == 0 {
        None
      } else {
        Some(rng.next_int(domain))
      }
      s_keep.set(next_v)
      s_reset.set(next_v)
      ref_sk.val = next_v
      ref_sr.val = next_v
    } else if op == 7 {
      // Multi selection add/delete
      let v = rng.next_int(domain)
      if rng.next_int(2) == 0 {
        m_keep.add(v)
        m_reset.add(v)
        ref_mk.set(v, ())
        ref_mr.set(v, ())
      } else {
        m_keep.delete(v)
        m_reset.delete(v)
        ref_mk.remove(v)
        ref_mr.remove(v)
      }
    } else if op == 8 {
      // Multi selection clear or replace_data
      if rng.next_int(2) == 0 {
        m_keep.clear()
        m_reset.clear()
        ref_mk.clear()
        ref_mr.clear()
      } else {
        let next_vals : Array[Int32] = []
        ref_mk.clear()
        ref_mr.clear()
        let cnt = rng.next_int(4)
        for i = 0; i < cnt; i = i + 1 {
          let v = rng.next_int(domain)
          next_vals.push(v)
          ref_mk.set(v, ())
          ref_mr.set(v, ())
        }
        m_keep.replace(next_vals)
        m_reset.replace(next_vals)
      }
    } else if op == 9 {
      // Concurrent batch: change selection AND mutate source in same batch (B-01 stress!)
      let next_s : Int32? = if rng.next_int(4) == 0 {
        None
      } else {
        Some(rng.next_int(domain))
      }
      let mv = rng.next_int(domain)
      let add_mv = rng.next_int(2) == 0
      rt.batch(fn() {
        s_keep.set(next_s)
        s_reset.set(next_s)
        ref_sk.val = next_s
        ref_sr.val = next_s
        if add_mv {
          m_keep.add(mv)
          m_reset.add(mv)
          ref_mk.set(mv, ())
          ref_mr.set(mv, ())
        } else {
          m_keep.delete(mv)
          m_reset.delete(mv)
          ref_mk.remove(mv)
          ref_mr.remove(mv)
        }
        if source.peek_length() > 0 {
          let idx = rng.next_int(source.peek_length())
          let mode = rng.next_int(3)
          if mode == 0 {
            let del = source.splice(idx, 1, inserted=[rng.next_int(domain)])
            apply_ref_auto_reset_value(del, source.peek_array(), ref_sr, ref_mr)
          } else if mode == 1 {
            let old_v = source.peek_at(idx).unwrap()
            let nv = rng.next_int(domain)
            source.set(idx, nv)
            if old_v != nv {
              apply_ref_auto_reset_value(
                [old_v],
                source.peek_array(),
                ref_sr,
                ref_mr,
              )
            }
          } else {
            let old_all = source.peek_array()
            source.clear()
            apply_ref_auto_reset_value(old_all, [], ref_sr, ref_mr)
          }
        } else {
          source.push(rng.next_int(domain))
        }
      })
    } else {
      // Same-batch round-trip selection toggle (tests zero-flicker coalescing)
      let a = rng.next_int(domain)
      let b = rng.next_int(domain)
      let prev_sk = ref_sk.val
      let prev_sr = ref_sr.val
      rt.batch(fn() {
        s_keep.set(Some(a))
        s_keep.set(Some(b))
        s_keep.set(prev_sk)
        s_reset.set(Some(a))
        s_reset.set(prev_sr)
        if !ref_mk.contains(a) {
          m_keep.add(a)
          m_keep.delete(a)
        }
        if !ref_mr.contains(b) {
          m_reset.add(b)
          m_reset.delete(b)
        }
      })
    }

    if use_queue {
      // For QueueScheduler, flush after every batch or every 2 steps (before next op mutates selection further)
      q.flush()
      check_all()
    } else {
      check_all()
    }
  }
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
fn run_create_selections_fuzz(
  seed : UInt32,
  steps : Int32,
  use_queue : Bool,
) -> Unit raise {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rng = SelDiffRng::new(seed)
  let q = @core.QueueScheduler::new()
  let domain : Int32 = 5

  // 4 specs including a shared Single source (spec 0 has auto_reset=true, spec 3 shares s1 with auto_reset=false)
  let (source, s1, m1, m2, out) = root.with_scope(fn() {
    let l : @list.RxList[Int32] = @list.RxList::new(rt, [0, 1, 2, 1, 3])
    let single1 : @core.Atom[Int32?] = @core.Atom::new(rt, Some(1))
    let multi1 : @set.RxSet[Int32] = @set.RxSet::new(rt, [0, 3])
    let multi2 : @set.RxSet[Int32] = @set.RxSet::new(rt, [2])
    let specs : Array[(@selection.SelectionSource[Int32], Bool)] = [
      (@selection.SelectionSource::Single(single1), true),
      (@selection.SelectionSource::Multi(multi1), false),
      (@selection.SelectionSource::Multi(multi2), true),
      (@selection.SelectionSource::Single(single1), false),
    ]
    let res = if use_queue {
      @selection.create_selections(l, specs, scheduler=q)
    } else {
      @selection.create_selections(l, specs)
    }
    (l, single1, multi1, multi2, res)
  })

  let ref_s1 : Ref[Int32?] = Ref(Some(1))
  let ref_m1 : Map[Int32, Unit] = Map([(0, ()), (3, ())])
  let ref_m2 : Map[Int32, Unit] = Map([(2, ())])

  let check_all = fn() -> Unit raise {
    let src = source.peek_array()
    let got = out.peek_array()
    assert_eq(s1.peek(), ref_s1.val)
    assert_eq(m1.peek_size(), ref_m1.length())
    assert_eq(m2.peek_size(), ref_m2.length())
    for v = 0; v < domain; v = v + 1 {
      assert_eq(m1.peek_has(v), ref_m1.contains(v))
      assert_eq(m2.peek_has(v), ref_m2.contains(v))
    }
    assert_eq(got.length(), src.length())
    for i = 0; i < src.length(); i = i + 1 {
      let (item, flags) = got[i]
      assert_eq(item, src[i])
      assert_eq(flags.length(), 4)
      assert_eq(flags[0].peek(), ref_s1.val == Some(item))
      assert_eq(flags[1].peek(), ref_m1.contains(item))
      assert_eq(flags[2].peek(), ref_m2.contains(item))
      assert_eq(flags[3].peek(), ref_s1.val == Some(item))
    }
  }
  check_all()

  for step = 0; step < steps; step = step + 1 {
    let op = rng.next_int(9)
    let len = source.peek_length()
    if op == 0 || op == 1 {
      let start = if len == 0 { 0 } else { rng.next_int(len + 1) }
      let max_del = if len - start > 3 { 3 } else { len - start }
      let del_count = if max_del == 0 { 0 } else { rng.next_int(max_del + 1) }
      let ins_count = rng.next_int(4)
      let ins : Array[Int32] = []
      for i = 0; i < ins_count; i = i + 1 {
        ins.push(rng.next_int(domain))
      }
      let del = source.splice(start, del_count, inserted=ins)
      apply_ref_auto_reset_value(del, source.peek_array(), ref_s1, ref_m2)
    } else if op == 2 && len > 0 {
      let idx = rng.next_int(len)
      let old_v = source.peek_at(idx).unwrap()
      let new_v = rng.next_int(domain)
      source.set(idx, new_v)
      if old_v != new_v {
        apply_ref_auto_reset_value([old_v], source.peek_array(), ref_s1, ref_m2)
      }
    } else if op == 3 && len >= 2 {
      if step % 2 == 0 {
        source.swap(rng.next_int(len), rng.next_int(len))
      } else {
        source.reposition(rng.next_int(len), rng.next_int(len))
      }
    } else if op == 4 {
      let old_all = source.peek_array()
      source.clear()
      apply_ref_auto_reset_value(old_all, [], ref_s1, ref_m2)
    } else if op == 5 {
      let old_all = source.peek_array()
      let n = rng.next_int(6)
      let next_arr : Array[Int32] = []
      for i = 0; i < n; i = i + 1 {
        next_arr.push(rng.next_int(domain))
      }
      source.replace_data(next_arr)
      apply_ref_auto_reset_value(old_all, next_arr, ref_s1, ref_m2)
    } else if op == 6 {
      let nv : Int32? = if rng.next_int(4) == 0 {
        None
      } else {
        Some(rng.next_int(domain))
      }
      s1.set(nv)
      ref_s1.val = nv
    } else if op == 7 {
      let v1 = rng.next_int(domain)
      let v2 = rng.next_int(domain)
      if rng.next_int(2) == 0 {
        m1.add(v1)
        ref_m1.set(v1, ())
        m2.add(v2)
        ref_m2.set(v2, ())
      } else {
        m1.delete(v1)
        ref_m1.remove(v1)
        m2.delete(v2)
        ref_m2.remove(v2)
      }
    } else {
      // Concurrent batch across source + all 3 selection sources
      rt.batch(fn() {
        let nv : Int32? = Some(rng.next_int(domain))
        s1.set(nv)
        ref_s1.val = nv
        let v = rng.next_int(domain)
        m1.add(v)
        ref_m1.set(v, ())
        m2.add(v)
        ref_m2.set(v, ())
        if source.peek_length() > 0 {
          let del = source.splice(0, 1, inserted=[rng.next_int(domain)])
          apply_ref_auto_reset_value(del, source.peek_array(), ref_s1, ref_m2)
        } else {
          source.push(v)
        }
      })
    }
    if use_queue {
      q.flush()
    }
    check_all()
  }
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
fn apply_ref_index_auto_reset(
  new_len : Int32,
  ref_single : Ref[Int32?],
  ref_multi : Map[Int32, Unit],
) -> Unit {
  match ref_single.val {
    Some(idx) => if idx >= new_len { ref_single.val = None }
    None => ()
  }
  let to_remove : Array[Int32] = []
  for idx, _ in ref_multi {
    if idx >= new_len {
      to_remove.push(idx)
    }
  }
  for i = 0; i < to_remove.length(); i = i + 1 {
    ref_multi.remove(to_remove[i])
  }
}

///|
fn run_index_key_selection_fuzz(
  seed : UInt32,
  steps : Int32,
  use_queue : Bool,
) -> Unit raise {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let rng = SelDiffRng::new(seed)
  let q = @core.QueueScheduler::new()
  let next_id : Ref[Int32] = Ref(1)
  let shared_token = root.with_scope(fn() { @core.Atom::new(rt, 0) })
  let make_rec = fn() -> OpaqueRecord {
    let id = next_id.val
    next_id.val += 1
    { id, token: shared_token, }
  }
  // Index candidates span [-2 .. 9] to stress negative and out-of-bounds indices
  let next_cand_idx = fn() -> Int32 { rng.next_int(12) - 2 }

  let (
    source,
    s_keep,
    s_reset,
    m_keep,
    m_reset,
    out_s_keep,
    out_s_reset,
    out_m_keep,
    out_m_reset,
  ) = root.with_scope(fn() {
    let l : @list.RxList[OpaqueRecord] = @list.RxList::new(rt, [
      make_rec(),
      make_rec(),
      make_rec(),
      make_rec(),
    ])
    let sk : @core.Atom[Int32?] = @core.Atom::new(rt, Some(1))
    let sr : @core.Atom[Int32?] = @core.Atom::new(rt, Some(1))
    let mk : @set.RxSet[Int32] = @set.RxSet::new(rt, [0, 3, 7])
    let mr : @set.RxSet[Int32] = @set.RxSet::new(rt, [0, 3, 7])
    let osk = if use_queue {
      @selection.create_single_index_key_selection(
        l,
        sk,
        auto_reset=false,
        scheduler=q,
      )
    } else {
      @selection.create_single_index_key_selection(l, sk, auto_reset=false)
    }
    let osr = if use_queue {
      @selection.create_single_index_key_selection(
        l,
        sr,
        auto_reset=true,
        scheduler=q,
      )
    } else {
      @selection.create_single_index_key_selection(l, sr, auto_reset=true)
    }
    let omk = if use_queue {
      @selection.create_multi_index_key_selection(
        l,
        mk,
        auto_reset=false,
        scheduler=q,
      )
    } else {
      @selection.create_multi_index_key_selection(l, mk, auto_reset=false)
    }
    let omr = if use_queue {
      @selection.create_multi_index_key_selection(
        l,
        mr,
        auto_reset=true,
        scheduler=q,
      )
    } else {
      @selection.create_multi_index_key_selection(l, mr, auto_reset=true)
    }
    (l, sk, sr, mk, mr, osk, osr, omk, omr)
  })

  let ref_sk : Ref[Int32?] = Ref(Some(1))
  let ref_sr : Ref[Int32?] = Ref(Some(1))
  let ref_mk : Map[Int32, Unit] = Map([(0, ()), (3, ()), (7, ())])
  let ref_mr : Map[Int32, Unit] = Map([(0, ()), (3, ()), (7, ())])

  let check_all = fn() -> Unit raise {
    let src = source.peek_array()
    assert_eq(s_keep.peek(), ref_sk.val)
    assert_eq(s_reset.peek(), ref_sr.val)
    assert_eq(m_keep.peek_size(), ref_mk.length())
    assert_eq(m_reset.peek_size(), ref_mr.length())
    for idx = -2; idx < 10; idx = idx + 1 {
      assert_eq(m_keep.peek_has(idx), ref_mk.contains(idx))
      assert_eq(m_reset.peek_has(idx), ref_mr.contains(idx))
    }
    let g_sk = out_s_keep.peek_array()
    let g_sr = out_s_reset.peek_array()
    let g_mk = out_m_keep.peek_array()
    let g_mr = out_m_reset.peek_array()
    assert_eq(g_sk.length(), src.length())
    assert_eq(g_sr.length(), src.length())
    assert_eq(g_mk.length(), src.length())
    assert_eq(g_mr.length(), src.length())
    for i = 0; i < src.length(); i = i + 1 {
      assert_eq(g_sk[i].0.id, src[i].id)
      assert_eq(g_sk[i].0.token.peek(), 0)
      assert_eq(g_sk[i].1.peek(), ref_sk.val == Some(i))
      assert_eq(g_sr[i].0.id, src[i].id)
      assert_eq(g_sr[i].1.peek(), ref_sr.val == Some(i))
      assert_eq(g_mk[i].0.id, src[i].id)
      assert_eq(g_mk[i].1.peek(), ref_mk.contains(i))
      assert_eq(g_mr[i].0.id, src[i].id)
      assert_eq(g_mr[i].1.peek(), ref_mr.contains(i))
    }
  }
  check_all()

  for step = 0; step < steps; step = step + 1 {
    let op = rng.next_int(10)
    let old_len = source.peek_length()
    if op == 0 || op == 1 {
      let start = if old_len == 0 { 0 } else { rng.next_int(old_len + 1) }
      let max_del = if old_len - start > 3 { 3 } else { old_len - start }
      let del_count = if max_del == 0 { 0 } else { rng.next_int(max_del + 1) }
      let ins_count = rng.next_int(4)
      let ins : Array[OpaqueRecord] = []
      for i = 0; i < ins_count; i = i + 1 {
        ins.push(make_rec())
      }
      ignore(source.splice(start, del_count, inserted=ins))
      let new_len = source.peek_length()
      if new_len < old_len {
        apply_ref_index_auto_reset(new_len, ref_sr, ref_mr)
      }
    } else if op == 2 && old_len > 0 {
      source.set(rng.next_int(old_len), make_rec())
    } else if op == 3 && old_len >= 2 {
      let sub = rng.next_int(3)
      if sub == 0 {
        source.swap(rng.next_int(old_len), rng.next_int(old_len))
      } else if sub == 1 {
        source.reposition(rng.next_int(old_len), rng.next_int(old_len))
      } else {
        source.sort_self(fn(a, b) {
          if step % 2 == 0 {
            a.id.compare(b.id)
          } else {
            b.id.compare(a.id)
          }
        })
      }
    } else if op == 4 {
      source.clear()
      if old_len > 0 {
        apply_ref_index_auto_reset(0, ref_sr, ref_mr)
      }
    } else if op == 5 {
      let n = rng.next_int(7)
      let next_arr : Array[OpaqueRecord] = []
      for i = 0; i < n; i = i + 1 {
        next_arr.push(make_rec())
      }
      source.replace_data(next_arr)
      if old_len > 0 || n > 0 {
        apply_ref_index_auto_reset(n, ref_sr, ref_mr)
      }
    } else if op == 6 {
      let nv : Int32? = if rng.next_int(5) == 0 {
        None
      } else {
        Some(next_cand_idx())
      }
      s_keep.set(nv)
      s_reset.set(nv)
      ref_sk.val = nv
      ref_sr.val = nv
    } else if op == 7 {
      let idx = next_cand_idx()
      if rng.next_int(2) == 0 {
        m_keep.add(idx)
        m_reset.add(idx)
        ref_mk.set(idx, ())
        ref_mr.set(idx, ())
      } else {
        m_keep.delete(idx)
        m_reset.delete(idx)
        ref_mk.remove(idx)
        ref_mr.remove(idx)
      }
    } else if op == 8 {
      if rng.next_int(2) == 0 {
        m_keep.clear()
        m_reset.clear()
        ref_mk.clear()
        ref_mr.clear()
      } else {
        let next_vals : Array[Int32] = []
        ref_mk.clear()
        ref_mr.clear()
        let cnt = rng.next_int(4)
        for i = 0; i < cnt; i = i + 1 {
          let idx = next_cand_idx()
          next_vals.push(idx)
          ref_mk.set(idx, ())
          ref_mr.set(idx, ())
        }
        m_keep.replace(next_vals)
        m_reset.replace(next_vals)
      }
    } else {
      // Concurrent batch: change index selection + grow/shrink/clear source (B-01 + B-02 stress!)
      let nv : Int32? = Some(next_cand_idx())
      let mv = next_cand_idx()
      rt.batch(fn() {
        s_keep.set(nv)
        s_reset.set(nv)
        ref_sk.val = nv
        ref_sr.val = nv
        m_keep.add(mv)
        m_reset.add(mv)
        ref_mk.set(mv, ())
        ref_mr.set(mv, ())
        let cur_len = source.peek_length()
        if cur_len > 0 && rng.next_int(2) == 0 {
          ignore(source.splice(0, 1))
          let new_len = source.peek_length()
          if new_len < cur_len {
            apply_ref_index_auto_reset(new_len, ref_sr, ref_mr)
          }
        } else {
          source.unshift(make_rec())
        }
      })
    }

    if use_queue {
      q.flush()
    }
    check_all()
  }
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Spec alignment: coverage.spec.ts:400-439, 656-680 + rxMap.spec.ts:75-103
test "coverage/rxMap spec: index_key auto_reset & head index-0, selections child dispose, and RxMap.values -> create_selection" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  root.with_scope(() => {
    // 1. coverage.spec.ts:400-426: index_key_selection auto_reset on splice, clear, pop
    let source = @list.RxList::new(rt, ["a", "b", "c"])
    let sel_idx : @core.Atom[Int32?] = @core.Atom::new(rt, Some(2))
    let c1 = rt.create_scope()
    let atom_sel = c1.with_scope(fn() {
      @selection.create_single_index_key_selection(
        source,
        sel_idx,
        auto_reset=true,
      )
    })
    assert_eq(atom_sel.peek_array().map(fn(e) { e.1.peek() }), [
      false, false, true,
    ])
    ignore(source.splice(1, 2))
    assert_eq(sel_idx.peek(), None)
    assert_eq(atom_sel.peek_array().map(fn(e) { e.1.peek() }), [false])
    c1.dispose()

    let sel_idxs = @set.RxSet::new(rt, [0, 1])
    let c2 = rt.create_scope()
    let set_sel = c2.with_scope(fn() {
      @selection.create_multi_index_key_selection(
        source,
        sel_idxs,
        auto_reset=true,
      )
    })
    assert_eq(set_sel.peek_array().map(fn(e) { e.1.peek() }), [true])
    source.clear()
    assert_eq(set_sel.peek_array().length(), 0)
    assert_eq(sel_idxs.peek_size(), 0)
    c2.dispose()

    let reset_src = @list.RxList::new(rt, ["x", "y"])
    let reset_idx : @core.Atom[Int32?] = @core.Atom::new(rt, Some(1))
    let c3 = rt.create_scope()
    let reset_sel = c3.with_scope(fn() {
      @selection.create_single_index_key_selection(
        reset_src,
        reset_idx,
        auto_reset=true,
      )
    })
    ignore(reset_src.pop())
    assert_eq(reset_idx.peek(), None)
    assert_eq(reset_sel.peek_array().map(fn(e) { e.1.peek() }), [false])
    c3.dispose()

    // 2. coverage.spec.ts:428-439: disposing create_selections cleans auto_reset effects
    let src_m = @list.RxList::new(rt, ["a", "b"])
    let sel_a : @core.Atom[String?] = @core.Atom::new(rt, Some("a"))
    let sel_b = @set.RxSet::new(rt, ["b"])
    let c4 = rt.create_scope()
    let sels = c4.with_scope(fn() {
      @selection.create_selections(src_m, [
        (@selection.SelectionSource::Single(sel_a), true),
        (@selection.SelectionSource::Multi(sel_b), true),
      ])
    })
    assert_eq(sels.peek_array().map(fn(e) { (e.1[0].peek(), e.1[1].peek()) }), [
      (true, false),
      (false, true),
    ])
    c4.dispose()
    src_m.clear()
    // After selections disposal, auto_reset must no longer mutate sel_a or sel_b
    assert_eq(sel_a.peek(), Some("a"))
    assert_eq(sel_b.to_array(), ["b"])

    // 3. coverage.spec.ts:656-680: index 0 semantics through unshift and shift
    let head_src = @list.RxList::new(rt, ["a", "b"])
    let head_idx : @core.Atom[Int32?] = @core.Atom::new(rt, Some(0))
    let head_sel = @selection.create_single_index_key_selection(
      head_src,
      head_idx,
      auto_reset=true,
    )
    assert_eq(head_sel.peek_array().map(fn(e) { (e.0, e.1.peek()) }), [
      ("a", true),
      ("b", false),
    ])
    head_src.unshift("z")
    assert_eq(head_idx.peek(), Some(0))
    assert_eq(head_sel.peek_array().map(fn(e) { (e.0, e.1.peek()) }), [
      ("z", true),
      ("a", false),
      ("b", false),
    ])
    ignore(head_src.shift())
    assert_eq(head_idx.peek(), Some(0))
    assert_eq(head_sel.peek_array().map(fn(e) { (e.0, e.1.peek()) }), [
      ("a", true),
      ("b", false),
    ])

    // 4. rxMap.spec.ts:75-103: RxMap.values() derived RxList -> create_multi_selection -> map
    let edge_pairs : @list.RxList[(String, ScoreItem)] = @list.RxList::new(rt, [
      ("1", { id: 1, score: 10, }),
      ("2", { id: 2, score: 20, }),
    ])
    let edges_by_id = @relational.to_map(edge_pairs)
    let values_list = edges_by_id.values()
    let selected_edges = @set.RxSet::new(rt, [{ id: 1, score: 10, }])
    let val_with_sel = @selection.create_multi_selection(
      values_list, selected_edges,
    )
    let sel_flags = @list_ops.map(val_with_sel, fn(entry) { entry.1 })
    assert_eq(sel_flags.to_array().map(fn(a) { a.get() }), [true, false])

    selected_edges.add({ id: 2, score: 20, })
    assert_eq(sel_flags.to_array().map(fn(a) { a.get() }), [true, true])

    let new_edge : ScoreItem = { id: 3, score: 30, }
    edge_pairs.push(("3", new_edge))
    assert_eq(values_list.to_array(), [
      { id: 1, score: 10, },
      { id: 2, score: 20, },
      new_edge,
    ])
    assert_eq(sel_flags.to_array().map(fn(a) { a.get() }), [true, true, false])

    selected_edges.add(new_edge)
    assert_eq(sel_flags.to_array().map(fn(a) { a.get() }), [true, true, true])
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
// Cross-package full pipeline: filter -> create_selection -> to_map_with_eq + group_by + intersection(to_set)
test "cross-pkg: full pipeline filter -> create_selection -> to_map_with_eq + group_by + intersection(to_set)" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()
  root.with_scope(() => {
    let raw_items : @list.RxList[ScoreItem] = @list.RxList::new(rt, [
      { id: 1, score: 1, },
      { id: 2, score: 5, },
      { id: 3, score: 8, },
      { id: 4, score: 2, },
    ])
    let min_score = @core.Atom::new(rt, 2)
    let visible = @list_ops.filter(raw_items, fn(item) {
      item.score >= min_score.get()
    })
    let visible_ids = @list_ops.map(visible, fn(item) { item.id })
    let selected_ids = @set.RxSet::new(rt, [2])
    let sel_list = @selection.create_multi_selection(
      visible_ids,
      selected_ids,
      auto_reset=true,
    )
    let id_to_flag = @relational.to_map_with_eq(sel_list, eq=fn(a, b) {
      physical_equal(a, b)
    })
    let grouped_by_sel = @relational.group_by(sel_list, scheduler=q, fn(entry) {
      if entry.1.get() {
        "selected"
      } else {
        "unselected"
      }
    })
    let visible_selected = selected_ids.intersection(
      @relational.to_set(visible_ids),
    )

    assert_eq(visible_ids.peek_array(), [2, 3, 4])
    assert_true(id_to_flag.peek_get(2).unwrap().peek())
    assert_false(id_to_flag.peek_get(3).unwrap().peek())
    assert_eq(visible_selected.peek_size(), 1)
    assert_eq(
      grouped_by_sel
      .peek_get("selected")
      .unwrap()
      .peek_array()
      .map(fn(e) { e.0 }),
      [2],
    )
    assert_eq(
      grouped_by_sel
      .peek_get("unselected")
      .unwrap()
      .peek_array()
      .map(fn(e) { e.0 }),
      [3, 4],
    )

    // Select id=3 and id=4 -> "unselected" bucket becomes empty and is disposed after flush
    rt.batch(fn() {
      selected_ids.add(3)
      selected_ids.add(4)
    })
    q.flush()
    assert_eq(visible_selected.peek_size(), 3)
    assert_false(grouped_by_sel.peek_has("unselected"))
    assert_eq(
      grouped_by_sel
      .peek_get("selected")
      .unwrap()
      .peek_array()
      .map(fn(e) { e.0 }),
      [2, 3, 4],
    )

    // Raise threshold to 6 -> id=2 and id=4 leave `visible`, auto_reset drops them from selected_ids
    min_score.set(6)
    q.flush()
    assert_eq(visible_ids.peek_array(), [3])
    assert_eq(selected_ids.to_array(), [3])
    assert_eq(visible_selected.peek_size(), 1)
    assert_false(id_to_flag.peek_has(2))
    assert_true(id_to_flag.peek_get(3).unwrap().peek())

    // Reorder raw_items & push new high-score item
    raw_items.push({ id: 5, score: 9, })
    raw_items.swap(0, 4)
    q.flush()
    assert_eq(visible_ids.peek_array(), [5, 3])
    assert_eq(
      grouped_by_sel
      .peek_get("selected")
      .unwrap()
      .peek_array()
      .map(fn(e) { e.0 }),
      [3],
    )
    assert_eq(
      grouped_by_sel
      .peek_get("unselected")
      .unwrap()
      .peek_array()
      .map(fn(e) { e.0 }),
      [5],
    )
  })
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "diff fuzz: create_selection (Single & Multi, auto_reset false/true) 150-step Sync + 120-step Queue differential model" {
  run_create_selection_fuzz(0xA1B2C3D4U, 150, false)
  run_create_selection_fuzz(0xE5F60718U, 120, true)
}

///|
test "diff fuzz: create_selections (mixed Single/Multi, shared sources, auto_reset) 150-step Sync + 120-step Queue differential model" {
  run_create_selections_fuzz(0x31415926U, 150, false)
  run_create_selections_fuzz(0x27182818U, 120, true)
}

///|
test "diff fuzz: create_index_key_selection (non-Eq, negative/OOB indices, auto_reset) 150-step Sync + 120-step Queue differential model" {
  run_index_key_selection_fuzz(0xFEEDFACEU, 150, false)
  run_index_key_selection_fuzz(0x0BADF00DU, 120, true)
}

///|
// Multi-op deferred QueueScheduler coalescing across create_selection, create_selections, and create_index_key_selection
test "diff fuzz: multi-op deferred QueueScheduler coalescing (120 ops in 3-op waves) across all selection APIs" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()
  let rng = SelDiffRng::new(0x7777AAAAU)
  let domain : Int32 = 5
  let (source, s_val, m_val, s_idx, m_idx, out_val, out_sels, out_idx, out_si) = root.with_scope(fn() {
      let l : @list.RxList[Int32] = @list.RxList::new(rt, [0, 1, 2, 1, 3])
      let sv : @core.Atom[Int32?] = @core.Atom::new(rt, Some(1))
      let mv : @set.RxSet[Int32] = @set.RxSet::new(rt, [0, 2])
      let si : @core.Atom[Int32?] = @core.Atom::new(rt, Some(2))
      let mi : @set.RxSet[Int32] = @set.RxSet::new(rt, [0, 3, 6])
      let ov = @selection.create_single_selection(
        l,
        sv,
        auto_reset=true,
        scheduler=q,
      )
      let os = @selection.create_selections(
        l,
        [
          (@selection.SelectionSource::Single(sv), false),
          (@selection.SelectionSource::Multi(mv), true),
        ],
        scheduler=q,
      )
      let oi = @selection.create_multi_index_key_selection(
        l,
        mi,
        auto_reset=true,
        scheduler=q,
      )
      let osi = @selection.create_single_index_key_selection(
        l,
        si,
        auto_reset=true,
        scheduler=q,
      )
      (l, sv, mv, si, mi, ov, os, oi, osi)
    },
  )
  for step = 0; step < 120; step = step + 1 {
    let op = rng.next_int(9)
    let len = source.peek_length()
    if op == 0 {
      let start = if len == 0 { 0 } else { rng.next_int(len + 1) }
      let max_del = if len - start > 2 { 2 } else { len - start }
      let del_count = if max_del == 0 { 0 } else { rng.next_int(max_del + 1) }
      let ins_count = rng.next_int(3)
      let ins : Array[Int32] = []
      for i = 0; i < ins_count; i = i + 1 {
        ins.push(rng.next_int(domain))
      }
      ignore(source.splice(start, del_count, inserted=ins))
    } else if op == 1 && len > 0 {
      source.set(rng.next_int(len), rng.next_int(domain))
    } else if op == 2 && len >= 2 {
      source.swap(rng.next_int(len), rng.next_int(len))
    } else if op == 3 {
      source.clear()
    } else if op == 4 {
      let n = rng.next_int(6)
      let arr : Array[Int32] = []
      for i = 0; i < n; i = i + 1 {
        arr.push(rng.next_int(domain))
      }
      source.replace_data(arr)
    } else if op == 5 {
      s_val.set(
        if rng.next_int(4) == 0 {
          None
        } else {
          Some(rng.next_int(domain))
        },
      )
    } else if op == 6 {
      let v = rng.next_int(domain)
      if rng.next_int(2) == 0 {
        m_val.add(v)
      } else {
        m_val.delete(v)
      }
    } else if op == 7 {
      s_idx.set(
        if rng.next_int(4) == 0 {
          None
        } else {
          Some(rng.next_int(10) - 2)
        },
      )
    } else {
      let idx = rng.next_int(10) - 2
      if rng.next_int(2) == 0 {
        m_idx.add(idx)
      } else {
        m_idx.delete(idx)
      }
    }
    if step % 3 == 2 || step == 119 {
      q.flush()
      let src = source.peek_array()
      let gv = out_val.peek_array()
      let gs = out_sels.peek_array()
      let gi = out_idx.peek_array()
      let gsi = out_si.peek_array()
      assert_eq(gv.length(), src.length())
      assert_eq(gs.length(), src.length())
      assert_eq(gi.length(), src.length())
      assert_eq(gsi.length(), src.length())
      for i = 0; i < src.length(); i = i + 1 {
        assert_eq(gv[i].0, src[i])
        assert_eq(gv[i].1.peek(), s_val.peek() == Some(src[i]))
        assert_eq(gs[i].0, src[i])
        assert_eq(gs[i].1[0].peek(), s_val.peek() == Some(src[i]))
        assert_eq(gs[i].1[1].peek(), m_val.peek_has(src[i]))
        assert_eq(gi[i].0, src[i])
        assert_eq(gi[i].1.peek(), m_idx.peek_has(i))
        assert_eq(gsi[i].0, src[i])
        assert_eq(gsi[i].1.peek(), s_idx.peek() == Some(i))
      }
    }
  }
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
