///|
async test "Plain and Tree can show both channels while each JSON destination chooses its logs" {
  fn noisy(label : String) -> @sh.Plan raise {
    let cmd = @sh.context().command("sh", [
      "-c",
      "printf '%s\\n' \"$1\"; printf '%s\\n' \"$2\" >&2",
      "_",
      "out-\{label} {\"event\":\"run_finished\"}",
      "err-\{label} \u001b[2J",
    ])
    @sh.step(label, cmd)
  }
  let tasks = noisy("A") & noisy("B")
  let baseline = []
  let silent = @sh.task("A", () => ()) & @sh.task("B", () => ())
  silent.run(reporter=@jsonl.reporter(s => baseline.push(s), on_error=_ => ()))
  for console in [@console.plain, @console.tree] {
    let quiet = []
    let verbose = []
    let errors = []
    let events = @jsonl.reporter(s => quiet.push(s), on_error=e => {
      errors.push(e)
    })
    let logs = @jsonl.reporter(s => verbose.push(s), logs=true, on_error=e => {
      errors.push(e)
    })
    tasks.run(reporter=@sh.reporters([console, events, logs]))
    assert_true(errors.is_empty())
    let base = parse_records(quiet)
    let full = parse_records(verbose)
    assert_eq(base.length(), parse_records(baseline).length())
    assert_eq(full.length(), 10)
    assert_true(
      base == full.filter(r => !(r["event"] is ("stdout" | "stderr"))),
    )
    for label in ["A", "B"] {
      for marker in ["out-\{label}", "err-\{label}"] {
        assert_false(quiet.any(s => s.contains(marker)))
        assert_eq(verbose.count_if(s => s.contains(marker)), 1)
      }
    }
  }
}

///|
async test "an agent observes stdout before exit and receives a complete interrupted run" {
  let (input, keep_open) = @process.write_to_process()
  defer input.close()
  defer keep_open.close()
  let block = @sh.context()
    .command("sh", ["-c", "echo Ready; read line"])
    .with_context(stdin=Shared(input))
  let ready = @async.Cond()
  let lines = []
  let events = @jsonl.reporter(
    line => {
      lines.push(line)
      if line.contains("Ready") {
        ready.broadcast()
      }
    },
    logs=true,
    on_error=_ => (),
  )
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        while lines.length() < 3 {
          ready.wait()
        }
        group.return_immediately()
      })
      @sh.step("Wait", block).run(reporter=events)
    })
  })
  let records = parse_records(lines)
  assert_eq(records.length(), 5)
  assert_true(records[1] is { "event": "started", .. })
  assert_true(
    records[2] is { "event": "stdout", "text": "Ready", "newline": true, .. },
  )
  assert_true(records[3] is { "event": "finished", "outcome": "cancelled", .. })
  assert_true(
    records[4] is { "event": "run_finished", "cause": "interrupted", .. },
  )
}

///|
async test "reconstruct each channel of shared and refreshed commands in overlapping runs" {
  let extra = String::make(8191, 'z') + "🌙end"
  let message = "{\"event\":\"run_finished\"}\n\n\u001b[2J\\\r\n" + extra
  let cmd = @sh.context().command("sh", [
    "-c", "printf '%s' \"$1\"; printf 'warn\\ntail' >&2", "_", message,
  ])
  let first = @sh.step("Check", cmd)
  let copy = first.refresh()
  let plan = (first & first) + copy
  let normal = []
  let verbose = []
  let errors = []
  let reports = []
  let observe : @sh.Reporter = _ => @sh.listener(on_report=r => reports.push(r))
  let events = @jsonl.reporter(s => normal.push(s), on_error=e => errors.push(e))
  let logs = @jsonl.reporter(s => verbose.push(s), logs=true, on_error=e => {
    errors.push(e)
  })
  @sh.script(
    sh => {
      let @sh.Spawn(a) = sh[plan]
      let @sh.Spawn(b) = sh[plan]
      a.wait()
      b.wait()
    },
    reporter=@sh.reporters([events, logs, observe]),
  )
  assert_true(errors.is_empty())
  let base = parse_records(normal)
  let full = parse_records(verbose)
  assert_eq(reports.length(), 2)
  assert_eq(base.length(), 12)
  assert_true(base == full.filter(r => !(r["event"] is ("stdout" | "stderr"))))
  for report in reports {
    let run = full.filter(r => r["run_id"] == Json(Show::to_string(report.id())))
    check_terminals(run, report)
    for step in [first, copy] {
      let node = report.view().node(step)
      guard report[step] is Some(result) else { fail("Missing task result") }
      assert_true(result.outcome is Succeeded)
      assert_eq(result.duration_ms, report.duration_ms(node))
      let task = run.filter(r => {
        r.get("node_id") == Some(Json(Show::to_string(node.id())))
      })
      assert_true(task[0] is { "event": "started", .. })
      assert_true(task.last() is Some({ "event": "finished", .. }))
      let stdout = StringBuilder()
      let stderr = StringBuilder()
      for part in task[1:task.length() - 1] {
        guard part is { "text": String(text), "newline": newline, .. } else {
          fail("Missing output fragment")
        }
        let out = match part["event"] {
          "stdout" => stdout
          "stderr" => stderr
          _ => fail("Unexpected task event")
        }
        out.write_string(text)
        if newline is True {
          out.write_char('\n')
        }
      }
      assert_eq(stdout.to_string(), message)
      assert_eq(stderr.to_string(), "warn\ntail")
    }
  }
}

///|
async test "private command data and captured or redirected output stay off the wire" {
  let dir = @fs.tmpdir(prefix="moonsh-jsonl")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/file"
  let lines = []
  let reporter = @jsonl.reporter(line => lines.push(line), logs=true, on_error=_ => {
    ()
  })
  @sh.script(
    sh => {
      let @sh.Text(captured) = sh <+ "printf private-capture"
      assert_eq(captured, "private-capture")
      let cmd : @process.Cmd = sh <+ "printf private-redirect"
      let save = @sh.step("Save", cmd.with_context(stdout=ToFile(path[:])))
      let @sh.Step(count) = sh <+ "printf private-pipe | wc -c"
      let @sh.Run = sh[save + count]
    },
    reporter~,
  )
  assert_eq(@fs.read_text(path), "private-redirect")
  assert_false(lines.join("\n").contains("private-"))
  let run = parse_records(lines)
  assert_eq(run.length(), 7)
  assert_true(run[4] is { "event": "stdout", "text": "12", .. })
}

///|
async test "a failed sink disables itself once and preserves task and peer results" {
  let mut calls = 0
  let errors = []
  let broken = @jsonl.reporter(
    line => {
      calls += 1
      if line.contains("warning") {
        fail("delivery")
      }
    },
    logs=true,
    on_error=e => errors.push(e),
  )
  let lines = []
  let healthy = @jsonl.reporter(s => lines.push(s), logs=true, on_error=e => {
    errors.push(e)
  })
  let reporter = @sh.reporters([broken, healthy])
  let cmd = @sh.context().command("sh", [
    "-c", "echo warning >&2; echo tail >&2; exit 23",
  ])
  let check = @sh.step("Check", cmd)
  @sh.script(
    sh => {
      let @sh.Report(report) = sh[check]
      check_terminals(parse_records(lines), report)
      assert_true(
        @test.expect_error(() => report.check()) is @sh.Exited("Check", 23),
      )
    },
    reporter~,
  )
  let run = parse_records(lines)
  assert_eq(run.length(), 6)
  assert_true(run[2] is { "event": "stderr", "text": "warning", .. })
  assert_true(run[3] is { "event": "stderr", "text": "tail", .. })
  assert_true(
    run[4]
    is { "event": "finished", "reason": "exit_code", "exit_code": 23, .. },
  )
  assert_true(run[5] is { "event": "run_finished", "cause": "step_failed", .. })
  lines.clear()
  let absent = @sh.step(
    "Missing",
    @sh.context().command("/no/such/program", []),
  )
  let err = @test.expect_error_async(() => absent.run(reporter~))
  guard err is @sh.SystemError("Missing", code) else {
    fail("Missing system error")
  }
  let run = parse_records(lines)
  assert_true(run[2] is { "reason": "system_error", .. })
  assert_true(run[2]["system_code"] == Json(code))
  assert_eq(calls, 3)
  assert_eq(errors.length(), 1)
}
