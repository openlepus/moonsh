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
let Step(pack) = sh <+ "tar -cf \{archive} -- \{files}"
let Step(list) = sh <+ "tar -tf \{archive}"
let Step(hash) = sh[write_checksum]
let Step(verify) = sh <+ "sha256sum -c \{manifest}"
let @sh.Run = sh[pack + (list & hash) + verify]
```

用 `+` 表示前一步成功后才能继续，用 `&` 组合可以并行的任务。上例先打包文档，再同时列出归档内容、计算校验和。两项都成功后，最后一步才会校验归档。

Moonsh 通过 `moonbitlang/core/async/process` 直接启动程序。在 Linux 上，使用 **MoonBit 稳定版**即可通过 `moonrun` 运行 Wasm，也可以编译为 Native。浏览器环境无法启动本机进程。CI 还会用 nightly 检查 LLVM 兼容性。

## 快速上手

在 Linux 上安装 MoonBit 稳定版，检出 `main` 后，在仓库根目录运行这两个示例。它们都使用自带的样例数据，运行时无需联网。

```sh
moon run --deny-warn cmd/main
moon run --deny-warn cmd/report
```

| 示例 | 主要能力 | `PATH` 中需要的程序 |
| --- | --- | --- |
| [文档打包与校验](https://github.com/openlepus/moonsh/tree/main/cmd/main) | 将命令和函数组合成计划，预览后执行打包、查看和校验。 | `tar`、`sha256sum` |
| [访问日志统计](https://github.com/openlepus/moonsh/tree/main/cmd/report) | 同时启动三条管道，取回各自的输出，汇总为一行报告。 | `printf`、`cut`、`sort` |

**版本说明**　本文示例使用 `main` 上的新 API，包含不兼容变更。在[下一次按需发布](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md#publish-a-batch)前，请从仓库运行示例。通过 `moon add openlepus/moonsh` 安装已发布版本的用户可参考 [v0.1.2 指南](https://github.com/openlepus/moonsh/blob/v0.1.2/README.mbt.md)。

### 从 v0.1.2 迁移

导入路径保持不变。将脚本回调的参数改为 `sh : @sh.Shell`，用 `sh.stage("label")` 给命令命名。用 `Step` 构造计划，用 `+` 和 `&` 组合，在异步函数里调用 `plan.preview()`。在 `@sh.script` 中通过 `Spawn` 或 `Job` 启动任务。它们绑定的类型已从 `@async.Task` 改为 Moonsh 的 `Handle`。用 `@sh.wait(task)` 或 [`Await` 解构](#等待任务完成)获取结果。对于已经保存的命令，可按需调用 `cmd.run() |> ignore`、`@sh.capture(cmd)` 或 `@sh.ok(cmd)`。

### 文档打包与校验

示例用 `@sh` 作为 Moonsh 的别名，用 MoonBit 的文件 API 管理临时文件。在可执行包的 `moon.pkg` 中加入以下内容。

```text
import {
  "openlepus/moonsh" @sh,
  "moonbitlang/core/async/fs",
}

pkgtype(kind: "executable")
```

程序先在临时目录中写入两个文件。文件名数组会展开为两个参数，含空格的 `release notes.txt` 依然是一个完整的参数。具名函数用 `Text` 获取包含末尾换行符的校验结果，再写入校验文件。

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

预览用 `<arg>` 表示归档文件名，用 `<args>` 表示文件列表。实际运行会打印两个文件名和校验结果。文件缺失或校验失败会让脚本报错。无论成功还是失败，`defer` 都会清理临时目录。

### 并行统计访问日志

第二个示例通过 `using @sh {type Job, wait}` 引入所需的类型和函数。每行日志按制表符分隔，依次记录客户端、路径和 HTTP 状态码。在第一次 `wait` 之前启动全部三条管道，每个 `Job` 都会捕获对应管道的输出。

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

示例中的六条请求会得到以下统计结果。

```text
requests=6 clients=3 routes=4 server_errors=2
```

这里的数据量很小，可以直接通过参数传入。处理大型日志时，建议把文件路径交给命令行工具，流式读取数据。两个示例都使用普通 MoonBit 语法，配好导入和 `async fn main` 入口后也能用在 `.mbtx` 脚本中。

## 选择执行方式和结果

等号左侧的模式决定返回什么结果。命令、具名函数和计划都支持以下三种模式。

| 用途 | 命令 | 具名函数 | 计划 |
| --- | --- | --- | --- |
| 描述待执行的任务 | `let Step(p) = sh <+ "tar -tf \{archive}"` | `let Step(p) = sh[write_checksum]` | `let Step(p) = sh[plan]` |
| 执行并等待完成 | `let @sh.Run = sh <+ "tar -tf \{archive}"` | `let @sh.Run = sh[write_checksum]` | `let @sh.Run = sh[plan]` |
| 启动后台任务 | `let Spawn(t) = sh <+ "tar -tf \{archive}"` | `let Spawn(t) = sh[write_checksum]` | `let Spawn(t) = sh[plan]` |

`Step` 只保存任务描述。预览不会启动命令，也不会调用具名函数。每次运行计划都会重新执行任务，重复调用 `wait <| t` 则会得到同一个任务的结果。即使丢弃了任务句柄，脚本退出前也会等待未完成的任务。任务失败时，同组的其他任务会被取消。

`sh[write_checksum]` 接受类型为 `async () -> Unit` 的具名函数。函数可以捕获局部变量，也可以运行其他命令。构造计划时可以计算不产生副作用的输入，把有副作用的操作留在函数体内。如果计划捕获了当前脚本的接收者 `sh`，就必须在该脚本的作用域内执行完毕。只包含独立命令的计划可以在作用域结束后继续使用。

动态生成的任务列表可以用 `@sh.seq(steps)` 或 `@sh.par(steps)` 组合。两者都会在构造时复制列表。每次提交的计划默认最多同时执行两个任务，可用 `@sh.script(demo, jobs=4)` 或 `plan.run(jobs=4)` 调整。每个单独的 `Spawn` 都会启动一次独立运行。要让多个任务共享同一并发上限，请先组合，再提交整个计划。

### 等待任务完成

用 `using @sh {type Await}` 导入后，就能写 `let Await(result) = sh[task]`。重复等待同一个句柄不会重新启动任务。即使忽略结果，任务失败时错误仍会向上传播。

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

`Await` 绑定的值类型为 `String?`。等待 `Job` 得到 `Some(text)`，输出为空时得到 `Some("")`。等待 `Spawn` 得到 `None`。要直接取得原本的 `String` 或 `Unit`，可以用 `wait <| task`。

`Await` 用于索引表达式。对 `sh[plan]` 或 `sh[build]` 使用时，它会像 `Run` 一样执行任务并等待完成，结果为 `None`。要直接捕获 `sh <+ "…"` 的输出，请使用 `Line` 或 `Text`。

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

请显式选择模式。没有类型标注的通配符无法确定结果类型。用 `wait <| t` 取得 `Job` 的执行结果。

## 为执行阶段命名

在脚本中用 `sh.stage("Copy guide")` 给命令命名。在同步辅助函数中，可先用 `@sh.context()` 创建上下文，再写 `ctx["Prepare"]`。两种写法得到的都是 `@sh.Plan`，可以直接与 MoonBit 函数任务组合。预览和错误信息都会显示阶段名称。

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

## 参数和管道

插入的字符串只会成为一个参数的内容。`Array[String]` 必须独占一个参数位置，展开后可以是零个或多个参数。空字符串仍会保留为空参数。如果文件名可能以短横线开头，且程序支持 `--`，请在文件名前加上 `--`。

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

模板中直接写出的空格和制表符用于分词，换行符让命令依次执行，`|` 把前一条命令的标准输出连接到下一条命令的标准输入。管道中任何阶段返回不被接受的退出码，整个管道都会失败。

模板不支持 Shell 引号、重定向、通配符展开、命令替换和 `&&`。含有特殊字符的值请通过插值传入。要动态指定程序或精确控制参数列表，可使用 `sh.command(program, args)`。要重定向文件或处理二进制流，可使用底层命令的 `with_context` 或 `spawn`。

## 配置与错误处理

`grep` 没找到匹配项时返回退出码 1。可以把它当作判断条件，也可以显式接受该退出码，得到空字符串。退出码 2 仍会使任务失败。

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

通过 `sh.at(path)`、`sh.env(vars, unset=names)` 和 `sh.accept(codes)` 派生新的配置。移除变量时，Moonsh 会为继承的环境创建快照。运行时可能先查找程序，再应用子进程的环境配置。要确保运行指定的可执行文件，请使用绝对路径。

默认只有退出码零表示成功。`@sh.ok` 遇到不被接受的退出码时返回 `false`，程序启动错误则继续向上传播。捕获短文本时，默认上限为 UTF-8 解码前的 65,536 字节。超过上限会取消命令并抛出 `@sh.OutputTooLarge`。可用 `@sh.capture(cmd, max_bytes=1024)` 设置其他上限。

## 计划与超时

按文件列表为每个文件创建一个检查任务。整个任务组共用三秒的超时时间，最多同时检查两个文件。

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

嵌套的并行任务组共享并发上限。每条管道或每个 MoonBit 函数任务占用一个并发名额。超时限制覆盖整个子计划，包括排队时间。任务取消后，调度器会等待清理完成。`StageError` 包含失败阶段的标签。预览会隐藏通过插值传入的命令参数，标签和直接写入的文本仍然可见。程序本身的输出也可能包含敏感数据。

使用 `@sh.action(label, function, input)` 可以延迟执行具名的 MoonBit 异步函数。构造计划时会立即计算输入值。请将有副作用的操作放在函数体内，以免预览时触发。

## 模板生命周期

Moonsh 使用编译器为 `<+` 生成的插值回调。请立即绑定每个模板的结果，并为并发构造命令的各个任务分别创建接收者。避免在同一接收者上嵌套写入。插值中断后，请新建接收者再重试。每次使用 `sh.stage("label")` 或 `ctx["label"]` 都会创建独立的模板写入器。直接在脚本接收者上使用 `sh <+` 需要异步函数。

## GitHub Actions

本地和[工作流步骤](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#jobsjob_idsteps)可以运行同一个程序。检出仓库并安装 MoonBit 稳定版后，下面的步骤会运行当前检出版本中的示例。

```yaml
- name: Verify a documentation bundle
  run: moon run --deny-warn cmd/main
- name: Summarize a sample access log
  run: moon run --deny-warn cmd/report
```

在自己的项目中，将路径替换为自动化任务所在的包或 `.mbtx` 文件。让错误向上传播，运行器才能将步骤标记为失败。运行器矩阵、权限、密钥和发布环境由 Actions 管理。用 Moonsh 编排单个作业内的依赖和并发。需要分别显示检查状态时，请拆成多个步骤。

## 设计限制与后续调整条件

以下选择已在稳定版 `moon 0.1.20261207` 上验证。将来稳定版编译器能在普通 MoonBit 源码中表达相同行为时，可以重新评估这些选择。

| 当前写法 | 原因 | 可重新评估的条件 |
| --- | --- | --- |
| `sh <+ "echo \{value}"` | 写入器分别接收字面文本和带类型的值。`[]` 中的普通字符串插值会丢失参数边界。 | 参数位置支持能保留每一处插值的类型化模板字面量 |
| `sh[write_checksum]` 和 `sh[plan]` | 裸函数类型无法直接实现自定义 trait。MoonBit 可以将函数隐式包装进单字段结构体，让同一索引同时支持函数和计划。 | 函数类型可实现 trait，或能按参数类型重载索引 |
| `sh.stage("label")` | 脚本接收者的索引用于函数和计划。上下文只负责构造任务描述，可以用 `ctx["label"]` 设置名称。 | 同一接收者可以为字符串标签额外重载索引 |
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
