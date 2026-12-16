///|
async test "dynamic children snapshot their inputs and share the plan job budget" {
  let mut active = 0
  let mut peak = 0
  let mut calls = 0
  async fn visit() -> Unit {
    active += 1
    defer {
      active -= 1
    }
    peak = peak.max(active)
    @async.pause()
    calls += 1
  }

  @sh.script(
    sh => {
      let Step(one) = sh[visit]
      let children = [one & one, one & one]
      let plan = @sh.par(children)
      children.clear()
      let @sh.Run = sh[plan]
      assert_eq(calls, 4)
      assert_eq(peak, 1)
      let Spawn(job) = sh[plan]
      wait <| job
      assert_eq(calls, 8)
      assert_eq(peak, 1)
      plan.run(jobs=2)
      assert_eq(peak, 2)
      assert_eq(calls, 12)
      assert_eq(active, 0)
    },
    jobs=1,
  )
}

///|
async test "deadlines await cleanup and skip later work" {
  let blocked = @semaphore.Semaphore(1, initial_value=0)
  let mut cancelled = false
  let mut ran = false
  async fn hang() -> Unit {
    defer {
      cancelled = @async.is_being_cancelled()
    }
    blocked.acquire()
  }

  async fn later() -> Unit {
    ran = true
    @async.pause()
  }

  let timed_out = try {
    @sh.script(sh => {
      let Step(a) = sh[hang]
      let Step(b) = sh[later]
      let @sh.Run = sh[a.within(80) + b]
    })
    false
  } catch {
    @core.TimedOut("Function", 80) => true
    e => raise e
  }
  assert_true(timed_out)
  assert_true(cancelled)
  assert_false(ran)
}

///|
async test "labelled scheduler plans round trip and keep the same structure" {
  let ctx = @core.context()
  let a : @core.Plan = ctx["First"] <+ "true"
  let b : @core.Plan = ctx["Second"] <+ "true"
  let plan = a + (b & b)
  assert_eq(plan.preview(), @core.seq([a, @core.par([b, b])]).preview())
  @sh.script(sh => {
    let wrapped = @sh.from_plan(plan)
    assert_eq(wrapped.resolve().preview(), plan.preview())
    let @sh.Run = sh[wrapped]
    let rejected = try {
      ignore(wrapped.within(0))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  })
}

///|
async test "invalid job limits fail before the callback starts" {
  let mut ran = false
  let rejected = try {
    @sh.script(
      _ => {
        ran = true
        @async.pause()
      },
      jobs=0,
    )
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
  assert_false(ran)
}
