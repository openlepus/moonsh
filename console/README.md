# Console reporters

Choose output when submitting a plan. The plan can run with either reporter or with no progress output. Both reporters write to stdout and leave child process output under the application's control.

Import the two packages in `moon.pkg`.

```text
import {
  "openlepus/moonsh" @sh,
  "openlepus/moonsh/console",
}

pkgtype(kind: "executable")
```

This `main.mbt` checks two files in a MoonBit module. Both commands are quiet on success.

```moonbit
///|
async fn workflow(sh : @sh.Shell) -> Unit {
  let @sh.Step(manifest) = sh.stage("Module manifest") <+ "test -s moon.mod"
  let @sh.Step(guide) = sh.stage("Project guide") <+ "test -s README.md"
  let @sh.Run = sh[manifest & guide]
}

///|
async fn main {
  @sh.script(workflow, jobs=2, reporter=@console.plain)
}
```

The script opens a fresh reporter for each plan submission. A possible log for this run is shown below. Completion order and durations vary.

```text
[0/2] Module manifest · running
[0/2] Project guide · running
[1/2] Project guide · succeeded  00:00.003
[2/2] Module manifest · succeeded  00:00.005
Run report
  Module manifest: succeeded  00:00.005
  Project guide: succeeded  00:00.003
```

## Choose output for a single plan

| Call | Output |
| --- | --- |
| `println(@console.preview(plan.inspect()))` | A static tree of public labels, sequential and parallel groups, and deadlines. No task starts. |
| `plan.run(reporter=@console.plain)` | Append-only events with a finished/selected counter, followed by a summary in plan order. |
| `plan.run(reporter=@console.tree)` | A live tree with status and elapsed time. The final frame is the run report. |
| `plan.run(on_report=r => println(@console.report_text(r)))` | Only the final summary, including when execution fails. |
| `plan.run()` | No scheduler output. |

A shared task can appear in several branches. It has one timer and counts once. Skipped tasks appear in the final report without a duration. Timers exclude queue time and freeze after cleanup. The scheduler propagates errors after delivering the report.

## Keep terminal output readable

Tree checks terminal capabilities and available space when a run opens. A redirected stream, a missing or dumb `TERM`, a failed Linux `test` or `stty` probe, or insufficient space selects Plain. A nonempty `CI` value other than `0` or `false` also selects Plain. Overlapping console reporters switch to append-only output to protect earlier reports. A subsequent run can use the live display again.

Keep stdout free of unrelated writes during live updates. Route noisy commands to a file and replay it on failure, as in the [workflow example](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/main.mbt). Choose public task labels suitable for logs. For programmatic integration use [typed events and reports](https://github.com/openlepus/moonsh/blob/main/docs/design.md#run-reports).
