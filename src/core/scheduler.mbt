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
  fn epoch(Self) -> Int32 = _
}

///|
impl Scheduler with fn epoch(_self) -> Int32 {
  0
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
/// invoked explicitly. Calling `clear()` discards buffered tasks and advances
/// the scheduler epoch so previously queued nodes can be re-scheduled on
/// subsequent upstream updates.
pub struct QueueScheduler {
  priv queue : Array[() -> Unit]
  priv mut generation : Int32
  priv mut flushing : Bool
}

///|
/// Creates an empty `QueueScheduler`.
pub fn QueueScheduler::new() -> QueueScheduler {
  { queue: [], generation: 0, flushing: false, }
}

///|
pub impl Scheduler for QueueScheduler with fn schedule(self, task) {
  self.queue.push(task)
}

///|
pub impl Scheduler for QueueScheduler with fn epoch(self) -> Int32 {
  self.generation
}

///|
/// Returns the number of buffered tasks awaiting `flush()`.
pub fn QueueScheduler::pending_count(self : QueueScheduler) -> Int32 {
  self.queue.length()
}

///|
fn noop_queued_task() -> Unit {
  ()
}

///|
/// Drains and executes all buffered tasks in FIFO order, including any
/// cascading tasks enqueued during execution, until the queue is empty.
/// Re-entrant calls to `flush()` from inside a running task return immediately
/// and leave newly enqueued tasks to be drained sequentially by the outermost
/// `flush()` loop. If a task invokes `clear()`, remaining buffered tasks from
/// the cleared generation are skipped.
pub fn QueueScheduler::flush(self : QueueScheduler) -> Unit {
  if self.flushing {
    return
  }
  self.flushing = true
  defer {
    self.flushing = false
  }
  let mut waves : Int32 = 0
  while self.queue.length() > 0 {
    waves += 1
    if waves > MAX_FLUSH_WAVES {
      self.queue.clear()
      self.queue.shrink_to_fit()
      abort("QueueScheduler::flush exceeded maximum wave limit")
    }
    let batch = self.queue.copy()
    self.queue.clear()
    self.queue.release_unused(placeholder=noop_queued_task)
    let start_gen = self.generation
    for i = 0; i < batch.length(); i = i + 1 {
      if self.generation != start_gen {
        break
      }
      batch[i]()
    }
  }
  if self.queue.is_empty() && self.queue.capacity() > 64 {
    self.queue.shrink_to_fit()
  }
}

///|
/// Discards all currently buffered tasks without executing them and advances
/// the queue epoch so cleared subscribers can be re-scheduled cleanly.
pub fn QueueScheduler::clear(self : QueueScheduler) -> Unit {
  self.queue.clear()
  self.queue.shrink_to_fit()
  self.generation += 1
}
