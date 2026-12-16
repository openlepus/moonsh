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
pub async fn Input::run(self : Plan, jobs~ : Int32 = 2) -> Unit {
  guard jobs > 0 else { fail("jobs must be positive") }
  self.schedule({ slots: @semaphore.Semaphore(jobs), failed: false, })
}

///|
/// One gate per run prevents an inner failure from admitting queued work
/// before cancellation has reached the other groups.
priv struct Schedule {
  slots : @semaphore.Semaphore
  mut failed : Bool
}

///|
async fn Input::title(self : Plan) -> String {
  match self() {
    Command(label, _, _) | Action(label, _) => label
    Serial(_) => "sequence"
    Parallel(_) => "parallel"
    Deadline(_, child) => child.title()
  }
}

///|
async fn Input::schedule(self : Plan, state : Schedule) -> Unit {
  guard !state.failed else { return }
  match self() {
    Serial(steps) =>
      for child in steps {
        child.schedule(state)
      }
    Parallel(steps) =>
      @async.with_task_group(group => {
        for child in steps {
          group.spawn_bg(() => child.schedule(state))
        }
      })
    Deadline(ms, child) =>
      @async.with_task_group(group => {
        // Close the gate before cancellation unwinds the timed-out subtree.
        group.spawn_bg(no_wait=true) <| () => {
          @async.sleep(ms)
          state.failed = true
          raise TimedOut(child.title(), ms)
        }
        child.schedule(state)
      })
    Command(label, _, cmd) =>
      execute_stage(state, label, () => cmd.run() |> ignore)
    Action(label, f) => execute_stage(state, label, f)
  }
}

///|
async fn execute_stage(
  state : Schedule,
  label : String,
  f : async () -> Unit,
) -> Unit {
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
  f() catch {
    @process.CommandFailed(code, ..) => raise Exited(label, code)
    @os_error.OsError(_, raw_code~, ..) => raise SystemError(label, raw_code)
    e =>
      if @async.is_being_cancelled() {
        raise e
      } else {
        raise ActionFailed(label, e)
      }
  }
  completed = true
}
