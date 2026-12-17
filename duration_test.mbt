///|
async test "one shared node has one frozen duration across inspections" {
  let inner = []
  let task = @sh.task("Load", () => {
    let start = @bench.monotonic_clock_start()
    @async.sleep(5)
    inner.push(@bench.monotonic_clock_end(start))
  })
  let plan = task & task
  let view = plan.inspect()
  let node = view.node(task)
  let omitted = task.refresh()
  let other = omitted.inspect().node(omitted)
  let reports = []
  let outer = @bench.monotonic_clock_start()
  plan.run(on_report=r => reports.push(r))
  let total = @bench.monotonic_clock_end(outer)
  guard reports is [report] &&
    inner is [work] &&
    report.duration_ms(node) is Some(ms) else {
    fail("Expected a single timed invocation")
  }
  // Bound the interval by actual clock samples rather than the requested sleep.
  assert_true(ms >= (work / 1000.0).to_int64())
  assert_true(ms <= (total / 1000.0).to_int64())
  assert_true(report.duration_ms(other) is None)
  assert_eq(node.occurrences().length(), 2)
  @async.sleep(2)
  assert_eq(report.duration_ms(report.view().node(task)), Some(ms))
}

///|
async test "the timer starts on admission and stops before Finished" {
  let runs : Array[@sh.RunInfo] = []
  let starts = []
  let finishes = []
  let reports = []
  let observer : @sh.Reporter = run => {
    runs.push(run)
    @sh.listener(
      on_progress=(node, event) => {
        match event {
          Started => starts.push(run.elapsed_ms(node))
          Finished(_) => finishes.push((node, run.elapsed_ms(node)))
        }
      },
      on_report=r => reports.push(r),
    )
  }
  let task = @sh.task("Worker", () => {
    // Give the other worker a chance to queue without assuming which wins.
    @async.pause()
    if starts.length() == 1 {
      let run = runs[0]
      let timers = run.view().nodes().map(node => run.elapsed_ms(node))
      assert_true(timers is [Some(_), None] || timers is [None, Some(_)])
    }
  })
  (task & task.refresh()).run(jobs=1, reporter=observer)
  assert_true(starts is [Some(_), Some(_)])
  assert_eq(finishes.length(), 2)
  guard reports is [report] else { fail("Expected a single report") }
  for (node, elapsed) in finishes {
    assert_true(elapsed is Some(_))
    assert_eq(report.duration_ms(node), elapsed)
    assert_eq(runs[0].elapsed_ms(node), elapsed)
  }
}

///|
async test "failed and cancelled tasks keep durations while skipped tasks have none" {
  let reports = []
  let stop = @sh.task("Stop", () => raise Failure("stopped"))
  let next = @sh.task("Next", () => fail("unexpected execution"))
  let err = @test.expect_error_async(() => {
    (stop + next).run(on_report=r => reports.push(r))
  })
  assert_true(err is @sh.ActionFailed("Stop", Failure("stopped")))
  @async.with_task_group(group => {
    let cancel = @sh.task("Cancel", () => group.return_immediately())
    (cancel + next).run(on_report=r => reports.push(r))
  })
  assert_eq(reports.length(), 2)
  for i, report in reports {
    guard report.entries()
      is [
        (started, result),
        (skipped, { outcome: Skipped, duration_ms: None, }),
      ] else {
      fail("Expected one invocation and a skipped successor")
    }
    if i == 0 {
      assert_true(result.outcome is Failed(ActionError))
    } else {
      assert_true(result.outcome is Cancelled)
    }
    assert_true(result.duration_ms is Some(ms) && ms >= 0L)
    assert_eq(report.duration_ms(started), result.duration_ms)
    assert_true(report.duration_ms(skipped) is None)
  }
}
