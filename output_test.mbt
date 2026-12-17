///|
async test "a child receives an acknowledgement for live output before it fails" {
  let (input, ack) = @process.write_to_process()
  defer input.close()
  defer ack.close()
  let ready = @semaphore.Semaphore(1, initial_value=0)
  let stdout = []
  let stderr = []
  let finished = []
  let reporter : @sh.Reporter = _ => {
    @sh.listener(
      on_output=(_, part) => {
        match part.stream {
          Stdout => stdout.push((part.text, part.newline))
          Stderr => stderr.push((part.text, part.newline))
        }
        if part.text == "ready" {
          ready.release()
        }
      },
      on_progress=(_, event) => {
        if event is Finished(_) {
          finished.push((stdout.length(), stderr.length()))
        }
      },
    )
  }
  let cmd = @sh.context()
    .command("sh", [
      "-c", "echo ready; read line; printf '\\n%s' \"$line\"; printf 'warning\\ntail' >&2; exit 23",
    ])
    .with_context(stdin=Shared(input))
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        ready.acquire()
        ack.write(b"received\n")
      })
      let err = @test.expect_error_async(() => {
        @sh.step("Check", cmd).run(jobs=1, reporter~)
      })
      assert_true(err is @sh.Exited("Check", 23))
    })
  })
  assert_eq(stdout, [("ready", true), ("", true), ("received", false)])
  assert_eq(stderr, [("warning", true), ("tail", false)])
  assert_eq(finished, [(3, 2)])
}

///|
async test "streaming respects pipes, explicit redirection, captures and discards" {
  let dir = @fs.tmpdir(prefix="moonsh-stream")
  defer @fs.remove(dir, recursive=true)
  let path = dir + "/binary"
  let ctx = @sh.context()
  let lines = []
  let reporter : @sh.Reporter = _ => {
    @sh.listener(on_output=(_, part) => {
      lines.push((part.stream is Stdout, part.text))
    })
  }
  let produce = ctx.command("printf", ["\\377\\000"])
  let redirected = produce.with_context(stdout=ToFile(path[:]))
  let pipe = produce | ctx.command("wc", ["-c"])
  let both = ctx.command("sh", ["-c", "echo out; echo err >&2"])
  let cmd = @process.Cmd::sequence([
    redirected,
    pipe,
    both.with_context(stdout=Discard),
    both.with_context(stderr=Discard),
    both.with_context(stderr=DuplicateStdout),
  ])
  @sh.script(
    sh => {
      let Line(line) = sh <+ "echo private"
      let Text(text) = sh <+ "echo private"
      let Job(job) = sh <+ "echo private"
      assert_eq(line, "private")
      assert_eq(text, "private\n")
      assert_eq(job.wait(), "private\n")
      let @sh.Run = sh[@sh.step("Streams", cmd)]
    },
    reporter~,
  )
  assert_eq(@fs.read_binary(path), b"\xff\x00")
  assert_eq(lines.filter(p => p.0).map(p => p.1), ["2", "out", "out", "err"])
  assert_eq(lines.filter(p => !p.0).map(p => p.1), ["err"])
}

///|
async test "bounded text fragments preserve UTF-8 at a split and replace malformed bytes" {
  let prefix = String::make(8191, 'x')
  let message = prefix + "🌙end"
  let ctx = @sh.context()
  let cmd = @process.Cmd::sequence([
    ctx.command("printf", ["%s\n", message]),
    ctx.command("printf", ["\\377"]),
  ])
  let pieces = []
  @sh.step("Log", cmd).run(reporter=_ => {
    @sh.listener(on_output=(_, part) => pieces.push((part.text, part.newline)))
  })
  assert_eq(pieces, [(prefix + "🌙", false), ("end", true), ("�", false)])
}

///|
async test "a slow destination drains both channels beyond pipe and capture limits" {
  let cmd = @sh.context().command("sh", [
    "-c", "printf '%1048576s' e >&2; printf '%1048576s' o",
  ])
  let mut stdout = 0
  let mut stderr = 0
  let mut largest = 0
  let reporter : @sh.Reporter = _ => {
    @sh.listener(on_output=(_, part) => {
      @async.pause()
      let size = part.text.length()
      largest = largest.max(size)
      match part.stream {
        Stdout => stdout += size
        Stderr => stderr += size
      }
    })
  }
  @async.with_timeout(10000, () => @sh.step("Large", cmd).run(jobs=1, reporter~))
  assert_eq(stdout, 1048576)
  assert_eq(stderr, 1048576)
  assert_true(largest <= 8195)
}

///|
async test "streaming retains pipeline exit and startup error semantics" {
  let ctx = @sh.context()
  let reporter : @sh.Reporter = _ => @sh.listener(on_output=(_, _) => ())
  let fail : @sh.Plan = ctx["Pipe"] <+ "false | cat"
  let error = @test.expect_error_async(() => fail.run(reporter~))
  assert_true(error is @sh.Exited("Pipe", 1))
  let missing = @sh.step("Missing", ctx.command("/no/such/executable", []))
  let error = @test.expect_error_async(() => missing.run(reporter~))
  assert_true(error is @sh.SystemError("Missing", _))
}

///|
async test "cancellation unblocks a suspended listener and both process readers" {
  let ctx = @sh.context()
  // Identify our own pipes. Counting all descriptors would race other tests.
  let cmd = ctx.command("sh", [
    "-c", "readlink /proc/$$/fd/1 /proc/$$/fd/2; exec yes",
  ])
  let plan = @sh.step("Noisy", cmd)
  let pipes = []
  let reports = []
  let mut released = false
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let blocked = @semaphore.Semaphore(1, initial_value=0)
      group.spawn_bg(() => {
        blocked.acquire()
        group.return_immediately()
      })
      plan.run(reporter=_ => {
        @sh.listener(
          on_output=(_, part) => {
            if part.text != "y" {
              pipes.push(part.text)
              return
            }
            defer {
              released = true
            }
            blocked.release()
            @async.Cond().wait()
          },
          on_report=report => reports.push((released, report)),
        )
      })
    })
  })
  guard reports is [(true, report)] else {
    fail("Expected cleanup before report")
  }
  assert_true(report.cause() is Some(Interrupted))
  assert_true(report.entries() is [(_, { outcome: Cancelled, .. })])
  assert_eq(pipes.length(), 2)
  let remaining = @sh.capture(
    ctx.command("sh", ["-c", "readlink /proc/$PPID/fd/* || :"]),
  )
  for pipe in pipes {
    assert_true(pipe.has_prefix("pipe:["))
    assert_false(remaining.contains(pipe))
  }
}

///|
async test "a deadline stops blocked streaming and reports the original timeout" {
  let noisy : @sh.Plan = @sh.context()["Noisy"] <+ "yes"
  let reporter : @sh.Reporter = _ => {
    @sh.listener(on_output=(_, _) => @async.Cond().wait())
  }
  let error = @test.expect_error_async(() => noisy.within(25).run(reporter~))
  assert_true(error is @sh.TimedOut("Noisy", 25))
}

///|
async test "overlapping runs and duplicate labels preserve stream identity" {
  let ctx = @sh.context()
  let shared : @sh.Plan = ctx["Same"] <+ "echo first"
  let other : @sh.Plan = ctx["Same"] <+ "echo second"
  let copy = shared.refresh()
  let plan = shared & shared & other & copy
  let logs = []
  let reports = []
  let reporter : @sh.Reporter = run => {
    @sh.listener(
      on_output=(node, part) => logs.push((run.id(), node.id(), part.text)),
      on_report=r => reports.push(r),
    )
  }
  @sh.script(
    sh => {
      let Spawn(a) = sh[plan]
      let Spawn(b) = sh[plan]
      a.wait()
      b.wait()
      a.wait()
    },
    reporter~,
  )
  assert_eq(reports.length(), 2)
  assert_true(reports[0].id() != reports[1].id())
  assert_eq(logs.length(), 6)
  for report in reports {
    for (task, value) in [(shared, "first"), (copy, "first"), (other, "second")] {
      let node = report.view().node(task)
      let id = node.id()
      guard report[task] is Some(result) else { fail("Missing log source") }
      assert_true(result.outcome is Succeeded)
      assert_eq(result.duration_ms, report.duration_ms(node))
      let messages = logs.filter(p => p.0 == report.id() && p.1 == id)
      assert_eq(messages.map(p => p.2), [value])
    }
  }
}
