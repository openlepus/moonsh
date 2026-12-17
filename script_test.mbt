///|
using @sh {
  type Cmd,
  type Step,
  type Line,
  type Text,
  type Run,
  type Job,
  type Spawn,
}

///|
/// A synchronous helper can assemble named stages on the script receiver.
fn check_copy(sh : @sh.Shell, path : String) -> @sh.Plan raise {
  sh.stage("Check") <+ "test -f \{path}"
}

///|
async fn exercise_modes(sh : @sh.Shell) -> Unit {
  let path = "with spaces | *"
  let Cmd(create) = sh <+ "touch input"
  let Step(copy) = sh <+ "cp input \{path}"
  let plan = @sh.seq([copy, check_copy(sh, path)])
  assert_true(plan.preview().contains("cp input <arg>"))
  assert_false(@sh.ok(sh <+ "test -f input"))
  assert_false(@sh.ok(sh <+ "test -f \{path}"))

  let @sh.Run = sh <+ "touch ready"
  let _ : Run = sh <+ "test -f ready"
  let Spawn(build) = sh <+ "touch artifact"
  let Job(query) = sh <+ "printenv MOONSH_VALUE"
  create.run() |> ignore
  plan.run()
  let Line(value) = sh <+ "printenv MOONSH_VALUE"
  let Text(raw) = sh <+ "printf %s \{value}"
  assert_eq(raw, "hello world")
  assert_eq(@sh.wait(query), "hello world\n")
  @sh.wait(build)
  let @sh.Run = sh <+ "test -f artifact"
  let probe = sh.accept([0, 1])
  let @sh.Run = probe <+ "false"
  assert_false(@sh.ok(sh.command("false", [])))
}

///|
async test "one receiver supports all seven bindings with derived settings" {
  let dir = @fs.tmpdir(prefix="moonsh-modes")
  defer @fs.remove(dir, recursive=true)
  @sh.script(sh => {
    exercise_modes(sh.at(dir).env({ "MOONSH_VALUE": "hello world" }))
  })
  assert_true(@fs.exists(dir + "/with spaces | *"))
}

///|
async fn rejected_block(sh : @sh.Shell) -> Unit {
  let @sh.Run = sh <+
    $|touch before
    $|false
    $|touch after
}

///|
async test "Run waits in order and preserves the first failing exit code" {
  let dir = @fs.tmpdir(prefix="moonsh-block")
  defer @fs.remove(dir, recursive=true)
  let err = @test.expect_error_async(() => {
    @sh.script(rejected_block, ctx=@sh.context().at(dir))
  })
  assert_true(err is @process.CommandFailed(1, ..))
  assert_true(@fs.exists(dir + "/before"))
  assert_false(@fs.exists(dir + "/after"))
}

///|
async test "a discarded Job still propagates failure through the scope" {
  let err = @test.expect_error_async(() => {
    @sh.script(sh => {
      let Job(_) = sh <+ "false"
    })
  })
  assert_true(err is @process.CommandFailed(1, ..))
}

///|
async test "unfinished output on a derived receiver fails without starting a process" {
  let dir = @fs.tmpdir(prefix="moonsh-discard")
  defer @fs.remove(dir, recursive=true)
  let err = @test.expect_error_async(() => {
    @sh.script(sh => {
      let _ : Unit = sh.at(dir) <+ "touch unexpected"
    })
  })
  assert_true(
    err is Failure(msg) && msg.has_suffix("Unfinished script command"),
  )
  assert_false(@fs.exists(dir + "/unexpected"))
}

///|
async test "a command can escape the callback while the script cannot schedule more jobs" {
  let mut receiver = None
  let mut command = None
  @sh.script(sh => {
    receiver = Some(sh.env({}))
    let Cmd(cmd) = sh <+ "printf ok"
    command = Some(cmd)
  })
  assert_eq(@sh.capture(command.unwrap()), "ok")
  let sh = receiver.unwrap()
  let err = @test.expect_error_async(() => {
    let Job(_) = sh <+ "true"
  })
  assert_true(err is @sh.ScopeClosed)
}
