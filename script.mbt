///|
/// Derived receivers keep the same task group and use separate template writers.
struct Shell {
  ctx : Context
  state : ScriptState
}

///|
priv struct ScriptState {
  group : @async.TaskGroup
  executor : Executor
  mut owners : Int32
  mut unfinished : Int32
}

///|
/// Only admission and observer configuration span submissions. The task
/// group belongs to the script and each run owns its graph and outcomes.
priv struct Executor {
  jobs : Int32
  shared : @semaphore.Semaphore?
  reporter : Reporter?
}

///|
pub suberror ScopeClosed

///|
/// By default each plan gets its own job budget. With shared=true all
/// submissions and direct commands in this script share the same slots.
/// Use sh.scope for a parent that submits and awaits children in this pool.
/// The reporter observes plan submissions, including background plans.
/// Direct commands and waits on existing handles do not open a new run.
pub async fn script(
  body : async (Shell) -> Unit,
  ctx~ : Context = context(),
  jobs~ : Int32 = 2,
  shared~ : Bool = false,
  reporter? : Reporter,
) -> Unit {
  guard jobs > 0 else { fail("jobs must be positive") }
  let executor = Executor::{
    jobs,
    shared: if shared {
      Some(@semaphore.Semaphore(jobs))
    } else {
      None
    },
    reporter,
  }
  executor.script(body, ctx)
}

///|
async fn Executor::script(
  self : Executor,
  body : async (Shell) -> Unit,
  ctx : Context,
) -> Unit {
  @async.with_task_group(group => {
    let state = ScriptState::{
      group,
      executor: self,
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
/// Defer a nested script as one plan step. It inherits the command context
/// at definition and the executor at submission. The body coordinates
/// children without holding a shared slot and joins them before returning.
pub fn Shell::scope(
  self : Shell,
  label : String,
  body : async (Shell) -> Unit,
) -> Plan {
  let ctx = self.ctx
  plan(Leaf(label, Coordinate(executor => executor.script(body, ctx))))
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
  sh.state.executor.with_slot(() => cmd.run() |> ignore)
  Run
}

///|
pub impl Mode for Line with fn dispatch(sh, piece) {
  let Text(raw) = Mode::dispatch(sh, piece)
  Line(raw.trim_end(chars="\n").to_owned())
}

///|
pub impl Mode for Text with fn dispatch(sh, piece) {
  let cmd : @process.Cmd = PartResult::emit(sh.ctx, piece)
  Text(sh.state.executor.with_slot(() => capture(cmd)))
}

///|
pub impl Mode for Spawn with fn dispatch(sh, piece) {
  let cmd : @process.Cmd = PartResult::emit(sh.ctx, piece)
  let task = sh.state.group.spawn(() => {
    sh.state.executor.with_slot(() => cmd.run() |> ignore)
  })
  Spawn(started(task, _ => None))
}

///|
pub impl Mode for Job with fn dispatch(sh, piece) {
  let cmd : @process.Cmd = PartResult::emit(sh.ctx, piece)
  let task = sh.state.group.spawn(() => {
    sh.state.executor.with_slot(() => capture(cmd))
  })
  Job(started(task, text => Some(text)))
}

///|
async fn[T] Executor::with_slot(self : Executor, work : async () -> T) -> T {
  guard self.shared is Some(slots) else { return work() }
  slots.acquire()
  defer slots.release()
  if @async.is_being_cancelled() {
    @async.pause()
  }
  work()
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
