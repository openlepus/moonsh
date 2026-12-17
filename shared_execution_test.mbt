///|
async test "aliases share one invocation per submission and waits only observe it" {
  let mut count = 0
  async fn check() -> Unit {
    count += 1
    @async.pause()
  }

  @sh.script(sh => {
    let Step(p) = sh[check]
    let Step(saved) = sh[p]
    let Step(other) = sh[check]
    let plan = p & saved
    let @sh.Run = sh[plan]
    assert_eq(count, 1)
    let Spawn(job) = sh[plan]
    let Await(_) = sh[job]
    job.wait()
    assert_eq(count, 2)
    let Await(_) = sh[plan]
    assert_eq(count, 3)
    @sh.par([p, saved, other]).run()
    assert_eq(count, 5)
    (p & p.refresh()).run()
    assert_eq(count, 7)
  })
}

///|
async test "identical commands share only when the same step is reused" {
  let dir = @fs.tmpdir(prefix="moonsh-shared")
  defer @fs.remove(dir, recursive=true)
  let name = "invocation log"
  let ctx = @sh.context().at(dir)
  let cmd : @process.Cmd = ctx <+ "printf x | tee -a \{name} | grep -q x"
  let p = @sh.step("Record", cmd)
  let q = p.refresh()
  let other = @sh.step("Record", cmd)
  let plan = @sh.par([p, p, q, q, other])
  assert_false(@fs.exists(dir + "/" + name))
  plan.run(jobs=1)
  assert_eq(@fs.read_text(dir + "/" + name), "xxx")
}

///|
async test "refresh preserves sharing and order within each copy of a timed plan" {
  let events = []
  let schema = @sh.action("Export", _ => events.push("Export"), ())
  let tests = @sh.action("Test", _ => events.push("Test"), ())
  let group = ((schema + tests) & schema).within(3000)
  let copy = group.refresh()
  let plan = group + (copy & copy) + group.refresh()
  assert_true(events.is_empty())
  plan.run()
  assert_eq(events, ["Export", "Test", "Export", "Test", "Export", "Test"])
}

///|
async test "shared deadlines resolve nested input once per graph before joining" {
  let mut resolved = 0
  let events = []
  let dynamic : @sh.Plan = @sh.Input(() => {
    resolved += 1
    let leaf = @sh.action("Leaf", _ => events.push("Leaf"), ())
    leaf()
  })
  let timed = @sh.seq([dynamic]).within(1000)
  let done = @sh.action("Done", _ => events.push("Done"), ())
  let pipeline = (timed & timed) + done
  pipeline.within(2000).run()
  assert_eq(events, ["Leaf", "Done"])
  assert_eq(resolved, 1)
  let view = pipeline.inspect()
  assert_eq(resolved, 2)
  assert_eq(view.node(done).predecessors().length(), 1)
  let leaf = view.find("Leaf")[0]
  assert_eq(leaf.occurrences().map(o => o.path()), [[0, 0, 0, 0], [0, 1, 0, 0]])
}

///|
async test "a recursive input fails validation before any action starts" {
  let mut starts = 0
  let peer = @sh.action("Peer", _ => starts += 1, ())
  let mut parent = peer
  let child : @sh.Plan = @sh.Input(() => parent())
  parent = peer & child
  let rejected = try {
    parent.run()
    false
  } catch {
    e => e.to_string().contains("Recursive Input")
  }
  assert_true(rejected)
  assert_eq(starts, 0)
}

///|
async test "a shared stage waits for both parents regardless of branch order" {
  for swap in [false, true] {
    let events = []
    let ready = @semaphore.Semaphore(1, initial_value=0)
    let fast = @sh.action(
      "Fast",
      _ => {
        events.push("Fast")
        ready.release()
      },
      (),
    )
    let slow = @sh.action(
      "Slow",
      _ => {
        ready.acquire()
        @async.pause()
        events.push("Slow")
      },
      (),
    )
    let shared = @sh.action("Shared", _ => events.push("Shared"), ())
    let (a, b) = if swap { (slow, fast) } else { (fast, slow) }
    let plan = @sh.par([@sh.seq([a, shared]), @sh.seq([b, shared])])
    plan.within(3000).run(jobs=2)
    assert_eq(events, ["Fast", "Slow", "Shared"])
  }
}

///|
async test "failure of either parent blocks fan-in and joins cancelled peers" {
  for swap in [false, true] {
    let ready = @semaphore.Semaphore(2, initial_value=0)
    let blocked = @semaphore.Semaphore(1, initial_value=0)
    let mut cleaned_up = false
    let mut starts = 0
    let peer = @sh.action(
      "Peer",
      _ => {
        defer {
          cleaned_up = @async.is_being_cancelled()
        }
        ready.release()
        blocked.acquire()
      },
      (),
    )
    let pass = @sh.action("Pass", _ => ready.release(), ())
    let reject = @sh.action(
      "Reject",
      _ => {
        ready.acquire()
        ready.acquire()
        @async.pause()
        fail("expected failure")
      },
      (),
    )
    let c = @sh.action("Archive", _ => starts += 1, ())
    let (a, b) = if swap { (pass, reject) } else { (reject, pass) }
    let plan = (a + c) & (b + c) & peer
    let rejected = try {
      plan.within(3000).run(jobs=3)
      false
    } catch {
      @sh.ActionFailed("Reject", _) => true
      e => raise e
    }
    assert_true(rejected)
    assert_true(cleaned_up)
    assert_eq(starts, 0)
  }
}

///|
async test "documentation can release compilation when only tests need both inputs" {
  let events = []
  let ready = @semaphore.Semaphore(1, initial_value=0)
  let compile = @sh.action(
    "Compile",
    _ => {
      ready.acquire()
      events.push("Compile")
    },
    (),
  )
  let schema = @sh.action("Schema", _ => events.push("Schema"), ())
  let tests = @sh.action("Test", _ => events.push("Test"), ())
  let docs = @sh.action(
    "Docs",
    _ => {
      events.push("Docs")
      ready.release()
    },
    (),
  )
  let plan = ((compile & schema) + tests) & (schema + docs)
  plan.within(3000).run(jobs=2)
  assert_eq(events, ["Schema", "Docs", "Compile", "Test"])
}

///|
async test "a common deadline includes time queued behind an unrelated action" {
  let blocked = @semaphore.Semaphore(1, initial_value=0)
  let mut cleaned_up = false
  let mut started = false
  let busy = @sh.action(
    "Busy",
    _ => {
      defer {
        cleaned_up = @async.is_being_cancelled()
      }
      blocked.acquire()
    },
    (),
  )
  // Let Busy enter the queue even if the timed branch gets the only slot first.
  let yield_slot = @sh.action("Yield", _ => @async.pause(), ())
  let queued = @sh.action("Queued", _ => started = true, ())
  let timed = (yield_slot + (queued & queued)).within(100)
  let timeout = try {
    (busy & timed).within(3000).run(jobs=1)
    false
  } catch {
    @sh.TimedOut("sequence", 100) => true
    e => raise e
  }
  assert_true(timeout)
  assert_true(cleaned_up)
  assert_false(started)
}

///|
async fn invalid_plan_message(check : async () -> Unit) -> String {
  try {
    check()
    fail("Expected validation to reject the plan")
  } catch {
    @sh.Cycle(_) | @sh.ScopeConflict(_) as e => e.to_string()
    e => raise e
  }
}

///|
async test "invalid dependencies and incompatible deadlines reject all branches upfront" {
  let dir = @fs.tmpdir(prefix="moonsh-invalid")
  defer @fs.remove(dir, recursive=true)
  let name = "private file"
  let ctx = @sh.context().at(dir)
  let check : @sh.Plan = ctx["Check"] <+ "touch \{name}"
  let mut starts = 0
  let format = @sh.action("Format", _ => starts += 1, ())
  let peer = @sh.action("Peer", _ => starts += 1, ())
  let timed = check.within(1000)
  let cases = [
    (check + check, "Check + Check.refresh()"),
    (check + format + check, "Check + Format + Check.refresh()"),
    ((check + format) & (format + check), "Format"),
    (timed & check, "deadline"),
    (timed & check.within(1000), "deadline"),
    (timed & timed.within(2000), "deadline"),
  ]
  for (invalid, expected) in cases {
    let plan = peer & invalid
    let diagnostic = invalid_plan_message(() => ignore(plan.inspect()))
    assert_eq(invalid_plan_message(() => ignore(plan.preview())), diagnostic)
    assert_eq(invalid_plan_message(() => plan.run()), diagnostic)
    assert_true(diagnostic.contains(expected), msg=diagnostic)
    assert_true(diagnostic.contains("Check"))
    assert_false(diagnostic.contains(name))
  }
  assert_eq(starts, 0)
  assert_false(@fs.exists(dir + "/" + name))
}

///|
async test "a shared failure cancels duplicate waiters and never retries the step" {
  let mut calls = 0
  let reject = @sh.action(
    "Reject",
    _ => {
      calls += 1
      @async.pause()
      fail("rejected")
    },
    (),
  )
  let failed = try {
    (reject & reject).within(3000).run(jobs=1)
    false
  } catch {
    @sh.ActionFailed("Reject", _) => true
    e => raise e
  }
  assert_true(failed)
  assert_eq(calls, 1)
}

///|
async test "a sequence between parallel groups gates both outputs" {
  let input = @semaphore.Semaphore(1, initial_value=0)
  let mut complete = false
  let b = @sh.task("B", () => input.release())
  let a = @sh.task("A", () => {
    input.acquire()
    @async.pause()
    complete = true
  })
  let c = @sh.task("C", () => assert_true(complete))
  let d = @sh.task("D", () => assert_true(complete))
  let barrier = (a & b) + (c & d)
  assert_true(barrier.inspect().requires(d, a))
  barrier.within(3000).run(jobs=2)
}

///|
async test "a shared failure blocks both dependents once per submission" {
  let mut calls = 0
  let reject = @sh.task("Source", () => {
    calls += 1
    fail("unavailable")
  })
  let target = @sh.task("Output", () => fail("blocked"))
  let plan = (reject + target) & (reject + target.refresh())
  @sh.script(
    sh => {
      for expected in [1, 2] {
        let @sh.Report(report) = sh[plan.within(3000)]
        assert_eq(calls, expected)
        assert_true(
          report.entries().map(e => e.1.outcome)
          is [Failed(ActionError), Skipped, Skipped],
        )
      }
    },
    jobs=1,
    shared=true,
  )
}

///|
async test "one wide submission cannot enqueue all its leaves ahead of a later run" {
  for jobs in [1, 2] {
    let ready = @semaphore.Semaphore(jobs, initial_value=0)
    let release = @semaphore.Semaphore(jobs, initial_value=0)
    let mut starts = 0
    let mut at_small = -1
    let p = @sh.task("Item", () => {
      starts += 1
      if starts <= jobs {
        ready.release()
        release.acquire()
      }
    })
    let wide = @sh.par(Array::makei(64, _ => p.refresh()))
    let small = @sh.task("Small", () => at_small = starts)
    @async.with_timeout(3000, () => {
      @sh.script(
        sh => {
          let Spawn(batch) = sh[wide]
          for _ in 0..<jobs {
            ready.acquire()
          }
          let Spawn(other) = sh[small]
          @async.pause()
          for _ in 0..<jobs {
            release.release()
          }
          other.wait()
          batch.wait()
        },
        jobs~,
        shared=true,
      )
    })
    assert_eq(starts, 64)
    assert_true(
      at_small >= jobs && at_small < starts,
      msg="small started after \{at_small}/64",
    )
  }
}
