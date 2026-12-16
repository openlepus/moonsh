# 两份文档能从备份中完整恢复吗？

[English](README.md) · 简体中文 · [Moonsh 中文指南](../../README.zh-CN.md)

这个示例先备份两份文档，再将它们解压到空目录，最后用原始文件的 SHA-256 校验和逐一核对恢复后的内容。

## 运行示例

在 Linux 上安装 MoonBit 稳定版，确保 `PATH` 中有 `tar` 和 `sha256sum`。在仓库根目录执行以下命令。

```sh
moon run --deny-warn cmd/verify_backup
```

示例会在临时目录里创建 `source/guide.md` 和 `source/release notes.md`，无需准备现成的备份。无论成功还是失败，脚本退出时都会删除整个临时目录，包括归档和恢复后的文件。

## 读懂输出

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

开头的缩进内容是执行前的计划预览。每行 `OK` 表示恢复后的文件与原始文件的校验和一致。如果文件缺失或内容发生变化，校验就会失败，脚本也不会打印最后一行成功提示。

## 计划如何执行

1. **备份两份文档**。创建归档 `docs.tar`。预览中的 `<args>` 代表文件列表。Moonsh 把每个文件名作为一个完整的参数传入，保留 `release notes.md` 中的空格。
2. **记录原始校验和**。这一步与打包并行执行（`&`）。MoonBit 函数读取同一批原始文件，将校验结果写入 `original.sha256`。使用 `Text` 捕获输出可以保留换行符。
3. **恢复到空目录**。等前两步都成功后（`+`），再将归档解压到 `restored/`。
4. **核对恢复后的文档**。在 `restored/` 下执行 `sha256sum -c`，这样校验清单中的文件名就会指向解压后的副本。

[可执行包](moon.pkg) 将 Moonsh 导入为 `@sh`。[源码](main.mbt) 使用 `using @sh {type Step, type Text}` 引入所需类型，并在 `restore_check` 中构造计划。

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

[测试](main_wbtest.mbt) 分别以一个和两个并发名额运行计划，验证预览不会改动文件系统，并逐一比对恢复后的文档与原始文件。
