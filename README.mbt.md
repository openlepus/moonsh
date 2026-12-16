# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

English · [简体中文](https://github.com/openlepus/moonsh/blob/main/README.zh-CN.md)

**Moonsh is a task composition library for MoonBit.** Combine shell commands and ordinary MoonBit functions into reusable plans. Preview the work, run it in the foreground or start it in a task group. The same code works in a local script and in CI.

```moonbit nocheck
let Step(pack) = sh <+ "tar -cf \{archive} -- \{files}"
let Step(list) = sh <+ "tar -tf \{archive}"
let Step(hash) = sh[write_checksum]
let Step(verify) = sh <+ "sha256sum -c \{manifest}"
let @sh.Run = sh[pack + (list & hash) + verify]
```

Here `+` waits for a preceding step to succeed. Once the archive exists, `&` lets two independent readers list its contents and compute its checksum concurrently. Verification runs only after both finish.

Moonsh uses `moonbitlang/core/async/process` to launch programs directly. It supports Linux on **stable MoonBit** with Wasm via `moonrun` or Native. Browser targets cannot launch host processes. CI also checks LLVM compatibility on nightly.

## Quick start

Run both examples from a checkout of `main` with stable MoonBit on Linux. They use synthetic inputs and need no network access.

```sh
moon run --deny-warn cmd/main
moon run --deny-warn cmd/report
```

| Example | What it demonstrates | Programs on PATH |
| --- | --- | --- |
| [Documentation bundle](https://github.com/openlepus/moonsh/tree/main/cmd/main) | Preview and run a mixed plan. Create, inspect and verify an archive. | `tar`, `sha256sum` |
| [Access log report](https://github.com/openlepus/moonsh/tree/main/cmd/report) | Launch three pipelines, collect their output and summarize the results. | `printf`, `cut`, `sort` |

**Version note.** These examples use the breaking API changes on `main`. Until the next [on-demand release](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md#publish-a-batch), use a checkout to try them. For the published package installed with `moon add openlepus/moonsh`, see the [v0.1.2 guide](https://github.com/openlepus/moonsh/blob/v0.1.2/README.mbt.md).

### Migrating from v0.1.2

Keep the same package import. Change the callback parameter to `sh : @sh.Shell` and use `sh.stage("label")` for named commands. Build plans with `Step`, combine them with `+` and `&`, and call `plan.preview()` inside an async function. Use `Spawn` or `Job` inside `@sh.script`. They bind a Moonsh `Handle` in place of a raw `@async.Task`. Retrieve results with `@sh.wait(task)` or [the `Await` pattern](#wait-for-a-task). For a stored command, use `cmd.run() |> ignore`, `@sh.capture(cmd)` or `@sh.ok(cmd)`.

### Build and verify a documentation bundle

The executable imports Moonsh as `@sh` and uses MoonBit's file API for temporary files. Its `moon.pkg` needs these entries.

```text
import {
  "openlepus/moonsh" @sh,
  "moonbitlang/core/async/fs",
}

pkgtype(kind: "executable")
```

The example writes two files into a temporary directory. Each filename stays one argument, including `release notes.txt`. A MoonBit function captures the checksum with `Text` to keep the trailing newline, then writes the manifest directly.

```moonbit nocheck
///|
using @sh {type Step, type Text}

///|
async fn demo(shell : @sh.Shell) -> Unit {
  let dir = @fs.tmpdir(prefix="moonsh-bundle")
  defer @fs.remove(dir, recursive=true)
  let sh = shell.at(dir)
  let files = ["guide.txt", "release notes.txt"]
  @fs.write_text(dir + "/" + files[0], "Getting started\n")
  @fs.write_text(dir + "/" + files[1], "What's new\n")

  let archive = "docs bundle.tar"
  let manifest = archive + ".sha256"
  async fn write_checksum() -> Unit {
    let Text(sum) = sh <+ "sha256sum -- \{archive}"
    @fs.write_text(dir + "/" + manifest, sum)
  }

  let Step(pack) = sh <+ "tar -cf \{archive} -- \{files}"
  let Step(list) = sh <+ "tar -tf \{archive}"
  let Step(hash) = sh[write_checksum]
  let Step(verify) = sh <+ "sha256sum -c \{manifest}"
  let plan = pack + (list & hash) + verify
  println(plan.preview())
  let @sh.Run = sh[plan]
}

///|
async fn main {
  @sh.script <| demo
}
```

The preview shows `<arg>` for the archive and `<args>` for the file list. The run prints both filenames and the checksum result. A missing file or checksum mismatch fails the script. Deferred cleanup runs on success and failure.

### Query an access log in parallel

The second example imports `using @sh {type Job, wait}`. Each row is a tab-separated client, route and HTTP status. Start all three commands before the first wait. Each `Job` captures the output of its entire pipeline.

```moonbit nocheck
///|
async fn report(sh : @sh.Shell, rows : Array[String]) -> String {
  // Each row is one argument. Launch all three queries before waiting.
  let format = "%s\n"
  let Job(clients) = sh <+ "printf \{format} \{rows} | cut -f1 | sort -u"
  let Job(routes) = sh <+ "printf \{format} \{rows} | cut -f2 | sort -u"
  let Job(statuses) = sh <+ "printf \{format} \{rows} | cut -f3"
  let users = (wait <| clients).split("\n").count_if(s => !s.is_empty())
  let paths = (wait <| routes).split("\n").count_if(s => !s.is_empty())
  let errors = (wait <| statuses).split("\n").count_if(s => s.has_prefix("5"))
  "requests=\{rows.length()} clients=\{users} routes=\{paths} server_errors=\{errors}"
}
```

The bundled six requests produce this report.

```text
requests=6 clients=3 routes=4 server_errors=2
```

This example passes a small sample as arguments. For a large log, pass its path to the tools and stream the data. Both examples use ordinary MoonBit and can also run in `.mbtx` scripts with the appropriate imports and an `async fn main` entry point.

## Choose the result

The left-hand pattern selects a result. Commands, named functions and plans share three modes.

| Intent | Command | Named function | Plan |
| --- | --- | --- | --- |
| Describe work | `let Step(p) = sh <+ "tar -tf \{archive}"` | `let Step(p) = sh[write_checksum]` | `let Step(p) = sh[plan]` |
| Run and wait | `let @sh.Run = sh <+ "tar -tf \{archive}"` | `let @sh.Run = sh[write_checksum]` | `let @sh.Run = sh[plan]` |
| Start a task | `let Spawn(t) = sh <+ "tar -tf \{archive}"` | `let Spawn(t) = sh[write_checksum]` | `let Spawn(t) = sh[plan]` |

`Step` stores a description. A preview never starts a command or calls a named action. Each run executes the plan again. A second `wait <| t` observes the same task. The script joins outstanding tasks even when you drop the handle. A failed task cancels siblings.

Use a named `async () -> Unit` function for `sh[write_checksum]`. It can capture local values or run other commands. Evaluate pure inputs while constructing a plan and keep effects inside the function. A plan that captures a live receiver must finish inside its script scope. Plans containing only independent commands can outlive the scope.

Use `@sh.seq(steps)` and `@sh.par(steps)` for dynamic lists. Both copy the list at construction. The default job limit is two per submitted plan. Set it with `@sh.script(demo, jobs=4)` or `plan.run(jobs=4)`. A separate `Spawn` starts its own run. To enforce one budget, compose the tasks first and submit the entire plan.

### Wait for a task

Import `using @sh {type Await}` to write `let Await(result) = sh[task]`. Waiting on a handle observes the same execution every time. Task failures propagate even when you discard the result.

```mbt check
///|
async test "extract a route while checking the request status" {
  let row = "alice\t/docs\t200"
  @sh.script(sh => {
    let @sh.Job(route) = sh <+ "printf %s \{row} | cut -f2"
    let @sh.Spawn(check) = sh <+ "printf %s \{row} | cut -f3 | grep -qx 200"
    let @sh.Await(path) = sh[route]
    let @sh.Await(_) = sh[check]
    assert_eq(path, Some("/docs\n"))
  })
}
```

`Await` binds a `String?`. A `Job` yields `Some(text)`, including `Some("")` for empty output. A `Spawn` yields `None`. To get the original `String` or `Unit` directly, use `wait <| task`.

`Await` works with indexed inputs. Applied to `sh[plan]` or `sh[build]`, it runs the work like `Run` and yields `None`. For direct command capture with `sh <+ "…"`, use `Line` or `Text`.

### Command results

For command templates, import the tuple types you need with `using @sh {type Cmd, type Step, type Line, type Text, type Spawn, type Job}`. Keep the enum constructor `@sh.Run` qualified.

| Pattern before `= sh <+ "…"` | When it runs | Bound value |
| --- | --- | --- |
| `let Cmd(c)` | Later, for example with `c.run()` | Reusable process command |
| `let Step(p)` | Later, with `p.run()` | Previewable plan |
| `let @sh.Run` | Now, waiting with live output | None |
| `let Line(s)` | Now, waiting for UTF-8 stdout | Text without trailing LF characters |
| `let Text(s)` | Now, waiting for UTF-8 stdout | Text including line endings |
| `let Spawn(t)` | Now, in the script task group | Task returning `Unit` |
| `let Job(t)` | Now, in the script task group | Task returning UTF-8 stdout |

Choose the mode explicitly. An untyped wildcard cannot select a result. Use `wait <| t` to retrieve a `Job` result.

## Labelled stages

Give a command a name with `sh.stage("Copy guide")` inside a script. For a synchronous helper, use `ctx["Prepare"]` on a context created by `@sh.context()`. Both produce the same `@sh.Plan` and compose directly with MoonBit actions. Labels appear in previews and failure messages.

```mbt check
///|
async test "stage a document and verify its contents in MoonBit" {
  let dir = @fs.tmpdir(prefix="moonsh-stage")
  defer @fs.remove(dir, recursive=true)
  let ctx = @sh.context().at(dir)
  let name = "user guide.md"
  @fs.write_text(dir + "/" + name, "# Guide\n")
  let prepare : @sh.Plan = ctx["Prepare"] <+ "mkdir -p dist"
  async fn verify() -> Unit {
    assert_eq(@fs.read_text(dir + "/dist/" + name), "# Guide\n")
  }

  async fn stage(shell : @sh.Shell) -> Unit {
    let sh = shell.at(dir)
    let copy : @sh.Plan = sh.stage("Copy guide") <+ "cp -- \{name} dist/"
    let @sh.Step(check) = sh[verify]
    let plan = prepare + copy + check
    assert_true(plan.preview().contains("Copy guide"))
    assert_false(plan.preview().contains(name))
    assert_false(@fs.exists(dir + "/dist"))
    let @sh.Spawn(job) = sh[plan]
    @sh.wait(job)
  }

  @sh.script(stage)
}
```

## Arguments and pipes

A string interpolation contributes data to one argument. An `Array[String]` takes up a whole argument position and expands into zero or more arguments. Empty strings stay empty. Use `--` before filenames when the program supports it and filenames could begin with a dash.

```mbt check
///|
async test "list unique asset names without splitting filenames" {
  let assets = ["logo mark.svg", "a|b.png", "logo mark.svg"]
  let format = "%s\n"
  @sh.script(shell => {
    let sh = shell.env({ "LC_ALL": "C" })
    let @sh.Line(unique) = sh <+ "printf \{format} \{assets} | sort -u"
    assert_eq(unique, "a|b.png\nlogo mark.svg")
  })
}
```

Literal spaces and tabs separate words. Literal newlines sequence commands. A literal `|` connects stdout to the next stdin. A rejected stage in a pipeline fails the pipeline. Shell quoting, redirects, globbing, command substitution and `&&` are unsupported. Interpolate values containing special characters. Use `sh.command(program, args)` for a dynamic executable or exact argv. Use the underlying command's `with_context` or `spawn` for file redirection and binary streams.

## Configuration and failures

A search with no matches returns status 1. Check it as a condition, or explicitly accept that status to collect an empty result. Status 2 still fails.

```mbt check
///|
async test "treat an empty search as an expected result" {
  let sh = @sh.context()
  let log = "INFO build complete\n"
  let pattern = "ERROR"
  let @sh.Cmd(probe) = sh <+ "printf %s \{log} | grep -F \{pattern}"
  assert_false(@sh.ok(probe))
  let search = sh.accept([0, 1])
  let @sh.Cmd(query) = search <+ "printf %s \{log} | grep -F \{pattern}"
  assert_eq(@sh.capture(query), "")
}
```

Derive settings with `sh.at(path)`, `sh.env(vars, unset=names)` and `sh.accept(codes)`. Removing a variable snapshots the inherited environment. Use absolute paths for pinned executables, since a runtime can resolve the program before applying the child environment.

By default only status zero succeeds. `@sh.ok` converts a rejected exit to `false` and propagates launch errors. Short text capture is limited to 65,536 bytes before UTF-8 decoding. Exceeding that limit cancels the command and raises `@sh.OutputTooLarge`. Set a different limit with `@sh.capture(cmd, max_bytes=1024)`.

## Plans and deadlines

Build one check for each file in a list. Give the entire group three seconds and run up to two checks at a time.

```mbt check
///|
async test "check a list of deliverables under a shared deadline" {
  let dir = @fs.tmpdir(prefix="moonsh-artifacts")
  defer @fs.remove(dir, recursive=true)
  let ctx = @sh.context().at(dir)
  let checks : Array[@sh.Plan] = []
  for file in ["guide.md", "notes.md", "index.md"] {
    @fs.write_text(dir + "/" + file, "# Documentation\n")
    checks.push(ctx["Nonempty file"] <+ "test -s \{file}")
  }
  let plan = @sh.par(checks).within(3000)
  assert_true(plan.preview().contains("test -s <arg>"))
  plan.run(jobs=2)
}
```

The job budget is shared across nested parallel groups. Each pipeline or MoonBit action counts as one slot. A deadline covers queue time and the entire subtree. The scheduler waits for cleanup after cancellation. `StageError` carries the failed stage's label. Preview hides interpolated command arguments, while labels and literal text remain visible. Programs can still print sensitive data in their output.

Use `@sh.action(label, function, input)` to defer a named async MoonBit function. Constructing the plan evaluates its input immediately. Keep side effects inside the function so previews remain inert.

## Template lifetime

Moonsh uses the compiler's `<+` interpolation callbacks. Bind each template immediately and use a separate receiver per concurrent producer. Avoid nesting writes on the same receiver. After an interrupted interpolation, construct a fresh receiver before retrying. Each use of `sh.stage("label")` or `ctx["label"]` creates an isolated writer. The script receiver's direct `sh <+` syntax requires an async function.

## GitHub Actions

Use the same executable locally and in a [workflow step](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#jobsjob_idsteps). After checkout and stable MoonBit setup, these steps run both examples from the current checkout.

```yaml
- name: Verify a documentation bundle
  run: moon run --deny-warn cmd/main
- name: Summarize a sample access log
  run: moon run --deny-warn cmd/report
```

In your own project, give the step the path to your automation package or `.mbtx` file. Let errors propagate so the runner can mark the step failed. Keep the runner matrix, permissions, secrets and release environments in Actions. Use Moonsh for dependencies and concurrency inside a job. Use separate steps when you need individual status checks.

## Design limits and when to revisit them

These choices were checked with stable `moon 0.1.20261207`. Revisit them when a stable compiler can express the same behavior in ordinary MoonBit source.

| Current choice | Reason | Revisit when MoonBit supports |
| --- | --- | --- |
| `sh <+ "echo \{value}"` | The writer receives literal text and typed values separately. Ordinary string interpolation inside `[]` would lose argument boundaries. | Typed template literals in argument position that preserve each interpolation |
| `sh[write_checksum]` and `sh[plan]` | Bare function types cannot implement a custom trait directly. MoonBit can implicitly wrap a function in a single-field struct, letting one index accept either input. | Trait implementations for function types or typed index overloads |
| `sh.stage("label")` | The shell's index accepts functions and plans. A context can use `ctx["label"]` because it only constructs descriptions. | An additional index overload for string labels on the same receiver |
| `let @sh.Run`, `wait <\| task` | Importing an enum type alone does not bring its constructor into scope. `await` is reserved. | Constructor imports or a native task-wait expression |
| `a + (b & c)`, `seq(steps)` | Mixed operators need explicit grouping under strict warnings. Lists handle arbitrary numbers of steps. | Unambiguous operator mixing or user-defined variadic arguments |

The parser supports a small command language. It does not evaluate arbitrary shell source. The scheduler executes the supplied tree each time, with no implicit deduplication or build cache. Moonsh previews hide interpolations. They cannot hide data printed by a program or written into a literal or label.

## Design references

- [Bun Shell](https://bun.com/docs/runtime/shell) inspired the treatment of interpolated strings as argument data. Moonsh implements this with [MoonBit template writes](https://www.moonbitlang.com/updates/2026/06/08/moonbit-0-10-0-release).
- [Boot tasks](https://github.com/boot-clj/boot/wiki/Tasks) compose Clojure middleware functions. Moonsh borrows the idea that a composition can be reused as another task. It represents the result as a plan.
- Andrey Mokhov, Neil Mitchell and Simon Peyton Jones, [*Build Systems à la Carte*](https://www.microsoft.com/en-us/research/publication/build-systems-la-carte/) (ICFP 2018). The distinction between scheduling and rebuilding informs the scope here. Moonsh schedules explicit work and leaves incremental rebuild decisions to the tools it runs.
- The MoonBit [operator table](https://docs.moonbitlang.com/en/stable/language/methods.html#operator-overloading) and [E4053](https://docs.moonbitlang.com/en/stable/language/error_codes/E4053.html) describe the operator and trait constraints behind the API.

## License

Apache-2.0. See the [license](https://github.com/openlepus/moonsh/blob/main/LICENSE).
