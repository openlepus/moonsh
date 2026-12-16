///|
/// Waiting again observes the same completion.
pub async fn[A] wait(task : @async.Task[A]) -> A {
  task.wait()
}

///|
/// A named function becomes an action. A plan already describes its work.
pub trait Lift {
  fn lift(Input[Self]) -> Plan
}

///|
pub impl Lift for Unit with fn lift(f) {
  plan(Action("Function", () => f()))
}

///|
pub impl Lift for Node with fn lift(p) {
  p
}

///|
/// Select Step, Run or Spawn for an indexed input.
pub trait Submit {
  async fn submit(Shell, Plan) -> Self
}

///|
pub impl Submit for Step with fn submit(_, p) {
  Step(p)
}

///|
pub impl Submit for Run with fn submit(sh, p) {
  p.run(jobs=sh.state.jobs)
  Run
}

///|
/// An action can use its receiver after the body returns. A plain child
/// process cannot, so only submitted plans need to extend the lifetime.
pub impl Submit for Spawn with fn submit(sh, p) {
  let state = sh.state
  state.owners += 1
  Spawn(
    state.group.spawn(() => {
      defer {
        state.owners -= 1
      }
      p.run(jobs=state.jobs)
      sh.check_finished()
    }),
  )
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
