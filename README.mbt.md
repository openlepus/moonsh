# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

English · [简体中文](https://github.com/openlepus/moonsh/blob/main/README.zh-CN.md)

**Moonsh is a task orchestration DSL for MoonBit.** Combine shell commands and MoonBit functions into a plan, inspect its dependencies and run it locally or in CI.

## Share a build step across tests and API docs

The docs can start as soon as the build succeeds. Tests also wait for the formatting check. Both branches must succeed before packaging the source.

```mermaid
flowchart LR
  n0["Check formatting"]
  n1["Build"]
  n2["Tests"]
  n3["API docs"]
  n4["Source ZIP"]
  n0 --> n2
  n1 --> n2
  n1 --> n3
  n2 --> n4
  n3 --> n4
```

`a + b` runs `b` after `a` succeeds. `a & b` lets them run in parallel. Both branches share `compile`, so the plan invokes `moon build` only once.

```moonbit nocheck
///|
using @sh {type Step, type Line}

///|
fn pipeline(sh : @sh.Shell, rev : String) -> @sh.Plan raise {
  let Step(format) = sh.stage("Check formatting") <+ "moon fmt --check"
  let Step(compile) = sh.stage("Build") <+ "moon build --deny-warn"
  let Step(tests) = sh.stage("Tests") <+ "moon test --deny-warn"
  let Step(docs) = sh.stage("API docs") <+ "moon doc --target-dir _build/api"
  let Step(zip) = sh.stage("Source ZIP") <+
    "moon package --target-dir _build/\{rev}"

  let verify = (format & compile) + tests
  let reference = compile + docs
  (verify & reference) + zip
}

///|
async fn build(sh : @sh.Shell) -> Unit {
  let Line(rev) = sh <+ "git rev-parse --short HEAD"
  let plan = pipeline(sh, rev).within(120_000)
  println(plan.inspect().to_mermaid())
  let @sh.Run = sh[plan]
}

///|
async fn main {
  @sh.script(build, jobs=2)
}
```

`Line` reads the Git revision immediately. `Step` defines work for later. The script prints the Mermaid graph source, then `Run` starts the plan with at most two concurrent tasks and a two-minute deadline.

On success, the source ZIP lands in `_build/<commit>/publish/`. A failed check skips packaging and the script exits with a nonzero status.

You can also [test the plan before running it](https://github.com/openlepus/moonsh/blob/main/docs/design.md#inspect-a-selected-plan). Check that `view.find("Source ZIP")` returns at least one node and that every match satisfies `output.requires(view.node(tests))`, including any independent copies made with `refresh()`.

## Try it on Linux

From a Moonsh checkout, run `moon run examples/composition` to see two parallel branches join.

For your own Git project, use stable MoonBit and Moonsh **0.3.0 or later**. Run `moon add openlepus/moonsh`, save the script as `tools/ci/main.mbt` and create `tools/ci/moon.pkg`.

```text
import {
  "openlepus/moonsh" @sh,
}

pkgtype(kind: "executable")
```

Run `moon run tools/ci` from the project root. Add `/tools/` to `.moonignore` to keep the build scripts out of the ZIP.

## More examples

- [Select checks from a Git commit](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md), validate docs with a MoonBit function and verify a source ZIP after tests pass.
- [Compose commands and functions](https://github.com/openlepus/moonsh/blob/main/examples/composition/README.md), start a plan with `Spawn` and wait with `Await`.
- [Share or repeat a step](https://github.com/openlepus/moonsh/blob/main/examples/sharing/README.md) with an independent copy from `refresh()`.
- [Inspect dependencies before execution](https://github.com/openlepus/moonsh/blob/main/examples/inspection/README.md), preview the plan and export Mermaid or Graphviz DOT.

[Design limits and references](https://github.com/openlepus/moonsh/blob/main/docs/design.md) · [Contributing](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md) · [Apache-2.0](https://github.com/openlepus/moonsh/blob/main/LICENSE)
