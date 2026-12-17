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

///|
async test "plain attributes each stream and flushes partial output before failure" {
  let lines = []
  let errors = []
  let display = Display::new(line => lines.push(line), output=(stream, line) => {
    @async.pause()
    match stream {
      Stdout => lines.push(line)
      Stderr => errors.push(line)
    }
  })
  let cmd = @sh.context().command("sh", [
    "-c", "printf 'name\\n\\nlast'; printf 'warn\\033[2J\\r!\\nend' >&2; exit 9",
  ])
  let check = @sh.step("Check", cmd)
  let next = @sh.task("Next", () => fail("unexpected execution"))
  let err = @test.expect_error_async(() => {
    (check + next).run(reporter=run => display.plain(run))
  })
  assert_true(err is @sh.Exited("Check", 9))
  guard lines
    is [
      "[0/2] Check · running",
      "[Check] name",
      "[Check] ",
      "[Check] last",
      finish,
      report,
    ] else {
    fail("Unexpected command output \{lines.join("\n")}")
  }
  assert_eq(errors, ["[Check stderr] warn [2J !", "[Check stderr] end"])
  assert_true(finish.has_prefix("[1/2] Check · failed (exit 9)"))
  assert_true(report.contains("  Next: skipped"))
}

///|
async test "shared tasks stream once and identical display labels have distinct IDs" {
  let output = []
  let ctx = @sh.context()
  let left : @sh.Plan = ctx["Parse\r"] <+ "echo one"
  let right : @sh.Plan = ctx["Parse "] <+ "echo two"
  let plan = left & left & right
  let view = plan.inspect()
  let first = view.node(left).id()
  let second = view.node(right).id()
  plan.run(reporter=plain_to(line => output.push(line)))
  assert_eq(output.iter().count_if(s => s == "[Parse  #\{first}] one"), 1)
  assert_eq(output.iter().count_if(s => s == "[Parse  #\{second}] two"), 1)
  assert_eq(output.iter().count_if(s => s.has_prefix("[2/2]")), 1)
}

///|
async test "overlapping runs qualify child messages until both runs finish" {
  let lines = []
  let inner : @sh.Plan = @sh.context()["Task"] <+ "echo inner"
  let outer : @sh.Plan = @sh.context()["Task"] <+ "echo outer"
  let display = Display::new(line => lines.push(line))
  let mut inner_id = ""
  let mut outer_id = ""
  let wrapper = @sh.task("Outer", () => {
    inner.run(reporter=run => {
      inner_id = "\{run.id()}"
      display.plain(run)
    })
  })
  (wrapper + outer).run(reporter=run => {
    outer_id = "\{run.id()}"
    display.plain(run)
  })
  assert_true(lines.contains("[\{inner_id} Task] inner"))
  assert_true(lines.contains("[\{outer_id} Task] outer"))
  assert_eq(lines.iter().count_if(s => s.has_prefix("Run report")), 2)
  assert_eq(display.active, 0)
  inner.run(reporter=run => display.plain(run))
  assert_true(lines.contains("[Task] inner"))
}

///|
async test "a suspended command write stays intact when a parallel task finishes" {
  let lines = []
  let writing = @async.Cond()
  let finished = @async.Cond()
  let display = Display::new(line => lines.push(line), output=(_, line) => {
    lines.push("begin")
    writing.signal()
    finished.wait()
    lines.push(line)
  })
  let wait = @sh.task("Wait", () => writing.wait())
  let say : @sh.Plan = @sh.context()["Say"] <+ "echo hello"
  @async.with_timeout(3000, () => {
    (wait & say).run(reporter=run => display.plain(run), on_progress=(
      node,
      event,
    ) => if node.label() == "Wait" && event is Finished(_) { finished.signal() })
  })
  assert_true(
    lines.join("\n").contains("begin\n[Say] hello\n[1/2] Wait · succeeded"),
  )
  assert_true(display.pending.is_empty())
}

///|
async test "a broken stderr stops only that channel and releases the display" {
  let lines = []
  let mut writes = 0
  let display = Display::new(line => lines.push(line), output=(stream, line) => {
    if stream is Stderr {
      writes += 1
      fail("destination closed")
    }
    lines.push(line)
  })
  let cmd = @sh.context().command("sh", [
    "-c", "echo one >&2; echo two >&2; echo visible; exit 8",
  ])
  let err = @test.expect_error_async(() => {
    @sh.step("Task", cmd).run(reporter=run => display.plain(run))
  })
  assert_true(err is @sh.Exited("Task", 8))
  assert_eq(writes, 1)
  assert_true(lines.contains("Moonsh could not write command stderr"))
  assert_true(lines.contains("[Task] visible"))
  assert_eq(display.active, 0)
  assert_true(display.pending.is_empty())
}

///|
async test "a closed stdout leaves stderr, peer output and the task error intact" {
  let visible = []
  let mut attempts = 0
  let display = Display::new(line => visible.push(line), output=(stream, line) => {
    if stream is Stdout {
      attempts += 1
      fail("destination closed")
    }
    visible.push(line)
  })
  let output = []
  let reports = []
  let peer : @sh.Reporter = _ => {
    @sh.listener(
      on_output=(_, part) => if part.stream is Stdout { output.push(part.text) },
      on_report=report => reports.push(report),
    )
  }
  let cmd = @sh.context().command("sh", [
    "-c", "echo first; echo second; echo message >&2; exit 7",
  ])
  let err = @test.expect_error_async(() => {
    @sh.step("Task", cmd).run(
      reporter=@sh.reporters([run => display.plain(run), peer]),
    )
  })
  assert_true(err is @sh.Exited("Task", 7))
  assert_eq(attempts, 1)
  assert_true(visible.contains("[Task stderr] message"))
  assert_eq(output, ["first", "second"])
  assert_eq(reports.length(), 1)
  assert_true(reports[0].failed())
  assert_eq(display.active, 0)
}
