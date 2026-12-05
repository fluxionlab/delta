///|
/// Errors raised by fallible reactive core operations.
#derive(Eq, Debug)
pub suberror CoreError {
  CyclicDependency(SignalId)
}

///|
/// Pure in-memory scheduling interface for deferring or customizing when
/// `Computed` nodes or effects execute after becoming dirty.
pub(open) trait Scheduler {
  fn schedule(Self, () -> Unit) -> Unit
}

///|
/// Default synchronous scheduler that executes scheduled tasks immediately.
pub struct SyncScheduler {
  priv _unit : Unit
}

///|
/// Creates a `SyncScheduler`.
pub fn SyncScheduler::new() -> SyncScheduler {
  { _unit: (), }
}

///|
pub impl Scheduler for SyncScheduler with fn schedule(_self, task) {
  task()
}

///|
/// Deterministic FIFO in-memory queue scheduler with zero host API coupling.
///
/// Tasks enqueued via `Scheduler::schedule` are buffered until `flush()` is
/// invoked explicitly.
pub struct QueueScheduler {
  priv queue : Array[() -> Unit]
}

///|
/// Creates an empty `QueueScheduler`.
pub fn QueueScheduler::new() -> QueueScheduler {
  { queue: [], }
}

///|
pub impl Scheduler for QueueScheduler with fn schedule(self, task) {
  self.queue.push(task)
}

///|
/// Returns the number of buffered tasks awaiting `flush()`.
pub fn QueueScheduler::pending_count(self : QueueScheduler) -> Int32 {
  self.queue.length()
}

///|
/// Drains and executes all buffered tasks in FIFO order, including any
/// cascading tasks enqueued during execution, until the queue is empty.
pub fn QueueScheduler::flush(self : QueueScheduler) -> Unit {
  let mut waves : Int32 = 0
  while self.queue.length() > 0 {
    waves += 1
    if waves > MAX_FLUSH_WAVES {
      abort("QueueScheduler::flush exceeded maximum wave limit")
    }
    let batch = self.queue.copy()
    self.queue.clear()
    for i = 0; i < batch.length(); i = i + 1 {
      batch[i]()
    }
  }
}

///|
/// Discards all currently buffered tasks without executing them.
pub fn QueueScheduler::clear(self : QueueScheduler) -> Unit {
  self.queue.clear()
}
