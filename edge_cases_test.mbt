///|
test "exit code lists are nonempty and bounded by unsigned byte values" {
  let sh = @sh.context()
  sh.accept([0, 255]) |> ignore
  for codes in [[], [-1], [0, 256]] {
    let invalid = try {
      sh.accept(codes) |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(invalid)
  }
}

///|
async test "nonpositive limits fail before a command starts" {
  let dir = @fs.tmpdir(prefix="moonsh-limits")
  defer @fs.remove(dir, recursive=true)
  let sh = @sh.context().at(dir)
  let cmd : @process.Cmd = sh <+ "touch unexpected"
  let plan = @sh.step("Write", cmd)
  for limit in [0, -1] {
    let invalid_deadline = try {
      plan.within(limit) |> ignore
      false
    } catch {
      Failure(_) => true
      e => raise e
    }
    assert_true(invalid_deadline)
    let invalid_plan_jobs = try {
      plan.run(jobs=limit)
      false
    } catch {
      Failure(_) => true
      e => raise e
    }
    assert_true(invalid_plan_jobs)
    let invalid_parallel_jobs = try {
      @sh.parallel([cmd], jobs=limit)
      false
    } catch {
      Failure(_) => true
      e => raise e
    }
    assert_true(invalid_parallel_jobs)
  }
  assert_false(@fs.exists(dir + "/unexpected"))
}

///|
async test "labelled steps and inferred plans stay inert until run" {
  let dir = @fs.tmpdir(prefix="moonsh-deferred")
  defer @fs.remove(dir, recursive=true)
  let name = "two words | *"
  let plans = []
  @sh.script(ctx=@sh.context().at(dir)) <| sh => {
    let @sh.Step(create) = sh["Write"] <+ "touch \{name}"
    let check : @sh.Plan = sh <+ "test -f \{name}"
    plans.push(create)
    plans.push(check)
  }
  let plan = @sh.seq(plans)
  assert_true(plan.preview().contains("Write"))
  assert_false(plan.preview().contains(name))
  assert_false(@fs.exists(dir + "/" + name))
  plan.run()
  assert_true(@fs.exists(dir + "/" + name))
}

///|
async fn report_failure(detail : String) -> Unit {
  @async.pause()
  fail(detail)
}

///|
async fn stage_message(plan : @sh.Plan) -> String {
  try {
    plan.run()
    fail("Expected a stage error")
  } catch {
    @sh.Exited(_, _)
    | @sh.SystemError(_, _)
    | @sh.ActionFailed(_, _)
    | @sh.TimedOut(_, _) as e => e.to_string()
    e => raise e
  }
}

///|
async test "stage diagnostics name the operation without exposing private input" {
  let dir = @fs.tmpdir(prefix="moonsh-messages")
  defer @fs.remove(dir, recursive=true)
  let sh = @sh.context().at(dir)
  let detail = "private detail"
  let rejected : @sh.Plan = sh["Validate"] <+ "test -f \{detail}"
  assert_eq(stage_message(rejected), "Validate exited with status 1")
  let path = dir + "/" + detail
  let missing = @sh.step("Compiler", sh.command(path, []))
  let message = stage_message(missing)
  assert_true(message.has_prefix("Compiler failed with OS error "))
  assert_false(message.contains(detail))
  let task = @sh.action("Export", report_failure, detail)
  assert_eq(stage_message(task), "Export failed")
}

///|
async test "outer deadline reports the group kind through nested deadlines" {
  let slow = @sh.action("wait", ms => @async.sleep(ms), 30000)
  let ordered = @sh.seq([slow]).within(20000).within(25)
  let concurrent = @sh.par([slow]).within(20000).within(25)
  assert_eq(stage_message(ordered), "sequence timed out after 25 ms")
  assert_eq(stage_message(concurrent), "parallel timed out after 25 ms")
}
