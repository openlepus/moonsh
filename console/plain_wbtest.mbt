///|
fn plain_to(write : (String) -> Unit) -> @sh.Reporter {
  let display = Display::new(write)
  run => display.plain(run)
}

///|
test "console durations preserve milliseconds and unbounded minutes" {
  assert_eq(duration(0L), "00:00.000")
  assert_eq(duration(61009L), "01:01.009")
  assert_eq(duration(6000000999L), "100000:00.999")
}

///|
test "labels cannot move the cursor or forge additional lines" {
  assert_eq(safe_label("执行 🎯"), "执行 🎯")
  assert_eq(safe_label("a\r\nb\tc\u0000d\u007fe"), "a  b c d e")
  assert_eq(safe_label("\u001b[2J\u009b1m\u0085"), " [2J 1m ")
  assert_eq(safe_label("a\u2028b\u2029c\u202ed\u2069"), "a b c d ")
}

///|
async test "plain counts shared tasks once and prints the same durations in the report" {
  let output = []
  let reports = []
  let load = @sh.task("Load", () => ())
  let save = @sh.task("Save", () => ())
  let plan = (load & load) + save
  plan.run(reporter=plain_to(text => output.push(text)), on_report=report => {
    reports.push(report)
  })
  guard reports is [report] && report.entries() is [(a, _), (b, _)] else {
    fail("Expected one report with two distinct tasks")
  }
  let first = duration(report.duration_ms(a).unwrap())
  let second = duration(report.duration_ms(b).unwrap())
  let summary = "Run report\n  Load: succeeded  \{first}\n  Save: succeeded  \{second}"
  assert_eq(report_text(report), summary)
  assert_eq(output, [
    "[0/2] Load · running",
    "[1/2] Load · succeeded  \{first}",
    "[1/2] Save · running",
    "[2/2] Save · succeeded  \{second}",
    summary,
  ])
}

///|
async test "concurrent submissions have independent progress counters" {
  let output = []
  let reporter = plain_to(text => output.push(text))
  let plan = @sh.task("Read", () => @async.pause())
  @async.with_task_group(group => {
    group.spawn_bg(() => plan.run(reporter~))
    group.spawn_bg(() => plan.run(reporter~))
  })
  assert_eq(output.length(), 6)
  for
    prefix in [
      "[0/1] Read · running", "[1/1] Read · succeeded", "Run report\n  Read:",
    ] {
    assert_eq(output.iter().count_if(s => s.has_prefix(prefix)), 2)
  }
}

///|
async test "failed tasks disclose only public labels and skipped tasks have no timing" {
  let output = []
  let reporter = plain_to(text => output.push(text))
  let task = @sh.task("Check\n\u001bfile", () => raise Failure("private"))
  let next = @sh.task("Copy", () => fail("unexpected task"))
  let err = @test.expect_error_async(() => (task + next).run(reporter~))
  assert_true(err is @sh.ActionFailed(_, Failure("private")))
  guard output is [start, finish, summary] else {
    fail("Expected one invocation and a final report")
  }
  assert_eq(start, "[0/2] Check  file · running")
  assert_true(finish.has_prefix("[1/2] Check  file · failed  "))
  assert_true(summary.has_prefix("Run report\n  Check  file: failed  "))
  assert_true(summary.has_suffix("\n  Copy: skipped\nStopped by Check  file"))
  assert_false(output.join("\n").contains("private"))
}

///|
async test "plain reports the cause of timeouts and external cancellation" {
  let output = []
  let reporter = plain_to(text => output.push(text))
  let wait = @sh.task("Wait", () => @async.Cond().wait())
  let err = @test.expect_error_async(() => wait.within(25).run(reporter~))
  assert_true(err is @sh.TimedOut(_, 25))
  assert_true(output.last().unwrap().has_suffix("\nDeadline exceeded"))
  output.clear()
  @async.with_task_group(group => {
    let cancel = @sh.task("Cancel", () => group.return_immediately())
    cancel.run(reporter~)
  })
  assert_true(output.last().unwrap().has_suffix("\nInterrupted"))
}
