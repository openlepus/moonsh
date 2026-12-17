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
  for p in [step, copy, distinct] {
    let node = report.view().node(p)
    guard report.lookup(p) is Some(result) else { fail("Missing result") }
    assert_true(result.outcome is Succeeded)
    assert_true(result.duration_ms is Some(_))
    assert_true(report.outcome(node) == Some(result.outcome))
    assert_eq(report.duration_ms(node), result.duration_ms)
    assert_true(report[p] == Some(result))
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
      assert_true(
        @test.expect_error(() => report.check())
        is @sh.ActionFailed("Validate", _),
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
    assert_true(
      report[blocked] is Some({ outcome: Cancelled, duration_ms: Some(_), }),
    )
  })
}
