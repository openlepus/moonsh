# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

[English](https://github.com/openlepus/moonsh/blob/main/README.mbt.md) · 简体中文

**Moonsh 可以把 Shell 命令和 MoonBit 函数组合成一份执行计划。** 比如，昨晚备份的两份文档，今天能完整恢复吗？

```moonbit nocheck
let backup = archive_docs & hash_originals
let restore = extract_backup + verify_files
let @sh.Run = sh[backup + restore]
```

打包和计算校验和都只读取原文件，可以并行执行（`&`）。等两项都成功后，再按顺序解压、逐一核对恢复出来的文件（`+`）。任一步失败，计划就会报错。

Moonsh 通过 `moonbitlang/core/async/process` 直接启动程序。在 Linux 上使用 MoonBit 稳定版即可通过 `moonrun` 运行 Wasm，也可以编译为 Native。CI 还会用 nightly 检查 LLVM 兼容性。浏览器环境无法启动本机进程。

## 快速上手

检出 `main` 后，在仓库根目录任选一个示例运行。两个示例都使用本地样例数据，可能用到尚未发布到 Mooncakes 的功能。

```sh
moon run --deny-warn cmd/verify_backup
moon run --deny-warn cmd/incident_report
```

### 两份文档都能从备份中完整恢复吗？

[备份恢复演练](https://github.com/openlepus/moonsh/tree/main/cmd/verify_backup)需要 `tar` 和 `sha256sum`。程序在临时目录中创建 `guide.md` 和 `release notes.md`，模拟备份，再解压到空目录。两行 `OK` 表示恢复出来的两份文档都与原件一致。文件丢失或内容变化都会让最后一步失败。程序退出时会清理临时文件。

```text
sequence
  parallel
    Back up both documents
      $ tar -cf ../docs.tar -- <args>
    Record original checksums [MoonBit]
  sequence
    Restore into an empty directory
      $ tar -xf ../docs.tar
    Compare restored files with the originals
      $ sha256sum -c ../original.sha256
guide.md: OK
'release notes.md': OK
Backup verified. Both restored documents match the originals.
```

预览会在执行前列出每个步骤的名称。MoonBit 函数读取**原始文档**生成校验清单，最后一条命令用它逐一核对解压后的文件。文件列表通过插值传入，含空格的 `release notes.md` 仍是一个完整的参数。

[可执行包](https://github.com/openlepus/moonsh/blob/main/cmd/verify_backup/moon.pkg)导入 `"openlepus/moonsh" @sh`、`async/fs` 和 `async/stdio`，源码中用 `using @sh {type Step, type Text}` 引入两种结果类型。

```moonbit nocheck
///|
fn restore_check(shell : @sh.Shell, root : String) -> @sh.Plan raise {
  let source = shell.at(root + "/source")
  let restored = shell.at(root + "/restored")
  let files = ["guide.md", "release notes.md"]

  async fn write_manifest(paths : Array[String]) -> Unit {
    let Text(checksums) = source <+ "sha256sum -- \{paths}"
    @fs.write_text(root + "/original.sha256", checksums)
  }

  let Step(archive_docs) = source.stage("Back up both documents") <+
    "tar -cf ../docs.tar -- \{files}"
  let hash_originals = @sh.action(
    "Record original checksums", write_manifest, files,
  )
  let Step(extract_backup) = restored.stage("Restore into an empty directory") <+
    "tar -xf ../docs.tar"
  let Step(verify_files) = restored.stage(
    "Compare restored files with the originals",
  ) <+
    "sha256sum -c ../original.sha256"
  (archive_docs & hash_originals) + (extract_backup + verify_files)
}
```

### 服务器报错，应该先查哪个接口？

[故障排查报告](https://github.com/openlepus/moonsh/tree/main/cmd/incident_report)需要 `printf`、`cut`、`sort` 和 `wc`。这一分钟有 7 次请求，其中一个客户端重试了结账请求，还有一次图标请求返回 404。报告统计 5xx 响应次数、受影响的客户端数量，并找出失败次数最多的接口。

```text
HTTP 5xx responses    4 of 7
Affected clients      3
Check first           /api/checkout
Failures on route     3
Clients on route      2
```

建议先查 `/api/checkout`。4 次服务器错误中有 3 次发生在这个接口，影响了 2 个不同的客户端。重试会增加失败次数，同一个客户端只计一次。404 不计入服务器错误。如果没有 5xx，程序直接报告结果，跳过后续管道。

每行日志用制表符分隔时间、客户端、路径和状态码。示例用 `using @sh {type Job, wait}` 导入任务类型和等待函数。MoonBit 先筛出失败请求，再启动三个后台任务，分别对失败路径排序、统计受影响的客户端数量、列出不重复的客户端和路径组合。第一次 `wait` 之前，三条管道都已启动。样例数据很小，可以作为命令参数传入。大型日志适合从文件流式读取。

```moonbit nocheck
///|
async fn incident_report(shell : @sh.Shell, rows : Array[String]) -> String {
  let failures = rows.filter(is_server_error)
  if failures.is_empty() {
    return "No HTTP 5xx responses. Requests checked = \{rows.length()}"
  }

  // Keep retries in the request count, but count each affected client once.
  let sh = shell.env({ "LC_ALL": "C" })
  let format = "%s\n"
  let Job(failed_routes) = sh <+ "printf \{format} \{failures} | cut -f3 | sort"
  let Job(affected_clients) = sh <+
    "printf \{format} \{failures} | cut -f2 | sort -u | wc -l"
  let Job(clients_by_route) = sh <+
    "printf \{format} \{failures} | cut -f2,3 | sort -u"

  let (endpoint, peak) = most_frequent_failure(wait <| failed_routes)
  let affected = (wait <| affected_clients).trim()
  let pairs = wait <| clients_by_route
  let impacted = pairs
    .split("\n")
    .count_if(pair => pair.has_suffix("\t\{endpoint}"))
  (
    $|HTTP 5xx responses    \{failures.length()} of \{rows.length()}
    $|Affected clients      \{affected}
    $|Check first           \{endpoint}
    $|Failures on route     \{peak}
    $|Clients on route      \{impacted}
  )
}
```

## 选择执行方式和结果

等号左侧的模式决定返回什么结果。命令、具名函数和计划都支持以下三种模式。

| 用途 | 命令 | 具名函数 | 计划 |
| --- | --- | --- | --- |
| 描述待执行的任务 | `let Step(p) = sh <+ "tar -tf \{archive}"` | `let Step(p) = sh[verify_guide]` | `let Step(p) = sh[plan]` |
| 执行并等待完成 | `let @sh.Run = sh <+ "tar -tf \{archive}"` | `let @sh.Run = sh[verify_guide]` | `let @sh.Run = sh[plan]` |
| 启动后台任务 | `let Spawn(t) = sh <+ "tar -tf \{archive}"` | `let Spawn(t) = sh[verify_guide]` | `let Spawn(t) = sh[plan]` |

`Step` 只保存任务描述。预览不会启动命令，也不会调用具名函数。每次运行计划都会重新执行任务，重复调用 `wait <| t` 则会得到同一个任务的结果。即使丢弃了任务句柄，脚本退出前也会等待未完成的任务。任务失败时，同组的其他任务会被取消。

`sh[verify_guide]` 接受类型为 `async () -> Unit` 的具名函数。函数可以捕获局部变量，也可以运行其他命令。构造计划时可以计算不产生副作用的输入，把有副作用的操作留在函数体内。如果计划捕获了当前脚本的接收者 `sh`，就必须在该脚本的作用域内执行完毕。只包含独立命令的计划可以在作用域结束后继续使用。

动态生成的任务列表可以用 `@sh.seq(steps)` 或 `@sh.par(steps)` 组合。两者都会在构造时复制列表。每次提交的计划默认最多同时执行两个任务，可用 `@sh.script(verify_backup, jobs=4)` 或 `plan.run(jobs=4)` 调整。每个单独的 `Spawn` 都会启动一次独立运行。要让多个任务共享同一并发上限，请先组合，再提交整个计划。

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

`Await` 用于索引表达式。对 `sh[plan]` 或 `sh[verify_guide]` 使用时，它会像 `Run` 一样执行任务并等待完成，结果为 `None`。要直接捕获 `sh <+ "…"` 的输出，请使用 `Line` 或 `Text`。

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

在脚本中用 `sh.stage("Copy the user guide")` 给命令命名。在同步辅助函数中，可先用 `@sh.context()` 创建上下文，再写 `ctx["Create distribution directory"]`。两种写法得到的都是 `@sh.Plan`，可以直接与 MoonBit 函数任务组合。预览和错误信息都会显示阶段名称。

```mbt check
///|
async test "stage a document and verify its contents in MoonBit" {
  let dir = @fs.tmpdir(prefix="moonsh-stage")
  defer @fs.remove(dir, recursive=true)
  let ctx = @sh.context().at(dir)
  let name = "user guide.md"
  @fs.write_text(dir + "/" + name, "# Guide\n")
  let create_dist : @sh.Plan = ctx["Create distribution directory"] <+
    "mkdir -p dist"
  async fn verify_guide() -> Unit {
    assert_eq(@fs.read_text(dir + "/dist/" + name), "# Guide\n")
  }

  async fn stage_user_guide(shell : @sh.Shell) -> Unit {
    let sh = shell.at(dir)
    let copy_guide : @sh.Plan = sh.stage("Copy the user guide") <+
      "cp -- \{name} dist/"
    let @sh.Step(check_contents) = sh[verify_guide]
    let stage_for_distribution = create_dist + copy_guide + check_contents
    assert_true(
      stage_for_distribution.preview().contains("Copy the user guide"),
    )
    assert_false(stage_for_distribution.preview().contains(name))
    assert_false(@fs.exists(dir + "/dist"))
    let @sh.Spawn(staging) = sh[stage_for_distribution]
    let @sh.Await(_) = sh[staging]
  }

  @sh.script(stage_user_guide)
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
  for
    (file, label) in [
      ("guide.md", "Check the user guide"),
      ("notes.md", "Check release notes"),
      ("index.md", "Check the documentation index"),
    ] {
    @fs.write_text(dir + "/" + file, "# Documentation\n")
    checks.push(ctx[label] <+ "test -s \{file}")
  }
  let validate_docs = @sh.par(checks).within(3000)
  assert_true(validate_docs.preview().contains("test -s <arg>"))
  validate_docs.run(jobs=2)
}
```

嵌套的并行任务组共享并发上限。每条管道或每个 MoonBit 函数任务占用一个并发名额。超时限制覆盖整个子计划，包括排队时间。任务取消后，调度器会等待清理完成。`StageError` 包含失败阶段的标签。预览会隐藏通过插值传入的命令参数，标签和直接写入的文本仍然可见。程序本身的输出也可能包含敏感数据。

使用 `@sh.action(label, function, input)` 可以延迟执行具名的 MoonBit 异步函数。构造计划时会立即计算输入值。请将有副作用的操作放在函数体内，以免预览时触发。

## 模板生命周期

Moonsh 使用编译器为 `<+` 生成的插值回调。请立即绑定每个模板的结果，并为并发构造命令的各个任务分别创建接收者。避免在同一接收者上嵌套写入。插值中断后，请新建接收者再重试。每次使用 `sh.stage("label")` 或 `ctx["label"]` 都会创建独立的模板写入器。直接在脚本接收者上使用 `sh <+` 需要异步函数。

## GitHub Actions

本地和[工作流步骤](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#jobsjob_idsteps)可以运行同一个程序。检出仓库并安装 MoonBit 稳定版后，下面的步骤会运行当前检出版本中的示例。

```yaml
- name: Restore and verify a documentation backup
  run: moon run --deny-warn cmd/verify_backup
- name: Locate the route with the most HTTP 5xx responses
  run: moon run --deny-warn cmd/incident_report
```

在自己的项目中，将路径替换为自动化任务所在的包或 `.mbtx` 文件。让错误向上传播，运行器才能将步骤标记为失败。运行器矩阵、权限、密钥和发布环境由 Actions 管理。用 Moonsh 编排单个作业内的依赖和并发。需要分别显示检查状态时，请拆成多个步骤。

## 设计限制与后续调整条件

以下选择已在稳定版 `moon 0.1.20261207` 上验证。将来稳定版编译器能在普通 MoonBit 源码中表达相同行为时，可以重新评估这些选择。

| 当前写法 | 原因 | 可重新评估的条件 |
| --- | --- | --- |
| `sh <+ "echo \{value}"` | 写入器分别接收字面文本和带类型的值。`[]` 中的普通字符串插值会丢失参数边界。 | 参数位置支持能保留每一处插值的类型化模板字面量 |
| `sh[verify_guide]` 和 `sh[plan]` | 裸函数类型无法直接实现自定义 trait。MoonBit 可以将函数隐式包装进单字段结构体，让同一索引同时支持函数和计划。 | 函数类型可实现 trait，或能按参数类型重载索引 |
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
