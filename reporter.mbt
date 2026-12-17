///|
/// A reporter opens a fresh listener for each validated submission.
/// Observers may opt into command text. Trusted observers can also recover
/// the original stage error by checking the completed report.
pub type Reporter = async (RunInfo) -> Listener noraise

///|
#derive(Eq)
pub(all) enum OutputStream {
  Stdout
  Stderr
}

///|
/// A UTF-8 text fragment. Append LF only when `newline` is true. Very long
/// lines may arrive in several fragments. Treat child text as untrusted.
pub(all) struct Output {
  stream : OutputStream
  text : String
  newline : Bool
}

///|
/// A read-only view of a running submission. The final report shares its
/// identity and timing data, but does not retain listener callbacks.
struct RunInfo {
  report : RunReport
  jobs : Int32
  // Finalizers for partially opened compositions, shared across nesting.
  opening : Array[(RunReport) -> Unit]
  drains : Array[async () -> Unit noraise]
}

///|
/// Console progress and report callbacks are synchronous. Give their
/// writer an async boundary after each notification, including cleanup.
#internal(internal, "For Moonsh's console reporters")
#doc(hidden)
pub fn RunInfo::on_flush(
  self : RunInfo,
  drain : async () -> Unit noraise,
) -> Unit {
  self.drains.push(drain)
}

///|
async fn RunInfo::flush(self : RunInfo) -> Unit noraise {
  for drain in self.drains {
    drain()
  }
}

///|
/// After cancellation, give the writer a bounded chance to deliver the
/// summary. A stalled reader must not prevent the original error escaping.
async fn RunInfo::finish_output(self : RunInfo) -> Unit noraise + nocancel {
  guard !self.drains.is_empty() else { return }
  defer self.drains.clear()
  @async.protect_from_cancel(() => @async.with_timeout(5000, () => self.flush())) catch {
    _ => eprintln("Moonsh could not finish writing the report")
  }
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
  self.report.timer(node).elapsed_ms()
}

///|
struct Listener {
  on_progress : ((NodeRef, Progress) -> Unit)?
  on_output : (async (NodeRef, Output) -> Unit noraise)?
  on_report : ((RunReport) -> Unit)?
  backgrounds : Array[async () -> Unit noraise]
}

///|
/// Listen to one submission. An optional background activity (for example,
/// a display refresh loop) is cancelled and joined before the final report.
/// It must cooperate with cancellation and must not block the scheduler.
/// Subscribing to `on_output` routes inherited command streams through pipes.
/// Different tasks and channels may call it concurrently. Awaiting a slow
/// consumer applies backpressure. Explicit command redirections take priority.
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
  on_output? : async (NodeRef, Output) -> Unit noraise,
  on_report? : (RunReport) -> Unit,
  background? : async () -> Unit noraise,
) -> Listener {
  let backgrounds = match background {
    Some(refresh) => [refresh]
    None => []
  }
  { on_progress, on_output, on_report, backgrounds, }
}

///|
/// Observe a single submission in declaration order. Subscription state is
/// per run. Output is piped only if at least one listener requests it.
///
/// ```mbt check
/// async test {
///   let seen = []
///   let record : @sh.Reporter = _ => {
///     @sh.listener(on_report=r => seen.push(r.id()))
///   }
///   let work = @sh.task("Check", () => ())
///   work.run(reporter=@sh.reporters([record, record]))
///   assert_eq(seen.length(), 2)
///   assert_true(seen[0] == seen[1])
/// }
/// ```
pub fn reporters(factories : ArrayView[Reporter]) -> Reporter {
  let sources = factories.to_owned()
  run => {
    let start = run.opening.length()
    let progress = []
    let outputs = []
    let backgrounds = []
    for open in sources {
      let observer = open(run)
      if observer.on_progress is Some(send) {
        progress.push(send)
      }
      if observer.on_output is Some(send) {
        outputs.push(send)
      }
      if observer.on_report is Some(finish) {
        run.opening.push(finish)
      }
      // A cancelled probe can still return a fallback listener. Finalize
      // that listener with the opened prefix but do not open the next one.
      if @async.is_being_cancelled() {
        @async.pause()
      }
      backgrounds.append(observer.backgrounds)
    }
    // Once all factories return, this listener owns its callbacks. If a
    // factory is cancelled, the scheduler still has the ordered prefix.
    let finishers = run.opening[start:].to_owned()
    run.opening.truncate(start)
    run.opening.shrink_to_fit()
    let on_output : (async (NodeRef, Output) -> Unit noraise)? = if outputs.is_empty() {
      None
    } else {
      Some((node, output) => {
        for send in outputs {
          send(node, output)
        }
      })
    }
    Listener::{
      on_progress: Some((node, event) => {
        for send in progress {
          send(node, event)
        }
      }),
      on_output,
      on_report: Some(report => {
        for finish in finishers {
          finish(report)
        }
      }),
      backgrounds,
    }
  }
}
