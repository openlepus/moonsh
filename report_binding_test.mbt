///|
async test "the Report binding and composed listeners share a repeatable typed failure" {
  let mut calls = 0
  let bad = @sh.task("Validate", () => {
    calls += 1
    raise Failure("private marker")
  })
  let checks = []
  let watcher : @sh.Reporter = _ => {
    @sh.listener(on_report=r => {
      r.check() catch {
        @sh.ActionFailed("Validate", Failure("private marker")) =>
          checks.push(r.id())
        _ => ()
      }
    })
  }
  @sh.script(
    sh => {
      let @sh.Report(report) = sh[bad & bad]
      assert_eq(calls, 1)
      assert_true(checks == [report.id(), report.id()])
      assert_true(report.failed())
      assert_false(report.succeeded())
      assert_true(report.cause() is Some(StepFailed(_)))
      for _ in 0..<2 {
        let err = @test.expect_error(() => report.check())
        assert_true(
          err is @sh.ActionFailed("Validate", Failure("private marker")),
        )
        assert_eq(Show::to_string(err), "Validate failed")
      }
      assert_eq(calls, 1)
    },
    reporter=@sh.reporters([watcher, watcher]),
  )
}

///|
async test "Report preserves command, launch and deadline errors without a listener" {
  @sh.script(sh => {
    let @sh.Step(exit) = sh.stage("Exit") <+ "false"
    let @sh.Step(missing) = sh.stage("Missing") <+ "/no/such/executable"
    let blocked = @sh.task("Block", () => @async.Cond().wait())
    let @sh.Report(command) = sh[exit + missing]
    assert_true(
      @test.expect_error(() => command.check()) is @sh.Exited("Exit", 1),
    )
    assert_true(
      command.entries().map(e => e.1.outcome) is [Failed(ExitCode(1)), Skipped],
    )
    let @sh.Report(system) = sh[missing]
    assert_true(
      @test.expect_error(() => system.check()) is @sh.SystemError("Missing", _),
    )
    let @sh.Report(timeout) = sh[blocked.within(20)]
    assert_true(
      timeout.failed() && timeout.cause() is Some(DeadlineExceeded(_)),
    )
    assert_true(
      @test.expect_error(() => timeout.check()) is @sh.TimedOut("Block", 20),
    )
    assert_true(timeout.entries() is [(_, { outcome: Cancelled, .. })])
    let @sh.Step(ok) = sh <+ "true"
    let @sh.Report(first) = sh[ok]
    let @sh.Report(second) = sh[ok]
    assert_true(first.succeeded() && !first.failed())
    assert_true(first.id() != second.id())
    first.check()
  })
}

///|
async test "Report rejects a cyclic plan and an existing handle without a new run" {
  let reports = []
  let observe : @sh.Reporter = _ => @sh.listener(on_report=r => reports.push(r))
  @sh.script(
    sh => {
      let @sh.Step(p) = sh <+ "true"
      let err = @test.expect_error_async(() => {
        let @sh.Report(_) = sh[p + p]
      })
      assert_true(err is @sh.Cycle(_))
      let @sh.Spawn(handle) = sh <+ "true"
      ignore(
        @test.expect_error_async(() => {
          let @sh.Report(_) = sh[handle]
        }),
      )
      handle.wait()
    },
    reporter=observe,
  )
  assert_true(reports.is_empty())
}

///|
async test "Report propagates external cancellation and a saved report distinguishes interruption" {
  let reports = []
  let mut returned = false
  let started = @semaphore.Semaphore(1, initial_value=0)
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      started.acquire()
      group.return_immediately()
    })
    @sh.script(
      sh => {
        let cancel = @sh.task("Wait", () => {
          started.release()
          @async.Cond().wait()
        })
        let @sh.Report(_) = sh[cancel]
        returned = true
      },
      reporter=_ => @sh.listener(on_report=r => reports.push(r)),
    )
  })
  assert_false(returned)
  guard reports is [report] else { fail("Missing interrupted report") }
  assert_true(report.cause() is Some(Interrupted))
  assert_false(report.succeeded() || report.failed())
  report.check()
}

///|
async test "a final action handling cancellation cannot return an interrupted Report binding" {
  let reports = []
  let mut returned = false
  let mut cleanup = false
  @sh.script(
    sh => {
      @async.with_task_group(group => {
        let wait = @sh.task("Wait", () => {
          ignore(@async.handle_cancellation(() => group.return_immediately()))
          cleanup = true
        })
        let @sh.Report(_) = sh[wait]
        returned = true
      })
    },
    reporter=_ => @sh.listener(on_report=r => reports.push(r)),
  )
  assert_true(cleanup)
  assert_false(returned)
  guard reports is [report] else { fail("Missing interrupted report") }
  assert_true(report.cause() is Some(Interrupted))
  assert_true(report.entries() is [(_, { outcome: Cancelled, .. })])
}
