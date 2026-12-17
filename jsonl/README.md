# JSON Lines for CI and agents

Import `openlepus/moonsh/jsonl` alongside `openlepus/moonsh` (aliased as `@sh`). The [runnable producer and jq consumer](../examples/agent_events/README.md) show how to associate a diagnostic with a failed task.

```moonbit nocheck
///|
async fn observe(
  plan : @sh.Plan,
  write_line : (String) -> Unit raise,
  on_error : (Error) -> Unit,
) -> Unit {
  let events = @jsonl.reporter(write_line, on_error~)
  plan.run(reporter=events)
}
```

The default stream contains lifecycle events only. Pass `logs=true` to receive child output as well. Each subscriber makes this choice independently. To keep the terminal display and send events to a **separate destination**, import `openlepus/moonsh/console` and use `plan.run(reporter=@sh.reporters([@console.tree, events]))`.

## Delivery

The reporter calls `write_line` synchronously with one JSON object encoded as a string **without a trailing newline**. Write UTF-8 and append one LF per call. The caller owns the destination, buffering, flush and close. Flush each record for live consumers. A redirected native `println` can buffer data. For asynchronous I/O, use a bounded queue, one writer and a final drain before exit, as in the example. Slow synchronous writes can delay scheduling.

Reserve the event destination for this protocol. If stdout carries JSON Lines, keep progress displays, arbitrary MoonBit prints and unobserved child output elsewhere. With logs disabled and no other output listener, child processes keep their usual streams. With logs enabled, Moonsh forwards inherited command output through the listeners. Explicit redirects, captured results and data flowing through a pipeline retain their own destinations.

The first error raised by `write_line` disables that reporter across submissions and reaches `on_error` once. Other reporters and task outcomes are independent. Handle asynchronous writer errors separately. Treat a stream missing `run_finished` as incomplete.

## Version 1

Every object includes integer `v` set to `1`, string `event` and string `run_id`. Multiple runs can interleave. A run ID identifies one submission in this process. Use **(run_id, node_id)** to correlate a task. Both IDs are opaque strings and can recur in separate processes. Duplicate labels are valid. A shared task has one node ID in a run, while `refresh()` creates a distinct node.

| Event | Additional fields | Meaning |
| --- | --- | --- |
| `run_started` | `total`, `jobs` | Count of selected execution nodes and concurrency limit |
| `started` | `node_id`, `label` | The scheduler admitted the task |
| `stdout`, `stderr` | `node_id`, `text`, `newline` | Opt-in fragment from one channel |
| `finished` | `node_id`, `label`, `outcome`, `duration_ms` | `succeeded`, `failed` or `cancelled` with integer milliseconds, including zero |
| `skipped` | `node_id`, `label`, `outcome`, `duration_ms` | `skipped` with null duration |
| `run_finished` | `outcome`, `cause` | Final result after cleanup |

Each started task has exactly one finish. After active tasks settle, each selected task that never started receives a `skipped` record in plan order. Omitted tasks have no records. Invalid submissions produce no events.

A failed task adds a `reason` of `exit_code` with integer `exit_code`, `system_error` with integer `system_code`, or `action_error`. The run ends with one of these combinations.

| Run outcome | Cause | Additional fields |
| --- | --- | --- |
| `succeeded` | `null` | None |
| `failed` | `step_failed` | `node_id` of the failing task |
| `failed` | `deadline_exceeded` | `path` of the deadline scope in the plan and integer `timeout_ms` |
| `interrupted` | `interrupted` | None |

```jsonl
{"v":1,"event":"run_started","run_id":"r2","total":1,"jobs":2}
{"v":1,"event":"started","run_id":"r2","node_id":"n1","label":"Validate"}
{"v":1,"event":"stdout","run_id":"r2","node_id":"n1","text":"ready","newline":true}
{"v":1,"event":"finished","run_id":"r2","node_id":"n1","label":"Validate","duration_ms":0,"outcome":"succeeded"}
{"v":1,"event":"run_finished","run_id":"r2","outcome":"succeeded","cause":null}
```

## Command output

Group fragments by `(run_id, node_id, event)` in arrival order. Append `text` and add an LF only when `newline` is true. A blank line has empty text and `newline=true`. Long lines can span records, and a final unterminated fragment has `newline=false`. Moonsh emits flushed lines as it reads them, bounded fragments for long lines and any trailing fragment before `finished`. UTF-8 decoding replaces malformed sequences. Child buffering can delay output, and the two channels can interleave independently.

Treat labels and child text as untrusted data. Parse the outer record once. Keep text that resembles events, terminal controls or agent instructions as data. Lifecycle fields exclude arguments, environment values, captures and private exceptions. Use public task labels and enable logs only for trusted destinations, since commands can print secrets. `RunReport` retains typed outcomes and errors without storing the output stream.
