///|
/// A launch capability for the current scope. Never store it past scope exit.
struct Jobs {
  group : @async.TaskGroup
  mut open : Bool
}

///|
/// A script receiver or task launcher was used after its callback returned.
pub suberror ScopeClosed

///|
/// Accept an ordinary named async function. Returning joins all pending tasks.
pub async fn scope(body : async (Jobs) -> Unit) -> Unit {
  @async.with_task_group(group => {
    let jobs = Jobs::{ group, open: true, }
    defer {
      jobs.open = false
    }
    body(jobs)
  })
}

///|
/// Runs with live output. A second wait observes the same completion.
#alias("_[_]")
pub fn Jobs::start(
  self : Jobs,
  command : @process.Cmd,
) -> @async.Task[Unit] raise {
  guard self.open else { raise ScopeClosed }
  self.group.spawn(() => run[command])
}

///|
/// Keep captured output for short text queries only.
pub fn Jobs::capture(
  self : Jobs,
  command : @process.Cmd,
) -> @async.Task[String] raise {
  guard self.open else { raise ScopeClosed }
  self.group.spawn(() => text[command])
}

///|
pub(all) enum Awaiter {
  Await
}

///|
#alias("_[_]")
pub async fn[A] Awaiter::join(_self : Awaiter, task : @async.Task[A]) -> A {
  task.wait()
}
