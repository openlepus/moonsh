///|
const RUNNING_LINES = 3

///|
const FAILURE_LINES = 10

///|
/// Bound the retained prefix even for a process that never writes an LF.
const LOG_COLUMNS = 512

///|
priv struct LogLine {
  stream : @sh.OutputStream
  mut text : String
  mut clipped : Bool
}

///|
/// A channel can have one unfinished line, even while the other channel
/// writes complete lines. Keep display order by first fragment.
priv struct LogTail {
  lines : Array[LogLine]
  mut count : Int64
  mut out : LogLine?
  mut err : LogLine?
}

///|
fn LogTail::new() -> LogTail {
  { lines: [], count: 0L, out: None, err: None, }
}

///|
/// Use the same conservative width estimate as the task labels. Iterating
/// scalar values keeps a surrogate pair intact at the cut.
fn clip(text : String, width : Int32) -> String {
  if columns(text) <= width {
    return text
  }
  let out = StringBuilder()
  let mut remaining = width - 2
  for ch in text {
    remaining -= if ch.is_ascii() { 1 } else { 2 }
    if remaining < 0 {
      break
    }
    out.write_char(ch)
  }
  out.write_char('…')
  out.to_string()
}

///|
fn LogTail::append(self : LogTail, part : @sh.Output) -> Unit {
  let pending = match part.stream {
    Stdout => self.out
    Stderr => self.err
  }
  let line = match pending {
    Some(line) => line
    None => {
      let line = LogLine::{ stream: part.stream, text: "", clipped: false, }
      if self.lines.length() == FAILURE_LINES {
        ignore(self.lines.remove(0))
      }
      self.lines.push(line)
      self.count += 1
      line
    }
  }
  if !line.clipped {
    let full = line.text + safe_label(part.text)
    line.text = clip(full, LOG_COLUMNS)
    line.clipped = full != line.text
  }
  let next = if part.newline { None } else { Some(line) }
  match part.stream {
    Stdout => self.out = next
    Stderr => self.err = next
  }
}

///|
fn LogTail::fold(self : LogTail) -> Unit {
  self.lines.clear()
  self.out = None
  self.err = None
}

///|
/// Reserve the entire plan first. Give each task in the same priority
/// group a row before allocating a second row to any of its peers.
fn panel_heights(
  rows : Array[TreeRow],
  logs : Map[@sh.NodeId, LogTail],
  events : Map[@sh.NodeId, @sh.Progress],
  room : Int32,
) -> Map[@sh.NodeId, Int32] {
  let heights = Map([])
  if logs.is_empty() || room <= 0 {
    return heights
  }
  let groups : Array[Array[(@sh.NodeId, Int32)]] = [[], [], []]
  for row in rows {
    guard row.indent is Some(_) &&
      row.node is Some(node) &&
      logs.get(node.id()) is Some(log) else {
      continue
    }
    let id = node.id()
    match events.get(id) {
      Some(Finished(Failed(_))) => groups[0].push((id, log.lines.length()))
      Some(Started | Finished(Cancelled)) =>
        groups[1].push((id, log.lines.length().min(RUNNING_LINES)))
      Some(Finished(Succeeded)) => groups[2].push((id, 1))
      _ => ()
    }
  }
  let mut available = room
  for group in groups {
    for level in 1..<=FAILURE_LINES {
      let before = available
      for (id, limit) in group {
        if available <= 0 {
          return heights
        }
        if level <= limit {
          heights[id] = level
          available -= 1
        }
      }
      if before == available {
        break
      }
    }
  }
  heights
}

///|
fn LogTail::render(
  self : LogTail,
  lines : Array[String],
  indent : String,
  height : Int32,
  width : Int32,
) -> Unit {
  let lead = tint("90", indent + "⎿  ")
  if self.lines.is_empty() {
    let summary = if self.count == 1L {
      "1 line of output"
    } else {
      "\{self.count} lines of output"
    }
    lines.push(lead + tint("90", summary))
    return
  }
  let remaining = width - columns(indent) - 5
  for i in 0..<height {
    let line = self.lines[self.lines.length() - height + i]
    let prefix = if i > 0 {
      tint("90", indent + "   ")
    } else if self.count > height.to_int64() {
      tint("90", indent + "…  ")
    } else {
      lead
    }
    let body = match line.stream {
      Stdout => clip(line.text, remaining)
      Stderr => tint("33", "stderr ") + clip(line.text, remaining - 7)
    }
    lines.push(prefix + body)
  }
}
