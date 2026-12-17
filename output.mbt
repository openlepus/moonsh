///|
/// A line can span many pipe reads. Bound a fragment to 8 KiB plus at most
/// three continuation bytes, so a valid UTF-8 code point stays together.
const LOG_FRAGMENT_BYTES = 8192

///|
async fn drain_output(
  reader : @process.ReadFromProcess,
  stream : OutputStream,
  emit : async (Output) -> Unit noraise,
) -> Unit {
  let pending = @buffer.Buffer()
  async fn flush(newline : Bool) -> Unit noraise {
    let text = @utf8.decode_lossy(pending.to_bytes())
    pending.reset()
    emit({ stream, text, newline, })
  }
  while reader.read() is Some(chunk) {
    for byte in chunk {
      if byte == b'\n' {
        flush(true)
      } else {
        let size = pending.length()
        if size >= LOG_FRAGMENT_BYTES &&
          (size >= LOG_FRAGMENT_BYTES + 3 || (byte & b'\xc0') != b'\x80') {
          flush(false)
        }
        pending.write_byte(byte)
      }
    }
    // A continuously readable pipe must still yield to the other stream,
    // deadlines and other tasks, even with a synchronous output sink.
    @async.pause()
  }
  if !pending.is_empty() {
    flush(false)
  }
}

///|
/// Await the destination directly in each reader. A slow destination applies
/// backpressure through the pipe, with no queue or whole-command capture.
fn output_pipe(
  group : @async.TaskGroup,
  stream : OutputStream,
  emit : async (Output) -> Unit noraise,
) -> @process.SharedProcessOutput raise {
  let (reader, writer) = @process.read_from_process()
  group.spawn_bg(() => {
    defer reader.close()
    drain_output(reader, stream, emit)
  })
  writer
}

///|
/// Core applies these destinations only to inherited channels, preserving
/// nested redirects, pipe payloads and exit-code selection. Close the parent
/// writers when the command settles. Propagating its error inside the group
/// would cancel the readers before they deliver the last diagnostics.
async fn run_streamed(
  cmd : @process.Cmd,
  emit : async (Output) -> Unit noraise,
) -> Unit {
  let mut failure = None
  @async.with_task_group(group => {
    let stdout = output_pipe(group, Stdout, emit)
    defer stdout.close()
    let stderr = output_pipe(group, Stderr, emit)
    defer stderr.close()
    try cmd.run(stdout=Shared(stdout), stderr=Shared(stderr)) |> ignore catch {
      err => failure = Some(err)
    }
  })
  if failure is Some(err) {
    raise err
  }
}
