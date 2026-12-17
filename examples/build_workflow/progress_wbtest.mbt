///|
async test "a failed action without a child log still raises its original error" {
  let project = @fs.tmpdir(prefix="moonsh-logs")
  defer @fs.remove(project, recursive=true)
  @fs.write_text(project + "/README.md", "No guide link")
  let empty = project + "/empty.log"
  @fs.write_text(empty, "")
  replay_log(Some(empty))
  // A docs-only commit selects one action. No command can create a log
  // or race the failure of the guide check.
  @process.run("git", ["init", "-q", "-b", "test"], cwd=project) |> ignore
  @process.run("git", ["add", "README.md"], cwd=project) |> ignore
  @process.run(
    "git",
    [
      "-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false",
      "commit", "-qm", "Broken guide",
    ],
    cwd=project,
  )
  |> ignore
  @sh.script(sh => {
    let error = @test.expect_error_async(() => {
      workflow(sh, project, "changed", Execute(Plain))
    })
    assert_true(error is @sh.ActionFailed("Check guide link", _))
  })
}

///|
async test "the report names an expired deadline or external interruption" {
  let reports = []
  let task = @sh.action("Wait", _ => @async.Cond().wait(), ())
  let timeout = @test.expect_error_async(() => {
    task.within(25).run(on_report=r => reports.push(r))
  })
  assert_true(timeout is @sh.TimedOut(_, 25))
  assert_true(@console.report_text(reports[0]).contains("Deadline exceeded"))
  @async.with_task_group(group => {
    let stop = @sh.action("Stop", _ => group.return_immediately(), ())
    stop.run(on_report=r => reports.push(r))
  })
  assert_true(@console.report_text(reports[1]).contains("Interrupted"))
}
