# 打包前应该运行哪些检查？

[English](README.md) · 简体中文 · [Moonsh 使用指南](../../README.zh-CN.md)

[示例模块](sample/) 用版本号生成压缩包文件名。开发时可以快速检查，CI 可以根据最新提交选择检查范围，测试通过后还可以在本地生成源码 ZIP。这些操作共用[同一个入口](main.mbt)，使用当前检出的 Moonsh 代码。

## 先预览，再运行

在 Linux 上使用稳定版 MoonBit，准备好 Git、`mktemp`、`cp` 和 `unzip`。请从仓库根目录开始，在同一个终端运行以下命令。先把模块复制到仓库外，让它拥有独立的 Git 历史和打包规则。Moonsh 的 [.moonignore](../../.moonignore) 会排除整个 `examples/` 目录。

```sh
project=$(mktemp -d)
cp -R examples/build_workflow/sample/. "$project"
moon run --deny-warn examples/build_workflow -- "$project" package
```

预览以 `within 60000 ms` 开头。嵌套的 `parallel` 组包含格式检查、编译和指南检查。`sequence` 确保三项检查全部通过后才测试，测试通过后才打包。只有传入 `--run` 才会启动计划中的步骤。整个计划共享两个并发名额，限时 60 秒。

```sh
moon run --deny-warn examples/build_workflow -- "$project" quick --run
moon run --deny-warn examples/build_workflow -- "$project" ci --run
moon run --deny-warn examples/build_workflow -- "$project" package --run
archive="$project/_build/publish/demo-release_name-0.1.0.zip"
moon run --deny-warn "$project/tools/verify_archive.mbtx" -- "$archive"
```

| 模式 | 预期结果 |
| --- | --- |
| `quick` | `moon fmt --check` 和 `moon build --deny-warn` 可以并行运行。 |
| `ci` | 同时用 MoonBit 函数检查 README 是否链接到非空的使用指南。随后示例模块的一项测试通过。 |
| `package` | CI 通过后打印 `Creating source archive`，再由 `moon package --list` 生成本地 ZIP，最后用 `unzip -tq` 检查完整性。示例未设置发布元数据，打包时会提示缺少仓库和许可证信息。 |
| `changed` | 确认本次提交只改了指定的文档时，仅检查指南。其他情况运行完整 CI，Git 查询报错时停止。 |

最后一条命令是独立的[冒烟检查](sample/tools/verify_archive.mbtx)，使用 Mooncakes 上的 Moonsh 0.2.0，首次运行可能需要联网。它验证 ZIP 完整性和六个预期文件，包括源码、测试和文档。[示例的打包规则](sample/.moonignore) 会排除 `tools/`，生成的构建目录也不会进入 ZIP。整个过程不会发布任何内容。

## 组合计划

`let Step(compile)` 定义带标签的命令。`@sh.action` 包装指南检查和打包函数。下面的选择函数接收步骤和路径列表，方便在不访问 Git 的情况下测试项目规则。最后用 `let @sh.Run = sh[plan]` 执行选定的计划。

```moonbit nocheck
///|
fn select_plan(
  steps : Stages,
  mode : String,
  paths : Array[String],
) -> Plan raise {
  let quick = steps.format & steps.compile
  let ci = (quick & steps.guide) + steps.tests
  match mode {
    "quick" => quick
    "ci" => ci
    "package" => ci + steps.archive
    "changed" => {
      let docs_only = !paths.is_empty() &&
        paths.iter().all(path => path == "README.md" || path == "docs/usage.md")
      if docs_only {
        steps.guide
      } else {
        ci
      }
    }
    _ => fail("Choose quick, ci, changed or package")
  }
}
```

## 根据 HEAD 选择检查范围

在临时副本里创建两次本地提交。首次提交含有代码，应运行完整 CI。第二次只改 `docs/usage.md`，因此预览在时限下只显示 `Check guide link`。

```sh
git -C "$project" init -q -b example
git -C "$project" add .
git -C "$project" -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit -qm "test: add the module"
moon run --deny-warn examples/build_workflow -- "$project" changed --run

printf '\nKeep the exact version.\n' >> "$project/docs/usage.md"
git -C "$project" add docs/usage.md
git -C "$project" -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit -qm "docs: clarify usage"
moon run --deny-warn examples/build_workflow -- "$project" changed --run
```

`changed` 即使只做**预览**，也会先读取 Git，再构建计划。以下查询在示例目录中执行，不计入计划时限。

```sh
git rev-parse --is-shallow-repository
git rev-parse --show-prefix
git diff-tree --root -m -r -z --no-renames --no-relative --no-commit-id --name-only HEAD --
```

`Line` 读取浅克隆标志和目录前缀。`Text` 保留以 NUL 分隔的路径，包括其中的空格和换行。关闭重命名检测后，将文件移入允许列表时仍能看到原文件名。初始提交与空树比较，合并提交与各父提交分别比较。差异为空、浅克隆或模块外有变更时，运行完整 CI。Git 报错、输出不是有效的 UTF-8 或超过 65,536 字节时，命令会终止。

这里仅比较**一次提交**。一个 PR 可能在较早的提交中改过源码，检查整个 PR 时应获取必要的历史并以共同祖先作为比较基线。选择计划时忽略未提交的改动，实际检查的是工作区内容，因此 CI 应使用干净的检出。

## 验证失败时的行为

从 Moonsh 仓库根目录运行与 [GitHub Actions](../../.github/workflows/check.yml) 相同的检查。

```sh
moon run --deny-warn .github/scripts/build_workflow.mbtx
moon run --deny-warn .github/scripts/build_workflow.mbtx -- --published
```

[测试脚本](../../.github/scripts/build_workflow.mbtx) 验证提交选择规则，生成一份压缩包，然后分别引入两种错误。函数返回类型错误时会看到 `Build library exited`，测试期望值错误时会看到 `Unit tests exited`。两次构建都以非零状态退出，也都不会打印打包命令启动前的第一条消息 `Creating source archive`。旧的 ZIP 内容保持不变，仅凭文件存在无法判断本次构建是否成功。
