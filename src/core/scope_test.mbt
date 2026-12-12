///|
test "try_create_child_scope rejects missing, foreign, dead and recycled owners without allocation" {
  let rt = @core.Runtime::new()
  let empty = rt.diagnostics()
  assert_true(rt.try_create_child_scope() is None)
  assert_eq(rt.diagnostics(), empty)

  let ambient = rt.create_scope()
  let other = @core.Runtime::new()
  let foreign = other.create_scope()
  assert_eq(foreign.id(), ambient.id())
  let other_before = other.diagnostics()
  let dead = rt.create_scope()
  dead.dispose()
  ambient.with_scope(() => {
    let before = rt.diagnostics()
    assert_true(rt.try_create_child_scope(owner=foreign) is None)
    assert_true(rt.try_create_child_scope(owner=dead) is None)
    assert_eq(rt.diagnostics(), before)
    assert_eq(other.diagnostics(), other_before)
    let replacement = rt.create_detached_scope()
    assert_eq(replacement.id().index(), dead.id().index())
    assert_true(replacement.id().gen() != dead.id().gen())
    let reused = rt.diagnostics()
    assert_true(rt.try_create_child_scope(owner=dead) is None)
    dead.with_scope(() => assert_true(rt.try_create_child_scope() is None))
    assert_eq(rt.diagnostics(), reused)
    assert_true(rt.is_scope_empty(replacement.id()))
    assert_true(rt.is_scope_empty(ambient.id()))
    replacement.dispose()
  })
  ambient.dispose()
  foreign.dispose()
  assert_true(rt.diagnostics().is_clean())
  assert_true(other.diagnostics().is_clean())
}

///|
test "try_create_child_scope honors the explicit owner and cleans up once on early or cascading disposal" {
  let rt = @core.Runtime::new()
  let owner = rt.create_scope()
  let ambient = rt.create_scope()
  let events : Array[String] = []
  let early = ambient.with_scope(() => {
    rt.try_create_child_scope(owner~).unwrap()
  })
  early.on_cleanup(() => events.push("early"))
  let atom = early.with_scope(() => @core.Atom::new(rt, 1))
  assert_true(rt.is_scope_empty(ambient.id()))
  assert_false(rt.is_scope_empty(owner.id()))
  ambient.dispose()
  assert_true(early.is_alive())
  early.dispose()
  early.dispose()
  assert_false(atom.is_alive())
  assert_true(rt.is_scope_empty(owner.id()))
  assert_eq(rt.diagnostics().active_scopes, 1)
  assert_eq(events, ["early"])

  let child = rt.try_create_child_scope(owner~).unwrap()
  let nested = child.with_scope(() => rt.try_create_child_scope().unwrap())
  nested.on_cleanup(() => events.push("nested"))
  child.on_cleanup(() => events.push("child"))
  owner.on_cleanup(() => events.push("owner"))
  owner.dispose()
  child.dispose()
  assert_false(nested.is_alive())
  assert_eq(events, ["early", "nested", "child", "owner"])
  assert_eq(rt.diagnostics().created_scopes, 5)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "try_create_child_scope ignores nested pauses and respects without_owner" {
  let rt = @core.Runtime::new()
  let owner = rt.create_scope()
  let (attached, detached) = owner.with_scope(() => {
    rt.pause_collect_child()
    rt.pause_collect_child()
    let child = rt.try_create_child_scope(owner~).unwrap()
    assert_false(rt.is_scope_empty(owner.id()))
    let nested = rt.without_owner(() => {
      let before = rt.diagnostics()
      assert_true(rt.try_create_child_scope() is None)
      assert_eq(rt.diagnostics(), before)
      rt.try_create_child_scope(owner=child).unwrap()
    })
    child.dispose()
    assert_false(nested.is_alive())
    rt.resume_collect_child()
    let attached = rt.try_create_child_scope().unwrap()
    let detached = rt.create_scope()
    rt.resume_collect_child()
    (attached, detached)
  })
  owner.dispose()
  assert_false(attached.is_alive())
  assert_true(detached.is_alive())
  assert_eq(rt.diagnostics().active_scopes, 1)
  detached.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "try_create_child_scope materializes a lazy parent only when using the current scope" {
  let rt = @core.Runtime::new()
  let owner = rt.create_scope()
  rt.enter_lazy_scope()
  let child = rt.try_create_child_scope(owner~).unwrap()
  child.dispose()
  let before = rt.diagnostics()
  assert_true(rt.try_create_child_scope(owner=child) is None)
  assert_eq(rt.diagnostics(), before)
  assert_true(rt.exit_lazy_scope() is None)
  owner.dispose()

  rt.enter_lazy_scope()
  rt.pause_collect_child()
  let attached = rt.try_create_child_scope().unwrap()
  rt.resume_collect_child()
  let parent = rt.exit_lazy_scope().unwrap()
  assert_eq(rt.diagnostics().created_scopes, before.created_scopes + 2)
  assert_eq(rt.diagnostics().active_scopes, 2)
  parent.dispose()
  assert_false(attached.is_alive())
  assert_true(rt.diagnostics().is_clean())
}

///|
test "try_create_child_scope follows lazy effect reruns and rejects a disposed effect" {
  let rt = @core.Runtime::new()
  let tick = @core.Atom::new(rt, 0)
  let mut effect : @core.EffectHandle? = None
  let mut result : @core.OwnerScope? = None
  effect = Some(
    rt.attach_probed_autorun_plain([tick.id().unwrap()], () => {
      if tick.get() == 2 {
        effect.unwrap().dispose()
      }
      result = rt.try_create_child_scope()
    }),
  )
  tick.set(1)
  let child = result.unwrap()
  assert_true(child.is_alive())
  assert_eq(rt.diagnostics().created_scopes, 2)
  tick.set(2)
  assert_false(child.is_alive())
  assert_true(result is None)
  assert_eq(rt.diagnostics().created_scopes, 2)
  tick.dispose()
  assert_true(rt.diagnostics().is_clean())
}
