///|
test "core_01_batch_1000_atoms_manual_effect" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let atoms : Array[@core.Atom[Int32]] = []
  let sink = Ref(0)
  scope.with_scope(fn() {
    for k = 0; k < 1000; k = k + 1 {
      let a = @core.Atom::new(rt, k)
      atoms.push(a)
      let eff = rt.create_manual_effect(fn() { sink.val += a.peek() })
      rt.manual_track(eff, a.id().unwrap())
    }
  })
  let mut step = 0
  b.bench(fn() {
    step += 1
    rt.batch(fn() {
      for k = 0; k < 1000; k = k + 1 {
        atoms[k].set(k + step)
      }
    })
    b.keep(sink.val)
  })
  scope.dispose()
}

///|
test "core_02_batch_1000_atoms_reverse_order" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let atoms : Array[@core.Atom[Int32]] = []
  let sink = Ref(0)
  scope.with_scope(fn() {
    for k = 0; k < 1000; k = k + 1 {
      let a = @core.Atom::new(rt, k)
      atoms.push(a)
      let eff = rt.create_manual_effect(fn() { sink.val += a.peek() })
      rt.manual_track(eff, a.id().unwrap())
    }
  })
  let mut step = 0
  b.bench(fn() {
    step += 1
    rt.batch(fn() {
      let mut k = 999
      while k >= 0 {
        atoms[k].set(k + step)
        k -= 1
      }
    })
    b.keep(sink.val)
  })
  scope.dispose()
}

///|
test "core_03_single_atom_effect_in_scope" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let sink = Ref(0)
  scope.with_scope(fn() {
    let a = @core.Atom::new(rt, 0)
    let eff = rt.create_manual_effect(fn() { sink.val = a.get() })
    rt.manual_track(eff, a.id().unwrap())
    let mut i = 0
    b.bench(fn() {
      i += 1
      a.set(i)
      b.keep(sink.val)
    })
  })
  scope.dispose()
}

///|
test "core_04_single_atom_effect_top_level" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let sink = Ref(0)
  let a = scope.with_scope(fn() {
    let atom = @core.Atom::new(rt, 0)
    let eff = rt.create_manual_effect(fn() { sink.val = atom.get() })
    rt.manual_track(eff, atom.id().unwrap())
    atom
  })
  let mut i = 0
  b.bench(fn() {
    i += 1
    a.set(i)
    b.keep(sink.val)
  })
  scope.dispose()
}

///|
test "core_05_selection_toggle_200_waves" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let flags : Array[@core.Atom[Bool]] = []
  let sink = Ref(0)
  let sel = scope.with_scope(fn() {
    let s = @core.Atom::new(rt, 0)
    for k = 0; k < 200; k = k + 1 {
      let f = @core.Atom::new(rt, k == 0)
      flags.push(f)
      let eff = rt.create_manual_effect(fn() { if f.get() { sink.val += 1 } })
      rt.manual_track(eff, f.id().unwrap())
    }
    let prev = Ref(0)
    let sel_eff = rt.create_manual_effect(fn() {
      let next = s.peek()
      let old = prev.val
      if old != next {
        prev.val = next
        flags[old].set(false)
        flags[next].set(true)
      }
    })
    rt.manual_track(sel_eff, s.id().unwrap())
    s
  })
  let mut i = 0
  b.bench(fn() {
    i = (i + 1) % 200
    sel.set(i)
    b.keep(sink.val)
  })
  scope.dispose()
}

///|
test "core_06_atom_new_1000_dispose" (b : @bench.T) {
  let rt = @core.Runtime::new()
  b.bench(fn() {
    let scope = rt.create_scope()
    let mut acc = 0
    scope.with_scope(fn() {
      for k = 0; k < 1000; k = k + 1 {
        let a = @core.Atom::new(rt, k)
        acc += a.peek()
      }
    })
    scope.dispose()
    b.keep(acc)
  })
}

///|
test "core_07_multi_effect_fanout_100" (b : @bench.T) {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()
  let sink = Ref(0)
  let a = scope.with_scope(fn() {
    let atom = @core.Atom::new(rt, 0)
    for _k = 0; _k < 100; _k = _k + 1 {
      let eff = rt.create_manual_effect(fn() { sink.val += atom.peek() })
      rt.manual_track(eff, atom.id().unwrap())
    }
    atom
  })
  let mut i = 0
  b.bench(fn() {
    i += 1
    a.set(i)
    b.keep(sink.val)
  })
  scope.dispose()
}
