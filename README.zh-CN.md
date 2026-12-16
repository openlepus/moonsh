# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

[English](https://github.com/openlepus/moonsh/blob/main/README.mbt.md) · 简体中文

**Moonsh 是一个用于组合任务的 MoonBit 库。** 你可以把 Shell 命令和普通 MoonBit 函数组合成可复用的执行计划，先预览，再选择在前台运行或交给任务组执行。同一份代码可以用于本地脚本和 CI。

```moonbit nocheck
let Step(prepare) = sh <+ "mkdir -p \{output}"
let Step(generate) = sh[generate_docs]
let Step(validate) = sh[check_links]
let @sh.Run = sh[prepare + (generate & validate)]
```

用 `+` 表示前后依赖，用 `&` 组合彼此独立的任务。上例中，生成文档的同时可以检查源文件里的链接。如果要检查生成后的文档，就写成 `prepare + generate + validate`。

Moonsh 通过 `moonbitlang/core/async/process` 直接启动程序。在 Linux 上，使用 **MoonBit 稳定版**即可通过 `moonrun` 运行 Wasm，也可以编译为 Native。浏览器环境无法启动本机进程。CI 还会用 nightly 检查 LLVM 兼容性。

## 快速上手

在 MoonBit 项目根目录安装模块。

```sh
moon add openlepus/moonsh
```

要使用可组合的 DSL，在可执行包的 `moon.pkg` 中导入 `dsl` 子包，别名设为 `@sh`。已有项目可以继续使用[根包](#根包与带标签的阶段)。

```text
import {
  "openlepus/moonsh/dsl" @sh,
}

pkgtype(kind: "executable")
```

将下面的代码放入 `main.mbt`。`name` 中的竖线是参数内容的一部分，模板里直接写出的竖线则连接两个进程。预览会隐藏 `name` 的值。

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

在仓库根目录执行 `moon run --deny-warn examples/demo` 即可运行[完整示例](https://github.com/openlepus/moonsh/tree/main/examples/demo)。请确保 `PATH` 中可以找到 `printf`、`test`、`echo` 和 `tr`。独立的 `.mbtx` 脚本在导入区引入 DSL 子包后也能使用相同的代码。Moonsh 无需转换源码或定制语言服务器。

## 选择执行方式和结果

等号左侧的模式决定返回什么结果。三种输入都支持以下三种模式。

| 用途 | 命令 | 具名函数 | 计划 |
| --- | --- | --- | --- |
| 描述待执行的任务 | `let Step(p) = sh <+ "true"` | `let Step(p) = sh[build]` | `let Step(p) = sh[plan]` |
| 执行并等待完成 | `let @sh.Run = sh <+ "true"` | `let @sh.Run = sh[build]` | `let @sh.Run = sh[plan]` |
| 启动后台任务 | `let Spawn(t) = sh <+ "true"` | `let Spawn(t) = sh[build]` | `let Spawn(t) = sh[plan]` |

`Step` 只保存任务描述。预览不会启动命令，也不会调用具名函数。每次运行计划都会重新执行任务，重复调用 `wait <| t` 则会得到同一个任务的结果。即使丢弃了任务句柄，脚本退出前也会等待未完成的任务。任务失败时，同组的其他任务会被取消。

`sh[build]` 接受类型为 `async () -> Unit` 的具名函数。函数可以捕获局部变量，也可以运行其他命令。构造计划时可以计算不产生副作用的输入，把有副作用的操作留在函数体内。如果计划捕获了当前脚本的接收者 `sh`，就必须在该脚本的作用域内执行完毕。只包含独立命令的计划可以在作用域结束后继续使用。

动态生成的任务列表可以用 `@sh.seq(steps)` 或 `@sh.par(steps)` 组合。两者都会在构造时复制列表。每次提交的计划默认最多同时执行两个任务，可用 `@sh.script(demo, jobs=4)` 或 `plan.run(jobs=4)` 调整。每个单独的 `Spawn` 都会启动一次独立运行。要让多个任务共享同一并发上限，请先组合，再提交整个计划。

### 命令返回值

命令模板支持更多结果类型。用 `using @sh {type Cmd, type Step, type Line, type Text, type Spawn, type Job}` 按需导入所用的元组结构体。枚举构造器 `@sh.Run` 保留包名前缀。

| `= sh <+ "…"` 左侧的模式 | 执行时机 | 绑定的值 |
| --- | --- | --- |
| `let Cmd(c)` | 稍后执行，例如调用 `c.run()` | 可复用的进程命令 |
| `let Step(p)` | 稍后调用 `p.run()` | 可预览的计划 |
| `let @sh.Run` | 立即执行并等待，实时显示输出 | 无 |
| `let Line(s)` | 立即执行并等待 UTF-8 标准输出 | 去除末尾所有 LF 的文本 |
| `let Text(s)` | 立即执行并等待 UTF-8 标准输出 | 保留换行符的文本 |
| `let Spawn(t)` | 立即在脚本任务组中启动 | 返回 `Unit` 的任务 |
| `let Job(t)` | 立即在脚本任务组中启动 | 返回 UTF-8 标准输出的任务 |

请显式选择模式。没有类型标注的通配符无法确定结果类型。用 `wait <| t` 取得 `Job` 的执行结果。根包还支持 `@sh.Await[t]`。

## 根包与带标签的阶段

下文的 API 示例使用 `"openlepus/moonsh" @sh`，并按需导入 `"openlepus/moonsh/dsl" @dsl`。根包的 `Script` 保留了 `sh["label"]`，用于给命令阶段命名。DSL 的 `Shell` 用同一索引语法接收函数和计划。两者共用命令模板写入逻辑和调度器。

用 `@dsl.from_plan` 可以将带标签的阶段、带显式输入的函数任务或已有计划引入 DSL。调用 `resolve()` 可以取回底层计划。DSL 句柄的解析和预览都是异步操作，底层计划的预览是同步操作。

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

## 参数和管道

插入的字符串只会成为一个参数的内容。`Array[String]` 必须独占一个参数位置，展开后可以是零个或多个参数。空字符串仍会保留为空参数。如果文件名可能以短横线开头，且程序支持 `--`，请在文件名前加上 `--`。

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

模板中直接写出的空格和制表符用于分词，换行符让命令依次执行，`|` 把前一条命令的标准输出连接到下一条命令的标准输入。管道中任何阶段返回不被接受的退出码，整个管道都会失败。

模板不支持 Shell 引号、重定向、通配符展开、命令替换和 `&&`。含有特殊字符的值请通过插值传入。要动态指定程序或精确控制参数列表，可使用 `sh.command(program, args)`。要重定向文件或处理二进制流，可使用底层命令的 `with_context` 或 `spawn`。

## 配置与错误处理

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

通过 `sh.at(path)`、`sh.env(vars, unset=names)` 和 `sh.accept(codes)` 派生新的配置。移除变量时，Moonsh 会为继承的环境创建快照。运行时可能先查找程序，再应用子进程的环境配置。要确保运行指定的可执行文件，请使用绝对路径。

默认只有退出码零表示成功。`@sh.ok` 遇到不被接受的退出码时返回 `false`，程序启动错误则继续向上传播。捕获短文本时，默认上限为 UTF-8 解码前的 65,536 字节。超过上限会取消命令并抛出 `@sh.OutputTooLarge`。可用 `@sh.capture(cmd, max_bytes=1024)` 设置其他上限。

## 计划与超时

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

嵌套的并行任务组共享并发上限。每条管道或每个 MoonBit 函数任务占用一个并发名额。超时限制覆盖整个子计划，包括排队时间。任务取消后，调度器会等待清理完成。`StageError` 包含失败阶段的标签。预览会隐藏通过插值传入的命令参数，标签和直接写入的文本仍然可见。程序本身的输出也可能包含敏感数据。

使用 `@sh.action(label, function, input)` 可以延迟执行具名的 MoonBit 异步函数。构造计划时会立即计算输入值。请将有副作用的操作放在函数体内，以免预览时触发。

## 模板生命周期

Moonsh 使用编译器为 `<+` 生成的插值回调。请立即绑定每个模板的结果，并为并发构造命令的各个任务分别创建接收者。避免在同一接收者上嵌套写入。插值中断后，请新建接收者再重试。内联的 `sh["label"]` 会创建独立的模板写入器。普通同步函数可以用这种形式或 `@sh.context()` 构造计划。直接在脚本接收者上使用 `sh <+` 需要异步函数。

## GitHub Actions

本地和[工作流步骤](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#jobsjob_idsteps)可以运行同一个程序。检出仓库并安装 MoonBit 稳定版后，下面的步骤会运行当前检出版本中的示例。

```yaml
- name: Exercise the Moonsh DSL
  run: moon run --deny-warn examples/demo
```

在自己的项目中，将路径替换为自动化任务所在的包或 `.mbtx` 文件。让错误向上传播，运行器才能将步骤标记为失败。运行器矩阵、权限、密钥和发布环境由 Actions 管理。用 Moonsh 编排单个作业内的依赖和并发。需要分别显示检查状态时，请拆成多个步骤。

## 设计限制与后续调整条件

以下选择已在稳定版 `moon 0.1.20261207` 上验证。将来稳定版编译器能在普通 MoonBit 源码中表达相同行为时，可以重新评估这些选择。

| 当前写法 | 原因 | 可重新评估的条件 |
| --- | --- | --- |
| `sh <+ "echo \{value}"` | 写入器分别接收字面文本和带类型的值。`[]` 中的普通字符串插值会丢失参数边界。 | 参数位置支持能保留每一处插值的类型化模板字面量 |
| `sh[build]` 和 `sh[plan]` | 索引可重载。函数可隐式包装进单字段结构体，裸函数类型无法直接实现自定义 trait。DSL 通过计划句柄共用同一索引。 | 函数类型可实现 trait，或按类型重载索引并直接接受原有计划 |
| 分别提供 `Script` 和 `Shell` | 原有索引接收阶段标签，新索引接收函数或计划。 | 两种索引签名可兼容地重载 |
| `let @sh.Run`、`wait <\| task` | 单独导入枚举类型不会将构造器带入作用域。`await` 是保留字。 | 支持导入构造器或提供原生等待任务的表达式 |
| `a + (b & c)`、`seq(steps)` | 严格警告模式下，混用运算符需要显式分组。列表可以容纳任意数量的步骤。 | 混用运算符时可以无歧义地分组，或支持用户定义的变长参数 |

解析器只支持有限的命令语法，无法执行任意 Shell 源码。调度器每次都会执行给定的任务树，不会自动去重或缓存构建结果。Moonsh 预览只隐藏插值，无法隐藏程序输出或直接写入字面文本与标签的数据。

## 设计参考

- [Bun Shell](https://bun.com/docs/runtime/shell) 启发了 Moonsh 将插值字符串视为参数数据的做法。Moonsh 通过 [MoonBit 模板写入语法](https://www.moonbitlang.com/updates/2026/06/08/moonbit-0-10-0-release)实现这一点。
- [Boot 任务](https://github.com/boot-clj/boot/wiki/Tasks)通过组合 Clojure 中间件函数来编排工作。Moonsh 借鉴了组合结果仍可作为任务复用的思路，并将结果表示为计划。
- Andrey Mokhov、Neil Mitchell 和 Simon Peyton Jones 的 [*Build Systems à la Carte*](https://www.microsoft.com/en-us/research/publication/build-systems-la-carte/)（ICFP 2018）区分了任务调度与重新构建决策。Moonsh 负责调度显式指定的任务，增量构建决策交给所调用的工具。
- MoonBit 的[运算符表](https://docs.moonbitlang.com/en/stable/language/methods.html#operator-overloading)和 [E4053](https://docs.moonbitlang.com/en/stable/language/error_codes/E4053.html) 说明了影响这些 API 设计的运算符和 trait 限制。

## 许可证

Apache-2.0。详见[许可证全文](https://github.com/openlepus/moonsh/blob/main/LICENSE)。
