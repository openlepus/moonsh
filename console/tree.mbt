///|
/// Keep only public labels and references. Construct the shape once per run.
priv struct TreeRow {
  prefix : String
  label : String
  node : @sh.NodeRef?
}

///|
/// Flatten matching groups for display only. Keep deadlines and each
/// occurrence of a shared node visible at their original positions.
fn branches(parent : @sh.Occurrence) -> Array[@sh.Occurrence] {
  let result = []
  for child in parent.children() {
    match (parent.kind(), child.kind()) {
      (Parallel, Parallel) | (Sequence, Sequence) =>
        result.append(branches(child))
      _ => result.push(child)
    }
  }
  result
}

///|
fn tree_rows(view : @sh.PlanView) -> Array[TreeRow] {
  let rows = []
  fn visit(item : @sh.Occurrence, indent : String, last : Bool) -> Unit {
    let prefix = indent + (if last { "└─ " } else { "├─ " })
    let node = item.node()
    let label = match item.kind() {
      Parallel => "Parallel"
      Sequence => "Sequence"
      Deadline(ms) => "Deadline \{ms} ms"
      Command | Action => safe_label(node.unwrap().label())
    }
    rows.push(TreeRow::{ prefix, label, node, })
    let children = branches(item)
    for i, child in children {
      visit(
        child,
        indent + (if last { "   " } else { "│  " }),
        i == children.length() - 1,
      )
    }
  }
  visit(view.root(), "", true)
  rows
}

///|
/// Return a static, label-only task tree without probing the terminal.
pub fn preview(view : @sh.PlanView) -> String {
  let lines = ["Plan"]
  for row in tree_rows(view) {
    lines.push(row.prefix + row.label)
  }
  lines.join("\n")
}

///|
/// Conservatively allow two columns for non-ASCII code points, including
/// ambiguous-width characters in task labels and branch markers.
fn columns(text : String) -> Int32 {
  let mut width = 0
  for ch in text {
    width += if ch.is_ascii() { 1 } else { 2 }
  }
  width
}

///|
fn label_width(rows : Array[TreeRow]) -> Int32 {
  let mut widest = 0
  for row in rows {
    if row.node is Some(_) {
      widest = widest.max(row.prefix.length() + columns(row.label))
    }
  }
  widest
}

///|
fn fits_tree(rows : Array[TreeRow], size : String) -> Bool {
  guard size.trim().split_once(" ") is Some((height, width)) else {
    return false
  }
  let height = @string.parse_int(height) catch { _ => return false }
  let width = @string.parse_int(width) catch { _ => return false }
  // Keep the title, a possible stop reason and the cursor on screen.
  guard height >= rows.length() + 3 else { return false }
  // Reserve a mark, three spaces, and the longest duration and failure.
  // Leave the terminal's last column unused to avoid a wrapped row.
  let longest_time = duration(9_223_372_036_854_775_807L)
  let longest_error : @sh.Outcome = Failed(SystemCode(-2_147_483_648))
  let extra = 2 +
    3 +
    longest_time.length() +
    Show::to_string(longest_error).length()
  let widest = label_width(rows)
  width >= 40 &&
  rows
  .iter()
  .all(row => {
    let rest = match row.node {
      Some(_) => widest - row.prefix.length() + extra
      None => columns(row.label)
    }
    columns(row.prefix) + rest < width
  })
}

///|
/// Keep these probes out of plan construction and inspection. Core's TTY
/// package is native-only. Check stdout before asking stty for the size.
async fn terminal_size() -> String? {
  let tty = @process.run("/usr/bin/test", ["-t", "1"], stderr=Discard)
  guard tty.exit_code == 0 else { return None }
  let size = @process.run(
    "/usr/bin/stty",
    ["size"],
    stdout=Collect,
    stderr=Discard,
    accepted_exit_code=code => code == 0,
  )
  Some(size.stdout_text())
}

///|
async fn interactive(
  rows : Array[TreeRow],
  term~ : String? = @env.get_env_var("TERM"),
  ci~ : String? = @env.get_env_var("CI"),
  probe~ : async () -> String? = terminal_size,
) -> Bool noraise {
  guard ci is (None | Some("" | "false" | "0")) &&
    term is Some(name) &&
    name != "dumb" &&
    !name.trim().is_empty() else {
    return false
  }
  // A cancelled probe must leave the run cancelled. Finish installing the
  // synchronous Plain listener so it can still print the interrupted report.
  try
    @async.handle_cancellation(probe) is Some(Some(size)) &&
    fits_tree(rows, size)
  catch {
    _ => false
  }
}

///|
fn tint(code : String, text : String) -> String {
  "\u001b[\{code}m\{text}\u001b[0m"
}

///|
fn task_line(label : String, event : @sh.Progress?, elapsed : Int64?) -> String {
  let (mark, color, status) = match event {
    None => ("○", "90", "waiting")
    Some(Started) => ("▶", "1;36", "running")
    Some(Finished(outcome)) => {
      let (mark, color) = match outcome {
        Succeeded => ("✓", "32")
        Failed(_) => ("✗", "1;31")
        Cancelled | Skipped => ("–", "33")
      }
      (mark, color, Show::to_string(outcome))
    }
  }
  let time = elapsed.map(duration).unwrap_or("--:--.---")
  tint(color, "\{mark} \{label} \{time} \{status}")
}

///|
fn live_tree(
  run : @sh.RunInfo,
  rows : Array[TreeRow],
  display : Display,
) -> @sh.Listener {
  guard display.active == 0 else { return display.plain(run) }
  display.active += 1
  display.live = true
  let total = run.view().nodes().length()
  let mut finished = 0
  // Align timers once, keeping the unpadded labels in the plan and preview.
  let widest = label_width(rows)
  let rows = rows.map(row => {
    guard row.node is Some(_) else { return row }
    let padding = widest - row.prefix.length() - columns(row.label)
    { ..row, label: row.label.pad_end(row.label.length() + padding, ' '), }
  })
  let events : Map[@sh.NodeId, @sh.Progress] = Map([])
  let mut height = 0
  fn draw(report : @sh.RunReport?) -> Unit {
    let title = if report is Some(_) { "Run report" } else { "Running" }
    let lines = [tint("1", title) + tint("90", "   jobs=\{run.jobs()}")]
    for row in rows {
      let text = match row.node {
        None => tint("1", row.label)
        Some(node) => {
          let event = match report {
            None => events.get(node.id())
            Some(result) =>
              result.outcome(node).map(outcome => @sh.Finished(outcome))
          }
          task_line(row.label, event, run.elapsed_ms(node))
        }
      }
      lines.push(tint("90", row.prefix) + text)
    }
    if report is Some(result) && stop_reason(result) is Some(reason) {
      lines.push(tint("1;31", reason))
    }
    let rewind = if height == 0 { "" } else { "\u001b[\{height}A" }
    (display.write)(rewind + lines.map(line => "\r\u001b[K" + line).join("\n"))
    height = lines.length()
  }
  @sh.listener(
    on_progress=(node, event) => {
      if event is Finished(_) {
        finished += 1
      }
      if display.live {
        events[node.id()] = event
        draw(None)
      } else {
        (display.write)(progress_line(run, node, event, finished, total))
      }
    },
    on_report=report => {
      display.active -= 1
      if display.live {
        draw(Some(report))
      } else {
        (display.write)(report_text(report))
      }
    },
    background=() => {
      while display.live {
        @async.sleep(33)
        if display.live {
          draw(None)
        }
      }
    },
  )
}

///|
/// Refresh one task tree until cleanup completes. Redirect child output away
/// from the display. In CI or on unsuitable terminals, use plain progress.
pub async fn tree(run : @sh.RunInfo) -> @sh.Listener noraise {
  open_tree(run, stdout, rows => interactive(rows))
}

///|
async fn open_tree(
  run : @sh.RunInfo,
  display : Display,
  can_draw : async (Array[TreeRow]) -> Bool noraise,
) -> @sh.Listener noraise {
  let rows = tree_rows(run.view())
  guard can_draw(rows) else { return display.plain(run) }
  live_tree(run, rows, display)
}
