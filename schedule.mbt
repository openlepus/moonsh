///|
/// Stage errors avoid copying argv or OS error context into diagnostics.
pub suberror StageError {
  Exited(String, Int32)
  SystemError(String, Int32)
  TimedOut(String, Int32)
  ActionFailed(String, Error)
}

///|
/// Include the public stage name in diagnostics. Inspect ActionFailed's
/// second field explicitly to recover the original MoonBit exception.
pub impl Show for StageError with fn output(self, logger) {
  match self {
    Exited(label, code) =>
      logger.write_string("\{label} exited with status \{code}")
    SystemError(label, code) =>
      logger.write_string("\{label} failed with OS error \{code}")
    TimedOut(label, ms) =>
      logger.write_string("\{label} timed out after \{ms} ms")
    ActionFailed(label, _) => logger.write_string("\{label} failed")
  }
}

///|
/// Use one concurrency limit for all leaves, even in nested parallel groups.
/// A pipeline or a MoonBit action occupies one slot.
/// An optional progress callback observes each admitted node on entry
/// and exit. The report callback runs once after cleanup, before returning
/// or propagating the original error. Invalid plans trigger neither callback.
///
/// ```mbt check
/// async test {
///   let p = @sh.action("Check", _ => (), ())
///   let reports : Array[@sh.RunReport] = []
///   (p & p).run(on_report=report => reports.push(report))
///   assert_eq(reports[0].entries().length(), 1)
///   assert_true(reports[0].outcome(p.inspect().node(p)) is Some(Succeeded))
/// }
/// ```
pub async fn Input::run(
  self : Plan,
  jobs~ : Int32 = 2,
  on_progress? : (NodeRef, Progress) -> Unit,
  on_report? : (RunReport) -> Unit,
) -> Unit {
  guard jobs > 0 else { fail("jobs must be positive") }
  let plan = self.compile_plan()
  let report = on_report.map(_ => RunReport::new(plan.view))
  let state = Schedule::{
    plan,
    on_progress,
    slots: @semaphore.Semaphore(jobs),
    failed: false,
    signals: Map([]),
    report,
  }
  defer (if on_report is Some(deliver) && report is Some(result) {
    if @async.is_being_cancelled() {
      result.stop_once(Interrupted)
    }
    deliver(result)
  })
  state.schedule(plan.view.tree)
}

///|
/// A signal is private to one submission. Waiting for a prerequisite or
/// another occurrence must never hold a job slot.
priv struct Completion {
  ready : @async.Cond
  mut started : Bool
  mut done : Bool
}

///|
/// Close the shared gate on failure before a released slot can wake a peer.
priv struct Schedule {
  plan : Compiled
  on_progress : ((NodeRef, Progress) -> Unit)?
  report : RunReport?
  slots : @semaphore.Semaphore
  mut failed : Bool
  signals : Map[NodeId, Completion]
}

///|
fn Schedule::signal(self : Schedule, id : NodeId) -> Completion {
  match self.signals.get(id) {
    Some(signal) => signal
    None => {
      let signal = Completion::{
        ready: @async.Cond(),
        started: false,
        done: false,
      }
      self.signals[id] = signal
      signal
    }
  }
}

///|
async fn Completion::wait(self : Completion) -> Unit noraise {
  while !self.done {
    self.ready.wait()
  }
}

///|
/// The first occurrence owns the work and any deadline. Other references
/// join it, including references reached before all prerequisites are ready.
async fn Schedule::once(
  self : Schedule,
  id : NodeId,
  f : async () -> Unit,
) -> Unit {
  let signal = self.signal(id)
  if signal.started {
    signal.wait()
  } else {
    signal.started = true
    f()
    signal.done = true
    signal.ready.broadcast()
  }
}

///|
async fn Schedule::schedule(self : Schedule, p : Position) -> Unit {
  guard !self.failed else { return }
  match p.kind {
    Sequence =>
      for child in p.children {
        self.schedule(child)
      }
    Parallel =>
      @async.with_task_group(group => {
        for child in p.children {
          group.spawn_bg(() => self.schedule(child))
        }
      })
    Deadline(ms) =>
      self.once(p.id, () => {
        @async.with_task_group(group => {
          group.spawn_bg(no_wait=true) <| () => {
            @async.sleep(ms)
            self.failed = true
            if self.report is Some(report) {
              report.stop_once(
                DeadlineExceeded({ view: self.plan.view, position: p, }),
              )
            }
            raise TimedOut(p.label, ms)
          }
          self.schedule(p.children[0])
        })
      })
    Command | Action =>
      self.once(p.id, () => {
        let view = self.plan.view
        let index = view.index[p.id]
        for parent in view.vertices[index].parents {
          self.signal(view.vertices[parent].positions[0].id).wait()
        }
        execute_stage(self, p.label, index)
      })
  }
}

///|
async fn execute_stage(state : Schedule, label : String, index : Int32) -> Unit {
  state.slots.acquire()
  let mut completed = false
  defer {
    if !completed {
      state.failed = true
    }
    state.slots.release()
  }
  guard !state.failed else { return }
  if @async.is_being_cancelled() {
    @async.pause()
  }
  // Only admission counts as a start. Joining another occurrence, waiting
  // for a prerequisite, and waiting for a slot leave the result Skipped.
  if state.report is Some(report) {
    report.start(index)
  }
  if state.on_progress is Some(notify) {
    notify({ view: state.plan.view, index, }, Started)
  }
  // Cancellation can unwind directly past catch. Publish the same terminal
  // result to both observers after the invoked work has unwound.
  let mut outcome : Outcome = Cancelled
  defer {
    let result = if @async.is_being_cancelled() { Cancelled } else { outcome }
    if state.report is Some(report) {
      report.record(index, result)
    }
    if state.on_progress is Some(notify) {
      notify({ view: state.plan.view, index, }, Finished(result))
    }
  }
  (state.plan.work[index].invoke)() catch {
    @process.CommandFailed(code, ..) => {
      outcome = Failed(ExitCode(code))
      raise Exited(label, code)
    }
    @os_error.OsError(_, raw_code~, ..) => {
      outcome = Failed(SystemCode(raw_code))
      raise SystemError(label, raw_code)
    }
    e =>
      if @async.is_being_cancelled() {
        raise e
      } else {
        outcome = Failed(ActionError)
        raise ActionFailed(label, e)
      }
  }
  completed = true
  outcome = Succeeded
}
