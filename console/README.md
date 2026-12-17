# Console reporters

Choose a reporter when submitting a plan. Tree keeps recent command output under each task. Plain prints the full sequence of labelled lines. Both show progress and a final report.

Import the two packages in `moon.pkg`.

```text
import {
  "openlepus/moonsh" @sh,
  "openlepus/moonsh/console",
}

pkgtype(kind: "executable")
```

This `main.mbt` checks a module manifest and counts the bytes in its project guide.

```moonbit
///|
async fn workflow(sh : @sh.Shell) -> Unit {
  let @sh.Step(manifest) = sh.stage("Module manifest") <+ "test -s moon.mod"
  let @sh.Step(guide) = sh.stage("Project guide") <+ "wc -c README.md"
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
[Project guide] 852 README.md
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
| `plan.run(reporter=@console.plain)` | Append-only messages and progress with a finished/selected counter, followed by a summary in plan order. |
| `plan.run(reporter=@console.tree)` | Recent messages appear beneath each task with its status and elapsed time. The final frame is the run report. |
| `plan.run(on_report=r => println(@console.report_text(r)))` | Only the final summary, including when execution fails. |
| `plan.run()` | No scheduler output. |

A shared task can appear in several branches. It has one timer and counts once. Skipped tasks appear in the final report without a duration. Timers exclude queue time and freeze after cleanup. The scheduler propagates errors after delivering the report.

If the output pipe stalls during the final report, Moonsh waits up to five seconds before warning on stderr. The task result is preserved even if the console cannot display the full report.

## Follow command output

**Tree** redraws a bounded view on stdout. Stderr lines carry a distinct `stderr` marker. Each task owns its output by identity, even when labels match. Only the first occurrence of a shared task shows its logs. No keyboard input is required.

| Task state | Visible output when space permits |
| --- | --- |
| Running or cancelled | Latest three lines |
| Succeeded | Total line count |
| Failed | Latest ten lines |
| Waiting, skipped or silent | No extra rows |

The tree reserves space for the plan and stop reason. It prioritizes failure diagnostics, then running and cancelled tasks, then success counts. An ellipsis marks earlier lines or clipped text. A partial line counts once, including at EOF. Redrawing replaces previous text in place.

Tree uses [displaytext](https://mooncakes.io/docs/moonbit-community/displaytext) to align labels and clip logs at grapheme boundaries. Ambiguous-width symbols and tree connectors occupy one cell. Terminals configured to render these symbols as wide may align columns differently. Each log line displays up to 512 cells within the available terminal width. Tree retains at most 1,024 UTF-16 code units per line so even a long sequence of combining marks has a fixed limit.

**Plain** keeps a full transcript when selected from the start. For a task named `Compile`, stdout appears as `[Compile] ...` and stderr as `[Compile stderr] ...` on their respective streams. Repeated labels get a node ID. Overlapping runs add a run ID. Messages retain their order within each stream. The progress counter advances only when a task finishes.

The reporters read inherited stdout and stderr through pipes. A program that buffers its output may need an explicit flush or an option for line buffering. Moonsh delivers complete lines as they arrive and any final fragment before reporting completion. Plain splits long lines into tagged segments of 8 KiB, allowing up to three additional bytes to complete a UTF-8 character. Invalid UTF-8 uses replacement characters. Terminal controls such as ESC and carriage return become spaces.

Explicit captures, redirects and intermediate pipeline data keep their own destinations. A MoonBit function's own writes and any commands it runs independently bypass the reporter. Use a scheduled command step to label those logs. Submitting a plan without a log listener preserves native command I/O.

**Child output may contain sensitive data.** Only run commands whose output you intend to share. Redirect sensitive streams explicitly. For machine consumption, send [structured events](https://github.com/openlepus/moonsh/tree/main/jsonl) to a separate destination.

## Keep terminal output readable

Tree requires stdout and stderr on the same terminal. A redirected channel, a missing or dumb `TERM`, a failed Linux `test` or `stty` probe, or insufficient space selects Plain. A nonempty `CI` value other than `0` or `false` also selects Plain. Tree checks available space periodically. If the plan no longer fits or console reporters overlap, subsequent output switches to Plain without replaying earlier lines. A later run can use Tree again.

A sharp reduction in terminal size can move part of a frame into scrollback before the next size check. Tree leaves that history intact. Keep both streams free of unrelated writes during live updates. See the [workflow example](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md) for an interactive run and a CI log from the same plan.
