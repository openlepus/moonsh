///|
test "narrow terminals clip at grapheme boundaries and count the ellipsis" {
  assert_eq(columns("A·…"), 3)
  assert_eq(columns("│  ├─ └─ ⎿  "), 12)
  assert_eq(columns("○▶✓✗–"), 5)
  assert_eq(columns("e\u0301索引👩‍💻"), 7)
  assert_eq(clip("text", 0), "")
  assert_eq(clip("text", 1), "…")
  assert_eq(clip("text", 3), "te…")
  assert_eq(clip("索引", 2), "…")
  assert_eq(clip("索引", 3), "索…")
  assert_eq(clip("e\u0301xy", 2), "e\u0301…")
  assert_eq(clip("👩‍💻xy", 3), "👩‍💻…")
  assert_eq(clip("👩‍💻xy", 2), "…")
}

///|
test "reassemble graphemes across fragments and reclip after a resize" {
  let tail = LogTail::new()
  tail.append({ stream: Stdout, text: "e", newline: false, })
  let line = tail.lines[0]
  assert_eq(line.visible(4), "e")
  tail.append({ stream: Stdout, text: "\u0301👩‍", newline: false, })
  tail.append({ stream: Stdout, text: "💻\u001b\r", newline: true, })
  assert_eq(line.visible(4), "e\u0301👩‍💻…")
  assert_eq(line.visible(2), "e\u0301…")
  assert_eq(line.visible(5), "e\u0301👩‍💻  ")
  let rows = []
  tail.render(rows, "│  ", 1, 11)
  assert_eq(rows, [tint("90", "│  ⎿  ") + "e\u0301👩‍💻…"])
}

///|
test "a single cluster cannot exhaust the log budget" {
  let tail = LogTail::new()
  tail.append({ stream: Stdout, text: "ok e", newline: false, })
  for _ in 0..<128 {
    tail.append({ stream: Stdout, text: "\u0301".repeat(128), newline: false, })
  }
  assert_eq(tail.lines[0].text, "ok …")
  assert_true(tail.lines[0].clipped)
  tail.append({ stream: Stdout, text: "end", newline: true, })
  tail.append({ stream: Stdout, text: "next", newline: true, })
  assert_eq(tail.lines.map(l => l.text), ["ok …", "next"])
}

///|
test "logical lines stay bounded across independent channel fragments" {
  let tail = LogTail::new()
  tail.append({ stream: Stdout, text: "part", newline: false, })
  tail.append({ stream: Stderr, text: "warn", newline: false, })
  tail.append({ stream: Stdout, text: " two", newline: true, })
  tail.append({ stream: Stdout, text: "", newline: true, })
  tail.append({ stream: Stderr, text: "!", newline: true, })
  assert_eq(tail.count, 3L)
  assert_eq(tail.lines.map(l => l.text), ["part two", "warn!", ""])
  for _ in 0..<60 {
    tail.append({
      stream: Stdout,
      text: "界🌙".repeat(2000),
      newline: false,
    })
  }
  assert_eq(tail.count, 4L)
  let line = tail.lines.last().unwrap()
  assert_true(line.clipped && line.text.length() <= LOG_UNITS)
  assert_true(columns(line.visible(2000)) <= LOG_COLUMNS)
  assert_eq(clip(line.text, 6), "界🌙…")
  for i in 0..<1000 {
    tail.append({ stream: Stderr, text: i.to_string(), newline: true, })
  }
  assert_eq(tail.lines.length(), 10)
  assert_eq(tail.lines[0].text, "990")
  tail.append({ stream: Stdout, text: "end", newline: true, })
  assert_eq(tail.count, 1004L)
  tail.fold()
  assert_true(tail.lines.is_empty() && tail.out is None && tail.err is None)
  assert_eq(tail.count, 1004L)
}

///|
async test "parallel tasks with duplicate labels retain independent tails until both acknowledge" {
  let (left, allow_left) = @process.write_to_process()
  let (right, allow_right) = @process.write_to_process()
  defer left.close()
  defer right.close()
  defer allow_left.close()
  defer allow_right.close()
  let ctx = @sh.context()
  let a = @sh.step(
    "Same",
    ctx
    .command("sh", ["-c", "printf 'old-a\\na2\\na3\\na4\\n'; read ack"])
    .with_context(stdin=Shared(left)),
  )
  let b = @sh.step(
    "Same",
    ctx
    .command("sh", ["-c", "printf 'old-b\\nb2\\nb3\\nb4\\n' >&2; read ack"])
    .with_context(stdin=Shared(right)),
  )
  let frames = []
  let ready = @async.Cond()
  let mut running = None
  let display = Display::new(frame => {
    frames.push(frame)
    if frame.contains("a4") && frame.contains("b4") && running is None {
      running = Some(frame)
      ready.signal()
    }
  })
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        while running is None {
          ready.wait()
        }
        allow_left.write(b"done\n")
        allow_right.write(b"done\n")
      })
      (a & b).run(reporter=run => live_tree(run, tree_rows(run.view()), display))
    })
  })
  let screen = running.unwrap()
  guard screen.split("Same").to_array() is [_, first, second] else {
    fail("Expected a panel for each task")
  }
  assert_true(
    first.contains("a2") && first.contains("a4") && !first.contains("b4"),
  )
  assert_true(
    second.contains("b2") && second.contains("b4") && !second.contains("a4"),
  )
  assert_true(second.contains("stderr"))
  assert_false(screen.contains("old-") || screen.contains("[Same"))
  let last = frames.last().unwrap()
  assert_eq(last.split("\n").count_if(s => s.contains("4 lines of output")), 2)
  assert_false(last.contains("a4") || last.contains("b4"))
  // Folding each three-row tail releases two rows below the new frame.
  assert_true(frames.any(s => s.contains("\n\r\u001b[K\n\r\u001b[K\u001b[2A")))
  assert_false(frames.any(s => s.contains("\u001b[J")))
  assert_eq(display.height, 0)
}

///|
async test "compact view prioritizes failure diagnostics and distributes running rows fairly" {
  let a = @sh.task("A", () => ())
  let b = @sh.task("B", () => ())
  let c = @sh.task("C", () => ())
  let view = (a & b & c).inspect()
  let rows = tree_rows(view)
  let logs = Map([])
  let events : Map[@sh.NodeId, @sh.Progress] = Map([])
  let first = view.node(a).id()
  let second = view.node(b).id()
  let third = view.node(c).id()
  for id in [first, second, third] {
    let log = LogTail::new()
    for _ in 0..<5 {
      log.append({ stream: Stdout, text: "ok", newline: true, })
    }
    logs[id] = log
    events[id] = Started
  }
  let running = panel_heights(rows, logs, events, 4)
  assert_eq([running[first], running[second], running[third]], [2, 1, 1])
  events[first] = Finished(Succeeded)
  events[second] = Finished(Cancelled)
  events[third] = Finished(Failed(ExitCode(9)))
  let tight = panel_heights(rows, logs, events, 2)
  assert_eq(tight.length(), 1)
  assert_eq(tight[third], 2)
  let larger = panel_heights(rows, logs, events, 8)
  assert_eq(larger[second], 3)
  assert_eq(larger[third], 5)
  assert_true(panel_heights(rows, logs, events, 0).is_empty())
  // Dormant and skipped rows never reserve space, even if the same
  // layout is measured with a different set of admitted tasks.
  events.remove(first)
  events[second] = Finished(Skipped)
  assert_eq(panel_heights(rows, logs, events, 12).length(), 1)
}

///|
async test "resizing a live tree clips the log tail without losing the final cancellation" {
  let (input, keep_open) = @process.write_to_process()
  defer input.close()
  defer keep_open.close()
  let cmd = @sh.context()
    .command("sh", ["-c", "printf 'oldest\\nprevious\\nlatest\\n'; read ack"])
    .with_context(stdin=Shared(input))
  let frames = []
  let mut shrinking = false
  let resized = @async.Cond()
  let display = Display::new(frame => {
    frames.push(frame)
    if frame.contains("latest") {
      if frame.contains("oldest") {
        shrinking = true
      } else {
        resized.signal()
      }
    }
  })
  let reporter : @sh.Reporter = run => {
    open_tree(run, display, _ => {
      Some({ height: if shrinking { 5 } else { 12 }, width: 90, })
    })
  }
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        resized.wait()
        group.return_immediately()
      })
      @sh.step("Read", cmd).run(reporter~)
    })
  })
  assert_true(shrinking)
  assert_true(
    frames.any(s => {
      s.contains("previous") && !s.contains("oldest") && s.contains("latest")
    }),
  )
  let last = frames.last().unwrap()
  assert_true(last.contains("latest") && !last.contains("previous"))
  assert_true(last.contains("cancelled") && last.contains("Interrupted"))
  assert_eq(display.height, 0)
  assert_eq(display.active, 0)
}
