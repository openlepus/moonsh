///|
using @sh {type Await}

///|
async test "await both running tasks, including empty output and repeated observations" {
  let mut calls = 0
  async fn build() -> Unit {
    @async.pause()
    calls += 1
  }
  @sh.script(sh => {
    let Job(query) = sh <+ "printf hello"
    let Job(empty) = sh <+ "true"
    let Spawn(job) = sh[build]
    let Await(s) = sh[query]
    let Await(nothing) = sh[job]
    let Await(same) = sh[query]
    let Await(blank) = sh[empty]
    let Await(_) = sh[job]
    assert_eq(s, Some("hello"))
    assert_eq(blank, Some(""))
    assert_eq(nothing, None)
    assert_eq(same, s)
    assert_eq(calls, 1)
    let plain : String = @sh.wait(query)
    assert_eq(plain, "hello")
    let done : Unit = job.wait()
    assert_eq(done, ())
  })
}

///|
async test "awaiting work starts it, awaiting its handle only observes it" {
  let mut calls = 0
  async fn build() -> Unit {
    @async.pause()
    calls += 1
  }
  @sh.script(sh => {
    let Step(plan) = sh[build]
    let Await(a) = sh[build]
    let Await(b) = sh[plan]
    assert_eq((a, b), (None, None))
    assert_eq(calls, 2)
    let Spawn(task) = sh[plan]
    let Step(observer) = sh[task]
    assert_eq(observer.preview(), "Await [MoonBit]")
    let @sh.Run = sh[observer + observer.refresh()]
    let Await(_) = sh[task]
    assert_eq(calls, 3)
  })
}

///|
async test "an escaped shell cannot wait again, but a joined handle keeps its value" {
  let mut saved = None
  @sh.script(sh => {
    let Job(query) = sh <+ "printf saved"
    saved = Some((sh, query))
  })
  let (sh, query) = saved.unwrap()
  let rejected = try {
    let Await(_) = sh[query]
    false
  } catch {
    @sh.ScopeClosed => true
    e => raise e
  }
  assert_true(rejected)
  assert_eq(query.wait(), "saved")
}

///|
async test "await a failed query" {
  let failed = try {
    @sh.script(sh => {
      let Job(q) = sh <+ "false"
      let Await(_) = sh[q]
    })
    false
  } catch {
    @process.CommandFailed(1, ..) => true
    e => raise e
  }
  assert_true(failed)
}
