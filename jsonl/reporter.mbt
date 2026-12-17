///|
/// Stream versioned JSON objects to a synchronous, caller-owned destination.
/// `write_line` receives one encoded object without a trailing newline.
/// Append a single LF per call. The first write failure disables this
/// destination across all runs using the reporter and calls `on_error` once.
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
    @sh.listener(
      on_progress=(node, progress) => {
        match progress {
          Started => send(task_event(id, "started", node))
          Finished(outcome) =>
            send(terminal(id, node, outcome, run.elapsed_ms(node)))
        }
      },
      on_report=report => {
        for (node, outcome) in report.entries() {
          if outcome is Skipped {
            send(terminal(id, node, outcome, None))
          }
        }
        send(finished(id, report.cause()))
      },
    )
  }
}
