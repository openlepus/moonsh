///|
test "elapsed time retains milliseconds and carries into minutes" {
  assert_eq(duration(0), "00:00.000")
  assert_eq(duration(5), "00:00.005")
  assert_eq(duration(59999), "00:59.999")
  assert_eq(duration(60000), "01:00.000")
  assert_eq(duration(125040), "02:05.040")
}

///|
async test "parallel timers start independently and freeze on completion" {
  let step = @sh.action("Check", _ => (), ())
  let view = (step & step.refresh()).inspect()
  let nodes = view.nodes()
  let times = Map([])
  fn draw(now : Int32) -> Array[String] {
    tree(view.root(), "quick", Active(times, now, None))
  }
  update(times, nodes[0], Started, 500)
  assert_true(draw(550)[2].contains("00:00.050"))
  assert_true(draw(550)[3].contains("waiting"))
  update(times, nodes[1], Started, 700)
  update(times, nodes[0], Finished(Succeeded), 775)
  assert_true(draw(800)[2].contains("00:00.275"))
  assert_eq(draw(800)[2], draw(5000)[2])
  assert_true(draw(800)[3].contains("00:00.100"))
  assert_true(draw(5000)[3].contains("00:04.300"))
  update(times, nodes[1], Finished(Cancelled), 5100)
  assert_true(draw(5200)[3].contains("cancelled"))
  assert_eq(draw(5200), draw(6000))
}

///|
async test "the final tree distinguishes failure and skipped work without inventing a duration" {
  let tests = @sh.action("Test", _ => fail("broken"), ())
  let plan = tests + @sh.action("Archive", _ => (), ())
  let view = plan.inspect()
  let times = Map([])
  let reports = []
  let error = @test.expect_error_async(() => {
    plan.run(
      on_progress=(node, event) => {
        update(times, node, event, if event is Started { 5 } else { 8 })
      },
      on_report=r => reports.push(r),
    )
  })
  assert_true(error is @sh.ActionFailed("Test", _))
  let rows = tree(view.root(), "package", Active(times, 900, Some(reports[0])))
  assert_true(rows[2].contains("failed") && rows[2].contains("00:00.003"))
  assert_true(rows[3].contains("skipped") && !rows[3].contains("00:"))
  assert_true(rows[4].contains("Stopped by Test"))
}

///|
test "use a static log when terminal geometry is unavailable or too small" {
  assert_true(fits_tree("12 72\n"))
  for size in ["0 0", "10 90", "40 60", "unknown", "24 bad"] {
    assert_false(fits_tree(size))
  }
}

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
async test "a missing terminal probe falls back to plain output" {
  @sh.script(sh => {
    assert_false(
      interactive(sh.at("/nonexistent/moonsh-terminal"), term=Some("xterm")),
    )
    assert_false(interactive(sh, term=Some("dumb")))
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
  assert_true(report_text(reports[0]).contains("Deadline exceeded"))
  @async.with_task_group(group => {
    let stop = @sh.action("Stop", _ => group.return_immediately(), ())
    stop.run(on_report=r => reports.push(r))
  })
  assert_true(report_text(reports[1]).contains("Interrupted"))
}
