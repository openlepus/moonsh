///|
using @sh {type Step, type Spawn, type Line, type Job, type Text, wait}

///|
async test "three inputs share Step, Run and Spawn without flattening arguments" {
  let dir = @fs.tmpdir(prefix="moonsh-dsl")
  defer @fs.remove(dir, recursive=true)
  let file = "a b|c"
  let mut count = 0
  async fn verify() -> Unit {
    assert_true(@fs.exists(dir + "/" + file))
    count += 1
  }

  @sh.script(shell => {
    let sh = shell.at(dir)
    let Step(create) = sh <+ "touch \{file}"
    let Step(check) = sh[verify]
    let Step(probe) = sh <+ "test -f \{file}"
    let plan = create + (check & probe)
    let Step(saved) = sh[plan]
    let tree = saved.preview()
    assert_eq(tree, @sh.seq([create, @sh.par([check, probe])]).preview())
    assert_true(tree.contains("parallel"))
    assert_true(tree.contains("Function [MoonBit]"))
    assert_true(tree.contains("touch <arg>"))
    assert_false(tree.contains(file))
    assert_false(@fs.exists(dir + "/" + file))
    assert_eq(count, 0)

    let @sh.Run = sh[saved]
    assert_eq(count, 1)
    let Spawn(job) = sh[plan]
    wait <| job
    wait <| job
    assert_eq(count, 2)

    let @sh.Run = sh[verify]
    let Spawn(task) = sh[verify]
    wait <| task
    assert_eq(count, 4)
    let Spawn(cmd) = sh <+ "rm -- \{file}"
    wait <| cmd
    assert_false(@fs.exists(dir + "/" + file))
    let @sh.Run = sh <+ "touch \{file}"
  })
  assert_true(@fs.exists(dir + "/" + file))
}

///|
async test "derived settings, command capture and result handles still work" {
  let words = ["two words", "|", ""]
  let format = "[%s]"
  @sh.script(shell => {
    let sh = shell.env({ "MOONSH_ID": "one two" }).accept([0, 1])
    let @sh.Run = sh <+ "false"
    let Job(env) = sh <+ "printenv MOONSH_ID"
    let Line(line) = sh <+ "printf \{format} \{words} | cat"
    let Text(raw) = sh <+ "echo \{line}"
    assert_eq(line, "[two words][|][]")
    assert_eq(raw, line + "\n")
    assert_eq(wait(env), "one two\n")
  })
}

///|
async test "a plan can escape but a derived receiver cannot submit again" {
  let mut saved = None
  let mut receiver = None
  let mut calls = 0
  async fn tick() -> Unit {
    @async.pause()
    calls += 1
  }

  @sh.script(sh => {
    let Step(plan) = sh[tick]
    receiver = Some(sh.env({}))
    saved = Some(plan)
  })
  let plan : @sh.Plan = saved.unwrap()
  plan.run()
  let sh = receiver.unwrap()
  let closed = try {
    let Spawn(_) = sh[plan]
    false
  } catch {
    @core.ScopeClosed => true
    e => raise e
  }
  assert_true(closed)
  assert_eq(calls, 1)
}

///|
async test "command failures short circuit actions and dropped jobs propagate errors" {
  let mut calls = 0
  async fn reject() -> Unit {
    calls += 1
    @async.pause()
    fail("private failure detail")
  }

  let failed = try {
    @sh.script(sh => {
      let Step(stop) = sh <+ "false"
      let Step(next) = sh[reject]
      let @sh.Run = sh[stop + next]
    })
    false
  } catch {
    @core.Exited("Command", 1) => true
    e => raise e
  }
  assert_true(failed)
  assert_eq(calls, 0)
  let joined = try {
    @sh.script(sh => {
      let Spawn(_) = sh[reject]
    })
    false
  } catch {
    @core.ActionFailed("Function", _) => true
    e => raise e
  }
  assert_true(joined)
  assert_eq(calls, 1)
}

///|
async test "a dropped plan can still use its receiver until the last action returns" {
  let gate = @semaphore.Semaphore(1, initial_value=0)
  let mut output = ""
  @sh.script(sh => {
    async fn read() -> Unit {
      gate.acquire()
      let Line(text) = sh <+ "echo ready"
      output = text
    }

    let Spawn(_) = sh[read]
    gate.release()
  })
  assert_eq(output, "ready")
}

///|
async test "discarded fragments inside a late action still fail the scope" {
  let mut wrote = false
  let rejected = try {
    @sh.script(sh => {
      async fn discard() -> Unit {
        @async.pause()
        let _ : Unit = sh <+ "true"
        wrote = true
      }

      let Spawn(_) = sh[discard]
    })
    false
  } catch {
    _ => true
  }
  assert_true(wrote)
  assert_true(rejected)
}
