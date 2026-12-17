///|
/// A label for a command or closure. Each command gets its own buffer,
/// even inside another interpolation on the same context.
struct Stage {
  context : Context
  label : String
}

///|
/// Keep the writer inline, as in sh["Compile"] <+ "moon build".
#alias("_[_]")
pub fn Context::stage(self : Context, label : String) -> Stage {
  { context: { ..self, draft: fresh(), }, label, }
}

///|
/// Intermediate fragments return Unit. Only the last one completes a Plan.
pub trait StageResult {
  fn finish(Stage, Part) -> Self raise
}

///|
pub impl StageResult for Unit with fn finish(stage, part) {
  PartResult::emit(stage.context, part)
}

///|
pub impl StageResult for Plan with fn finish(stage, part) {
  stage.context.complete(part).plan(stage.context, stage.label)
}

///|
fn Template::plan(self : Template, ctx : Context, label : String) -> Plan raise {
  let cmd = self.compile(ctx)
  let template = StringBuilder()
  for piece in self.parts {
    match piece {
      Literal(s) => template.write_string(s)
      Arg(_) => template.write_string("<arg>")
      Args(_) => template.write_string("<args>")
    }
  }
  plan(Leaf(label, Command(template.to_string(), cmd)))
}

///|
pub impl PartResult for Plan with fn emit(ctx, part) {
  ctx.complete(part).plan(ctx, "Command")
}

///|
pub impl PartResult for Step with fn emit(ctx, part) {
  Step(PartResult::emit(ctx, part))
}

///|
/// An inert named plan binding. Use `let Step(p) = sh["Test"] <+ "moon test"`.
pub(all) struct Step(Plan)

///|
/// Bind a closure as a named step, as in `let Step(p) = sh.stage("Save")[save]`.
/// The closure controls its own working directory and environment.
#alias("_[_]")
pub fn Stage::task(self : Stage, work : async () -> Unit) -> Step {
  Step(task(self.label, work))
}

///|
pub impl StageResult for Step with fn finish(stage, part) {
  Step(StageResult::finish(stage, part))
}

///|
#callsite(autofill(args_loc))
pub fn[R : StageResult] Stage::write_string(
  self : Stage,
  s : String,
  args_loc~ : ArgsLoc,
) -> R raise {
  self.context.check_source(args_loc, literal=true)
  R::finish(self, Literal(s))
}

///|
#callsite(autofill(args_loc))
pub fn[A : ShellArg, R : StageResult] Stage::write_string_interpolation(
  self : Stage,
  value : A,
  args_loc~ : ArgsLoc,
) -> R raise {
  self.context.check_source(args_loc, literal=false)
  R::finish(self, value.part())
}
