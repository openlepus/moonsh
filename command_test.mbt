///|
async test "interpolated arguments preserve empty strings, whitespace and shell characters" {
  let sh = @sh.context()
  let args = ["", "two words", "|", "*", "a\nb", "引号", "x; y"]
  let format = "[%s]"
  let cmd : @process.Cmd = sh <+ "printf \{format} \{args}"
  args[0] = "changed"
  assert_eq(@sh.text[cmd], "[][two words][|][*][a\nb][引号][x; y]")
  let empty : Array[String] = []
  assert_eq(@sh.text[sh <+ "printf \{format} \{empty} end"], "[end]")
  let name = "x | y"
  let count = 2
  assert_eq(
    @sh.text[sh <+ "printf %s out/\{name}-\{count}.o | cat"],
    "out/x | y-2.o",
  )
}

///|
test "reject invalid syntax and argument positions when constructing a command" {
  let sh = @sh.context()
  let exe = "printf"
  let args = ["a", "b"]
  let nul = "bad\u0000argument"
  let invalid : Array[() -> @process.Cmd raise] = [
    () => sh <+ "",
    () => sh <+ "printf hello > output",
    () => sh <+ "echo 'quoted'",
    () => sh <+ "true && false",
    () => sh <+ "true |",
    () => sh <+ "| cat",
    () => sh <+ "\{exe} hello",
    () => sh <+ "printf %s prefix\{args}",
    () => sh <+ "printf %s \{args}suffix",
    () => sh <+ "printf %s \{nul}",
    () => sh.command("", []),
    () => sh.command(exe, [nul]),
  ]
  for build in invalid {
    let rejected = try {
      build() |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
  let valid : @process.Cmd = sh <+ "true"
  ignore(valid)
}

///|
async test "program paths and argv bypass template parsing" {
  let dir = @fs.tmpdir(prefix="moonsh-argv")
  defer @fs.remove(dir, recursive=true)
  // Multi-call coreutils dispatch by basename. Exercise special characters
  // in the directory and keep the executable's name intact.
  let folder = dir + "/program | *"
  @fs.mkdir(folder)
  let program = folder + "/printf"
  @fs.symlink(target="/usr/bin/printf", program)
  let sh = @sh.context().at(dir)
  let cmd = sh.command(program, ["[%s]", "hello world", "a|b", ""])
  assert_eq(@sh.text[cmd], "[hello world][a|b][]")
}

///|
async test "derived environments override and unset variables without mutating the parent" {
  let parent = @sh.context().env({
    "MOONSH_KEEP": "kept",
    "MOONSH_OLD": "parent",
  })
  let child = parent.env(
    { "MOONSH_KEEP": "updated", "MOONSH_OLD": "removed" },
    unset=["MOONSH_OLD"],
  )
  assert_eq(@sh.line[child <+ "printenv MOONSH_KEEP"], "updated")
  assert_false(@sh.ok[child <+ "printenv MOONSH_OLD"])
  assert_eq(@sh.line[parent <+ "printenv MOONSH_OLD"], "parent")
  assert_eq(@sh.line[parent <+ "printenv MOONSH_KEEP"], "kept")
}

///|
async test "ok converts rejected exits to false and propagates launch errors" {
  let dir = @fs.tmpdir(prefix="moonsh-probe")
  defer @fs.remove(dir, recursive=true)
  let sh = @sh.context().at(dir)
  assert_false(@sh.ok[sh <+ "false"])
  let missing = try {
    @sh.ok[sh.command(dir + "/missing", [])] |> ignore
    false
  } catch {
    @os_error.OsError(NotFound, ..) => true
    err => raise err
  }
  assert_true(missing)
}

///|
async test "a scoped task runs once, a command description can run again" {
  let dir = @fs.tmpdir(prefix="moonsh-task")
  defer @fs.remove(dir, recursive=true)
  let sh = @sh.context().at(dir)
  let create : @process.Cmd = sh <+ "touch artifact"
  let mut saved = None
  @sh.scope(start => {
    saved = Some(start)
    let build = start[create]
    let label = start.capture(sh <+ "printf ready")
    @sh.Await[build]
    assert_eq(@sh.Await[label], "ready")
    @fs.remove(dir + "/artifact")
    @sh.Await[build]
    assert_false(@fs.exists(dir + "/artifact"))
  })
  let closed = try {
    saved.unwrap()[create] |> ignore
    false
  } catch {
    @sh.ScopeClosed => true
    err => raise err
  }
  assert_true(closed)
  @sh.run[create]
  assert_true(@fs.exists(dir + "/artifact"))
}

///|
async test "parallel waits for all producers and serial skips dependents after a failure" {
  let dir = @fs.tmpdir(prefix="moonsh-steps")
  defer @fs.remove(dir, recursive=true)
  let sh = @sh.context().at(dir)
  @sh.parallel([sh <+ "touch one", sh <+ "touch two"], jobs=2)
  assert_true(@fs.exists(dir + "/one"))
  assert_true(@fs.exists(dir + "/two"))
  let status = try {
    @sh.serial([sh <+ "touch three", sh <+ "false", sh <+ "touch four"])
    0
  } catch {
    @process.CommandFailed(code, ..) => code
    err => raise err
  }
  assert_eq(status, 1)
  assert_true(@fs.exists(dir + "/three"))
  assert_false(@fs.exists(dir + "/four"))
}
