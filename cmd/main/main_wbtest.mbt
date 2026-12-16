///|
/// The checksum action can launch its command even with a one-slot budget.
/// sha256sum -c fails this test if the manifest is missing or invalid.
async test "pack and verify a documentation bundle with a single slot" {
  @sh.script(demo, jobs=1)
}
