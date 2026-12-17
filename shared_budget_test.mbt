///|
async test "two independent submissions opt into one budget" {
  for shared in [false, true] {
    let ready = @semaphore.Semaphore(4, initial_value=0)
    let release = @semaphore.Semaphore(4, initial_value=0)
    let mut active = 0
    let mut peak = 0
    let mut calls = 0
    let work = @sh.task("Record", () => {
      active += 1
      peak = peak.max(active)
      calls += 1
      ready.release()
      release.acquire()
      active -= 1
    })
    let reports = []
    let plan = work & work.refresh()
    @async.with_timeout(3000, () => {
      @sh.script(
        sh => {
          let Spawn(a) = sh[plan]
          let Spawn(b) = sh[plan]
          for _ in 0..<(if shared { 2 } else { 4 }) {
            ready.acquire()
          }
          @async.pause()
          assert_eq(active, if shared { 2 } else { 4 })
          for _ in 0..<4 {
            release.release()
          }
          a.wait()
          b.wait()
        },
        jobs=2,
        shared~,
        reporter=_ => @sh.listener(on_report=r => reports.push(r)),
      )
    })
    assert_eq(peak, if shared { 2 } else { 4 })
    assert_eq((active, calls), (0, 4))
    guard reports is [a, b] else { fail("Expected two reports") }
    assert_true(a.id() != b.id())
    for report in reports {
      assert_eq(report.entries().length(), 2)
      report.check()
    }
  }
}

///|
async test "commands and independent shared nodes compete for the same slots" {
  let dir = @fs.tmpdir(prefix="moonsh-budget")
  defer @fs.remove(dir, recursive=true)
  let started = @semaphore.Semaphore(2, initial_value=0)
  let release = @semaphore.Semaphore(2, initial_value=0)
  let mut calls = 0
  let p = @sh.task("Read", () => {
    calls += 1
    started.release()
    release.acquire()
  })
  @async.with_timeout(3000, () => {
    @sh.script(
      sh => {
        let Spawn(first) = sh[p & p]
        let Spawn(second) = sh[p & p]
        started.acquire()
        started.acquire()
        let Job(output) = sh.at(dir) <+ "cat permit | cat"
        let Spawn(write) = sh.at(dir) <+ "touch done"
        let timed = @async.with_timeout_opt(20, () => {
          let @sh.Run = sh.at(dir) <+ "touch cancelled"
        })
        assert_true(timed is None)
        let skipped = @sh.task("Queued", () => fail("unexpected start"))
        let @sh.Report(report) = sh[skipped.within(20)]
        assert_true(report.cause() is Some(DeadlineExceeded(_)))
        assert_true(
          report[skipped] is Some({ outcome: Skipped, duration_ms: None, }),
        )
        assert_false(@fs.exists(dir + "/done"))
        // An independent script owns a different pool even with the same jobs.
        @sh.script(
          other => {
            let @sh.Run = other.at(dir) <+ "printf ok | tee permit | grep -q ok"
          },
          jobs=2,
          shared=true,
        )
        release.release()
        assert_eq(output.wait(), "ok")
        write.wait()
        assert_true(@fs.exists(dir + "/done"))
        release.release()
        first.wait()
        second.wait()
        assert_false(@fs.exists(dir + "/cancelled"))
      },
      jobs=2,
      shared=true,
    )
  })
  assert_eq(calls, 2)
}

///|
async test "a nested script and handle waits leave the only slot to child work" {
  let reports = []
  let mut parent = @sh.seq([])
  @sh.script(sh => {
    parent = sh
      .env({ "MSG": "value" })
      .scope("Parent", child => {
        let Step(p) = child <+ "true"
        let Spawn(h) = child[p]
        let Step(wait) = child[h]
        let @sh.Run = child[wait]
        let Spawn(watch) = child[h]
        watch.wait()
        let Job(out) = child <+ "printenv MSG"
        assert_eq(out.wait(), "value\n")
        let Line(line) = child <+ "printf ok"
        assert_eq(line, "ok")
      })
  })
  // Replaying the saved plan uses the submitting executor, even after the
  // script that defined its working environment has closed.
  @async.with_timeout(3000, () => {
    @sh.script(
      sh => {
        let @sh.Run = sh[parent]
      },
      jobs=1,
      shared=true,
      reporter=run => @sh.listener(on_report=r => reports.push((run.jobs(), r))),
    )
  })
  assert_eq(reports.length(), 3)
  for (jobs, report) in reports {
    assert_eq(jobs, 1)
    report.check()
  }
}

///|
async test "a child deadline cleans up without cancelling a sibling submission" {
  let started = @semaphore.Semaphore(1, initial_value=0)
  let release = @semaphore.Semaphore(1, initial_value=0)
  let mut clean = false
  let hold = @sh.task("Hold", () => {
    started.release()
    release.acquire()
  })
  @async.with_timeout(3000, () => {
    @sh.script(
      sh => {
        let Spawn(peer) = sh[hold]
        started.acquire()
        let parent = sh.scope("Parent", child => {
          let Spawn(_) = child[@sh.task("Blocked", () => {
              defer {
                clean = true
              }
              @async.Cond().wait()
            })]
        })
        let @sh.Report(stopped) = sh[parent.within(50)]
        assert_true(stopped.cause() is Some(DeadlineExceeded(_)))
        assert_true(clean)
        let @sh.Report(failed) = sh[@sh.task("Fail", () => fail("test"))]
        assert_true(failed.failed())
        let Text(ok) = sh <+ "printf ok"
        assert_eq(ok, "ok")
        release.release()
        peer.wait()
      },
      jobs=2,
      shared=true,
    )
  })
}

///|
async test "a cancelled caller returns its permit without starting a direct command" {
  let dir = @fs.tmpdir(prefix="moonsh-cancel")
  defer @fs.remove(dir, recursive=true)
  @async.with_timeout(3000, () => {
    @sh.script(
      sh => {
        @async.with_task_group(group => {
          ignore(@async.handle_cancellation(() => group.return_immediately()))
          let @sh.Run = sh.at(dir) <+ "touch cancelled"
        })
        assert_false(@fs.exists(dir + "/cancelled"))
        let Line(value) = sh <+ "printf next"
        assert_eq(value, "next")
      },
      jobs=1,
      shared=true,
    )
  })
}

///|
async test "a failing worker closes admission for its own shared pool waiters" {
  let started = @semaphore.Semaphore(1, initial_value=0)
  let release = @semaphore.Semaphore(1, initial_value=0)
  let hold = @sh.task("Hold", () => {
    started.release()
    release.acquire()
  })
  @async.with_timeout(3000, () => {
    @sh.script(
      sh => {
        let Spawn(peer) = sh[hold]
        started.acquire()
        let reject = @sh.task("Reject", () => {
          @async.pause()
          fail("invalid")
        })
        let @sh.Report(report) = sh[reject & reject.refresh()]
        let outcomes = report.entries().map(e => e.1.outcome)
        assert_true(outcomes.contains(Failed(ActionError)))
        assert_true(outcomes.contains(Skipped))
        release.release()
        peer.wait()
      },
      jobs=2,
      shared=true,
    )
  })
}
