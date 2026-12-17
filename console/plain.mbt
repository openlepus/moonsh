///|
/// A single stdout cursor can host only one live display. Concurrent
/// submissions stay independent and switch to append-only lines until
/// all writers have finished.
priv struct Display {
  write : async (String) -> Unit
  output : async (@sh.OutputStream, String) -> Unit
  lock : @async.Mutex
  pending : @queue.Queue[String]
  mut stdout_failed : Bool
  mut stderr_failed : Bool
  mut active : Int32
  mut overlap : Bool
  mut live : Bool
  mut height : Int32
}

///|
fn Display::new(
  write : async (String) -> Unit,
  output? : async (@sh.OutputStream, String) -> Unit,
) -> Display {
  {
    write,
    output: output.unwrap_or((_, line) => write(line)),
    lock: @async.Mutex(),
    pending: @queue.Queue([]),
    stdout_failed: false,
    stderr_failed: false,
    active: 0,
    overlap: false,
    live: false,
    height: 0,
  }
}

///|
let stdout : Display = Display::new(
  line => @stdio.stdout.text.write("\{line}\n"),
  output=(stream, line) => {
    let target = match stream {
      Stdout => @stdio.stdout
      Stderr => @stdio.stderr
    }
    target.text.write("\{line}\n")
  },
)

///|
/// Once runs overlap, keep their IDs and append-only mode until the
/// last of those runs releases the display.
fn Display::begin(self : Display, run : @sh.RunInfo, live~ : Bool) -> Unit {
  run.on_flush(() => self.drain())
  if self.active == 0 {
    self.stdout_failed = false
    self.stderr_failed = false
    self.overlap = false
  } else {
    self.overlap = true
  }
  self.active += 1
  self.live = live && !self.overlap
}

///|
/// Rewind only our own rows. The next log line can wrap naturally, leaving
/// the cursor at the new origin for the next frame.
fn Display::erase(self : Display) -> String {
  guard self.height > 0 else { return "" }
  let height = self.height
  self.height = 0
  // Clearing from the top left to the end of the display can push a
  // full copy into tmux scrollback. Erase our rows individually instead.
  "\u001b[1A\r\u001b[K".repeat(height)
}

///|
/// Progress and summaries are formatted synchronously. Write them at the
/// next notification boundary, sharing the lock with streamed commands.
fn Display::line(self : Display, text : String) -> Unit {
  if !self.stdout_failed {
    self.pending.push(self.erase() + text)
  }
}

///|
async fn Display::drain(self : Display) -> Unit noraise {
  guard !self.pending.is_empty() else { return }
  self.lock.acquire()
  defer self.lock.release()
  // Retry interrupted progress with the final report. If that last write
  // also times out, never replay it on a subsequent submission.
  errdefer (if self.active == 0 { self.pending.clear() })
  while self.pending.peek() is Some(line) {
    (self.write)(line) catch {
      _ => {
        self.pending.clear()
        self.live = false
        self.stdout_failed = true
        eprintln("Moonsh could not write console output")
        return
      }
    }
    ignore(self.pending.pop())
  }
}

///|
/// Cache sanitized labels once per run. Disambiguate even labels which
/// differ only in terminal control characters.
fn log_writer(
  display : Display,
  run : @sh.RunInfo,
) -> async (@sh.NodeRef, @sh.Output) -> Unit noraise {
  let labels : Map[@sh.NodeId, String] = Map([])
  let seen : Set[String] = Set([])
  let duplicates : Set[String] = Set([])
  for node in run.view().nodes() {
    let name = safe_label(node.label())
    if !seen.insert_and_check(name) {
      duplicates.insert(name)
    }
    labels[node.id()] = name
  }
  (node, part) => {
    display.lock.acquire()
    defer display.lock.release()
    let stderr = part.stream is Stderr
    guard !(if stderr { display.stderr_failed } else { display.stdout_failed }) else {
      return
    }
    let label = labels[node.id()]
    let id = if duplicates.contains(label) { " #\{node.id()}" } else { "" }
    let source = if display.overlap { "\{run.id()} " } else { "" }
    let channel = if stderr { " stderr" } else { "" }
    let line = "[\{source}\{label}\{id}\{channel}] \{safe_label(part.text)}"
    (display.output)(part.stream, display.erase() + line) catch {
      _ => {
        display.live = false
        if stderr {
          display.stderr_failed = true
          display.line("Moonsh could not write command stderr")
        } else {
          display.pending.clear()
          display.stdout_failed = true
          eprintln("Moonsh could not write command stdout")
        }
      }
    }
  }
}

///|
/// Print task-labelled stdout and stderr on their respective streams
/// with append-only progress and a final report on stdout. The counter
/// tracks completed invocations out of the plan's distinct execution nodes.
/// Skipped nodes appear only in the final report.
pub let plain : @sh.Reporter = run => stdout.plain(run)

///|
fn Display::plain(self : Display, run : @sh.RunInfo) -> @sh.Listener {
  self.begin(run, live=false)
  let total = run.view().nodes().length()
  let mut finished = 0
  @sh.listener(
    on_output=log_writer(self, run),
    on_progress=(node, event) => {
      if event is Finished(_) {
        finished += 1
      }
      self.line(progress_line(run, node, event, finished, total))
    },
    on_report=report => {
      self.active -= 1
      self.line(report_text(report))
    },
  )
}

///|
fn progress_line(
  run : @sh.RunInfo,
  node : @sh.NodeRef,
  event : @sh.Progress,
  finished : Int32,
  total : Int32,
) -> String {
  let status = match event {
    Started => "running"
    Finished(outcome) => "\{outcome}\{time_suffix(run.elapsed_ms(node))}"
  }
  "[\{finished}/\{total}] \{safe_label(node.label())} · \{status}"
}

///|
/// Format a completed run in plan order, without progress lines or terminal
/// escapes. Only tasks that started have a duration.
pub fn report_text(report : @sh.RunReport) -> String {
  let lines = ["Run report"]
  for (node, result) in report.entries() {
    let elapsed = time_suffix(result.duration_ms)
    lines.push("  \{safe_label(node.label())}: \{result.outcome}\{elapsed}")
  }
  if stop_reason(report) is Some(reason) {
    lines.push(reason)
  }
  lines.join("\n")
}

///|
fn time_suffix(ms : Int64?) -> String {
  match ms {
    Some(ms) => "  \{duration(ms)}"
    None => ""
  }
}

///|
fn duration(ms : Int64) -> String {
  let minutes = (ms / 60000L).to_string().pad_start(2, '0')
  let seconds = (ms / 1000L % 60L).to_string().pad_start(2, '0')
  let fraction = (ms % 1000L).to_string().pad_start(3, '0')
  "\{minutes}:\{seconds}.\{fraction}"
}

///|
fn stop_reason(report : @sh.RunReport) -> String? {
  match report.cause() {
    None => None
    Some(StepFailed(step)) => Some("Stopped by \{safe_label(step.label())}")
    Some(DeadlineExceeded(_)) => Some("Deadline exceeded")
    Some(Interrupted) => Some("Interrupted")
  }
}

///|
/// Keep labels on one line and prevent terminal control sequences and
/// bidirectional overrides from changing the surrounding status text.
fn safe_label(label : String) -> String {
  let out = StringBuilder()
  for ch in label {
    match ch {
      '\u0000'..<='\u001f'
      | '\u007f'..<='\u009f'
      | '\u2028'..<='\u202e'
      | '\u2066'..<='\u2069' => out.write_char(' ')
      _ => out.write_char(ch)
    }
  }
  out.to_string()
}
