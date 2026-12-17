# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

English · [简体中文](https://github.com/openlepus/moonsh/blob/main/README.zh-CN.md)

**Moonsh is a general-purpose task orchestration DSL for MoonBit.** Schedule shell commands and MoonBit functions together. Use `+` for sequence and `&` for parallel work.

Build once, then run tests and generate API docs in parallel.

```moonbit nocheck
///|
async fn build(sh : @sh.Shell) -> Unit {
  let Step(compile) = sh <+ "moon build"
  let Step(tests) = sh <+ "moon test"
  let Step(docs) = sh <+ "moon doc --target-dir _build/api"

  let @sh.Run = sh[compile + (tests & docs)]
}
```

`Step` defines a task. `Run` executes the plan. Save the [complete script](examples/composition/checks.mbtx) as `tools/checks.mbtx` and run `moon run tools/checks.mbtx` from a MoonBit project root.

![Two runs of the same plan. The first creates a ZIP. In the second, tests fail with exit code 2 and packaging is skipped.](assets/workflow.gif)

In this [build example](examples/build_workflow/README.md#did-this-run-produce-the-archive), three independent checks share two job slots. The first run produces a ZIP. In the second, a failed test blocks packaging. The final report shows which tasks ran and which were skipped.

<details>
<summary>Run the demo, preview the graph and stream progress to CI</summary>

The short `checks.mbtx` script above imports Moonsh 0.3.0 from Mooncakes. Use stable MoonBit on Linux and run `moon update` to initialize the registry on a fresh installation.

The recording uses `workflow` as a temporary Bash alias for `moon run examples/build_workflow -- "$project"`. Follow the [setup instructions](examples/build_workflow/README.md#preview-and-run) to create a sample project and define the alias. The optional `--demo` flag slows the tasks down so you can see the scheduling decisions.

Run from the repository root. The example emits DOT without executing any tasks. Graphviz renders the image and Kitty displays it.

```sh
moon run examples/build_workflow -- examples/build_workflow/sample package --dot \
  | dot -Tpng | kitten icat
```

![Kitty shows the plan tree, its Graphviz diagram and plain progress lines for CI.](assets/workflow-modes.gif)

To save a file, replace `dot -Tpng | kitten icat` with `dot -Tpng -o plan.png`. The [example CLI](examples/build_workflow/README.md#select-output-for-a-terminal-or-a-script) previews a tree by default. With `--run`, it updates that tree in a terminal and emits plain `[n/N]` events in CI. Use `--progress=plain` to request plain text or `--no-progress` to keep only child output and the final report.

</details>

## Example build pipeline

Tests and API documentation share one build step. Tests also require a successful formatting check. Once both branches succeed, `moon package` creates the source ZIP. A MoonBit closure then records the Git commit hash and artifact filenames in `manifest.json`.

<details>
<summary>View the dependency graph, full script and setup</summary>

```mermaid
flowchart LR
  n0["Check formatting"]
  n1["Build"]
  n2["Tests"]
  n3["API docs"]
  n4["ZIP"]
  n5["Artifact manifest"]
  n0 --> n2
  n1 --> n2
  n1 --> n3
  n2 --> n4
  n3 --> n4
  n4 --> n5
```

`a + b` starts `b` only after `a` succeeds. `a & b` allows concurrent execution. Both branches reference `compile`, so the plan invokes `moon build` once per run.

```moonbit nocheck
///|
using @sh {type Step, type Line}

///|
fn write_manifest(rev : String) -> (async () -> Unit) raise {
  guard !rev.is_empty() else { fail("Missing revision") }
  let out = "_build/\{rev}"
  () => {
    let files = @fs.readdir("\{out}/publish", sort=true)
    let info : Json = { "commit": Json(rev), "files": Json(files) }
    @fs.write_text("\{out}/manifest.json", info.stringify())
  }
}

///|
fn pipeline(sh : @sh.Shell, rev : String) -> @sh.Plan raise {
  let Step(format) = sh.stage("Check formatting") <+ "moon fmt --check"
  let Step(compile) = sh.stage("Build") <+ "moon build --deny-warn"
  let Step(tests) = sh.stage("Tests") <+ "moon test --deny-warn"
  let Step(docs) = sh.stage("API docs") <+ "moon doc --target-dir _build/api"
  let Step(zip) = sh.stage("ZIP") <+ "moon package --target-dir _build/\{rev}"
  let Step(manifest) = sh.stage("Artifact manifest")[write_manifest(rev)]

  let verify = (format & compile) + tests
  let document = compile + docs
  (verify & document) + zip + manifest
}

///|
async fn build(sh : @sh.Shell) -> Unit {
  let Line(rev) = sh <+ "git rev-parse --short HEAD"
  let plan = pipeline(sh, rev).within(120_000)
  println(plan.render(Mermaid))
  let @sh.Run = sh[plan]
}

///|
async fn main {
  @sh.script(build, jobs=2)
}
```

`Step` defines a command or function for later execution. `write_manifest(rev)` checks the revision and computes the output path when constructing the plan. Its returned closure reads the directory and writes the manifest only after packaging succeeds.

`Line` runs Git immediately and captures the commit hash. The script exports the graph as Mermaid, then `Run` executes the plan with a limit of two concurrent tasks and a 120-second timeout. If tests fail, the script skips packaging and manifest generation and exits with a nonzero status.

`sh.stage(label)` lets the synchronous `pipeline` function name each step. Labels appear in previews, progress and errors, so keep private data out of them.

For default labels, declare `async fn pipeline(sh : @sh.Shell, rev : String) -> @sh.Plan` and omit `stage`. The direct bindings `let Step(compile) = sh <+ "moon build"` and `let Step(manifest) = sh[write_manifest(rev)]` require an async function and use `Command` and `Function` respectively. Both steps remain deferred.

For a published version, run `moon add openlepus/moonsh` and use the [guide for that version](https://mooncakes.io/docs/openlepus/moonsh). Named function steps require a version with `Stage::task`. To use a local checkout, run `moon work init /path/to/project /path/to/moonsh` in a shared parent directory after adding the dependency.

The build example needs at least one Git commit. Save the example as `tools/ci/main.mbt` and declare the dependencies and package type in `tools/ci/moon.pkg`.

```text
import {
  "moonbitlang/core/async/fs",
  "openlepus/moonsh" @sh,
}

pkgtype(kind: "executable")
```

Run `moon run tools/ci`. The output directory `_build/<commit>/` contains `manifest.json` and the source ZIP under `publish/`. Add `/tools/` to `.moonignore` to exclude build scripts from the archive.

</details>

## API reference

The pattern on the left selects when a command runs and what it returns.

| Binding | Behavior |
| --- | --- |
| `let Step(read) = sh <+ "git rev-parse HEAD"` | Define a task for later execution. |
| `let Line(rev) = sh <+ "git rev-parse HEAD"` | Run now and capture the commit hash. |
| `let @sh.Run = sh <+ "git rev-parse HEAD"` | Run now and print the commit hash. |
| `let Step(save) = sh[save_results]` | Define a task from an async MoonBit function. |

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
<summary>Execution controls · Limit concurrency, set timeouts and inspect results</summary>

| API | Purpose |
| --- | --- |
| `@sh.task(label, work)`, `let Step(p) = sh.stage(label)[work]` | Name an `async () -> Unit` closure without starting it. The closure manages its own environment. |
| `@sh.action(label, f, input)`, `@sh.step(label, cmd)` | Wrap an async function with an argument or an existing command in a labelled plan. |
| `@sh.context()`, `ctx["Build"] <+ "moon build"` | Construct a command or plan in a synchronous helper. |
| `sh.at(dir)`, `sh.env(vars)`, `sh.accept([0, 1])` | Derive a working directory, environment or set of accepted exit codes. Only zero succeeds by default. |
| `plan.within(ms)`, `plan.run(jobs=2)` | Set a timeout including queue time or execute a plan directly. Each submission has its own job limit, which defaults to two. |
| `@sh.script(workflow, reporter=@console.plain)` | Import [`openlepus/moonsh/console`](https://github.com/openlepus/moonsh/blob/main/console/README.md) for line-by-line progress, task-labelled command output and a timed report. |
| `plan.run(reporter=@console.tree)` | Follow concurrent tasks in a live tree. CI and redirected output use plain lines. Omit the reporter for silent scheduling. |
| `@jsonl.reporter(write_line, logs=true, on_error~)` | Send [JSON Lines](https://github.com/openlepus/moonsh/blob/main/jsonl/README.md) to a dedicated destination. Omit `logs=true` for lifecycle events only. Child output can contain sensitive or untrusted text. |
| `@sh.reporters([@console.tree, events])` | Observe one run in the terminal and send events to a separate stream. |
| `let @sh.Report(report) = sh[plan]` | Inspect `report.succeeded()` or `report.failed()` before calling `report.check()`. |
| `report[step]`, `report.lookup(step)` | Look up a single task by identity. A selected task has an outcome and optional duration. An omitted task returns `None`. |
| `report.duration_ms(node)` | Read elapsed milliseconds, excluding queue time. Skipped and unselected tasks have no duration. |
| `plan.run(on_progress=show_progress)` | Receive `(node, Started)` and `(node, Finished(outcome))` as each distinct step runs. Skipped steps emit no events. |
| `plan.run(on_report=show_results)` | Call `show_results(report : @sh.RunReport)` once after cleanup, including on failure. Execution errors still propagate. |
| `report.entries()`, `report.outcome(node)` | Read one outcome per distinct node or look up a node from the preview. An unselected node has no entry. |
| `report.id()`, `report.view()`, `report.cause()` | Identify the run, inspect its graph and locate a failure, expired deadline or external interruption. |
| `plan.render(Tree)`, `plan.render(Mermaid)`, `plan.render(Dot)` | Return a task tree or diagram source without starting tasks or printing output. |
| `plan.preview()`, `plan.inspect()` | Preview the task tree or inspect the validated graph before execution. |
| `view.node(step)`, `view.find(label)` | Resolve one step by identity or find all distinct nodes with a public label. |
| `node.predecessors()`, `node.requires(other)` | List direct prerequisites or test for a direct or transitive dependency. |
| `view.to_mermaid()`, `view.to_dot()` | Export the same graph as Mermaid or Graphviz DOT source. |
| `@sh.capture(cmd, max_bytes=65536)`, `@sh.ok(cmd)` | Capture UTF-8 output or test the exit status. Exceeding the capture limit raises `OutputTooLarge`. Launch errors propagate. |

For a [packaging rule](https://github.com/openlepus/moonsh/blob/main/docs/design.md#inspect-a-selected-plan), label each packaging step `ZIP` and obtain `let view = plan.inspect()`. Require at least one match from `view.find("ZIP")`. Check `output.requires(view.node(tests))` for every match, including independent copies.

The [run report](https://github.com/openlepus/moonsh/blob/main/docs/design.md#run-reports) distinguishes `Succeeded`, `Failed(reason)`, `Cancelled` (interrupted after starting) and `Skipped` (selected but never started). For example, a failed test can leave an earlier ZIP on disk. The archive step's outcome tells you whether it ran in this submission.

</details>

## More examples

- [Schedule commands and functions with `Spawn` and `Await`](https://github.com/openlepus/moonsh/blob/main/examples/composition/README.md)
- [Share a step or create an independent copy with `refresh()`](https://github.com/openlepus/moonsh/blob/main/examples/sharing/README.md)
- [Preview, export or execute the same plan](https://github.com/openlepus/moonsh/blob/main/examples/inspection/README.md)
- [Select checks by Git commit and verify the source archive](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md)
- [Trace a failed task to its stderr from an AI agent](https://github.com/openlepus/moonsh/blob/main/examples/agent_events/README.md)

[Known issues](https://github.com/openlepus/moonsh/blob/main/docs/known-issues.md) · [Design limits and references](https://github.com/openlepus/moonsh/blob/main/docs/design.md) · [Contributing](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md) · [Apache-2.0](https://github.com/openlepus/moonsh/blob/main/LICENSE)
