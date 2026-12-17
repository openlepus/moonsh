///|
/// A handle stores the task that has already started. Reusing it never
/// recreates the command. Only the indexed Await pattern needs optional text.
struct Running[A] {
  task : @async.Task[A]
  output : (A) -> String?
}

///|
pub type Handle[A] = Input[Running[A]]

///|
fn[A] started(task : @async.Task[A], output : (A) -> String?) -> Handle[A] {
  let running = Running::{ task, output, }
  Input(() => running)
}

///|
/// Keep the task's original result type for wait <| task.
#as_free_fn(wait)
pub async fn[A] Input::wait(self : Handle[A]) -> A {
  self().task.wait()
}

///|
/// Captured stdout (even the empty string) or None for a live-output task.
pub(all) struct Await(String?)

///|
/// A pending plan can be run repeatedly. A handle only observes its task.
enum Request {
  Ready(Plan)
  Observe(async () -> String?)
}

///|
fn Request::step(self : Request) -> Plan {
  match self {
    Ready(p) => p
    Observe(read) => task("Await", () => read() |> ignore)
  }
}

///|
pub trait Lift {
  fn lift(Input[Self]) -> Request
}

///|
pub impl Lift for Unit with fn lift(f) {
  Ready(task("Function", () => f()))
}

///|
pub impl Lift for Node with fn lift(p) {
  Ready(p)
}

///|
pub impl[A] Lift for Running[A] with fn lift(handle) {
  Observe(() => {
    let running = handle()
    (running.output)(running.task.wait())
  })
}

///|
/// Select the effect from the result pattern of sh[input].
pub trait Submit {
  async fn submit(Shell, Request) -> Self
}

///|
pub impl Submit for Step with fn submit(_, request) {
  Step(request.step())
}

///|
pub impl Submit for Await with fn submit(sh, request) {
  match request {
    Observe(read) => Await(read())
    Ready(p) => {
      p.run(jobs=sh.state.jobs, reporter?=sh.state.reporter)
      Await(None)
    }
  }
}

///|
pub impl Submit for Run with fn submit(sh, request) {
  let Await(_) = Submit::submit(sh, request)
  Run
}

///|
/// Bind a completed submission and decide when to propagate its failure.
/// Handles only wait for existing work and cannot submit a new report.
///
/// ```mbt check
/// async test {
///   @sh.script(sh => {
///     let @sh.Step(check) = sh <+ "true"
///     let @sh.Report(report) = sh[check]
///     assert_true(report.succeeded())
///     report.check()
///   })
/// }
/// ```
pub(all) struct Report(RunReport)

///|
pub impl Submit for Report with fn submit(sh, request) {
  guard request is Ready(p) else {
    fail("Report requires a new plan submission")
  }
  let plan = p.compile_plan()
  let report = RunReport::new(plan.view)
  plan.execute(sh.state.jobs, Some(report), reporter?=sh.state.reporter) catch {
    error => if !report.failed() { raise error }
  }
  // The final action may have handled cancellation locally for cleanup.
  // Only observers receive an interrupted report.
  if @async.is_being_cancelled() {
    @async.pause()
  }
  Report(report)
}

///|
/// An action can use its receiver after the body returns. A plain child
/// process cannot, so only submitted plans need to extend the lifetime.
pub impl Submit for Spawn with fn submit(sh, request) {
  let state = sh.state
  // Waiting on a handle preserves the existing Await action's error boundary.
  // It does not submit the underlying plan a second time.
  let p = request.step()
  let reporter = if request is Ready(_) { state.reporter } else { None }
  state.owners += 1
  let task = state.group.spawn(() => {
    defer {
      state.owners -= 1
    }
    p.run(jobs=state.jobs, reporter?)
    sh.check_finished()
  })
  Spawn(started(task, _ => None))
}

///|
#alias("_[_]")
pub async fn[T : Lift, R : Submit] Shell::submit(
  self : Shell,
  input : Input[T],
) -> R {
  self.check_open()
  R::submit(self, T::lift(input))
}
