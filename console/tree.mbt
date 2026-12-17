///|
/// Keep only public labels and references. Construct the shape once per run.
priv struct TreeRow {
  prefix : String
  // Only the first occurrence of a shared task owns a panel.
  indent : String?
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
  let owners : Set[@sh.NodeId] = Set([])
  fn visit(item : @sh.Occurrence, indent : String, last : Bool) -> Unit {
    let prefix = indent + (if last { "└─ " } else { "├─ " })
    let node = item.node()
    let label = match item.kind() {
      Parallel => "Parallel"
      Sequence => "Sequence"
      Deadline(ms) => "Deadline \{ms} ms"
      Command | Action => safe_label(node.unwrap().label())
    }
    let child_indent = indent + (if last { "   " } else { "│  " })
    let panel = if node is Some(task) && owners.insert_and_check(task.id()) {
      Some(child_indent)
    } else {
      None
    }
    rows.push(TreeRow::{ prefix, indent: panel, label, node, })
    let children = branches(item)
    for i, child in children {
      visit(child, child_indent, i == children.length() - 1)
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
priv struct TreeSize {
  height : Int32
  width : Int32
}

///|
fn fits_tree(rows : Array[TreeRow], size : String) -> TreeSize? {
  guard size.trim().split_once(" ") is Some((height, width)) else {
    return None
  }
  let height = @string.parse_int(height) catch { _ => return None }
  let width = @string.parse_int(width) catch { _ => return None }
  // Keep the title, a possible stop reason and the cursor on screen.
  guard height >= rows.length() + 3 else { return None }
  // Reserve a mark, three spaces, and the longest duration and failure.
  // Leave the terminal's last column unused to avoid a wrapped row.
  let longest_time = duration(9_223_372_036_854_775_807L)
  let longest_error : @sh.Outcome = Failed(SystemCode(-2_147_483_648))
  let extra = 2 +
    3 +
    longest_time.length() +
    Show::to_string(longest_error).length()
  let widest = label_width(rows)
  guard width >= 40 &&
    rows
    .iter()
    .all(row => {
      let rest = match row.node {
        Some(_) => widest - row.prefix.length() + extra
        None => columns(row.label)
      }
      columns(row.prefix) + rest < width
    }) else {
    return None
  }
  Some({ height, width, })
}

///|
/// Keep these probes out of plan construction and inspection. Core's TTY
/// package is native-only. Both output channels must point at the same
/// terminal before either may contain cursor movement.
async fn terminal_size() -> String? {
  let tty = @process.run("/usr/bin/test", [
    "-t", "1", "-a", "/proc/self/fd/1", "-ef", "/proc/self/fd/2",
  ])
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
) -> TreeSize? noraise {
  guard ci is (None | Some("" | "false" | "0")) &&
    term is Some(name) &&
    name != "dumb" &&
    !name.trim().is_empty() else {
    return None
  }
  // A cancelled probe must leave the run cancelled. Finish installing the
  // synchronous Plain listener so it can still print the interrupted report.
  let measured = @async.handle_cancellation(probe) catch { _ => None }
  guard measured is Some(Some(size)) else { return None }
  fits_tree(rows, size)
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
  size~ : TreeSize = { height: 24, width: 90, },
  recheck? : async () -> TreeSize? noraise,
) -> @sh.Listener {
  guard display.active == 0 else { return display.plain(run) }
  display.begin(live=true)
  let total = run.view().nodes().length()
  let mut finished = 0
  // Align timers once, keeping the unpadded labels in the plan and preview.
  let widest = label_width(rows)
  let rows = rows.map(row => {
    guard row.node is Some(_) else { return row }
    let padding = widest - row.prefix.length() - columns(row.label)
    { ..row, label: row.label.pad_end(row.label.length() + padding, ' '), }
  })
  let mut viewport = size
  let logs : Map[@sh.NodeId, LogTail] = Map([])
  let plain_output = log_writer(display, run)
  let events : Map[@sh.NodeId, @sh.Progress] = Map([])
  fn draw(report : @sh.RunReport?) -> Unit {
    // Live writes are synchronous. An overlapping console switches the
    // display to Plain before it can start writing to a descriptor.
    let title = if report is Some(_) { "Run report" } else { "Running" }
    let lines = [tint("1", title) + tint("90", "   jobs=\{run.jobs()}")]
    let reason = match report {
      Some(result) => stop_reason(result)
      None => None
    }
    let room = viewport.height -
      rows.length() -
      (if reason is Some(_) { 3 } else { 2 })
    let heights = panel_heights(rows, logs, events, room)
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
      if row.indent is Some(indent) &&
        row.node is Some(node) &&
        heights.get(node.id()) is Some(height) {
        logs[node.id()].render(lines, indent, height, viewport.width)
      }
    }
    if reason is Some(reason) {
      lines.push(tint("1;31", reason))
    }
    let height = display.height
    let rewind = if height == 0 { "" } else { "\u001b[\{height}A" }
    // A resize between probes must not make each new frame wrap onto
    // more rows. Restore automatic wrapping before logs and the prompt.
    lines[0] = "\u001b[?7l" + lines[0]
    let frame = lines.map(line => "\r\u001b[K" + line).join("\n")
    // A folded panel leaves surplus rows. Clear only those rows, then
    // return to the last visible row before println advances the cursor.
    let surplus = height - lines.length()
    let clear = if surplus > 0 {
      "\n\r\u001b[K".repeat(surplus) + "\u001b[\{surplus}A"
    } else {
      ""
    }
    (display.write)(rewind + frame + clear + "\u001b[?7h")
    display.height = if report is None { lines.length() } else { 0 }
  }
  @sh.listener(
    on_output=(node, part) => {
      guard display.live else { return plain_output(node, part) }
      let id = node.id()
      if logs.get(id) is Some(log) {
        log.append(part)
      } else {
        let log = LogTail::new()
        logs[id] = log
        log.append(part)
        // Show the first output promptly. Subsequent bursts share clock
        // refreshes so a noisy process cannot force a redraw per line.
        draw(None)
      }
    },
    on_progress=(node, event) => {
      if event is Finished(_) {
        finished += 1
      }
      if display.live {
        if event is Finished(Succeeded) && logs.get(node.id()) is Some(log) {
          log.fold()
        }
        events[node.id()] = event
        draw(None)
      } else {
        display.line(progress_line(run, node, event, finished, total))
      }
    },
    on_report=report => {
      display.active -= 1
      if display.live {
        draw(Some(report))
        display.live = false
      } else {
        display.line(report_text(report))
      }
    },
    background=() => {
      let mut ticks = 0
      while display.live {
        @async.sleep(33)
        ticks += 1
        // Keep terminal probes off the hot path. After a resize let
        // the first Plain line clear the last live frame, just as a
        // second run entering this display would.
        if ticks == 15 && display.live && recheck is Some(check) {
          ticks = 0
          let measured = check()
          if display.live && !@async.is_being_cancelled() {
            match measured {
              Some(updated) => {
                viewport = updated
                // The terminal may already have scrolled excess rows away.
                display.height = display.height.min(updated.height - 1)
              }
              None => display.live = false
            }
          }
        }
        if display.live {
          draw(None)
        }
      }
    },
  )
}

///|
/// Show recent command output beneath each task. Successful output folds
/// to a count. CI and unsuitable terminals use append-only Plain output.
pub async fn tree(run : @sh.RunInfo) -> @sh.Listener noraise {
  open_tree(run, stdout, rows => interactive(rows))
}

///|
async fn open_tree(
  run : @sh.RunInfo,
  display : Display,
  can_draw : async (Array[TreeRow]) -> TreeSize? noraise,
) -> @sh.Listener noraise {
  let rows = tree_rows(run.view())
  guard can_draw(rows) is Some(size) else { return display.plain(run) }
  live_tree(run, rows, display, size~, recheck=() => can_draw(rows))
}
