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
  let plan = self.compile_plan()
  let state = Schedule::{
    plan,
    slots: @semaphore.Semaphore(jobs),
    failed: false,
    signals: Map([]),
  }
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
        execute_stage(self, p.label, self.plan.work[index].invoke)
      })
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
