///|
pub struct Runner {}

///|
pub let run : Runner = Runner::{ }

///|
#alias("_[_]")
pub async fn Runner::execute(_self : Runner, cmd : @process.Cmd) -> Unit {
  cmd.run() |> ignore
}

///|
pub struct TextReader {}

///|
pub let text : TextReader = TextReader::{ }

///|
#alias("_[_]")
pub async fn TextReader::read(_self : TextReader, cmd : @process.Cmd) -> String {
  capture(cmd)
}

///|
pub struct Probe {}

///|
pub let ok : Probe = Probe::{ }

///|
#alias("_[_]")
pub async fn Probe::success(_self : Probe, cmd : @process.Cmd) -> Bool {
  try {
    cmd.run() |> ignore
    true
  } catch {
    @process.CommandFailed(_, ..) => false
    e => raise e
  }
}

///|
pub async fn serial(steps : ArrayView[@process.Cmd]) -> Unit {
  for step in steps {
    run[step]
  }
}

///|
/// Only for independent commands. Preserve live logs. A rejected exit
/// cancels siblings. The task group joins them before returning.
pub async fn parallel(
  steps : ArrayView[@process.Cmd],
  jobs~ : Int32 = 2,
) -> Unit {
  guard jobs > 0 else { fail("jobs must be positive") }
  let actions : Array[async () -> Unit] = []
  for cmd in steps {
    actions.push(() => run[cmd])
  }
  @async.all(actions, max_concurrency=jobs) |> ignore
}
