# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

[English](https://github.com/openlepus/moonsh/blob/main/README.mbt.md) · 简体中文

**Moonsh 是嵌入 MoonBit 的可组合 Shell DSL。** 把命令、管道和 MoonBit 函数组合成可复用的计划，在本地和 CI 中运行。

## 编译成功后，并行执行测试和文档生成

```moonbit nocheck
///|
using @sh {type Step}

///|
async fn build(sh : @sh.Shell) -> Unit {
  let Step(compile) = sh <+ "moon build"
  let Step(tests) = sh <+ "moon test"
  let Step(docs) = sh <+ "moon doc"

  let @sh.Run = sh[compile + (tests & docs)]
}

///|
async fn main {
  @sh.script <| build
}
```

`Step` 只定义任务，直到 `@sh.Run` 才开始执行。这里用 `+` 指定先后顺序，用 `&` 组合并行任务。编译失败时，Moonsh 会跳过测试和文档生成。

## 快速上手

在 Linux 上使用稳定版 MoonBit，在项目根目录执行 `moon add openlepus/moonsh`。将上面的代码保存为 `cmd/checks/main.mbt`，在同一目录创建 `moon.pkg`。

```text
import {
  "openlepus/moonsh" @sh,
}

pkgtype(kind: "executable")
```

在模块根目录运行 `moon run cmd/checks`。GitHub Actions 检出代码并安装 MoonBit 后，也可以执行同一条命令。Moonsh 支持通过 `moonrun` 运行 Wasm，也支持 Native。

## 选择执行方式

命令写成 `sh <+ "…"`，类型为 `async () -> Unit` 的具名函数写成 `sh[verify]`，组合好的计划写成 `sh[plan]`。等号左侧的模式决定执行方式和返回值。三种输入都支持 `Step`、`@sh.Run` 和 `Spawn`。`Job`、`Line`、`Text` 和 `Cmd` 只适用于命令。按需导入名称，例如 `using @sh {type Step, type Job, type Await, wait}`。

| 写法 | 效果 |
| --- | --- |
| `let Step(p)` | 生成计划，稍后在异步函数中调用 `p.preview()` 预览或 `p.run()` 执行。 |
| `let @sh.Run` | 立即执行，实时显示输出并等待完成。 |
| `let Spawn(t)` | 启动后台任务，实时显示输出。 |
| `let Job(t)` | 在后台执行命令，捕获 UTF-8 标准输出。 |
| `let Await(s) = sh[t]` | 等待已有任务。`Job` 返回 `Some(text)`，`Spawn` 返回 `None`。 |
| `let Line(s)` / `let Text(s)` | 立即捕获命令输出。`Line` 去掉末尾的换行符 LF，`Text` 保留原文。 |
| `let Cmd(c)` | 构造可复用的进程命令。 |

用 `wait <| t` 可以直接取得 `String` 或 `Unit`。重复等待不会重新执行任务。脚本退出前会等待所有任务结束，任务失败会取消同组的其他任务。

## 参数和管道

插入的字符串保留在一个参数内。独占参数位置的 `Array[String]` 会展开成多个独立参数。只有直接写在模板里的竖线才会连接进程。

```mbt check
///|
async test "wait for a pipeline without splitting an argument" {
  async fn uppercase(sh : @sh.Shell) -> Unit {
    let title = "guide | notes"
    let @sh.Job(output) = sh <+ "printf %s \{title} | tr a-z A-Z"
    let @sh.Await(result) = sh[output]
    assert_eq(result, Some("GUIDE | NOTES"))
  }

  @sh.script <| uppercase
}
```

Moonsh 直接启动程序，不支持 Shell 引号、重定向、通配符展开、命令替换或 `&&`。动态指定程序路径或精确控制参数列表时，用 `sh.command(program, args)`。

## 计划与配置

- 用 `sh.stage("Build") <+ "moon build"` 给步骤命名。同步辅助函数可以用 `@sh.context()` 创建上下文，再写 `ctx["Build"]`。预览会隐藏插值参数，标签和字面文本仍然可见。
- 用 `@sh.seq(steps)` 或 `@sh.par(steps)` 组合动态列表。`plan.within(3000).run(jobs=2)` 为整个计划设置三秒超时和两个并发名额。每个计划单独计算并发上限，默认为两个任务。
- 用 `sh.at(dir)`、`sh.env(vars)`、`sh.accept([0, 1])` 设置工作目录、环境变量和允许的退出码。默认只有退出码零表示成功。
- 捕获输出的默认上限是 65,536 字节，可通过 `@sh.capture(cmd, max_bytes=1024)` 调整。用 `@sh.ok(cmd)` 判断退出状态时，程序启动错误仍会向上传播。

## 示例

- [验证文档备份能否完整恢复](https://github.com/openlepus/moonsh/blob/main/cmd/verify_backup/README.zh-CN.md)
- [定位 HTTP 5xx 故障](https://github.com/openlepus/moonsh/blob/main/cmd/incident_report/README.zh-CN.md)

[设计限制与参考资料](https://github.com/openlepus/moonsh/blob/main/docs/design.zh-CN.md) · [贡献指南](https://github.com/openlepus/moonsh/blob/main/CONTRIBUTING.md) · [Apache-2.0](https://github.com/openlepus/moonsh/blob/main/LICENSE)
