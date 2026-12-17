///|
async fn check_task_entries(
  report : @sh.RunReport,
  selected : Array[@sh.Plan],
) -> Unit {
  let rows = report.entries()
  assert_eq(rows.length(), selected.length())
  for i, task in selected {
    let (node, result) = rows[i]
    assert_true(node.id() == report.view().node(task).id())
    assert_true(report[task] == Some(result))
    assert_true(report.lookup(task) == Some(result))
    assert_true(report.outcome(node) == Some(result.outcome))
    assert_eq(report.duration_ms(node), result.duration_ms)
  }
}

///|
async test "a saved report resolves shared, copied and omitted task identities" {
  let mut calls = 0
  let step = @sh.task("Same", () => calls += 1)
  let copy = step.refresh()
  let distinct = @sh.task("Same", () => @async.sleep(1))
  let omitted = @sh.task("Same", () => fail("not selected"))
  let plan = (step & step) + (copy & distinct)
  let results = []
  plan.run(on_report=r => results.push(r))
  guard results is [report] else { fail("Missing report") }
  assert_true(report[omitted] is None)
  check_task_entries(report, [step, copy, distinct])
  for (_, result) in report.entries() {
    assert_true(result.outcome is Succeeded)
    assert_true(result.duration_ms is Some(_))
  }
  for group in [plan, step & copy, step.within(10)] {
    let err = @test.expect_error_async(() => ignore(report[group]))
    assert_true(err is @sh.CompositePlan)
  }
  assert_eq(calls, 2)
}

///|
async test "lookup distinguishes omitted and skipped nodes after rethrowing a failure" {
  let validate = @sh.task("Validate", () => fail("invalid"))
  let optional = @sh.task("Index", () => ())
  let publish = @sh.task("Publish", () => ())
  @sh.script(sh => {
    for indexed in [false, true] {
      let plan = if indexed {
        validate + optional + publish
      } else {
        validate + publish
      }
      let @sh.Report(report) = sh[plan]
      let before = report.entries().map(e => e.1)
      assert_true(
        @test.expect_error(() => report.check())
        is @sh.ActionFailed("Validate", _),
      )
      assert_true(report.entries().map(e => e.1) == before)
      check_task_entries(
        report,
        if indexed {
          [validate, optional, publish]
        } else {
          [validate, publish]
        },
      )
      assert_true(
        report[validate]
        is Some({ outcome: Failed(ActionError), duration_ms: Some(_), }),
      )
      assert_true(
        report[publish] is Some({ outcome: Skipped, duration_ms: None, }),
      )
      assert_eq(report[optional] is Some(_), indexed)
      assert_true(report.failed())
    }
  })
}

///|
async test "a deadline report keeps the duration of the cancelled task" {
  let blocked = @sh.task("Blocked", () => @async.Cond().wait())
  @sh.script(sh => {
    let @sh.Report(report) = sh[blocked.within(25)]
    check_task_entries(report, [blocked])
    assert_true(
      report[blocked] is Some({ outcome: Cancelled, duration_ms: Some(_), }),
    )
  })
}

///|
async test "enumerating a completed report never resolves the plan again" {
  let mut resolutions = 0
  let work = @sh.task("Load", () => ())
  let dynamic : @sh.Plan = @sh.Input(() => {
    resolutions += 1
    work()
  })
  let seen = []
  let observer : @sh.Reporter = _ => {
    @sh.listener(on_report=r => seen.push(r.entries().map(e => e.1)))
  }
  @sh.script(
    sh => {
      let @sh.Report(report) = sh[dynamic]
      let rows = report.entries().map(e => e.1)
      assert_true(seen == [rows])
      assert_true(report.entries().map(e => e.1) == rows)
      check_task_entries(report, [work])
    },
    reporter=observer,
  )
  assert_eq(resolutions, 1)
}
