# Follow a failed task from an agent

[Moonsh guide](../../README.mbt.md) · [JSON Lines protocol](../../jsonl/README.md) · [Source](main.mbt)

An indexing job counts search terms, checks that they are sorted and unique, then computes a digest. An agent can discover which task stopped the run, read that task's diagnostics and see which work the scheduler skipped.

Run from the repository root on Linux with stable MoonBit, GNU coreutils and jq. The example opts into child output with `logs=true`.

```sh
moon run --deny-warn examples/agent_events | jq --unbuffered -c .
```

## Find the failure

Introduce a duplicate term. The producer exits with status 1 after writing the final record. Human diagnostics go to stderr.

```sh
moon run --deny-warn examples/agent_events -- --fail > _build/agent-fail.jsonl
```

For this single run, read the failed node from `run_finished` and filter stderr by both IDs. An agent can use the same keys while processing overlapping runs.

```sh
events=_build/agent-fail.jsonl
failure=$(jq -c 'select(.event == "run_finished" and .cause == "step_failed")' "$events")
jq -c --argjson failure "$failure" '
  select(.event == "stderr" and
         .run_id == $failure.run_id and
         .node_id == $failure.node_id)
' "$events"
```

```jsonl
{"v":1,"event":"stderr","run_id":"r6","node_id":"n2","text":"sort: -:2: disorder: apple","newline":true}
```

The IDs can vary. The matching `finished` record has exit code 1. The digest task is `skipped` with a null duration.

## Keep stdout dedicated to events

```sh
moon run --deny-warn examples/agent_events -- --events-only > _build/agent-events.jsonl
```

This mode uses the reporter's default lifecycle selection and redirects each command's stdout to stderr. The event file contains eight records. The CLI uses one asynchronous writer and a bounded queue for its small, fixed input. It drains the queue before returning the task error, so a consumer can still read `run_finished`.

```moonbit nocheck
///|
async fn workflow(sh : @sh.Shell, logs~ : Bool, duplicate~ : Bool) -> Unit {
  let terms = if duplicate { "apple\napple\n" } else { "apple\npear\n" }
  fn step(label : String, cmd : @process.Cmd) -> @sh.Plan {
    // Reserve stdout for the agent even when command logs are disabled.
    @sh.step(label, if logs { cmd } else { cmd.with_context(stdout=Stderr) })
  }
  let count = step("Count terms", sh <+ "printf %s \{terms} | wc -l")
  let check = step("Check order", sh <+ "printf %s \{terms} | sort -cu")
  let digest = step("Index digest", sh <+ "printf %s \{terms} | sha256sum")
  let @sh.Report(report) = sh[count + check + digest]
  if report.cause() is Some(StepFailed(node)) {
    eprintln(
      "Failed task \{node.label()} (run \{report.id()}, node \{node.id()})",
    )
  }
  report.check()
}
```

The workflow reads the typed result through `Report`. The application can use the public label and IDs in its own diagnostics. Calling `report.check()` propagates the original task failure to the CLI.
