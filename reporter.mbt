///|
/// A reporter opens a fresh listener for each validated submission.
/// Its callbacks observe public labels, outcomes and timing only.
pub type Reporter = async (RunInfo) -> Listener noraise

///|
/// A read-only view of a running submission. The final report shares its
/// identity and timing data, but does not retain listener callbacks.
struct RunInfo {
  report : RunReport
  jobs : Int32
}

///|
pub fn RunInfo::id(self : RunInfo) -> RunId {
  self.report.id()
}

///|
pub fn RunInfo::view(self : RunInfo) -> PlanView {
  self.report.view()
}

///|
pub fn RunInfo::jobs(self : RunInfo) -> Int32 {
  self.jobs
}

///|
/// Time since admission in milliseconds. A completed task keeps its final
/// duration. Tasks that have not started or are absent return None.
pub fn RunInfo::elapsed_ms(self : RunInfo, node : NodeRef) -> Int64? {
  self.report.elapsed_ms(node)
}

///|
struct Listener {
  on_progress : ((NodeRef, Progress) -> Unit)?
  on_report : ((RunReport) -> Unit)?
  background : (async () -> Unit noraise)?
}

///|
/// Listen to one submission. An optional background activity (for example,
/// a display refresh loop) is cancelled and joined before the final report.
/// It must cooperate with cancellation and must not block the scheduler.
///
/// ```mbt check
/// async test {
///   let totals = []
///   let count : @sh.Reporter = run => {
///     let mut finished = 0
///     @sh.listener(
///       on_progress=(_, event) => if event is Finished(_) { finished += 1 },
///       on_report=_ => totals.push((finished, run.view().nodes().length())),
///     )
///   }
///   let read = @sh.task("Read", () => ())
///   (read & read).run(reporter=count)
///   assert_eq(totals, [(1, 1)])
/// }
/// ```
pub fn listener(
  on_progress? : (NodeRef, Progress) -> Unit,
  on_report? : (RunReport) -> Unit,
  background? : async () -> Unit noraise,
) -> Listener {
  { on_progress, on_report, background, }
}
