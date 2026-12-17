///|
/// Derived receivers keep the same task group and use separate template writers.
struct Shell {
  ctx : Context
  state : ScriptState
}

///|
priv struct ScriptState {
  group : @async.TaskGroup
  jobs : Int32
  reporter : Reporter?
  mut owners : Int32
  mut unfinished : Int32
}

///|
pub suberror ScopeClosed

///|
/// Give each submitted plan its own job budget. The group joins every task.
/// The reporter observes plan submissions, including background plans.
/// Direct commands and waits on existing handles do not open a new run.
pub async fn script(
  body : async (Shell) -> Unit,
  ctx~ : Context = context(),
  jobs~ : Int32 = 2,
  reporter? : Reporter,
) -> Unit {
  guard jobs > 0 else { fail("jobs must be positive") }
  @async.with_task_group(group => {
    let state = ScriptState::{
      group,
      jobs,
      reporter,
      owners: 1,
      unfinished: 0,
    }
    defer {
      state.owners -= 1
    }
    let sh = Shell::{ ctx: { ..ctx, draft: fresh(), }, state, }
    body(sh)
    sh.check_finished()
  })
}

///|
fn Shell::check_open(self : Shell) -> Unit raise {
  guard self.state.owners > 0 else { raise ScopeClosed }
}

///|
/// The last producer checks for incomplete fragments. A sibling may
/// still be evaluating an interpolation when the callback returns.
fn Shell::check_finished(self : Shell) -> Unit raise {
  guard self.state.owners > 1 || self.state.unfinished == 0 else {
    fail("Unfinished script command")
  }
}

///|
/// Derive a working directory without changing the task owner.
pub fn Shell::at(self : Shell, path : String) -> Shell {
  { ..self, ctx: self.ctx.at(path), }
}

///|
pub fn Shell::env(
  self : Shell,
  vars : Map[String, String],
  unset~ : ArrayView[String] = [],
) -> Shell {
  { ..self, ctx: self.ctx.env(vars, unset~), }
}

///|
pub fn Shell::accept(self : Shell, codes : ArrayView[Int32]) -> Shell raise {
  { ..self, ctx: self.ctx.accept(codes), }
}

///|
pub fn Shell::command(
  self : Shell,
  program : String,
  args : ArrayView[String],
) -> @process.Cmd raise {
  self.ctx.command(program, args)
}

///|
/// A labelled step has a separate writer, including in a synchronous helper.
pub fn Shell::stage(self : Shell, label : String) -> Stage {
  self.ctx[label]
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
pub(all) struct Spawn(Handle[Unit])

///|
pub(all) struct Job(Handle[String])

///|
/// Only intermediate interpolation fragments are Unit.
pub trait Mode {
  async fn dispatch(Shell, Part) -> Self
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
  let cmd : @process.Cmd = PartResult::emit(sh.ctx, piece)
  cmd.run() |> ignore
  Run
}

///|
pub impl Mode for Line with fn dispatch(sh, piece) {
  Line(capture(PartResult::emit(sh.ctx, piece)).trim_end(chars="\n").to_owned())
}

///|
pub impl Mode for Text with fn dispatch(sh, piece) {
  Text(capture(PartResult::emit(sh.ctx, piece)))
}

///|
pub impl Mode for Spawn with fn dispatch(sh, piece) {
  let cmd : @process.Cmd = PartResult::emit(sh.ctx, piece)
  let task = sh.state.group.spawn(() => cmd.run() |> ignore)
  Spawn(started(task, _ => None))
}

///|
pub impl Mode for Job with fn dispatch(sh, piece) {
  let cmd : @process.Cmd = PartResult::emit(sh.ctx, piece)
  let task = sh.state.group.spawn(() => capture(cmd))
  Job(started(task, text => Some(text)))
}

///|
/// Track unfinished templates across all derived contexts, including temporary
/// receivers such as sh.at(dir). A discarded Unit must never start a process.
async fn[R : Mode] Shell::fragment(
  self : Shell,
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
pub async fn[R : Mode] Shell::write_string(
  self : Shell,
  s : String,
  args_loc~ : ArgsLoc,
) -> R {
  self.fragment(args_loc, Literal(s))
}

///|
#callsite(autofill(args_loc))
pub async fn[A : ShellArg, R : Mode] Shell::write_string_interpolation(
  self : Shell,
  arg : A,
  args_loc~ : ArgsLoc,
) -> R {
  self.fragment(args_loc, arg.part())
}
