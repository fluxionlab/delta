///|
/// Value-type handle identifying a scheduled timer registered on a `Clock`.
#valtype
#derive(Eq, Hash, Debug)
pub struct TimerId {
  priv raw : Int64
}

///|
/// Creates a `TimerId` from a raw 64-bit identifier.
/// Exposed so external packages implementing `pub(open) trait Clock` can
/// construct custom timer handles.
pub fn TimerId::new(raw : Int64) -> TimerId {
  { raw, }
}

///|
/// Returns the raw 64-bit identifier underlying this `TimerId`.
pub fn TimerId::raw(self : TimerId) -> Int64 {
  self.raw
}

///|
/// Platform-agnostic clock and timer scheduling interface.
///
/// Implementations supply millisecond timestamps (`now_ms`) together with
/// one-shot (`set_timeout`), periodic (`set_interval`), and idempotent
/// cancellation (`cancel_timer`) primitives without coupling `delta` to host
/// browser, Node.js, or operating-system timer APIs.
pub(open) trait Clock {
  fn now_ms(Self) -> Double
  fn set_timeout(Self, Double, () -> Unit) -> TimerId
  fn set_interval(Self, Double, () -> Unit) -> TimerId
  fn cancel_timer(Self, TimerId) -> Unit
}
