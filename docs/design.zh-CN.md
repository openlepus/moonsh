# Moonsh DSL 设计

[English](design.md) · 简体中文 · [Moonsh](../README.zh-CN.md)

## 模板生命周期

Moonsh 使用编译器为 `<+` 生成的插值回调。请立即绑定每个模板的结果，并为并发构造命令的各个任务分别创建接收者。避免在同一接收者上嵌套写入。插值中断后，请新建接收者再重试。每次使用 `sh.stage("label")` 或 `ctx["label"]` 都会创建独立的模板写入器。直接在脚本接收者上使用 `sh <+` 需要异步函数。

## 设计限制与后续调整条件

以下选择已在稳定版 `moon 0.1.20261207` 上验证。将来稳定版编译器能在普通 MoonBit 源码中表达相同行为时，可以重新评估这些选择。

| 当前写法 | 原因 | 可重新评估的条件 |
| --- | --- | --- |
| `sh <+ "echo \{value}"` | 写入器分别接收字面文本和带类型的值。`[]` 中的普通字符串插值会丢失参数边界。 | 参数位置支持能保留每一处插值的类型化模板字面量 |
| `sh[build]` 和 `sh[plan]` | 裸函数类型无法直接实现自定义 trait。MoonBit 可以将函数隐式包装进单字段结构体，让同一索引同时支持函数和计划。 | 函数类型可实现 trait，或能按参数类型重载索引 |
| `sh.stage("label")` | 脚本接收者的索引用于函数和计划。上下文只负责构造任务描述，可以用 `ctx["label"]` 设置名称。 | 同一接收者可以为字符串标签额外重载索引 |
| `let @sh.Run`、`wait <\| task` | 单独导入枚举类型不会将构造器带入作用域。`await` 是保留字。 | 支持导入构造器或提供原生等待任务的表达式 |
| `a + (b & c)`、`seq(steps)` | 严格警告模式下，混用运算符需要显式分组。列表可以容纳任意数量的步骤。 | 混用运算符时可以无歧义地分组，或支持用户定义的变长参数 |

解析器只支持有限的命令语法，无法执行任意 Shell 源码。预览会隐藏插值，标签、字面文本和程序输出仍可能暴露数据。

## 从计划检查到依赖调度

**已发布的 v0.2.0** 使用[调度器](../schedule.mbt)遍历[计划树](../plan.mbt)。每个出现位置都会独立调度。若单步计划 `p` 成功，`p & p` 会执行两次。每次提交都有独立的并发预算，嵌套分组共享该预算。一条管道或一个 MoonBit 动作占用一个名额。进入子树时开始计算超时，排队等待名额的时间也计入其中。

**规划中的破坏性变更**　在同一次运行中默认共享任务，需要独立执行时用 `refresh()`。[路线图](https://github.com/openlepus/moonsh/issues/22)将这项变更和下文的计划检查一起列入 [M1](https://github.com/openlepus/moonsh/issues/20)。已发布版本尚未提供这两项能力。交付前必须验证检查和执行使用同一套规则。

### M1a · 在一次运行中共享依赖

**计划（Plan）** 描述工作。**运行（Run）** 表示一次提交。**出现位置（Occurrence）** 保留一次引用在组合中的位置、所在分组和超时作用域。**节点（Node）** 是叶任务对应的调度单元。多个位置可以引用同一节点，每个节点每次运行至多启动一次。

构造步骤时确定节点身份。变量别名、`let Step(q) = sh[p]`、函数传参和计划组合都保留该身份。分别构造的两个步骤各自独立，即使它们使用相同的命令或 MoonBit 函数。标签、命令文本、闭包地址和树路径都不能充当节点身份。

| 计划 | 各步骤成功时的预期行为 |
| --- | --- |
| `p & p` | 两处引用，一个节点，执行一次。 |
| `p & p.refresh()` | 两个独立节点，允许并行执行。 |
| `let q = p.refresh()`，再组合 `q & q` | 两处引用共享同一份副本。 |
| `check + format + check.refresh()` | 格式化前后各检查一次。 |
| `g + g.refresh()` | 原图成功后，运行整张图的独立副本。 |

每次调用 `refresh()` 都返回一份惰性计划。每个原节点对应一个新身份，副本内部保留共享关系、顺序、标签和作用域。如果 `g` 的两个分支共用一次规范导出，原图和副本就各导出一次。原计划保持不变。闭包捕获的状态、文件和运行中的句柄仍保持原样。重复等待同一句柄只观察同一次执行。另一次提交有独立的执行状态。

**先收集依赖，再启动任务（扇入，Fan-in）。** 在 `(a + c) & (b + c)` 中，唯一的 `c` 必须等待两个前驱都成功。第一个分支到达时就启动会破坏另一分支的顺序。每个 `+` 的同步屏障都要保留。名额不足只会延迟执行，不会增加依赖。`seq` 和 `par` 遵循相同规则。

**启动前验证整张图。** 自依赖（`p + p`）、环（`check + format + check`）及超时或取消作用域冲突都应在任何任务启动前拒绝。检查和执行应通过公开标签和引用位置指出同一问题，并提示第二次检查可使用 `check.refresh()`。用 `(p & p).within(ms)` 可以让两处引用共用超时作用域。`p.within(ms) & p` 的超时归属不清，应在启动前拒绝。若需要独立执行，可以让第二个分支使用副本。

### M1b · 检查选定的计划

出现位置树描述**包含关系（Containment）**，有向无环图（DAG）描述执行节点之间的**先后约束（Precedence）**。同一个视图可以查询这两种关系。

契约测试依赖编译结果和导出的 API 规范，文档生成只依赖规范。假设已经定义了四个步骤，下面的拟议写法能验证这条规则，检查时不启动命令或 MoonBit 动作。

```moonbit
let verify = (compile & schema) + tests
let document = schema + docs
let pipeline = verify & document

let view = pipeline.inspect()
let export_node = view.node(schema)
let guide = view.node(docs)
assert_eq(view.nodes().length(), 4)
assert_eq(export_node.occurrences().length(), 2)
assert_true(view.node(tests).requires(export_node))
assert_true(guide.requires(export_node))
assert_false(guide.requires(view.node(compile)))
assert_true(view.node(tests).requires(view.node(compile)))
```

如果改写成 `(compile & schema) + (tests & docs)`，文档生成就必须等待编译完成。两种写法中的测试都依赖规范。前置关系取决于最终组合，因此查询需要使用选定计划的视图。

| 候选 API | 语义 |
| --- | --- |
| `pipeline.inspect()` | 验证计划，返回只读视图，原计划仍可执行。 |
| `view.root()` | 按声明顺序遍历出现位置树，查看类型、公开标签、有序子项、超时和每个叶子引用的节点。 |
| `view.nodes()`、`view.node(p)` | 枚举所有不同节点，或按构造身份定位一个叶任务。任务缺失或传入组合计划时明确报错。 |
| `view.find(label)` | 返回标签匹配的所有不同节点，包括独立副本。无匹配时返回空集合。 |
| `node.id()`、`node.occurrences()` | 将不透明标识关联到全部引用位置。重复检查同一份计划时标识保持稳定。 |
| `node.requires(other)` | 判断当前节点开始前，另一节点是否必须成功，包含间接依赖。有效图中节点不依赖自身。拒绝混用不同视图的引用。 |

再看一份打包计划。项目将所有打包步骤标记为 `Archive`，要求至少有一个打包节点，且**每个**打包节点都必须依赖测试，包括同名的独立副本。

```moonbit
let view = pipeline.inspect()
let required = view.node(tests)
let archives = view.find("Archive")
assert_true(archives.length() > 0)
for output in archives {
  assert_true(output.requires(required))
}
```

- `(tests + archive) & archive` 通过。两处引用指向同一个受测试保护的节点。
- `(tests + archive) & archive.refresh()` 是合法的图，但无法通过项目检查。独立副本没有测试前置条件。
- `tests + validate + archive` 通过间接依赖满足规则。反序或并行执行测试和打包则无法通过。

**API 评审要点**　现有 [Plan 表示](../plan.mbt)包装了异步函数，设计示例允许在异步上下文中调用 `inspect()`。承诺同步查询前，需要确认 `view.node(p)` 能直接取得构造身份，查找时不能执行任意用户代码。视图中不暴露回调、原始参数、插值和环境变量值。检查方法的命名仍可调整。

### M2 · 每个节点只记录一次结果

[执行报告](https://github.com/openlepus/moonsh/issues/21)按一次运行中的每个选定节点记录唯一终态，并关联到它的所有出现位置。提交两次 `p & p`，每次各产生一条结果。提交一次 `p & p.refresh()`，则产生两条结果。共享前置任务失败可以阻止多个后继任务。未通过图验证时不会启动任务。

运行中被中断的节点记为取消，排队期间始终未启动的节点记为跳过，构造计划时未选中的分支没有记录。超时应标明作用域，保留已完成节点的结果。取消清理结束后再生成最终报告。

### 执行引擎路线图

- **M3 · 执行策略。** 允许多次提交按需共享并发预算，各次运行的状态保持独立。用一个名额验证嵌套等待不会死锁。
- **M4 · DAG 调度。** 将空闲名额分给就绪节点，避免在拓扑层级间增加屏障。用两个名额运行上例，验证编译尚未完成时，规范一导出就可以开始生成文档。保留 M1 的依赖和 M2 的结果语义。
- **M5 · 资源与失败处理。** 在默认快速失败的基础上评估[资源池](https://ninja-build.org/manual.html#ref_pool)、作用域清理和继续执行策略。对于首个成功的组合 `(a | b) + c`，`c` 需要候选组中至少一项成功，任一单项都可以失败。在 `(a | b) & (b + c)` 中，`a` 胜出后要保留 `c` 仍需要的 `b`。隔离候选失败，并等待不再需要的工作完成清理。
- **M6 · 动态组合。** 区分从已知分支中选择任务和根据带类型的结果生成新任务。预览中标明执行前尚未确定的部分。

## 设计参考

- [sbt 的任务图](https://www.scala-sbt.org/1.x/docs/Task-Graph.html)展示了多个下游任务如何共享一次前置任务的执行。
- [Bun Shell](https://bun.com/docs/runtime/shell) 启发了 Moonsh 将插值字符串视为参数数据的做法。Moonsh 通过 [MoonBit 模板写入语法](https://www.moonbitlang.com/updates/2026/06/08/moonbit-0-10-0-release)实现这一点。
- [Boot 任务](https://github.com/boot-clj/boot/wiki/Tasks)通过组合 Clojure 中间件函数来编排工作。Moonsh 借鉴了组合结果仍可作为任务复用的思路，并将结果表示为计划。
- Andrey Mokhov、Neil Mitchell 和 Simon Peyton Jones 的 [*Build Systems à la Carte*](https://www.microsoft.com/en-us/research/publication/build-systems-la-carte/)（ICFP 2018）区分了任务调度与重新构建决策。Moonsh 负责调度显式指定的任务，增量构建决策交给所调用的工具。
- MoonBit 的[运算符表](https://docs.moonbitlang.com/en/stable/language/methods.html#operator-overloading)和 [E4053](https://docs.moonbitlang.com/en/stable/language/error_codes/E4053.html) 说明了影响这些 API 设计的运算符和 trait 限制。
