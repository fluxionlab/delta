///|
/// Positive micro-offset (in milliseconds) added to inequality boundary timers
/// to guard against floating-point boundary jitter and ensure the inequality
/// has strictly crossed zero when the one-shot timer fires.
const FLIP_OFFSET_MS : Double = 2.0

///|
priv enum TimeOp {
  AddConst(Double)
  AddAtom(@core.Atom[Double])
  AddTime(Array[TimeOp])
  SubConst(Double)
  SubAtom(@core.Atom[Double])
  SubTime(Array[TimeOp])
  MulConst(Double)
  MulAtom(@core.Atom[Double])
  DivConst(Double)
  DivAtom(@core.Atom[Double])
}

///|
/// Lightweight timer bookkeeping box owned by cleanup/timer closures.
/// Intentionally stores no reference to `RxTime`, `@core.Runtime`, or
/// `@core.OwnerScope` so Perceus reference cycles are impossible.
priv struct TimerStateBox {
  mut alive : Bool
  mut timer_id : TimerId?
  mut run_epoch : Int64
}

///|
priv enum RxTimeState {
  Unresolved
  Resolved(@core.OwnerScope, TimerStateBox)
  Disposed
}

///|
/// Linear reactive time expression engine (`c * t + k`).
///
/// Builds an algebraic expression over logical time `t = clock.now_ms()`,
/// constants, reactive `Atom[Double]`s, and nested `RxTime` snapshots,
/// simplifies to `(c, k)`, and schedules at most one boundary timer at the
/// unique zero crossing `t_flip = -k / c` with zero polling.
pub struct RxTime {
  priv rt : @core.Runtime
  priv clock : &Clock
  priv operations : Array[TimeOp]
  priv mut state : RxTimeState
}

///|
/// Creates a new unresolved `RxTime` representing the linear expression `1 * t + 0`.
pub fn RxTime::new(rt : @core.Runtime, clock : &Clock) -> RxTime {
  { rt, clock, operations: [], state: Unresolved, }
}

///|
fn RxTime::ensure_modifiable(self : RxTime) -> Unit {
  match self.state {
    Unresolved => ()
    Resolved(_, _) => abort("RxTime can not be modified after resolved")
    Disposed => abort("RxTime can not be modified after disposed")
  }
}

///|
fn RxTime::ensure_resolvable(self : RxTime) -> Unit {
  match self.state {
    Unresolved => ()
    Resolved(_, _) => abort("RxTime has already been resolved")
    Disposed => abort("RxTime can not be resolved after disposed")
  }
}

///|
fn cancel_box_timer(clock : &Clock, box : TimerStateBox) -> Unit {
  match box.timer_id {
    Some(id) => {
      box.timer_id = None
      clock.cancel_timer(id)
    }
    None => ()
  }
}

///|
fn simplify_ops(ops : Array[TimeOp]) -> (Double, Double) {
  let mut coefficient = 1.0
  let mut constant = 0.0
  for i = 0; i < ops.length(); i = i + 1 {
    match ops[i] {
      AddConst(v) => constant = constant + v
      AddAtom(a) => constant = constant + a.get()
      AddTime(sub_ops) => {
        let (tc, tk) = simplify_ops(sub_ops)
        coefficient = coefficient + tc
        constant = constant + tk
      }
      SubConst(v) => constant = constant - v
      SubAtom(a) => constant = constant - a.get()
      SubTime(sub_ops) => {
        let (tc, tk) = simplify_ops(sub_ops)
        coefficient = coefficient - tc
        constant = constant - tk
      }
      MulConst(v) => {
        coefficient = coefficient * v
        constant = constant * v
      }
      MulAtom(a) => {
        let v = a.get()
        coefficient = coefficient * v
        constant = constant * v
      }
      DivConst(v) => {
        coefficient = coefficient / v
        constant = constant / v
      }
      DivAtom(a) => {
        let v = a.get()
        coefficient = coefficient / v
        constant = constant / v
      }
    }
  }
  (coefficient, constant)
}

///|
fn compute_flip_time(coefficient : Double, constant : Double) -> Double? {
  if !is_finite_double(coefficient) ||
    !is_finite_double(constant) ||
    coefficient == 0.0 {
    return None
  }
  let raw = -constant / coefficient
  if !is_finite_double(raw) {
    return None
  }
  let flip_ms = if raw == 0.0 { 0.0 } else { raw }
  Some(flip_ms)
}

///|
/// Appends `+ value` to this `RxTime` expression and returns `self`.
pub fn RxTime::add(self : RxTime, value : Double) -> RxTime {
  self.ensure_modifiable()
  self.operations.push(AddConst(value))
  self
}

///|
/// Appends `+ atom` to this `RxTime` expression and returns `self`.
pub fn RxTime::add_atom(self : RxTime, value : @core.Atom[Double]) -> RxTime {
  self.ensure_modifiable()
  self.operations.push(AddAtom(value))
  self
}

///|
/// Appends `+ other` (by value-copying `other`'s operation tree snapshot) to
/// this `RxTime` expression and returns `self`.
pub fn RxTime::add_time(self : RxTime, value : RxTime) -> RxTime {
  self.ensure_modifiable()
  self.operations.push(AddTime(value.operations.copy()))
  self
}

///|
/// Appends `- value` to this `RxTime` expression and returns `self`.
pub fn RxTime::sub(self : RxTime, value : Double) -> RxTime {
  self.ensure_modifiable()
  self.operations.push(SubConst(value))
  self
}

///|
/// Appends `- atom` to this `RxTime` expression and returns `self`.
pub fn RxTime::sub_atom(self : RxTime, value : @core.Atom[Double]) -> RxTime {
  self.ensure_modifiable()
  self.operations.push(SubAtom(value))
  self
}

///|
/// Appends `- other` (by value-copying `other`'s operation tree snapshot) to
/// this `RxTime` expression and returns `self`.
pub fn RxTime::sub_time(self : RxTime, value : RxTime) -> RxTime {
  self.ensure_modifiable()
  self.operations.push(SubTime(value.operations.copy()))
  self
}

///|
/// Appends `* value` to this `RxTime` expression and returns `self`.
pub fn RxTime::mul(self : RxTime, value : Double) -> RxTime {
  self.ensure_modifiable()
  self.operations.push(MulConst(value))
  self
}

///|
/// Appends `* atom` to this `RxTime` expression and returns `self`.
pub fn RxTime::mul_atom(self : RxTime, value : @core.Atom[Double]) -> RxTime {
  self.ensure_modifiable()
  self.operations.push(MulAtom(value))
  self
}

///|
/// Appends `/ value` to this `RxTime` expression and returns `self`.
pub fn RxTime::div(self : RxTime, value : Double) -> RxTime {
  self.ensure_modifiable()
  self.operations.push(DivConst(value))
  self
}

///|
/// Appends `/ atom` to this `RxTime` expression and returns `self`.
pub fn RxTime::div_atom(self : RxTime, value : @core.Atom[Double]) -> RxTime {
  self.ensure_modifiable()
  self.operations.push(DivAtom(value))
  self
}

///|
/// Simplifies this `RxTime` expression into `(coefficient, constant)` representing
/// `coefficient * t + constant`, tracking all `Atom[Double]` operands in the
/// active reactive tracking context.
pub fn RxTime::simplify(self : RxTime) -> (Double, Double) {
  simplify_ops(self.operations)
}

///|
/// Resolves this `RxTime` into a reactive `Atom[Bool]` driven by `compare(c * t + k)`.
///
/// Re-evaluates immediately whenever any upstream `Atom[Double]` changes,
/// cancels any previous pending timer, and schedules at most one boundary
/// timeout at `(t_flip - now) + 2.0` ms whenever `t_flip = -k / c` is finite
/// and `t_flip >= now`.
pub fn RxTime::resolve(
  self : RxTime,
  compare : (Double) -> Bool,
) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  let own_scope = self.rt.create_scope()
  let box : TimerStateBox = { alive: true, timer_id: None, run_epoch: 0L, }
  let clock = self.clock
  let ops = self.operations.copy()
  let rt = self.rt
  self.state = Resolved(own_scope, box)
  own_scope.on_cleanup(fn() {
    box.alive = false
    cancel_box_timer(clock, box)
  })
  own_scope.with_scope(fn() {
    let result = @core.Atom::new(rt, false)
    ignore(
      @core.autorun_with_options(rt, fn(ctx) {
        box.run_epoch = box.run_epoch + 1L
        let expected_epoch = box.run_epoch
        cancel_box_timer(clock, box)
        ctx.on_cleanup(fn() { cancel_box_timer(clock, box) })
        let now = clock.now_ms()
        let (coefficient, constant) = simplify_ops(ops)
        let current_val = compare(now * coefficient + constant)
        if !box.alive || box.run_epoch != expected_epoch {
          return
        }
        result.set(current_val)
        if !box.alive || box.run_epoch != expected_epoch {
          return
        }
        match compute_flip_time(coefficient, constant) {
          Some(flip_ms) =>
            if flip_ms >= now {
              let delay = flip_ms - now + FLIP_OFFSET_MS
              if is_finite_double(delay) && is_finite_double(now + delay) {
                let id_ref : Ref[TimerId?] = Ref(None)
                let tid = clock.set_timeout(delay, fn() {
                  if !box.alive || box.run_epoch != expected_epoch {
                    return
                  }
                  match (box.timer_id, id_ref.val) {
                    (Some(cur), Some(expected)) => if cur != expected { return }
                    _ => return
                  }
                  box.timer_id = None
                  let next_val = compare(
                    clock.now_ms() * coefficient + constant,
                  )
                  if box.alive && box.run_epoch == expected_epoch {
                    result.set(next_val)
                  }
                })
                id_ref.val = Some(tid)
                if box.alive && box.run_epoch == expected_epoch {
                  box.timer_id = Some(tid)
                } else {
                  clock.cancel_timer(tid)
                }
              }
            }
          None => ()
        }
      }),
    )
    result
  })
}

///|
fn RxTime::resolve_eq(self : RxTime) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  let own_scope = self.rt.create_scope()
  let box : TimerStateBox = { alive: true, timer_id: None, run_epoch: 0L, }
  let clock = self.clock
  let ops = self.operations.copy()
  let rt = self.rt
  self.state = Resolved(own_scope, box)
  own_scope.on_cleanup(fn() {
    box.alive = false
    cancel_box_timer(clock, box)
  })
  own_scope.with_scope(fn() {
    let result = @core.Atom::new(rt, false)
    let schedule_exit = fn(
      expected_epoch : Int64,
      coefficient : Double,
      constant : Double,
    ) -> Unit {
      if !box.alive || box.run_epoch != expected_epoch {
        return
      }
      let cur_now = clock.now_ms()
      if !is_finite_double(cur_now + FLIP_OFFSET_MS) {
        return
      }
      let exit_id_ref : Ref[TimerId?] = Ref(None)
      let exit_tid = clock.set_timeout(FLIP_OFFSET_MS, fn() {
        if !box.alive || box.run_epoch != expected_epoch {
          return
        }
        match (box.timer_id, exit_id_ref.val) {
          (Some(cur), Some(expected)) => if cur != expected { return }
          _ => return
        }
        box.timer_id = None
        let exit_val = clock.now_ms() * coefficient + constant == 0.0
        if box.alive && box.run_epoch == expected_epoch {
          result.set(exit_val)
        }
      })
      exit_id_ref.val = Some(exit_tid)
      if box.alive && box.run_epoch == expected_epoch {
        box.timer_id = Some(exit_tid)
      } else {
        clock.cancel_timer(exit_tid)
      }
    }
    ignore(
      @core.autorun_with_options(rt, fn(ctx) {
        box.run_epoch = box.run_epoch + 1L
        let expected_epoch = box.run_epoch
        cancel_box_timer(clock, box)
        ctx.on_cleanup(fn() { cancel_box_timer(clock, box) })
        let now = clock.now_ms()
        let (coefficient, constant) = simplify_ops(ops)
        let flip_opt = compute_flip_time(coefficient, constant)
        let initial_hit = now * coefficient + constant == 0.0 ||
          (match flip_opt {
            Some(flip_ms) => flip_ms == now
            None => false
          })
        if !box.alive || box.run_epoch != expected_epoch {
          return
        }
        result.set(initial_hit)
        if !box.alive || box.run_epoch != expected_epoch {
          return
        }
        match flip_opt {
          Some(flip_ms) =>
            if flip_ms > now {
              let delay = flip_ms - now
              let expected_hit_ms = now + delay
              if is_finite_double(delay) && is_finite_double(expected_hit_ms) {
                let hit_id_ref : Ref[TimerId?] = Ref(None)
                let hit_tid = clock.set_timeout(delay, fn() {
                  if !box.alive || box.run_epoch != expected_epoch {
                    return
                  }
                  match (box.timer_id, hit_id_ref.val) {
                    (Some(cur), Some(expected)) => if cur != expected { return }
                    _ => return
                  }
                  box.timer_id = None
                  let hit_now = clock.now_ms()
                  let hit = hit_now * coefficient + constant == 0.0 ||
                    hit_now == flip_ms ||
                    hit_now == expected_hit_ms
                  if box.alive && box.run_epoch == expected_epoch {
                    result.set(hit)
                  }
                  if hit {
                    schedule_exit(expected_epoch, coefficient, constant)
                  }
                })
                hit_id_ref.val = Some(hit_tid)
                if box.alive && box.run_epoch == expected_epoch {
                  box.timer_id = Some(hit_tid)
                } else {
                  clock.cancel_timer(hit_tid)
                }
              }
            } else if flip_ms == now {
              schedule_exit(expected_epoch, coefficient, constant)
            }
          None => ()
        }
      }),
    )
    result
  })
}

///|
/// Resolves `self > value` into a reactive `Atom[Bool]`.
pub fn RxTime::gt(self : RxTime, value : Double) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  self.operations.push(SubConst(value))
  self.resolve(fn(v) { v > 0.0 })
}

///|
/// Resolves `self > atom` into a reactive `Atom[Bool]`.
pub fn RxTime::gt_atom(
  self : RxTime,
  value : @core.Atom[Double],
) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  self.operations.push(SubAtom(value))
  self.resolve(fn(v) { v > 0.0 })
}

///|
/// Resolves `self > other` into a reactive `Atom[Bool]`.
pub fn RxTime::gt_time(self : RxTime, value : RxTime) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  self.operations.push(SubTime(value.operations.copy()))
  self.resolve(fn(v) { v > 0.0 })
}

///|
/// Resolves `self < value` into a reactive `Atom[Bool]`.
pub fn RxTime::lt(self : RxTime, value : Double) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  self.operations.push(SubConst(value))
  self.resolve(fn(v) { v < 0.0 })
}

///|
/// Resolves `self < atom` into a reactive `Atom[Bool]`.
pub fn RxTime::lt_atom(
  self : RxTime,
  value : @core.Atom[Double],
) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  self.operations.push(SubAtom(value))
  self.resolve(fn(v) { v < 0.0 })
}

///|
/// Resolves `self < other` into a reactive `Atom[Bool]`.
pub fn RxTime::lt_time(self : RxTime, value : RxTime) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  self.operations.push(SubTime(value.operations.copy()))
  self.resolve(fn(v) { v < 0.0 })
}

///|
/// Resolves `self == value` into a reactive `Atom[Bool]`, firing precisely at
/// the crossing instant and resetting after `+2.0` ms.
pub fn RxTime::eq(self : RxTime, value : Double) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  self.operations.push(SubConst(value))
  self.resolve_eq()
}

///|
/// Resolves `self == atom` into a reactive `Atom[Bool]`.
pub fn RxTime::eq_atom(
  self : RxTime,
  value : @core.Atom[Double],
) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  self.operations.push(SubAtom(value))
  self.resolve_eq()
}

///|
/// Resolves `self == other` into a reactive `Atom[Bool]`.
pub fn RxTime::eq_time(self : RxTime, value : RxTime) -> @core.Atom[Bool] {
  self.ensure_resolvable()
  self.operations.push(SubTime(value.operations.copy()))
  self.resolve_eq()
}

///|
/// Subscribes to periodic timestamp updates every `interval_ms` milliseconds.
/// Returns an `Atom[Double]` initialized immediately to `clock.now_ms()`.
/// Aborts if `self` is already resolved/disposed or if `interval_ms` is not
/// finite and `> 0.0`.
pub fn RxTime::subscribe(
  self : RxTime,
  interval_ms : Double,
) -> @core.Atom[Double] {
  self.ensure_resolvable()
  if !is_finite_double(interval_ms) || interval_ms <= 0.0 {
    abort("RxTime::subscribe: interval_ms must be finite and > 0")
  }
  let own_scope = self.rt.create_scope()
  let box : TimerStateBox = { alive: true, timer_id: None, run_epoch: 0L, }
  let clock = self.clock
  let rt = self.rt
  self.state = Resolved(own_scope, box)
  own_scope.on_cleanup(fn() {
    box.alive = false
    cancel_box_timer(clock, box)
  })
  own_scope.with_scope(fn() {
    let data = @core.Atom::new(rt, clock.now_ms())
    let id_ref : Ref[TimerId?] = Ref(None)
    let tid = clock.set_interval(interval_ms, fn() {
      if !box.alive {
        return
      }
      match (box.timer_id, id_ref.val) {
        (Some(cur), Some(expected)) => if cur != expected { return }
        _ => return
      }
      data.set(clock.now_ms())
    })
    id_ref.val = Some(tid)
    if box.alive {
      box.timer_id = Some(tid)
    } else {
      clock.cancel_timer(tid)
    }
    data
  })
}

///|
/// Idempotently disposes this `RxTime`, cancelling any pending timer and
/// releasing all owned reactive nodes (`OwnerScope`, result `Atom`, and
/// internal `autorun`).
pub fn RxTime::dispose(self : RxTime) -> Unit {
  match self.state {
    Unresolved => self.state = Disposed
    Resolved(own_scope, _) => own_scope.dispose()
    Disposed => ()
  }
}

///|
/// Alias of `RxTime::dispose` matching the original `data0` API name.
pub fn RxTime::destroy(self : RxTime) -> Unit {
  self.dispose()
}

///|
/// Returns `true` if this `RxTime` has been resolved via `resolve`, `gt*`,
/// `lt*`, `eq*`, or `subscribe`.
pub fn RxTime::is_resolved(self : RxTime) -> Bool {
  match self.state {
    Resolved(_, _) => true
    Unresolved | Disposed => false
  }
}

///|
/// Returns `true` if this `RxTime` has not been disposed (either directly or
/// via its owning `OwnerScope`).
pub fn RxTime::is_alive(self : RxTime) -> Bool {
  match self.state {
    Unresolved => true
    Resolved(own_scope, box) => box.alive && own_scope.is_alive()
    Disposed => false
  }
}
