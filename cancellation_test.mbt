///|
async test "a stage that handles cancellation cannot start its successor" {
  let mut started = false
  let reports = []
  @async.with_task_group(group => {
    let stop = @sh.action(
      "Stop",
      // Returning normally from this action leaves the plan task cancelled.
      _ => ignore(@async.handle_cancellation(() => group.return_immediately())),
      (),
    )
    let next = @sh.action("Publish", _ => started = true, ())
    let result = @async.handle_cancellation(() => {
      (stop + next).run(on_report=r => reports.push(r))
    })
    assert_true(result is None)
  })
  assert_false(started)
  assert_true(reports is [report] && report.cause() is Some(Interrupted))
  assert_true(reports[0].entries() is [(_, Cancelled), (_, Skipped)])
}

///|
priv suberror CleanupFailed

///|
async test "an error raised while handling cancellation keeps its original type" {
  let reports = []
  let failed = try {
    @async.with_task_group(group => {
      let stop = @sh.action(
        "Stop",
        _ => {
          if @async.handle_cancellation(() => group.return_immediately())
            is None {
            raise CleanupFailed
          }
        },
        (),
      )
      stop.run(on_report=r => reports.push(r))
    })
    false
  } catch {
    CleanupFailed => true
    e => raise e
  }
  assert_true(failed)
  assert_true(reports is [report] && report.cause() is Some(Interrupted))
  assert_true(reports[0].entries() is [(_, Cancelled)])
}
