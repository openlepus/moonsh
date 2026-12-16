///|
using @sh {type Step, type Text}

///|
/// Start with two empty directories and put sample documents in the source.
async fn prepare_documents(root : String) -> Unit {
  @fs.mkdir(root + "/source")
  @fs.mkdir(root + "/restored")
  @fs.write_text(root + "/source/guide.md", "# Getting started\n")
  @fs.write_text(root + "/source/release notes.md", "# What's new\n")
}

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

///|
async fn verify_backup(sh : @sh.Shell) -> Unit {
  let root = @fs.tmpdir(prefix="moonsh-backup")
  defer @fs.remove(root, recursive=true)
  prepare_documents(root)
  let check = restore_check(sh, root)
  @stdio.stdout.text.write(check.preview() + "\n")
  let @sh.Run = sh[check]
  @stdio.stdout.text.write(
    "Backup verified. Both restored documents match the originals.\n",
  )
}

///|
async fn main {
  @sh.script <| verify_backup
}
