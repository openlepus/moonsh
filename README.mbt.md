# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

English · [简体中文](https://github.com/openlepus/moonsh/blob/main/README.zh-CN.md)

**Moonsh is a composable shell DSL embedded in MoonBit.** Its goal is to let you compose commands, pipelines and MoonBit functions the same way. Write conditions and data processing in ordinary MoonBit, then reuse the workflow locally and in CI.

- **Build reusable plans.** Combine steps in sequence or in parallel. Preview a plan before running it, or use it as a step in another plan.
- **Preserve argument boundaries.** Pass a filename containing spaces or a pipe as one argument. Interpolated data stays separate from pipeline syntax.
- **Control execution.** Stream output or capture it for processing. Limit concurrency, set deadlines and wait for background tasks.

## Demo · Quick and full checks

```moonbit nocheck
///|
using @sh {type Step}

///|
async fn report_success() -> Unit {
  @stdio.stdout.text.write("All requested checks passed.\n")
}

///|
async fn check_project(sh : @sh.Shell) -> Unit {
  let Step(format) = sh <+ "moon fmt --check"
  let Step(types) = sh <+ "moon check --deny-warn"
  let Step(tests) = sh <+ "moon test --deny-warn"
  let Step(report) = sh[report_success]

  let quick = format & types
  let full = quick + tests
  let checks = if @env.args().contains("--quick") { quick } else { full }
  let @sh.Run = sh[checks + report]
}

///|
async fn main {
  @sh.script <| check_project
}
```

`Step` describes work without starting it. `quick` checks formatting and types in parallel (`&`). `full` reuses `quick` and runs tests only if both checks pass (`+`). The MoonBit function `report_success` runs only when the selected plan succeeds.

## Quick start

Use stable MoonBit on Linux with Wasm via `moonrun` or Native. To try the latest API, use a checkout of Moonsh on `main`. In a separate module, `moon add openlepus/moonsh` installs the published version, which may lag behind this guide.

Save the program above as `cmd/checks/main.mbt` and create `cmd/checks/moon.pkg` alongside it.

```text
import {
  "moonbitlang/core/async/stdio",
  "moonbitlang/core/env",
  "openlepus/moonsh" @sh,
}

pkgtype(kind: "executable")
```

From the module root, run `moon run cmd/checks -- --quick` for formatting and type checks. Run `moon run cmd/checks` to include tests. Use the same command in GitHub Actions after checkout and MoonBit setup.

## Choose how to run

Use `sh <+ "…"` for commands, `sh[build]` for a named `async () -> Unit` function and `sh[plan]` for a composed plan. The pattern on the left selects the result. `Step`, `@sh.Run` and `Spawn` work with all three inputs. Only commands support `Job`, `Line`, `Text` and `Cmd`. Import the names you use, for example `using @sh {type Step, type Job, type Await, wait}`.

| Pattern | Effect |
| --- | --- |
| `let Step(p)` | Describe work for later. Call `p.preview()` or `p.run()` in an async function. |
| `let @sh.Run` | Run now, stream output and wait for completion. |
| `let Spawn(t)` | Start a task with live output. |
| `let Job(t)` | Start a command and capture its UTF-8 output. |
| `let Await(s) = sh[t]` | Wait for an existing handle. A job yields `Some(text)`, a live task yields `None`. |
| `let Line(s)` / `let Text(s)` | Capture a command now. `Line` strips trailing LF characters and `Text` preserves them. |
| `let Cmd(c)` | Build a reusable process command. |

Use `wait <| t` for a typed `String` or `Unit`. Repeated waits observe the same execution. The script joins all tasks on exit and a failed task cancels its siblings.

## Arguments and pipelines

Interpolated strings stay in one argument. An `Array[String]` in a whole argument position expands into separate arguments. Only the literal pipe connects processes.

```mbt check
///|
async test "wait for a pipeline without splitting an argument" {
  async fn uppercase(sh : @sh.Shell) -> Unit {
    let title = "guide | notes"
    let @sh.Job(output) = sh <+ "printf %s \{title} | tr a-z A-Z"
    let @sh.Await(result) = sh[output]
    assert_eq(result, Some("GUIDE | NOTES"))
  }

  @sh.script <| uppercase
}
```

Moonsh launches programs directly. Shell quoting, redirects, globbing, command substitution and `&&` are unsupported. Use `sh.command(program, args)` for a dynamic program path or an exact argument list.

## Plans and settings

- Give a step a name with `sh.stage("Build") <+ "moon build"`. In synchronous helpers use `ctx["Build"]` with `ctx = @sh.context()`. Previews hide interpolated arguments, while labels and literal text stay visible.
- Combine dynamic lists with `@sh.seq(steps)` or `@sh.par(steps)`. Use `plan.within(3000).run(jobs=2)` for a three-second deadline and a shared two-job limit. Each submitted plan has its own limit, which defaults to two jobs.
- Set the working directory, environment and accepted exit codes with `sh.at(dir)`, `sh.env(vars)` and `sh.accept([0, 1])`. By default, only status zero succeeds.
- Capture defaults to 65,536 bytes. Use `@sh.capture(cmd, max_bytes=1024)` to change the limit. Use `@sh.ok(cmd)` to test the exit status while preserving launch errors.

## Examples

- [Verify a documentation backup](https://github.com/openlepus/moonsh/blob/main/cmd/verify_backup/README.md)
- [Investigate HTTP 5xx errors](https://github.com/openlepus/moonsh/blob/main/cmd/incident_report/README.md)

[Design limits and references](https://github.com/openlepus/moonsh/blob/main/docs/design.md) · [Contributing](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md) · [Apache-2.0](https://github.com/openlepus/moonsh/blob/main/LICENSE)
