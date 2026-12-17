///|
async test "each submission correlates distinct nodes with every occurrence" {
  let mut calls = 0
  let p = @sh.action("Check", _ => calls += 1, ())
  let other = @sh.action("Check", _ => calls += 1, ())
  let pair = p & p
  let group = pair + other
  let preview = group.inspect()
  let reports = []
  for
    (plan, counts) in [
      (pair, [2]),
      (pair, [2]),
      (p & p.refresh(), [1, 1]),
      (group + group.refresh(), [2, 1, 2, 1]),
    ] {
    let before = calls
    let n = reports.length()
    let nodes = plan.inspect().nodes()
    plan.run(on_report=r => reports.push(r))
    assert_eq(reports.length(), n + 1)
    let report = reports[n]
    assert_true(report.cause() is None)
    let entries = report.entries()
    assert_eq(entries.length(), calls - before)
    assert_eq(entries.map(e => e.0.occurrences().length()), counts)
    for i, (node, result) in entries {
      assert_true(node.id() == nodes[i].id())
      assert_true(result.outcome is Succeeded)
      assert_eq(Show::to_string(result.outcome), "succeeded")
    }
    entries.clear()
    assert_true(report.outcome(preview.node(p)) is Some(Succeeded))
  }
  assert_true(reports[0].id() != reports[1].id())
  assert_true(reports[0].outcome(preview.node(other)) is None)
  assert_true(reports[3].outcome(preview.node(other)) is Some(Succeeded))
}

///|
async test "one failed command blocks both consumers and preserves the exit code" {
  let dir = @fs.tmpdir(prefix="moonsh-report")
  defer @fs.remove(dir, recursive=true)
  let sh = @sh.context().at(dir).env({ "PRIVATE": "private value" })
  let path = "private log"
  let test_step : @sh.Plan = sh["Test"] <+
    "printf x | tee -a \{path} | grep -q y"
  let mut calls = 0
  let archive = @sh.action("Archive", _ => calls += 1, ())
  let plan = (test_step + archive) & (test_step + archive.refresh())
  let reports = []
  let err = @test.expect_error_async(() => {
    plan.run(on_report=r => reports.push(r))
  })
  assert_true(err is @sh.Exited("Test", 1))
  assert_eq(@fs.read_text(dir + "/" + path), "x")
  assert_eq(calls, 0)
  guard reports is [report] && report.cause() is Some(StepFailed(failed)) else {
    fail("Expected one blocking failure")
  }
  assert_eq(failed.occurrences().length(), 2)
  assert_true(report.outcome(failed) is Some(Failed(ExitCode(1))))
  assert_eq(report.entries().map(e => Show::to_string(e.1.outcome)), [
    "failed (exit 1)", "skipped", "skipped",
  ])
  for node in report.view().find("Archive") {
    assert_true(node.requires(failed))
  }
}

///|
async test "parallel failure reports actual admission and waits for cancellation cleanup" {
  let ready = @semaphore.Semaphore(1, initial_value=0)
  let blocked = @semaphore.Semaphore(1, initial_value=0)
  let admitted = []
  let events = []
  // Assign roles by admission order so no particular sibling has to win a slot.
  async fn work(i : Int32) -> Unit {
    admitted.push(i)
    if admitted.length() == 1 {
      ready.acquire()
      raise Failure("private detail")
    }
    defer events.push("cleanup")
    ready.release()
    blocked.acquire()
  }
  let workers = Array::makei(3, i => @sh.action("Worker", work, i))
  let prepare = @sh.action("Prepare", _ => (), ())
  let plan = (prepare + @sh.par(workers)).within(3000)
  let reports = []
  let changes = []
  let err = @test.expect_error_async(() => {
    plan.run(
      jobs=2,
      on_progress=(node, event) => changes.push((node.id(), event)),
      on_report=r => {
        events.push("report")
        reports.push(r)
      },
    )
  })
  assert_true(err is @sh.ActionFailed("Worker", Failure("private detail")))
  assert_eq(events, ["cleanup", "report"])
  guard admitted is [first, second] && reports is [report] else {
    fail("Expected two starts and one report")
  }
  let view = plan.inspect()
  assert_true(report.outcome(view.node(prepare)) is Some(Succeeded))
  for (node, result) in report.entries() {
    let history = changes.filter(e => e.0 == node.id()).map(e => e.1)
    match result.outcome {
      Skipped => assert_true(history.is_empty())
      _ => assert_true(history == [Started, Finished(result.outcome)])
    }
  }
  for i, worker in workers {
    let result = report.outcome(view.node(worker)).unwrap()
    if i == first {
      assert_true(result is Failed(ActionError))
      assert_eq(Show::to_string(result), "failed")
    } else if i == second {
      assert_true(result is Cancelled)
      assert_eq(Show::to_string(result), "cancelled")
    } else {
      assert_true(result is Skipped)
    }
  }
}

///|
async test "a deadline names its scope and distinguishes running and queued work" {
  let blocked = @semaphore.Semaphore(1, initial_value=0)
  let busy = @sh.action("Busy", _ => blocked.acquire(), ())
  let prepare = @sh.action("Prepare", _ => (), ())
  for
    (target, label, queued) in [
      (busy, "Busy", 0),
      (busy & busy.refresh(), "parallel", 1),
    ] {
    let plan = prepare + target.within(80)
    let reports = []
    let err = @test.expect_error_async(() => {
      plan.run(jobs=1, on_report=r => reports.push(r))
    })
    assert_true(err is @sh.TimedOut(name, 80) && name == label)
    guard reports is [report] && report.cause() is Some(DeadlineExceeded(scope)) else {
      fail("Expected one timeout")
    }
    assert_eq(scope.path(), [1])
    assert_true(scope.kind() is Deadline(80))
    let entries = report.entries()
    assert_true(entries[0].1.outcome is Succeeded)
    assert_eq(entries.iter().count_if(e => e.1.outcome is Cancelled), 1)
    assert_eq(entries.iter().count_if(e => e.1.outcome is Skipped), queued)
  }
}

///|
async test "a missing executable reports the OS code without the command or arguments" {
  let cmd = @sh.context().command("/unused-path/no-such-compiler", ["private"])
  let reports = []
  let err = @test.expect_error_async(() => {
    @sh.step("Compile", cmd).run(on_report=r => reports.push(r))
  })
  guard err is @sh.SystemError("Compile", code) else {
    fail("Expected OS error")
  }
  let outcome = reports[0].entries()[0].1.outcome
  assert_true(outcome == Failed(SystemCode(code)))
  assert_eq(Show::to_string(outcome), "failed (OS error \{code})")
}

///|
async test "external cancellation produces an interrupted report" {
  let reports = []
  @async.with_task_group(group => {
    let stop = @sh.action("Stop", _ => group.return_immediately(), ())
    stop.run(on_report=r => reports.push(r))
  })
  assert_true(reports is [report] && report.cause() is Some(Interrupted))
  assert_true(reports[0].entries()[0].1.outcome is Cancelled)
}

///|
async test "invalid plans have no report" {
  let mut starts = 0
  let p = @sh.action("Check", _ => starts += 1, ())
  let reports = []
  for invalid in [p + p, p & p.within(1000)] {
    let err = @test.expect_error_async(() => {
      invalid.run(on_progress=(_, _) => starts += 1, on_report=r => {
        reports.push(r)
      })
    })
    assert_true(err is (@sh.Cycle(_) | @sh.ScopeConflict(_)))
  }
  assert_eq(starts, 0)
  assert_true(reports.is_empty())
}

///|
async test "progress brackets each actual invocation even without a report" {
  let events = []
  let p = @sh.action("Prepare", _ => events.push("invoked"), ())
  let id = p.inspect().node(p).id()
  let observed = []
  (p & p).run(on_progress=(node, progress) => {
    observed.push(node.id())
    events.push(
      match progress {
        Started => "started"
        Finished(result) => Show::to_string(result)
      },
    )
  })
  assert_eq(events, ["started", "invoked", "succeeded"])
  assert_true(observed == [id, id])
}
