///|
/// Private dual-channel patch carrier for binary `RxSet` algebra and boolean
/// relation predicates. Never exposed in `pkg.generated.mbti`.
priv enum DualSetPatch[T] {
  Left(@patch.SetPatch[T])
  Right(@patch.SetPatch[T])
}

///|
fn[T] assert_same_runtime(a : RxSet[T], b : RxSet[T]) -> Unit {
  if !physical_equal(a.rt, b.rt) {
    abort("RxSet belongs to a different Runtime")
  }
}

///|
fn[T : Hash + Eq] push_touched(
  seen : Map[T, Unit],
  touched : Array[T],
  item : T,
) -> Unit {
  if !seen.contains(item) {
    seen.set(item, ())
    touched.push(item)
  }
}

///|
fn[T : Hash + Eq] collect_touched_from_patch(
  seen : Map[T, Unit],
  touched : Array[T],
  patch : @patch.SetPatch[T],
) -> Unit {
  match patch {
    @patch.SetPatch::Add(x) => push_touched(seen, touched, x)
    @patch.SetPatch::Delete(x) => push_touched(seen, touched, x)
    @patch.SetPatch::Replace(added~, deleted~) => {
      for i = 0; i < deleted.length(); i = i + 1 {
        push_touched(seen, touched, deleted[i])
      }
      for i = 0; i < added.length(); i = i + 1 {
        push_touched(seen, touched, added[i])
      }
    }
  }
}

///|
fn[T : Hash + Eq] collect_touched(patches : Array[DualSetPatch[T]]) -> Array[T] {
  let seen : Map[T, Unit] = Map([])
  let touched : Array[T] = []
  for i = 0; i < patches.length(); i = i + 1 {
    match patches[i] {
      Left(p) | Right(p) => collect_touched_from_patch(seen, touched, p)
    }
  }
  touched
}

///|
fn[T : Hash + Eq] RxSet::derive_binary_op(
  self : RxSet[T],
  other : RxSet[T],
  init : () -> Array[T],
  want_member : (Bool, Bool) -> Bool,
) -> RxSet[T] {
  assert_same_runtime(self, other)
  let same_source = physical_equal(self, other)
  RxSet::derived(
    self.rt,
    compute=fn(ctx, _writer) {
      ctx.track_channel(self.patch_channel, fn(p) { DualSetPatch::Left(p) })
      if !same_source {
        ctx.track_channel(other.patch_channel, fn(p) { DualSetPatch::Right(p) })
      }
      init()
    },
    apply_patch=fn(_ctx, writer, patches) {
      if patches.length() == 1 {
        match patches[0] {
          Left(@patch.SetPatch::Add(x))
          | Left(@patch.SetPatch::Delete(x))
          | Right(@patch.SetPatch::Add(x))
          | Right(@patch.SetPatch::Delete(x)) => {
            let want = want_member(self.peek_has(x), other.peek_has(x))
            let have = writer.peek_has(x)
            if want && !have {
              writer.add(x)
            } else if !want && have {
              writer.delete(x)
            }
            return @patch.PatchApplyResult::Applied
          }
          _ => ()
        }
      }
      let touched = collect_touched(patches)
      for i = 0; i < touched.length(); i = i + 1 {
        let x = touched[i]
        let want = want_member(self.peek_has(x), other.peek_has(x))
        let have = writer.peek_has(x)
        if want && !have {
          writer.add(x)
        } else if !want && have {
          writer.delete(x)
        }
      }
      @patch.PatchApplyResult::Applied
    },
  )
}

///|
/// Returns a read-only derived `RxSet[T]` representing the union
/// `self ∪ other`, incrementally reconciled per touched element in `O(|Δ|)`.
/// Aborts with `"RxSet belongs to a different Runtime"` if `self` and `other`
/// belong to different runtimes.
pub fn[T : Hash + Eq] RxSet::union(
  self : RxSet[T],
  other : RxSet[T],
) -> RxSet[T] {
  self.derive_binary_op(
    other,
    fn() {
      let out : Array[T] = []
      self.data.each(fn(x, _u) { out.push(x) })
      other.data.each(fn(x, _u) { if !self.data.contains(x) { out.push(x) } })
      out
    },
    fn(a, b) { a || b },
  )
}

///|
/// Returns a read-only derived `RxSet[T]` representing the intersection
/// `self ∩ other`, incrementally reconciled per touched element in `O(|Δ|)`.
/// Aborts with `"RxSet belongs to a different Runtime"` if `self` and `other`
/// belong to different runtimes.
pub fn[T : Hash + Eq] RxSet::intersection(
  self : RxSet[T],
  other : RxSet[T],
) -> RxSet[T] {
  self.derive_binary_op(
    other,
    fn() {
      let out : Array[T] = []
      self.data.each(fn(x, _u) { if other.data.contains(x) { out.push(x) } })
      out
    },
    fn(a, b) { a && b },
  )
}

///|
/// Returns a read-only derived `RxSet[T]` representing the set difference
/// `self \ other`, incrementally reconciled per touched element in `O(|Δ|)`.
/// Aborts with `"RxSet belongs to a different Runtime"` if `self` and `other`
/// belong to different runtimes.
pub fn[T : Hash + Eq] RxSet::difference(
  self : RxSet[T],
  other : RxSet[T],
) -> RxSet[T] {
  self.derive_binary_op(
    other,
    fn() {
      let out : Array[T] = []
      self.data.each(fn(x, _u) { if !other.data.contains(x) { out.push(x) } })
      out
    },
    fn(a, b) { a && !b },
  )
}

///|
/// Returns a read-only derived `RxSet[T]` representing the symmetric
/// difference `(self \ other) ∪ (other \ self)`, incrementally reconciled per
/// touched element in `O(|Δ|)`.
/// Aborts with `"RxSet belongs to a different Runtime"` if `self` and `other`
/// belong to different runtimes.
pub fn[T : Hash + Eq] RxSet::symmetric_difference(
  self : RxSet[T],
  other : RxSet[T],
) -> RxSet[T] {
  self.derive_binary_op(
    other,
    fn() {
      let out : Array[T] = []
      self.data.each(fn(x, _u) { if !other.data.contains(x) { out.push(x) } })
      other.data.each(fn(x, _u) { if !self.data.contains(x) { out.push(x) } })
      out
    },
    fn(a, b) { a != b },
  )
}

///|
/// Builds a depth-aligned, incrementally maintained read-only
/// `@core.Computed[Bool]` over the overlap `self ∩ other` (D-05):
/// - Creates `wrapper_scope` in the caller's context (inheriting depth `D+1`
///   inside an `OwnerScope`, or depth `0` under `without_owner` /
///   `pause_collect_child`).
/// - Creates `pad_scope` inside `wrapper_scope` and hosts an incremental
///   `PatchableComputed[Bool, DualSetPatch[T]]` inside `pad_scope`, placing its
///   `driver_inner` at depth `D+5` (strictly greater than same-scope derived
///   `RxSet` at `D+4`) or depth `4` when detached (with later `creation_seq`),
///   preventing diamond depth-inversion glitches.
/// - Disposes `wrapper_scope` automatically from the outer `Computed`'s
///   `ctx.on_cleanup` once `!rt.is_signal_alive(cid)`, guaranteeing zero Arena
///   residue across all four lifecycle modes.
fn[T : Hash + Eq] RxSet::derive_overlap_predicate(
  self : RxSet[T],
  other : RxSet[T],
  evaluate : (Int32, Int32) -> Bool,
) -> @core.Computed[Bool] {
  assert_same_runtime(self, other)
  let rt = self.rt
  let same_source = physical_equal(self, other)
  let overlap : Ref[Map[T, Unit]] = Ref(Map([]))
  let last_val : Ref[Bool] = Ref(false)
  let wrapper_scope = rt.create_scope()
  let inner_pc : @patch.PatchableComputed[Bool, DualSetPatch[T]] = rt.untrack(fn() {
    wrapper_scope.with_scope(fn() {
      let pad_scope = rt.create_scope()
      pad_scope.with_scope(fn() {
        @patch.PatchableComputed::new(
          rt,
          compute=fn(ctx) {
            overlap.val = Map([])
            self.data.each(fn(x, _u) {
              if other.data.contains(x) {
                overlap.val.set(x, ())
              }
            })
            ctx.on_cleanup(fn() { overlap.val = Map([]) })
            ctx.track_channel(self.patch_channel, fn(p) {
              DualSetPatch::Left(p)
            })
            if !same_source {
              ctx.track_channel(other.patch_channel, fn(p) {
                DualSetPatch::Right(p)
              })
            }
            let res = evaluate(overlap.val.length(), self.data.length())
            last_val.val = res
            res
          },
          apply_patch=fn(_ctx, current, patches) {
            let touched = collect_touched(patches)
            for i = 0; i < touched.length(); i = i + 1 {
              let x = touched[i]
              if self.peek_has(x) && other.peek_has(x) {
                overlap.val.set(x, ())
              } else {
                overlap.val.remove(x)
              }
            }
            if overlap.val.is_empty() {
              overlap.val = Map([])
            }
            let next = evaluate(overlap.val.length(), self.data.length())
            last_val.val = next
            if next == current {
              @patch.PatchOutcome::Unchanged
            } else {
              @patch.PatchOutcome::Applied(next)
            }
          },
        )
      })
    })
  })
  let pc_ref : Ref[@patch.PatchableComputed[Bool, DualSetPatch[T]]?] = Ref(
    Some(inner_pc),
  )
  let cid_ref : Ref[@core.SignalId?] = Ref(None)
  wrapper_scope.on_cleanup(fn() { pc_ref.val = None })
  let pred = @core.Computed::new_with_options(rt, eq=fn(a, b) { a == b }, fn(
    ctx,
  ) {
    ctx.on_cleanup(fn() {
      match cid_ref.val {
        Some(cid) =>
          if !rt.is_signal_alive(cid) {
            wrapper_scope.dispose()
            pc_ref.val = None
          }
        None => ()
      }
    })
    match pc_ref.val {
      Some(pc) => pc.get()
      None => last_val.val
    }
  })
  cid_ref.val = Some(pred.id())
  if !pred.is_alive() {
    wrapper_scope.dispose()
    pc_ref.val = None
  }
  pred
}

///|
/// Returns a read-only reactive `@core.Computed[Bool]` indicating whether
/// `self ⊆ other`, incrementally maintained in `O(|Δ|)` per batch with zero
/// downstream wakeups when the boolean result does not flip and zero Arena
/// residue upon disposal of either the predicate or its enclosing `OwnerScope`.
pub fn[T : Hash + Eq] RxSet::is_subset_of(
  self : RxSet[T],
  other : RxSet[T],
) -> @core.Computed[Bool] {
  self.derive_overlap_predicate(other, fn(overlap_len, self_len) {
    overlap_len == self_len
  })
}

///|
/// Returns a read-only reactive `@core.Computed[Bool]` indicating whether
/// `self ⊇ other` (delegated to `other.is_subset_of(self)`).
pub fn[T : Hash + Eq] RxSet::is_superset_of(
  self : RxSet[T],
  other : RxSet[T],
) -> @core.Computed[Bool] {
  other.is_subset_of(self)
}

///|
/// Returns a read-only reactive `@core.Computed[Bool]` indicating whether
/// `self ∩ other == ∅`, incrementally maintained in `O(|Δ|)` per batch with
/// zero downstream wakeups when the boolean result does not flip and zero
/// Arena residue upon disposal.
pub fn[T : Hash + Eq] RxSet::is_disjoint_from(
  self : RxSet[T],
  other : RxSet[T],
) -> @core.Computed[Bool] {
  self.derive_overlap_predicate(other, fn(overlap_len, _self_len) {
    overlap_len == 0
  })
}
