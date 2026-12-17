///|
/// An opaque identity for one submission, independent of node identity.
#derive(Eq, Hash)
struct RunId {
  token : NodeId
}

///|
/// The public part of a failure. The original error still propagates to
/// the caller of run, but is never retained in the report.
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
/// A completed submission. Only the scheduler writes this record, and the
/// callback receives it after all children and their cleanup have finished.
struct RunReport {
  run_id : RunId
  snapshot : PlanView
  results : Array[Outcome]
  mut stop : StopCause?
}

///|
fn RunReport::new(view : PlanView) -> RunReport {
  {
    run_id: { token: new_id(), },
    snapshot: view,
    results: Array::make(view.vertices.length(), Skipped),
    stop: None,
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
/// One result per distinct node in order of first appearance in the plan.
/// Each node's occurrences identify all the positions that share this result.
pub fn RunReport::entries(self : RunReport) -> Array[(NodeRef, Outcome)] {
  Array::makei(self.results.length(), index => {
    ({ view: self.snapshot, index, }, self.results[index])
  })
}

///|
/// Look up an inspected node by construction identity, even from a prior
/// inspection. A step omitted from this submission has no outcome.
pub fn RunReport::outcome(self : RunReport, node : NodeRef) -> Outcome? {
  self.snapshot.index.get(node.id()).map(i => self.results[i])
}

///|
/// The first cause that stopped scheduling, or None on success.
pub fn RunReport::cause(self : RunReport) -> StopCause? {
  self.stop
}

///|
fn RunReport::stop_once(self : RunReport, cause : StopCause) -> Unit {
  if self.stop is None {
    self.stop = Some(cause)
  }
}

///|
fn RunReport::record(
  self : RunReport,
  index : Int32,
  outcome : Outcome,
) -> Unit {
  self.results[index] = outcome
  if outcome is Failed(_) {
    self.stop_once(StepFailed({ view: self.snapshot, index, }))
  }
}
