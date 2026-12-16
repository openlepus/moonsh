# Can we restore both documents from a backup?

English · [简体中文](README.zh-CN.md) · [Moonsh guide](../../README.mbt.md)

This example backs up two documents, extracts them into an empty directory and checks the restored contents against SHA-256 checksums recorded from the originals.

## Run the example

Use stable MoonBit on Linux with `tar` and `sha256sum` on your `PATH`. Run this command from the repository root.

```sh
moon run --deny-warn cmd/verify_backup
```

The example creates `source/guide.md` and `source/release notes.md` under a temporary directory. You need no existing backup. The script removes the directory, including the archive and restored files, on both success and failure.

## Read the output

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

The indented lines preview the plan before it runs. Each `OK` confirms that a restored file matches its original checksum. A missing or changed file fails the check and the script skips the final success message.

## How the plan works

1. **Back up both documents** creates `docs.tar`. The preview shows `<args>` for the file list. Moonsh passes each filename as one argument, preserving the space in `release notes.md`.
2. **Record original checksums** runs alongside the archive step (`&`). A MoonBit function reads the same source files and writes `original.sha256`. Capturing the output with `Text` preserves its line endings.
3. **Restore into an empty directory** waits for both steps to succeed (`+`), then extracts the archive into `restored/`.
4. **Compare restored files with the originals** runs `sha256sum -c` from `restored/`, so the filenames in the manifest refer to the extracted copies.

The [executable package](moon.pkg) imports Moonsh as `@sh`. The [source](main.mbt) uses `using @sh {type Step, type Text}` and builds the plan in `restore_check`.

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

The [tests](main_wbtest.mbt) run the plan with one and two job slots, check that preview leaves the filesystem untouched and compare the restored contents with both originals.
