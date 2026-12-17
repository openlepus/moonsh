///|
/// A package needs at least one archive. Each distinct output must wait for
/// the specific test step, even if a second output has the same public label.
async fn archives_require_tests(view : @sh.PlanView, tests : @sh.Plan) -> Bool {
  let required = view.node(tests) catch {
    @sh.MissingNode(_) => return false
    e => raise e
  }
  let archives = view.find("Source archive")
  !archives.is_empty() &&
  archives.iter().all(output => output.requires(required))
}

///|
async test "supplied paths select inspectable build steps without Git or a project directory" {
  @sh.script(sh => {
    let steps = stages(sh, "unused")
    let docs = select_plan(steps, "changed", ["README.md", "docs/usage.md"])
    let mixed = select_plan(steps, "changed", ["lib.mbt", "docs/usage.md"])
    let packaging = select_plan(steps, "package", [])
    let view = docs.inspect()
    assert_eq(view.nodes().length(), 1)
    assert_true(
      view.node(steps.guide).id() == docs.inspect().node(steps.guide).id(),
    )
    assert_false(archives_require_tests(view, steps.tests))
    let ci = mixed.inspect()
    let tests = ci.node(steps.tests)
    for prerequisite in [steps.format, steps.compile, steps.guide] {
      assert_true(tests.requires(ci.node(prerequisite)))
    }
    assert_false(archives_require_tests(ci, steps.tests))
    assert_true(archives_require_tests(packaging.inspect(), steps.tests))
  })
}

///|
async test "a shared archive keeps the test guard but a refreshed sibling bypasses it" {
  let calls = []
  fn step(label : String) -> @sh.Plan {
    @sh.action(label, name => calls.push(name), label)
  }

  let steps = Stages::{
    format: step("Formatting"),
    compile: step("Build library"),
    guide: step("Check guide link"),
    tests: step("Unit tests"),
    archive: step("Source archive"),
  }
  let packaging = select_plan(steps, "package", [])
  for
    (sibling, shared) in [
      (steps.archive, true),
      (steps.archive.refresh(), false),
    ] {
    let plan = (packaging & sibling).within(60000)
    let view = plan.inspect()
    let archives = view.find("Source archive")
    let count = if shared { 1 } else { 2 }
    assert_eq(archives.length(), count)
    assert_eq(
      view.node(steps.archive).occurrences().length(),
      if shared {
        2
      } else {
        1
      },
    )
    assert_eq(archives_require_tests(view, steps.tests), shared)
    assert_eq(archives_require_tests(plan.inspect(), steps.tests), shared)
    assert_true(calls.is_empty())
    // Even the deliberately unguarded copy only records a call.
    for _ in 0..<2 {
      plan.run(jobs=JOBS)
      assert_eq(calls.length(), 4 + count)
      assert_eq(calls.iter().count_if(name => name == "Unit tests"), 1)
      assert_eq(calls.iter().count_if(name => name == "Source archive"), count)
      if shared {
        assert_eq(calls[3], "Unit tests")
        assert_eq(calls[4], "Source archive")
      }
      calls.clear()
    }
  }
}
