///|
async test "preview groups matching branches and exposes only public single-line labels" {
  let secret = "not a public argument"
  let @sh.Step(read) = @sh.context()["Read\n\u001bdata"] <+ "echo \{secret}"
  let index = @sh.task("Index", () => fail("unexpected execution"))
  let save = @sh.task("Save", () => fail("unexpected execution"))
  let plan = ((read & index & index) + save + save.refresh()).within(2000)
  let text = preview(plan.inspect())
  assert_eq(
    text,
    [
      "Plan", "└─ Deadline 2000 ms", "   └─ Sequence", "      ├─ Parallel",
      "      │  ├─ Read  data", "      │  ├─ Index", "      │  └─ Index",
      "      ├─ Save", "      └─ Save",
    ].join("\n"),
  )
}

///|
async test "CI and terminals without cursor controls bypass the probe" {
  let mut probes = 0
  let probe : async () -> String? = () => {
    probes += 1
    Some("24 90")
  }
  assert_true(
    interactive([], term=Some("xterm"), ci=Some("true"), probe~) is None,
  )
  assert_true(interactive([], term=Some("xterm"), ci=Some("1"), probe~) is None)
  for term in [None, Some(""), Some(" "), Some("dumb")] {
    assert_true(interactive([], term~, ci=None, probe~) is None)
  }
  assert_eq(probes, 0)
  assert_true(interactive([], term=Some("xterm"), ci=None, probe~) is Some(_))
  assert_eq(probes, 1)
}

///|
async test "redirected stdout and terminal probe failures select plain output" {
  let term = Some("xterm")
  assert_true(interactive([], term~, ci=None, probe=() => None) is None)
  assert_true(
    interactive([], term~, ci=None, probe=() => fail("stty failed")) is None,
  )
}

///|
async test "cancelling the terminal probe reports interruption without starting work" {
  let lines = []
  let display = Display::new(line => lines.push(line))
  let mut ran = false
  let step = @sh.task("Read", () => ran = true)
  @async.with_task_group(group => {
    let reporter : @sh.Reporter = run => {
      open_tree(run, display, rows => {
        interactive(rows, term=Some("xterm"), ci=None, probe=() => {
          group.return_immediately()
          Some("24 90")
        })
      })
    }
    step.run(reporter~)
  })
  assert_false(ran)
  assert_eq(lines, ["Run report\n  Read: skipped\nInterrupted"])
  assert_eq(display.active, 0)
}

///|
async test "an interactive tree requires room for every row and the widest label" {
  let task = @sh.task("Read", () => ())
  let rows = tree_rows((task & task.refresh()).inspect())
  assert_true(fits_tree(rows, "12 72\n") is Some(_))
  for size in ["0 0", "5 90", "40 60", "unknown", "24 bad", "bad 90"] {
    assert_true(fits_tree(rows, size) is None)
  }
  let long = @sh.task("索引".repeat(10), () => ())
  assert_true(fits_tree(tree_rows(long.inspect()), "24 90") is None)
  let tall = @sh.seq([ for _ in 0..<25 => task.refresh() ])
  assert_true(fits_tree(tree_rows(tall.inspect()), "24 90") is None)
}

///|
fn capture_tree(frames : Array[String]) -> @sh.Reporter {
  let display = Display::new(text => frames.push(text))
  run => live_tree(run, tree_rows(run.view()), display)
}

///|
async test "live timers align narrow symbols, wide labels and grapheme clusters" {
  let labels = ["·", "索引", "e\u0301", "👩‍💻", "A\u001bB\r"]
  let plan = @sh.par(labels.map(name => @sh.task(name, () => ())))
  let frames = []
  plan.run(reporter=capture_tree(frames))
  let first = frames[0]
  for padded in ["·   ", "索引", "e\u0301   ", "👩‍💻  ", "A B "] {
    assert_true(
      first.contains(padded + " 00:") || first.contains(padded + " --:"),
    )
  }
}

///|
async test "one refreshing tree retains finished durations after the last redraw" {
  let frames = []
  let reports = []
  let first = @sh.task("Read", () => ())
  let tick = @async.Cond()
  // Wait for a real redraw rather than guessing a sleep duration. A signal
  // sent by Started arrives before the task can wait and has no effect.
  let next = @sh.task("Compute", () => tick.wait())
  let plan = (first & first) + next
  let reporter : @sh.Reporter = run => {
    live_tree(
      run,
      tree_rows(run.view()),
      Display::new(frame => {
        frames.push(frame)
        tick.signal()
      }),
    )
  }
  @async.with_timeout(3000, () => {
    plan.run(jobs=2, reporter~, on_report=r => reports.push(r))
  })
  guard reports is [report] &&
    report.entries()
    is [
      (_, { outcome: Succeeded, duration_ms: Some(read), }),
      (_, { outcome: Succeeded, duration_ms: Some(compute), }),
    ] else {
    fail("Expected two completed tasks")
  }
  let read_time = duration(read)
  let compute_time = duration(compute)
  let first_frame = frames[0]
  assert_true(first_frame.has_prefix("\r\u001b[K"))
  assert_true(
    first_frame.contains("\u001b[?7l") && first_frame.has_suffix("\u001b[?7h"),
  )
  assert_true(first_frame.contains("Running") && first_frame.contains("jobs=2"))
  assert_true(
    first_frame.contains("waiting") && first_frame.contains("running"),
  )
  let last = frames.last().unwrap()
  assert_true(last.has_prefix("\u001b[6A\r\u001b[K"))
  assert_true(last.has_suffix("\u001b[?7h"))
  assert_true(last.contains("Run report") && !last.contains("running"))
  assert_eq(
    last
    .split("\n")
    .count_if(line => line.contains("Read") && line.contains(read_time)),
    2,
  )
  assert_true(last.contains("Compute \{compute_time} succeeded"))
  assert_eq(frames.iter().count_if(frame => frame.contains("Run report")), 1)
  // Two starts, two finishes, at least one clock refresh, and a final frame.
  assert_true(frames.length() >= 6)
  let height = frames.length()
  @async.sleep(40)
  assert_eq(frames.length(), height)
}

///|
async test "the final frame distinguishes a failed step and an unstarted successor" {
  let frames = []
  let check = @sh.task("Check\u001b", () => raise Failure("private"))
  let save = @sh.task("Save", () => fail("unexpected execution"))
  let error = @test.expect_error_async(() => {
    (check + save).run(reporter=capture_tree(frames))
  })
  assert_true(error is @sh.ActionFailed("Check\u001b", Failure("private")))
  let log = frames.join("\n")
  assert_false(log.contains("private") || log.contains("Check\u001b"))
  let report = frames.last().unwrap()
  assert_true(report.contains("failed") && report.contains("Stopped by Check "))
  assert_true(report.contains("--:--.--- skipped"))
}

///|
async test "a cancelled task has a duration in the final tree" {
  let frames = []
  @async.with_task_group(group => {
    let stop = @sh.task("Stop", () => group.return_immediately())
    stop.run(reporter=capture_tree(frames))
  })
  let last = frames.last().unwrap()
  assert_true(
    last.contains("cancelled") && last.contains("Interrupted"),
    msg=last,
  )
  assert_false(last.contains("--:--.---"))
}

///|
async test "overlapping trees keep each other's final report and resume live on a later run" {
  let frames = []
  let reporter = capture_tree(frames)
  let inner = @sh.task("Nested", () => ())
  let first = @sh.task("Read", () => ())
  let outer = @sh.task("Outer", () => inner.run(reporter~))
  (first + outer).run(reporter~)
  let log = frames.join("\n")
  guard log.split_once("[0/1] Nested · running") is Some((live, append)) else {
    fail("Expected overlapping reports to switch to lines")
  }
  assert_true(live.contains("running") && live.contains("\u001b"))
  assert_false(append.contains("\u001b"))
  assert_true(append.contains("[2/2] Outer · succeeded"))
  assert_true(append.contains("Run report\n  Nested: succeeded"))
  assert_true(append.contains("Run report\n  Read: succeeded"))
  frames.clear()
  first.run(reporter~)
  assert_true(frames.last().unwrap().contains("\u001b"))
}

///|
async test "shared commands display one bounded panel and fold logical lines once" {
  let frames = []
  let wide = "测试".repeat(1800)
  let cmd = @sh.context().command("sh", [
    "-c", "printf '%s\\n' \"$1\"; printf 'warn\\033[2J\\r!\\n' >&2; printf end",
    "sample", wide,
  ])
  let task = @sh.step("Read", cmd)
  let plan = (task & task) + @sh.task("Save", () => ())
  plan.run(reporter=capture_tree(frames))
  assert_true(frames.all(s => !s.contains("\u001b[2J") && !s.contains("[Read")))
  let last = frames.last().unwrap()
  assert_eq(last.split("\n").count_if(s => s.contains("Read")), 2)
  assert_eq(last.split("\n").count_if(s => s.contains("3 lines of output")), 1)
  assert_false(last.contains("end") || last.contains("warn"))
  assert_eq(frames.iter().count_if(s => s.contains("Run report")), 1)
}

///|
async test "failed command keeps only the newest ten lines including stderr without LF" {
  let frames = []
  let cmd = @sh.context().command("sh", [
    "-c", "seq 101 111 >&2; printf 'last\\033[2J\\r!' >&2; exit 9",
  ])
  let check = @sh.step("Check", cmd)
  let err = @test.expect_error_async(() => {
    check.run(reporter=capture_tree(frames))
  })
  assert_true(err is @sh.Exited("Check", 9))
  let last = frames.last().unwrap()
  assert_eq(last.split("\n").count_if(line => line.contains("stderr")), 10)
  assert_true(
    last.contains("103") && last.contains("111") && last.contains("last [2J !"),
  )
  assert_false(last.contains("\u001b[2J"))
  assert_true(last.contains("Stopped by Check"))
}

///|
async test "a resized terminal switches to plain before more logs and releases ownership" {
  let frames = []
  let resized = @async.Cond()
  let display = Display::new(text => frames.push(text))
  let wait = @sh.task("Wait", () => resized.wait())
  let echo : @sh.Plan = @sh.context()["Say"] <+ "echo done"
  let mut probes = 0
  let reporter : @sh.Reporter = run => {
    open_tree(run, display, _ => {
      probes += 1
      if probes == 2 {
        resized.signal()
        None
      } else {
        Some({ height: 24, width: 90, })
      }
    })
  }
  @async.with_timeout(3000, () => (wait + echo).run(reporter~))
  assert_eq(probes, 2)
  assert_false(display.live)
  assert_eq(display.active, 0)
  guard frames.join("\n").split_once("[1/2] Wait · succeeded")
    is Some((live, plain)) else {
    fail("Missing Plain fallback on resize")
  }
  assert_true(live.contains("\u001b"))
  assert_false(plain.contains("\u001b"))
  assert_true(plain.contains("[Say] done"))
  assert_true(plain.contains("Run report"))
  frames.clear()
  echo.run(reporter~)
  assert_true(frames.last().unwrap().contains("\u001b"))
}

///|
async test "tree fallback isolates a broken log stream and preserves exit status" {
  let frames = []
  let display = Display::new(text => frames.push(text), output=(_, _) => {
    fail("closed destination")
  })
  let cmd = @sh.context().command("sh", ["-c", "echo warn >&2; exit 9"])
  let reporter : @sh.Reporter = run => open_tree(run, display, _ => None)
  let error = @test.expect_error_async(() => {
    @sh.step("Read", cmd).run(reporter~)
  })
  assert_true(error is @sh.Exited("Read", 9))
  assert_false(display.live)
  assert_eq(display.active, 0)
  assert_eq(display.height, 0)
  assert_true(frames.last().unwrap().has_prefix("Run report\n  Read: failed"))
  frames.clear()
  @sh.task("Save", () => ()).run(reporter~)
  assert_false(display.stderr_failed)
  assert_true(frames.last().unwrap().contains("Run report"))
}

///|
async test "interruption during a fallback log write releases the lock before the report" {
  let frames = []
  let command : @sh.Plan = @sh.context()["Read"] <+ "echo line"
  let display = Display::new(frame => frames.push(frame), output=(_, _) => {
    @async.Cond().wait()
  })
  let reporter : @sh.Reporter = run => open_tree(run, display, _ => None)
  let error = @test.expect_error_async(() => command.within(200).run(reporter~))
  assert_true(error is @sh.TimedOut(_, 200))
  assert_true(display.pending.is_empty())
  assert_eq(display.active, 0)
  assert_true(display.lock.try_acquire())
  display.lock.release()
  assert_eq(frames.iter().count_if(s => s.contains("Run report")), 1)
  assert_true(frames.last().unwrap().contains("Deadline exceeded"))
}
