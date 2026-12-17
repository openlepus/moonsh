///|
/// A redirected stdout, a non-interactive session or a narrow terminal
/// gets append-only output. The probes run only for an explicit execution.
async fn interactive(
  sh : @sh.Shell,
  term~ : String? = @env.get_env_var("TERM"),
) -> Bool {
  guard term is Some(value) && value != "dumb" else { return false }
  try {
    guard @sh.ok(sh.command("test", ["-t", "1"])) else { return false }
    let size = @process.run("stty", ["size"], stdout=Collect, stderr=Discard)
    fits_tree(size.stdout_text())
  } catch {
    _ => false
  }
}

///|
fn fits_tree(size : String) -> Bool {
  guard size.trim().split_once(" ") is Some((rows, cols)) else { return false }
  try @string.parse_int(rows) >= 12 && @string.parse_int(cols) >= 72 catch {
    _ => false
  }
}

///|
priv enum Timing {
  Running(Int32)
  Done(@sh.Outcome, Int32)
}

///|
fn duration(ms : Int32) -> String {
  let minutes = (ms / 60000).to_string().pad_start(2, '0')
  let seconds = (ms / 1000 % 60).to_string().pad_start(2, '0')
  let fraction = (ms % 1000).to_string().pad_start(3, '0')
  "\{minutes}:\{seconds}.\{fraction}"
}

///|
/// Time starts on admission, not when the plan is submitted. Keep just
/// the elapsed duration at completion so later ticks cannot change it.
fn update(
  times : Map[@sh.NodeId, Timing],
  node : @sh.NodeRef,
  event : @sh.Progress,
  now : Int32,
) -> Unit {
  match event {
    Started => times[node.id()] = Running(now)
    Finished(outcome) =>
      if times.get(node.id()) is Some(Running(start)) {
        times[node.id()] = Done(outcome, now - start)
      }
  }
}

///|
fn tint(color : String, text : String) -> String {
  "\u001b[\{color}m\{text}\u001b[0m"
}

///|
fn task_line(
  label : String,
  time : Timing?,
  now : Int32,
  finished : Bool,
) -> String {
  match time {
    None if finished => tint("33", "– \{label}  --:--.---   skipped")
    None => tint("90", "○ \{label}  --:--.---   waiting")
    Some(Running(start)) =>
      tint("1;36", "▶ \{label}  \{duration(now - start)}   running")
    Some(Done(outcome, elapsed)) => {
      let (mark, color) = match outcome {
        Succeeded => ("✓", "32")
        Failed(_) => ("✗", "1;31")
        Cancelled | Skipped => ("–", "33")
      }
      tint(color, mark) +
      " \{label}  \{duration(elapsed)}   " +
      tint(color, Show::to_string(outcome))
    }
  }
}

///|
/// Flatten adjacent groups of the same kind for display only.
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
priv enum Frame {
  Preview
  Active(Map[@sh.NodeId, Timing], Int32, @sh.RunReport?)
}

///|
fn tree(root : @sh.Occurrence, mode : String, frame : Frame) -> Array[String] {
  let heading = match frame {
    Preview => "Plan"
    Active(_, _, None) => "Running"
    Active(_, _, Some(_)) => "Run report"
  }
  fn style(code : String, text : String) -> String {
    if frame is Preview {
      text
    } else {
      tint(code, text)
    }
  }
  let rows = [
    style("1", "\{heading}  ·  \{mode}") + style("90", "   jobs=\{JOBS}"),
  ]
  fn visit(item : @sh.Occurrence, indent : String, last : Bool) -> Unit {
    let prefix = indent + (if last { "└─ " } else { "├─ " })
    let label = match item.kind() {
      Parallel => "Parallel"
      Sequence => "Sequence"
      Deadline(ms) => "Deadline \{ms} ms"
      Command | Action => {
        let node = item.node().unwrap()
        let text = match frame {
          Preview => node.label()
          Active(times, now, report) =>
            task_line(
              node.label().pad_end(32 - prefix.length(), ' '),
              times.get(node.id()),
              now,
              report is Some(_),
            )
        }
        rows.push(style("90", prefix) + text)
        return
      }
    }
    rows.push(style("90", prefix) + style("1", label))
    let children = branches(item)
    for i, child in children {
      visit(
        child,
        indent + (if last { "   " } else { "│  " }),
        i == children.length() - 1,
      )
    }
  }
  visit(root, "", true)
  if frame is Active(_, _, Some(result)) && stop_reason(result) is Some(reason) {
    rows.push(tint("1;31", reason))
  }
  rows
}

///|
async fn run_live(plan : Plan, view : @sh.PlanView, mode : String) -> Unit {
  let times = Map([])
  let origin = @bench.monotonic_clock_start()
  fn now() -> Int32 {
    (@bench.monotonic_clock_end(origin) / 1000.0).to_int()
  }
  let mut height = 0
  fn draw(report : @sh.RunReport?) -> Unit {
    let rows = tree(view.root(), mode, Active(times, now(), report))
    let rewind = if height == 0 { "" } else { "\u001b[\{height}A" }
    println(rewind + rows.map(row => "\r\u001b[K" + row).join("\n"))
    height = rows.length()
  }
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true) <| () => {
      while true {
        @async.sleep(33)
        draw(None)
      }
    }
    plan.run(
      jobs=JOBS,
      on_progress=(node, event) => {
        update(times, node, event, now())
        draw(None)
      },
      on_report=report => draw(Some(report)),
    )
  })
}
