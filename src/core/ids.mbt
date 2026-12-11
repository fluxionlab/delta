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
const SUBSCRIBER_KIND_COMPUTED : Int32 = 0

///|
const SUBSCRIBER_KIND_EFFECT : Int32 = 1
