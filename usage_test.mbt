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

///|
async test "share a prerequisite across branches" {
  let ctx = @sh.context()
  let input : @sh.Plan = ctx["Input"] <+ "true"
  let shared : @sh.Plan = ctx["Shared"] <+ "true"
  let left : @sh.Plan = ctx["Left"] <+ "true"
  let right : @sh.Plan = ctx["Right"] <+ "true"
  let join : @sh.Plan = ctx["Join"] <+ "true"

  let first = (input & shared) + left
  let second = shared + right
  let plan = (first & second) + join

  let view = plan.inspect()
  assert_eq(view.node(shared).occurrences().length(), 2)
  assert_true(view.node(join).requires(view.node(shared)))
  assert_false(view.node(right).requires(view.node(input)))
}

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
