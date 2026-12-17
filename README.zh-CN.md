# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

[English](https://github.com/openlepus/moonsh/blob/main/README.mbt.md) · 简体中文

**Moonsh 是 MoonBit 的任务编排 DSL。** 把 Shell 命令和 MoonBit 函数组合成计划，运行前检查依赖，在本地和 CI 使用同一份脚本。

## 测试和 API 文档生成共用一个编译步骤

编译成功后就可以生成 API 文档，测试还要等格式检查通过。只有两条分支都成功，才会打包源码。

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

`a + b` 表示 `a` 成功后再运行 `b`，`a & b` 表示两者可以并行。下面的两条分支共用 `compile`，整个计划只调用一次 `moon build`。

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

`Line` 立即读取 Git 提交号，`Step` 只定义任务。脚本先打印上图的 Mermaid 源码，再由 `Run` 启动计划，最多同时执行两个任务，限时两分钟。

成功后，源码 ZIP 会写入 `_build/<提交号>/publish/`。如果检查失败，脚本会跳过打包并以非零状态退出。

还可以[在运行前验证打包规则](https://github.com/openlepus/moonsh/blob/main/docs/design.md#inspect-a-selected-plan)。用 `view.find("Source ZIP")` 确认至少有一个打包任务，再用 `output.requires(view.node(tests))` 检查每个任务是否依赖测试，包括用 `refresh()` 创建的独立副本。

## 在 Linux 上试用

已有 Moonsh 源码？在仓库根目录运行 `moon run examples/composition`，即可看到两条并行分支汇合。

在自己的 Git 项目中使用上面的脚本，需要稳定版 MoonBit 和 **Moonsh 0.3.0 或更高版本**。运行 `moon add openlepus/moonsh`，将脚本保存为 `tools/ci/main.mbt`，再创建 `tools/ci/moon.pkg`。

```text
import {
  "openlepus/moonsh" @sh,
}

pkgtype(kind: "executable")
```

在项目根目录运行 `moon run tools/ci`。如果不想把构建脚本打进 ZIP，可以在 `.moonignore` 中添加 `/tools/`。

## 更多示例（英文）

- [按 Git 变更选择检查项](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md)，用 MoonBit 函数校验文档，测试通过后打包并验证 ZIP。
- [组合命令与函数](https://github.com/openlepus/moonsh/blob/main/examples/composition/README.md)，用 `Spawn` 启动计划，用 `Await` 等待结果。
- [共享或重复执行](https://github.com/openlepus/moonsh/blob/main/examples/sharing/README.md)，用 `refresh()` 创建能独立执行的副本。
- [运行前检查依赖](https://github.com/openlepus/moonsh/blob/main/examples/inspection/README.md)，预览步骤，导出 Mermaid 或 Graphviz DOT。

[设计与参考资料（英文）](https://github.com/openlepus/moonsh/blob/main/docs/design.md) · [贡献指南](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md) · [Apache-2.0](https://github.com/openlepus/moonsh/blob/main/LICENSE)
