///|
async test "a nested plan is inert, redacts interpolations and replays its snapshot" {
  let dir = @fs.tmpdir(prefix="moonsh-plan")
  defer @fs.remove(dir, recursive=true)
  let sh = @sh.context().at(dir).env({ "MOONSH_PRIVATE": "private" })
  let names = ["a b|c", "other"]
  let path = "initial"
  let work = [
    sh["Prepare"] <+ "touch \{path}",
    @sh.par <| [
      sh["First"] <+ "cp \{path} first",
      sh["Second"] <+ "touch \{names}",
    ],
    sh["Verify"] <+
      $|test -f first
      $|test -f \{names[0]}
      ,
  ]
  let plan = @sh.seq(work)
  names[0] = "modified"
  work.clear()
  assert_eq(
    plan.preview(),
    (
      #|sequence
      #|  Prepare
      #|    $ touch <arg>
      #|  parallel
      #|    First
      #|      $ cp <arg> first
      #|    Second
      #|      $ touch <args>
      #|  Verify
      #|    $ test -f first
      #|    $ test -f <arg>
    ),
  )
  assert_false(@fs.exists(dir + "/initial"))
  plan.run(jobs=2)
  assert_true(@fs.exists(dir + "/a b|c"))
  assert_false(@fs.exists(dir + "/modified"))
  @fs.remove(dir + "/first")
  plan.run(jobs=1)
  assert_true(@fs.exists(dir + "/first"))
}

///|
priv struct Count {
  mut active : Int32
  mut peak : Int32
  mut done : Int32
}

///|
async fn observe(c : Count) -> Unit {
  c.active += 1
  defer {
    c.active -= 1
  }
  c.peak = c.peak.max(c.active)
  @async.pause()
  @async.pause()
  c.done += 1
}

///|
async test "all parallel subtrees share one run budget and actions stay lazy" {
  let c = Count::{ active: 0, peak: 0, done: 0, }
  let job = @sh.action("observe", observe, c)
  let pair = @sh.par([job, job.refresh()])
  let plan = @sh.par([pair, pair.refresh(), pair.refresh()])
  assert_true(plan.preview().contains("observe [MoonBit]"))
  assert_eq(c.done, 0)
  plan.run(jobs=2)
  assert_eq(c.done, 6)
  assert_eq(c.active, 0)
  assert_eq(c.peak, 2)
}

///|
async test "a failed pipeline cancels its peers and skips dependent steps" {
  let dir = @fs.tmpdir(prefix="failed-plan")
  defer @fs.remove(dir, recursive=true)
  let sh = @sh.context().at(dir)
  let private_arg = "private"
  // Make the peer cancellable before the failing pipeline can start.
  let ready = @semaphore.Semaphore(1, initial_value=0)
  let blocked = @semaphore.Semaphore(1, initial_value=0)
  let mut cleaned_up = false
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
  let check = @sh.seq([
    @sh.action("Await peer", _ => ready.acquire(), ()),
    sh["Check"] <+ "test -f \{private_arg} | cat",
  ])
  let plan = @sh.seq <| [
    @sh.par([peer, check]),
    sh["Publish"] <+ "touch unexpected",
  ]
  let result = try {
    plan.within(2500).run(jobs=2)
    false
  } catch {
    @sh.Exited("Check", 1) => true
    e => raise e
  }
  assert_true(result)
  assert_true(cleaned_up)
  assert_false(@fs.exists(dir + "/unexpected"))
}

///|
async test "an expired stage reports its name, and a missing binary reports an OS code" {
  let sh = @sh.context()
  let slow : @sh.Plan = sh["Probe"] <+ "sleep 8"
  let timeout = try {
    slow.within(100).run()
    false
  } catch {
    @sh.TimedOut("Probe", 100) => true
    e => raise e
  }
  assert_true(timeout)
  let missing = @sh.step(
    "Compiler",
    sh.command("/unused-path/no-such-moonsh-compiler", []),
  )
  assert_false(missing.preview().contains("unused-path"))
  let os = try {
    missing.run()
    false
  } catch {
    @sh.SystemError("Compiler", _) => true
    e => raise e
  }
  assert_true(os)
}

///|
async test "exit policy belongs to a context and is copied on construction" {
  let sh = @sh.context()
  let codes = [0, 1]
  let probe = sh.accept(codes)
  codes.clear()
  assert_true(@sh.ok(probe <+ "false"))
  assert_false(@sh.ok(sh <+ "false"))
  let plan : @sh.Plan = probe["Expected"] <+ "false"
  plan.run()
}

///|
fn argument(reject : Bool) -> String raise {
  if reject {
    fail("test interpolation")
  }
  "ok"
}

///|
async fn nested(plan : @sh.Plan) -> String {
  plan.preview()
}

///|
async test "fresh inline writers isolate nested expressions and retries at the same site" {
  let sh = @sh.context()
  let word = "word"
  let p : @sh.Plan = sh["Outer"] <+
    "test -n \{nested(sh["Inner"] <+ "printf \{word}")}"
  assert_eq(p.preview(), "Outer\n  $ test -n <arg>")
  p.run()
  let outputs = []
  for reject in [true, false] {
    let step : @sh.Plan = (sh["Retry"] <+ "test -n \{argument(reject)}") catch {
      _ => continue
    }
    outputs.push(step.preview())
    step.run()
  }
  assert_eq(outputs, ["Retry\n  $ test -n <arg>"])
}

///|
async test "an interrupted shared writer cannot join a retry at the same source site" {
  let sh = @sh.context()
  let prefix = "first-"
  let values = []
  for reject in [true, false, false] {
    let value = @sh.capture(sh <+ "printf %s \{prefix}\{argument(reject)}") catch {
      _ => continue
    }
    values.push(value)
  }
  assert_eq(values, ["first-ok"])
  let results = []
  for reject in [true, false, false] {
    let value = @sh.capture(sh <+ "printf %s \{argument(reject)}") catch {
      _ => continue
    }
    results.push(value)
  }
  assert_eq(results, ["ok"])
}

///|
async test "a reused stage discards an interrupted template before accepting another" {
  let dir = @fs.tmpdir(prefix="moonsh-retry")
  defer @fs.remove(dir, recursive=true)
  let writer = @sh.context().at(dir)["write"]
  let interrupted = try {
    let _ : @sh.Plan = writer <+ "touch stale\ntrue \{argument(true)}"
    false
  } catch {
    _ => true
  }
  assert_true(interrupted)
  let rejected = try {
    let _ : @sh.Plan = writer <+ "touch next"
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
  let recovered : @sh.Plan = writer <+ "touch recovered"
  recovered.run()
  assert_true(@fs.exists(dir + "/recovered"))
  assert_false(@fs.exists(dir + "/stale"))
  assert_false(@fs.exists(dir + "/next"))
}

///|
async fn fail_after_yield(events : Array[String]) -> Unit {
  events.push("start")
  @async.pause()
  events.push("failed")
  fail("expected failure")
}

///|
async fn queued(events : Array[String]) -> Unit {
  events.push("unexpected")
  @async.pause()
}

///|
async test "a failed inner group closes the shared gate before waking other groups" {
  let events = []
  let first = @sh.action("first", fail_after_yield, events)
  let other = @sh.action("other", queued, events)
  let plan = @sh.par([@sh.par([first]), @sh.par([other])])
  let rejected = try {
    plan.run(jobs=1)
    false
  } catch {
    @sh.ActionFailed("first", _) => true
    e => raise e
  }
  assert_true(rejected)
  assert_eq(events, ["start", "failed"])
}

///|
async fn yield_once(_ : Unit) -> Unit {
  @async.pause()
}

///|
async test "queued process steps never start after a nested failure or deadline" {
  let dir = @fs.tmpdir(prefix="moonsh-gate")
  defer @fs.remove(dir, recursive=true)
  let sh = @sh.context().at(dir)
  let bad : @sh.Plan = sh["reject"] <+ "false"
  let slow : @sh.Plan = sh["slow"] <+ "sleep 8"
  let next : @sh.Plan = sh["queued"] <+ "touch unexpected"
  for first in [bad, slow.within(80)] {
    // Give the deadline group a chance to enter the queue. Sibling startup
    // order is unspecified, even with a shared limit of one action at a time.
    let other = @sh.seq([@sh.action("Yield", yield_once, ()), next])
    let plan = @sh.par([@sh.par([first]), @sh.par([other])])
    let rejected = try {
      plan.run(jobs=1)
      false
    } catch {
      @sh.Exited("reject", 1) | @sh.TimedOut("slow", 80) => true
      e => raise e
    }
    assert_true(rejected)
    assert_false(@fs.exists(dir + "/unexpected"), msg=first.preview())
  }
}
