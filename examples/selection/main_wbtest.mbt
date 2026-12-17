///|
async test "an unguarded index is rejected before any step starts" {
  let mut started = 0
  let mut opened = 0
  let check = @sh.task("Check input", () => started += 1)
  let index = @sh.task("Print index", () => started += 1)
  async fn rejected(plan : @sh.Plan) -> Error {
    @test.expect_error_async(() => {
      @sh.script(sh => run_checked(sh, plan, check, index), reporter=_ => {
        opened += 1
        @sh.listener()
      })
    })
  }
  let err = rejected(check & index)
  assert_true(
    err is Failure(msg) && msg.contains("The index requires an input check"),
  )
  assert_true(rejected(index) is @sh.MissingNode("Check input"))
  assert_eq((opened, started), (0, 0))
}

///|
async test "a failed input check skips both outputs and propagates after reporting" {
  let reports = []
  let err = @test.expect_error_async(() => {
    @sh.script(sh => workflow(sh, ["glossary", "--fail"]), reporter=_ => {
      @sh.listener(on_report=r => reports.push(r))
    })
  })
  assert_true(err is @sh.Exited("Check input", 1))
  guard reports is [report] else { fail("Expected one submission") }
  assert_true(
    report.entries().map(e => e.1.outcome)
    is [Failed(ExitCode(1)), Skipped, Skipped],
  )
}

///|
async test "an unknown mode fails before opening a run" {
  let mut runs = 0
  let err = @test.expect_error_async(() => {
    @sh.script(sh => workflow(sh, ["glossary", "--unknown"]), reporter=_ => {
      runs += 1
      @sh.listener()
    })
  })
  assert_true(
    err is Failure(msg) && msg.contains("Expected --summary or --fail"),
  )
  assert_eq(runs, 0)
}
