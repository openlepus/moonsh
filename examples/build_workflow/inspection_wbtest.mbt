///|
/// A preview and a run have separate views. Match by identity and verify
/// the path of every occurrence, even when labels are repeated.
fn check_accounting(view : @sh.PlanView, report : @sh.RunReport) -> Unit raise {
  let nodes = view.nodes()
  let entries = report.entries()
  assert_eq(entries.length(), nodes.length())
  for i, node in nodes {
    let (actual, result) = entries[i]
    assert_true(actual.id() == node.id())
    assert_true(report.outcome(node) == Some(result.outcome))
    assert_eq(report.duration_ms(node), result.duration_ms)
    assert_eq(
      actual.occurrences().map(o => o.path()),
      node.occurrences().map(o => o.path()),
    )
  }
}

///|
async test "supplied paths select inspectable build steps without Git or a project directory" {
  let steps = stages("unused")
  let docs = select_plan(steps, "changed", ["README.md", "docs/usage.md"])
  let mixed = select_plan(steps, "changed", ["lib.mbt", "docs/usage.md"])
  let packaging = select_plan(steps, "package", [])
  let view = docs.inspect()
  assert_eq(view.nodes().length(), 1)
  assert_true(
    view.node(steps.guide).id() == docs.inspect().node(steps.guide).id(),
  )
  let ci = mixed.inspect()
  let tests = ci.node(steps.tests)
  for prerequisite in [steps.format, steps.compile, steps.guide] {
    assert_true(tests.requires(ci.node(prerequisite)))
  }
  for selected in [view, ci] {
    let missing = @test.expect_error_async(() => {
      check_package(selected, steps.tests)
    })
    assert_true(
      missing is Failure(msg) && msg.contains("Missing source archive"),
    )
  }
  check_package(packaging.inspect(), steps.tests)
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
  let docs = select_plan(steps, "changed", ["docs/usage.md"])
  let guide_only = docs.inspect()
  let reports : Array[@sh.RunReport] = []
  docs.run(on_report=r => reports.push(r))
  check_accounting(guide_only, reports[0])
  assert_eq(calls, ["Check guide link"])
  let full = packaging.inspect()
  for step in [steps.tests, steps.archive] {
    assert_true(reports[0].outcome(full.node(step)) is None)
  }
  calls.clear()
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
    if shared {
      check_package(view, steps.tests)
    } else {
      let error = @test.expect_error_async(() => {
        check_package(view, steps.tests)
      })
      assert_true(
        error is Failure(msg) && msg.contains("must depend on unit tests"),
      )
    }
    assert_true(calls.is_empty())
    // Even the deliberately unguarded copy only records a call.
    reports.clear()
    for _ in 0..<2 {
      plan.run(jobs=JOBS, on_report=r => reports.push(r))
      assert_eq(calls.length(), 4 + count)
      assert_eq(calls.iter().count_if(name => name == "Unit tests"), 1)
      assert_eq(calls.iter().count_if(name => name == "Source archive"), count)
      if shared {
        assert_eq(calls[3], "Unit tests")
        assert_eq(calls[4], "Source archive")
      }
      calls.clear()
    }
    assert_eq(reports.length(), 2)
    assert_true(reports[0].id() != reports[1].id())
    for report in reports {
      check_accounting(view, report)
      assert_true(report.cause() is None)
      for (_, result) in report.entries() {
        assert_true(result.outcome is Succeeded)
      }
    }
  }
}

///|
async test "a failed guide check cancels compilation before reporting skipped outputs" {
  let events = []
  let started = @async.Cond()
  let build = @sh.action(
    "Build library",
    _ => {
      defer events.push("cleanup")
      events.push("build")
      started.broadcast()
      @async.Cond().wait()
    },
    (),
  )
  let guide = @sh.action(
    "Check guide link",
    _ => {
      if events.is_empty() {
        started.wait()
      }
      fail("Missing guide link")
    },
    (),
  )
  let tests = @sh.action("Unit tests", _ => events.push("tests"), ())
  let archive = @sh.action("Source archive", _ => events.push("archive"), ())
  let plan = ((build & guide) + tests + archive).within(3000)
  let view = plan.inspect()
  check_package(view, tests)
  let reports : Array[@sh.RunReport] = []
  let failure = @test.expect_error_async(() => {
    plan.run(jobs=JOBS, on_report=r => {
      events.push("report")
      reports.push(r)
    })
  })
  assert_true(failure is @sh.ActionFailed("Check guide link", _))
  assert_eq(events, ["build", "cleanup", "report"])
  let report = reports[0]
  check_accounting(view, report)
  assert_true(report.outcome(view.node(build)) is Some(Cancelled))
  assert_true(report.outcome(view.node(guide)) is Some(Failed(ActionError)))
  assert_true(report.outcome(view.node(archive)) is Some(Skipped))
  assert_true(
    @console.report_text(report).contains("Stopped by Check guide link"),
  )
}
