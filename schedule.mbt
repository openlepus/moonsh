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
/// When both are supplied, the reporter receives each notification before
/// the corresponding callback.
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
  reporter? : Reporter,
  on_progress? : (NodeRef, Progress) -> Unit,
  on_report? : (RunReport) -> Unit,
) -> Unit {
  guard jobs > 0 else { fail("jobs must be positive") }
  let executor = Executor::{ jobs, reporter, shared: None, }
  executor.run(self, on_progress?, on_report?)
}

///|
async fn Executor::run(
  self : Executor,
  input : Plan,
  on_progress? : (NodeRef, Progress) -> Unit,
  on_report? : (RunReport) -> Unit,
) -> Unit {
  let plan = input.compile_plan()
  let report = if self.reporter is Some(_) || on_report is Some(_) {
    Some(RunReport::new(plan.view))
  } else {
    None
  }
  plan.execute(self, report, on_progress?, on_report?)
}

///|
async fn Compiled::execute(
  plan : Compiled,
  executor : Executor,
  report : RunReport?,
  on_progress? : (NodeRef, Progress) -> Unit,
  on_report? : (RunReport) -> Unit,
) -> Unit {
  let { jobs, reporter, .. } = executor
  let timed = report.map(report => {
    (
      RunInfo::{ report, jobs, opening: [], drains: [], },
      @bench.monotonic_clock_start(),
    )
  })
  let mut observer = listener()
  defer (if timed is Some((run, start)) {
    let result = run.report
    if @async.is_being_cancelled() || !run.opening.is_empty() {
      result.stop_once(Interrupted)
    }
    // Freeze before the first callback, including any listeners that opened
    // before cancellation interrupted a composed reporter factory.
    result.elapsed = elapsed_since(start)
    if !run.opening.is_empty() {
      for finish in run.opening {
        finish(result)
      }
      run.opening.clear()
      run.opening.shrink_to_fit()
    }
    if observer.on_report is Some(finish) {
      finish(result)
    }
    run.finish_output()
    if on_report is Some(deliver) {
      deliver(result)
    }
  })
  if reporter is Some(open_run) && timed is Some((run, _)) {
    observer = open_run(run)
  }
  let progress = match (observer.on_progress, on_progress) {
    (Some(first), Some(second)) =>
      Some((node, event) => {
        first(node, event)
        second(node, event)
      })
    (Some(_), _) => observer.on_progress
    _ => on_progress
  }
  let state = Schedule::{
    plan,
    on_progress: progress,
    on_output: observer.on_output,
    executor,
    slots: @semaphore.Semaphore(jobs),
    failed: false,
    signals: Map([]),
    run: timed.map(pair => pair.0),
  }
  if !observer.backgrounds.is_empty() {
    @async.with_task_group(group => {
      for refresh in observer.backgrounds {
        group.spawn_bg(no_wait=true, () => refresh())
      }
      state.schedule(plan.view.tree, refresh_scope=true)
    })
  } else {
    state.schedule(plan.view.tree)
  }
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
  executor : Executor
  on_progress : ((NodeRef, Progress) -> Unit)?
  on_output : (async (NodeRef, Output) -> Unit noraise)?
  run : RunInfo?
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
async fn Schedule::schedule(
  self : Schedule,
  p : Position,
  refresh_scope~ : Bool = false,
) -> Unit {
  guard !self.failed else { return }
  match p.kind {
    Sequence =>
      for child in p.children {
        self.schedule(child, refresh_scope~)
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
            let error = TimedOut(p.label, ms)
            if self.run is Some(run) {
              run.report.stop_once(
                DeadlineExceeded({ view: self.plan.view, position: p, }),
                error~,
              )
            }
            raise error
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
        execute_stage(self, p.label, index, refresh_scope~)
        // A failure must reach the task group before waiting on a writer
        // that a sibling might hold. The final report drains those events.
        if self.run is Some(run) {
          run.flush()
        }
      })
  }
}

///|
async fn execute_stage(
  state : Schedule,
  label : String,
  index : Int32,
  refresh_scope~ : Bool,
) -> Unit {
  if state.executor.shared is Some(_) && state.plan.work[index] is Coordinate(_) {
    // Waiting for children cannot hold the last slot they need to start.
    return invoke_stage(state, label, index, refresh_scope~)
  }
  // Limit the number of contenders each run sends to the shared FIFO.
  // Leave other ready leaves in this run's own cancellation scope.
  state.slots.acquire()
  defer state.slots.release()
  state.executor.with_slot(() => {
    invoke_stage(state, label, index, refresh_scope~)
  })
}

///|
async fn invoke_stage(
  state : Schedule,
  label : String,
  index : Int32,
  refresh_scope~ : Bool,
) -> Unit {
  let mut completed = false
  defer (if !completed { state.failed = true })
  guard !state.failed else { return }
  if @async.is_being_cancelled() {
    @async.pause()
  }
  // Only admission counts as a start. Joining another occurrence, waiting
  // for a prerequisite, and waiting for a slot leave the result Skipped.
  if state.run is Some(run) {
    run.report.start(index)
  }
  // Cancellation can unwind directly past catch. Publish the same terminal
  // result to both observers after the invoked work has unwound.
  let mut outcome : Outcome = Cancelled
  defer {
    let result = if @async.is_being_cancelled() { Cancelled } else { outcome }
    if state.run is Some(run) {
      run.report.record(index, result)
    }
    if state.on_progress is Some(notify) {
      notify({ view: state.plan.view, index, }, Finished(result))
    }
  }
  if state.on_progress is Some(notify) {
    notify({ view: state.plan.view, index, }, Started)
    if state.run is Some(run) && !run.drains.is_empty() {
      run.flush()
      guard !state.failed else { return }
      if @async.is_being_cancelled() {
        @async.pause()
      }
    }
  }
  let emit : (async (Output) -> Unit noraise)? = match state.on_output {
    Some(send) =>
      Some(output => send({ view: state.plan.view, index, }, output))
    None => None
  }
  state.plan.work[index].invoke(state.executor, emit) catch {
    cause => {
      if @async.is_being_cancelled() {
        raise cause
      }
      let (reason, error) : (StepFailure, StageError) = match cause {
        @process.CommandFailed(code, ..) =>
          (ExitCode(code), Exited(label, code))
        @os_error.OsError(_, raw_code~, ..) =>
          (SystemCode(raw_code), SystemError(label, raw_code))
        other => (ActionError, ActionFailed(label, other))
      }
      outcome = Failed(reason)
      if state.run is Some(run) {
        run.report.stop_once(
          StepFailed({ view: state.plan.view, index, }),
          error~,
        )
      }
      raise error
    }
  }
  // A refresh group adds one cancellation boundary for work that would
  // otherwise run directly in the caller. Parallel and deadline scopes
  // already have their own boundary. Never yield to their peers between
  // completing an invocation and recording its result.
  if refresh_scope && state.run is Some(run) {
    run.report.freeze(index)
    @async.pause()
  }
  completed = true
  outcome = Succeeded
}

///|
async fn Work::invoke(
  self : Work,
  executor : Executor,
  emit : (async (Output) -> Unit noraise)?,
) -> Unit {
  match self {
    Command(_, cmd) =>
      match emit {
        Some(send) => run_streamed(cmd, send)
        None => cmd.run() |> ignore
      }
    Action(work) => work()
    Coordinate(body) => body(executor)
  }
}
