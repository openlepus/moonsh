///|
async test "line removes trailing LF only and preserves whitespace and CR" {
  let sh = @sh.context()
  let input = " a b\nc \r\n\n"
  assert_eq(@sh.line[sh <+ "printf %s \{input}"], " a b\nc \r")
  assert_eq(@sh.capture(sh <+ "printf %s \{input}"), input)
  assert_eq(@sh.line[sh <+ "true"], "")
}

///|
async test "byte limits include UTF-8 continuation bytes and allow exact fits" {
  let sh = @sh.context()
  let input = "中文"
  assert_eq(@sh.capture(sh <+ "true", max_bytes=0), "")
  assert_eq(@sh.capture(sh <+ "printf %s \{input}", max_bytes=6), input)
  let limit = try {
    @sh.capture(sh <+ "printf %s \{input}", max_bytes=5) |> ignore
    -1
  } catch {
    @sh.OutputTooLarge(n) => n
    err => raise err
  }
  assert_eq(limit, 5)
}

///|
async test "line stops an unbounded pipeline without waiting for EOF" {
  let sh = @sh.context()
  let limit = try {
    @async.with_timeout(3000, () => @sh.line[sh <+ "yes | cat"]) |> ignore
    -1
  } catch {
    @sh.OutputTooLarge(n) => n
    err => raise err
  }
  assert_eq(limit, 65536)
}

///|
async test "capture preserves pipeline failures" {
  let sh = @sh.context()
  let code = try {
    @sh.line[sh <+ "false | cat"] |> ignore
    0
  } catch {
    @process.CommandFailed(status, ..) => status
    err => raise err
  }
  assert_eq(code, 1)
}

///|
async test "a command block shares its capture budget across steps" {
  let sh = @sh.context()
  let block : @process.Cmd = sh <+
    $|printf a
    $|printf bc
  assert_eq(@sh.capture(block, max_bytes=3), "abc")
  let limit = try {
    @sh.capture(block, max_bytes=2) |> ignore
    -1
  } catch {
    @sh.OutputTooLarge(n) => n
    err => raise err
  }
  assert_eq(limit, 2)
}
