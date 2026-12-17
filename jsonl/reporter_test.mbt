///|
fn parse_records(lines : Array[String]) -> Array[Map[String, Json]] raise {
  lines.map(line => {
    assert_false(line.contains("\n") || line.contains("\r"))
    guard @json.parse(line, reject_duplicate_keys=true) is Object(fields) else {
      fail("Expected one JSON object")
    }
    assert_true(fields["v"] is Number(1, ..))
    assert_true(fields["event"] is String(_))
    assert_true(fields["run_id"] is String(_))
    fields
  })
}

///|
fn check_terminals(
  run : Array[Map[String, Json]],
  report : @sh.RunReport,
) -> Unit raise {
  assert_true(run.all(e => e["run_id"] == Json(Show::to_string(report.id()))))
  let results = run.filter(e => e["event"] is ("finished" | "skipped"))
  assert_eq(results.length(), report.entries().length())
  for (node, result) in report.entries() {
    let id = Json(Show::to_string(node.id()))
    guard results.filter(e => e["node_id"] == id) is [entry] else {
      fail("Expected one terminal record per node")
    }
    let expected : Json = match result.outcome {
      Succeeded => "succeeded"
      Failed(_) => "failed"
      Cancelled => "cancelled"
      Skipped => "skipped"
    }
    assert_true(entry["outcome"] == expected)
    let duration = match result.duration_ms {
      Some(ms) => Json::number(ms.to_double())
      None => Json::null()
    }
    assert_true(entry["duration_ms"] == duration)
  }
}

///|
async test "preserve identity, ordering and numeric durations across simultaneous runs" {
  let lines = []
  let reports = []
  let errors = []
  let events = @jsonl.reporter(s => lines.push(s), on_error=e => errors.push(e))
  let label = "terms\n\"\u001b[2J\\"
  let once = @sh.task(label, () => @async.pause())
  let plan = (once & once) + once.refresh()
  let collect : @sh.Reporter = _ => @sh.listener(on_report=r => reports.push(r))
  @sh.script(
    sh => {
      let @sh.Spawn(a) = sh[plan]
      let @sh.Spawn(b) = sh[plan]
      a.wait()
      b.wait()
    },
    jobs=3,
    reporter=@sh.reporters([events, collect]),
  )
  assert_true(errors.is_empty())
  assert_eq(reports.length(), 2)
  let records = parse_records(lines)
  assert_eq(records.length(), 12)
  assert_true(reports[0].id() != reports[1].id())
  for report in reports {
    let id = Json(Show::to_string(report.id()))
    let run = records.filter(e => e["run_id"] == id)
    check_terminals(run, report)
    assert_eq(run.length(), 6)
    assert_true(run[0] is { "event": "run_started", "jobs": 3, "total": 2, .. })
    assert_true(
      run[5]
      is { "event": "run_finished", "outcome": "succeeded", "cause": Null, .. },
    )
    for i, (node, _) in report.entries() {
      let opened = run[1 + 2 * i]
      let closed = run[2 + 2 * i]
      assert_true(opened is { "event": "started", .. })
      assert_true(closed is { "event": "finished", "outcome": "succeeded", .. })
      assert_true(opened["node_id"] == Json(Show::to_string(node.id())))
      assert_true(closed["node_id"] == opened["node_id"])
      assert_true(opened["label"] == Json(label))
      assert_true(closed["duration_ms"] is Number(_, ..))
    }
  }
}

///|
async test "invalid submissions stay silent and failure exposes only public fields" {
  let lines = []
  let events = @jsonl.reporter(s => lines.push(s), on_error=_ => ())
  let bad = @sh.task("Read", () => raise Failure("private diagnostic"))
  let index = @sh.task("Index", () => ())
  let publish = @sh.task("Publish", () => ())
  ignore(@test.expect_error_async(() => bad.run(jobs=0, reporter=events)))
  ignore(@test.expect_error_async(() => (bad + bad).run(reporter=events)))
  assert_true(lines.is_empty())
  @sh.script(
    sh => {
      let @sh.Report(report) = sh[bad + (index & publish)]
      check_terminals(parse_records(lines), report)
      let err = @test.expect_error(() => report.check())
      assert_true(
        err is @sh.ActionFailed("Read", Failure("private diagnostic")),
      )
    },
    reporter=events,
  )
  assert_false(lines.join("\n").contains("private diagnostic"))
  let run = parse_records(lines)
  assert_eq(run.length(), 6)
  assert_true(
    run[2]
    is {
      "event": "finished",
      "outcome": "failed",
      "reason": "action_error",
      ..
    },
  )
  assert_true(
    run[3] is { "event": "skipped", "label": "Index", "duration_ms": Null, .. },
  )
  assert_true(
    run[4]
    is { "event": "skipped", "label": "Publish", "duration_ms": Null, .. },
  )
  assert_true(
    run[5]
    is {
      "event": "run_finished",
      "outcome": "failed",
      "cause": "step_failed",
      ..
    },
  )
  assert_true(run[5]["node_id"] == run[2]["node_id"])
}

///|
async test "deadline and cancellation have distinct stop causes after cleanup" {
  let lines = []
  let events = @jsonl.reporter(s => lines.push(s), on_error=_ => ())
  let block = @sh.task("Block", () => @async.Cond().wait())
  let reports = []
  let on_report = r => reports.push(r)
  let err = @test.expect_error_async(() => {
    block.within(30).run(reporter=events, on_report~)
  })
  assert_true(err is @sh.TimedOut(_, 30))
  let timeout = parse_records(lines)
  check_terminals(timeout, reports[0])
  assert_true(
    timeout.last()
    is Some({ "cause": "deadline_exceeded", "timeout_ms": 30, "path": [], .. }),
  )
  lines.clear()
  @async.with_task_group(group => {
    let cancel = @sh.task("Cancel", () => group.return_immediately())
    (cancel + block).run(reporter=events, on_report~)
  })
  let run = parse_records(lines)
  check_terminals(run, reports[1])
  assert_eq(run.length(), 5)
  assert_true(run[2] is { "outcome": "cancelled", .. })
  assert_true(run[3] is { "event": "skipped", .. })
  assert_true(run[4] is { "event": "run_finished", "cause": "interrupted", .. })
}
