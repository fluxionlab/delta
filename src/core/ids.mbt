///|
/// Generational value-type handle identifying an `OwnerScope` slot in `Runtime`.
#valtype
#derive(Eq, Hash, Debug)
pub struct ScopeId {
  priv index : Int32
  priv gen : Int32
}

///|
/// Slot index of this `ScopeId`.
pub fn ScopeId::index(self : ScopeId) -> Int32 {
  self.index
}

///|
/// Generation counter of this `ScopeId`.
pub fn ScopeId::gen(self : ScopeId) -> Int32 {
  self.gen
}

///|
/// Generational value-type handle identifying a reactive signal slot (Atom,
/// Computed, or custom signal) in `Runtime`.
#valtype
#derive(Eq, Hash, Debug)
pub struct SignalId {
  priv index : Int32
  priv gen : Int32
}

///|
/// Slot index of this `SignalId`.
pub fn SignalId::index(self : SignalId) -> Int32 {
  self.index
}

///|
/// Generation counter of this `SignalId`.
pub fn SignalId::gen(self : SignalId) -> Int32 {
  self.gen
}

///|
/// Generational value-type handle identifying a reactive effect slot in
/// `Runtime`.
#valtype
#derive(Eq, Hash, Debug)
pub struct EffectId {
  priv index : Int32
  priv gen : Int32
}

///|
/// Slot index of this `EffectId`.
pub fn EffectId::index(self : EffectId) -> Int32 {
  self.index
}

///|
/// Generation counter of this `EffectId`.
pub fn EffectId::gen(self : EffectId) -> Int32 {
  self.gen
}

///|
/// Internal generational value-type handle for a signal subscriber (either a
/// Computed signal or an Effect). Stored directly in Arena adjacency arrays
/// without heap allocation or object back-references.
#valtype
#derive(Eq)
priv struct SubscriberId {
  kind : Int32
  index : Int32
  gen : Int32
}

///|
const SUBSCRIBER_KIND_COMPUTED : Int32 = 0

///|
const SUBSCRIBER_KIND_EFFECT : Int32 = 1

///|
fn SubscriberId::from_computed(id : SignalId) -> SubscriberId {
  { kind: SUBSCRIBER_KIND_COMPUTED, index: id.index, gen: id.gen, }
}

///|
fn SubscriberId::from_effect(id : EffectId) -> SubscriberId {
  { kind: SUBSCRIBER_KIND_EFFECT, index: id.index, gen: id.gen, }
}

///|
fn SubscriberId::to_computed_id(self : SubscriberId) -> SignalId? {
  if self.kind == SUBSCRIBER_KIND_COMPUTED {
    Some({ index: self.index, gen: self.gen, })
  } else {
    None
  }
}

///|
fn SubscriberId::to_effect_id(self : SubscriberId) -> EffectId? {
  if self.kind == SUBSCRIBER_KIND_EFFECT {
    Some({ index: self.index, gen: self.gen, })
  } else {
    None
  }
}
