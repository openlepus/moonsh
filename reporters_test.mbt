///|
async test "nested listeners receive each event once in order and join refresh before reporting" {
  let events = []
  let live = @semaphore.Semaphore(2, initial_value=0)
  let mut active = 0
  let mut invocations = 0
  fn observer(tag : String) -> @sh.Reporter {
    run => {
      events.push("open " + tag)
      @sh.listener(
        on_progress=(_, event) => {
          let phase = if event is Started { "start" } else { "stop" }
          events.push(phase + " " + tag)
        },
        background=() => {
          active += 1
          defer {
            active -= 1
          }
          live.release()
          @async.Cond().wait()
        },
        on_report=r => {
          if run.id() == r.id() && active == 0 {
            events.push("report " + tag)
          }
        },
      )
    }
  }
  let task = @sh.task("Work", () => {
    invocations += 1
    live.acquire()
    live.acquire()
  })
  let observers = @sh.reporters([
    observer("a"),
    @sh.reporters([]),
    @sh.reporters([observer("b")]),
  ])
  @async.with_timeout(2000, () => {
    (task & task).run(
      jobs=1,
      reporter=observers,
      on_progress=(_, _) => events.push("callback"),
      on_report=_ => events.push("final"),
    )
  })
  assert_eq(invocations, 1)
  assert_eq(events, [
    "open a", "open b", "start a", "start b", "callback", "stop a", "stop b", "callback",
    "report a", "report b", "final",
  ])
}

///|
async test "cancellation in a nested factory only finalizes the open prefix" {
  let events = []
  let elapsed = []
  let work = @sh.task("Never", () => events.push("ran"))
  let started = @semaphore.Semaphore(1, initial_value=0)
  fn opened(name : String) -> @sh.Reporter {
    _ => {
      events.push(name)
      @sh.listener(on_report=r => {
        if r.cause() is Some(Interrupted) {
          events.push("finish " + name)
          elapsed.push(r.elapsed_ms())
        }
      })
    }
  }
  let blocked : @sh.Reporter = _ => {
    defer events.push("cleanup")
    started.release()
    @async.Cond().wait()
    @sh.listener()
  }
  let reporters = @sh.reporters([
    opened("one"),
    @sh.reporters([opened("two"), blocked]),
    opened("never"),
  ])
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      started.acquire()
      @async.sleep(5)
      group.return_immediately()
    })
    work.run(reporter=reporters, on_report=r => {
      events.push("final")
      elapsed.push(r.elapsed_ms())
    })
  })
  guard elapsed is [a, b, c] else { fail("Expected three final callbacks") }
  assert_true(a > 0L && a == b && b == c)
  assert_eq(events, [
    "one", "two", "cleanup", "finish one", "finish two", "final",
  ])
}

///|
async test "a cancelled factory can return a fallback without opening subsequent listeners" {
  let events = []
  @async.with_task_group(group => {
    let fallback : @sh.Reporter = _ => {
      ignore(@async.handle_cancellation(() => group.return_immediately())) catch {
        _ => events.push("unexpected error")
      }
      @sh.listener(on_report=r => {
        if r.cause() is Some(Interrupted) {
          events.push("fallback")
        }
      })
    }
    let reporter = @sh.reporters([
      _ => @sh.listener(on_report=_ => events.push("first")),
      @sh.reporters([fallback]),
      _ => {
        events.push("unexpected")
        @sh.listener()
      },
    ])
    @sh.task("Never", () => events.push("ran")).run(reporter~)
  })
  assert_eq(events, ["first", "fallback"])
}

///|
async test "composed output is opt-in and each subscriber sees the same terminal fragment" {
  let logs = []
  let counter = []
  let log : @sh.Reporter = run => {
    @sh.listener(on_output=(node, event) => {
      logs.push((run.id(), node.id(), event.text, event.newline))
    })
  }
  let count : @sh.Reporter = _ => {
    @sh.listener(on_progress=(_, event) => counter.push(event))
  }
  let reporter = @sh.reporters([log, @sh.reporters([count, log])])
  let cmd : @sh.Plan = @sh.context()["Check"] <+ "printf hello"
  cmd.run(reporter~)
  guard logs is [a, b] else { fail("Expected two subscribers") }
  assert_true(a == b && a.2 == "hello" && !a.3)
  assert_true(counter is [Started, Finished(Succeeded)])
}
