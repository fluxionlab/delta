///|
/// Point-in-time snapshot of live and cumulative Arena nodes and dependency
/// edges inside a `Runtime`.
#derive(Eq, Debug)
pub struct RetainedDiagnostics {
  active_scopes : Int32
  active_atoms : Int32
  active_computeds : Int32
  active_custom_signals : Int32
  active_effects : Int32
  active_edges : Int32
  created_scopes : Int32
  created_atoms : Int32
  created_computeds : Int32
  created_custom_signals : Int32
  created_effects : Int32
  created_edges : Int32
}

///|
/// Total number of currently live nodes (scopes, atoms, computeds, custom
/// signals, and effects) in the `Runtime`.
pub fn RetainedDiagnostics::total_active_nodes(
  self : RetainedDiagnostics,
) -> Int32 {
  self.active_scopes +
  self.active_atoms +
  self.active_computeds +
  self.active_custom_signals +
  self.active_effects
}

///|
/// Total number of currently live signals (atoms, computeds, and custom
/// signals) in the `Runtime`.
pub fn RetainedDiagnostics::total_active_signals(
  self : RetainedDiagnostics,
) -> Int32 {
  self.active_atoms + self.active_computeds + self.active_custom_signals
}

///|
/// Total number of signals ever created in the `Runtime`.
pub fn RetainedDiagnostics::total_created_signals(
  self : RetainedDiagnostics,
) -> Int32 {
  self.created_atoms + self.created_computeds + self.created_custom_signals
}

///|
/// Returns `true` when every live node counter and `active_edges` are `0`.
pub fn RetainedDiagnostics::is_clean(self : RetainedDiagnostics) -> Bool {
  self.active_scopes == 0 &&
  self.active_atoms == 0 &&
  self.active_computeds == 0 &&
  self.active_custom_signals == 0 &&
  self.active_effects == 0 &&
  self.active_edges == 0
}
