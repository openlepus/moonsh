///|
/// A single stdout cursor can host only one live display. Concurrent
/// submissions stay independent and switch to append-only lines until
/// all writers have finished.
priv struct Display {
  write : (String) -> Unit
  mut active : Int32
  mut live : Bool
}

///|
fn Display::new(write : (String) -> Unit) -> Display {
  { write, active: 0, live: false, }
}

///|
let stdout : Display = Display::new(println)

///|
/// Print append-only progress and a final report to stdout. The counter
/// tracks completed invocations out of the plan's distinct execution nodes.
/// Skipped nodes appear only in the final report.
pub let plain : @sh.Reporter = run => stdout.plain(run)

///|
fn Display::plain(self : Display, run : @sh.RunInfo) -> @sh.Listener {
  self.active += 1
  self.live = false
  let total = run.view().nodes().length()
  let mut finished = 0
  @sh.listener(
    on_progress=(node, event) => {
      if event is Finished(_) {
        finished += 1
      }
      (self.write)(progress_line(run, node, event, finished, total))
    },
    on_report=report => {
      self.active -= 1
      (self.write)(report_text(report))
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
  for (node, outcome) in report.entries() {
    let elapsed = time_suffix(report.duration_ms(node))
    lines.push("  \{safe_label(node.label())}: \{outcome}\{elapsed}")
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
