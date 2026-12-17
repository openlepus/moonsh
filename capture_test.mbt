///|
async test "Line removes trailing LF only and preserves whitespace and CR" {
  let input = " a b\nc \r\n\n"
  @sh.script(sh => {
    let Line(line) = sh <+ "printf %s \{input}"
    let Text(raw) = sh <+ "printf %s \{input}"
    let Line(empty) = sh <+ "true"
    assert_eq(line, " a b\nc \r")
    assert_eq(raw, input)
    assert_eq(empty, "")
  })
}

///|
async test "byte limits include UTF-8 continuation bytes and allow exact fits" {
  let sh = @sh.context()
  let input = "中文"
  assert_eq(@sh.capture(sh <+ "true", max_bytes=0), "")
  assert_eq(@sh.capture(sh <+ "printf %s \{input}", max_bytes=6), input)
  let err = @test.expect_error_async(() => {
    @sh.capture(sh <+ "printf %s \{input}", max_bytes=5)
  })
  assert_true(err is @sh.OutputTooLarge(5))
}

///|
async test "Line stops an unbounded pipeline without waiting for EOF" {
  let err = @test.expect_error_async(() => {
    @async.with_timeout(3000, () => {
      @sh.script(sh => {
        let Line(_) = sh <+ "yes | cat"
      })
    })
  })
  assert_true(err is @sh.OutputTooLarge(65536))
}

///|
async test "capture preserves pipeline failures" {
  let sh = @sh.context()
  let err = @test.expect_error_async(() => @sh.capture(sh <+ "false | cat"))
  assert_true(err is @process.CommandFailed(1, ..))
}

///|
async test "a command block shares its capture budget across steps" {
  let sh = @sh.context()
  let block : @process.Cmd = sh <+
    $|printf a
    $|printf bc
  assert_eq(@sh.capture(block, max_bytes=3), "abc")
  let err = @test.expect_error_async(() => @sh.capture(block, max_bytes=2))
  assert_true(err is @sh.OutputTooLarge(2))
}
