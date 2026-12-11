///|
/// Incrementally folds `source` into a reactive `@core.Atom[U]` using a custom
/// equality predicate `eq`.
///
/// - Does not require `T : Eq` or `U : Eq`.
/// - Pure tail appends (`Splice` with `delete_count == 0`, `deleted.is_empty()`,
///   and `start == cur_len`, including multiple appends in a single `batch`)
///   execute the $O(|\Delta|)$ incremental fast path with exact element indices.
/// - Pure `Clear` resets directly to `initial` with 0 `reduce_fn` invocations
///   (and subsequent appends resume incrementally from index `0`).
/// - Any batch containing deletions, non-tail insertions, `SetAt`, `Reorder`,
///   or `ReplaceAll` returns `PatchOutcome::FallbackFullRecompute` per the
///   `PatchableComputed` protocol.
/// - Reactive signals read inside `reduce_fn` are tracked automatically and
///   trigger a full recomputation on change.
/// - Owns an internal child `OwnerScope` under the caller's active scope;
///   disposing either the caller scope or `out` (with subsequent cleanup)
///   leaves zero retained nodes or edges.
pub fn[T, U] reduce_to_atom_with_eq(
  source : @list.RxList[T],
  initial : U,
  eq~ : (U, U) -> Bool,
  scheduler? : &@core.Scheduler,
  reduce_fn : (U, T, Int32) -> U,
) -> @core.Atom[U] {
  let rt = source.runtime()
  let op_scope = rt.create_scope()
  op_scope.with_scope(fn() {
    let out = @core.Atom::new_with_eq(rt, initial, eq)
    let cur_len : Ref[Int32] = Ref(0)
    let watchers : Array[@core.EffectHandle] = []
    let pc_ref : Ref[@patch.PatchableComputed[U, @patch.ListPatch[T]]?] = Ref(
      None,
    )
    let deferred_full : Ref[Bool] = Ref(false)
    let probe_deps : Array[@core.SignalId] = []
    let dispose_watchers = fn() -> Unit {
      clear_and_release(probe_deps)
      if watchers.is_empty() {
        return
      }
      let snap = watchers.copy()
      clear_and_release(watchers)
      for i = 0; i < snap.length(); i = i + 1 {
        snap[i].dispose()
      }
    }
    let trigger_full = fn() -> Unit {
      if !out.is_alive() {
        op_scope.dispose()
        return
      }
      match pc_ref.val {
        Some(pc) => pc.force_recompute()
        None => deferred_full.val = true
      }
    }
    let run_tracked_fold = fn(
      eval_scope : @core.OwnerScope,
      start_acc : U,
      items : Array[T],
      base_idx : Int32,
    ) -> U {
      if items.is_empty() {
        return start_acc
      }
      probe_deps.clear()
      rt.enter_scope(eval_scope)
      rt.enter_dep_probe(probe_deps)
      let mut acc = start_acc
      for i = 0; i < items.length(); i = i + 1 {
        acc = reduce_fn(acc, items[i], base_idx + i)
      }
      rt.exit_dep_probe()
      if !probe_deps.is_empty() {
        let fired : Ref[Bool] = Ref(false)
        let eh = rt.attach_probed_autorun(probe_deps, fn(_ctx) {
          if !fired.val {
            fired.val = true
            rt.enter_untrack()
            trigger_full()
            rt.exit_untrack()
          }
        })
        watchers.push(eh)
        probe_deps.clear()
      }
      rt.exit_scope()
      acc
    }
    let pc = @patch.PatchableComputed::new(
      rt,
      scheduler?,
      compute=fn(ctx) {
        dispose_watchers()
        if !out.is_alive() {
          op_scope.dispose()
          return initial
        }
        ctx.track_channel_same(source.patch_channel())
        ctx.on_cleanup(dispose_watchers)
        let len = source.peek_length()
        cur_len.val = len
        let next = if len == 0 {
          initial
        } else {
          probe_deps.clear()
          rt.enter_scope(ctx.scope())
          rt.enter_dep_probe(probe_deps)
          let acc = source.peek_fold(initial, reduce_fn)
          rt.exit_dep_probe()
          if !probe_deps.is_empty() {
            let fired : Ref[Bool] = Ref(false)
            let eh = rt.attach_probed_autorun_plain(probe_deps, fn() {
              if !fired.val {
                fired.val = true
                rt.enter_untrack()
                trigger_full()
                rt.exit_untrack()
              }
            })
            watchers.push(eh)
            probe_deps.clear()
          }
          rt.exit_scope()
          acc
        }
        if !out.is_alive() {
          op_scope.dispose()
          return next
        }
        out.set(next)
        next
      },
      apply_patch=fn(ctx, current, patches) {
        if !out.is_alive() {
          op_scope.dispose()
          return @patch.PatchOutcome::Unchanged
        }
        if patches.is_empty() {
          return @patch.PatchOutcome::Unchanged
        }
        // Validate whether the entire batch is pure tail appends and/or Clear.
        let mut sim_len = cur_len.val
        let mut last_clear_idx : Int32 = -1
        for i = 0; i < patches.length(); i = i + 1 {
          match patches[i] {
            @patch.ListPatch::Splice(start~, delete_count~, deleted~, inserted~) =>
              if delete_count == 0 && deleted.is_empty() {
                if inserted.is_empty() {
                  continue
                }
                if start == sim_len {
                  sim_len += inserted.length()
                } else {
                  return @patch.PatchOutcome::FallbackFullRecompute
                }
              } else {
                return @patch.PatchOutcome::FallbackFullRecompute
              }
            @patch.ListPatch::Clear(deleted=_) => {
              sim_len = 0
              last_clear_idx = i
            }
            @patch.ListPatch::SetAt(..)
            | @patch.ListPatch::Reorder(_)
            | @patch.ListPatch::ReplaceAll(..) =>
              return @patch.PatchOutcome::FallbackFullRecompute
          }
        }
        let mut acc = current
        let mut running_len = cur_len.val
        let start_patch_idx : Int32 = if last_clear_idx >= 0 {
          dispose_watchers()
          acc = initial
          running_len = 0
          last_clear_idx + 1
        } else {
          0
        }
        let eval_scope = ctx.scope()
        for i = start_patch_idx; i < patches.length(); i = i + 1 {
          match patches[i] {
            @patch.ListPatch::Splice(
              start=_,
              delete_count=_,
              deleted=_,
              inserted~,
            ) =>
              if !inserted.is_empty() {
                acc = run_tracked_fold(eval_scope, acc, inserted, running_len)
                running_len += inserted.length()
                if !out.is_alive() {
                  op_scope.dispose()
                  return @patch.PatchOutcome::Unchanged
                }
              }
            _ => ()
          }
        }
        cur_len.val = running_len
        out.set(acc)
        @patch.PatchOutcome::Applied(acc)
      },
    )
    pc_ref.val = Some(pc)
    if deferred_full.val && out.is_alive() {
      deferred_full.val = false
      pc.force_recompute()
    }
    out
  })
}

///|
/// Incrementally folds `source` into a reactive `@core.Atom[U]` using `U : Eq`
/// for equality short-circuiting.
///
/// Does not require `T : Eq`.
pub fn[T, U : Eq] reduce_to_atom(
  source : @list.RxList[T],
  initial : U,
  scheduler? : &@core.Scheduler,
  reduce_fn : (U, T, Int32) -> U,
) -> @core.Atom[U] {
  reduce_to_atom_with_eq(
    source,
    initial,
    eq=fn(a, b) { a == b },
    scheduler?,
    reduce_fn,
  )
}
