# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Line coverage](https://raw.githubusercontent.com/openlepus/moonsh/main/assets/coverage.svg)](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md#coverage)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

Run commands, pipelines and parallel tasks from MoonBit. The pattern on the left of `sh <+ "…"` chooses when a command runs and what it returns. An interpolated string stays one argument, even when it contains spaces or a pipe.

Moonsh uses `moonbitlang/core/async/process` to launch programs directly. It supports Linux on **stable MoonBit** with Wasm via `moonrun` or Native. Browser targets cannot launch host processes. CI also checks LLVM compatibility on nightly.

## Quick start

Install the module from the root of a MoonBit project.

```sh
moon add openlepus/moonsh
```

In an executable package, use the alias `@sh` in `moon.pkg`.

```text
import {
  "openlepus/moonsh" @sh,
}

pkgtype(kind: "executable")
```

Put this example in `main.mbt`. It prints `MOONBIT | SHELL` and previews two independent checks before running them. The pipe inside `name` stays in one argument. The pipe in the template connects two processes.

```moonbit nocheck
///|
using @sh {type Line, type Spawn, type Job, type Step}

///|
async fn demo(sh : @sh.Script) -> Unit {
  let name = "MoonBit | shell"
  let Line(label) = sh <+ "printf %s \{name}"
  let Spawn(check) = sh <+ "test -n \{label}"
  let Job(message) = sh <+ "printf %s \{label} | tr a-z A-Z"
  @sh.Await[check]
  println(@sh.Await[message])

  let Step(first) = sh["First"] <+ "test -n \{name}"
  let Step(second) = sh["Second"] <+ "test -n \{label}"
  let plan = @sh.par([first, second])
  println(plan.preview())
  plan.run(jobs=2)
}

///|
async fn main {
  @sh.script <| demo
}
```

The example needs `printf`, `test` and `tr` on PATH. Run the [complete example](https://github.com/openlepus/moonsh/tree/main/examples/demo) from a checkout with `moon run examples/demo`.

## Choose the result

Import the tuple types used by your script with `using @sh {type Cmd, type Step, type Line, type Text, type Spawn, type Job}`. Keep `@sh.Run` qualified or import `type Run` and use `let _ : Run`.

| Pattern before `= sh <+ "…"` | When it runs | Bound value |
| --- | --- | --- |
| `let Cmd(c)` | Later, for example with `@sh.run[c]` | Reusable process command |
| `let Step(p)` | Later, with `p.run()` | Previewable plan |
| `let @sh.Run` | Now, waiting with live output | None |
| `let Line(s)` | Now, waiting for UTF-8 stdout | Text without trailing LF characters |
| `let Text(s)` | Now, waiting for UTF-8 stdout | Text including line endings |
| `let Spawn(t)` | Now, in the script task group | Task returning `Unit` |
| `let Job(t)` | Now, in the script task group | Task returning UTF-8 stdout |

Declare a pattern explicitly. An untyped wildcard cannot select a mode. Repeating `@sh.Await[t]` observes the same task. Running a command again starts a new process. Returning from `@sh.script` joins pending tasks, including ones whose handles were dropped. Failure cancels sibling tasks. Only launch independent work concurrently.

## Arguments and pipes

A string interpolation contributes data to one argument. An `Array[String]` takes up a whole argument position and expands into zero or more arguments. Empty strings stay empty. Use `--` before filenames when the program supports it and filenames could begin with a dash.

```mbt check
///|
async test "argument boundaries survive a pipeline" {
  let sh = @sh.context()
  let names = ["two words", "a|b", ""]
  let format = "[%s]"
  let output = @sh.text[sh <+ "printf \{format} \{names} | cat"]
  assert_eq(output, "[two words][a|b][]")
}
```

Literal spaces and tabs separate words. Literal newlines sequence commands. A literal `|` connects stdout to the next stdin. A rejected stage in a pipeline fails the pipeline. Shell quoting, redirects, globbing, command substitution and `&&` are unsupported. Interpolate values containing special characters. Use `sh.command(program, args)` for a dynamic executable or exact argv. Use the underlying command's `with_context` or `spawn` for file redirection and binary streams.

## Configuration and failures

```mbt check
///|
async test "derive an environment and inspect an exit status" {
  let sh = @sh.context().env({ "BUILD_MODE": "release" })
  assert_eq(@sh.line[sh <+ "printenv BUILD_MODE"], "release")
  assert_false(@sh.ok[sh <+ "false"])
  let probe = sh.accept([0, 1])
  assert_true(@sh.ok[probe <+ "false"])
}
```

Derive settings with `sh.at(path)`, `sh.env(vars, unset=names)` and `sh.accept(codes)`. Removing a variable snapshots the inherited environment. Use absolute paths for pinned executables, since a runtime can resolve the program before applying the child environment.

By default only status zero succeeds. `@sh.ok` converts a rejected exit to `false` and propagates launch errors. Short text capture is limited to 65,536 bytes before UTF-8 decoding. Exceeding that limit cancels the command and raises `@sh.OutputTooLarge`. Set a different limit with `@sh.capture(cmd, max_bytes=1024)`.

## Plans and deadlines

```mbt check
///|
async test "preview and execute a plan" {
  let sh = @sh.context()
  let value = "ready"
  let plan = @sh.seq([
    sh["Validate"] <+ "test -n \{value}",
    @sh.par([sh["A"] <+ "true", sh["B"] <+ "true"]),
  ])
  assert_true(plan.preview().contains("test -n <arg>"))
  plan.within(3000).run(jobs=2)
}
```

The job budget is shared across nested parallel groups. Each pipeline or MoonBit action counts as one slot. A deadline covers queue time and the entire subtree. The scheduler waits for cleanup after cancellation. `StageError` carries the failed stage's label. Preview hides interpolated command arguments, while labels and literal text remain visible. Programs can still print sensitive data in their output.

Use `@sh.action(label, function, input)` to defer a named async MoonBit function. Constructing the plan evaluates its input immediately. Keep side effects inside the function so previews remain inert.

## Template lifetime

Moonsh uses the compiler's `<+` interpolation callbacks. Bind each template immediately and use a separate receiver per concurrent producer. Avoid nesting writes on the same receiver. After an interrupted interpolation, construct a fresh receiver before retrying. Inline `sh["label"]` creates an isolated writer. Ordinary synchronous functions can build plans with this form or use `@sh.context()`. The script receiver's direct `sh <+` syntax requires an async function.

## License

Apache-2.0. See the [license](https://github.com/openlepus/moonsh/blob/main/LICENSE).
