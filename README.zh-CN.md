# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

[English](https://github.com/openlepus/moonsh/blob/main/README.mbt.md) · 简体中文

**Moonsh 是面向 MoonBit 的通用任务编排 DSL。** 用同一套语法调度 Shell 命令和 MoonBit 函数。`+` 表示顺序执行，`&` 允许并行执行。

编译成功后，测试和 API 文档生成可以并行执行。

```moonbit nocheck
///|
async fn build(sh : @sh.Shell) -> Unit {
  let Step(compile) = sh <+ "moon build"
  let Step(tests) = sh <+ "moon test"
  let Step(docs) = sh <+ "moon doc --target-dir _build/api"

  let @sh.Run = sh[compile + (tests & docs)]
}
```

`Step` 定义任务，`Run` 执行计划。将[完整脚本](examples/composition/checks.mbtx)保存为 `tools/checks.mbtx`，在 MoonBit 项目根目录运行 `moon run tools/checks.mbtx`。

![并行任务下方实时显示日志，成功后折叠为行数。测试失败时保留差异并跳过打包。](assets/workflow.gif)

[运行示例](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md#preview-and-run)包含三项独立检查，最多同时执行两项。打包任务逐个校验 ZIP 中的文件，任务下方滚动显示最近三行日志，成功后折叠为一行摘要。第二次运行故意让测试失败，任务树保留了预期值与实际值的差异，并标明打包已跳过。

向 `@sh.script` 或 `plan.run` 传入 `reporter=@console.tree` 即可显示实时任务树。在 CI 环境中，[控制台组件](https://github.com/openlepus/moonsh/blob/main/console/README.md)自动切换为逐行输出。

## 构建流水线示例

测试与 API 文档生成共享同一个构建任务，测试还依赖格式检查。两条分支都成功后，流水线生成源码包，并由 MoonBit 闭包将文件名和 Git 提交哈希写入清单。

```moonbit nocheck
///|
fn pipeline(sh : @sh.Shell, rev : String) -> @sh.Plan raise {
  let Step(format) = sh.stage("Check formatting") <+ "moon fmt --check"
  let Step(compile) = sh.stage("Build") <+ "moon build --deny-warn"
  let Step(tests) = sh.stage("Tests") <+ "moon test --deny-warn"
  let Step(docs) = sh.stage("API docs") <+ "moon doc --target-dir _build/api"
  let Step(zip) = sh.stage("ZIP") <+ "moon package --target-dir _build/\{rev}"
  let Step(manifest) = sh.stage("Artifact manifest")[write_manifest(rev)]

  let verify = (format & compile) + tests
  let document = compile + docs
  (verify & document) + zip + manifest
}
```

[完整示例](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md#generate-an-artifact-manifest)包含 `write_manifest` 的定义、依赖图和运行方法。`stage` 用于指定公开的任务名称，省略时使用默认名称。

## API 速查

同一条命令，等号左侧的模式决定何时执行以及返回什么。

| 写法 | 效果 |
| --- | --- |
| `let Step(read) = sh <+ "git rev-parse HEAD"` | 定义任务，等待调度。 |
| `let Line(rev) = sh <+ "git rev-parse HEAD"` | 立即执行并读取提交哈希。 |
| `let @sh.Run = sh <+ "git rev-parse HEAD"` | 立即执行，直接输出提交哈希。 |
| `let Step(save) = sh[save_results]` | 将 MoonBit 异步函数定义为待调度的任务。 |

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
<summary>执行控制 · 并发、超时、进度、报告和依赖查询</summary>

| API | 用途 |
| --- | --- |
| `@sh.task(label, work)`、`let Step(p) = sh.stage(label)[work]` | 将 `async () -> Unit` 闭包定义为具名任务。闭包自行管理运行环境。 |
| `@sh.action(label, f, input)`、`@sh.step(label, cmd)` | 将带参数的异步函数或已有命令封装为具名计划。 |
| `@sh.context()`、`ctx["Build"] <+ "moon build"` | 在同步函数中构造命令或计划。 |
| `sh.at(dir)`、`sh.env(vars)`、`sh.accept([0, 1])` | 为新命令设置工作目录、环境变量和允许的退出码。默认仅接受退出码 0。 |
| `plan.within(ms)`、`plan.run(jobs=2)` | 设置包含排队时间的超时，或直接执行计划。每次提交独立限制并发数，默认为 2。 |
| `@sh.script(workflow, reporter=@console.plain)` | 导入 [`openlepus/moonsh/console`](https://github.com/openlepus/moonsh/blob/main/console/README.md)，逐行输出进度、带任务标识的命令日志和含耗时的执行报告。 |
| `plan.run(reporter=@console.tree)` | 在任务树中查看状态、耗时和最近的日志。需要完整日志时使用 Plain。CI 和重定向场景自动切换为 Plain。 |
| `@jsonl.reporter(write_line, logs=true, on_error~)` | 向专用通道发送 [JSON Lines](https://github.com/openlepus/moonsh/blob/main/jsonl/README.md)。省略 `logs=true` 时仅发送生命周期事件。子进程输出可能包含敏感或不可信的文本。 |
| `@sh.reporters([@console.tree, events])` | 在终端展示任务树，同时向独立通道发送同一次执行的事件。 |
| `let @sh.Report(report) = sh[plan]` | 通过 `report.succeeded()` 或 `report.failed()` 判断执行结果，按需调用 `report.check()`。 |
| `report[step]`、`report.lookup(step)` | 按任务身份查询执行结果和可选的耗时。未选入计划的任务返回 `None`。 |
| `report.duration_ms(node)` | 读取任务耗时（毫秒），不含排队时间。跳过或未选中的任务没有耗时记录。 |
| `plan.run(on_progress=show_progress)` | 每个实际执行的节点在开始和结束时分别通知 `(node, Started)` 和 `(node, Finished(outcome))`。跳过的节点不产生事件。 |
| `plan.run(on_report=show_results)` | 清理结束后调用一次 `show_results(report : @sh.RunReport)`。执行失败时也会交付报告，原有错误继续向上传播。 |
| `report.entries()` | 按计划顺序遍历 `(node, result)`，每个结果包含 `outcome` 和 `duration_ms`。未选入计划的任务没有记录。 |
| `report.id()`、`report.view()`、`report.cause()` | 获取本次执行的标识和依赖图，定位失败节点、超时范围或外部中断。 |
| `plan.render(Tree)`、`plan.render(Mermaid)`、`plan.render(Dot)` | 返回任务树或依赖图源码，不执行任务，也不打印结果。 |
| `plan.preview()`、`plan.inspect()` | 在执行前查看任务树或取得已校验的依赖图。 |
| `view.node(step)`、`view.find(label)` | 按任务标识查找单个节点，或按标签查找所有匹配的独立节点。 |
| `node.predecessors()`、`node.requires(other)` | 列出直接前置节点，或判断是否存在直接或间接依赖。 |
| `view.to_mermaid()`、`view.to_dot()` | 将同一依赖图导出为 Mermaid 或 Graphviz DOT 源码。 |
| `@sh.capture(cmd, max_bytes=65536)`、`@sh.ok(cmd)` | 捕获 UTF-8 输出或判断退出码是否可接受。超过捕获上限时抛出 `OutputTooLarge`，启动失败时传播错误。 |

[校验打包规则](https://github.com/openlepus/moonsh/blob/main/docs/design.md#inspect-a-selected-plan)时，可将打包任务命名为 `ZIP`，通过 `let view = plan.inspect()` 获取依赖图。`view.find("ZIP")` 应至少匹配一个任务。对每个匹配项检查 `output.requires(view.node(tests))`，确保独立副本也依赖测试。

[执行报告](https://github.com/openlepus/moonsh/blob/main/docs/design.md#run-reports)区分成功（`Succeeded`）、失败（`Failed(reason)`）、启动后被取消（`Cancelled`）和已选入计划但未启动（`Skipped`）。例如，测试失败后目录中可能仍有上次生成的 ZIP，可以通过打包节点的结果判断本次是否执行了打包。

</details>

## 更多示例

- [使用 `Spawn` 和 `Await` 调度命令与函数](https://github.com/openlepus/moonsh/blob/main/examples/composition/README.md)
- [共享任务或通过 `refresh()` 创建独立副本](https://github.com/openlepus/moonsh/blob/main/examples/sharing/README.md)
- [预览、导出或执行同一计划](https://github.com/openlepus/moonsh/blob/main/examples/inspection/README.md)
- [按 Git 变更选择检查项并验证源码包](https://github.com/openlepus/moonsh/blob/main/examples/build_workflow/README.md)
- [通过 AI Agent 定位失败任务的 stderr](https://github.com/openlepus/moonsh/blob/main/examples/agent_events/README.md)

[已知问题](https://github.com/openlepus/moonsh/blob/main/docs/known-issues.md) · [设计与参考资料（英文）](https://github.com/openlepus/moonsh/blob/main/docs/design.md) · [贡献指南](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md) · [Apache-2.0](https://github.com/openlepus/moonsh/blob/main/LICENSE)
