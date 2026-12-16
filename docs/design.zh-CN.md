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

解析器只支持有限的命令语法，无法执行任意 Shell 源码。调度器每次都会执行给定的任务树，不会自动去重或缓存构建结果。Moonsh 预览只隐藏插值，无法隐藏程序输出或直接写入字面文本与标签的数据。

## 设计参考

- [Bun Shell](https://bun.com/docs/runtime/shell) 启发了 Moonsh 将插值字符串视为参数数据的做法。Moonsh 通过 [MoonBit 模板写入语法](https://www.moonbitlang.com/updates/2026/06/08/moonbit-0-10-0-release)实现这一点。
- [Boot 任务](https://github.com/boot-clj/boot/wiki/Tasks)通过组合 Clojure 中间件函数来编排工作。Moonsh 借鉴了组合结果仍可作为任务复用的思路，并将结果表示为计划。
- Andrey Mokhov、Neil Mitchell 和 Simon Peyton Jones 的 [*Build Systems à la Carte*](https://www.microsoft.com/en-us/research/publication/build-systems-la-carte/)（ICFP 2018）区分了任务调度与重新构建决策。Moonsh 负责调度显式指定的任务，增量构建决策交给所调用的工具。
- MoonBit 的[运算符表](https://docs.moonbitlang.com/en/stable/language/methods.html#operator-overloading)和 [E4053](https://docs.moonbitlang.com/en/stable/language/error_codes/E4053.html) 说明了影响这些 API 设计的运算符和 trait 限制。
