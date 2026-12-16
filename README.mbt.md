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
let Step(prepare) = sh <+ "mkdir -p \{output}"
let Step(generate) = sh[generate_docs]
let Step(validate) = sh[check_links]
let @sh.Run = sh[prepare + (generate & validate)]
```

Use `+` for a dependency and `&` for independent work. For example, the link checker above can check source files while documentation is generated. To check the generated files instead, use `prepare + generate + validate`.

Moonsh uses `moonbitlang/core/async/process` to launch programs directly. It supports Linux on **stable MoonBit** with Wasm via `moonrun` or Native. Browser targets cannot launch host processes. CI also checks LLVM compatibility on nightly.

## Quick start

Install the module from the root of a MoonBit project.

```sh
moon add openlepus/moonsh
```

For the composable DSL, import the `dsl` subpackage as `@sh` in the executable's `moon.pkg`. Existing users can keep the [root package](#root-package-and-labelled-stages).

```text
import {
  "openlepus/moonsh/dsl" @sh,
}

pkgtype(kind: "executable")
```

Put this example in `main.mbt`. The pipe in `name` stays inside one argument. The literal pipe in the template connects two processes. The preview hides the value of `name`.

```moonbit nocheck
///|
using @sh {type Step, type Spawn, type Line, wait}

///|
async fn demo(sh : @sh.Shell) -> Unit {
  let name = "MoonBit | shell"
  async fn check_output() -> Unit {
    let Line(label) = sh <+ "printf %s \{name} | tr a-z A-Z"
    assert_eq(label, "MOONBIT | SHELL")
  }

  let Step(prepare) = sh <+ "test -n \{name}"
  let Step(show) = sh <+ "echo \{name}"
  let Step(check) = sh[check_output]
  let plan = prepare + (show & check)
  println(plan.preview())
  let Spawn(job) = sh[plan]
  wait <| job
  let @sh.Run = sh <+ "echo done"
}

///|
async fn main {
  @sh.script <| demo
}
```

Run the [complete example](https://github.com/openlepus/moonsh/tree/main/examples/demo) from a checkout with `moon run --deny-warn examples/demo`. It uses `printf`, `test`, `echo` and `tr` on PATH. A standalone `.mbtx` can use the same body with the DSL package in its script imports. Moonsh needs no source transformation or custom language server.

## Choose the result

The left-hand pattern selects a result. These three modes work for all inputs.

| Intent | Command | Named function | Plan |
| --- | --- | --- | --- |
| Describe work | `let Step(p) = sh <+ "true"` | `let Step(p) = sh[build]` | `let Step(p) = sh[plan]` |
| Run and wait | `let @sh.Run = sh <+ "true"` | `let @sh.Run = sh[build]` | `let @sh.Run = sh[plan]` |
| Start a task | `let Spawn(t) = sh <+ "true"` | `let Spawn(t) = sh[build]` | `let Spawn(t) = sh[plan]` |

`Step` stores a description. A preview never starts a command or calls a named action. Each run executes the plan again. A second `wait <| t` observes the same task. The script joins outstanding tasks even when you drop the handle. A failed task cancels siblings.

Use a named `async () -> Unit` function for `sh[build]`. It can capture local values or run other commands. Evaluate pure inputs while constructing a plan and keep effects inside the function. A plan that captures a live receiver must finish inside its script scope. Plans containing only independent commands can outlive the scope.

Use `@sh.seq(steps)` and `@sh.par(steps)` for dynamic lists. Both copy the list at construction. The default job limit is two per submitted plan. Set it with `@sh.script(demo, jobs=4)` or `plan.run(jobs=4)`. A separate `Spawn` starts its own run. To enforce one budget, compose the tasks first and submit the entire plan.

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

Choose the mode explicitly. An untyped wildcard cannot select a result. Use `wait <| t` to retrieve a `Job` result. The root package also supports `@sh.Await[t]`.

## Root package and labelled stages

The rest of the API examples use `"openlepus/moonsh" @sh` and, where needed, `"openlepus/moonsh/dsl" @dsl`. The root `Script` keeps `sh["label"]` for named command stages. The DSL `Shell` uses that index for functions and plans. Both use the same command writer and scheduler.

Use `@dsl.from_plan` to bring a labelled stage, an action with an explicit input or an existing plan into the DSL. Call `resolve()` to get the underlying plan back. Resolution and preview on the DSL handle are async. The underlying plan's preview is synchronous.

```mbt check
///|
async test "compose a labelled stage with a MoonBit function" {
  let ctx = @sh.context()
  let label = "hello world"
  let check : @sh.Plan = ctx["Validate"] <+ "test -n \{label}"
  let mut calls = 0
  async fn report() -> Unit {
    let text = @sh.line[ctx <+ "printf %s \{label}"]
    assert_eq(text, label)
    calls += 1
  }

  @dsl.script(sh => {
    let @dsl.Step(last) = sh[report]
    let plan = @dsl.from_plan(check) + last
    assert_true(plan.preview().contains("Validate"))
    assert_eq(calls, 0)
    let @dsl.Run = sh[plan]
    assert_eq(calls, 1)
  })
}
```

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

## GitHub Actions

Use the same executable locally and in a [workflow step](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#jobsjob_idsteps). After checkout and stable MoonBit setup, this step runs the example against the current checkout.

```yaml
- name: Exercise the Moonsh DSL
  run: moon run --deny-warn examples/demo
```

In your own project, give the step the path to your automation package or `.mbtx` file. Let errors propagate so the runner can mark the step failed. Keep the runner matrix, permissions, secrets and release environments in Actions. Use Moonsh for dependencies and concurrency inside a job. Use separate steps when you need individual status checks.

## Design limits and when to revisit them

These choices were checked with stable `moon 0.1.20261207`. Revisit them when a stable compiler can express the same behavior in ordinary MoonBit source.

| Current choice | Reason | Revisit when MoonBit supports |
| --- | --- | --- |
| `sh <+ "echo \{value}"` | The writer receives literal text and typed values separately. Ordinary string interpolation inside `[]` would lose argument boundaries. | Typed template literals in argument position that preserve each interpolation |
| `sh[build]` and `sh[plan]` | Indexing is overloadable. A function can be implicitly wrapped in a single-field struct. Bare function types cannot implement a custom trait directly. The DSL uses a plan handle for the same index. | Trait implementations for function types or typed overloads that also accept the original plan |
| Separate `Script` and `Shell` | The original index already accepts a stage label. The new index accepts an action or a plan. | Compatible overloads for both index signatures |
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
