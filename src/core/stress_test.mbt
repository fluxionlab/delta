///|
struct StressBucket {
  group : Int32
  parity : Int32
  raw_sum : Int32
}

///|
/// Contract C-01 & R-07 stress test:
/// Builds a dynamic nested graph of >= 100 live `Computed` and `autorun`/`once`/`on_change`
/// nodes across multi-level `OwnerScope`s with dynamic branch switching, nested `batch`es,
/// `QueueScheduler`, custom-eq early cutoff, `on_cleanup` hooks, and partial early disposal.
/// Verifies peak `active_computeds + active_effects >= 100` and strict zero residue across
/// every `RetainedDiagnostics` counter after `root.dispose()`.
test "stress(C-01/R-07): >=100 dynamic nested Computed and autorun graph reaches strict zero residue on root dispose" {
  let rt = @core.Runtime::new()
  let root = rt.create_scope()
  let q = @core.QueueScheduler::new()

  let mode = root.with_scope(fn() { @core.Atom::new(rt, true) })
  let branch_toggle = root.with_scope(fn() { @core.Atom::new(rt, 0) })
  let done_flag = root.with_scope(fn() { @core.Atom::new(rt, false) })

  let base_atoms : Array[@core.Atom[Int32]] = []
  let custom_sigs : Array[@core.SignalId] = []
  let custom_vals : Array[Ref[Int32]] = []

  let group_scopes : Array[@core.OwnerScope] = []
  let sub_scopes : Array[@core.OwnerScope] = []
  let early_computeds : Array[@core.Computed[Int32]] = []
  let early_effects : Array[@core.EffectHandle] = []
  let top_computeds : Array[@core.Computed[Int32]] = []
  let deferred_computeds : Array[@core.Computed[Int32]] = []

  let cleanup_registered = Ref(0)
  let cleanup_executed = Ref(0)
  let outer_effect_runs = Ref(0)
  let inner_effect_runs = Ref(0)
  let once_completed = Ref(0)
  let on_change_hits = Ref(0)

  root.with_scope(fn() {
    for i = 0; i < 8; i = i + 1 {
      base_atoms.push(@core.Atom::new(rt, i + 1))
    }
    for i = 0; i < 4; i = i + 1 {
      custom_sigs.push(rt.create_custom_signal())
      custom_vals.push(Ref(i * 10))
    }

    // 4 group scopes * 3 sub-scopes = 12 sub-scopes.
    // Per sub-scope:
    //   - 5 Computeds (layer1_a, layer1_b, custom_eq_bucket, dynamic_branch, deferred_q)
    //     + 1 nested inner Computed created inside outer_comp's eval_scope = 6 Computeds
    //   - 2 outer autoruns, each spawning 1 nested inner autorun (= 4 autoruns)
    //   - 1 once effect + 1 on_change effect
    // Total across 12 sub-scopes:
    //   Computeds: 12 * 6 = 72
    //   Effects:   12 * (4 + 1 + 1) = 72
    //   Combined Computeds + Effects = 144 (>= 100!)
    for g = 0; g < 4; g = g + 1 {
      let gs = rt.create_scope()
      group_scopes.push(gs)
      gs.on_cleanup(fn() { cleanup_executed.val += 1 })
      cleanup_registered.val += 1

      gs.with_scope(fn() {
        for s = 0; s < 3; s = s + 1 {
          let idx = g * 3 + s
          let ss = rt.create_scope()
          sub_scopes.push(ss)
          ss.on_cleanup(fn() { cleanup_executed.val += 1 })
          cleanup_registered.val += 1

          ss.with_scope(fn() {
            let a1 = base_atoms[idx % base_atoms.length()]
            let a2 = base_atoms[(idx + 3) % base_atoms.length()]
            let a3 = base_atoms[(idx + 5) % base_atoms.length()]
            let csig = custom_sigs[g]
            let cval = custom_vals[g]

            // Layer 1 diamond legs
            let l1a = @core.Computed::new(rt, fn() { a1.get() * 2 + idx })
            let l1b = @core.Computed::new(rt, fn() {
              rt.track_signal(csig)
              a2.get() + cval.val
            })

            // Custom-eq early-cutoff node
            let bucket = @core.Computed::new_with_eq(
              rt,
              fn() {
                let sum = l1a.get() + l1b.get()
                { group: g, parity: sum % 2, raw_sum: sum, }
              },
              fn(x : StressBucket, y : StressBucket) {
                x.group == y.group && x.parity == y.parity
              },
            )

            // Dynamic conditional branch + nested child Computed with on_cleanup
            let dyn_c = @core.Computed::new_with_options(
              rt,
              eq=fn(x, y) { x == y },
              fn(ctx) {
                cleanup_registered.val += 1
                ctx.on_cleanup(fn() { cleanup_executed.val += 1 })
                let inner_c = @core.Computed::new(rt, fn() {
                  if mode.get() {
                    l1a.get() + l1b.get()
                  } else {
                    a3.get() * 3 + branch_toggle.get()
                  }
                })
                let bval = bucket.get()
                let bonus = if bval.raw_sum == -999999 { 1 } else { 0 }
                inner_c.get() + bval.parity + bonus
              },
            )
            top_computeds.push(dyn_c)
            if s == 2 {
              early_computeds.push(l1b)
            }

            // Deferred QueueScheduler Computed
            let def_c = @core.Computed::new_with_options(
              rt,
              eq=fn(x, y) { x == y },
              scheduler=q,
              fn(ctx) {
                cleanup_registered.val += 1
                ctx.on_cleanup(fn() { cleanup_executed.val += 1 })
                dyn_c.get() + a3.get()
              },
            )
            deferred_computeds.push(def_c)

            // 2 nested outer/inner autorun pairs (4 effects)
            for k = 0; k < 2; k = k + 1 {
              let eh = @core.autorun_with_options(rt, fn(ctx) {
                outer_effect_runs.val += 1
                cleanup_registered.val += 1
                ctx.on_cleanup(fn() { cleanup_executed.val += 1 })
                let ov = if (branch_toggle.get() + k) % 2 == 0 {
                  dyn_c.get()
                } else {
                  l1a.get()
                }
                ignore(
                  @core.autorun_with_options(rt, fn(ictx) {
                    inner_effect_runs.val += 1
                    cleanup_registered.val += 1
                    ictx.on_cleanup(fn() { cleanup_executed.val += 1 })
                    ignore(ov + a2.get() + def_c.get())
                  }),
                )
              })
              if s == 1 && k == 1 {
                early_effects.push(eh)
              }
            }

            // 1 once effect that self-disposes when done_flag becomes true
            ignore(
              @core.once(rt, fn() {
                ignore(a1.get())
                if done_flag.get() {
                  once_completed.val += 1
                  true
                } else {
                  false
                }
              }),
            )

            // 1 on_change effect per sub-scope
            ignore(
              @core.on_change(rt, a1, fn(_old, _new) { on_change_hits.val += 1 }),
            )
          })
        }
      })
    }
  })

  // Verify peak live scale strictly exceeds >=100 Computeds + Effects
  let peak = rt.diagnostics()
  assert_true(peak.active_computeds >= 72)
  assert_true(peak.active_effects >= 72)
  assert_true(peak.active_computeds + peak.active_effects >= 140)
  assert_true(peak.active_scopes >= 120)
  assert_true(peak.active_edges >= 200)
  assert_eq(peak.active_atoms, 11)
  assert_eq(peak.active_custom_signals, 4)

  // Phase 1: Dynamic branch switching inside nested batches
  @core.batch(rt, fn() {
    mode.set(false)
    @core.batch(rt, fn() {
      branch_toggle.set(1)
      base_atoms[0].set(100)
      base_atoms[3].set(200)
    })
    custom_vals[0].val = 99
    rt.notify_signal(custom_sigs[0])
  })
  assert_true(q.pending_count() > 0)
  assert_true(on_change_hits.val > 0)
  assert_true(cleanup_executed.val > 0)

  // Phase 2: Flush QueueScheduler and switch branches back
  q.flush()
  assert_eq(q.pending_count(), 0)
  @core.batch(rt, fn() {
    mode.set(true)
    branch_toggle.set(2)
    base_atoms[1].set(55)
    base_atoms[5].set(77)
  })
  q.flush()
  assert_eq(q.pending_count(), 0)

  // Verify deferred computeds match latest top_computeds + a3
  for idx = 0; idx < deferred_computeds.length(); idx = idx + 1 {
    let a3 = base_atoms[(idx + 5) % base_atoms.length()]
    assert_eq(
      deferred_computeds[idx].peek(),
      top_computeds[idx].peek() + a3.peek(),
    )
  }

  // Phase 3: Partial early disposal of sub-scopes, individual computeds, and effects
  let before_partial = rt.diagnostics()
  sub_scopes[0].dispose()
  sub_scopes[5].dispose()
  for i = 0; i < early_computeds.length(); i = i + 1 {
    early_computeds[i].dispose()
  }
  for i = 0; i < early_effects.length(); i = i + 1 {
    early_effects[i].dispose()
  }
  let after_partial = rt.diagnostics()
  assert_true(after_partial.active_scopes < before_partial.active_scopes)
  assert_true(after_partial.active_computeds < before_partial.active_computeds)
  assert_true(after_partial.active_effects < before_partial.active_effects)
  assert_true(after_partial.active_edges < before_partial.active_edges)

  // Surviving nodes continue reacting cleanly after partial disposal
  let runs_before_survive = outer_effect_runs.val
  @core.batch(rt, fn() {
    base_atoms[2].set(333)
    branch_toggle.set(3)
  })
  q.flush()
  assert_true(outer_effect_runs.val > runs_before_survive)

  // Phase 4: Trigger all surviving `once` effects to self-dispose
  done_flag.set(true)
  // 2 of 12 sub-scopes were disposed early -> 10 surviving `once` effects complete
  assert_eq(once_completed.val, 10)

  // Phase 5: Root OwnerScope::dispose() -> strict zero residue across ALL counters
  root.dispose()
  let after_root = rt.diagnostics()
  assert_eq(after_root.active_scopes, 0)
  assert_eq(after_root.active_atoms, 0)
  assert_eq(after_root.active_computeds, 0)
  assert_eq(after_root.active_custom_signals, 0)
  assert_eq(after_root.active_effects, 0)
  assert_eq(after_root.active_edges, 0)
  assert_eq(after_root.total_active_nodes(), 0)
  assert_eq(after_root.total_active_signals(), 0)
  assert_true(after_root.is_clean())
  // Every single registered cleanup callback fired exactly once
  assert_eq(cleanup_executed.val, cleanup_registered.val)

  // Idempotent second root dispose + post-dispose queue flush & atom writes
  let cleanups_at_end = cleanup_executed.val
  root.dispose()
  q.flush()
  base_atoms[0].set(9999)
  assert_eq(cleanup_executed.val, cleanups_at_end)
  assert_true(rt.diagnostics().is_clean())
}
