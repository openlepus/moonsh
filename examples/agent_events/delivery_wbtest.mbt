///|
async test "drain the final event before propagating the indexing failure" {
  let records = []
  let err = @test.expect_error_async(() => {
    produce(["agent", "--fail"], line => {
      @async.pause()
      records.push(line)
    })
  })
  assert_true(err is @sh.Exited("Check order", 1))
  assert_true(records.all(line => line.has_suffix("\n")))
  assert_true(records.last().unwrap().contains("run_finished"))
}

///|
async test "a disconnected agent does not mask the task error or stall the writer" {
  for fail_task in [true, false] {
    let args = if fail_task { ["agent", "--fail"] } else { ["agent"] }
    let mut attempts = 0
    let err = @test.expect_error_async(() => {
      produce(args, _ => {
        attempts += 1
        raise Failure("disconnected")
      })
    })
    assert_eq(attempts, 1)
    if fail_task {
      assert_true(err is @sh.Exited("Check order", 1))
    } else {
      assert_true(err is Failure("disconnected"))
    }
  }
  let err = @test.expect_error_async(() => {
    produce(["agent", "--unknown"], _ => ())
  })
  assert_true(
    err is Failure(message) &&
    message.contains("Expected --fail or --events-only"),
  )
}
