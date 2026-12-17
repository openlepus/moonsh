///|
test "only an explicit --run enables execution" {
  let preview = ["build", "project", "ci"]
  assert_true(parse_args(preview) is ("project", "ci", Preview))
  assert_true(parse_args([..preview, "--dot"]) is (_, _, Dot))
  assert_true(parse_args([..preview, "--no-progress"]) is (_, _, Preview))
  assert_true(
    parse_args([..preview, "--run"]) is ("project", "ci", Execute(Auto)),
  )
  for run_first in [true, false] {
    fn with_run(option : String) -> Execution raise {
      let flags = if run_first { ["--run", option] } else { [option, "--run"] }
      let (_, _, execution) = parse_args([..preview, ..flags])
      execution
    }
    assert_true(with_run("--demo") is Execute(Demo))
    assert_true(with_run("--no-progress") is Execute(Off))
    assert_true(with_run("--progress=plain") is Execute(Plain))
    assert_true(with_run("--progress=tree") is Execute(Tree))
  }
  for
    args in [
      ["build"],
      [..preview, "--force"],
      [..preview, "--help"],
      ["build", "--run", "project", "ci"],
      [..preview, "--run", "--"],
      [..preview, "--run", "--progress", "plain"],
      [..preview, "--demo"],
      [..preview, "--run", "--run"],
      [..preview, "--dot", "--run"],
      [..preview, "--run", "--dot"],
      [..preview, "--run", "--progress=plain", "--no-progress"],
      [..preview, "--progress=tree"],
    ] {
    let error = @test.expect_error(() => parse_args(args))
    assert_true(error is Failure(msg) && msg.contains("Usage:"))
  }
}

///|
async test "the guide check requires a link and nonempty content" {
  let project = @fs.tmpdir(prefix="moonsh-guide")
  defer @fs.remove(project, recursive=true)
  @fs.mkdir(project + "/docs")
  @fs.write_text(project + "/README.md", "# Project")
  let missing = @test.expect_error_async(() => check_guide(project))
  assert_true(missing is Failure(msg) && msg.contains("Missing guide link"))
  @fs.write_text(project + "/README.md", "[Usage](docs/usage.md)")
  @fs.write_text(project + "/docs/usage.md", "  \n")
  let empty = @test.expect_error_async(() => check_guide(project))
  assert_true(empty is Failure(msg) && msg.contains("Empty guide"))
  @fs.write_text(project + "/docs/usage.md", "# Usage")
  check_guide(project)
}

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
  let steps = stages("unused")
  let invalid = @test.expect_error(() => select_plan(steps, "unknown", []))
  assert_true(
    invalid is Failure(msg) &&
    msg.contains("Choose quick, ci, changed or package"),
  )
  let ci = select_plan(steps, "ci", []).preview()
  let guide = steps.guide.preview()
  for
    paths in [["README.md"], ["docs/usage.md"], ["README.md", "docs/usage.md"]] {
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
}
