///|
/// An opaque identity for one submission, independent of node identity.
#derive(Eq, Hash)
struct RunId {
  token : NodeId
}

///|
pub impl Show for RunId with fn output(self, logger) {
  logger.write_string("r\{self.token.serial}")
}

///|
pub impl Show for NodeId with fn output(self, logger) {
  logger.write_string("n\{self.serial}")
}

///|
/// Public failure data for summaries and event records. The original
/// exception is available separately through RunReport::check.
#derive(Eq)
pub(all) enum StepFailure {
  ExitCode(Int32)
  SystemCode(Int32)
  ActionError
}

///|
/// A terminal result for one execution node. Skipped means the scheduler
/// never invoked the step. Cancelled means it started and was interrupted.
#derive(Eq)
pub(all) enum Outcome {
  Succeeded
  Failed(StepFailure)
  Cancelled
  Skipped
}

///|
/// Live transitions for work the scheduler actually invokes. Skipped nodes
/// appear only in the completed report.
#derive(Eq)
pub(all) enum Progress {
  Started
  Finished(Outcome)
}

///|
pub impl Show for Outcome with fn output(self, logger) {
  match self {
    Succeeded => logger.write_string("succeeded")
    Failed(ExitCode(code)) => logger.write_string("failed (exit \{code})")
    Failed(SystemCode(code)) => logger.write_string("failed (OS error \{code})")
    Failed(ActionError) => logger.write_string("failed")
    Cancelled => logger.write_string("cancelled")
    Skipped => logger.write_string("skipped")
  }
}

///|
/// Why the scheduler stopped admitting work. A deadline belongs to its
/// wrapper occurrence, which may enclose a whole group or a queued step.
pub(all) enum StopCause {
  StepFailed(NodeRef)
  DeadlineExceeded(Occurrence)
  Interrupted
}

///|
/// Replace the monotonic timestamp with the final duration at completion.
priv enum NodeTimer {
  Pending
  Active(@bench.Timestamp)
  Stopped(Int64)
}

///|
fn elapsed_since(start : @bench.Timestamp) -> Int64 {
  (@bench.monotonic_clock_end(start) / 1000.0).to_int64()
}

///|
fn NodeTimer::elapsed_ms(self : NodeTimer) -> Int64? {
  match self {
    Pending => None
    Active(start) => Some(elapsed_since(start))
    Stopped(ms) => Some(ms)
  }
}

///|
/// A completed submission. Only the scheduler writes this record, and the
/// callback receives it after all children and their cleanup have finished.
struct RunReport {
  run_id : RunId
  snapshot : PlanView
  results : Array[Outcome]
  timers : Array[NodeTimer]
  mut elapsed : Int64
  mut stop : StopCause?
  mut failure : StageError?
}

///|
fn RunReport::new(view : PlanView) -> RunReport {
  {
    run_id: { token: new_id(), },
    snapshot: view,
    results: Array::make(view.vertices.length(), Skipped),
    timers: Array::make(view.vertices.length(), Pending),
    elapsed: 0L,
    stop: None,
    failure: None,
  }
}

///|
/// Distinguish repeated or concurrent submissions of the same plan.
pub fn RunReport::id(self : RunReport) -> RunId {
  self.run_id
}

///|
/// The validated graph used by this submission, without its executable inputs.
pub fn RunReport::view(self : RunReport) -> PlanView {
  self.snapshot
}

///|
/// Read the same outcome and optional duration as report[step], once per
/// distinct leaf in order of first appearance. Uses the completed snapshot
/// directly, so synchronous observers can iterate without resolving plans.
pub fn RunReport::entries(self : RunReport) -> Array[(NodeRef, TaskResult)] {
  Array::makei(self.results.length(), index => {
    ({ view: self.snapshot, index, }, self.result_at(index))
  })
}

///|
/// Look up an inspected node by construction identity, even from a prior
/// inspection. A step omitted from this submission has no outcome.
pub fn RunReport::outcome(self : RunReport, node : NodeRef) -> Outcome? {
  self.snapshot.index.get(node.id()).map(i => self.results[i])
}

///|
/// Public result of one selected leaf. Skipped steps have no duration.
#derive(Eq)
pub(all) struct TaskResult {
  outcome : Outcome
  duration_ms : Int64?
}

///|
fn RunReport::result_at(self : RunReport, index : Int32) -> TaskResult {
  {
    outcome: self.results[index],
    duration_ms: self.timers[index].duration_ms(),
  }
}

///|
/// Resolve a task by identity without invoking its work. An omitted task
/// returns None. A sequence, parallel group or deadline raises CompositePlan.
///
/// ```mbt check
/// async test {
///   let validate = @sh.task("Validate", () => ())
///   @sh.script(sh => {
///     let @sh.Report(report) = sh[validate]
///     assert_true(report[validate] is Some({ outcome: Succeeded, .. }))
///     assert_true(report.lookup(validate.refresh()) is None)
///   })
/// }
/// ```
#alias("_[_]")
pub async fn RunReport::lookup(self : RunReport, task : Plan) -> TaskResult? {
  let (id, _) = task.resolve_leaf()
  self.snapshot.index.get(id).map(index => self.result_at(index))
}

///|
fn RunReport::timer(self : RunReport, node : NodeRef) -> NodeTimer {
  match self.snapshot.index.get(node.id()) {
    Some(index) => self.timers[index]
    None => Pending
  }
}

///|
/// Elapsed whole milliseconds from admission through cleanup, excluding
/// time waiting for dependencies and a job slot. Failed and cancelled tasks
/// retain their durations. Skipped and absent nodes return None.
pub fn RunReport::duration_ms(self : RunReport, node : NodeRef) -> Int64? {
  self.timer(node).duration_ms()
}

///|
fn NodeTimer::duration_ms(self : NodeTimer) -> Int64? {
  match self {
    Stopped(ms) => Some(ms)
    _ => None
  }
}

///|
/// Whole milliseconds from the start of reporter setup through execution
/// and cleanup. Includes queue time and counts overlapping work once.
/// Validation and final report callbacks fall outside this interval.
///
/// ```mbt check
/// async test {
///   @sh.script(sh => {
///     let read = @sh.task("Read", () => ())
///     let @sh.Report(report) = sh[read & read.refresh()]
///     assert_true(report.elapsed_ms() >= 0L)
///   })
/// }
/// ```
pub fn RunReport::elapsed_ms(self : RunReport) -> Int64 {
  self.elapsed
}

///|
/// The first cause that stopped scheduling, or None on success.
pub fn RunReport::cause(self : RunReport) -> StopCause? {
  self.stop
}

///|
/// True only for a successful submission. A cancelled submission has
/// `cause() == Some(Interrupted)` and neither succeeded nor failed.
pub fn RunReport::succeeded(self : RunReport) -> Bool {
  self.stop is None
}

///|
/// True for a command, action or deadline failure.
pub fn RunReport::failed(self : RunReport) -> Bool {
  self.failure is Some(_)
}

///|
/// Rethrow the original stage error, including the cause of an ActionFailed.
/// The error remains in the report. Cancellation propagates independently.
pub fn RunReport::check(self : RunReport) -> Unit raise StageError {
  if self.failure is Some(error) {
    raise error
  }
}

///|
fn RunReport::stop_once(
  self : RunReport,
  cause : StopCause,
  error? : StageError,
) -> Unit {
  if self.stop is None {
    self.stop = Some(cause)
    self.failure = error
  }
}

///|
fn RunReport::start(self : RunReport, index : Int32) -> Unit {
  self.timers[index] = Active(@bench.monotonic_clock_start())
}

///|
fn RunReport::freeze(self : RunReport, index : Int32) -> Unit {
  if self.timers[index] is Active(start) {
    self.timers[index] = Stopped(elapsed_since(start))
  }
}

///|
fn RunReport::record(
  self : RunReport,
  index : Int32,
  outcome : Outcome,
) -> Unit {
  self.freeze(index)
  self.results[index] = outcome
}
