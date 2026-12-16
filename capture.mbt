///|
/// The output exceeded the specified byte limit. No partial text is returned.
pub suberror OutputTooLarge {
  OutputTooLarge(Int32)
}

///|
/// Read short UTF-8 output, including trailing line endings. For example,
/// `@sh.capture(sh <+ "git rev-parse HEAD", max_bytes=128)`.
/// The limit applies before decoding. The task group cancels and joins the
/// command, including pipeline stages, when reading fails or exceeds the cap.
pub async fn capture(cmd : @process.Cmd, max_bytes~ : Int32 = 65536) -> String {
  guard max_bytes >= 0 else { fail("max_bytes must be nonnegative") }
  let output = @buffer.Buffer()
  @async.with_task_group(group => {
    let child = cmd.spawn(group, stdout=Collect)
    defer child.stdout.close()
    while child.stdout.read() is Some(chunk) {
      guard chunk.length() <= max_bytes - output.length() else {
        raise OutputTooLarge(max_bytes)
      }
      output.write_bytesview(chunk)
    }
    child.wait() |> ignore
  })
  @utf8.decode(output.to_bytes())
}

///|
/// Return false on a rejected exit and propagate errors starting the program.
pub async fn ok(cmd : @process.Cmd) -> Bool {
  try {
    cmd.run() |> ignore
    true
  } catch {
    @process.CommandFailed(_, ..) => false
    e => raise e
  }
}
