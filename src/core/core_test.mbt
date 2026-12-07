///|
struct VersionedItem {
  id : Int32
  label : String
}

///|
test "empty runtime diagnostics start at zero" {
  let rt = @core.Runtime::new()
  let d = rt.diagnostics()
  assert_true(d.is_clean())
  assert_eq(d.total_active_nodes(), 0)
  assert_eq(d.total_active_signals(), 0)
  assert_eq(d.total_created_signals(), 0)
  assert_eq(d.active_scopes, 0)
  assert_eq(d.active_atoms, 0)
  assert_eq(d.active_computeds, 0)
  assert_eq(d.active_custom_signals, 0)
  assert_eq(d.active_effects, 0)
  assert_eq(d.active_edges, 0)
  assert_eq(d.created_scopes, 0)
  assert_eq(d.created_atoms, 0)
  assert_eq(d.created_computeds, 0)
  assert_eq(d.created_custom_signals, 0)
  assert_eq(d.created_effects, 0)
  assert_eq(d.created_edges, 0)
  assert_false(rt.in_batch())
  assert_false(rt.is_tracking())
  assert_eq(rt.current_scope(), None)
}

///|
test "owner scope hierarchy, LIFO cleanup order, and idempotent dispose" {
  let rt = @core.Runtime::new()
  let events : Array[String] = []
  let root = rt.create_scope()

  let mut child1 : @core.OwnerScope? = None
  let mut child2 : @core.OwnerScope? = None
  let mut grandchild : @core.OwnerScope? = None
  let mut scoped_atom : @core.Atom[Int32]? = None
  let mut scoped_custom : @core.SignalId? = None

  root.with_scope(() => {
    assert_eq(rt.current_scope(), Some(root.id()))
    rt.on_cleanup(fn() { events.push("root-1") })
    root.on_cleanup(fn() { events.push("root-2") })

    let c1 = rt.create_scope()
    child1 = Some(c1)
    rt.with_scope(c1, () => {
      rt.on_cleanup(fn() { events.push("c1-1") })
      rt.on_cleanup(fn() { events.push("c1-2") })
      let gc = rt.create_scope()
      grandchild = Some(gc)
      gc.on_cleanup(fn() { events.push("gc-1") })
      scoped_atom = Some(@core.Atom::new(rt, 42))
    })

    let c2 = rt.create_scope()
    child2 = Some(c2)
    c2.with_scope(() => {
      c2.on_cleanup(fn() { events.push("c2-1") })
      scoped_custom = Some(rt.create_custom_signal())
    })
  })

  assert_eq(rt.current_scope(), None)
  let before = rt.diagnostics()
  assert_eq(before.active_scopes, 4)
  assert_eq(before.active_atoms, 1)
  assert_eq(before.active_custom_signals, 1)
  assert_eq(before.total_active_signals(), 2)
  assert_eq(before.total_active_nodes(), 6)
  assert_false(before.is_clean())

  // Dispose root: children disposed in reverse order (c2, then c1 -> gc),
  // each scope's cleanups run in LIFO order.
  root.dispose()
  assert_eq(events, ["c2-1", "gc-1", "c1-2", "c1-1", "root-2", "root-1"])

  // Idempotent second dispose does not re-run cleanups or underflow counters
  root.dispose()
  child1.unwrap().dispose()
  child2.unwrap().dispose()
  grandchild.unwrap().dispose()
  assert_eq(events, ["c2-1", "gc-1", "c1-2", "c1-1", "root-2", "root-1"])

  assert_false(root.is_alive())
  assert_false(child1.unwrap().is_alive())
  assert_false(child2.unwrap().is_alive())
  assert_false(grandchild.unwrap().is_alive())
  assert_false(scoped_atom.unwrap().is_alive())
  assert_false(rt.is_signal_alive(scoped_custom.unwrap()))

  let after = rt.diagnostics()
  assert_true(after.is_clean())
  assert_eq(after.created_scopes, 4)
  assert_eq(after.created_atoms, 1)
  assert_eq(after.created_custom_signals, 1)
  assert_eq(after.total_created_signals(), 2)
}

///|
test "pause_collect_child, resume_collect_child, create_detached_scope, and without_owner" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut detached_via_fn : @core.OwnerScope? = None
  let mut detached_via_pause : @core.OwnerScope? = None
  let mut inner_owned_by_paused_child : @core.Atom[Int32]? = None
  let mut detached_via_without : @core.Atom[String]? = None
  let mut resumed_owned : @core.Atom[Int32]? = None

  rt.with_scope(root, () => {
    // Detached scope ignores active owner
    detached_via_fn = Some(rt.create_detached_scope())

    // pause_collect_child detaches direct creations from root, while nested
    // with_scope still collects children for the inner scope!
    rt.pause_collect_child()
    rt.pause_collect_child()
    let uncontrolled = rt.create_scope()
    detached_via_pause = Some(uncontrolled)
    rt.with_scope(uncontrolled, () => {
      inner_owned_by_paused_child = Some(@core.Atom::new(rt, 100))
    })
    rt.resume_collect_child()
    // Still paused at depth 1
    let still_unowned = @core.Atom::new(rt, 200)
    still_unowned.dispose()
    rt.resume_collect_child()
    // Extra resume is a safe no-op
    rt.resume_collect_child()

    // without_owner detaches creations inside callback
    rt.without_owner(() => {
      assert_eq(rt.current_scope(), None)
      detached_via_without = Some(@core.Atom::new(rt, "free"))
    })

    // Back under root
    assert_eq(rt.current_scope(), Some(root.id()))
    resumed_owned = Some(@core.Atom::new(rt, 300))
  })

  // Disposing root only disposes root and resumed_owned
  root.dispose()
  assert_false(root.is_alive())
  assert_false(resumed_owned.unwrap().is_alive())

  // Detached resources survive root disposal
  assert_true(detached_via_fn.unwrap().is_alive())
  assert_true(detached_via_pause.unwrap().is_alive())
  assert_true(inner_owned_by_paused_child.unwrap().is_alive())
  assert_true(detached_via_without.unwrap().is_alive())

  // Disposing uncontrolled scope also disposes its own child atom
  detached_via_pause.unwrap().dispose()
  assert_false(inner_owned_by_paused_child.unwrap().is_alive())

  // Disposing remaining detached resources yields clean diagnostics
  detached_via_fn.unwrap().dispose()
  detached_via_without.unwrap().dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "atom basic operations, custom eq, fixed, lazy, and disposed no-op safety" {
  let rt = @core.Runtime::new()

  // Mutable Eq atom
  let n = @core.Atom::new(rt, 1)
  assert_true(n.id() is Some(_))
  assert_true(n.is_alive())
  assert_eq(n.get(), 1)
  assert_eq(n.peek(), 1)
  assert_eq(n.raw(), 1)
  n.set(2)
  assert_eq(n.get(), 2)
  assert_eq(n.raw(), 2)
  n.update(fn(v) { v * 10 })
  assert_eq(n.get(), 20)

  // Custom equality predicate (compares only id, ignores label)
  let eq_calls = Ref(0)
  let item = @core.Atom::new_with_eq(rt, { id: 1, label: "a", }, fn(x, y) {
    eq_calls.val += 1
    x.id == y.id
  })
  // Same id -> short-circuits, keeps old label "a"
  item.set({ id: 1, label: "b", })
  assert_eq(eq_calls.val, 1)
  assert_eq(item.peek().label, "a")
  // Different id -> updates to "c"
  item.set({ id: 2, label: "c", })
  assert_eq(eq_calls.val, 2)
  assert_eq(item.peek().id, 2)
  assert_eq(item.peek().label, "c")

  // Disposed mutable atom rejects writes safely
  n.dispose()
  n.dispose()
  assert_false(n.is_alive())
  n.set(999)
  n.update(fn(v) { v + 1 })
  assert_eq(n.peek(), 20)
  assert_eq(n.get(), 20)

  item.dispose()
  assert_true(rt.diagnostics().is_clean())

  // Atom::fixed allocates no Arena slot and ignores writes/dispose
  let f = @core.Atom::fixed("constant")
  assert_eq(f.id(), None)
  assert_true(f.is_alive())
  assert_eq(f.get(), "constant")
  assert_eq(f.peek(), "constant")
  assert_eq(f.raw(), "constant")
  f.set("changed")
  f.update(fn(s) { s + "!" })
  f.dispose()
  assert_eq(f.get(), "constant")
  assert_true(rt.diagnostics().is_clean())

  // Atom::from_lazy allocates no Arena slot and evaluates getter on demand
  let counter = Ref(0)
  let lz = @core.Atom::from_lazy(fn() {
    counter.val += 1
    counter.val * 10
  })
  assert_eq(lz.id(), None)
  assert_true(lz.is_alive())
  assert_eq(counter.val, 0)
  assert_eq(lz.get(), 10)
  assert_eq(lz.peek(), 20)
  assert_eq(lz.raw(), 30)
  lz.set(999)
  lz.update(fn(v) { v + 1 })
  lz.dispose()
  assert_eq(lz.get(), 40)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "custom signal hooks lifecycle and diagnostics accounting" {
  let rt = @core.Runtime::new()
  let scope = rt.create_scope()

  let sig1 = scope.with_scope(fn() { rt.create_custom_signal() })
  let sig2 = rt.create_custom_signal()

  assert_true(rt.is_signal_alive(sig1))
  assert_true(rt.is_signal_alive(sig2))
  assert_eq(rt.diagnostics().active_custom_signals, 2)
  assert_eq(rt.diagnostics().active_atoms, 0)
  assert_eq(rt.diagnostics().created_custom_signals, 2)

  // Calling track_signal / notify_signal outside tracking is safe no-op
  rt.track_signal(sig1)
  rt.notify_signal(sig1)
  assert_eq(rt.diagnostics().active_edges, 0)

  // Disposing scope disposes sig1 only
  scope.dispose()
  assert_false(rt.is_signal_alive(sig1))
  assert_true(rt.is_signal_alive(sig2))
  assert_eq(rt.diagnostics().active_custom_signals, 1)

  // Stale handle notify / dispose are safe no-ops
  rt.notify_signal(sig1)
  rt.dispose_signal(sig1)
  assert_eq(rt.diagnostics().active_custom_signals, 1)

  // Disposing sig2 returns runtime to completely clean state
  rt.dispose_signal(sig2)
  rt.dispose_signal(sig2)
  assert_false(rt.is_signal_alive(sig2))
  assert_true(rt.diagnostics().is_clean())
}

///|
test "atom update mid-callback mutation/disposal and large reverse-order batch ordering" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()

  root.with_scope(() => {
    // 1. Atom::update where callback mutates the same atom -> final eq compares against updated value
    let a = @core.Atom::new(rt, 1)
    let seen : Array[(Int32, Int32)] = []
    ignore(@core.on_change(rt, a, fn(old, next) { seen.push((old, next)) }))
    a.update(fn(v) {
      a.set(v + 5) // sets to 6 and notifies (1 -> 6)
      6 // equal to current value 6 -> must short-circuit second notification!
    })
    assert_eq(a.peek(), 6)
    assert_eq(seen, [(1, 6)])

    // 2. Atom::update where callback disposes the atom -> must not write or notify
    let b = @core.Atom::new(rt, 10)
    let b_seen = Ref(0)
    ignore(@core.on_change(rt, b, fn(_, _) { b_seen.val += 1 }))
    b.update(fn(v) {
      b.dispose()
      v + 1
    })
    assert_eq(b.peek(), 10)
    assert_eq(b_seen.val, 0)

    // 3. Large reverse-order batch with 64 autorun effects preserves creation order
    let atoms : Array[@core.Atom[Int32]] = []
    let order : Array[Int32] = []
    for k = 0; k < 64; k = k + 1 {
      let atom = @core.Atom::new(rt, 0)
      atoms.push(atom)
      let idx = k
      ignore(@core.autorun(rt, fn() { if atom.get() > 0 { order.push(idx) } }))
    }
    @core.batch(rt, fn() {
      let mut k = 63
      while k >= 0 {
        atoms[k].set(1)
        k -= 1
      }
    })
    assert_eq(order.length(), 64)
    for k = 0; k < 64; k = k + 1 {
      assert_eq(order[k], k)
    }
  })

  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "panic with_scope rejects scope from another runtime" {
  let rt1 = @core.Runtime::new()
  let rt2 = @core.Runtime::new()
  let scope2 = rt2.create_scope()
  rt1.with_scope(scope2, fn() { () })
}
