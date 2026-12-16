///|
/// A launch capability for the current scope. Never store it past scope exit.
struct Jobs {
  group : @async.TaskGroup
  // The callback and each submitted plan can still start work. A plain
  // process cannot use the receiver, so it needs no ownership of its own.
  mut owners : Int32
}

///|
/// A receiver was used after the callback and its submitted plans returned.
pub suberror ScopeClosed

///|
/// Accept an ordinary named async function. Returning joins all pending tasks.
pub async fn scope(body : async (Jobs) -> Unit) -> Unit {
  @async.with_task_group(group => {
    let jobs = Jobs::{ group, owners: 1, }
    defer {
      jobs.owners -= 1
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
  guard self.owners > 0 else { raise ScopeClosed }
  self.group.spawn(() => run[command])
}

///|
/// Keep captured output for short text queries only.
pub fn Jobs::capture(
  self : Jobs,
  command : @process.Cmd,
) -> @async.Task[String] raise {
  guard self.owners > 0 else { raise ScopeClosed }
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

///|
/// Wait for the same result as `Await[task]`, including on repeated waits.
pub async fn[A] wait(task : @async.Task[A]) -> A {
  task.wait()
}

///|
/// Check the lifetime of the shared task group before using a derived receiver.
pub fn Script::check_open(self : Script) -> Unit raise {
  guard self.jobs.owners > 0 else { raise ScopeClosed }
}

///|
/// Start a complete plan in the script's task group. All of the plan's
/// branches share the supplied budget and join before its task completes.
pub fn Script::spawn(
  self : Script,
  plan : Plan,
  jobs~ : Int32 = 2,
) -> @async.Task[Unit] raise {
  self.check_open()
  self.jobs.owners += 1
  self.jobs.group.spawn(() => {
    defer {
      self.jobs.owners -= 1
    }
    plan.run(jobs~)
    self.check_finished()
  })
}
