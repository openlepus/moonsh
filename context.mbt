///|
/// Derive new settings without changing the parent process.
/// Use a separate builder per producer. Only finished Cmd values are shareable.
struct Context {
  vars : Map[String, String]
  inherit_parent : Bool
  cwd : String?
  codes : Array[Int32]
  draft : Draft
}

///|
priv struct Draft {
  mut parts : Array[Part]
  mut source : String
  mut first_arg : String?
}

///|
fn fresh() -> Draft {
  { parts: [], source: "", first_arg: None, }
}

///|
pub fn context() -> Context {
  { vars: {}, inherit_parent: true, cwd: None, codes: [0], draft: fresh(), }
}

///|
/// Specify the complete list of valid exit statuses for this context.
/// Use a separate context for a probe such as `sh.accept([0, 1])`.
pub fn Context::accept(
  self : Context,
  codes : ArrayView[Int32],
) -> Context raise {
  guard !codes.is_empty() && codes.iter().all(c => c >= 0 && c <= 255) else {
    fail("Expected exit codes from 0 to 255")
  }
  { ..self, codes: codes.to_owned(), draft: fresh(), }
}

///|
pub fn Context::at(self : Context, path : String) -> Context {
  { ..self, cwd: Some(path), draft: fresh(), }
}

///|
/// A removal requires an explicit snapshot of the parent environment.
/// Removals take precedence over the supplied additions.
pub fn Context::env(
  self : Context,
  vars : Map[String, String],
  unset~ : ArrayView[String] = [],
) -> Context {
  let inherit_parent = self.inherit_parent && unset.is_empty()
  let next = if self.inherit_parent && !inherit_parent {
    let all = @env.get_env_vars()
    all.merge_in_place(self.vars)
    all
  } else {
    self.vars.copy()
  }
  next.merge_in_place(vars)
  for key in unset {
    next.remove(key)
  }
  { ..self, vars: next, inherit_parent, draft: fresh(), }
}

///|
/// Create a command from a real program path and argv. No shell string parsing.
/// Core resolves bare program names. A child PATH override may not affect
/// that lookup. Pass an absolute path to select a specific executable.
/// The executable need only exist when the command starts.
pub fn Context::command(
  self : Context,
  program : String,
  args : ArrayView[String],
) -> @process.Cmd raise {
  guard !program.is_empty() &&
    !program.contains("\u0000") &&
    !args.iter().any(s => s.contains("\u0000")) else {
    fail("Invalid executable or argument")
  }
  let codes = self.codes
  @process.Cmd(
    program,
    args,
    extra_env=self.vars,
    inherit_env=self.inherit_parent,
    cwd?=self.cwd.map(s => s[:]),
    accepted_exit_code=code => codes.contains(code),
  )
}

///|
/// In a synchronous helper, template results are always descriptions.
pub trait PartResult {
  fn emit(Context, Part) -> Self raise
}

///|
pub impl PartResult for Unit with fn emit(ctx, part) {
  ctx.draft.parts.push(part)
}

///|
fn Context::complete(self : Context, part : Part) -> Template {
  let parts = self.draft.parts
  self.draft.parts = []
  parts.push(part)
  Template::{ parts, }
}

///|
pub impl PartResult for @process.Cmd with fn emit(ctx, part) {
  ctx.complete(part).compile(ctx)
}

///|
/// An inert command binding. In a consumer use `let Cmd(c) = sh <+ "true"`.
pub(all) struct Cmd(@process.Cmd)

///|
pub impl PartResult for Cmd with fn emit(ctx, part) {
  Cmd(PartResult::emit(ctx, part))
}

///|
/// A throwing interpolation can leave a partial command even on the same line
/// of a loop. Never combine it with a retry. This SDK coalesces literals and
/// gives each interpolated expression a distinct argument location.
fn Context::check_source(
  self : Context,
  locs : ArgsLoc,
  literal~ : Bool,
) -> Unit raise {
  guard locs.0 is [Some(receiver), Some(arg), ..] else {
    fail("Missing template source")
  }
  let site = receiver.to_string()
  let draft = self.draft
  if draft.parts.is_empty() {
    draft.source = site
    draft.first_arg = None
  } else if draft.source != site ||
    (literal && draft.parts.last() is Some(Literal(_))) ||
    (!literal && draft.first_arg == Some(arg.to_string())) {
    draft.parts = []
    fail("Interrupted template. Start a fresh command.")
  }
  if !literal && draft.first_arg is None {
    draft.first_arg = Some(arg.to_string())
  }
}

///|
#callsite(autofill(args_loc))
pub fn[R : PartResult] Context::write_string(
  self : Context,
  s : String,
  args_loc~ : ArgsLoc,
) -> R raise {
  self.check_source(args_loc, literal=true)
  R::emit(self, Literal(s))
}

///|
#callsite(autofill(args_loc))
pub fn[A : ShellArg, R : PartResult] Context::write_string_interpolation(
  self : Context,
  arg : A,
  args_loc~ : ArgsLoc,
) -> R raise {
  self.check_source(args_loc, literal=false)
  R::emit(self, arg.part())
}
