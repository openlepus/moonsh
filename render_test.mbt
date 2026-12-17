///|
async test "render selects a redacted representation without starting any task" {
  let dir = @fs.tmpdir(prefix="moonsh-render")
  defer @fs.remove(dir, recursive=true)
  let file = dir + "/private value"
  let Step(input) = @sh.context()["Input"] <+ "touch \{file}"
  let mut calls = 0
  let check = @sh.task("Check", () => calls += 1)
  let plan = (input + check) & check
  let view = plan.inspect()
  let tree = plan.render(Tree)
  let mermaid = plan.render(Mermaid)
  let dot = plan.render(Dot)
  assert_eq(tree, plan.preview())
  assert_eq(mermaid, view.to_mermaid())
  assert_eq(dot, view.to_dot())
  for output in [tree, mermaid, dot] {
    assert_false(output.contains(file))
    assert_true(output.contains("Check"))
  }
  assert_eq(view.nodes().length(), 2)
  assert_eq(view.node(check).occurrences().length(), 2)
  assert_false(@fs.exists(file))
  assert_eq(calls, 0)
  let progress = []
  let reports = []
  plan.run(
    jobs=1,
    on_progress=(node, event) => progress.push((node.label(), event)),
    on_report=r => reports.push(r),
  )
  assert_true(@fs.exists(file))
  assert_eq(calls, 1)
  assert_true(
    progress
    is [
      ("Input", Started),
      ("Input", Finished(Succeeded)),
      ("Check", Started),
      ("Check", Finished(Succeeded)),
    ],
  )
  guard reports is [report] else { fail("Expected one report") }
  assert_true(report.outcome(view.node(check)) is Some(Succeeded))
}

///|
async test "all formats reject the same invalid plan before running a task" {
  let task = @sh.task("Load", () => fail("unexpected start"))
  let invalid = task + task
  let formats : Array[@sh.PlanFormat] = [Tree, Mermaid, Dot]
  for format in formats {
    let err = @test.expect_error_async(() => invalid.render(format) |> ignore)
    assert_true(err is @sh.Cycle(["Load", "Load"]))
  }
}
