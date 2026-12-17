///|
/// Encode the public fields explicitly. In particular, a report can retain
/// a private action exception that must never cross this boundary.
fn event(run : String, kind : String) -> Map[String, Json] {
  { "v": 1, "event": Json(kind), "run_id": Json(run) }
}

///|
fn task_event(
  run : String,
  kind : String,
  node : @sh.NodeRef,
) -> Map[String, Json] {
  let fields = event(run, kind)
  fields["node_id"] = Json(Show::to_string(node.id()))
  fields["label"] = Json(node.label())
  fields
}

///|
fn terminal(
  run : String,
  node : @sh.NodeRef,
  outcome : @sh.Outcome,
  duration : Int64?,
) -> Map[String, Json] {
  let kind = if outcome is Skipped { "skipped" } else { "finished" }
  let fields = task_event(run, kind, node)
  // Int64's default ToJson representation is a string. Durations are
  // integer milliseconds in the protocol, including a genuine zero.
  fields["duration_ms"] = match duration {
    Some(ms) => Json::number(ms.to_double(), repr=ms.to_string())
    None => Json::null()
  }
  match outcome {
    Succeeded => fields["outcome"] = "succeeded"
    Skipped => fields["outcome"] = "skipped"
    Cancelled => fields["outcome"] = "cancelled"
    Failed(reason) => {
      fields["outcome"] = "failed"
      match reason {
        ExitCode(code) => {
          fields["reason"] = "exit_code"
          fields["exit_code"] = Json(code)
        }
        SystemCode(code) => {
          fields["reason"] = "system_error"
          fields["system_code"] = Json(code)
        }
        ActionError => fields["reason"] = "action_error"
      }
    }
  }
  fields
}

///|
fn finished(run : String, cause : @sh.StopCause?) -> Map[String, Json] {
  let fields = event(run, "run_finished")
  match cause {
    None => {
      fields["outcome"] = "succeeded"
      fields["cause"] = Json::null()
    }
    Some(StepFailed(node)) => {
      fields["outcome"] = "failed"
      fields["cause"] = "step_failed"
      fields["node_id"] = Json(Show::to_string(node.id()))
    }
    Some(DeadlineExceeded(scope)) => {
      fields["outcome"] = "failed"
      fields["cause"] = "deadline_exceeded"
      fields["path"] = Json(scope.path())
      if scope.kind() is Deadline(ms) {
        fields["timeout_ms"] = Json(ms)
      }
    }
    Some(Interrupted) => {
      fields["outcome"] = "interrupted"
      fields["cause"] = "interrupted"
    }
  }
  fields
}
