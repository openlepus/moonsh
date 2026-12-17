# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

[English](https://github.com/openlepus/moonsh/blob/main/README.mbt.md) · 简体中文

**Moonsh 是面向 MoonBit 的通用任务编排 DSL。** Shell 命令和 MoonBit 函数都可以定义成可复用的计划（`Plan`）。用 `+` 串行组合、用 `&` 并行组合。执行前可以检查依赖关系，执行时可以在终端和自动化工具中同时跟踪进度。

在这个构建示例中，编译完成后并行执行测试和 API 文档生成。两项都成功后才打包，最后由 MoonBit 函数写入产物清单。

```moonbit nocheck
///|
async fn build(sh : @sh.Shell) -> Unit {
  let Step(compile) = sh <+ "moon build"
  let Step(tests) = sh <+ "moon test"
  let Step(docs) = sh <+ "moon doc --target-dir _build/api"
  let Step(archive) = sh <+ "moon package"
  let Step(manifest) = sh[write_manifest("_build")]

  let plan = compile + (tests & docs) + archive + manifest
  let @sh.Run = sh[plan]
}
```

`let` 左侧的模式决定执行方式和返回值。`Step` 定义任务，暂不执行。`Run` 执行计划，等待完成并传播错误。

将包含依赖声明和 `write_manifest` 的[完整脚本](https://github.com/openlepus/moonsh/blob/main/examples/composition/checks.mbtx)保存为 `tools/checks.mbtx`。在 Linux 上使用稳定版 MoonBit，从模块根目录运行 `moon run tools/checks.mbtx`。脚本从 Mooncakes 获取 Moonsh，将 `_build/publish/` 下的文件列表写入 `_build/manifest.json`。

## 跟踪任务执行

下面的[扩展示例](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md#preview-and-run)通过 `reporter=@console.tree` 显示实时任务树。三项检查最多同时执行两项。任务成功后，日志折叠为行数摘要。第二次运行时测试失败，任务树保留了预期值与实际值的差异，并标明打包已跳过。

![并行任务下方实时显示日志，成功后折叠为行数。测试失败时保留差异并跳过打包。](https://raw.githubusercontent.com/openlepus/moonsh/main/assets/workflow.gif)

在项目中运行 `moon add openlepus/moonsh` 添加依赖。一个模块提供三个可按需导入的包。

| 导入路径 | 用途 |
| --- | --- |
| `openlepus/moonsh` | 组合、检查和执行计划，查询任务结果与耗时。 |
| [`openlepus/moonsh/console`](https://github.com/openlepus/moonsh/blob/main/console/README.md) | 在实时任务树中显示内嵌日志。在 CI 环境或输出重定向时自动切换为逐行输出。 |
| [`openlepus/moonsh/jsonl`](https://github.com/openlepus/moonsh/blob/main/jsonl/README.md#version-1) | 向 CI 或 AI Agent 发送 JSON Lines v1 事件。设置 `logs=true` 可同时接收命令输出。 |

传入 `reporter=@sh.reporters([@console.tree, events])` 即可让终端和 AI Agent 同时跟踪一次执行。将 JSON Lines 报告器 `events` 配置为写入单独的输出流。

## 检查计划与读取结果

执行前检查依赖，执行后用原来的任务变量查询结果。需要读取结果时，将 `Run` 换成 `let @sh.Report(report) = sh[plan]`。计划只执行一次，即使任务失败也能取得 `RunReport`。

每次直接查询都会校验整个计划。需要多次查询时，先用 `let view = plan.inspect()` 生成一份快照，再调用 `view.contains(archive)` 和 `view.requires(archive, tests)`。后续提交执行时会重新解析计划。

| 操作 | 语义 |
| --- | --- |
| `plan.validate()` | 检查循环依赖和作用域冲突，不启动任务。 |
| `plan.contains(archive)` | 按任务身份判断计划是否包含打包任务。 |
| `plan.requires(archive, tests)` | 检查打包是否直接或间接依赖测试。两个任务均须在计划中。 |
| `report[archive]` | 返回 `TaskResult?`。已选入计划的任务包含结果 `outcome` 和可选耗时 `duration_ms`。 |
| `report.entries()` | 按首次出现的顺序遍历 `(node, result)`。共享任务只出现一次。 |
| `report.elapsed_ms()` | 读取本次运行的总耗时（毫秒），包括排队与清理时间。并行任务重叠的时间只计算一次。 |
| `report.check()` | 读取结果后重新抛出原始任务错误，成功时直接返回。 |

在[词表示例](https://github.com/openlepus/moonsh/blob/main/examples/selection/README.md)中，查询未选入计划的任务会返回 `None`。已选入但因前置任务失败而跳过的任务仍有记录，状态为 `Skipped`，耗时为空。已执行任务的耗时可以是 0 毫秒。

## API 速查

<details>
<summary>模式匹配 · 捕获输出、启动后台任务和等待结果</summary>

MoonBit 的 `let` 语句支持[模式匹配](https://docs.moonbitlang.cn/language/fundamentals.html#pattern-matching)。在 `let Step(p) = sh <+ "moon build"` 中，`Step(p)` 是模式，`p` 绑定到一个 `Plan`。Moonsh 根据等号左侧的模式确定执行时机和返回值。

构造器可带包名前缀，如 `@sh.Step(p)`。在文件顶部通过 `using @sh {type Step, type Job}` 导入相应类型后，可直接写 `Step(p)` 和 `Job(h)`。枚举构造器 `Run` 写作 `@sh.Run`。

| 模式 | 适用输入 | 绑定类型 | 行为 |
| --- | --- | --- | --- |
| `Step(p)` | 全部 | `Plan` | 定义任务，暂不执行。输入为句柄时，任务只负责等待。 |
| `@sh.Run` | 全部 | 无 | 等待执行完成，失败时抛出错误。 |
| `Report(r)` | 函数、计划 | `RunReport` | 等待执行完成，任务失败时也能取得报告。调用 `r.check()` 可重新抛出原始错误。 |
| `Spawn(h)` | 全部 | `Handle[Unit]` | 启动后台任务。 |
| `Job(h)` | 命令 | `Handle[String]` | 启动后台命令并捕获标准输出。 |
| `Await(s)` | 函数、计划、句柄 | `String?` | 执行函数或计划，或等待已有句柄。`Job` 句柄返回 `Some(输出)`，其余返回 `None`。 |
| `Line(s)` | 命令 | `String` | 执行并捕获标准输出，移除末尾所有 LF，保留内部换行。 |
| `Text(s)` | 命令 | `String` | 执行并捕获标准输出，保留末尾换行。 |
| `Cmd(c)` | 命令 | `@process.Cmd` | 构造可复用的进程命令，暂不执行。 |

`let @sh.Job(h) = sh <+ "git status --short"` 启动命令，`let @sh.Await(s) = sh[h]` 等待结果。直接调用 `h.wait()` 可取得原始类型的结果（`String` 或 `Unit`）。重复等待同一句柄不会重新执行任务。`@sh.script` 返回前会等待所有子任务结束。

</details>

<details>
<summary>运算符与参数 · 复用任务、连接管道和传递参数</summary>

| 语法 | 语义 |
| --- | --- |
| `sh <+ "cmd"` | 构造命令模板，由等号左侧的模式决定如何执行。 |
| `sh[f]`、`sh[p]`、`sh[h]` | 接受 `async () -> Unit` 函数、计划或已启动任务的句柄。 |
| `a + b`、`@sh.seq(steps)` | 串行组合。前置任务失败时跳过后续任务。 |
| `a & b`、`@sh.par(steps)` | 并行组合。实际并发度受依赖关系和并发上限约束。 |
| `sh <+ "a \| b"` | 将进程 `a` 的标准输出连接到进程 `b` 的标准输入。整条管道占用一个并发名额。 |
| `@sh.wait <\| h` | MoonBit 函数应用语法，等价于 `@sh.wait(h)`。 |

同一计划中，`p & p` 共享一次执行，`p & p.refresh()` 创建两个独立任务。`p + p` 构成自依赖，重复执行应写作 `p + p.refresh()`。混用 `+` 和 `&` 时用括号明确分组。

命令模板中的字面量 `|` 连接进程管道，换行分隔顺序执行的命令。例如，`sh <+ "printf %s \{name} | sort"` 中的 `name` 即使包含空格或管道符，仍是一个参数。`String` 和 `Int32` 可嵌入参数，`Array[String]` 必须独占一个参数位置，展开后每个元素对应一个参数。

Moonsh 直接启动进程。模板不支持 Shell 引号、重定向、通配符展开、命令替换或 `&&`。动态程序路径或显式参数列表使用 `sh.command(program, args)`。[子进程的 `PATH`](https://github.com/openlepus/moonsh/blob/main/docs/known-issues.md#a-private-path-may-select-the-wrong-program) 不一定影响启动时的程序查找。需要指定可执行文件时，请传入绝对路径。

</details>

<details>
<summary>执行控制 · 任务配置、并发、超时与输出</summary>

| API | 用途 |
| --- | --- |
| `@sh.task(label, work)`、`let Step(p) = sh.stage(label)[work]` | 将 `async () -> Unit` 闭包定义为具名任务。闭包自行管理运行环境。 |
| `@sh.action(label, f, input)`、`@sh.step(label, cmd)` | 将带参数的异步函数或已有命令封装为具名计划。 |
| `@sh.context()`、`ctx["Build"] <+ "moon build"` | 在同步函数中构造命令或计划。 |
| `sh.at(dir)`、`sh.env(vars)`、`sh.accept([0, 1])` | 为新命令设置工作目录、环境变量和允许的退出码。默认仅接受退出码 0。 |
| `plan.within(ms)`、`plan.run(jobs=2)` | 设置包含排队时间的超时，或直接执行计划。每次提交独立限制并发数，默认为 2。 |
| `@sh.script(workflow, jobs=2, shared=true)` | 多次提交的任务与直接执行的命令共享两个并发名额。一条管道占用一个名额。 |
| `sh.scope(label, child => { ... })` | 在嵌套脚本中[提交并等待子任务](https://github.com/openlepus/moonsh/blob/main/examples/sharing/README.md#share-a-job-limit)，等待时不占用共享名额。适用于 `jobs=1` 等场景。 |
| `@sh.script(workflow, reporter=@console.plain)` | 导入 [`openlepus/moonsh/console`](https://github.com/openlepus/moonsh/blob/main/console/README.md)，逐行输出进度、带任务标识的命令日志和含耗时的执行报告。 |
| `plan.run(reporter=@console.tree)` | 在任务树中查看状态、耗时和最近的日志。需要完整日志时使用 Plain。CI 和重定向场景自动切换为 Plain。 |
| `@jsonl.reporter(write_line, logs=true, on_error~)` | 向专用通道发送 [JSON Lines](https://github.com/openlepus/moonsh/blob/main/jsonl/README.md)。省略 `logs=true` 时仅发送生命周期事件。子进程输出可能包含敏感或不可信的文本。 |
| `@sh.reporters([@console.tree, events])` | 在终端展示任务树，同时向独立通道发送同一次执行的事件。 |
| `@sh.capture(cmd, max_bytes=65536)`、`@sh.ok(cmd)` | 捕获 UTF-8 输出或判断退出码是否可接受。超过捕获上限时抛出 `OutputTooLarge`，启动失败时传播错误。 |

</details>

<details>
<summary>计划快照、执行报告与自定义 Reporter</summary>

- 用 `plan.preview()` 或 `plan.render(Tree)` 预览任务树，用 `plan.render(Mermaid)` 或 `plan.render(Dot)` 导出依赖图。
- 多次查询同一份计划快照时，用 `let view = plan.inspect()`。检查所有同名任务时遍历 `view.find(label)`。参阅[依赖检查](https://github.com/openlepus/moonsh/blob/main/docs/design.md#inspect-a-selected-plan)。
- 用 `report.succeeded()`、`report.failed()` 和 `report.cause()` 判断执行结果。同步回调可以通过 `report.outcome(node)` 和 `report.duration_ms(node)` 查询节点。用 `report.id()` 与 `node.id()` 关联同一次执行中的事件。
- 用 `plan.run(on_progress=…, on_report=…)` 观察执行过程，或编写[自定义 Reporter](https://github.com/openlepus/moonsh/blob/main/docs/design.md#reporters)。执行失败时，`plan.run()` 会在报告送达后抛出错误。

</details>

## 更多示例

- [检查任务选择并读取执行结果](https://github.com/openlepus/moonsh/blob/main/examples/selection/README.md)
- [使用 `Spawn` 和 `Await` 调度命令与函数](https://github.com/openlepus/moonsh/blob/main/examples/composition/README.md)
- [共享任务或通过 `refresh()` 创建独立副本](https://github.com/openlepus/moonsh/blob/main/examples/sharing/README.md)
- [预览、导出或执行同一计划](https://github.com/openlepus/moonsh/blob/main/examples/inspection/README.md)
- [按 Git 变更选择检查项并验证源码包](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md)
- [通过 AI Agent 定位失败任务的 stderr](https://github.com/openlepus/moonsh/blob/main/examples/agent_events/README.md)

[已知问题](https://github.com/openlepus/moonsh/blob/main/docs/known-issues.md) · [设计与参考资料（英文）](https://github.com/openlepus/moonsh/blob/main/docs/design.md) · [兼容性](https://github.com/openlepus/moonsh/blob/main/docs/design.md#compatibility) · [贡献指南](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md) · [Apache-2.0](https://github.com/openlepus/moonsh/blob/main/LICENSE)
