///|
pub using @core {
  type Spawn,
  type Line,
  type Text,
  type Job,
  type Cmd,
  type Context,
  context,
  wait,
}

///|
/// A script with function and plan indexing. Derivations share its task group.
struct Shell {
  script : @core.Script
  jobs : Int32
}

///|
/// Use the core script scope for template tracking, cancellation and joins.
/// The job limit applies separately to each submitted plan.
pub async fn script(
  body : async (Shell) -> Unit,
  ctx~ : Context = context(),
  jobs~ : Int32 = 2,
) -> Unit {
  guard jobs > 0 else { fail("jobs must be positive") }
  @core.script(inner => body({ script: inner, jobs, }), ctx~)
}

///|
pub fn Shell::at(self : Shell, path : String) -> Shell {
  { ..self, script: self.script.at(path), }
}

///|
pub fn Shell::env(
  self : Shell,
  vars : Map[String, String],
  unset~ : ArrayView[String] = [],
) -> Shell {
  { ..self, script: self.script.env(vars, unset~), }
}

///|
pub fn Shell::accept(self : Shell, codes : ArrayView[Int32]) -> Shell raise {
  { ..self, script: self.script.accept(codes), }
}

///|
/// Preserve compiler-provided source locations when forwarding each fragment.
#callsite(autofill(args_loc))
pub async fn[R : @core.Mode] Shell::write_string(
  self : Shell,
  s : String,
  args_loc~ : ArgsLoc,
) -> R {
  self.script.write_string(s, args_loc~)
}

///|
#callsite(autofill(args_loc))
pub async fn[A : @core.ShellArg, R : @core.Mode] Shell::write_string_interpolation(
  self : Shell,
  arg : A,
  args_loc~ : ArgsLoc,
) -> R {
  self.script.write_string_interpolation(arg, args_loc~)
}

///|
/// A lazy step, whether the input was a template, a function or another plan.
pub(all) struct Step(Plan)

///|
pub impl @core.Mode for Step with fn dispatch(script, part) {
  let @core.Step(plan) = @core.Mode::dispatch(script, part)
  Step(from_plan(plan))
}

///|
/// Wait for foreground work, with live output for commands.
pub(all) enum Run {
  Run
}

///|
pub impl @core.Mode for Run with fn dispatch(script, part) {
  let @core.Run = @core.Mode::dispatch(script, part)
  Run
}

///|
/// The input's result type distinguishes a named action from a composed plan.
pub trait Lift {
  fn lift(Input[Self]) -> Plan
}

///|
pub impl Lift for Unit with fn lift(f) {
  from_plan(@core.action("Function", invoke, f))
}

///|
async fn invoke(f : Input[Unit]) -> Unit {
  f()
}

///|
pub impl Lift for Prepared with fn lift(plan) {
  plan
}

///|
/// Choose how to submit a function or a plan by binding its result.
pub trait Mode {
  async fn submit(Shell, Plan) -> Self
}

///|
pub impl Mode for Step with fn submit(_, plan) {
  Step(plan)
}

///|
pub impl Mode for Run with fn submit(sh, plan) {
  plan.run(jobs=sh.jobs)
  Run
}

///|
pub impl Mode for Spawn with fn submit(sh, plan) {
  Spawn(sh.script.spawn(plan.resolve(), jobs=sh.jobs))
}

///|
/// Select Step, Run or Spawn with a result pattern.
#alias("_[_]")
pub async fn[T : Lift, R : Mode] Shell::submit(
  self : Shell,
  input : Input[T],
) -> R {
  self.script.check_open()
  R::submit(self, T::lift(input))
}
