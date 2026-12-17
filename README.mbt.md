# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

English · [简体中文](https://github.com/openlepus/moonsh/blob/main/README.zh-CN.md)

**Moonsh is a task orchestration DSL for MoonBit.** Each shell command or MoonBit function can become a reusable `Plan`. Compose plans with `+` for sequence and `&` for parallel work. Inspect dependencies before execution, then follow the same run in a terminal and in automation.

In this example, the build compiles the project once, then runs tests and generates API documentation in parallel. Packaging waits for both to succeed. A MoonBit function then writes the artifact manifest.

```moonbit nocheck
///|
async fn build(sh : @sh.Shell) -> Unit {
  let Step(compile) = sh <+ "moon build"
  let Step(tests) = sh <+ "moon test"
  let Step(docs) = sh <+ "moon doc --target-dir _build/api"
  let Step(archive) = sh <+ "moon package"
  let Step(manifest) = sh[write_manifest("_build")]

  let plan = compile + (tests & docs) + archive + manifest
  let @sh.Run = sh[plan]
}
```

The pattern on the left controls execution and the return value. `Step` defines a plan without starting it. `Run` executes the plan, waits for completion and propagates failures.

Save the [complete script](https://github.com/openlepus/moonsh/blob/main/examples/composition/checks.mbtx), including its imports and `write_manifest`, as `tools/checks.mbtx`. With stable MoonBit on Linux, run `moon run tools/checks.mbtx` at your module root. The script fetches Moonsh from Mooncakes and writes a list of files in `_build/publish/` to `_build/manifest.json`.

## Follow a run

This [extended workflow](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md#preview-and-run) uses `reporter=@console.tree`. Three checks share two job slots. Successful tasks fold their logs into a line count. In the second run, a failed test keeps its diff visible and blocks packaging.

![Parallel checks show live output under each task. Successful logs fold to a count. A failed test keeps its diff visible and skips packaging.](https://raw.githubusercontent.com/openlepus/moonsh/main/assets/workflow.gif)

Run `moon add openlepus/moonsh` to use Moonsh in a project. One module provides three packages.

| Import path | Purpose |
| --- | --- |
| `openlepus/moonsh` | Compose, inspect and execute plans. Read task outcomes and durations. |
| [`openlepus/moonsh/console`](https://github.com/openlepus/moonsh/blob/main/console/README.md) | Display a live task tree with inline logs. Tree switches to line-by-line progress in CI or when output is redirected. |
| [`openlepus/moonsh/jsonl`](https://github.com/openlepus/moonsh/blob/main/jsonl/README.md#version-1) | Stream JSON Lines v1 events to CI or agents. Opt into command output with `logs=true`. |

To follow one run in the terminal and in an agent, pass `reporter=@sh.reporters([@console.tree, events])`. Configure the JSON Lines reporter `events` to write to a separate stream.

## Inspect a plan and read its results

Use the same step variables before and after execution. `let @sh.Report(report) = sh[plan]` runs the plan once and returns a `RunReport` even when a task fails. Use it in place of `Run` when you need the results.

Each direct query validates the whole plan. For several checks, use `let view = plan.inspect()` once, then call `view.contains(archive)` and `view.requires(archive, tests)` on that snapshot. A later submission resolves the plan again.

| Operation | Meaning |
| --- | --- |
| `plan.validate()` | Check for cycles and conflicting scopes without starting work. |
| `plan.contains(archive)` | Check whether the plan includes this particular archive step. |
| `plan.requires(archive, tests)` | Check whether packaging depends on tests, directly or transitively. Both tasks must be present. |
| `report[archive]` | Look up the archive's `TaskResult?`. A selected task has an `outcome` and optional `duration_ms`. |
| `report.entries()` | Iterate over `(node, result)` pairs in order of first appearance. A shared task appears once. |
| `report.elapsed_ms()` | Read the total run time in milliseconds, including queue time and cleanup. Parallel work counts once. |
| `report.check()` | Propagate the original task failure after reading the results. Returns normally on success. |

In the [glossary example](https://github.com/openlepus/moonsh/blob/main/examples/selection/README.md), looking up an omitted task returns `None`. A selected task that never started has a `Skipped` result with no duration. A completed task can take zero milliseconds.

## API reference

<details>
<summary>Pattern matching · Capture output, start jobs and wait for results</summary>

MoonBit supports [pattern matching](https://docs.moonbitlang.com/en/stable/language/fundamentals.html#pattern-matching) in `let` statements. In `let Step(p) = sh <+ "moon build"`, the pattern `Step(p)` binds `p` to a `Plan`. Moonsh uses the pattern on the left to determine when to run the task and what to return.

Qualify constructors with the package name, as in `@sh.Step(p)`. To use `Step(p)` and `Job(h)` directly, add `using @sh {type Step, type Job}` at the top of the file. Use `@sh.Run` for the enum constructor.

| Pattern | Input | Bound type | Behavior |
| --- | --- | --- | --- |
| `Step(p)` | All | `Plan` | Define a task for later. For a handle, the task waits for existing work. |
| `@sh.Run` | All | — | Wait for completion and propagate failures. |
| `Report(r)` | Function, plan | `RunReport` | Wait for the results, including task failures. Call `r.check()` to propagate the original failure. |
| `Spawn(h)` | All | `Handle[Unit]` | Start a background task. |
| `Job(h)` | Command | `Handle[String]` | Start a background command and capture stdout. |
| `Await(s)` | Function, plan, handle | `String?` | Run a function or plan, or wait for a handle. A `Job` yields `Some(stdout)`. Other inputs yield `None`. |
| `Line(s)` | Command | `String` | Run and capture stdout. Strip all trailing LF characters and preserve internal line breaks. |
| `Text(s)` | Command | `String` | Run and capture stdout, including trailing line breaks. |
| `Cmd(c)` | Command | `@process.Cmd` | Construct a reusable process command without running it. |

`let @sh.Job(h) = sh <+ "git status --short"` starts the command. `let @sh.Await(s) = sh[h]` waits for its result. Use `h.wait()` for the original result type (`String` or `Unit`). Repeated waits observe the same execution. `@sh.script` joins all child tasks before returning.

</details>

<details>
<summary>Operators and arguments · Reuse tasks, pipe commands and pass arguments</summary>

| Syntax | Semantics |
| --- | --- |
| `sh <+ "cmd"` | Build a command template. The pattern on the left selects the execution mode. |
| `sh[f]`, `sh[p]`, `sh[h]` | Accept an `async () -> Unit` function, a plan or a handle to an existing task. |
| `a + b`, `@sh.seq(steps)` | Run in sequence. A failed prerequisite prevents later steps from starting. |
| `a & b`, `@sh.par(steps)` | Allow concurrent execution subject to dependencies and the job limit. |
| `sh <+ "a \| b"` | Pipe stdout from process `a` to stdin of process `b`. The pipeline occupies one job slot. |
| `@sh.wait <\| h` | MoonBit function application, equivalent to `@sh.wait(h)`. |

Within one run, `p & p` shares one execution. Use `p & p.refresh()` for two independent tasks. The expression `p + p` creates a self-dependency. Use `p + p.refresh()` for a second pass. Group mixed `+` and `&` expressions with parentheses.

Only literal pipes connect processes. A literal newline separates sequential commands. In `sh <+ "printf %s \{name} | sort"`, the value of `name` remains one argument even if it contains spaces or pipes. Interpolate `String` or `Int32` within an argument. An `Array[String]` must occupy a whole argument position and expands to one argument per element.

Moonsh launches programs directly. Templates do not support shell quoting, redirects, globbing, command substitution or `&&`. Use `sh.command(program, args)` for a dynamic executable or an explicit argument list. To select a particular executable, pass its absolute path. A [child `PATH` override](https://github.com/openlepus/moonsh/blob/main/docs/known-issues.md#a-private-path-may-select-the-wrong-program) may leave bare-name lookup unchanged.

</details>

<details>
<summary>Execution controls · Configure tasks, limits and output</summary>

| API | Purpose |
| --- | --- |
| `@sh.task(label, work)`, `let Step(p) = sh.stage(label)[work]` | Name an `async () -> Unit` closure without starting it. The closure manages its own environment. |
| `@sh.action(label, f, input)`, `@sh.step(label, cmd)` | Wrap an async function with an argument or an existing command in a labelled plan. |
| `@sh.context()`, `ctx["Build"] <+ "moon build"` | Construct a command or plan in a synchronous helper. |
| `sh.at(dir)`, `sh.env(vars)`, `sh.accept([0, 1])` | Derive a working directory, environment or set of accepted exit codes. Only zero succeeds by default. |
| `plan.within(ms)`, `plan.run(jobs=2)` | Set a timeout including queue time or execute a plan directly. Each submission has its own job limit, which defaults to two. |
| `@sh.script(workflow, jobs=2, shared=true)` | Share two slots across submissions and direct commands. A pipeline uses one slot. |
| `sh.scope(label, child => { ... })` | [Submit and await child work](https://github.com/openlepus/moonsh/blob/main/examples/sharing/README.md#share-a-job-limit) without holding a shared slot. Use this for nested scripts, including with `jobs=1`. |
| `@sh.script(workflow, reporter=@console.plain)` | Import [`openlepus/moonsh/console`](https://github.com/openlepus/moonsh/blob/main/console/README.md) for line-by-line progress, task-labelled command output and a timed report. |
| `plan.run(reporter=@console.tree)` | Follow task timers and recent output in a live tree. Use Plain for a full transcript. CI and redirected output select Plain automatically. |
| `@jsonl.reporter(write_line, logs=true, on_error~)` | Send [JSON Lines](https://github.com/openlepus/moonsh/blob/main/jsonl/README.md) to a dedicated destination. Omit `logs=true` for lifecycle events only. Child output can contain sensitive or untrusted text. |
| `@sh.reporters([@console.tree, events])` | Observe one run in the terminal and send events to a separate stream. |
| `@sh.capture(cmd, max_bytes=65536)`, `@sh.ok(cmd)` | Capture UTF-8 output or test the exit status. Exceeding the capture limit raises `OutputTooLarge`. Launch errors propagate. |

</details>

<details>
<summary>Snapshots, run reports and custom reporters</summary>

- Use `plan.preview()` or `plan.render(Tree)` for the task tree and `plan.render(Mermaid)` or `plan.render(Dot)` for dependencies.
- Use `let view = plan.inspect()` for several queries on one snapshot. Iterate over `view.find(label)` to check every task sharing a label. See [inspection](https://github.com/openlepus/moonsh/blob/main/docs/design.md#inspect-a-selected-plan).
- Check `report.succeeded()`, `report.failed()` and `report.cause()`. Synchronous callbacks can use `report.outcome(node)` and `report.duration_ms(node)`. Correlate events by `report.id()` and `node.id()`.
- Observe one submission with `plan.run(on_progress=…, on_report=…)` or write a [custom reporter](https://github.com/openlepus/moonsh/blob/main/docs/design.md#reporters). On failure, `plan.run()` propagates the error after delivering the report.

</details>

## More examples

- [Check which tasks were selected and read their results](https://github.com/openlepus/moonsh/blob/main/examples/selection/README.md)
- [Schedule commands and functions with `Spawn` and `Await`](https://github.com/openlepus/moonsh/blob/main/examples/composition/README.md)
- [Share a step or create an independent copy with `refresh()`](https://github.com/openlepus/moonsh/blob/main/examples/sharing/README.md)
- [Preview, export or execute the same plan](https://github.com/openlepus/moonsh/blob/main/examples/inspection/README.md)
- [Select checks by Git commit and verify the source archive](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md)
- [Trace a failed task to its stderr from an AI agent](https://github.com/openlepus/moonsh/blob/main/examples/agent_events/README.md)

[Known issues](https://github.com/openlepus/moonsh/blob/main/docs/known-issues.md) · [Design limits and references](https://github.com/openlepus/moonsh/blob/main/docs/design.md) · [Compatibility](https://github.com/openlepus/moonsh/blob/main/docs/design.md#compatibility) · [Contributing](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md) · [Apache-2.0](https://github.com/openlepus/moonsh/blob/main/LICENSE)
