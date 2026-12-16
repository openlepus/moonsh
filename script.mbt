///|
/// One sh receiver for inert commands, plans, foreground effects and tasks.
/// Keep the receiver inside script. Commands and plans can outlive the scope.
struct Script {
  jobs : Jobs
  ctx : Context
  state : ScriptState
}

///|
priv struct ScriptState {
  mut unfinished : Int32
}

///|
/// Derive a working directory without changing the task owner.
pub fn Script::at(self : Script, path : String) -> Script {
  { ..self, ctx: self.ctx.at(path), }
}

///|
pub fn Script::env(
  self : Script,
  vars : Map[String, String],
  unset~ : ArrayView[String] = [],
) -> Script {
  { ..self, ctx: self.ctx.env(vars, unset~), }
}

///|
pub fn Script::accept(self : Script, codes : ArrayView[Int32]) -> Script raise {
  { ..self, ctx: self.ctx.accept(codes), }
}

///|
pub fn Script::command(
  self : Script,
  program : String,
  args : ArrayView[String],
) -> @process.Cmd raise {
  self.ctx.command(program, args)
}

///|
/// A labelled step has a separate writer, including in a synchronous helper.
#alias("_[_]")
pub fn Script::stage(self : Script, label : String) -> Stage {
  self.ctx[label]
}

///|
/// The named callback owns foreground commands and background handles.
pub async fn script(
  body : async (Script) -> Unit,
  ctx~ : Context = context(),
) -> Unit {
  scope(jobs => {
    let ctx = { ..ctx, draft: fresh(), }
    let state = ScriptState::{ unfinished: 0, }
    let sh = Script::{ jobs, ctx, state, }
    body(sh)
    sh.check_finished()
  })
}

///|
/// The last producer checks for incomplete fragments. A sibling may
/// still be evaluating an interpolation when the callback returns.
fn Script::check_finished(self : Script) -> Unit raise {
  guard self.jobs.owners > 1 || self.state.unfinished == 0 else {
    fail("Unfinished script command")
  }
}

///|
/// Choose one effect by destructuring its unique result constructor.
pub(all) enum Run {
  Run
}

///|
pub(all) struct Line(String)

///|
pub(all) struct Text(String)

///|
pub(all) struct Spawn(@async.Task[Unit])

///|
pub(all) struct Job(@async.Task[String])

///|
/// Only intermediate interpolation fragments are Unit. Custom result
/// bindings can delegate to a built-in mode to finish the same template.
pub(open) trait Mode {
  async fn dispatch(Script, Part) -> Self
}

///|
pub impl Mode for Unit with fn dispatch(sh, piece) {
  PartResult::emit(sh.ctx, piece)
}

///|
pub impl Mode for Cmd with fn dispatch(sh, piece) {
  PartResult::emit(sh.ctx, piece)
}

///|
pub impl Mode for @process.Cmd with fn dispatch(sh, piece) {
  PartResult::emit(sh.ctx, piece)
}

///|
pub impl Mode for Plan with fn dispatch(sh, piece) {
  PartResult::emit(sh.ctx, piece)
}

///|
pub impl Mode for Step with fn dispatch(sh, piece) {
  PartResult::emit(sh.ctx, piece)
}

///|
pub impl Mode for Run with fn dispatch(sh, piece) {
  run[PartResult::emit(sh.ctx, piece)]
  Run
}

///|
pub impl Mode for Line with fn dispatch(sh, piece) {
  Line(line[PartResult::emit(sh.ctx, piece)])
}

///|
pub impl Mode for Text with fn dispatch(sh, piece) {
  Text(text[PartResult::emit(sh.ctx, piece)])
}

///|
pub impl Mode for Spawn with fn dispatch(sh, piece) {
  Spawn(sh.jobs[PartResult::emit(sh.ctx, piece)])
}

///|
pub impl Mode for Job with fn dispatch(sh, piece) {
  Job(sh.jobs.capture(PartResult::emit(sh.ctx, piece)))
}

///|
/// Track unfinished templates across all derived contexts, including temporary
/// receivers such as sh.at(dir). A discarded Unit must never start a process.
async fn[R : Mode] Script::fragment(
  self : Script,
  locs : ArgsLoc,
  piece : Part,
) -> R {
  self.check_open()
  let draft = self.ctx.draft
  let empty = draft.parts.is_empty()
  defer (if empty && !draft.parts.is_empty() {
    self.state.unfinished += 1
  } else if !empty && draft.parts.is_empty() {
    self.state.unfinished -= 1
  })
  self.ctx.check_source(locs, literal=piece is Literal(_))
  R::dispatch(self, piece)
}

///|
#callsite(autofill(args_loc))
pub async fn[R : Mode] Script::write_string(
  self : Script,
  s : String,
  args_loc~ : ArgsLoc,
) -> R {
  self.fragment(args_loc, Literal(s))
}

///|
#callsite(autofill(args_loc))
pub async fn[A : ShellArg, R : Mode] Script::write_string_interpolation(
  self : Script,
  arg : A,
  args_loc~ : ArgsLoc,
) -> R {
  self.fragment(args_loc, arg.part())
}
