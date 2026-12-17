///|
async test "the package plan shares two slots and tests only after all checks pass" {
  let mut active = 0
  let mut peak = 0
  let finished = []
  async fn record(label : String) -> Unit {
    active += 1
    peak = peak.max(active)
    @async.pause()
    @async.pause()
    finished.push(label)
    active -= 1
  }

  fn step(label : String) -> @sh.Plan {
    @sh.action(label, record, label)
  }

  let steps = Stages::{
    format: step("format"),
    compile: step("compile"),
    guide: step("guide"),
    tests: step("tests"),
    archive: step("archive"),
  }
  let plan = select_plan(steps, "package", [])
  assert_true(plan.preview().contains("archive"))
  assert_true(finished.is_empty())
  plan.run(jobs=JOBS)
  assert_eq(peak, 2)
  assert_eq(finished.length(), 5)
  for label in ["format", "compile", "guide"] {
    assert_true(finished[:3].contains(label))
  }
  assert_eq(finished[3], "tests")
  assert_eq(finished[4], "archive")
}

///|
async test "only a nonempty allowlist match skips tests" {
  @sh.script(sh => {
    let steps = stages(sh, "unused")
    let ci = select_plan(steps, "ci", []).preview()
    let guide = steps.guide.preview()
    for
      paths in [
        ["README.md"],
        ["docs/usage.md"],
        ["README.md", "docs/usage.md"],
      ] {
      assert_eq(select_plan(steps, "changed", paths).preview(), guide)
    }
    for
      paths in [
        [],
        [""],
        ["README.md", "src/lib.mbt"],
        ["docs/file with spaces.md"],
        ["README.md\ndocs/usage.md"],
        ["docs/usage.md "],
      ] {
      assert_eq(select_plan(steps, "changed", paths).preview(), ci)
    }
  })
}
