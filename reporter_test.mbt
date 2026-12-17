///|
async test "script listeners are scoped to submissions, even with shared nodes and handles" {
  let finished = []
  let mut subscriptions = 0
  let mut active = 0
  let mut peak = 0
  let reporter : @sh.Reporter = run => {
    subscriptions += 1
    active += 1
    peak = peak.max(active)
    let events = []
    @sh.listener(on_progress=(_, event) => events.push(event), on_report=report => {
      active -= 1
      finished.push((run, report, events))
    })
  }
  @sh.script(
    sh => {
      let task = @sh.task("Read", () => @async.pause())
      let plan = task & task
      ignore(plan.render(Tree))
      let @sh.Line(text) = sh <+ "printf value"
      assert_eq(text, "value")
      let @sh.Run = sh <+ "true"
      let @sh.Step(pending) = sh[plan]
      assert_eq(subscriptions, 0)
      let @sh.Spawn(a) = sh[pending]
      let @sh.Spawn(b) = sh.at(".")[plan]
      let @sh.Await(_) = sh[a]
      let @sh.Await(_) = sh[b]
      let @sh.Run = sh[a]
      let @sh.Spawn(waiter) = sh[b]
      let @sh.Await(_) = sh[waiter]
      let @sh.Run = sh[plan]
    },
    jobs=3,
    reporter~,
  )
  assert_eq(peak, 2)
  assert_eq(subscriptions, 3)
  assert_eq(finished.length(), 3)
  for (run, report, events) in finished {
    assert_true(run.id() == report.id())
    assert_eq(run.jobs(), 3)
    assert_eq(run.view().nodes().length(), 1)
    assert_true(report.outcome(run.view().nodes()[0]) is Some(Succeeded))
    assert_true(events is [Started, Finished(Succeeded)])
  }
  assert_true(finished[0].1.id() != finished[1].1.id())
}

///|
async test "invalid submissions never open a reporter" {
  let mut opens = 0
  let reporter : @sh.Reporter = _ => {
    opens += 1
    @sh.listener()
  }
  let step = @sh.task("Never", () => fail("unexpected execution"))
  ignore(@test.expect_error_async(() => (step + step).run(reporter~)))
  ignore(@test.expect_error_async(() => step.run(jobs=0, reporter~)))
  assert_eq(opens, 0)
}

///|
async test "reporter and existing callbacks see the same failure before propagation" {
  let bad = @sh.task("Bad", () => raise Failure("sensitive"))
  let after = @sh.task("After", () => fail("must skip"))
  let events = []
  let results = []
  let reporter : @sh.Reporter = _ => {
    @sh.listener(on_progress=(_, event) => events.push(("listener", event)), on_report=report => {
      results.push(report)
    })
  }
  let err = @test.expect_error_async(() => {
    (bad + after).run(
      reporter~,
      on_progress=(_, event) => events.push(("callback", event)),
      on_report=r => results.push(r),
    )
  })
  assert_true(err is @sh.ActionFailed("Bad", Failure("sensitive")))
  assert_eq(err.to_string(), "Bad failed")
  assert_true(
    events
    is [
      ("listener", Started),
      ("callback", Started),
      ("listener", Finished(Failed(ActionError))),
      ("callback", Finished(Failed(ActionError))),
    ],
  )
  guard results is [first, second] else { fail("Expected both observers") }
  assert_true(first.id() == second.id())
  assert_true(
    first.entries().map(e => e.1.outcome) is [Failed(ActionError), Skipped],
  )
}

///|
async test "scope cancellation stops the refresh loop and skips dependent tasks" {
  let started = @semaphore.Semaphore(1, initial_value=0)
  let mut cleaned = false
  let mut stopped = false
  let mut admitted = false
  let reports = []
  let reporter : @sh.Reporter = _ => {
    @sh.listener(
      background=() => {
        defer {
          stopped = true
        }
        started.release()
        @async.Cond().wait()
      },
      on_report=r => reports.push((cleaned, stopped, r)),
    )
  }
  @async.with_task_group(group => {
    let stop = @sh.task("Stop", () => {
      defer {
        cleaned = true
      }
      started.acquire()
      group.return_immediately()
    })
    let next = @sh.task("Never", () => admitted = true)
    (stop + next).run(reporter~)
  })
  assert_false(admitted)
  guard reports is [(true, true, report)] else {
    fail("Expected cleanup first")
  }
  assert_true(report.cause() is Some(Interrupted))
  assert_true(report.entries().map(e => e.1.outcome) is [Cancelled, Skipped])
}

///|
async test "a timed out plan delivers one final report and propagates its timeout" {
  let reports = []
  let reporter : @sh.Reporter = _ => {
    @sh.listener(on_report=r => reports.push(r), background=() => {
      @async.Cond().wait()
    })
  }
  let task = @sh.task("Wait", () => @async.Cond().wait())
  let err = @test.expect_error_async(() => task.within(25).run(reporter~))
  assert_true(err is @sh.TimedOut(_, 25))
  guard reports is [report] else { fail("Expected one final report") }
  assert_true(report.cause() is Some(DeadlineExceeded(_)))
  assert_true(report.entries() is [(_, { outcome: Cancelled, .. })])
}

///|
async test "refresh never turns a completed write into a cancelled sibling" {
  let done = @semaphore.Semaphore(1, initial_value=0)
  let write = @sh.task("Write", () => done.release())
  let check = @sh.task("Check", () => {
    done.acquire()
    raise Failure("bad input")
  })
  let reports = []
  let refresh : @sh.Reporter = _ => {
    @sh.listener(background=() => @async.Cond().wait())
  }
  let err = @test.expect_error_async(() => {
    (write & check).run(reporter=refresh, on_report=r => reports.push(r))
  })
  assert_true(err is @sh.ActionFailed("Check", _))
  guard reports is [report] else { fail("Expected one final report") }
  assert_true(
    report.entries().map(e => e.1.outcome) is [Succeeded, Failed(ActionError)],
  )
}
