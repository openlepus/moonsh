///|
async fn workflow(sh : @sh.Shell, logs~ : Bool, duplicate~ : Bool) -> Unit {
  let terms = if duplicate { "apple\napple\n" } else { "apple\npear\n" }
  fn step(label : String, cmd : @process.Cmd) -> @sh.Plan {
    // Reserve stdout for the agent even when command logs are disabled.
    @sh.step(label, if logs { cmd } else { cmd.with_context(stdout=Stderr) })
  }
  let count = step("Count terms", sh <+ "printf %s \{terms} | wc -l")
  let check = step("Check order", sh <+ "printf %s \{terms} | sort -cu")
  let digest = step("Index digest", sh <+ "printf %s \{terms} | sha256sum")
  let @sh.Report(report) = sh[count + check + digest]
  if report.cause() is Some(StepFailed(node)) {
    eprintln(
      "Failed task \{node.label()} (run \{report.id()}, node \{node.id()})",
    )
  }
  report.check()
}

///|
async fn produce(args : Array[String], write : async (String) -> Unit) -> Unit {
  let (logs, duplicate) = match args {
    [_] => (true, false)
    [_, "--fail"] => (true, true)
    [_, "--events-only"] => (false, false)
    _ => fail("Expected --fail or --events-only")
  }
  // A single writer sends complete records even when stdout is a pipe.
  // This demo produces at most ten records. Bound the queue explicitly.
  let queue : @async.Queue[String?] = @async.Queue(kind=Blocking(16))
  let mut delivery_error = None
  let mut task_error = None
  let reporter = @jsonl.reporter(
    line => {
      guard queue.try_put(Some(line)) else { fail("Event queue full") }
    },
    logs~,
    on_error=e => delivery_error = Some(e),
  )
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      while queue.get() is Some(line) {
        if delivery_error is None {
          write(line + "\n") catch {
            e => delivery_error = Some(e)
          }
        }
      }
    })
    @sh.script(
      sh => workflow(sh, logs~, duplicate~),
      ctx=@sh.context().env({ "LC_ALL": "C" }),
      reporter~,
    ) catch {
      e => task_error = Some(e)
    }
    queue.put(None)
  })
  if delivery_error is Some(_) {
    eprintln("Event delivery failed")
  }
  if task_error is Some(e) {
    raise e
  }
  if delivery_error is Some(e) {
    raise e
  }
}

///|
async fn main {
  produce(@env.args(), line => @stdio.stdout.text.write(line))
}
