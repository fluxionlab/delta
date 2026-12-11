///|
const MAX_FLUSH_WAVES : Int32 = 10000

///|
const KIND_ATOM : Int32 = 0

///|
const KIND_COMPUTED : Int32 = 1

///|
const KIND_CUSTOM : Int32 = 2

///|
const STATE_CLEAN : Int32 = 0

///|
const STATE_CHECK : Int32 = 1

///|
const STATE_DIRTY : Int32 = 2

///|
const LAZY_SCOPE_NONE : Int32 = 0

///|
const LAZY_SCOPE_EFFECT : Int32 = 1

///|
const LAZY_SCOPE_DETACHED : Int32 = 2

///|
const EFFECT_NOTIFY_AUTORUN : Int32 = 1

///|
const EFFECT_NOTIFY_AUTORUN_LAZY : Int32 = 2

///|
const SCOPE_FLAG_ALIVE : Int32 = 1

///|
const SCOPE_FLAG_DISPOSING : Int32 = 2

///|
const SCOPE_FLAG_HAS_COMPUTED : Int32 = 4

///|
const SCOPE_FLAG_EVAL_OWNER_EFFECT : Int32 = 8

///|
const SIG_FLAG_ALIVE : Int32 = 1

///|
const SIG_FLAG_DISPOSING : Int32 = 2

///|
const SIG_FLAG_DIRTY_QUEUED : Int32 = 4

///|
const SIG_FLAG_SUB0_EFFECT : Int32 = 8

///|
const SIG_KIND_SHIFT : Int32 = 4

///|
const SIG_KIND_MASK : Int32 = 0x30

///|
const SIG_KIND_ATOM_BITS : Int32 = 0

///|
const SIG_KIND_COMPUTED_BITS : Int32 = 16

///|
const SIG_KIND_CUSTOM_BITS : Int32 = 32

///|
const COMP_STATE_MASK : Int32 = 3

///|
const COMP_FLAG_IN_WAVE : Int32 = 4

///|
const COMP_FLAG_WAVE_DONE : Int32 = 8

///|
const COMP_FLAG_SCHEDULED : Int32 = 16

///|
const COMP_FLAG_EVALUATING : Int32 = 32

///|
const COMP_FLAG_PENDING_RERUN : Int32 = 64

///|
const EFF_FLAG_ALIVE : Int32 = 1

///|
const EFF_FLAG_DISPOSING : Int32 = 2

///|
const EFF_FLAG_DIRTY : Int32 = 4

///|
const EFF_FLAG_IN_WAVE : Int32 = 8

///|
const EFF_FLAG_SCHEDULED : Int32 = 16

///|
const EFF_FLAG_PENDING_DISPOSE : Int32 = 32

///|
const EFF_FLAG_RUNNING : Int32 = 64

///|
const EFF_FLAG_PENDING_RERUN : Int32 = 128

///|
const EFF_NOTIFY_SHIFT : Int32 = 8

///|
const EFF_NOTIFY_MASK : Int32 = 0x300

///|
priv struct ScopeSlot {
  mut flags : Int32
  mut gen : Int32
  mut parent_idx : Int32
  mut parent_gen : Int32
  mut parent_pos : Int32
  mut eval_owner_idx : Int32
  mut eval_owner_gen : Int32
  mut depth : Int32
  mut item_count : Int32
  mut sig0_idx : Int32
  mut sig0_gen : Int32
  mut eff0_idx : Int32
  mut eff0_gen : Int32
  mut children : Array[Int32]?
  mut cleanups : Array[() -> Unit]?
  mut owned_signals : Array[Int32]?
  mut owned_effects : Array[Int32]?
}

///|
fn ScopeSlot::is_alive(self : ScopeSlot) -> Bool {
  (self.flags & SCOPE_FLAG_ALIVE) != 0
}

///|
fn ScopeSlot::is_disposing(self : ScopeSlot) -> Bool {
  (self.flags & SCOPE_FLAG_DISPOSING) != 0
}

///|
fn ScopeSlot::has_children(self : ScopeSlot) -> Bool {
  match self.children {
    Some(arr) => arr.length() > 0
    None => false
  }
}

///|
fn ScopeSlot::has_cleanups(self : ScopeSlot) -> Bool {
  match self.cleanups {
    Some(arr) => arr.length() > 0
    None => false
  }
}

///|
fn ScopeSlot::has_owned_effects(self : ScopeSlot) -> Bool {
  self.eff0_idx != -1
}

///|
fn ScopeSlot::is_empty(self : ScopeSlot) -> Bool {
  self.item_count == 0
}

///|
fn ScopeSlot::push_child_raw(
  self : ScopeSlot,
  child_idx : Int32,
  child_gen : Int32,
) -> Int32 {
  self.item_count += 1
  match self.children {
    Some(arr) => {
      let pos = arr.length() >> 1
      arr.push(child_idx)
      arr.push(child_gen)
      pos
    }
    None => {
      self.children = Some([child_idx, child_gen])
      0
    }
  }
}

///|
fn ScopeSlot::push_cleanup(self : ScopeSlot, cb : () -> Unit) -> Unit {
  self.item_count += 1
  match self.cleanups {
    Some(arr) => arr.push(cb)
    None => self.cleanups = Some([cb])
  }
}

///|
fn ScopeSlot::push_owned_signal_raw(
  self : ScopeSlot,
  sig_idx : Int32,
  sig_gen : Int32,
) -> Int32 {
  self.item_count += 1
  if self.sig0_idx == -1 {
    self.sig0_idx = sig_idx
    self.sig0_gen = sig_gen
    return 0
  }
  if self.sig0_idx >= 0 {
    let arr : Array[Int32] = match self.owned_signals {
      Some(a) => a
      None => {
        let a : Array[Int32] = Array(capacity=8)
        self.owned_signals = Some(a)
        a
      }
    }
    arr.push(self.sig0_idx)
    arr.push(self.sig0_gen)
    arr.push(sig_idx)
    arr.push(sig_gen)
    self.sig0_idx = -2
    return 1
  }
  let arr = self.owned_signals.unwrap()
  let pos = arr.length() >> 1
  arr.push(sig_idx)
  arr.push(sig_gen)
  pos
}

///|
fn ScopeSlot::push_owned_effect_raw(
  self : ScopeSlot,
  eff_idx : Int32,
  eff_gen : Int32,
) -> Int32 {
  self.item_count += 1
  if self.eff0_idx == -1 {
    self.eff0_idx = eff_idx
    self.eff0_gen = eff_gen
    return 0
  }
  if self.eff0_idx >= 0 {
    let arr : Array[Int32] = match self.owned_effects {
      Some(a) => a
      None => {
        let a : Array[Int32] = Array(capacity=8)
        self.owned_effects = Some(a)
        a
      }
    }
    arr.push(self.eff0_idx)
    arr.push(self.eff0_gen)
    arr.push(eff_idx)
    arr.push(eff_gen)
    self.eff0_idx = -2
    return 1
  }
  let arr = self.owned_effects.unwrap()
  let pos = arr.length() >> 1
  arr.push(eff_idx)
  arr.push(eff_gen)
  pos
}

///|
priv struct ComputedData {
  mut dep_len : Int32
  mut dep0_index : Int32
  mut dep0_gen : Int32
  mut dep0_sub_pos : Int32
  mut dep_buf : Array[Int32]?
  mut eval_scope : ScopeId?
  mut eval_fn : (() -> Bool)?
  mut scheduler : &Scheduler?
  mut cflags : Int32
  mut dirty_in_degree : Int32
  mut wave_children : Array[Int32]?
  mut wave_child_mark : Int32
  mut in_eval_stack : Int32
  mut scheduled_epoch : Int32
  mut last_eval_seq : Int32
}

///|
fn ComputedData::state(self : ComputedData) -> Int32 {
  self.cflags & COMP_STATE_MASK
}

///|
fn ComputedData::set_state(self : ComputedData, s : Int32) -> Unit {
  self.cflags = (self.cflags & COMP_STATE_MASK.lnot()) | (s & COMP_STATE_MASK)
}

///|
fn ComputedData::in_wave(self : ComputedData) -> Bool {
  (self.cflags & COMP_FLAG_IN_WAVE) != 0
}

///|
fn ComputedData::wave_done(self : ComputedData) -> Bool {
  (self.cflags & COMP_FLAG_WAVE_DONE) != 0
}

///|
fn ComputedData::scheduled(self : ComputedData) -> Bool {
  (self.cflags & COMP_FLAG_SCHEDULED) != 0
}

///|
fn ComputedData::evaluating(self : ComputedData) -> Bool {
  (self.cflags & COMP_FLAG_EVALUATING) != 0
}

///|
fn ComputedData::pending_rerun(self : ComputedData) -> Bool {
  (self.cflags & COMP_FLAG_PENDING_RERUN) != 0
}

///|
fn ComputedData::push_dep_raw(
  self : ComputedData,
  sig_idx : Int32,
  sig_gen : Int32,
  sub_pos : Int32,
) -> Int32 {
  let dlen = self.dep_len
  if dlen == 0 {
    self.dep0_index = sig_idx
    self.dep0_gen = sig_gen
    self.dep0_sub_pos = sub_pos
    self.dep_len = 1
    return 0
  }
  if dlen == 1 {
    let buf : Array[Int32] = match self.dep_buf {
      Some(a) => a
      None => {
        let a : Array[Int32] = Array(capacity=12)
        self.dep_buf = Some(a)
        a
      }
    }
    buf.push(self.dep0_index)
    buf.push(self.dep0_gen)
    buf.push(self.dep0_sub_pos)
    buf.push(sig_idx)
    buf.push(sig_gen)
    buf.push(sub_pos)
    self.dep_len = 2
    return 1
  }
  let buf = self.dep_buf.unwrap()
  buf.push(sig_idx)
  buf.push(sig_gen)
  buf.push(sub_pos)
  self.dep_len = dlen + 1
  dlen
}

///|
fn ComputedData::push_wave_child_raw(
  self : ComputedData,
  cidx : Int32,
  cgen : Int32,
) -> Unit {
  match self.wave_children {
    Some(wc) => {
      wc.push(cidx)
      wc.push(cgen)
    }
    None => self.wave_children = Some([cidx, cgen])
  }
}

///|
fn ComputedData::clear_wave_children(self : ComputedData) -> Unit {
  match self.wave_children {
    Some(wc) => wc.clear()
    None => ()
  }
}

///|
fn ComputedData::is_currently_scheduled(self : ComputedData) -> Bool {
  if !self.scheduled() {
    return false
  }
  match self.scheduler {
    Some(sched) => self.scheduled_epoch == sched.epoch()
    None => false
  }
}

///|
priv struct SignalSlot {
  mut flags : Int32
  mut gen : Int32
  mut owner_idx : Int32
  mut owner_pos : Int32
  mut sub_len : Int32
  mut sub0_index : Int32
  mut sub0_gen : Int32
  mut sub0_dep_pos : Int32
  mut sub_buf : Array[Int32]?
  mut comp_sub_count : Int32
  mut last_notify_seq : Int32
  mut dep_mark : Int32
  mut comp : ComputedData?
}

///|
fn SignalSlot::is_alive(self : SignalSlot) -> Bool {
  (self.flags & SIG_FLAG_ALIVE) != 0
}

///|
fn SignalSlot::is_disposing(self : SignalSlot) -> Bool {
  (self.flags & SIG_FLAG_DISPOSING) != 0
}

///|
fn SignalSlot::dirty_queued(self : SignalSlot) -> Bool {
  (self.flags & SIG_FLAG_DIRTY_QUEUED) != 0
}

///|
fn SignalSlot::kind(self : SignalSlot) -> Int32 {
  (self.flags & SIG_KIND_MASK) >> SIG_KIND_SHIFT
}

///|
fn SignalSlot::push_sub_raw(
  self : SignalSlot,
  sub_kind : Int32,
  sub_index : Int32,
  sub_gen : Int32,
  dep_pos : Int32,
) -> Int32 {
  let slen = self.sub_len
  if slen == 0 {
    self.sub0_index = sub_index
    self.sub0_gen = sub_gen
    self.sub0_dep_pos = dep_pos
    if sub_kind == SUBSCRIBER_KIND_EFFECT {
      self.flags = self.flags | SIG_FLAG_SUB0_EFFECT
    } else {
      self.flags = self.flags & SIG_FLAG_SUB0_EFFECT.lnot()
    }
    self.sub_len = 1
    return 0
  }
  if slen == 1 {
    let buf : Array[Int32] = match self.sub_buf {
      Some(a) => a
      None => {
        let a : Array[Int32] = Array(capacity=12)
        self.sub_buf = Some(a)
        a
      }
    }
    let enc0 = if (self.flags & SIG_FLAG_SUB0_EFFECT) != 0 {
      -1 - self.sub0_index
    } else {
      self.sub0_index
    }
    buf.push(enc0)
    buf.push(self.sub0_gen)
    buf.push(self.sub0_dep_pos)
    let enc1 = if sub_kind == SUBSCRIBER_KIND_EFFECT {
      -1 - sub_index
    } else {
      sub_index
    }
    buf.push(enc1)
    buf.push(sub_gen)
    buf.push(dep_pos)
    self.sub_len = 2
    return 1
  }
  let buf = self.sub_buf.unwrap()
  let enc = if sub_kind == SUBSCRIBER_KIND_EFFECT {
    -1 - sub_index
  } else {
    sub_index
  }
  buf.push(enc)
  buf.push(sub_gen)
  buf.push(dep_pos)
  self.sub_len = slen + 1
  slen
}

///|
priv struct EffectSlot {
  mut flags : Int32
  mut gen : Int32
  mut owner_idx : Int32
  mut owner_pos : Int32
  mut owner_depth : Int32
  mut dep_len : Int32
  mut dep0_index : Int32
  mut dep0_gen : Int32
  mut dep0_sub_pos : Int32
  mut dep_buf : Array[Int32]?
  mut eval_scope : ScopeId?
  mut on_notify : (() -> Unit)?
  mut scheduler : &Scheduler?
  mut scheduled_epoch : Int32
  mut creation_seq : Int32
  mut last_eval_seq : Int32
}

///|
fn EffectSlot::is_alive(self : EffectSlot) -> Bool {
  (self.flags & EFF_FLAG_ALIVE) != 0
}

///|
fn EffectSlot::is_disposing(self : EffectSlot) -> Bool {
  (self.flags & EFF_FLAG_DISPOSING) != 0
}

///|
fn EffectSlot::dirty(self : EffectSlot) -> Bool {
  (self.flags & EFF_FLAG_DIRTY) != 0
}

///|
fn EffectSlot::in_wave(self : EffectSlot) -> Bool {
  (self.flags & EFF_FLAG_IN_WAVE) != 0
}

///|
fn EffectSlot::scheduled(self : EffectSlot) -> Bool {
  (self.flags & EFF_FLAG_SCHEDULED) != 0
}

///|
fn EffectSlot::pending_dispose(self : EffectSlot) -> Bool {
  (self.flags & EFF_FLAG_PENDING_DISPOSE) != 0
}

///|
fn EffectSlot::running(self : EffectSlot) -> Bool {
  (self.flags & EFF_FLAG_RUNNING) != 0
}

///|
fn EffectSlot::pending_rerun(self : EffectSlot) -> Bool {
  (self.flags & EFF_FLAG_PENDING_RERUN) != 0
}

///|
fn EffectSlot::set_notify_kind(self : EffectSlot, kind : Int32) -> Unit {
  self.flags = (self.flags & EFF_NOTIFY_MASK.lnot()) |
    ((kind << EFF_NOTIFY_SHIFT) & EFF_NOTIFY_MASK)
}

///|
fn EffectSlot::push_dep_raw(
  self : EffectSlot,
  sig_idx : Int32,
  sig_gen : Int32,
  sub_pos : Int32,
) -> Int32 {
  let dlen = self.dep_len
  if dlen == 0 {
    self.dep0_index = sig_idx
    self.dep0_gen = sig_gen
    self.dep0_sub_pos = sub_pos
    self.dep_len = 1
    return 0
  }
  if dlen == 1 {
    let buf : Array[Int32] = match self.dep_buf {
      Some(a) => a
      None => {
        let a : Array[Int32] = Array(capacity=12)
        self.dep_buf = Some(a)
        a
      }
    }
    buf.push(self.dep0_index)
    buf.push(self.dep0_gen)
    buf.push(self.dep0_sub_pos)
    buf.push(sig_idx)
    buf.push(sig_gen)
    buf.push(sub_pos)
    self.dep_len = 2
    return 1
  }
  let buf = self.dep_buf.unwrap()
  buf.push(sig_idx)
  buf.push(sig_gen)
  buf.push(sub_pos)
  self.dep_len = dlen + 1
  dlen
}

///|
fn EffectSlot::is_currently_scheduled(self : EffectSlot) -> Bool {
  if !self.scheduled() {
    return false
  }
  match self.scheduler {
    Some(sched) => self.scheduled_epoch == sched.epoch()
    None => false
  }
}

///|
let empty_signal_ids : Array[SignalId] = []

///|
let empty_i32_arr : Array[Int32] = []

///|
let noop_cleanup : () -> Unit = fn() { () }

///|
priv struct ScopeFrame {
  mut scope : ScopeId?
  mut paused : Int32
  mut lazy_mode : Int32
  mut lazy_idx : Int32
  mut lazy_gen : Int32
}

///|
priv struct FastTrackState {
  mut sub_kind : Int32
  mut sub_index : Int32
  mut sub_gen : Int32
  mut old_dep_len : Int32
  mut old_dep0_index : Int32
  mut old_dep0_gen : Int32
  mut old_deps : Array[Int32]
  mut match_pos : Int32
  mut has_new_deps : Bool
  mut new_deps_buf : Array[Int32]
  mut dep_epoch : Int32
}

///|
priv struct ProbeState {
  mut out : Array[SignalId]
}

///|
priv enum TrackingEntry {
  Untracked
  Fast(FastTrackState)
  Probe(ProbeState)
}

///|
/// Cycle-free Arena-backed reactive runtime.
///
/// All reactive graph nodes (`ScopeSlot`, `SignalSlot`, `EffectSlot`) and
/// dependency edges are stored in generational SlotMap arrays addressed solely
/// by `#valtype` integer handles (`ScopeId`, `SignalId`, `EffectId`,
/// `SubscriberId`). Disposing any node deterministically clears closures and
/// adjacency arrays, increments the slot generation, and recycles the index.
pub struct Runtime {
  priv scopes : Array[ScopeSlot]
  priv free_scopes : Array[Int32]
  priv signals : Array[SignalSlot]
  priv free_signals : Array[Int32]
  priv effects : Array[EffectSlot]
  priv free_effects : Array[Int32]
  priv scope_stack : Array[ScopeFrame]
  priv tracking_stack : Array[TrackingEntry]
  priv eval_stack : Array[Int32]
  priv mut pending_dirty_roots : Array[Int32]
  priv active_ready_queue : Array[Int32]
  priv active_scheduled_queue : Array[Int32]
  priv mut active_wave_effects : Array[Int32]
  priv mut active_wave_effect_gens : Array[Int32]
  priv mut wave_roots : Array[Int32]
  priv wave_computeds : Array[Int32]
  priv mark_queue : Array[Int32]
  priv mut dirty_effects_buf : Array[Int32]
  priv mut dirty_effect_gens_buf : Array[Int32]
  priv fast_entry_pool : Array[TrackingEntry]
  priv probe_entry_pool : Array[TrackingEntry]
  priv scope_frame_pool : Array[ScopeFrame]
  priv chain_idx_buf : Array[Int32]
  priv chain_gen_buf : Array[Int32]
  priv mut dep_epoch : Int32
  priv mut wave_mark_epoch : Int32
  priv mut flushing : Bool
  priv mut batch_depth : Int32
  priv mut tx_seq : Int32
  priv mut next_effect_seq : Int32
  priv mut active_scopes : Int32
  priv mut active_atoms : Int32
  priv mut active_computeds : Int32
  priv mut active_custom_signals : Int32
  priv mut active_effects : Int32
  priv mut active_edges : Int32
  priv mut created_scopes : Int32
  priv mut created_atoms : Int32
  priv mut created_computeds : Int32
  priv mut created_custom_signals : Int32
  priv mut created_effects : Int32
  priv mut created_edges : Int32
  priv released_scopes : Array[Int32]
  priv scope_tombstone : ScopeSlot
  priv mut scope_gen_floor : Int32
  priv released_signals : Array[Int32]
  priv signal_tombstone : SignalSlot
  priv mut signal_gen_floor : Int32
  priv released_effects : Array[Int32]
  priv effect_tombstone : EffectSlot
  priv mut effect_gen_floor : Int32
  priv mut trim_pending : Bool
  priv mut dispose_depth : Int32
}

///|
/// Creates a fresh empty `Runtime` with all live diagnostic counters at `0`.
pub fn Runtime::new() -> Runtime {
  {
    scopes: [],
    free_scopes: [],
    released_scopes: [],
    scope_tombstone: new_scope_tombstone(),
    scope_gen_floor: 1,
    signals: [],
    free_signals: [],
    released_signals: [],
    signal_tombstone: new_signal_tombstone(),
    signal_gen_floor: 1,
    effects: [],
    free_effects: [],
    released_effects: [],
    effect_tombstone: new_effect_tombstone(),
    effect_gen_floor: 1,
    trim_pending: false,
    dispose_depth: 0,
    scope_stack: [],
    tracking_stack: [],
    eval_stack: [],
    pending_dirty_roots: [],
    active_ready_queue: [],
    active_scheduled_queue: [],
    active_wave_effects: [],
    active_wave_effect_gens: [],
    wave_roots: [],
    wave_computeds: [],
    mark_queue: [],
    dirty_effects_buf: [],
    dirty_effect_gens_buf: [],
    fast_entry_pool: [],
    probe_entry_pool: [],
    scope_frame_pool: [],
    chain_idx_buf: [],
    chain_gen_buf: [],
    dep_epoch: 0,
    wave_mark_epoch: 0,
    flushing: false,
    batch_depth: 0,
    tx_seq: 0,
    next_effect_seq: 0,
    active_scopes: 0,
    active_atoms: 0,
    active_computeds: 0,
    active_custom_signals: 0,
    active_effects: 0,
    active_edges: 0,
    created_scopes: 0,
    created_atoms: 0,
    created_computeds: 0,
    created_custom_signals: 0,
    created_effects: 0,
    created_edges: 0,
  }
}

///|
/// Returns a point-in-time `RetainedDiagnostics` snapshot in O(1).
pub fn Runtime::diagnostics(self : Runtime) -> RetainedDiagnostics {
  {
    active_scopes: self.active_scopes,
    active_atoms: self.active_atoms,
    active_computeds: self.active_computeds,
    active_custom_signals: self.active_custom_signals,
    active_effects: self.active_effects,
    active_edges: self.active_edges,
    created_scopes: self.created_scopes,
    created_atoms: self.created_atoms,
    created_computeds: self.created_computeds,
    created_custom_signals: self.created_custom_signals,
    created_effects: self.created_effects,
    created_edges: self.created_edges,
  }
}

///|
/// Returns `true` if `id` refers to a live `ScopeSlot` of matching generation.
pub fn Runtime::is_scope_alive(self : Runtime, id : ScopeId) -> Bool {
  if id.index < 0 || id.index >= self.scopes.length() {
    return false
  }
  let slot = self.scopes[id.index]
  slot.is_alive() && slot.gen == id.gen
}

///|
/// Returns `true` if `id` refers to a live `SignalSlot` of matching generation.
pub fn Runtime::is_signal_alive(self : Runtime, id : SignalId) -> Bool {
  if id.index < 0 || id.index >= self.signals.length() {
    return false
  }
  let slot = self.signals[id.index]
  slot.is_alive() && slot.gen == id.gen
}

///|
/// Returns `true` if `id` refers to a live `EffectSlot` of matching generation.
pub fn Runtime::is_effect_alive(self : Runtime, id : EffectId) -> Bool {
  if id.index < 0 || id.index >= self.effects.length() {
    return false
  }
  let slot = self.effects[id.index]
  slot.is_alive() && slot.gen == id.gen
}

///|
/// Returns `true` if `id` refers to a live `ScopeSlot` that is not currently
/// being torn down as part of a disposing scope subtree.
fn Runtime::is_scope_active(self : Runtime, id : ScopeId) -> Bool {
  self.is_scope_alive(id) && !self.scopes[id.index].is_disposing()
}

///|
/// Returns `true` if `id` refers to a live `SignalSlot` that is not currently
/// being torn down as part of a disposing scope subtree.
fn Runtime::is_signal_active(self : Runtime, id : SignalId) -> Bool {
  self.is_signal_alive(id) && !self.signals[id.index].is_disposing()
}

///|
/// Returns `true` if `id` refers to a live `EffectSlot` that is not currently
/// being torn down as part of a disposing scope subtree.
fn Runtime::is_effect_active(self : Runtime, id : EffectId) -> Bool {
  self.is_effect_alive(id) && !self.effects[id.index].is_disposing()
}

///|
/// Returns `true` while executing inside an active `batch` session.
pub fn Runtime::in_batch(self : Runtime) -> Bool {
  self.batch_depth > 0
}

///|
/// Returns `true` while executing inside an active dependency tracking frame
/// (and not paused by `untrack`).
pub fn Runtime::is_tracking(self : Runtime) -> Bool {
  let len = self.tracking_stack.length()
  if len == 0 {
    return false
  }
  match self.tracking_stack[len - 1] {
    Fast(_) | Probe(_) => true
    Untracked => false
  }
}

///|
/// Returns `true` if `id` is a live signal with at least one current subscriber.
pub fn Runtime::has_subscribers(self : Runtime, id : SignalId) -> Bool {
  let idx = id.index
  if idx < 0 || idx >= self.signals.length() {
    return false
  }
  let slot = self.signals[idx]
  slot.is_alive() && slot.gen == id.gen && slot.sub_len > 0
}

///|
/// Returns `true` if `id` refers to a live scope with no child scopes, owned
/// signals, owned effects, or cleanup callbacks.
pub fn Runtime::is_scope_empty(self : Runtime, id : ScopeId) -> Bool {
  let idx = id.index
  if idx < 0 || idx >= self.scopes.length() {
    return true
  }
  let sc = self.scopes[idx]
  !sc.is_alive() || sc.gen != id.gen || sc.is_empty()
}

///|
/// Low-level zero-closure batch entry; must be paired with `exit_batch`.
pub fn Runtime::enter_batch(self : Runtime) -> Unit {
  self.batch_depth += 1
}

///|
/// Low-level zero-closure batch exit; flushes when outermost batch closes.
pub fn Runtime::exit_batch(self : Runtime) -> Unit {
  self.batch_depth -= 1
  if self.batch_depth == 0 &&
    !self.flushing &&
    self.pending_dirty_roots.length() > 0 {
    self.flush()
  }
  if self.trim_pending {
    self.maybe_trim()
  }
}

///|
/// Low-level zero-closure untrack entry; must be paired with `exit_untrack`.
pub fn Runtime::enter_untrack(self : Runtime) -> Unit {
  self.tracking_stack.push(Untracked)
}

///|
/// Low-level zero-closure untrack exit.
pub fn Runtime::exit_untrack(self : Runtime) -> Unit {
  ignore(self.tracking_stack.pop())
}

///|
/// Low-level zero-closure scope push; must be paired with `exit_scope`.
pub fn Runtime::enter_scope(self : Runtime, scope : OwnerScope) -> Unit {
  if !physical_equal(self, scope.rt) {
    abort("OwnerScope belongs to a different Runtime")
  }
  self.push_scope_frame(Some(scope.id))
}

///|
/// Low-level zero-closure scope pop.
pub fn Runtime::exit_scope(self : Runtime) -> Unit {
  self.pop_scope_frame()
}

///|
/// Low-level zero-closure detached-owner push; must be paired with
/// `exit_without_owner`.
pub fn Runtime::enter_without_owner(self : Runtime) -> Unit {
  self.push_scope_frame(None)
}

///|
/// Low-level zero-closure detached-owner pop.
pub fn Runtime::exit_without_owner(self : Runtime) -> Unit {
  self.pop_scope_frame()
}

///|
/// Low-level dependency probe: pushes a probe frame onto `tracking_stack`.
/// Must be paired with `exit_dep_probe`.
pub fn Runtime::enter_dep_probe(self : Runtime, out : Array[SignalId]) -> Unit {
  match self.probe_entry_pool.pop() {
    Some(entry) =>
      match entry {
        Probe(ps) => {
          ps.out = out
          self.tracking_stack.push(entry)
        }
        _ => self.tracking_stack.push(Probe({ out, }))
      }
    None => self.tracking_stack.push(Probe({ out, }))
  }
}

///|
/// Low-level dependency probe exit.
pub fn Runtime::exit_dep_probe(self : Runtime) -> Unit {
  match self.tracking_stack.pop() {
    Some(entry) =>
      match entry {
        Probe(ps) => {
          ps.out = empty_signal_ids
          self.probe_entry_pool.push(entry)
        }
        _ => ()
      }
    None => ()
  }
}

///|
/// Low-level zero-allocation lazy scope entry; must be paired with
/// `exit_lazy_scope`. Defers allocating a detached `ScopeSlot` until code inside
/// actually accesses `current_scope()`, registers an `on_cleanup`, or creates
/// a child scope/signal/effect (while not paused).
pub fn Runtime::enter_lazy_scope(self : Runtime) -> Unit {
  self.push_lazy_scope_frame(LAZY_SCOPE_DETACHED, -1, 0)
}

///|
/// Low-level lazy scope exit paired with `enter_lazy_scope`. Returns
/// `Some(scope)` if a detached `OwnerScope` was materialized on demand during
/// the block, or `None` if zero owned resources or cleanups were registered
/// (zero `ScopeSlot` allocation).
pub fn Runtime::exit_lazy_scope(self : Runtime) -> OwnerScope? {
  match self.scope_stack.pop() {
    Some(f) => {
      let res : OwnerScope? = match f.scope {
        Some(sid) => Some({ rt: self, id: sid, })
        None => None
      }
      f.scope = None
      f.paused = 0
      f.lazy_mode = LAZY_SCOPE_NONE
      f.lazy_idx = -1
      f.lazy_gen = 0
      self.scope_frame_pool.push(f)
      res
    }
    None => None
  }
}

///|
fn Runtime::adopt_initial_eval_scope(
  self : Runtime,
  eff_id : EffectId,
  sc_id : ScopeId,
) -> Unit {
  if !self.is_scope_active(sc_id) {
    return
  }
  let sslot = self.scopes[sc_id.index]
  if sslot.is_empty() {
    self.dispose_empty_scope_slot(sc_id, sslot)
    return
  }
  self.detach_scope_from_parent(sslot)
  sslot.flags = sslot.flags | SCOPE_FLAG_EVAL_OWNER_EFFECT
  sslot.eval_owner_idx = eff_id.index
  sslot.eval_owner_gen = eff_id.gen
  let owner_depth = self.effects[eff_id.index].owner_depth
  sslot.depth = if owner_depth >= 0 { owner_depth + 1 } else { 0 }
  self.effects[eff_id.index].eval_scope = Some(sc_id)
}

///|
fn Runtime::attach_initial_effect_deps(
  self : Runtime,
  id : EffectId,
  eff_slot : EffectSlot,
  initial_deps : Array[SignalId],
) -> Unit {
  let dlen = initial_deps.length()
  if dlen == 0 {
    return
  }
  if dlen == 1 {
    let sig_id = initial_deps[0]
    let sidx = sig_id.index
    if sidx >= 0 && sidx < self.signals.length() {
      let sig_slot = self.signals[sidx]
      if sig_slot.is_alive() && sig_slot.gen == sig_id.gen {
        let sub_pos = if sig_slot.sub_len == 0 {
          sig_slot.flags = sig_slot.flags | SIG_FLAG_SUB0_EFFECT
          sig_slot.sub0_index = id.index
          sig_slot.sub0_gen = id.gen
          sig_slot.sub0_dep_pos = 0
          sig_slot.sub_len = 1
          0
        } else {
          sig_slot.push_sub_raw(SUBSCRIBER_KIND_EFFECT, id.index, id.gen, 0)
        }
        eff_slot.dep0_index = sidx
        eff_slot.dep0_gen = sig_id.gen
        eff_slot.dep0_sub_pos = sub_pos
        eff_slot.dep_len = 1
        self.active_edges += 1
        self.created_edges += 1
      }
    }
    return
  }
  let epoch = self.next_dep_epoch()
  for i = 0; i < dlen; i = i + 1 {
    let sig_id = initial_deps[i]
    let sidx = sig_id.index
    if sidx >= 0 && sidx < self.signals.length() {
      let sig_slot = self.signals[sidx]
      if sig_slot.is_alive() &&
        sig_slot.gen == sig_id.gen &&
        sig_slot.dep_mark != epoch {
        sig_slot.dep_mark = epoch
        self.add_eff_edge_unchecked_raw(
          sig_slot,
          sidx,
          sig_id.gen,
          eff_slot,
          id.index,
          id.gen,
        )
      }
    }
  }
}

///|
/// Creates a tracked plain `autorun` effect seeded with an already-collected
/// list of initial dependencies `initial_deps` without re-running `on_rerun`
/// immediately. Uses lazy `eval_scope` materialization on reruns and
/// immediately recycles any empty `initial_eval_scope`, avoiding `ScopeSlot`
/// allocation & disposal overhead when no cleanups or owned children exist.
pub fn Runtime::attach_probed_autorun_plain(
  self : Runtime,
  scheduler? : &Scheduler,
  initial_eval_scope? : OwnerScope,
  initial_deps : Array[SignalId],
  on_rerun : () -> Unit,
) -> EffectHandle {
  let id = self.alloc_effect(scheduler, Some(on_rerun))
  let eff_slot = self.effects[id.index]
  eff_slot.set_notify_kind(EFFECT_NOTIFY_AUTORUN_LAZY)
  match initial_eval_scope {
    Some(sc) => self.adopt_initial_eval_scope(id, sc.id)
    None => ()
  }
  self.attach_initial_effect_deps(id, eff_slot, initial_deps)
  { rt: self, id, }
}

///|
/// Creates a tracked `autorun` effect seeded with an already-collected list of
/// initial dependencies `initial_deps` without re-running `on_rerun` immediately.
/// If `initial_eval_scope` is provided and non-empty, transfers it from a normal
/// child scope into the new effect's single-owner `eval_scope` so any
/// `on_cleanup` or child resources registered during the initial probe run clean
/// up identically to a regular `autorun` on the next re-run; if empty, recycles
/// it immediately.
pub fn Runtime::attach_probed_autorun(
  self : Runtime,
  scheduler? : &Scheduler,
  initial_eval_scope? : OwnerScope,
  initial_deps : Array[SignalId],
  on_rerun : (TrackContext) -> Unit,
) -> EffectHandle {
  let id = self.alloc_effect(scheduler, None)
  let eff_slot = self.effects[id.index]
  let body = fn(ctx : TrackContext) -> Bool {
    on_rerun(ctx)
    false
  }
  eff_slot.on_notify = Some(fn() { self.run_tracked_effect(id, body) })
  match initial_eval_scope {
    Some(sc) => self.adopt_initial_eval_scope(id, sc.id)
    None => ()
  }
  self.attach_initial_effect_deps(id, eff_slot, initial_deps)
  { rt: self, id, }
}

///|
fn Runtime::push_scope_frame(self : Runtime, scope : ScopeId?) -> Unit {
  match self.scope_frame_pool.pop() {
    Some(f) => {
      f.scope = scope
      f.paused = 0
      f.lazy_mode = LAZY_SCOPE_NONE
      f.lazy_idx = -1
      f.lazy_gen = 0
      self.scope_stack.push(f)
    }
    None =>
      self.scope_stack.push({
        scope,
        paused: 0,
        lazy_mode: LAZY_SCOPE_NONE,
        lazy_idx: -1,
        lazy_gen: 0,
      })
  }
}

///|
fn Runtime::push_lazy_scope_frame(
  self : Runtime,
  lazy_mode : Int32,
  lazy_idx : Int32,
  lazy_gen : Int32,
) -> Unit {
  match self.scope_frame_pool.pop() {
    Some(f) => {
      f.scope = None
      f.paused = 0
      f.lazy_mode = lazy_mode
      f.lazy_idx = lazy_idx
      f.lazy_gen = lazy_gen
      self.scope_stack.push(f)
    }
    None =>
      self.scope_stack.push({
        scope: None,
        paused: 0,
        lazy_mode,
        lazy_idx,
        lazy_gen,
      })
  }
}

///|
fn Runtime::pop_scope_frame(self : Runtime) -> Unit {
  match self.scope_stack.pop() {
    Some(f) => {
      f.scope = None
      f.paused = 0
      f.lazy_mode = LAZY_SCOPE_NONE
      f.lazy_idx = -1
      f.lazy_gen = 0
      self.scope_frame_pool.push(f)
    }
    None => ()
  }
}

///|
fn Runtime::next_dep_epoch(self : Runtime) -> Int32 {
  let next = self.dep_epoch + 1
  if next <= 0 {
    for i = 0; i < self.signals.length(); i = i + 1 {
      self.signals[i].dep_mark = 0
    }
    self.dep_epoch = 1
    1
  } else {
    self.dep_epoch = next
    next
  }
}

///|
fn Runtime::next_wave_mark_epoch(self : Runtime) -> Int32 {
  let next = self.wave_mark_epoch + 1
  if next <= 0 {
    for i = 0; i < self.signals.length(); i = i + 1 {
      match self.signals[i].comp {
        Some(c) => c.wave_child_mark = 0
        None => ()
      }
    }
    self.wave_mark_epoch = 1
    1
  } else {
    self.wave_mark_epoch = next
    next
  }
}

///|
fn Runtime::push_fast_track_raw(
  self : Runtime,
  sub_kind : Int32,
  sub_index : Int32,
  sub_gen : Int32,
  old_dep_len : Int32,
  old_dep0_index : Int32,
  old_dep0_gen : Int32,
  old_deps : Array[Int32],
) -> FastTrackState {
  match self.fast_entry_pool.pop() {
    Some(entry) =>
      match entry {
        Fast(st) => {
          st.sub_kind = sub_kind
          st.sub_index = sub_index
          st.sub_gen = sub_gen
          st.old_dep_len = old_dep_len
          st.old_dep0_index = old_dep0_index
          st.old_dep0_gen = old_dep0_gen
          st.old_deps = old_deps
          st.match_pos = 0
          st.has_new_deps = false
          st.dep_epoch = 0
          self.tracking_stack.push(entry)
          st
        }
        _ => {
          let st : FastTrackState = {
            sub_kind,
            sub_index,
            sub_gen,
            old_dep_len,
            old_dep0_index,
            old_dep0_gen,
            old_deps,
            match_pos: 0,
            has_new_deps: false,
            new_deps_buf: [],
            dep_epoch: 0,
          }
          self.tracking_stack.push(Fast(st))
          st
        }
      }
    None => {
      let st : FastTrackState = {
        sub_kind,
        sub_index,
        sub_gen,
        old_dep_len,
        old_dep0_index,
        old_dep0_gen,
        old_deps,
        match_pos: 0,
        has_new_deps: false,
        new_deps_buf: [],
        dep_epoch: 0,
      }
      self.tracking_stack.push(Fast(st))
      st
    }
  }
}

///|
fn Runtime::push_fast_track_signal(
  self : Runtime,
  idx : Int32,
  gen : Int32,
  comp : ComputedData,
) -> FastTrackState {
  let dlen = comp.dep_len
  let old_deps = if dlen >= 2 {
    match comp.dep_buf {
      Some(a) => a
      None => empty_i32_arr
    }
  } else {
    empty_i32_arr
  }
  self.push_fast_track_raw(
    SUBSCRIBER_KIND_COMPUTED,
    idx,
    gen,
    dlen,
    comp.dep0_index,
    comp.dep0_gen,
    old_deps,
  )
}

///|
fn Runtime::push_fast_track_effect(
  self : Runtime,
  idx : Int32,
  gen : Int32,
  slot : EffectSlot,
) -> FastTrackState {
  let dlen = slot.dep_len
  let old_deps = if dlen >= 2 {
    match slot.dep_buf {
      Some(a) => a
      None => empty_i32_arr
    }
  } else {
    empty_i32_arr
  }
  self.push_fast_track_raw(
    SUBSCRIBER_KIND_EFFECT,
    idx,
    gen,
    dlen,
    slot.dep0_index,
    slot.dep0_gen,
    old_deps,
  )
}

///|
fn Runtime::pop_and_finish_fast_track(
  self : Runtime,
  st : FastTrackState,
  commit : Bool,
) -> Unit {
  let popped = self.tracking_stack.pop()
  if commit && (st.has_new_deps || st.match_pos != st.old_dep_len) {
    self.commit_fast_track(st)
  }
  st.has_new_deps = false
  if st.new_deps_buf.capacity() > 128 {
    st.new_deps_buf = []
  } else {
    st.new_deps_buf.clear()
  }
  st.old_deps = empty_i32_arr
  st.old_dep_len = 0
  st.old_dep0_index = -1
  match popped {
    Some(entry) => self.fast_entry_pool.push(entry)
    None => ()
  }
}

///|
/// Runs `f` with dependency tracking temporarily paused (nestable and
/// error-safe via `defer`). Nested `Computed`/`autorun` created inside `f`
/// still push their own active tracking frames normally.
pub fn[T] Runtime::untrack(self : Runtime, f : () -> T raise?) -> T raise? {
  self.tracking_stack.push(Untracked)
  defer ignore(self.tracking_stack.pop())
  f()
}

///|
fn Runtime::needs_scope_isolation(self : Runtime) -> Bool {
  let slen = self.scope_stack.length()
  if slen == 0 {
    return false
  }
  let top = self.scope_stack[slen - 1]
  top.scope is Some(_) || top.lazy_mode != LAZY_SCOPE_NONE
}

///|
/// Unified cross-context isolation boundary (DEF-07): decouples both
/// `tracking_stack` (via `Untracked`) and `scope_stack` (via `scope: None`)
/// from any enclosing caller context while executing propagation waves,
/// deferred scheduler callbacks, teardown cleanups, or on-demand upstream
/// pulls. Restores both stacks deterministically via `defer` even on error.
fn[T] Runtime::with_isolated_context(
  self : Runtime,
  f : () -> T raise?,
) -> T raise? {
  let tlen = self.tracking_stack.length()
  let need_track_iso = tlen > 0 && !(self.tracking_stack[tlen - 1] is Untracked)
  let need_scope_iso = self.needs_scope_isolation()
  if need_track_iso {
    self.tracking_stack.push(Untracked)
  }
  if need_scope_iso {
    self.push_scope_frame(None)
  }
  defer {
    if need_scope_iso {
      self.pop_scope_frame()
    }
    if need_track_iso {
      ignore(self.tracking_stack.pop())
    }
  }
  f()
}

///|
/// Runs `f` inside a transaction batch (arbitrarily nestable and error-safe
/// via `defer`), coalescing all signal updates until the outermost `batch`
/// exits and then flushing pending updates even if `f` raises.
pub fn[T] Runtime::batch(self : Runtime, f : () -> T raise?) -> T raise? {
  self.batch_depth += 1
  defer {
    self.batch_depth -= 1
    if self.batch_depth == 0 &&
      !self.flushing &&
      self.pending_dirty_roots.length() > 0 {
      self.flush()
    }
    if self.trim_pending {
      self.maybe_trim()
    }
  }
  f()
}

///|
fn Runtime::materialize_lazy_scope_frame(
  self : Runtime,
  frame : ScopeFrame,
) -> ScopeId? {
  let mode = frame.lazy_mode
  frame.lazy_mode = LAZY_SCOPE_NONE
  if mode == LAZY_SCOPE_EFFECT {
    let eff_id : EffectId = { index: frame.lazy_idx, gen: frame.lazy_gen, }
    if !self.is_effect_active(eff_id) {
      return None
    }
    let eslot = self.effects[eff_id.index]
    match eslot.eval_scope {
      Some(existing) =>
        if self.is_scope_active(existing) {
          frame.scope = Some(existing)
          Some(existing)
        } else {
          None
        }
      None => {
        let sid = self.alloc_eval_scope(
          SubscriberId::from_effect(eff_id),
          eslot.owner_idx,
        )
        eslot.eval_scope = Some(sid)
        frame.scope = Some(sid)
        Some(sid)
      }
    }
  } else if mode == LAZY_SCOPE_DETACHED {
    let sid = self.alloc_scope(None)
    frame.scope = Some(sid)
    Some(sid)
  } else {
    None
  }
}

///|
/// Returns the currently active live (non-disposing) `ScopeId` on the scope
/// stack, if any. Materializes a lazy scope frame on demand when present.
pub fn Runtime::current_scope(self : Runtime) -> ScopeId? {
  let len = self.scope_stack.length()
  if len == 0 {
    return None
  }
  let frame = self.scope_stack[len - 1]
  match frame.scope {
    Some(id) => if self.is_scope_active(id) { Some(id) } else { None }
    None =>
      if frame.lazy_mode != LAZY_SCOPE_NONE {
        self.materialize_lazy_scope_frame(frame)
      } else {
        None
      }
  }
}

///|
/// Returns the active (live, non-disposing) scope that should collect newly
/// created children, or `None` if there is no active scope or child collection
/// is currently paused. Materializes a lazy scope frame on demand only when
/// collection is not paused.
fn Runtime::active_owner_scope(self : Runtime) -> ScopeId? {
  let len = self.scope_stack.length()
  if len == 0 {
    return None
  }
  let frame = self.scope_stack[len - 1]
  if frame.paused > 0 {
    return None
  }
  match frame.scope {
    Some(id) => if self.is_scope_active(id) { Some(id) } else { None }
    None =>
      if frame.lazy_mode != LAZY_SCOPE_NONE {
        self.materialize_lazy_scope_frame(frame)
      } else {
        None
      }
  }
}

///|
/// Index-only variant of `active_owner_scope` avoiding `ScopeId` boxing on hot
/// `Atom::new` and `alloc_signal` paths. Returns `-1` if no active owner.
fn Runtime::active_owner_scope_idx(self : Runtime) -> Int32 {
  let len = self.scope_stack.length()
  if len == 0 {
    return -1
  }
  let frame = self.scope_stack[len - 1]
  if frame.paused > 0 {
    return -1
  }
  match frame.scope {
    Some(id) =>
      if id.index >= 0 && id.index < self.scopes.length() {
        let s = self.scopes[id.index]
        if (s.flags & (SCOPE_FLAG_ALIVE | SCOPE_FLAG_DISPOSING)) ==
          SCOPE_FLAG_ALIVE &&
          s.gen == id.gen {
          id.index
        } else {
          -1
        }
      } else {
        -1
      }
    None =>
      if frame.lazy_mode != LAZY_SCOPE_NONE {
        match self.materialize_lazy_scope_frame(frame) {
          Some(id) => id.index
          None => -1
        }
      } else {
        -1
      }
  }
}

///|
fn Runtime::alloc_scope(self : Runtime, parent : ScopeId?) -> ScopeId {
  let mut parent_idx : Int32 = -1
  let mut parent_gen : Int32 = 0
  let mut parent_slot : ScopeSlot? = None
  let mut depth : Int32 = 0
  match parent {
    Some(pid) => {
      let pidx = pid.index
      if pidx >= 0 && pidx < self.scopes.length() {
        let pslot = self.scopes[pidx]
        if (pslot.flags & (SCOPE_FLAG_ALIVE | SCOPE_FLAG_DISPOSING)) ==
          SCOPE_FLAG_ALIVE &&
          pslot.gen == pid.gen {
          parent_idx = pidx
          parent_gen = pid.gen
          parent_slot = Some(pslot)
          depth = pslot.depth + 1
        }
      }
    }
    None => ()
  }
  let (id, slot) : (ScopeId, ScopeSlot) = match self.free_scopes.pop() {
    Some(idx) => {
      let s = self.scopes[idx]
      s.flags = SCOPE_FLAG_ALIVE
      s.parent_idx = parent_idx
      s.parent_gen = parent_gen
      s.parent_pos = -1
      s.eval_owner_idx = -1
      s.eval_owner_gen = 0
      s.depth = depth
      s.item_count = 0
      s.sig0_idx = -1
      s.sig0_gen = 0
      s.eff0_idx = -1
      s.eff0_gen = 0
      ({ index: idx, gen: s.gen, }, s)
    }
    None => {
      let gen = self.scope_gen_floor
      let s : ScopeSlot = {
        flags: SCOPE_FLAG_ALIVE,
        gen,
        parent_idx,
        parent_gen,
        parent_pos: -1,
        eval_owner_idx: -1,
        eval_owner_gen: 0,
        depth,
        item_count: 0,
        sig0_idx: -1,
        sig0_gen: 0,
        eff0_idx: -1,
        eff0_gen: 0,
        children: None,
        cleanups: None,
        owned_signals: None,
        owned_effects: None,
      }
      let idx = self.place_new_scope_slot(s)
      ({ index: idx, gen, }, s)
    }
  }
  self.active_scopes += 1
  self.created_scopes += 1
  match parent_slot {
    Some(pslot) => slot.parent_pos = pslot.push_child_raw(id.index, id.gen)
    None => ()
  }
  id
}

///|
/// Allocates an internal evaluation scope exclusively owned by a `Computed`
/// signal or an `Effect` (`eval_owner`). Never attached to any
/// `OwnerScope::children` list so ownership and disposal have a single
/// structural writer.
fn Runtime::alloc_eval_scope(
  self : Runtime,
  eval_owner : SubscriberId,
  owner_idx : Int32,
) -> ScopeId {
  let depth = if owner_idx >= 0 && owner_idx < self.scopes.length() {
    let oslot = self.scopes[owner_idx]
    if (oslot.flags & (SCOPE_FLAG_ALIVE | SCOPE_FLAG_DISPOSING)) ==
      SCOPE_FLAG_ALIVE {
      oslot.depth + 1
    } else {
      0
    }
  } else {
    0
  }
  let eo_flag = if eval_owner.kind == SUBSCRIBER_KIND_EFFECT {
    SCOPE_FLAG_ALIVE | SCOPE_FLAG_EVAL_OWNER_EFFECT
  } else {
    SCOPE_FLAG_ALIVE
  }
  let id : ScopeId = match self.free_scopes.pop() {
    Some(idx) => {
      let slot = self.scopes[idx]
      slot.flags = eo_flag
      slot.parent_idx = -1
      slot.parent_gen = 0
      slot.parent_pos = -1
      slot.eval_owner_idx = eval_owner.index
      slot.eval_owner_gen = eval_owner.gen
      slot.depth = depth
      slot.item_count = 0
      slot.sig0_idx = -1
      slot.sig0_gen = 0
      slot.eff0_idx = -1
      slot.eff0_gen = 0
      { index: idx, gen: slot.gen, }
    }
    None => {
      let gen = self.scope_gen_floor
      let idx = self.place_new_scope_slot({
        flags: eo_flag,
        gen,
        parent_idx: -1,
        parent_gen: 0,
        parent_pos: -1,
        eval_owner_idx: eval_owner.index,
        eval_owner_gen: eval_owner.gen,
        depth,
        item_count: 0,
        sig0_idx: -1,
        sig0_gen: 0,
        eff0_idx: -1,
        eff0_gen: 0,
        children: None,
        cleanups: None,
        owned_signals: None,
        owned_effects: None,
      })
      { index: idx, gen, }
    }
  }
  self.active_scopes += 1
  self.created_scopes += 1
  id
}

///|
/// Recursively marks an entire disposing scope subtree (descendant scopes,
/// owned effects + their `eval_scope` subtrees, owned `Computed` signals +
/// their `eval_scope` subtrees) as `disposing = true` BEFORE any user cleanup
/// callback runs, preventing any cleanup mutation of external signals from
/// resurrecting nodes in teardown.
fn Runtime::mark_subtree_disposing_raw(
  self : Runtime,
  idx : Int32,
  gen : Int32,
) -> Unit {
  if idx < 0 || idx >= self.scopes.length() {
    return
  }
  let slot = self.scopes[idx]
  if !slot.is_alive() || slot.gen != gen || slot.is_disposing() {
    return
  }
  let orig_flags = slot.flags
  slot.flags = orig_flags | SCOPE_FLAG_DISPOSING
  if slot.item_count == 0 {
    return
  }
  match slot.children {
    Some(children) =>
      for i = 0; i < children.length(); i = i + 2 {
        self.mark_subtree_disposing_raw(children[i], children[i + 1])
      }
    None => ()
  }
  if slot.eff0_idx >= 0 {
    let eidx = slot.eff0_idx
    let egen = slot.eff0_gen
    if eidx >= 0 && eidx < self.effects.length() {
      let eff_slot = self.effects[eidx]
      if eff_slot.is_alive() && eff_slot.gen == egen {
        eff_slot.flags = eff_slot.flags | EFF_FLAG_DISPOSING
        match eff_slot.eval_scope {
          Some(esid) => self.mark_subtree_disposing_raw(esid.index, esid.gen)
          None => ()
        }
      }
    }
  } else if slot.eff0_idx == -2 {
    match slot.owned_effects {
      Some(oeffs) => {
        let effects = self.effects
        let eff_len = effects.length()
        for i = 0; i < oeffs.length(); i = i + 2 {
          let eidx = oeffs[i]
          let egen = oeffs[i + 1]
          if eidx >= 0 && eidx < eff_len {
            let eff_slot = effects[eidx]
            if eff_slot.is_alive() && eff_slot.gen == egen {
              eff_slot.flags = eff_slot.flags | EFF_FLAG_DISPOSING
              match eff_slot.eval_scope {
                Some(esid) =>
                  self.mark_subtree_disposing_raw(esid.index, esid.gen)
                None => ()
              }
            }
          }
        }
      }
      None => ()
    }
  }
  if (orig_flags & SCOPE_FLAG_HAS_COMPUTED) != 0 {
    if slot.sig0_idx >= 0 {
      let sidx = slot.sig0_idx
      let sgen = slot.sig0_gen
      if sidx >= 0 && sidx < self.signals.length() {
        let sig_slot = self.signals[sidx]
        if sig_slot.is_alive() &&
          sig_slot.gen == sgen &&
          (sig_slot.flags & SIG_KIND_MASK) == SIG_KIND_COMPUTED_BITS {
          sig_slot.flags = sig_slot.flags | SIG_FLAG_DISPOSING
          match sig_slot.comp {
            Some(c) =>
              match c.eval_scope {
                Some(esid) =>
                  self.mark_subtree_disposing_raw(esid.index, esid.gen)
                None => ()
              }
            None => ()
          }
        }
      }
    } else if slot.sig0_idx == -2 {
      match slot.owned_signals {
        Some(osigs) => {
          let signals = self.signals
          let sig_len = signals.length()
          for i = 0; i < osigs.length(); i = i + 2 {
            let sidx = osigs[i]
            let sgen = osigs[i + 1]
            if sidx >= 0 && sidx < sig_len {
              let sig_slot = signals[sidx]
              if sig_slot.is_alive() &&
                sig_slot.gen == sgen &&
                (sig_slot.flags & SIG_KIND_MASK) == SIG_KIND_COMPUTED_BITS {
                sig_slot.flags = sig_slot.flags | SIG_FLAG_DISPOSING
                match sig_slot.comp {
                  Some(c) =>
                    match c.eval_scope {
                      Some(esid) =>
                        self.mark_subtree_disposing_raw(esid.index, esid.gen)
                      None => ()
                    }
                  None => ()
                }
              }
            }
          }
        }
        None => ()
      }
    }
  }
}

///|
fn Runtime::clear_eval_owner_link(
  self : Runtime,
  scope_idx : Int32,
  slot : ScopeSlot,
) -> Unit {
  let eo_idx = slot.eval_owner_idx
  if eo_idx < 0 {
    return
  }
  let eo_gen = slot.eval_owner_gen
  let is_eff = (slot.flags & SCOPE_FLAG_EVAL_OWNER_EFFECT) != 0
  slot.eval_owner_idx = -1
  slot.eval_owner_gen = 0
  slot.flags = slot.flags & SCOPE_FLAG_EVAL_OWNER_EFFECT.lnot()
  if is_eff {
    if eo_idx < self.effects.length() {
      let es = self.effects[eo_idx]
      if es.is_alive() && es.gen == eo_gen {
        match es.eval_scope {
          Some(sid) => if sid.index == scope_idx { es.eval_scope = None }
          None => ()
        }
      }
    }
  } else if eo_idx < self.signals.length() {
    let ss = self.signals[eo_idx]
    if ss.is_alive() && ss.gen == eo_gen {
      match ss.comp {
        Some(c) =>
          match c.eval_scope {
            Some(sid) => if sid.index == scope_idx { c.eval_scope = None }
            None => ()
          }
        None => ()
      }
    }
  }
}

///|
fn Runtime::detach_scope_from_parent(self : Runtime, slot : ScopeSlot) -> Unit {
  let pidx = slot.parent_idx
  let pgen = slot.parent_gen
  let pos = slot.parent_pos
  slot.parent_idx = -1
  slot.parent_gen = 0
  slot.parent_pos = -1
  if pidx >= 0 && pidx < self.scopes.length() {
    let pslot = self.scopes[pidx]
    if pslot.is_alive() && pslot.gen == pgen {
      match pslot.children {
        Some(pchildren) => {
          let count = pchildren.length() >> 1
          if pos >= 0 && pos < count {
            let last_pos = count - 1
            let p2 = pos * 2
            let l2 = last_pos * 2
            if pos != last_pos {
              let m_idx = pchildren[l2]
              let m_gen = pchildren[l2 + 1]
              pchildren[p2] = m_idx
              pchildren[p2 + 1] = m_gen
              self.scopes[m_idx].parent_pos = pos
            }
            pchildren.truncate(l2)
            pslot.item_count -= 1
            pslot.children = release_owner_list_i32(pchildren, pslot.children)
          }
        }
        None => ()
      }
    }
  }
}

///|
/// Fast-path disposal for a live scope with zero children, cleanups, owned
/// signals, and owned effects. Runs zero user callbacks and therefore requires
/// no tracking/scope stack isolation frame.
fn Runtime::dispose_empty_scope_slot(
  self : Runtime,
  id : ScopeId,
  slot : ScopeSlot,
) -> Unit {
  if slot.eval_owner_idx >= 0 {
    self.clear_eval_owner_link(id.index, slot)
  }
  slot.flags = 0
  slot.gen += 1
  self.active_scopes -= 1
  if slot.parent_idx >= 0 {
    self.detach_scope_from_parent(slot)
  } else {
    slot.parent_pos = -1
  }
  slot.depth = 0
  slot.item_count = 0
  slot.sig0_idx = -1
  slot.eff0_idx = -1
  self.recycle_scope_slot(id.index, slot)
}

///|
/// Idempotently disposes the scope identified by `id` along with all nested
/// child scopes, owned effects & computed evaluation scopes, `on_cleanup`
/// callbacks (LIFO), and remaining owned signals. Pre-disarms the entire
/// disposing subtree before executing any user cleanup callback so mutations
/// to external signals can never resurrect disposing nodes.
pub fn Runtime::dispose_scope(self : Runtime, id : ScopeId) -> Unit {
  self.dispose_depth += 1
  self.dispose_scope_entry(id)
  self.dispose_depth -= 1
  if self.trim_pending && self.dispose_depth == 0 {
    self.maybe_trim()
  }
}

///|
fn Runtime::dispose_scope_entry(self : Runtime, id : ScopeId) -> Unit {
  let idx = id.index
  if idx < 0 || idx >= self.scopes.length() {
    return
  }
  let slot = self.scopes[idx]
  if !slot.is_alive() || slot.gen != id.gen {
    return
  }
  if slot.is_empty() {
    self.dispose_empty_scope_slot(id, slot)
    return
  }
  if !slot.has_children() &&
    !slot.has_owned_effects() &&
    !slot.has_cleanups() &&
    (slot.flags & SCOPE_FLAG_HAS_COMPUTED) == 0 {
    self.dispose_scope_isolated_raw(idx, id.gen)
    return
  }
  let tlen = self.tracking_stack.length()
  let need_track_iso = tlen > 0 && !(self.tracking_stack[tlen - 1] is Untracked)
  let need_scope_iso = self.needs_scope_isolation()
  if need_track_iso {
    self.tracking_stack.push(Untracked)
  }
  if need_scope_iso {
    self.push_scope_frame(None)
  }
  self.dispose_scope_isolated_raw(idx, id.gen)
  if need_scope_iso {
    self.pop_scope_frame()
  }
  if need_track_iso {
    ignore(self.tracking_stack.pop())
  }
}

///|
fn Runtime::dispose_scope_isolated_raw(
  self : Runtime,
  idx : Int32,
  gen : Int32,
) -> Unit {
  if idx < 0 || idx >= self.scopes.length() {
    return
  }
  let slot = self.scopes[idx]
  if !slot.is_alive() || slot.gen != gen {
    return
  }
  if slot.is_empty() {
    self.dispose_empty_scope_slot({ index: idx, gen, }, slot)
    return
  }
  let orig_flags = slot.flags
  if (orig_flags & SCOPE_FLAG_DISPOSING) == 0 {
    if slot.has_children() ||
      slot.has_owned_effects() ||
      (orig_flags & SCOPE_FLAG_HAS_COMPUTED) != 0 {
      self.mark_subtree_disposing_raw(idx, gen)
    }
  }
  if slot.eval_owner_idx >= 0 {
    self.clear_eval_owner_link(idx, slot)
  }
  slot.flags = 0
  slot.gen += 1
  self.active_scopes -= 1

  // 1. Detach from parent scope in O(1).
  if slot.parent_idx >= 0 {
    self.detach_scope_from_parent(slot)
  } else {
    slot.parent_pos = -1
  }

  // 2. Recursively dispose user child scopes in reverse order (D-02).
  match slot.children {
    Some(children) =>
      while children.length() >= 2 {
        let l2 = children.length() - 2
        let cidx = children[l2]
        let cgen = children[l2 + 1]
        children.truncate(l2)
        if cidx >= 0 && cidx < self.scopes.length() {
          let cslot = self.scopes[cidx]
          if cslot.is_alive() && cslot.gen == cgen {
            cslot.parent_idx = -1
            cslot.parent_gen = 0
            cslot.parent_pos = -1
            if cslot.is_empty() {
              if cslot.eval_owner_idx >= 0 {
                self.clear_eval_owner_link(cidx, cslot)
              }
              cslot.flags = 0
              cslot.gen += 1
              cslot.depth = 0
              cslot.sig0_idx = -1
              cslot.eff0_idx = -1
              self.active_scopes -= 1
              self.recycle_scope_slot(cidx, cslot)
            } else {
              self.dispose_scope_isolated_raw(cidx, cgen)
            }
          }
        }
      }
    None => ()
  }

  // 3. Dispose owned effects and owned Computed signals (inner-before-outer,
  //    each Effect / Computed solely owns & disposes its eval_scope) before
  //    this scope's own cleanups.
  if slot.eff0_idx >= 0 {
    let eidx = slot.eff0_idx
    let egen = slot.eff0_gen
    slot.eff0_idx = -1
    slot.eff0_gen = 0
    if eidx < self.effects.length() {
      let es = self.effects[eidx]
      if es.is_alive() && es.gen == egen {
        es.owner_pos = -1
        self.dispose_effect_entry_raw(eidx, egen)
      }
    }
  } else if slot.eff0_idx == -2 {
    slot.eff0_idx = -1
    slot.eff0_gen = 0
    match slot.owned_effects {
      Some(oeffs) =>
        while oeffs.length() >= 2 {
          let l2 = oeffs.length() - 2
          let eidx = oeffs[l2]
          let egen = oeffs[l2 + 1]
          oeffs.truncate(l2)
          if eidx >= 0 && eidx < self.effects.length() {
            let es = self.effects[eidx]
            if es.is_alive() && es.gen == egen {
              es.owner_pos = -1
              self.dispose_effect_entry_raw(eidx, egen)
            }
          }
        }
      None => ()
    }
  }
  if (orig_flags & SCOPE_FLAG_HAS_COMPUTED) != 0 {
    if slot.sig0_idx >= 0 {
      let sidx = slot.sig0_idx
      let sgen = slot.sig0_gen
      if sidx < self.signals.length() {
        let s = self.signals[sidx]
        if s.is_alive() &&
          s.gen == sgen &&
          (s.flags & SIG_KIND_MASK) == SIG_KIND_COMPUTED_BITS {
          slot.sig0_idx = -1
          slot.sig0_gen = 0
          s.owner_pos = -1
          self.dispose_signal_entry_raw(sidx, sgen)
        }
      }
    } else if slot.sig0_idx == -2 {
      match slot.owned_signals {
        Some(osigs) => {
          let signals = self.signals
          let sig_len = signals.length()
          let owned_computeds : Array[Int32] = []
          let mut sig_i = osigs.length() - 2
          while sig_i >= 0 {
            let sidx = osigs[sig_i]
            let sgen = osigs[sig_i + 1]
            if sidx >= 0 && sidx < sig_len {
              let s = signals[sidx]
              if s.is_alive() &&
                s.gen == sgen &&
                (s.flags & SIG_KIND_MASK) == SIG_KIND_COMPUTED_BITS {
                owned_computeds.push(sidx)
                owned_computeds.push(sgen)
              }
            }
            sig_i -= 2
          }
          for j = 0; j < owned_computeds.length(); j = j + 2 {
            self.dispose_signal_entry_raw(
              owned_computeds[j],
              owned_computeds[j + 1],
            )
          }
        }
        None => ()
      }
    }
  }

  // 4. Execute on_cleanup callbacks in LIFO order and release closure refs
  //    from the backing buffer so retained empty arrays never hold user state.
  match slot.cleanups {
    Some(cleanups) =>
      while cleanups.length() > 0 {
        let last = cleanups.length() - 1
        let cb = cleanups[last]
        cleanups[last] = noop_cleanup
        ignore(cleanups.pop())
        cb()
      }
    None => ()
  }

  // 5. Dispose remaining owned signals (Atom / Custom) in reverse order.
  if slot.sig0_idx >= 0 {
    let sidx = slot.sig0_idx
    let sgen = slot.sig0_gen
    slot.sig0_idx = -1
    slot.sig0_gen = 0
    if sidx < self.signals.length() {
      let s = self.signals[sidx]
      if s.is_alive() && s.gen == sgen {
        s.owner_pos = -1
        if (s.flags & SIG_KIND_MASK) == SIG_KIND_ATOM_BITS && s.sub_len == 0 {
          s.flags = 0
          s.gen += 1
          s.owner_idx = -1
          s.sub0_index = -1
          s.sub0_gen = 0
          s.sub0_dep_pos = 0
          s.last_notify_seq = 0
          s.comp_sub_count = 0
          if s.sub_buf is Some(_) {
            s.sub_buf = None
          }
          self.active_atoms -= 1
          self.recycle_signal_slot(sidx, s)
        } else {
          self.dispose_signal_entry_raw(sidx, sgen)
        }
      }
    }
  } else if slot.sig0_idx == -2 {
    slot.sig0_idx = -1
    slot.sig0_gen = 0
    match slot.owned_signals {
      Some(osigs) => {
        let signals = self.signals
        let mut batch_recycled = false
        while osigs.length() >= 2 {
          let l2 = osigs.length() - 2
          let sidx = osigs[l2]
          let sgen = osigs[l2 + 1]
          osigs.truncate(l2)
          if sidx >= 0 && sidx < signals.length() {
            let s = signals[sidx]
            if s.is_alive() && s.gen == sgen {
              s.owner_pos = -1
              if (s.flags & SIG_KIND_MASK) == SIG_KIND_ATOM_BITS &&
                s.sub_len == 0 {
                s.flags = 0
                s.gen += 1
                s.owner_idx = -1
                s.sub0_index = -1
                s.sub0_gen = 0
                s.sub0_dep_pos = 0
                s.last_notify_seq = 0
                s.comp_sub_count = 0
                if s.sub_buf is Some(_) {
                  s.sub_buf = None
                }
                self.active_atoms -= 1
                self.free_signals.push(sidx)
                batch_recycled = true
              } else {
                self.dispose_signal_entry_raw(sidx, sgen)
              }
            }
          }
        }
        if batch_recycled {
          let free_len = self.free_signals.length()
          let live = self.live_signal_count()
          if (free_len > 2 * POOL_MIN_SLOTS && free_len > live) ||
            (live == 0 && !self.released_signals.is_empty()) {
            self.trim_pending = true
          }
        }
      }
      None => ()
    }
  }

  slot.depth = 0
  slot.item_count = 0
  self.recycle_scope_slot(idx, slot)
}

///|
fn Runtime::alloc_atom_idx(self : Runtime) -> Int32 {
  let slen = self.scope_stack.length()
  let owner_idx = if slen == 0 {
    -1
  } else {
    let f = self.scope_stack[slen - 1]
    if f.paused > 0 || (f.scope is None && f.lazy_mode == LAZY_SCOPE_NONE) {
      -1
    } else {
      self.active_owner_scope_idx()
    }
  }
  let mut idx : Int32 = 0
  let slot = match self.free_signals.pop() {
    Some(free_idx) => {
      idx = free_idx
      let s = self.signals[free_idx]
      s.flags = SIG_FLAG_ALIVE
      s.owner_idx = owner_idx
      s.owner_pos = -1
      s.dep_mark = 0
      s
    }
    None => {
      let s : SignalSlot = {
        flags: SIG_FLAG_ALIVE,
        gen: self.signal_gen_floor,
        owner_idx,
        owner_pos: -1,
        sub_len: 0,
        sub0_index: -1,
        sub0_gen: 0,
        sub0_dep_pos: 0,
        sub_buf: None,
        comp_sub_count: 0,
        last_notify_seq: 0,
        dep_mark: 0,
        comp: None,
      }
      idx = match self.released_signals.pop() {
        Some(ridx) => {
          self.signals[ridx] = s
          ridx
        }
        None => {
          let nidx = self.signals.length()
          self.signals.push(s)
          nidx
        }
      }
      s
    }
  }
  self.active_atoms += 1
  self.created_atoms += 1
  if owner_idx >= 0 {
    slot.owner_pos = self.scopes[owner_idx].push_owned_signal_raw(idx, slot.gen)
  }
  idx
}

///|
fn Runtime::alloc_signal(self : Runtime, kind : Int32) -> SignalId {
  let owner_idx = self.active_owner_scope_idx()
  let kind_flags = SIG_FLAG_ALIVE | ((kind << SIG_KIND_SHIFT) & SIG_KIND_MASK)
  let comp_opt : ComputedData? = if kind == KIND_COMPUTED {
    Some({
      dep_len: 0,
      dep0_index: -1,
      dep0_gen: 0,
      dep0_sub_pos: 0,
      dep_buf: None,
      eval_scope: None,
      eval_fn: None,
      scheduler: None,
      cflags: STATE_CLEAN,
      dirty_in_degree: 0,
      wave_children: None,
      wave_child_mark: 0,
      in_eval_stack: 0,
      scheduled_epoch: 0,
      last_eval_seq: 0,
    })
  } else {
    None
  }
  let mut idx : Int32 = 0
  let slot = match self.free_signals.pop() {
    Some(free_idx) => {
      idx = free_idx
      let s = self.signals[free_idx]
      s.flags = kind_flags
      s.owner_idx = owner_idx
      s.owner_pos = -1
      s.dep_mark = 0
      s.comp = comp_opt
      s
    }
    None => {
      let s : SignalSlot = {
        flags: kind_flags,
        gen: self.signal_gen_floor,
        owner_idx,
        owner_pos: -1,
        sub_len: 0,
        sub0_index: -1,
        sub0_gen: 0,
        sub0_dep_pos: 0,
        sub_buf: None,
        comp_sub_count: 0,
        last_notify_seq: 0,
        dep_mark: 0,
        comp: comp_opt,
      }
      idx = self.place_new_signal_slot(s)
      s
    }
  }
  let id : SignalId = { index: idx, gen: slot.gen, }
  if kind == KIND_ATOM {
    self.active_atoms += 1
    self.created_atoms += 1
  } else if kind == KIND_COMPUTED {
    self.active_computeds += 1
    self.created_computeds += 1
  } else {
    self.active_custom_signals += 1
    self.created_custom_signals += 1
  }
  if owner_idx >= 0 {
    let oslot = self.scopes[owner_idx]
    slot.owner_pos = oslot.push_owned_signal_raw(idx, slot.gen)
    if kind == KIND_COMPUTED {
      oslot.flags = oslot.flags | SCOPE_FLAG_HAS_COMPUTED
    }
  }
  id
}

///|
/// Creates a custom signal slot in the Arena, attached to the active
/// `OwnerScope` (unless detached/paused). Counted under `active_custom_signals`
/// in `RetainedDiagnostics`.
pub fn Runtime::create_custom_signal(self : Runtime) -> SignalId {
  self.alloc_signal(KIND_CUSTOM)
}

///|
fn Runtime::set_sub_dep_sub_pos_raw(
  self : Runtime,
  sub_kind : Int32,
  sub_index : Int32,
  sub_gen : Int32,
  dep_pos : Int32,
  new_sub_pos : Int32,
) -> Unit {
  if sub_kind == SUBSCRIBER_KIND_COMPUTED {
    let mslot = self.signals[sub_index]
    if mslot.is_alive() && mslot.gen == sub_gen {
      match mslot.comp {
        Some(c) =>
          if c.dep_len == 1 {
            if dep_pos == 0 {
              c.dep0_sub_pos = new_sub_pos
            }
          } else if dep_pos >= 0 && dep_pos < c.dep_len {
            match c.dep_buf {
              Some(buf) => buf[dep_pos * 3 + 2] = new_sub_pos
              None => ()
            }
          }
        None => ()
      }
    }
  } else {
    let mslot = self.effects[sub_index]
    if mslot.is_alive() && mslot.gen == sub_gen {
      if mslot.dep_len == 1 {
        if dep_pos == 0 {
          mslot.dep0_sub_pos = new_sub_pos
        }
      } else if dep_pos >= 0 && dep_pos < mslot.dep_len {
        match mslot.dep_buf {
          Some(buf) => buf[dep_pos * 3 + 2] = new_sub_pos
          None => ()
        }
      }
    }
  }
}

///|
fn Runtime::set_sig_sub_dep_pos_raw(
  self : Runtime,
  sig_idx : Int32,
  sig_gen : Int32,
  sub_pos : Int32,
  new_dep_pos : Int32,
) -> Unit {
  let mslot = self.signals[sig_idx]
  if mslot.is_alive() && mslot.gen == sig_gen {
    if mslot.sub_len == 1 {
      if sub_pos == 0 {
        mslot.sub0_dep_pos = new_dep_pos
      }
    } else if sub_pos >= 0 && sub_pos < mslot.sub_len {
      match mslot.sub_buf {
        Some(buf) => buf[sub_pos * 3 + 2] = new_dep_pos
        None => ()
      }
    }
  }
}

///|
/// O(1) swap-remove of subscriber entry at `sub_pos` on `sig_slot`,
/// updating the swapped subscriber's back-index (`dep_sub_pos`).
fn Runtime::unlink_sig_sub_at(
  self : Runtime,
  sig_slot : SignalSlot,
  sub_pos : Int32,
) -> Unit {
  let slen = sig_slot.sub_len
  if slen == 1 {
    if sub_pos == 0 {
      if (sig_slot.flags & SIG_FLAG_SUB0_EFFECT) == 0 {
        sig_slot.comp_sub_count -= 1
      }
      sig_slot.flags = sig_slot.flags & SIG_FLAG_SUB0_EFFECT.lnot()
      sig_slot.sub_len = 0
      sig_slot.sub0_index = -1
    }
    return
  }
  if sub_pos < 0 || sub_pos >= slen {
    return
  }
  match sig_slot.sub_buf {
    Some(buf) => {
      let last_idx = slen - 1
      let pos3 = sub_pos * 3
      let rem_enc = buf[pos3]
      if rem_enc >= 0 {
        sig_slot.comp_sub_count -= 1
      }
      if slen == 2 {
        let keep_off = if sub_pos == 0 { 3 } else { 0 }
        let k_enc = buf[keep_off]
        let k_is_eff = k_enc < 0
        let k_idx = if k_is_eff { -1 - k_enc } else { k_enc }
        let k_gen = buf[keep_off + 1]
        let k_dp = buf[keep_off + 2]
        if k_is_eff {
          sig_slot.flags = sig_slot.flags | SIG_FLAG_SUB0_EFFECT
        } else {
          sig_slot.flags = sig_slot.flags & SIG_FLAG_SUB0_EFFECT.lnot()
        }
        sig_slot.sub0_index = k_idx
        sig_slot.sub0_gen = k_gen
        sig_slot.sub0_dep_pos = k_dp
        buf.clear()
        sig_slot.drop_large_spilled_subs()
        sig_slot.sub_len = 1
        if sub_pos == 0 {
          self.set_sub_dep_sub_pos_raw(
            if k_is_eff {
              SUBSCRIBER_KIND_EFFECT
            } else {
              SUBSCRIBER_KIND_COMPUTED
            },
            k_idx,
            k_gen,
            k_dp,
            0,
          )
        }
        return
      }
      if sub_pos != last_idx {
        let l3 = last_idx * 3
        let m_enc = buf[l3]
        let m_gen = buf[l3 + 1]
        let m_dp = buf[l3 + 2]
        buf[pos3] = m_enc
        buf[pos3 + 1] = m_gen
        buf[pos3 + 2] = m_dp
        let m_kind = if m_enc < 0 {
          SUBSCRIBER_KIND_EFFECT
        } else {
          SUBSCRIBER_KIND_COMPUTED
        }
        let m_idx = if m_enc < 0 { -1 - m_enc } else { m_enc }
        self.set_sub_dep_sub_pos_raw(m_kind, m_idx, m_gen, m_dp, sub_pos)
      }
      buf.truncate(last_idx * 3)
      sig_slot.sub_len = last_idx
    }
    None => ()
  }
}

///|
/// O(1) swap-remove of dependency entry at `dep_pos` on a `ComputedData`,
/// updating the swapped upstream signal's back-index (`sub_dep_pos`).
fn Runtime::unlink_comp_dep_at(
  self : Runtime,
  comp : ComputedData,
  dep_pos : Int32,
) -> Unit {
  let dlen = comp.dep_len
  if dlen == 1 {
    if dep_pos == 0 {
      comp.dep_len = 0
      comp.dep0_index = -1
    }
    return
  }
  if dep_pos < 0 || dep_pos >= dlen {
    return
  }
  match comp.dep_buf {
    Some(buf) => {
      let last_idx = dlen - 1
      if dlen == 2 {
        let keep_off = if dep_pos == 0 { 3 } else { 0 }
        let k_idx = buf[keep_off]
        let k_gen = buf[keep_off + 1]
        let k_sp = buf[keep_off + 2]
        comp.dep0_index = k_idx
        comp.dep0_gen = k_gen
        comp.dep0_sub_pos = k_sp
        buf.clear()
        comp.drop_large_spilled_deps()
        comp.dep_len = 1
        if dep_pos == 0 {
          self.set_sig_sub_dep_pos_raw(k_idx, k_gen, k_sp, 0)
        }
        return
      }
      if dep_pos != last_idx {
        let p3 = dep_pos * 3
        let l3 = last_idx * 3
        let m_idx = buf[l3]
        let m_gen = buf[l3 + 1]
        let m_sp = buf[l3 + 2]
        buf[p3] = m_idx
        buf[p3 + 1] = m_gen
        buf[p3 + 2] = m_sp
        self.set_sig_sub_dep_pos_raw(m_idx, m_gen, m_sp, dep_pos)
      }
      buf.truncate(last_idx * 3)
      comp.dep_len = last_idx
    }
    None => ()
  }
}

///|
/// O(1) swap-remove of dependency entry at `dep_pos` on an `EffectSlot`,
/// updating the swapped upstream signal's back-index (`sub_dep_pos`).
fn Runtime::unlink_eff_dep_at(
  self : Runtime,
  eff_slot : EffectSlot,
  dep_pos : Int32,
) -> Unit {
  let dlen = eff_slot.dep_len
  if dlen == 1 {
    if dep_pos == 0 {
      eff_slot.dep_len = 0
      eff_slot.dep0_index = -1
    }
    return
  }
  if dep_pos < 0 || dep_pos >= dlen {
    return
  }
  match eff_slot.dep_buf {
    Some(buf) => {
      let last_idx = dlen - 1
      if dlen == 2 {
        let keep_off = if dep_pos == 0 { 3 } else { 0 }
        let k_idx = buf[keep_off]
        let k_gen = buf[keep_off + 1]
        let k_sp = buf[keep_off + 2]
        eff_slot.dep0_index = k_idx
        eff_slot.dep0_gen = k_gen
        eff_slot.dep0_sub_pos = k_sp
        buf.clear()
        eff_slot.drop_large_spilled_deps()
        eff_slot.dep_len = 1
        if dep_pos == 0 {
          self.set_sig_sub_dep_pos_raw(k_idx, k_gen, k_sp, 0)
        }
        return
      }
      if dep_pos != last_idx {
        let p3 = dep_pos * 3
        let l3 = last_idx * 3
        let m_idx = buf[l3]
        let m_gen = buf[l3 + 1]
        let m_sp = buf[l3 + 2]
        buf[p3] = m_idx
        buf[p3 + 1] = m_gen
        buf[p3 + 2] = m_sp
        self.set_sig_sub_dep_pos_raw(m_idx, m_gen, m_sp, dep_pos)
      }
      buf.truncate(last_idx * 3)
      eff_slot.dep_len = last_idx
    }
    None => ()
  }
}

///|
/// Idempotently disposes a signal slot (Atom, Computed, or custom signal),
/// clearing closures, removing all attached dependency edges, disposing any
/// computed evaluation scope, and updating `RetainedDiagnostics`. Safe no-op
/// on stale or already-disposed handles.
pub fn Runtime::dispose_signal(self : Runtime, id : SignalId) -> Unit {
  self.dispose_signal_raw(id.index, id.gen)
}

///|
fn Runtime::dispose_signal_raw(
  self : Runtime,
  idx : Int32,
  gen : Int32,
) -> Unit {
  if idx >= 0 && idx < self.signals.length() {
    let slot = self.signals[idx]
    if slot.flags == SIG_FLAG_ALIVE &&
      slot.gen == gen &&
      slot.sub_len == 0 &&
      slot.owner_idx < 0 {
      slot.flags = SIG_KIND_CUSTOM_BITS
      slot.gen = gen + 1
      slot.last_notify_seq = 0
      self.active_atoms -= 1
      self.recycle_signal_slot(idx, slot)
      if self.trim_pending && self.dispose_depth == 0 {
        self.maybe_trim()
      }
      return
    }
  }
  self.dispose_depth += 1
  self.dispose_signal_entry_raw(idx, gen)
  self.dispose_depth -= 1
  if self.trim_pending && self.dispose_depth == 0 {
    self.maybe_trim()
  }
}

///|
fn Runtime::dispose_signal_entry_raw(
  self : Runtime,
  idx : Int32,
  gen : Int32,
) -> Unit {
  if idx < 0 || idx >= self.signals.length() {
    return
  }
  let slot = self.signals[idx]
  if !slot.is_alive() || slot.gen != gen {
    return
  }
  let old_kind = slot.kind()
  let sub0_is_eff = (slot.flags & SIG_FLAG_SUB0_EFFECT) != 0
  let old_comp = slot.comp
  let old_eval_scope : ScopeId? = match old_comp {
    Some(c) => c.eval_scope
    None => None
  }
  let pending_wave_children : Array[Int32]? = match old_comp {
    Some(c) =>
      match c.wave_children {
        Some(wc) =>
          if c.in_wave() && !c.wave_done() && wc.length() > 0 {
            let copy = wc.copy()
            wc.clear()
            Some(copy)
          } else {
            wc.clear()
            None
          }
        None => None
      }
    None => None
  }
  slot.flags = SIG_KIND_CUSTOM_BITS
  slot.gen += 1
  slot.last_notify_seq = 0
  slot.comp_sub_count = 0
  if old_kind == KIND_ATOM {
    self.active_atoms -= 1
  } else if old_kind == KIND_COMPUTED {
    self.active_computeds -= 1
  } else {
    self.active_custom_signals -= 1
  }
  let owner_idx = slot.owner_idx
  let pos = slot.owner_pos
  slot.owner_idx = -1
  slot.owner_pos = -1
  if owner_idx >= 0 && owner_idx < self.scopes.length() {
    let oslot = self.scopes[owner_idx]
    if oslot.is_alive() {
      if oslot.sig0_idx >= 0 {
        if pos == 0 && oslot.sig0_idx == idx {
          oslot.sig0_idx = -1
          oslot.sig0_gen = 0
          oslot.item_count -= 1
        }
      } else if oslot.sig0_idx == -2 {
        match oslot.owned_signals {
          Some(osigs) => {
            let count = osigs.length() >> 1
            if pos >= 0 && pos < count {
              let last_pos = count - 1
              if count == 2 {
                let keep_off = if pos == 0 { 2 } else { 0 }
                let k_idx = osigs[keep_off]
                let k_gen = osigs[keep_off + 1]
                osigs.clear()
                oslot.sig0_idx = k_idx
                oslot.sig0_gen = k_gen
                if pos == 0 {
                  self.signals[k_idx].owner_pos = 0
                }
                oslot.item_count -= 1
                oslot.owned_signals = release_owner_list_i32(
                  osigs,
                  oslot.owned_signals,
                )
              } else {
                let p2 = pos * 2
                let l2 = last_pos * 2
                if pos != last_pos {
                  let m_idx = osigs[l2]
                  let m_gen = osigs[l2 + 1]
                  osigs[p2] = m_idx
                  osigs[p2 + 1] = m_gen
                  self.signals[m_idx].owner_pos = pos
                }
                osigs.truncate(l2)
                oslot.item_count -= 1
                oslot.owned_signals = release_owner_list_i32(
                  osigs,
                  oslot.owned_signals,
                )
              }
            }
          }
          None => ()
        }
      }
    }
  }
  // 1. Remove all outgoing edges in O(1) each.
  let slen = slot.sub_len
  if slen == 1 {
    let sub_idx = slot.sub0_index
    let sub_gen = slot.sub0_gen
    let dep_pos = slot.sub0_dep_pos
    slot.sub_len = 0
    slot.sub0_index = -1
    self.active_edges -= 1
    if sub0_is_eff {
      let mslot = self.effects[sub_idx]
      if mslot.is_alive() && mslot.gen == sub_gen {
        if mslot.dep_len == 1 {
          if dep_pos == 0 {
            mslot.dep_len = 0
            mslot.dep0_index = -1
          }
        } else {
          self.unlink_eff_dep_at(mslot, dep_pos)
        }
      }
    } else {
      let mslot = self.signals[sub_idx]
      if mslot.is_alive() && mslot.gen == sub_gen {
        match mslot.comp {
          Some(c) =>
            if c.dep_len == 1 {
              if dep_pos == 0 {
                c.dep_len = 0
                c.dep0_index = -1
              }
            } else {
              self.unlink_comp_dep_at(c, dep_pos)
            }
          None => ()
        }
      }
    }
  } else if slen > 1 {
    match slot.sub_buf {
      Some(subs) => {
        while slot.sub_len > 0 {
          let l = slot.sub_len - 1
          let l3 = l * 3
          let enc = subs[l3]
          let sgen = subs[l3 + 1]
          let dep_pos = subs[l3 + 2]
          subs.truncate(l3)
          slot.sub_len = l
          self.active_edges -= 1
          if enc < 0 {
            let sidx = -1 - enc
            let mslot = self.effects[sidx]
            if mslot.is_alive() && mslot.gen == sgen {
              if mslot.dep_len == 1 {
                if dep_pos == 0 {
                  mslot.dep_len = 0
                  mslot.dep0_index = -1
                }
              } else {
                self.unlink_eff_dep_at(mslot, dep_pos)
              }
            }
          } else {
            let sidx = enc
            let mslot = self.signals[sidx]
            if mslot.is_alive() && mslot.gen == sgen {
              match mslot.comp {
                Some(c) =>
                  if c.dep_len == 1 {
                    if dep_pos == 0 {
                      c.dep_len = 0
                      c.dep0_index = -1
                    }
                  } else {
                    self.unlink_comp_dep_at(c, dep_pos)
                  }
                None => ()
              }
            }
          }
        }
        subs.clear()
        slot.sub_buf = None
      }
      None => slot.sub_len = 0
    }
  }
  // 2. Remove all incoming dependency edges (for Computeds) in O(1) each.
  match old_comp {
    Some(c) =>
      if c.dep_len == 1 {
        let d_idx = c.dep0_index
        let d_gen = c.dep0_gen
        let sub_pos = c.dep0_sub_pos
        c.dep_len = 0
        c.dep0_index = -1
        self.active_edges -= 1
        let dslot = self.signals[d_idx]
        if dslot.is_alive() && dslot.gen == d_gen {
          self.unlink_sig_sub_at(dslot, sub_pos)
        }
      } else if c.dep_len > 1 {
        match c.dep_buf {
          Some(deps) => {
            while c.dep_len > 0 {
              let l = c.dep_len - 1
              let l3 = l * 3
              let d_idx = deps[l3]
              let d_gen = deps[l3 + 1]
              let sub_pos = deps[l3 + 2]
              deps.truncate(l3)
              c.dep_len = l
              self.active_edges -= 1
              let dslot = self.signals[d_idx]
              if dslot.is_alive() && dslot.gen == d_gen {
                self.unlink_sig_sub_at(dslot, sub_pos)
              }
            }
            deps.clear()
            c.dep_buf = None
          }
          None => c.dep_len = 0
        }
      }
    None => ()
  }
  slot.comp = None
  match old_eval_scope {
    Some(esc) => self.dispose_scope_entry(esc)
    None => ()
  }
  match pending_wave_children {
    Some(children) => self.release_wave_children_raw(children, false)
    None => ()
  }
  self.recycle_signal_slot(idx, slot)
}

///|
fn Runtime::track_signal_slot(
  self : Runtime,
  sig_idx : Int32,
  sig_gen : Int32,
  sig_slot : SignalSlot,
) -> Unit {
  let len = self.tracking_stack.length()
  if len == 0 {
    return
  }
  match self.tracking_stack[len - 1] {
    Fast(st) =>
      if !st.has_new_deps {
        let pos = st.match_pos
        let olen = st.old_dep_len
        if olen == 1 {
          if pos == 0 {
            if st.old_dep0_index == sig_idx && st.old_dep0_gen == sig_gen {
              st.match_pos = 1
              return
            }
          } else if pos == 1 {
            if st.old_dep0_index == sig_idx && st.old_dep0_gen == sig_gen {
              return
            }
          }
        } else if olen >= 2 {
          let old = st.old_deps
          if pos < olen {
            let p3 = pos * 3
            if old[p3] == sig_idx && old[p3 + 1] == sig_gen {
              st.match_pos = pos + 1
              return
            }
          }
          // Duplicate read of the immediately previous matched dep?
          if pos > 0 {
            let prev3 = (pos - 1) * 3
            if old[prev3] == sig_idx && old[prev3 + 1] == sig_gen {
              return
            }
          }
        }
        // Spill matched prefix into pooled `new_deps_buf` (stride 2) and transition to slow tracking.
        let epoch = self.next_dep_epoch()
        let nd = st.new_deps_buf
        nd.clear()
        if pos > 0 {
          if olen == 1 {
            self.signals[st.old_dep0_index].dep_mark = epoch
            nd.push(st.old_dep0_index)
            nd.push(st.old_dep0_gen)
          } else {
            let old = st.old_deps
            for k = 0; k < pos; k = k + 1 {
              let k3 = k * 3
              let d_idx = old[k3]
              let d_gen = old[k3 + 1]
              self.signals[d_idx].dep_mark = epoch
              nd.push(d_idx)
              nd.push(d_gen)
            }
          }
        }
        st.has_new_deps = true
        st.dep_epoch = epoch
        if sig_slot.dep_mark != epoch {
          sig_slot.dep_mark = epoch
          nd.push(sig_idx)
          nd.push(sig_gen)
          if st.sub_kind == SUBSCRIBER_KIND_EFFECT {
            ignore(
              self.add_eff_edge_raw(sig_idx, sig_gen, st.sub_index, st.sub_gen),
            )
          }
        }
      } else {
        let nd = st.new_deps_buf
        let nd_len = nd.length()
        // If a nested evaluation bumped `self.dep_epoch`, refresh stamps on `nd`.
        let epoch = if self.dep_epoch != st.dep_epoch {
          let e = self.next_dep_epoch()
          for k = 0; k < nd_len; k = k + 2 {
            self.signals[nd[k]].dep_mark = e
          }
          st.dep_epoch = e
          e
        } else {
          st.dep_epoch
        }
        if sig_slot.dep_mark != epoch {
          sig_slot.dep_mark = epoch
          nd.push(sig_idx)
          nd.push(sig_gen)
          if st.sub_kind == SUBSCRIBER_KIND_EFFECT {
            ignore(
              self.add_eff_edge_raw(sig_idx, sig_gen, st.sub_index, st.sub_gen),
            )
          }
        }
      }
    Probe(ps) => {
      let out = ps.out
      let olen = out.length()
      for i = 0; i < olen; i = i + 1 {
        let d = out[i]
        if d.index == sig_idx && d.gen == sig_gen {
          return
        }
      }
      out.push({ index: sig_idx, gen: sig_gen, })
    }
    Untracked => ()
  }
}

///|
/// Fast internal signal tracking avoiding `SignalId` boxing when called from
/// `Atom::get` and `Computed::try_get`.
fn Runtime::track_signal_raw(
  self : Runtime,
  sig_idx : Int32,
  sig_gen : Int32,
) -> Unit {
  let len = self.tracking_stack.length()
  if len == 0 {
    return
  }
  if sig_idx < 0 || sig_idx >= self.signals.length() {
    return
  }
  let sig_slot = self.signals[sig_idx]
  if !sig_slot.is_alive() || sig_slot.gen != sig_gen {
    return
  }
  self.track_signal_slot(sig_idx, sig_gen, sig_slot)
}

///|
/// Records a dependency edge from `id` to the active tracking subscriber, if
/// currently inside a tracking frame and `id` is alive. Fast no-op outside
/// tracking contexts.
pub fn Runtime::track_signal(self : Runtime, id : SignalId) -> Unit {
  if self.tracking_stack.length() == 0 {
    return
  }
  self.track_signal_raw(id.index, id.gen)
}

///|
/// Commits dependency changes for a `FastTrackState` in O(1) on unchanged deps,
/// or O(|old| + |new|) when deps changed.
fn Runtime::commit_fast_track(self : Runtime, st : FastTrackState) -> Unit {
  if st.sub_kind == SUBSCRIBER_KIND_COMPUTED {
    let cslot = self.signals[st.sub_index]
    if cslot.is_alive() && !cslot.is_disposing() && cslot.gen == st.sub_gen {
      match cslot.comp {
        Some(c) =>
          if !st.has_new_deps {
            let pos = st.match_pos
            if c.dep_len == 1 {
              if pos == 0 {
                let dep_idx = c.dep0_index
                let dep_gen = c.dep0_gen
                let sub_pos = c.dep0_sub_pos
                c.dep_len = 0
                c.dep0_index = -1
                self.active_edges -= 1
                let dslot = self.signals[dep_idx]
                if dslot.is_alive() && dslot.gen == dep_gen {
                  self.unlink_sig_sub_at(dslot, sub_pos)
                }
              }
            } else if c.dep_len >= 2 {
              match c.dep_buf {
                Some(old) => {
                  let mut rem = c.dep_len
                  while rem > pos {
                    rem -= 1
                    let l3 = rem * 3
                    let d_idx = old[l3]
                    let d_gen = old[l3 + 1]
                    let sub_pos = old[l3 + 2]
                    old.truncate(l3)
                    self.active_edges -= 1
                    let dslot = self.signals[d_idx]
                    if dslot.is_alive() && dslot.gen == d_gen {
                      self.unlink_sig_sub_at(dslot, sub_pos)
                    }
                  }
                  if rem == 1 {
                    c.dep0_index = old[0]
                    c.dep0_gen = old[1]
                    c.dep0_sub_pos = old[2]
                    old.clear()
                    c.dep_len = 1
                  } else {
                    c.dep_len = rem
                  }
                  if rem <= 1 {
                    c.drop_large_spilled_deps()
                  }
                }
                None => ()
              }
            }
          } else {
            let nd = st.new_deps_buf
            let nd_len = nd.length()
            // Fast path for brand-new Computed (0 existing deps): nd is already deduplicated.
            if c.dep_len == 0 {
              for k = 0; k < nd_len; k = k + 2 {
                let dep_idx = nd[k]
                let dep_gen = nd[k + 1]
                if dep_idx == st.sub_index && dep_gen == st.sub_gen {
                  continue
                }
                let dslot = self.signals[dep_idx]
                if dslot.is_alive() && dslot.gen == dep_gen {
                  self.add_comp_edge_unchecked_raw(
                    dslot,
                    dep_idx,
                    dep_gen,
                    c,
                    st.sub_index,
                    st.sub_gen,
                  )
                }
              }
              return
            }
            let keep_epoch = self.next_dep_epoch()
            for k = 0; k < nd_len; k = k + 2 {
              let dep_idx = nd[k]
              if dep_idx >= 0 && dep_idx < self.signals.length() {
                self.signals[dep_idx].dep_mark = keep_epoch
              }
            }
            if c.dep_len == 1 {
              let d_idx = c.dep0_index
              let d_gen = c.dep0_gen
              if self.signals[d_idx].dep_mark != keep_epoch {
                let sub_pos = c.dep0_sub_pos
                c.dep_len = 0
                c.dep0_index = -1
                self.active_edges -= 1
                let dslot = self.signals[d_idx]
                if dslot.is_alive() && dslot.gen == d_gen {
                  self.unlink_sig_sub_at(dslot, sub_pos)
                }
              }
            } else if c.dep_len >= 2 {
              match c.dep_buf {
                Some(old) => {
                  let mut rem = c.dep_len
                  let mut i = rem - 1
                  while i >= 0 {
                    let i3 = i * 3
                    let d_idx = old[i3]
                    let d_gen = old[i3 + 1]
                    if self.signals[d_idx].dep_mark != keep_epoch {
                      let sub_pos = old[i3 + 2]
                      rem -= 1
                      if i != rem {
                        let l3 = rem * 3
                        let m_idx = old[l3]
                        let m_gen = old[l3 + 1]
                        let m_sp = old[l3 + 2]
                        old[i3] = m_idx
                        old[i3 + 1] = m_gen
                        old[i3 + 2] = m_sp
                        self.set_sig_sub_dep_pos_raw(m_idx, m_gen, m_sp, i)
                      }
                      old.truncate(rem * 3)
                      self.active_edges -= 1
                      let dslot = self.signals[d_idx]
                      if dslot.is_alive() && dslot.gen == d_gen {
                        self.unlink_sig_sub_at(dslot, sub_pos)
                      }
                    }
                    i -= 1
                  }
                  if rem == 1 {
                    c.dep0_index = old[0]
                    c.dep0_gen = old[1]
                    c.dep0_sub_pos = old[2]
                    old.clear()
                    c.dep_len = 1
                  } else {
                    c.dep_len = rem
                  }
                }
                None => ()
              }
            }
            let have_epoch = self.next_dep_epoch()
            if c.dep_len == 1 {
              self.signals[c.dep0_index].dep_mark = have_epoch
            } else if c.dep_len >= 2 {
              match c.dep_buf {
                Some(old) =>
                  for k = 0; k < old.length(); k = k + 3 {
                    self.signals[old[k]].dep_mark = have_epoch
                  }
                None => ()
              }
            }
            for k = 0; k < nd_len; k = k + 2 {
              let dep_idx = nd[k]
              let dep_gen = nd[k + 1]
              if dep_idx == st.sub_index && dep_gen == st.sub_gen {
                continue
              }
              let dslot = self.signals[dep_idx]
              if dslot.is_alive() &&
                dslot.gen == dep_gen &&
                dslot.dep_mark != have_epoch {
                dslot.dep_mark = have_epoch
                self.add_comp_edge_unchecked_raw(
                  dslot,
                  dep_idx,
                  dep_gen,
                  c,
                  st.sub_index,
                  st.sub_gen,
                )
              }
            }
            if c.dep_len <= 1 {
              c.drop_large_spilled_deps()
            }
          }
        None => ()
      }
    }
  } else {
    let eslot = self.effects[st.sub_index]
    if eslot.is_alive() &&
      !eslot.is_disposing() &&
      eslot.gen == st.sub_gen &&
      !eslot.pending_dispose() {
      if !st.has_new_deps {
        let pos = st.match_pos
        if eslot.dep_len == 1 {
          if pos == 0 {
            let dep_idx = eslot.dep0_index
            let dep_gen = eslot.dep0_gen
            let sub_pos = eslot.dep0_sub_pos
            eslot.dep_len = 0
            eslot.dep0_index = -1
            self.active_edges -= 1
            let dslot = self.signals[dep_idx]
            if dslot.is_alive() && dslot.gen == dep_gen {
              self.unlink_sig_sub_at(dslot, sub_pos)
            }
          }
        } else if eslot.dep_len >= 2 {
          match eslot.dep_buf {
            Some(old) => {
              let mut rem = eslot.dep_len
              while rem > pos {
                rem -= 1
                let l3 = rem * 3
                let d_idx = old[l3]
                let d_gen = old[l3 + 1]
                let sub_pos = old[l3 + 2]
                old.truncate(l3)
                self.active_edges -= 1
                let dslot = self.signals[d_idx]
                if dslot.is_alive() && dslot.gen == d_gen {
                  self.unlink_sig_sub_at(dslot, sub_pos)
                }
              }
              if rem == 1 {
                eslot.dep0_index = old[0]
                eslot.dep0_gen = old[1]
                eslot.dep0_sub_pos = old[2]
                old.clear()
                eslot.dep_len = 1
              } else {
                eslot.dep_len = rem
              }
              if rem <= 1 {
                eslot.drop_large_spilled_deps()
              }
            }
            None => ()
          }
        }
      } else {
        let nd = st.new_deps_buf
        let nd_len = nd.length()
        let keep_epoch = self.next_dep_epoch()
        for k = 0; k < nd_len; k = k + 2 {
          let dep_idx = nd[k]
          if dep_idx >= 0 && dep_idx < self.signals.length() {
            self.signals[dep_idx].dep_mark = keep_epoch
          }
        }
        if eslot.dep_len == 1 {
          let d_idx = eslot.dep0_index
          let d_gen = eslot.dep0_gen
          if self.signals[d_idx].dep_mark != keep_epoch {
            let sub_pos = eslot.dep0_sub_pos
            eslot.dep_len = 0
            eslot.dep0_index = -1
            self.active_edges -= 1
            let dslot = self.signals[d_idx]
            if dslot.is_alive() && dslot.gen == d_gen {
              self.unlink_sig_sub_at(dslot, sub_pos)
            }
          }
        } else if eslot.dep_len >= 2 {
          match eslot.dep_buf {
            Some(old) => {
              let mut rem = eslot.dep_len
              let mut i = rem - 1
              while i >= 0 {
                let i3 = i * 3
                let d_idx = old[i3]
                let d_gen = old[i3 + 1]
                if self.signals[d_idx].dep_mark != keep_epoch {
                  let sub_pos = old[i3 + 2]
                  rem -= 1
                  if i != rem {
                    let l3 = rem * 3
                    let m_idx = old[l3]
                    let m_gen = old[l3 + 1]
                    let m_sp = old[l3 + 2]
                    old[i3] = m_idx
                    old[i3 + 1] = m_gen
                    old[i3 + 2] = m_sp
                    self.set_sig_sub_dep_pos_raw(m_idx, m_gen, m_sp, i)
                  }
                  old.truncate(rem * 3)
                  self.active_edges -= 1
                  let dslot = self.signals[d_idx]
                  if dslot.is_alive() && dslot.gen == d_gen {
                    self.unlink_sig_sub_at(dslot, sub_pos)
                  }
                }
                i -= 1
              }
              if rem == 1 {
                eslot.dep0_index = old[0]
                eslot.dep0_gen = old[1]
                eslot.dep0_sub_pos = old[2]
                old.clear()
                eslot.dep_len = 1
              } else {
                eslot.dep_len = rem
              }
            }
            None => ()
          }
        }
        let have_epoch = self.next_dep_epoch()
        if eslot.dep_len == 1 {
          self.signals[eslot.dep0_index].dep_mark = have_epoch
        } else if eslot.dep_len >= 2 {
          match eslot.dep_buf {
            Some(old) =>
              for k = 0; k < old.length(); k = k + 3 {
                self.signals[old[k]].dep_mark = have_epoch
              }
            None => ()
          }
        }
        for k = 0; k < nd_len; k = k + 2 {
          let dep_idx = nd[k]
          let dep_gen = nd[k + 1]
          let dslot = self.signals[dep_idx]
          if dslot.is_alive() &&
            dslot.gen == dep_gen &&
            dslot.dep_mark != have_epoch {
            dslot.dep_mark = have_epoch
            self.add_eff_edge_unchecked_raw(
              dslot,
              dep_idx,
              dep_gen,
              eslot,
              st.sub_index,
              st.sub_gen,
            )
          }
        }
        if eslot.dep_len <= 1 {
          eslot.drop_large_spilled_deps()
        }
      }
    }
  }
}

///|
fn Runtime::has_active_subscriber_subs_raw(
  self : Runtime,
  subs : Array[Int32],
) -> Bool {
  let signals = self.signals
  let effects = self.effects
  let len = subs.length()
  for i = 0; i < len; i = i + 3 {
    let enc = subs[i]
    let sgen = subs[i + 1]
    if enc >= 0 {
      let cslot = signals[enc]
      if cslot.is_alive() && !cslot.is_disposing() && cslot.gen == sgen {
        return true
      }
    } else {
      let eslot = effects[-1 - enc]
      if eslot.is_alive() && !eslot.is_disposing() && eslot.gen == sgen {
        return true
      }
    }
  }
  false
}

///|
fn Runtime::notify_signal_slot(
  self : Runtime,
  idx : Int32,
  slot : SignalSlot,
) -> Unit {
  let slen = slot.sub_len
  if slen == 0 {
    return
  }
  // Fast path outside batch & flush: direct dispatch for sync effects only or
  // linear sync computed chain with zero wave/BFS/copy overhead.
  if self.batch_depth == 0 && !self.flushing {
    if slen == 1 {
      let sub_is_eff = (slot.flags & SIG_FLAG_SUB0_EFFECT) != 0
      let sub_idx = slot.sub0_index
      let sub_gen = slot.sub0_gen
      if sub_is_eff {
        let eslot = self.effects[sub_idx]
        let ef = eslot.flags
        if (ef & (EFF_FLAG_ALIVE | EFF_FLAG_DISPOSING)) != EFF_FLAG_ALIVE ||
          eslot.gen != sub_gen {
          return
        }
        if eslot.scheduler is None && (ef & EFF_FLAG_RUNNING) == 0 {
          self.tx_seq += 1
          slot.last_notify_seq = self.tx_seq
          let tlen = self.tracking_stack.length()
          let need_track_iso = tlen > 0 &&
            !(self.tracking_stack[tlen - 1] is Untracked)
          let need_scope_iso = self.needs_scope_isolation()
          if need_track_iso {
            self.tracking_stack.push(Untracked)
          }
          if need_scope_iso {
            self.push_scope_frame(None)
          }
          self.flushing = true
          match eslot.on_notify {
            Some(cb) =>
              if (ef & EFF_NOTIFY_MASK) == 0 {
                eslot.flags = (
                    ef & (EFF_FLAG_DIRTY | EFF_FLAG_PENDING_RERUN).lnot()
                  ) |
                  EFF_FLAG_RUNNING
                cb()
                let f2 = eslot.flags
                if (f2 & EFF_FLAG_ALIVE) != 0 && eslot.gen == sub_gen {
                  if (f2 & (EFF_FLAG_PENDING_RERUN | EFF_FLAG_DISPOSING)) ==
                    EFF_FLAG_PENDING_RERUN {
                    self.run_effect_reruns(sub_idx, sub_gen, eslot, cb)
                  } else {
                    eslot.flags = f2 &
                      (EFF_FLAG_RUNNING | EFF_FLAG_PENDING_RERUN).lnot()
                  }
                }
              } else {
                self.run_effect_guarded_active(sub_idx, sub_gen, eslot, cb)
              }
            None => eslot.flags = ef & EFF_FLAG_DIRTY.lnot()
          }
          if self.pending_dirty_roots.length() > 0 {
            self.flush_isolated_loop()
          }
          self.flushing = false
          if need_scope_iso {
            self.pop_scope_frame()
          }
          if need_track_iso {
            ignore(self.tracking_stack.pop())
          }
          if self.trim_pending {
            self.maybe_trim()
          }
          return
        }
      } else {
        let cslot = self.signals[sub_idx]
        if (cslot.flags & (SIG_FLAG_ALIVE | SIG_FLAG_DISPOSING)) !=
          SIG_FLAG_ALIVE ||
          cslot.gen != sub_gen {
          return
        }
        match cslot.comp {
          Some(c0) =>
            if c0.scheduler is None && !c0.evaluating() {
              // Pre-scan to verify a pure acyclic linear sync computed chain
              // (optionally terminating in a single sync effect) and mark
              // downstream nodes `Check` so mid-eval `try_get()` sees exact
              // Kahn wave semantics (including indirect cycle detection).
              let chain_idx = self.chain_idx_buf
              let chain_gen = self.chain_gen_buf
              chain_idx.clear()
              chain_gen.clear()
              let cmark = self.next_wave_mark_epoch()
              let mut scan_idx = sub_idx
              let mut scan_gen = sub_gen
              let mut tail_eff_idx : Int32 = -1
              let mut tail_eff_gen : Int32 = 0
              let mut pure_chain = true
              let signals = self.signals
              let effects = self.effects
              while true {
                let cs = signals[scan_idx]
                if !cs.is_alive() || cs.is_disposing() || cs.gen != scan_gen {
                  pure_chain = false
                  break
                }
                match cs.comp {
                  Some(cc) => {
                    if cc.evaluating() ||
                      cc.scheduler is Some(_) ||
                      cc.wave_child_mark == cmark {
                      pure_chain = false
                      break
                    }
                    cc.wave_child_mark = cmark
                    chain_idx.push(scan_idx)
                    chain_gen.push(scan_gen)
                    let nlen = cs.sub_len
                    if nlen == 0 {
                      break
                    }
                    if nlen == 1 {
                      if (cs.flags & SIG_FLAG_SUB0_EFFECT) == 0 {
                        scan_idx = cs.sub0_index
                        scan_gen = cs.sub0_gen
                        continue
                      } else {
                        let es = effects[cs.sub0_index]
                        if es.is_alive() &&
                          !es.is_disposing() &&
                          es.gen == cs.sub0_gen &&
                          es.scheduler is None &&
                          !es.running() {
                          tail_eff_idx = cs.sub0_index
                          tail_eff_gen = cs.sub0_gen
                          break
                        } else {
                          pure_chain = false
                          break
                        }
                      }
                    }
                    pure_chain = false
                    break
                  }
                  None => {
                    pure_chain = false
                    break
                  }
                }
              }
              if pure_chain {
                self.tx_seq += 1
                slot.last_notify_seq = self.tx_seq
                let clen = chain_idx.length()
                signals[chain_idx[0]].comp.unwrap().set_state(STATE_DIRTY)
                for k = 1; k < clen; k = k + 1 {
                  let cc = signals[chain_idx[k]].comp.unwrap()
                  if cc.state() == STATE_CLEAN {
                    cc.set_state(STATE_CHECK)
                  }
                }
                let tlen = self.tracking_stack.length()
                let need_track_iso = tlen > 0 &&
                  !(self.tracking_stack[tlen - 1] is Untracked)
                let need_scope_iso = self.needs_scope_isolation()
                if need_track_iso {
                  self.tracking_stack.push(Untracked)
                }
                if need_scope_iso {
                  self.push_scope_frame(None)
                }
                self.flushing = true
                let mut propagated = true
                let mut k = 0
                while k < clen {
                  let cidx = chain_idx[k]
                  let cgen = chain_gen[k]
                  let cs = signals[cidx]
                  if !cs.is_alive() || cs.is_disposing() || cs.gen != cgen {
                    propagated = false
                    break
                  }
                  let cc = cs.comp.unwrap()
                  if cc.state() == STATE_CLEAN {
                    k += 1
                    continue
                  }
                  let changed = if cc.state() == STATE_DIRTY {
                    self.eval_computed_slot(cidx, cgen, cs, cc)
                  } else {
                    false
                  }
                  if cs.is_alive() && cs.gen == cgen {
                    cc.set_state(STATE_CLEAN)
                  }
                  if !changed ||
                    !cs.is_alive() ||
                    cs.is_disposing() ||
                    cs.gen != cgen {
                    propagated = false
                    break
                  }
                  if k + 1 < clen {
                    let nidx = chain_idx[k + 1]
                    let ns = signals[nidx]
                    if ns.is_alive() && ns.gen == chain_gen[k + 1] {
                      ns.comp.unwrap().set_state(STATE_DIRTY)
                    }
                  }
                  k += 1
                }
                for r = k; r < clen; r = r + 1 {
                  let cidx = chain_idx[r]
                  let cs = signals[cidx]
                  if cs.is_alive() && cs.gen == chain_gen[r] {
                    cs.comp.unwrap().set_state(STATE_CLEAN)
                  }
                }
                chain_idx.clear()
                chain_gen.clear()
                if propagated && tail_eff_idx >= 0 {
                  let es = effects[tail_eff_idx]
                  if es.is_alive() &&
                    !es.is_disposing() &&
                    es.gen == tail_eff_gen &&
                    !es.running() {
                    match es.on_notify {
                      Some(cb) =>
                        self.run_effect_guarded_active(
                          tail_eff_idx, tail_eff_gen, es, cb,
                        )
                      None => es.flags = es.flags & EFF_FLAG_DIRTY.lnot()
                    }
                  }
                }
                if self.pending_dirty_roots.length() > 0 {
                  self.flush_isolated_loop()
                }
                self.flushing = false
                if need_scope_iso {
                  self.pop_scope_frame()
                }
                if need_track_iso {
                  ignore(self.tracking_stack.pop())
                }
                if self.trim_pending {
                  self.maybe_trim()
                }
                return
              } else {
                chain_idx.clear()
                chain_gen.clear()
              }
            }
          None => ()
        }
      }
    } else if slot.comp_sub_count == 0 {
      // Multi-effect fast path (slen > 1): check if all active subscribers are
      // sync effects already in ascending `(owner_depth, creation_seq)` order,
      // copying raw indices into reusable `chain_idx_buf`/`chain_gen_buf`
      // (zero EffectId alloc).
      let subs = slot.sub_buf.unwrap()
      let subs_len = subs.length()
      let eidxs = self.chain_idx_buf
      let egens = self.chain_gen_buf
      eidxs.clear()
      egens.clear()
      let effects = self.effects
      let mut all_ordered_sync = true
      let mut prev_depth : Int32 = -2147483648
      let mut prev_seq : Int32 = -2147483648
      for j = 0; j < subs_len; j = j + 3 {
        let eidx = -1 - subs[j]
        let egen = subs[j + 1]
        let es = effects[eidx]
        let ef = es.flags
        if (ef & (EFF_FLAG_ALIVE | EFF_FLAG_DISPOSING)) != EFF_FLAG_ALIVE ||
          es.gen != egen {
          continue
        }
        if (ef & EFF_FLAG_RUNNING) != 0 || es.scheduler is Some(_) {
          all_ordered_sync = false
          break
        }
        let d = es.owner_depth
        let sq = es.creation_seq
        if d < prev_depth || (d == prev_depth && sq < prev_seq) {
          all_ordered_sync = false
          break
        }
        prev_depth = d
        prev_seq = sq
        eidxs.push(eidx)
        egens.push(egen)
      }
      if all_ordered_sync {
        let elen = eidxs.length()
        if elen == 0 {
          return
        }
        self.tx_seq += 1
        slot.last_notify_seq = self.tx_seq
        let tlen = self.tracking_stack.length()
        let need_track_iso = tlen > 0 &&
          !(self.tracking_stack[tlen - 1] is Untracked)
        let need_scope_iso = self.needs_scope_isolation()
        if need_track_iso {
          self.tracking_stack.push(Untracked)
        }
        if need_scope_iso {
          self.push_scope_frame(None)
        }
        self.flushing = true
        for k = 0; k < elen; k = k + 1 {
          let eidx = eidxs[k]
          let egen = egens[k]
          let es = effects[eidx]
          let ef = es.flags
          if (ef & (EFF_FLAG_ALIVE | EFF_FLAG_DISPOSING | EFF_FLAG_RUNNING)) ==
            EFF_FLAG_ALIVE &&
            es.gen == egen {
            match es.on_notify {
              Some(cb) =>
                if (ef & EFF_NOTIFY_MASK) == 0 {
                  es.flags = (
                      ef & (EFF_FLAG_DIRTY | EFF_FLAG_PENDING_RERUN).lnot()
                    ) |
                    EFF_FLAG_RUNNING
                  cb()
                  let f2 = es.flags
                  if (f2 & EFF_FLAG_ALIVE) != 0 && es.gen == egen {
                    if (f2 & (EFF_FLAG_PENDING_RERUN | EFF_FLAG_DISPOSING)) ==
                      EFF_FLAG_PENDING_RERUN {
                      self.run_effect_reruns(eidx, egen, es, cb)
                    } else {
                      es.flags = f2 &
                        (EFF_FLAG_RUNNING | EFF_FLAG_PENDING_RERUN).lnot()
                    }
                  }
                } else {
                  self.run_effect_guarded_active(eidx, egen, es, cb)
                }
              None => es.flags = ef & EFF_FLAG_DIRTY.lnot()
            }
          }
        }
        eidxs.clear()
        egens.clear()
        if self.pending_dirty_roots.length() > 0 {
          self.flush_isolated_loop()
        }
        self.flushing = false
        if need_scope_iso {
          self.pop_scope_frame()
        }
        if need_track_iso {
          ignore(self.tracking_stack.pop())
        }
        if self.trim_pending {
          self.maybe_trim()
        }
        return
      }
      eidxs.clear()
      egens.clear()
    }
  }
  let has_active = if slen == 1 {
    if (slot.flags & SIG_FLAG_SUB0_EFFECT) != 0 {
      let es = self.effects[slot.sub0_index]
      es.is_alive() && !es.is_disposing() && es.gen == slot.sub0_gen
    } else {
      let cs = self.signals[slot.sub0_index]
      cs.is_alive() && !cs.is_disposing() && cs.gen == slot.sub0_gen
    }
  } else {
    self.has_active_subscriber_subs_raw(slot.sub_buf.unwrap())
  }
  if !has_active {
    return
  }
  self.tx_seq += 1
  slot.last_notify_seq = self.tx_seq
  if !slot.dirty_queued() {
    slot.flags = slot.flags | SIG_FLAG_DIRTY_QUEUED
    self.pending_dirty_roots.push(idx)
  }
  if self.batch_depth > 0 || self.flushing {
    return
  }
  self.flush()
}

///|
fn Runtime::notify_signal_raw(self : Runtime, idx : Int32, gen : Int32) -> Unit {
  if idx < 0 || idx >= self.signals.length() {
    return
  }
  let slot = self.signals[idx]
  if !slot.is_alive() || slot.gen != gen {
    return
  }
  if slot.sub_len == 0 {
    return
  }
  self.notify_signal_slot(idx, slot)
}

///|
/// Notifies all live subscribers currently attached to `id` via glitch-free
/// topological propagation (deferred if inside a `batch` or active flush wave).
/// Safe no-op on stale or disposed signal handles.
pub fn Runtime::notify_signal(self : Runtime, id : SignalId) -> Unit {
  self.notify_signal_raw(id.index, id.gen)
}

///|
fn Runtime::add_comp_edge_unchecked_raw(
  self : Runtime,
  sig_slot : SignalSlot,
  sig_idx : Int32,
  sig_gen : Int32,
  comp : ComputedData,
  comp_idx : Int32,
  comp_gen : Int32,
) -> Unit {
  if sig_slot.sub_len == 0 && comp.dep_len == 0 {
    sig_slot.flags = sig_slot.flags & SIG_FLAG_SUB0_EFFECT.lnot()
    sig_slot.sub0_index = comp_idx
    sig_slot.sub0_gen = comp_gen
    sig_slot.sub0_dep_pos = 0
    sig_slot.sub_len = 1
    sig_slot.comp_sub_count += 1
    comp.dep0_index = sig_idx
    comp.dep0_gen = sig_gen
    comp.dep0_sub_pos = 0
    comp.dep_len = 1
    self.active_edges += 1
    self.created_edges += 1
    return
  }
  let dep_pos = comp.dep_len
  let sub_pos = sig_slot.push_sub_raw(
    SUBSCRIBER_KIND_COMPUTED,
    comp_idx,
    comp_gen,
    dep_pos,
  )
  sig_slot.comp_sub_count += 1
  ignore(comp.push_dep_raw(sig_idx, sig_gen, sub_pos))
  self.active_edges += 1
  self.created_edges += 1
}

///|
fn Runtime::add_eff_edge_unchecked_raw(
  self : Runtime,
  sig_slot : SignalSlot,
  sig_idx : Int32,
  sig_gen : Int32,
  eff_slot : EffectSlot,
  eff_idx : Int32,
  eff_gen : Int32,
) -> Unit {
  if sig_slot.sub_len == 0 && eff_slot.dep_len == 0 {
    sig_slot.flags = sig_slot.flags | SIG_FLAG_SUB0_EFFECT
    sig_slot.sub0_index = eff_idx
    sig_slot.sub0_gen = eff_gen
    sig_slot.sub0_dep_pos = 0
    sig_slot.sub_len = 1
    eff_slot.dep0_index = sig_idx
    eff_slot.dep0_gen = sig_gen
    eff_slot.dep0_sub_pos = 0
    eff_slot.dep_len = 1
    self.active_edges += 1
    self.created_edges += 1
    return
  }
  let dep_pos = eff_slot.dep_len
  let sub_pos = sig_slot.push_sub_raw(
    SUBSCRIBER_KIND_EFFECT,
    eff_idx,
    eff_gen,
    dep_pos,
  )
  ignore(eff_slot.push_dep_raw(sig_idx, sig_gen, sub_pos))
  self.active_edges += 1
  self.created_edges += 1
}

///|
fn Runtime::add_eff_edge_raw(
  self : Runtime,
  sig_idx : Int32,
  sig_gen : Int32,
  eff_idx : Int32,
  eff_gen : Int32,
) -> Bool {
  if sig_idx < 0 || sig_idx >= self.signals.length() {
    return false
  }
  let sig_slot = self.signals[sig_idx]
  if !sig_slot.is_alive() || sig_slot.gen != sig_gen {
    return false
  }
  if eff_idx < 0 || eff_idx >= self.effects.length() {
    return false
  }
  let eff_slot = self.effects[eff_idx]
  if !eff_slot.is_alive() || eff_slot.gen != eff_gen {
    return false
  }
  let dlen = eff_slot.dep_len
  if dlen == 1 {
    if eff_slot.dep0_index == sig_idx && eff_slot.dep0_gen == sig_gen {
      return false
    }
  } else if dlen >= 2 {
    match eff_slot.dep_buf {
      Some(deps) =>
        for i = 0; i < deps.length(); i = i + 3 {
          if deps[i] == sig_idx && deps[i + 1] == sig_gen {
            return false
          }
        }
      None => ()
    }
  }
  self.add_eff_edge_unchecked_raw(
    sig_slot, sig_idx, sig_gen, eff_slot, eff_idx, eff_gen,
  )
  true
}

///|
/// Runs the initial evaluation for a newly allocated `Computed` signal slot
/// inside a dedicated child evaluation scope and dependency tracking frame.
fn[T] Runtime::eval_computed_initial_plain(
  self : Runtime,
  id : SignalId,
  getter : () -> T,
) -> T {
  let sub_id = SubscriberId::from_computed(id)
  let slot = self.signals[id.index]
  let c = slot.comp.unwrap()
  let eval_scope = self.alloc_eval_scope(sub_id, slot.owner_idx)
  c.eval_scope = Some(eval_scope)
  c.cflags = c.cflags | COMP_FLAG_EVALUATING
  c.in_eval_stack += 1
  c.last_eval_seq = self.tx_seq
  self.eval_stack.push(id.index)
  self.eval_stack.push(id.gen)
  self.push_scope_frame(Some(eval_scope))
  let st = self.push_fast_track_signal(id.index, id.gen, c)
  let result = getter()
  self.pop_and_finish_fast_track(st, true)
  self.pop_scope_frame()
  self.eval_stack.truncate(self.eval_stack.length() - 2)
  if self.is_signal_alive(id) {
    c.cflags = c.cflags & COMP_FLAG_EVALUATING.lnot()
    c.in_eval_stack -= 1
  }
  result
}

///|
fn[T] Runtime::eval_computed_initial(
  self : Runtime,
  id : SignalId,
  getter : (TrackContext) -> T,
) -> T {
  let sub_id = SubscriberId::from_computed(id)
  let slot = self.signals[id.index]
  let c = slot.comp.unwrap()
  let eval_scope = self.alloc_eval_scope(sub_id, slot.owner_idx)
  c.eval_scope = Some(eval_scope)
  c.cflags = c.cflags | COMP_FLAG_EVALUATING
  c.in_eval_stack += 1
  c.last_eval_seq = self.tx_seq
  self.eval_stack.push(id.index)
  self.eval_stack.push(id.gen)
  self.push_scope_frame(Some(eval_scope))
  let st = self.push_fast_track_signal(id.index, id.gen, c)
  let result = getter({ rt: self, eval_scope, })
  self.pop_and_finish_fast_track(st, true)
  self.pop_scope_frame()
  self.eval_stack.truncate(self.eval_stack.length() - 2)
  if self.is_signal_alive(id) {
    c.cflags = c.cflags & COMP_FLAG_EVALUATING.lnot()
    c.in_eval_stack -= 1
  }
  result
}

///|
fn Runtime::eval_computed_slot(
  self : Runtime,
  idx : Int32,
  gen : Int32,
  slot : SignalSlot,
  c : ComputedData,
) -> Bool {
  if c.evaluating() {
    return false
  }
  c.cflags = c.cflags | COMP_FLAG_EVALUATING
  c.in_eval_stack += 1
  let mut reused_scope : ScopeId? = None
  match c.eval_scope {
    Some(sid) =>
      if self.is_scope_active(sid) {
        if self.scopes[sid.index].is_empty() {
          reused_scope = Some(sid)
        } else {
          c.eval_scope = None
          self.dispose_scope(sid)
        }
      } else {
        c.eval_scope = None
        self.dispose_scope(sid)
      }
    None => ()
  }
  if (slot.flags & (SIG_FLAG_ALIVE | SIG_FLAG_DISPOSING)) != SIG_FLAG_ALIVE ||
    slot.gen != gen {
    if slot.is_alive() && slot.gen == gen {
      c.cflags = c.cflags & COMP_FLAG_EVALUATING.lnot()
      c.in_eval_stack -= 1
    }
    return false
  }
  if c.scheduler is Some(_) {
    c.set_state(STATE_CLEAN)
    c.cflags = c.cflags & COMP_FLAG_PENDING_RERUN.lnot()
  }
  let eval_fn = match c.eval_fn {
    Some(f) => f
    None => {
      c.cflags = c.cflags & COMP_FLAG_EVALUATING.lnot()
      c.in_eval_stack -= 1
      return false
    }
  }
  let new_eval_scope = match reused_scope {
    Some(sid) => sid
    None => {
      let sub_id : SubscriberId = {
        kind: SUBSCRIBER_KIND_COMPUTED,
        index: idx,
        gen,
      }
      let sid = self.alloc_eval_scope(sub_id, slot.owner_idx)
      c.eval_scope = Some(sid)
      sid
    }
  }
  c.last_eval_seq = self.tx_seq
  self.push_scope_frame(Some(new_eval_scope))
  let st = self.push_fast_track_signal(idx, gen, c)
  let result = eval_fn()
  self.pop_and_finish_fast_track(st, true)
  self.pop_scope_frame()
  if slot.is_alive() && slot.gen == gen {
    c.cflags = c.cflags & COMP_FLAG_EVALUATING.lnot()
    c.in_eval_stack -= 1
  }
  result
}

///|
fn Runtime::eval_computed_raw(self : Runtime, idx : Int32, gen : Int32) -> Bool {
  if idx < 0 || idx >= self.signals.length() {
    return false
  }
  let slot = self.signals[idx]
  if (slot.flags & (SIG_FLAG_ALIVE | SIG_FLAG_DISPOSING)) != SIG_FLAG_ALIVE ||
    slot.gen != gen {
    return false
  }
  match slot.comp {
    Some(c) => self.eval_computed_slot(idx, gen, slot, c)
    None => false
  }
}

///|
/// Enqueues a custom-scheduled `Computed` if it is not already queued under
/// its scheduler's current epoch.
fn Runtime::enqueue_scheduled_raw(
  self : Runtime,
  idx : Int32,
  gen : Int32,
) -> Unit {
  if idx < 0 || idx >= self.signals.length() {
    return
  }
  let slot = self.signals[idx]
  if !slot.is_alive() || slot.is_disposing() || slot.gen != gen {
    return
  }
  match slot.comp {
    Some(c) =>
      match c.scheduler {
        Some(sched) =>
          if !c.is_currently_scheduled() {
            c.cflags = c.cflags | COMP_FLAG_SCHEDULED
            c.scheduled_epoch = sched.epoch()
            self.active_scheduled_queue.push(idx)
            self.active_scheduled_queue.push(gen)
          }
        None => ()
      }
    None => ()
  }
}

///|
/// Releases recorded wave children for a completed or mid-wave-disposed
/// synchronous `Computed`, balancing Mark-phase `dirty_in_degree` 1-to-1.
fn Runtime::release_one_wave_child_raw(
  self : Runtime,
  cidx : Int32,
  cgen : Int32,
  changed : Bool,
) -> Unit {
  if cidx < 0 || cidx >= self.signals.length() {
    return
  }
  let child = self.signals[cidx]
  if (child.flags & (SIG_FLAG_ALIVE | SIG_FLAG_DISPOSING)) != SIG_FLAG_ALIVE ||
    child.gen != cgen {
    return
  }
  match child.comp {
    Some(cc) =>
      match cc.scheduler {
        Some(_) =>
          if changed {
            cc.set_state(STATE_DIRTY)
            self.enqueue_scheduled_raw(cidx, cgen)
          }
        None =>
          if cc.in_wave() && !cc.wave_done() {
            if changed {
              cc.set_state(STATE_DIRTY)
            }
            cc.dirty_in_degree -= 1
            if cc.dirty_in_degree <= 0 {
              self.active_ready_queue.push(cidx)
              self.active_ready_queue.push(cgen)
            }
          }
      }
    None => ()
  }
}

///|
fn Runtime::release_wave_children_raw(
  self : Runtime,
  children : Array[Int32],
  changed : Bool,
) -> Unit {
  for i = 0; i < children.length(); i = i + 2 {
    self.release_one_wave_child_raw(children[i], children[i + 1], changed)
  }
}

///|
fn Runtime::pull_computed_deps(self : Runtime, id : SignalId) -> SignalId? {
  let slot = self.signals[id.index]
  let c = match slot.comp {
    Some(c) => c
    None => return None
  }
  let dlen = c.dep_len
  if dlen == 0 {
    return None
  }
  if dlen == 1 {
    let dep_idx = c.dep0_index
    let dep_gen = c.dep0_gen
    let mut blocked_by_cycle : SignalId? = None
    c.in_eval_stack += 1
    self.eval_stack.push(id.index)
    self.eval_stack.push(id.gen)
    defer {
      self.eval_stack.truncate(self.eval_stack.length() - 2)
      if self.is_signal_alive(id) {
        c.in_eval_stack -= 1
      }
    }
    if dep_idx >= 0 && dep_idx < self.signals.length() {
      let dslot = self.signals[dep_idx]
      if dslot.is_alive() &&
        dslot.gen == dep_gen &&
        dslot.kind() == KIND_COMPUTED {
        match dslot.comp {
          Some(dc) =>
            if dc.scheduler is None {
              let dep_id : SignalId = { index: dep_idx, gen: dep_gen, }
              if dc.in_eval_stack > 0 {
                blocked_by_cycle = Some(dep_id)
              } else if dc.state() != STATE_CLEAN {
                self.ensure_computed_fresh(dep_id) catch {
                  CoreError::CyclicDependency(cyc_id) =>
                    blocked_by_cycle = Some(cyc_id)
                }
              }
            }
          None => ()
        }
      }
    }
    return blocked_by_cycle
  }
  let deps_snapshot = match c.dep_buf {
    Some(arr) => arr.copy()
    None => return None
  }
  let mut blocked_by_cycle : SignalId? = None
  c.in_eval_stack += 1
  self.eval_stack.push(id.index)
  self.eval_stack.push(id.gen)
  defer {
    self.eval_stack.truncate(self.eval_stack.length() - 2)
    if self.is_signal_alive(id) {
      c.in_eval_stack -= 1
    }
  }
  for i = 0; i < deps_snapshot.length(); i = i + 3 {
    if !self.is_signal_alive(id) || c.state() != STATE_CHECK {
      break
    }
    let dep_idx = deps_snapshot[i]
    let dep_gen = deps_snapshot[i + 1]
    if dep_idx >= 0 && dep_idx < self.signals.length() {
      let dslot = self.signals[dep_idx]
      if dslot.is_alive() &&
        dslot.gen == dep_gen &&
        dslot.kind() == KIND_COMPUTED {
        match dslot.comp {
          Some(dc) =>
            if dc.scheduler is None {
              let dep_id : SignalId = { index: dep_idx, gen: dep_gen, }
              if dc.in_eval_stack > 0 {
                if blocked_by_cycle is None {
                  blocked_by_cycle = Some(dep_id)
                }
              } else if dc.state() != STATE_CLEAN {
                self.ensure_computed_fresh(dep_id) catch {
                  CoreError::CyclicDependency(cyc_id) =>
                    if blocked_by_cycle is None {
                      blocked_by_cycle = Some(cyc_id)
                    }
                }
              }
            }
          None => ()
        }
      }
    }
  }
  blocked_by_cycle
}

///|
/// On-demand pull ensuring a synchronous `Computed` signal is up to date when
/// dynamically read mid-wave, while detecting direct and indirect cycles.
fn Runtime::ensure_computed_fresh(
  self : Runtime,
  id : SignalId,
) -> Unit raise CoreError {
  if !self.is_signal_active(id) {
    return
  }
  let slot = self.signals[id.index]
  if slot.kind() != KIND_COMPUTED {
    return
  }
  let c = match slot.comp {
    Some(c) => c
    None => return
  }
  if c.scheduler is Some(_) || c.state() == STATE_CLEAN {
    return
  }
  if c.in_eval_stack > 0 {
    raise CoreError::CyclicDependency(id)
  }
  self.with_isolated_context(fn() raise CoreError {
    if c.state() == STATE_CHECK {
      let blocked_by_cycle = self.pull_computed_deps(id)
      if !self.is_signal_alive(id) {
        return
      }
      if c.state() == STATE_CHECK {
        match blocked_by_cycle {
          Some(cyc_id) => raise CoreError::CyclicDependency(cyc_id)
          None => ()
        }
      }
    }
    self.process_wave_computed_raw(id.index, id.gen)
  })
}

///|
/// Processes one synchronous `Computed` node in the current topological wave:
/// evaluates if `Dirty` (or skips on early cutoff if still `Check`), marks
/// `Clean` and `wave_done`, and propagates change/in-degree decrements to its
/// wave children and attached effects.
fn Runtime::process_wave_computed_raw(
  self : Runtime,
  idx : Int32,
  gen : Int32,
) -> Unit {
  if idx < 0 || idx >= self.signals.length() {
    return
  }
  let slot = self.signals[idx]
  if (slot.flags & (SIG_FLAG_ALIVE | SIG_FLAG_DISPOSING)) != SIG_FLAG_ALIVE ||
    slot.gen != gen {
    return
  }
  let c = match slot.comp {
    Some(c) => c
    None => return
  }
  let cf = c.cflags
  if (cf & (COMP_FLAG_WAVE_DONE | COMP_FLAG_EVALUATING)) != 0 {
    return
  }
  let changed = if (cf & COMP_STATE_MASK) == STATE_DIRTY {
    self.eval_computed_slot(idx, gen, slot, c)
  } else {
    false
  }
  if (slot.flags & (SIG_FLAG_ALIVE | SIG_FLAG_DISPOSING)) != SIG_FLAG_ALIVE ||
    slot.gen != gen {
    // Disposed during eval_computed: dispose_signal already released wave_children.
    return
  }
  c.cflags = (c.cflags & COMP_STATE_MASK.lnot()) | COMP_FLAG_WAVE_DONE
  // Propagate to recorded wave children (1-to-1 with Mark phase in-degree increments).
  match c.wave_children {
    Some(wc) => {
      let wlen = wc.length()
      if wlen == 2 {
        let cidx = wc[0]
        let cgen = wc[1]
        wc.clear()
        self.release_one_wave_child_raw(cidx, cgen, changed)
      } else if wlen > 2 {
        let children = wc.copy()
        wc.clear()
        self.release_wave_children_raw(children, changed)
      }
    }
    None => ()
  }
  if changed && slot.is_alive() && !slot.is_disposing() && slot.gen == gen {
    let slen = slot.sub_len
    if slen > slot.comp_sub_count {
      if slen == 1 {
        if (slot.flags & SIG_FLAG_SUB0_EFFECT) != 0 {
          let eidx = slot.sub0_index
          let egen = slot.sub0_gen
          let eslot = self.effects[eidx]
          if eslot.is_alive() && !eslot.is_disposing() && eslot.gen == egen {
            eslot.flags = eslot.flags | EFF_FLAG_DIRTY
            if !eslot.in_wave() {
              eslot.flags = eslot.flags | EFF_FLAG_IN_WAVE
              self.active_wave_effects.push(eidx)
              self.active_wave_effect_gens.push(egen)
            }
          }
        }
      } else {
        match slot.sub_buf {
          Some(subs) =>
            for i = 0; i < subs.length(); i = i + 3 {
              let enc = subs[i]
              if enc < 0 {
                let eidx = -1 - enc
                let egen = subs[i + 1]
                let eslot = self.effects[eidx]
                if eslot.is_alive() &&
                  !eslot.is_disposing() &&
                  eslot.gen == egen {
                  eslot.flags = eslot.flags | EFF_FLAG_DIRTY
                  if !eslot.in_wave() {
                    eslot.flags = eslot.flags | EFF_FLAG_IN_WAVE
                    self.active_wave_effects.push(eidx)
                    self.active_wave_effect_gens.push(egen)
                  }
                }
              }
            }
          None => ()
        }
      }
    }
  }
}

///|
/// Executes a scheduled `Computed` when its custom `Scheduler` flushes.
/// Safely skips if disposed or already clean; guards against same-node
/// re-entry (even from an unguarded external `Scheduler`) by recording
/// `pending_rerun` and converging sequentially once the outer frame exits.
fn Runtime::run_scheduled_computed_raw(
  self : Runtime,
  idx : Int32,
  gen : Int32,
) -> Unit {
  self.with_isolated_context(fn() {
    if idx < 0 || idx >= self.signals.length() {
      return
    }
    let slot = self.signals[idx]
    if !slot.is_alive() || slot.is_disposing() || slot.gen != gen {
      return
    }
    let c = match slot.comp {
      Some(c) => c
      None => return
    }
    c.cflags = c.cflags & COMP_FLAG_SCHEDULED.lnot()
    if c.evaluating() {
      if c.state() != STATE_CLEAN {
        c.cflags = c.cflags | COMP_FLAG_PENDING_RERUN
      }
      return
    }
    if c.state() == STATE_CLEAN {
      return
    }
    let mut any_changed = false
    let mut iters : Int32 = 0
    while slot.is_alive() && !slot.is_disposing() && slot.gen == gen {
      if iters == 0 {
        if c.state() == STATE_CLEAN {
          break
        }
      } else if !c.pending_rerun() {
        break
      }
      iters += 1
      if iters > MAX_FLUSH_WAVES {
        c.set_state(STATE_CLEAN)
        c.cflags = c.cflags & COMP_FLAG_PENDING_RERUN.lnot()
        abort("Computed exceeded maximum re-entrant evaluation limit")
      }
      c.set_state(STATE_CLEAN)
      c.cflags = c.cflags & COMP_FLAG_PENDING_RERUN.lnot()
      let changed = self.eval_computed_raw(idx, gen)
      if changed {
        any_changed = true
      }
    }
    if any_changed &&
      slot.is_alive() &&
      !slot.is_disposing() &&
      slot.gen == gen &&
      slot.sub_len > 0 {
      self.notify_signal_raw(idx, gen)
    }
  })
  if self.trim_pending {
    self.maybe_trim()
  }
}

///|
fn Runtime::run_effect_reruns(
  self : Runtime,
  idx : Int32,
  gen : Int32,
  slot : EffectSlot,
  cb : () -> Unit,
) -> Unit {
  let mut iters : Int32 = 1
  while true {
    let f = slot.flags
    if (f & (EFF_FLAG_ALIVE | EFF_FLAG_DISPOSING | EFF_FLAG_PENDING_RERUN)) !=
      (EFF_FLAG_ALIVE | EFF_FLAG_PENDING_RERUN) ||
      slot.gen != gen {
      break
    }
    iters += 1
    if iters > MAX_FLUSH_WAVES {
      slot.flags = f &
        (EFF_FLAG_DIRTY | EFF_FLAG_PENDING_RERUN | EFF_FLAG_RUNNING).lnot()
      abort("Effect exceeded maximum re-entrant execution limit")
    }
    slot.flags = f & (EFF_FLAG_DIRTY | EFF_FLAG_PENDING_RERUN).lnot()
    let nm = f & EFF_NOTIFY_MASK
    if nm == 0 {
      cb()
    } else if nm == EFFECT_NOTIFY_AUTORUN_LAZY << EFF_NOTIFY_SHIFT {
      self.run_tracked_autorun_lazy({ index: idx, gen, }, cb)
    } else {
      self.run_tracked_autorun({ index: idx, gen, }, cb)
    }
  }
  let f_end = slot.flags
  if (f_end & EFF_FLAG_ALIVE) == 0 || slot.gen != gen {
    return
  }
  slot.flags = f_end & (EFF_FLAG_RUNNING | EFF_FLAG_PENDING_RERUN).lnot()
}

///|
/// Executes an effect callback under single-frame re-entry protection on an
/// already-resolved `EffectSlot`, hoisting slot lookup, dispatching directly
/// on `slot.notify_kind()`, and eliminating redundant liveness checks and
/// `EffectId` allocations on the non-reentrant common path.
fn Runtime::run_effect_guarded_active(
  self : Runtime,
  idx : Int32,
  gen : Int32,
  slot : EffectSlot,
  cb : () -> Unit,
) -> Unit {
  let f0 = slot.flags
  if (f0 & EFF_FLAG_RUNNING) != 0 {
    slot.flags = (f0 & EFF_FLAG_DIRTY.lnot()) | EFF_FLAG_PENDING_RERUN
    return
  }
  slot.flags = (f0 & (EFF_FLAG_DIRTY | EFF_FLAG_PENDING_RERUN).lnot()) |
    EFF_FLAG_RUNNING
  let nm = f0 & EFF_NOTIFY_MASK
  if nm == 0 {
    cb()
  } else if nm == EFFECT_NOTIFY_AUTORUN_LAZY << EFF_NOTIFY_SHIFT {
    self.run_tracked_autorun_lazy({ index: idx, gen, }, cb)
  } else {
    self.run_tracked_autorun({ index: idx, gen, }, cb)
  }
  let f1 = slot.flags
  if (f1 & EFF_FLAG_ALIVE) == 0 || slot.gen != gen {
    return
  }
  if (f1 & (EFF_FLAG_PENDING_RERUN | EFF_FLAG_DISPOSING)) ==
    EFF_FLAG_PENDING_RERUN {
    self.run_effect_reruns(idx, gen, slot, cb)
  } else {
    slot.flags = f1 & (EFF_FLAG_RUNNING | EFF_FLAG_PENDING_RERUN).lnot()
  }
}

///|
fn Runtime::run_effect_guarded_slot(
  self : Runtime,
  idx : Int32,
  gen : Int32,
  slot : EffectSlot,
  cb : () -> Unit,
) -> Unit {
  if !slot.is_alive() || slot.is_disposing() || slot.gen != gen {
    return
  }
  self.run_effect_guarded_active(idx, gen, slot, cb)
}

///|
/// Executes an effect callback under single-frame re-entry protection so no
/// `Effect` can concurrently/nestedly enter two active execution frames or
/// overwrite its single-owner `eval_scope`.
fn Runtime::run_effect_guarded(
  self : Runtime,
  id : EffectId,
  cb : () -> Unit,
) -> Unit {
  let idx = id.index
  if idx < 0 || idx >= self.effects.length() {
    return
  }
  self.run_effect_guarded_slot(idx, id.gen, self.effects[idx], cb)
}

///|
/// Executes a custom-scheduled `Effect` when its `Scheduler` flushes.
/// Safely skips if disposed or already clean; guards against same-node
/// re-entry (even from an unguarded external `Scheduler`) by recording
/// `pending_rerun` and converging sequentially once the outer frame exits.
fn Runtime::run_scheduled_effect(self : Runtime, id : EffectId) -> Unit {
  self.with_isolated_context(fn() {
    let idx = id.index
    if idx < 0 || idx >= self.effects.length() {
      return
    }
    let slot = self.effects[idx]
    let gen = id.gen
    if !slot.is_alive() || slot.is_disposing() || slot.gen != gen {
      return
    }
    slot.flags = slot.flags & EFF_FLAG_SCHEDULED.lnot()
    if slot.running() {
      if slot.dirty() {
        slot.flags = slot.flags | EFF_FLAG_PENDING_RERUN
      }
      return
    }
    if !slot.dirty() {
      return
    }
    let mut iters : Int32 = 0
    while slot.is_alive() && !slot.is_disposing() && slot.gen == gen {
      if iters == 0 {
        if !slot.dirty() {
          break
        }
      } else if !slot.pending_rerun() {
        break
      }
      iters += 1
      if iters > MAX_FLUSH_WAVES {
        slot.flags = slot.flags &
          (EFF_FLAG_DIRTY | EFF_FLAG_PENDING_RERUN).lnot()
        abort("Effect exceeded maximum re-entrant execution limit")
      }
      slot.flags = slot.flags & (EFF_FLAG_DIRTY | EFF_FLAG_PENDING_RERUN).lnot()
      match slot.on_notify {
        Some(cb) => self.run_effect_guarded_slot(idx, gen, slot, cb)
        None => break
      }
    }
  })
  if self.trim_pending {
    self.maybe_trim()
  }
}

///|
fn Runtime::sort_wave_effects(
  self : Runtime,
  idxs : Array[Int32],
  gens : Array[Int32],
  len : Int32,
) -> Unit {
  let effects = self.effects
  if len <= 32 {
    for i = 1; i < len; i = i + 1 {
      let key_idx = idxs[i]
      let key_gen = gens[i]
      let key_slot = effects[key_idx]
      let key_depth = key_slot.owner_depth
      let key_seq = key_slot.creation_seq
      let mut j = i - 1
      while j >= 0 {
        let j_idx = idxs[j]
        let j_slot = effects[j_idx]
        let jd = j_slot.owner_depth
        if jd > key_depth || (jd == key_depth && j_slot.creation_seq > key_seq) {
          idxs[j + 1] = j_idx
          gens[j + 1] = gens[j]
          j -= 1
        } else {
          break
        }
      }
      idxs[j + 1] = key_idx
      gens[j + 1] = key_gen
    }
    return
  }
  // Zero-alloc iterative heapsort for large out-of-order waves (O(N log N) worst case).
  let mut start = (len - 2) / 2
  while start >= 0 {
    let mut root = start
    while true {
      let left = root * 2 + 1
      if left >= len {
        break
      }
      let mut swap_pos = root
      let mut swap_slot = effects[idxs[swap_pos]]
      let left_slot = effects[idxs[left]]
      if left_slot.owner_depth > swap_slot.owner_depth ||
        (
          left_slot.owner_depth == swap_slot.owner_depth &&
          left_slot.creation_seq > swap_slot.creation_seq
        ) {
        swap_pos = left
        swap_slot = left_slot
      }
      let right = left + 1
      if right < len {
        let right_slot = effects[idxs[right]]
        if right_slot.owner_depth > swap_slot.owner_depth ||
          (
            right_slot.owner_depth == swap_slot.owner_depth &&
            right_slot.creation_seq > swap_slot.creation_seq
          ) {
          swap_pos = right
        }
      }
      if swap_pos == root {
        break
      }
      let tmp_i = idxs[root]
      let tmp_g = gens[root]
      idxs[root] = idxs[swap_pos]
      gens[root] = gens[swap_pos]
      idxs[swap_pos] = tmp_i
      gens[swap_pos] = tmp_g
      root = swap_pos
    }
    start -= 1
  }
  let mut end = len - 1
  while end > 0 {
    let tmp_i = idxs[end]
    let tmp_g = gens[end]
    idxs[end] = idxs[0]
    gens[end] = gens[0]
    idxs[0] = tmp_i
    gens[0] = tmp_g
    let mut root = 0
    while true {
      let left = root * 2 + 1
      if left >= end {
        break
      }
      let mut swap_pos = root
      let mut swap_slot = effects[idxs[swap_pos]]
      let left_slot = effects[idxs[left]]
      if left_slot.owner_depth > swap_slot.owner_depth ||
        (
          left_slot.owner_depth == swap_slot.owner_depth &&
          left_slot.creation_seq > swap_slot.creation_seq
        ) {
        swap_pos = left
        swap_slot = left_slot
      }
      let right = left + 1
      if right < end {
        let right_slot = effects[idxs[right]]
        if right_slot.owner_depth > swap_slot.owner_depth ||
          (
            right_slot.owner_depth == swap_slot.owner_depth &&
            right_slot.creation_seq > swap_slot.creation_seq
          ) {
          swap_pos = right
        }
      }
      if swap_pos == root {
        break
      }
      let ti = idxs[root]
      let tg = gens[root]
      idxs[root] = idxs[swap_pos]
      gens[root] = gens[swap_pos]
      idxs[swap_pos] = ti
      gens[swap_pos] = tg
      root = swap_pos
    }
    end -= 1
  }
}

///|
/// Three-phase glitch-free propagation flush:
/// 1. Mark reachable wave subgraph, compute `dirty_in_degree`, stop at
///    custom-scheduled computeds.
/// 2. Kahn topological evaluation with on-demand pull and early cutoff.
/// 3. Schedule custom-scheduled computeds and flush dirty effects ordered by
///    `(owner_scope_depth ASC, creation_seq ASC)`.
fn Runtime::flush(self : Runtime) -> Unit {
  if self.flushing {
    return
  }
  let tlen = self.tracking_stack.length()
  let need_track_iso = tlen > 0 && !(self.tracking_stack[tlen - 1] is Untracked)
  let need_scope_iso = self.needs_scope_isolation()
  if need_track_iso {
    self.tracking_stack.push(Untracked)
  }
  if need_scope_iso {
    self.push_scope_frame(None)
  }
  self.flushing = true
  self.flush_isolated_loop()
  self.flushing = false
  if need_scope_iso {
    self.pop_scope_frame()
  }
  if need_track_iso {
    ignore(self.tracking_stack.pop())
  }
  if self.trim_pending {
    self.maybe_trim()
  }
}

///|
fn Runtime::mark_wave_child_subscriber(
  self : Runtime,
  uc : ComputedData,
  sub_is_comp : Bool,
  sub_index : Int32,
  sub_gen : Int32,
  wmark : Int32,
) -> Unit {
  if !sub_is_comp {
    return
  }
  let vslot = self.signals[sub_index]
  if (vslot.flags & (SIG_FLAG_ALIVE | SIG_FLAG_DISPOSING)) != SIG_FLAG_ALIVE ||
    vslot.gen != sub_gen {
    return
  }
  let vc = match vslot.comp {
    Some(c) => c
    None => return
  }
  if vc.wave_child_mark != wmark {
    vc.wave_child_mark = wmark
    uc.push_wave_child_raw(sub_index, sub_gen)
  }
  match vc.scheduler {
    Some(_) => ()
    None =>
      if !vc.in_wave() {
        vc.cflags = (vc.cflags | COMP_FLAG_IN_WAVE) & COMP_FLAG_WAVE_DONE.lnot()
        vc.dirty_in_degree = 1
        vc.clear_wave_children()
        if vc.state() == STATE_CLEAN {
          vc.set_state(STATE_CHECK)
        }
        self.wave_computeds.push(sub_index)
        self.wave_computeds.push(sub_gen)
        self.mark_queue.push(sub_index)
        self.mark_queue.push(sub_gen)
      } else {
        vc.dirty_in_degree += 1
      }
  }
}

///|
fn Runtime::flush_isolated_loop(self : Runtime) -> Unit {
  let mut waves : Int32 = 0
  let signals = self.signals
  let effects = self.effects
  let wave_computeds = self.wave_computeds
  let mark_queue = self.mark_queue
  while self.pending_dirty_roots.length() > 0 {
    waves += 1
    if waves > MAX_FLUSH_WAVES {
      let pending = self.pending_dirty_roots
      for k = 0; k < pending.length(); k = k + 1 {
        let ridx = pending[k]
        if ridx >= 0 && ridx < signals.length() {
          let rs = signals[ridx]
          rs.flags = rs.flags & SIG_FLAG_DIRTY_QUEUED.lnot()
        }
      }
      pending.clear()
      self.flushing = false
      abort("Runtime::flush exceeded maximum propagation wave limit")
    }

    // O(1) ping-pong swap between pending_dirty_roots and wave_roots.
    let roots = self.pending_dirty_roots
    self.pending_dirty_roots = self.wave_roots
    self.wave_roots = roots
    if self.pending_dirty_roots.length() > 0 {
      self.pending_dirty_roots.clear()
    }

    let wave_eff_idxs = self.active_wave_effects
    let wave_eff_gens = self.active_wave_effect_gens
    if wave_eff_idxs.length() > 0 {
      wave_eff_idxs.clear()
      wave_eff_gens.clear()
    }
    let mut eff_need_sort = false
    let mut prev_depth : Int32 = -2147483648
    let mut prev_seq : Int32 = -2147483648

    // Phase 1: Mark direct subscribers of dirty roots.
    let rlen = roots.length()
    for i = 0; i < rlen; i = i + 1 {
      let ridx = roots[i]
      let root_slot = signals[ridx]
      if !root_slot.dirty_queued() {
        continue
      }
      root_slot.flags = root_slot.flags & SIG_FLAG_DIRTY_QUEUED.lnot()
      if !root_slot.is_alive() {
        continue
      }
      let root_seq = root_slot.last_notify_seq
      let slen = root_slot.sub_len
      if slen == 1 {
        if (root_slot.flags & SIG_FLAG_SUB0_EFFECT) != 0 {
          let eidx = root_slot.sub0_index
          let egen = root_slot.sub0_gen
          let eslot = effects[eidx]
          if eslot.is_alive() && !eslot.is_disposing() && eslot.gen == egen {
            if root_seq > eslot.last_eval_seq {
              eslot.flags = eslot.flags | EFF_FLAG_DIRTY
              if !eslot.in_wave() {
                eslot.flags = eslot.flags | EFF_FLAG_IN_WAVE
                let d = eslot.owner_depth
                let sq = eslot.creation_seq
                if d < prev_depth || (d == prev_depth && sq < prev_seq) {
                  eff_need_sort = true
                }
                prev_depth = d
                prev_seq = sq
                wave_eff_idxs.push(eidx)
                wave_eff_gens.push(egen)
              }
            }
          }
        } else {
          let cidx = root_slot.sub0_index
          let cgen = root_slot.sub0_gen
          let cslot = signals[cidx]
          if cslot.is_alive() && !cslot.is_disposing() && cslot.gen == cgen {
            match cslot.comp {
              Some(cc) =>
                if root_seq > cc.last_eval_seq {
                  cc.set_state(STATE_DIRTY)
                  match cc.scheduler {
                    Some(_) => self.enqueue_scheduled_raw(cidx, cgen)
                    None =>
                      if !cc.in_wave() {
                        cc.cflags = (cc.cflags | COMP_FLAG_IN_WAVE) &
                          COMP_FLAG_WAVE_DONE.lnot()
                        cc.dirty_in_degree = 0
                        cc.clear_wave_children()
                        wave_computeds.push(cidx)
                        wave_computeds.push(cgen)
                        mark_queue.push(cidx)
                        mark_queue.push(cgen)
                      }
                  }
                }
              None => ()
            }
          }
        }
      } else if slen > 1 {
        match root_slot.sub_buf {
          Some(subs) =>
            for j = 0; j < subs.length(); j = j + 3 {
              let enc = subs[j]
              let sgen = subs[j + 1]
              if enc >= 0 {
                let cslot = signals[enc]
                if !cslot.is_alive() ||
                  cslot.is_disposing() ||
                  cslot.gen != sgen {
                  continue
                }
                match cslot.comp {
                  Some(cc) => {
                    if root_seq <= cc.last_eval_seq {
                      continue
                    }
                    cc.set_state(STATE_DIRTY)
                    match cc.scheduler {
                      Some(_) => self.enqueue_scheduled_raw(enc, sgen)
                      None =>
                        if !cc.in_wave() {
                          cc.cflags = (cc.cflags | COMP_FLAG_IN_WAVE) &
                            COMP_FLAG_WAVE_DONE.lnot()
                          cc.dirty_in_degree = 0
                          cc.clear_wave_children()
                          wave_computeds.push(enc)
                          wave_computeds.push(sgen)
                          mark_queue.push(enc)
                          mark_queue.push(sgen)
                        }
                    }
                  }
                  None => ()
                }
              } else {
                let eidx = -1 - enc
                let eslot = effects[eidx]
                if eslot.is_alive() &&
                  !eslot.is_disposing() &&
                  eslot.gen == sgen {
                  if root_seq <= eslot.last_eval_seq {
                    continue
                  }
                  eslot.flags = eslot.flags | EFF_FLAG_DIRTY
                  if !eslot.in_wave() {
                    eslot.flags = eslot.flags | EFF_FLAG_IN_WAVE
                    let d = eslot.owner_depth
                    let sq = eslot.creation_seq
                    if d < prev_depth || (d == prev_depth && sq < prev_seq) {
                      eff_need_sort = true
                    }
                    prev_depth = d
                    prev_seq = sq
                    wave_eff_idxs.push(eidx)
                    wave_eff_gens.push(sgen)
                  }
                }
              }
            }
          None => ()
        }
      }
    }
    roots.clear()

    // Phase 1b & Phase 2: only needed if any synchronous computeds are in wave.
    if mark_queue.length() > 0 {
      let pre_phase2_eff_len = wave_eff_idxs.length()
      let mut mark_head = 0
      while mark_head < mark_queue.length() {
        let uidx = mark_queue[mark_head]
        mark_head += 2
        let uslot = signals[uidx]
        if uslot.comp_sub_count == 0 {
          continue
        }
        let uc = match uslot.comp {
          Some(c) => c
          None => continue
        }
        let slen = uslot.sub_len
        let wmark = self.next_wave_mark_epoch()
        if slen == 1 {
          self.mark_wave_child_subscriber(
            uc,
            (uslot.flags & SIG_FLAG_SUB0_EFFECT) == 0,
            uslot.sub0_index,
            uslot.sub0_gen,
            wmark,
          )
        } else if slen > 1 {
          match uslot.sub_buf {
            Some(subs) =>
              for j = 0; j < subs.length(); j = j + 3 {
                let enc = subs[j]
                if enc >= 0 {
                  self.mark_wave_child_subscriber(
                    uc,
                    true,
                    enc,
                    subs[j + 1],
                    wmark,
                  )
                }
              }
            None => ()
          }
        }
      }

      // Phase 2: Kahn topological evaluation wave.
      for i = 0; i < wave_computeds.length(); i = i + 2 {
        let cidx = wave_computeds[i]
        let cgen = wave_computeds[i + 1]
        let cslot = signals[cidx]
        if cslot.is_alive() && !cslot.is_disposing() && cslot.gen == cgen {
          match cslot.comp {
            Some(cc) =>
              if cc.dirty_in_degree == 0 {
                self.active_ready_queue.push(cidx)
                self.active_ready_queue.push(cgen)
              }
            None => ()
          }
        }
      }
      let mut ready_head = 0
      while ready_head < self.active_ready_queue.length() {
        let cidx = self.active_ready_queue[ready_head]
        let cgen = self.active_ready_queue[ready_head + 1]
        ready_head += 2
        self.process_wave_computed_raw(cidx, cgen)
      }

      // Reset all transient wave flags before invoking custom schedulers or effects.
      for i = 0; i < wave_computeds.length(); i = i + 2 {
        let cidx = wave_computeds[i]
        let cgen = wave_computeds[i + 1]
        let s = signals[cidx]
        if s.is_alive() && s.gen == cgen {
          match s.comp {
            Some(cc) => {
              cc.cflags = cc.cflags &
                (COMP_FLAG_IN_WAVE | COMP_FLAG_WAVE_DONE).lnot() &
                COMP_STATE_MASK.lnot()
              cc.dirty_in_degree = 0
              cc.clear_wave_children()
            }
            None => ()
          }
        }
      }
      wave_computeds.clear()
      mark_queue.clear()
      self.active_ready_queue.clear()

      let post_phase2_eff_len = self.active_wave_effects.length()
      if post_phase2_eff_len > pre_phase2_eff_len && !eff_need_sort {
        let cur_idxs = self.active_wave_effects
        let cur_gens = self.active_wave_effect_gens
        for i = pre_phase2_eff_len; i < post_phase2_eff_len; i = i + 1 {
          let eidx = cur_idxs[i]
          let eslot = effects[eidx]
          if eslot.is_alive() &&
            !eslot.is_disposing() &&
            eslot.gen == cur_gens[i] &&
            eslot.dirty() {
            let d = eslot.owner_depth
            let sq = eslot.creation_seq
            if d < prev_depth || (d == prev_depth && sq < prev_seq) {
              eff_need_sort = true
              break
            }
            prev_depth = d
            prev_seq = sq
          }
        }
      }
    }

    // Phase 2b: Dispatch custom-scheduled computeds.
    if self.active_scheduled_queue.length() > 0 {
      let to_schedule = self.active_scheduled_queue.copy()
      self.active_scheduled_queue.clear()
      for i = 0; i < to_schedule.length(); i = i + 2 {
        let cidx = to_schedule[i]
        let cgen = to_schedule[i + 1]
        if cidx < 0 || cidx >= signals.length() {
          continue
        }
        let s = signals[cidx]
        if !s.is_alive() || s.is_disposing() || s.gen != cgen {
          continue
        }
        match s.comp {
          Some(cc) =>
            match cc.scheduler {
              Some(sched) =>
                sched.schedule(fn() {
                  self.run_scheduled_computed_raw(cidx, cgen)
                })
              None => ()
            }
          None => ()
        }
      }
    }

    // Phase 3: Flush dirty effects ordered by `(scope_depth ASC, creation_seq ASC)`.
    let cur_eff_idxs = self.active_wave_effects
    let cur_eff_gens = self.active_wave_effect_gens
    let wave_eff_len = cur_eff_idxs.length()
    if wave_eff_len == 1 {
      let eidx = cur_eff_idxs[0]
      let egen = cur_eff_gens[0]
      cur_eff_idxs.clear()
      cur_eff_gens.clear()
      let slot = effects[eidx]
      if slot.gen == egen {
        slot.flags = slot.flags & EFF_FLAG_IN_WAVE.lnot()
        if slot.is_alive() && !slot.is_disposing() && slot.dirty() {
          match slot.scheduler {
            Some(sched) =>
              if !slot.is_currently_scheduled() {
                slot.flags = slot.flags | EFF_FLAG_SCHEDULED
                slot.scheduled_epoch = sched.epoch()
                let eid : EffectId = { index: eidx, gen: egen, }
                sched.schedule(fn() { self.run_scheduled_effect(eid) })
              }
            None =>
              match slot.on_notify {
                Some(cb) => self.run_effect_guarded_active(eidx, egen, slot, cb)
                None => slot.flags = slot.flags & EFF_FLAG_DIRTY.lnot()
              }
          }
        }
      }
    } else if wave_eff_len > 1 {
      // O(1) swap active_wave_effects <-> dirty_effects_buf so no copy is
      // needed and self.active_wave_effects is clean before callbacks run.
      let run_idxs = cur_eff_idxs
      let run_gens = cur_eff_gens
      self.active_wave_effects = self.dirty_effects_buf
      self.active_wave_effect_gens = self.dirty_effect_gens_buf
      self.dirty_effects_buf = run_idxs
      self.dirty_effect_gens_buf = run_gens
      if self.active_wave_effects.length() > 0 {
        self.active_wave_effects.clear()
        self.active_wave_effect_gens.clear()
      }
      if eff_need_sort {
        self.sort_wave_effects(run_idxs, run_gens, wave_eff_len)
      }
      for i = 0; i < wave_eff_len; i = i + 1 {
        let eidx = run_idxs[i]
        let egen = run_gens[i]
        let slot = effects[eidx]
        if slot.gen != egen {
          continue
        }
        slot.flags = slot.flags & EFF_FLAG_IN_WAVE.lnot()
        if !slot.is_alive() || slot.is_disposing() || !slot.dirty() {
          continue
        }
        match slot.scheduler {
          Some(sched) =>
            if !slot.is_currently_scheduled() {
              slot.flags = slot.flags | EFF_FLAG_SCHEDULED
              slot.scheduled_epoch = sched.epoch()
              let eid : EffectId = { index: eidx, gen: egen, }
              sched.schedule(fn() { self.run_scheduled_effect(eid) })
            }
          None =>
            match slot.on_notify {
              Some(cb) => self.run_effect_guarded_active(eidx, egen, slot, cb)
              None => slot.flags = slot.flags & EFF_FLAG_DIRTY.lnot()
            }
        }
      }
      run_idxs.clear()
      run_gens.clear()
    }
  }
}

///|
/// Allocates a new `EffectSlot` attached to the currently active owner scope
/// (unless detached/paused).
fn Runtime::alloc_effect(
  self : Runtime,
  scheduler : &Scheduler?,
  on_notify : (() -> Unit)?,
) -> EffectId {
  let owner_idx = self.active_owner_scope_idx()
  let owner_depth = if owner_idx >= 0 {
    self.scopes[owner_idx].depth
  } else {
    -1
  }
  self.next_effect_seq += 1
  let seq = self.next_effect_seq
  let eval_seq = self.tx_seq
  let id : EffectId = match self.free_effects.pop() {
    Some(idx) => {
      let slot = self.effects[idx]
      slot.flags = EFF_FLAG_ALIVE
      slot.owner_idx = owner_idx
      slot.owner_pos = -1
      slot.owner_depth = owner_depth
      slot.dep_len = 0
      slot.dep0_index = -1
      slot.dep0_gen = 0
      slot.dep0_sub_pos = 0
      match slot.dep_buf {
        Some(a) => a.clear()
        None => ()
      }
      slot.eval_scope = None
      slot.on_notify = on_notify
      slot.scheduler = scheduler
      slot.scheduled_epoch = 0
      slot.creation_seq = seq
      slot.last_eval_seq = eval_seq
      { index: idx, gen: slot.gen, }
    }
    None => {
      let gen = self.effect_gen_floor
      let idx = self.place_new_effect_slot({
        flags: EFF_FLAG_ALIVE,
        gen,
        owner_idx,
        owner_pos: -1,
        owner_depth,
        dep_len: 0,
        dep0_index: -1,
        dep0_gen: 0,
        dep0_sub_pos: 0,
        dep_buf: None,
        eval_scope: None,
        on_notify,
        scheduler,
        scheduled_epoch: 0,
        creation_seq: seq,
        last_eval_seq: eval_seq,
      })
      { index: idx, gen, }
    }
  }
  self.active_effects += 1
  self.created_effects += 1
  if owner_idx >= 0 {
    self.effects[id.index].owner_pos = self.scopes[owner_idx].push_owned_effect_raw(
      id.index,
      id.gen,
    )
  }
  id
}

///|
fn Runtime::run_tracked_autorun(
  self : Runtime,
  id : EffectId,
  body : () -> Unit,
) -> Unit {
  let idx = id.index
  if idx < 0 || idx >= self.effects.length() {
    return
  }
  let slot = self.effects[idx]
  if !slot.is_alive() || slot.is_disposing() || slot.gen != id.gen {
    return
  }
  let mut reused_scope : ScopeId? = None
  match slot.eval_scope {
    Some(sid) =>
      if self.is_scope_active(sid) {
        if self.scopes[sid.index].is_empty() {
          reused_scope = Some(sid)
        } else {
          slot.eval_scope = None
          self.dispose_scope(sid)
        }
      } else {
        slot.eval_scope = None
        self.dispose_scope(sid)
      }
    None => ()
  }
  if !slot.is_alive() || slot.is_disposing() || slot.gen != id.gen {
    return
  }
  slot.flags = slot.flags & (EFF_FLAG_DIRTY | EFF_FLAG_PENDING_RERUN).lnot()
  let new_eval_scope = match reused_scope {
    Some(sid) => sid
    None => {
      let sub_id = SubscriberId::from_effect(id)
      let sid = self.alloc_eval_scope(sub_id, slot.owner_idx)
      slot.eval_scope = Some(sid)
      sid
    }
  }
  slot.last_eval_seq = self.tx_seq
  self.push_scope_frame(Some(new_eval_scope))
  let st = self.push_fast_track_effect(idx, id.gen, slot)
  body()
  let do_commit = slot.is_alive() &&
    slot.gen == id.gen &&
    !slot.pending_dispose()
  self.pop_and_finish_fast_track(st, do_commit)
  self.pop_scope_frame()
}

///|
/// Executes one tracked run of a probed plain `autorun` with lazy `eval_scope`
/// materialization: reuses an existing empty `eval_scope`, disposes any
/// non-empty previous `eval_scope`, and avoids allocating a `ScopeSlot` on
/// reruns unless `body()` actually registers cleanups, queries `current_scope`,
/// or creates owned children.
fn Runtime::run_tracked_autorun_lazy(
  self : Runtime,
  id : EffectId,
  body : () -> Unit,
) -> Unit {
  let idx = id.index
  if idx < 0 || idx >= self.effects.length() {
    return
  }
  let slot = self.effects[idx]
  if !slot.is_alive() || slot.is_disposing() || slot.gen != id.gen {
    return
  }
  let mut reused_scope : ScopeId? = None
  match slot.eval_scope {
    Some(sid) =>
      if self.is_scope_active(sid) {
        if self.scopes[sid.index].is_empty() {
          reused_scope = Some(sid)
        } else {
          slot.eval_scope = None
          self.dispose_scope(sid)
        }
      } else {
        slot.eval_scope = None
        self.dispose_scope(sid)
      }
    None => ()
  }
  if !slot.is_alive() || slot.is_disposing() || slot.gen != id.gen {
    return
  }
  slot.flags = slot.flags & (EFF_FLAG_DIRTY | EFF_FLAG_PENDING_RERUN).lnot()
  slot.last_eval_seq = self.tx_seq
  match reused_scope {
    Some(sid) => self.push_scope_frame(Some(sid))
    None => self.push_lazy_scope_frame(LAZY_SCOPE_EFFECT, idx, id.gen)
  }
  let st = self.push_fast_track_effect(idx, id.gen, slot)
  body()
  let do_commit = slot.is_alive() &&
    slot.gen == id.gen &&
    !slot.pending_dispose()
  self.pop_and_finish_fast_track(st, do_commit)
  self.pop_scope_frame()
}

///|
/// Executes one tracked run of an auto-tracking effect (`autorun` or `once`),
/// reusing an empty `eval_scope` when possible and using zero-alloc fast-path
/// dependency tracking.
fn Runtime::run_tracked_effect(
  self : Runtime,
  id : EffectId,
  body : (TrackContext) -> Bool,
) -> Unit {
  if !self.is_effect_active(id) {
    return
  }
  let slot = self.effects[id.index]
  let mut reused_scope : ScopeId? = None
  match slot.eval_scope {
    Some(sid) =>
      if self.is_scope_active(sid) {
        if self.scopes[sid.index].is_empty() {
          reused_scope = Some(sid)
        } else {
          slot.eval_scope = None
          self.dispose_scope(sid)
        }
      } else {
        slot.eval_scope = None
        self.dispose_scope(sid)
      }
    None => ()
  }
  if !self.is_effect_active(id) {
    return
  }
  slot.flags = slot.flags & (EFF_FLAG_DIRTY | EFF_FLAG_PENDING_RERUN).lnot()
  let new_eval_scope = match reused_scope {
    Some(sid) => sid
    None => {
      let sub_id = SubscriberId::from_effect(id)
      let sid = self.alloc_eval_scope(sub_id, slot.owner_idx)
      slot.eval_scope = Some(sid)
      sid
    }
  }
  slot.last_eval_seq = self.tx_seq
  self.push_scope_frame(Some(new_eval_scope))
  let st = self.push_fast_track_effect(id.index, id.gen, slot)
  let should_dispose = body({ rt: self, eval_scope: new_eval_scope, })
  if should_dispose && self.is_effect_alive(id) {
    self.effects[id.index].flags = self.effects[id.index].flags |
      EFF_FLAG_PENDING_DISPOSE
  }
  let do_commit = self.is_effect_alive(id) &&
    !self.effects[id.index].pending_dispose()
  self.pop_and_finish_fast_track(st, do_commit)
  self.pop_scope_frame()
  if self.is_effect_alive(id) && self.effects[id.index].pending_dispose() {
    self.dispose_effect_raw(id.index, id.gen)
  }
}

///|
/// Creates a low-level manually tracked effect (for downstream packages such
/// as `src/patch` and `src/list`) without automatic dependency collection or
/// an internal evaluation scope. Attached to the active `OwnerScope` unless
/// detached/paused.
pub fn Runtime::create_manual_effect(
  self : Runtime,
  scheduler? : &Scheduler,
  on_notify : () -> Unit,
) -> EffectId {
  self.alloc_effect(scheduler, Some(on_notify))
}

///|
/// Creates a low-level manually tracked effect and immediately subscribes it to
/// `sig_id` in a single fused step (skipping redundant effect liveness checks
/// and dependency duplicate scans). Attached to the active `OwnerScope` unless
/// detached/paused. If `sig_id` is stale or disposed, allocates the effect with
/// zero dependencies (identical to `create_manual_effect` + `manual_track`).
pub fn Runtime::create_manual_effect_for_signal(
  self : Runtime,
  scheduler? : &Scheduler,
  sig_id : SignalId,
  on_notify : () -> Unit,
) -> EffectId {
  let eff_id = self.alloc_effect(scheduler, Some(on_notify))
  let sidx = sig_id.index
  if sidx >= 0 && sidx < self.signals.length() {
    let sig_slot = self.signals[sidx]
    if sig_slot.is_alive() && sig_slot.gen == sig_id.gen {
      let eff_slot = self.effects[eff_id.index]
      let sub_pos = if sig_slot.sub_len == 0 {
        sig_slot.flags = sig_slot.flags | SIG_FLAG_SUB0_EFFECT
        sig_slot.sub0_index = eff_id.index
        sig_slot.sub0_gen = eff_id.gen
        sig_slot.sub0_dep_pos = 0
        sig_slot.sub_len = 1
        0
      } else {
        sig_slot.push_sub_raw(
          SUBSCRIBER_KIND_EFFECT,
          eff_id.index,
          eff_id.gen,
          0,
        )
      }
      eff_slot.dep0_index = sidx
      eff_slot.dep0_gen = sig_id.gen
      eff_slot.dep0_sub_pos = sub_pos
      eff_slot.dep_len = 1
      self.active_edges += 1
      self.created_edges += 1
    }
  }
  eff_id
}

///|
/// Manually subscribes `effect_id` to `signal_id`, maintaining bidirectional
/// Arena edges and `RetainedDiagnostics` counts. Safe no-op on stale,
/// disposed, or disposing handles.
pub fn Runtime::manual_track(
  self : Runtime,
  effect_id : EffectId,
  signal_id : SignalId,
) -> Unit {
  if !self.is_effect_active(effect_id) || !self.is_signal_alive(signal_id) {
    return
  }
  ignore(
    self.add_eff_edge_raw(
      signal_id.index,
      signal_id.gen,
      effect_id.index,
      effect_id.gen,
    ),
  )
}

///|
/// Removes all dependency edges currently attached to `effect_id`, updating
/// both signal subscriber lists and `RetainedDiagnostics::active_edges`. Safe
/// no-op on stale or disposed handles.
pub fn Runtime::clear_effect_deps(self : Runtime, effect_id : EffectId) -> Unit {
  if !self.is_effect_alive(effect_id) {
    return
  }
  let slot = self.effects[effect_id.index]
  let dlen = slot.dep_len
  if dlen == 0 {
    return
  }
  if dlen == 1 {
    let sig_idx = slot.dep0_index
    let sig_gen = slot.dep0_gen
    let sub_pos = slot.dep0_sub_pos
    slot.dep_len = 0
    slot.dep0_index = -1
    self.active_edges -= 1
    let sslot = self.signals[sig_idx]
    if sslot.is_alive() && sslot.gen == sig_gen {
      if sslot.sub_len == 1 && sub_pos == 0 {
        sslot.flags = sslot.flags & SIG_FLAG_SUB0_EFFECT.lnot()
        sslot.sub_len = 0
        sslot.sub0_index = -1
      } else {
        self.unlink_sig_sub_at(sslot, sub_pos)
      }
    }
    return
  }
  slot.dep0_index = -1
  match slot.dep_buf {
    Some(deps) => {
      while slot.dep_len > 0 {
        let l = slot.dep_len - 1
        let l3 = l * 3
        let sig_idx = deps[l3]
        let sig_gen = deps[l3 + 1]
        let sub_pos = deps[l3 + 2]
        deps.truncate(l3)
        slot.dep_len = l
        self.active_edges -= 1
        let sslot = self.signals[sig_idx]
        if sslot.is_alive() && sslot.gen == sig_gen {
          self.unlink_sig_sub_at(sslot, sub_pos)
        }
      }
      deps.clear()
    }
    None => slot.dep_len = 0
  }
  slot.drop_large_spilled_deps()
}

///|
/// Idempotently disposes an effect slot, clearing closures and dependency
/// edges, disposing its single-owner evaluation scope (if any), incrementing
/// generation, and recycling its slot index.
pub fn Runtime::dispose_effect(self : Runtime, id : EffectId) -> Unit {
  self.dispose_effect_raw(id.index, id.gen)
}

///|
fn Runtime::dispose_effect_raw(
  self : Runtime,
  idx : Int32,
  gen : Int32,
) -> Unit {
  self.dispose_depth += 1
  self.dispose_effect_entry_raw(idx, gen)
  self.dispose_depth -= 1
  if self.trim_pending && self.dispose_depth == 0 {
    self.maybe_trim()
  }
}

///|
fn Runtime::dispose_effect_entry_raw(
  self : Runtime,
  idx : Int32,
  gen : Int32,
) -> Unit {
  if idx < 0 || idx >= self.effects.length() {
    return
  }
  let slot = self.effects[idx]
  if !slot.is_alive() || slot.gen != gen {
    return
  }
  let old_eval_scope = slot.eval_scope
  let owner_idx = slot.owner_idx
  let pos = slot.owner_pos
  slot.flags = 0
  slot.gen += 1
  slot.eval_scope = None
  slot.on_notify = None
  slot.scheduler = None
  slot.scheduled_epoch = 0
  slot.creation_seq = 0
  slot.last_eval_seq = 0
  slot.owner_idx = -1
  slot.owner_pos = -1
  slot.owner_depth = -1
  self.active_effects -= 1
  if owner_idx >= 0 && owner_idx < self.scopes.length() {
    let oslot = self.scopes[owner_idx]
    if oslot.is_alive() {
      if oslot.eff0_idx >= 0 {
        if pos == 0 && oslot.eff0_idx == idx {
          oslot.eff0_idx = -1
          oslot.eff0_gen = 0
          oslot.item_count -= 1
        }
      } else if oslot.eff0_idx == -2 {
        match oslot.owned_effects {
          Some(oeffs) => {
            let count = oeffs.length() >> 1
            if pos >= 0 && pos < count {
              let last_pos = count - 1
              if count == 2 {
                let keep_off = if pos == 0 { 2 } else { 0 }
                let k_idx = oeffs[keep_off]
                let k_gen = oeffs[keep_off + 1]
                oeffs.clear()
                oslot.eff0_idx = k_idx
                oslot.eff0_gen = k_gen
                if pos == 0 {
                  self.effects[k_idx].owner_pos = 0
                }
                oslot.item_count -= 1
                oslot.owned_effects = release_owner_list_i32(
                  oeffs,
                  oslot.owned_effects,
                )
              } else {
                let p2 = pos * 2
                let l2 = last_pos * 2
                if pos != last_pos {
                  let m_idx = oeffs[l2]
                  let m_gen = oeffs[l2 + 1]
                  oeffs[p2] = m_idx
                  oeffs[p2 + 1] = m_gen
                  self.effects[m_idx].owner_pos = pos
                }
                oeffs.truncate(l2)
                oslot.item_count -= 1
                oslot.owned_effects = release_owner_list_i32(
                  oeffs,
                  oslot.owned_effects,
                )
              }
            }
          }
          None => ()
        }
      }
    }
  }
  let dlen = slot.dep_len
  if dlen == 1 {
    let sig_idx = slot.dep0_index
    let sig_gen = slot.dep0_gen
    let sub_pos = slot.dep0_sub_pos
    slot.dep_len = 0
    slot.dep0_index = -1
    self.active_edges -= 1
    let sslot = self.signals[sig_idx]
    if sslot.is_alive() && sslot.gen == sig_gen {
      if sslot.sub_len == 1 && sub_pos == 0 {
        sslot.flags = sslot.flags & SIG_FLAG_SUB0_EFFECT.lnot()
        sslot.sub_len = 0
        sslot.sub0_index = -1
      } else {
        self.unlink_sig_sub_at(sslot, sub_pos)
      }
    }
  } else if dlen > 1 {
    slot.dep0_index = -1
    match slot.dep_buf {
      Some(deps) => {
        while slot.dep_len > 0 {
          let l = slot.dep_len - 1
          let l3 = l * 3
          let sig_idx = deps[l3]
          let sig_gen = deps[l3 + 1]
          let sub_pos = deps[l3 + 2]
          deps.truncate(l3)
          slot.dep_len = l
          self.active_edges -= 1
          let sslot = self.signals[sig_idx]
          if sslot.is_alive() && sslot.gen == sig_gen {
            self.unlink_sig_sub_at(sslot, sub_pos)
          }
        }
        deps.clear()
        slot.dep_buf = None
      }
      None => slot.dep_len = 0
    }
  }
  // Dispose evaluation scope BEFORE recycling slot index so re-entrant
  // allocations inside cleanups can never alias this slot.
  match old_eval_scope {
    Some(scope_id) => self.dispose_scope_entry(scope_id)
    None => ()
  }
  self.recycle_effect_slot(idx, slot)
}
