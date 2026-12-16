# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

English · [简体中文](https://github.com/openlepus/moonsh/blob/main/README.zh-CN.md)

**Moonsh is a composable shell DSL for MoonBit.** Combine commands, pipelines and MoonBit functions into reusable plans for local builds and CI.

## Build first, then run tests and generate docs in parallel

```moonbit nocheck
///|
using @sh {type Step}

///|
async fn build(sh : @sh.Shell) -> Unit {
  let Step(compile) = sh <+ "moon build"
  let Step(tests) = sh <+ "moon test"
  let Step(docs) = sh <+ "moon doc"

  let @sh.Run = sh[compile + (tests & docs)]
}

///|
async fn main {
  @sh.script <| build
}
```

`Step` defines each task without starting it. `@sh.Run` executes the plan. Here, `+` makes the parallel group (`&`) wait for a successful build. If the build fails, Moonsh skips both tests and documentation.

## Quick start

In a MoonBit project on Linux, run `moon add openlepus/moonsh` with the stable toolchain. Save the code above as `cmd/checks/main.mbt` and create `cmd/checks/moon.pkg` alongside it.

```text
import {
  "openlepus/moonsh" @sh,
}

pkgtype(kind: "executable")
```

Run `moon run cmd/checks` from the module root. You can use the same command in GitHub Actions after checkout and MoonBit setup. Moonsh supports Wasm via `moonrun` and Native.

## Choose how to run

Use `sh <+ "…"` for commands, `sh[verify]` for a named `async () -> Unit` function and `sh[plan]` for a composed plan. The pattern on the left selects the result. `Step`, `@sh.Run` and `Spawn` work with all three inputs. Only commands support `Job`, `Line`, `Text` and `Cmd`. Import the names you use, for example `using @sh {type Step, type Job, type Await, wait}`.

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
