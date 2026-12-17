///|
/// Stream versioned JSON objects to a synchronous, caller-owned destination.
/// `write_line` receives one encoded object without a trailing newline.
/// Append a single LF per call. The first write failure disables this
/// destination across all runs using the reporter and calls `on_error` once.
///
/// Set `logs=true` only for trusted destinations. Child text can contain
/// arbitrary data. Keep unrelated output off the event stream.
///
/// ```mbt check
/// async test {
///   let records = []
///   let errors = []
///   let events = @jsonl.reporter(line => records.push(line), on_error=err => {
///     errors.push(err)
///   })
///   @sh.task("Collect", () => ()).run(reporter=events)
///   assert_eq(records.length(), 4)
///   assert_true(errors.is_empty())
/// }
/// ```
pub fn reporter(
  write_line : (String) -> Unit raise,
  logs~ : Bool = false,
  on_error~ : (Error) -> Unit,
) -> @sh.Reporter {
  let mut broken = false
  fn send(fields : Map[String, Json]) -> Unit {
    guard !broken else { return }
    write_line(Json::object(fields).stringify()) catch {
      error => {
        broken = true
        on_error(error)
      }
    }
  }
  run => {
    let id = Show::to_string(run.id())
    let opening = event(id, "run_started")
    opening["total"] = Json(run.view().nodes().length())
    opening["jobs"] = Json(run.jobs())
    send(opening)
    let output : async (@sh.NodeRef, @sh.Output) -> Unit noraise = (node, line) => {
      let kind = match line.stream {
        Stdout => "stdout"
        Stderr => "stderr"
      }
      let fields = event(id, kind)
      fields["node_id"] = Json(Show::to_string(node.id()))
      fields["text"] = Json(line.text)
      fields["newline"] = Json(line.newline)
      send(fields)
    }
    let on_output = if logs { Some(output) } else { None }
    @sh.listener(
      on_output?,
      on_progress=(node, progress) => {
        match progress {
          Started => send(task_event(id, "started", node))
          Finished(outcome) =>
            send(terminal(id, node, outcome, run.elapsed_ms(node)))
        }
      },
      on_report=report => {
        for (node, result) in report.entries() {
          if result.outcome is Skipped {
            send(terminal(id, node, result.outcome, result.duration_ms))
          }
        }
        send(finished(id, report.cause()))
      },
    )
  }
}
