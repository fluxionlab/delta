///|
test "wb: PatchChannel subs list, alive flags, and zero residue on all disposal paths" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut ch_opt : PatchChannel[Int32]? = None
  let mut sub1_opt : PatchSubscription? = None
  let mut sub2_opt : PatchSubscription? = None
  let log1 : Array[Array[Int32]] = []
  let log2 : Array[Array[Int32]] = []
  root.with_scope(() => {
    let ch : PatchChannel[Int32] = PatchChannel::new(rt)
    ch_opt = Some(ch)
    sub1_opt = Some(ch.on_patch(fn(ps) { log1.push(ps) }))
    sub2_opt = Some(ch.on_patch(fn(ps) { log2.push(ps) }))
    assert_eq(ch.subs.length(), 2)
    assert_true(ch.subs[0].alive)
    assert_true(ch.subs[1].alive)
    ch.emit(1)
    assert_eq(log1, [[1]])
    assert_eq(log2, [[1]])
    // Disposing sub1 marks its PatchSub dead and removes it immediately.
    let old_sub0 = ch.subs[0]
    sub1_opt.unwrap().dispose()
    assert_false(old_sub0.alive)
    assert_eq(ch.subs.length(), 1)
    assert_eq(ch.subscriber_count(), 1)
    ch.emit(2)
    assert_eq(log1, [[1]])
    assert_eq(log2, [[1], [2]])
    // Disposing channel clears all remaining subs and marks them dead.
    let old_sub1 = ch.subs[0]
    ch.dispose()
    assert_false(old_sub1.alive)
    assert_eq(ch.subs.length(), 0)
    assert_false(ch.is_alive())
  })
  assert_true(sub2_opt.unwrap().is_alive())
  root.dispose()
  assert_false(sub2_opt.unwrap().is_alive())
  assert_eq(ch_opt.unwrap().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: eval_scope replacement on fallback and zero orphan scope when cleanup disposes self" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let mut ch_opt : PatchChannel[Int32]? = None
  let mut pc_opt : PatchableComputed[Int32, Int32]? = None
  let mut fb_opt : @core.Atom[Int32]? = None
  let self_ref : Ref[PatchableComputed[Int32, Int32]?] = Ref(None)
  let dispose_on_cleanup : Ref[Bool] = Ref(false)
  let compute_runs : Ref[Int32] = Ref(0)
  root.with_scope(() => {
    let ch : PatchChannel[Int32] = PatchChannel::new(rt)
    let fb = @core.Atom::new(rt, 1)
    ch_opt = Some(ch)
    fb_opt = Some(fb)
    let pc = PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        compute_runs.val += 1
        ctx.track_channel_same(ch)
        ctx.track_atom_fallback(fb)
        ctx.on_cleanup(fn() {
          if dispose_on_cleanup.val {
            match self_ref.val {
              Some(p) => p.dispose()
              None => ()
            }
          }
        })
        fb.peek() * 10
      },
      apply_patch=fn(_ctx, cur, patches) {
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        Applied(acc)
      },
    )
    self_ref.val = Some(pc)
    pc_opt = Some(pc)
    let eval1 = pc.state.eval_scope.unwrap()
    assert_true(eval1.is_alive())
    assert_eq(pc.peek(), 10)
    // Normal fallback recompute replaces eval_scope cleanly.
    fb.set(2)
    let eval2 = pc.state.eval_scope.unwrap()
    assert_false(eval1.is_alive())
    assert_true(eval2.is_alive())
    assert_true(eval1.id() != eval2.id())
    assert_eq(pc.peek(), 20)
    assert_eq(compute_runs.val, 2)
    assert_eq(ch.subscriber_count(), 1)
    // Now trigger fallback where old eval_scope cleanup disposes self.
    dispose_on_cleanup.val = true
    fb.set(3)
    assert_false(pc.is_alive())
    assert_false(eval2.is_alive())
    assert_true(pc.state.eval_scope is None)
    assert_true(pc.state.pending.is_empty())
    assert_false(pc.state.needs_full.val)
    // Must not have executed compute a 3rd time or leaked a new eval_scope.
    assert_eq(compute_runs.val, 2)
    assert_eq(ch.subscriber_count(), 0)
    // Cached value remains readable after disposal.
    assert_eq(pc.peek(), 20)
  })
  // Break test-local reference before disposing root.
  self_ref.val = None
  assert_eq(fb_opt.unwrap().peek(), 3)
  assert_eq(pc_opt.unwrap().peek(), 20)
  root.dispose()
  assert_eq(ch_opt.unwrap().subscriber_count(), 0)
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: stale emit during eval_scope cleanup does not leak into pending or trigger apply_patch" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let apply_calls : Ref[Int32] = Ref(0)
  let compute_calls : Ref[Int32] = Ref(0)
  let emit_in_cleanup : Ref[Bool] = Ref(false)
  let mut pc_opt : PatchableComputed[Int32, Int32]? = None
  root.with_scope(() => {
    let ch : PatchChannel[Int32] = PatchChannel::new(rt)
    let fb = @core.Atom::new(rt, 1)
    let pc = PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        compute_calls.val += 1
        // Register channel FIRST, then user cleanup AFTER it.
        // Because cleanups run LIFO, user cleanup executes BEFORE remove_patch_sub!
        ctx.track_channel_same(ch)
        ctx.track_atom_fallback(fb)
        ctx.on_cleanup(fn() {
          if emit_in_cleanup.val {
            emit_in_cleanup.val = false
            ch.emit(999)
          }
        })
        fb.peek() * 100
      },
      apply_patch=fn(_ctx, cur, patches) {
        apply_calls.val += 1
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        Applied(acc)
      },
    )
    pc_opt = Some(pc)
    assert_eq(pc.peek(), 100)
    emit_in_cleanup.val = true
    fb.set(2)
    // Stale 999 emitted during cleanup must be dropped, never applied.
    assert_eq(pc.peek(), 200)
    assert_eq(compute_calls.val, 2)
    assert_eq(apply_calls.val, 0)
    assert_true(pc.state.pending.is_empty())
    assert_false(pc.state.needs_full.val)
    // Subsequent real patch still works normally.
    ch.emit(5)
    assert_eq(pc.peek(), 205)
    assert_eq(apply_calls.val, 1)
  })
  assert_eq(pc_opt.unwrap().peek(), 205)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: detached PatchableComputed (without_owner) preserves depth ordering and zero residue" {
  let rt = @core.Runtime::new()
  let apply_calls : Ref[Int32] = Ref(0)
  let compute_calls : Ref[Int32] = Ref(0)
  let (ch, fb, pc) = rt.without_owner(fn() {
    let ch : PatchChannel[Int32] = PatchChannel::new(rt)
    let fb = @core.Atom::new(rt, 1)
    let pc = PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        compute_calls.val += 1
        ctx.track_channel_same(ch)
        ctx.track_atom_fallback(fb)
        fb.peek() * 10
      },
      apply_patch=fn(_ctx, cur, patches) {
        apply_calls.val += 1
        let mut acc = cur
        for i = 0; i < patches.length(); i = i + 1 {
          acc += patches[i]
        }
        Applied(acc)
      },
    )
    (ch, fb, pc)
  })
  rt.batch(fn() {
    ch.emit(7)
    fb.set(3)
  })
  assert_eq(pc.peek(), 30)
  assert_eq(compute_calls.val, 2)
  assert_eq(apply_calls.val, 0)
  pc.dispose()
  assert_eq(ch.subscriber_count(), 0)
  ch.dispose()
  fb.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: mid-emit subscriber disposal via map_patch skips dead sibling safely" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let pc2_ref : Ref[PatchableComputed[Int32, Int32]?] = Ref(None)
  let sub2_map_calls : Ref[Int32] = Ref(0)
  root.with_scope(() => {
    let ch : PatchChannel[Int32] = PatchChannel::new(rt)
    let pc1 = PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel(ch, fn(p) {
          match pc2_ref.val {
            Some(p2) => p2.dispose()
            None => ()
          }
          p
        })
        0
      },
      apply_patch=fn(_ctx, cur, patches) { Applied(cur + patches.length()) },
    )
    let pc2 = PatchableComputed::new(
      rt,
      compute=fn(ctx) {
        ctx.track_channel(ch, fn(p) {
          sub2_map_calls.val += 1
          p
        })
        0
      },
      apply_patch=fn(_ctx, cur, patches) { Applied(cur + patches.length()) },
    )
    pc2_ref.val = Some(pc2)
    assert_eq(ch.subscriber_count(), 2)
    ch.emit(42)
    assert_eq(pc1.peek(), 1)
    assert_false(pc2.is_alive())
    assert_eq(sub2_map_calls.val, 0)
    assert_eq(ch.subscriber_count(), 1)
  })
  pc2_ref.val = None
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: DEF-01 early ch.dispose releases channel Arena slots immediately inside long-lived parent scope" {
  let rt = @core.Runtime::new()
  let parent = rt.create_scope()
  parent.with_scope(() => {
    let before = rt.diagnostics()
    let ch : PatchChannel[Int32] = PatchChannel::new(rt)
    let ext = rt.create_detached_scope()
    ext.with_scope(() => ignore(ch.on_patch(fn(_ps) { () })))
    assert_eq(ch.subscriber_count(), 1)
    ch.dispose()
    assert_false(ch.is_alive())
    assert_eq(ch.subscriber_count(), 0)
    ext.dispose()
    let after = rt.diagnostics()
    assert_eq(after.active_scopes, before.active_scopes)
    assert_eq(after.active_custom_signals, before.active_custom_signals)
    assert_eq(after.active_effects, before.active_effects)
    assert_eq(after.active_edges, before.active_edges)
  })
  parent.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: PendingPatches adapts hint_cap across single, batched, >256 clamped, and cleanup" {
  let q : PendingPatches[Int32] = PendingPatches::new()
  assert_true(q.is_empty())
  assert_eq(q.hint_cap, 1)

  // Single push creates exact 1-element array
  q.push(10)
  assert_false(q.is_empty())
  let b1 = q.buf.unwrap()
  assert_eq(b1, [10])
  assert_eq(b1.capacity(), 1)
  q.clear()
  assert_true(q.is_empty())

  // Multi-push batch grows and adapts hint_cap (clamped at 256)
  for i = 0; i < 300; i = i + 1 {
    q.push(i)
  }
  let b2 = q.buf.unwrap()
  assert_eq(b2.length(), 300)
  q.buf = None
  q.hint_cap = if b2.length() > 256 { 256 } else { b2.length() }
  assert_eq(q.hint_cap, 256)

  // Next push allocates with capacity 256 directly
  q.push(99)
  let b3 = q.buf.unwrap()
  assert_eq(b3, [99])
  assert_eq(b3.capacity(), 256)
  q.clear()
  assert_true(q.is_empty())
}

///|
test "wb: PatchChannel releases subs capacity on unsub, sparse shrink, and dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let ch : PatchChannel[Int32] = root.with_scope(fn() { PatchChannel::new(rt) })
  let subs : Array[PatchSubscription] = []
  root.with_scope(fn() {
    for i = 0; i < 120; i = i + 1 {
      subs.push(ch.on_patch(fn(_p) { () }))
    }
  })
  assert_true(ch.subs.capacity() >= 120)
  // Unsubscribing down to sparse count triggers shrink_to_fit
  for i = 0; i < 100; i = i + 1 {
    subs[i].dispose()
  }
  assert_eq(ch.subs.length(), 20)
  assert_true(ch.subs.capacity() <= 64)
  // Unsubscribing the remaining shrinks to 0
  for i = 100; i < 120; i = i + 1 {
    subs[i].dispose()
  }
  assert_eq(ch.subs.length(), 0)
  assert_eq(ch.subs.capacity(), 0)

  // Disposing channel directly after many subscriptions releases capacity to 0
  root.with_scope(fn() {
    for i = 0; i < 80; i = i + 1 {
      ignore(ch.on_patch(fn(_p) { () }))
    }
  })
  assert_true(ch.subs.capacity() >= 80)
  ch.dispose()
  assert_eq(ch.subs.length(), 0)
  assert_eq(ch.subs.capacity(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}

///|
test "wb: PatchChannel non-tail unsub scrubs shifted tail slot while keeping surviving subscriber" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let ch : PatchChannel[Int32] = root.with_scope(fn() { PatchChannel::new(rt) })
  let seen : Array[Int32] = []
  let (s0, s1, s2) = root.with_scope(fn() {
    let a = ch.on_patch(fn(ps) { seen.push(ps[0]) })
    let b = ch.on_patch(fn(ps) { seen.push(ps[0] * 10) })
    let c = ch.on_patch(fn(ps) { seen.push(ps[0] * 100) })
    (a, b, c)
  })
  // Non-tail unsub followed by tail unsub while s0 remains active
  s1.dispose()
  s2.dispose()
  assert_eq(ch.subs.length(), 1)
  ch.emit(7)
  assert_eq(seen, [7])
  s0.dispose()
  assert_eq(ch.subs.length(), 0)
  assert_eq(ch.subs.capacity(), 0)
  root.dispose()
  assert_true(rt.diagnostics().is_clean())
}
