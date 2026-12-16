///|
async test "the backup drill can run with one slot even when the manifest action launches a command" {
  @sh.script(verify_backup, jobs=1)
}

///|
async test "a restore check previews all stages and verifies both files in the recovery directory" {
  let root = @fs.tmpdir(prefix="moonsh-restore-test")
  defer @fs.remove(root, recursive=true)
  prepare_documents(root)
  @sh.script(
    sh => {
      let check = restore_check(sh, root)
      let preview = check.preview()
      for
        label in [
          "Back up both documents", "Record original checksums", "Restore into an empty directory",
          "Compare restored files with the originals",
        ] {
        assert_true(preview.contains(label))
      }
      assert_false(@fs.exists(root + "/docs.tar"))
      assert_false(@fs.exists(root + "/original.sha256"))
      let @sh.Run = sh[check]
      let manifest = @fs.read_text(root + "/original.sha256")
      for name in ["guide.md", "release notes.md"] {
        assert_true(manifest.contains(name))
        assert_eq(
          @fs.read_text(root + "/restored/" + name),
          @fs.read_text(root + "/source/" + name),
        )
      }
    },
    jobs=2,
  )
}
