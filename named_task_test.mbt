///|
async test "publication waits for every selected consumer of the dataset" {
  fn process_data(
    load : @sh.Plan,
    statistics : @sh.Plan,
    index : @sh.Plan?,
    publish : @sh.Plan,
  ) -> @sh.Plan {
    let analyze = match index {
      Some(step) => statistics & step
      None => statistics
    }
    load + analyze + publish
  }

  let order : Array[String] = []
  fn task(name : String) -> @sh.Plan {
    @sh.task(name, () => order.push(name))
  }
  let load = task("load")
  let stats = task("stats")
  let index = task("index")
  let publish = task("publish")
  let full = process_data(load, stats, Some(index), publish)
  let compact = process_data(load, stats, None, publish)
  let view = full.inspect()
  assert_true(view.node(publish).requires(view.node(index)))
  assert_false(view.node(stats).requires(view.node(index)))
  assert_true(compact.inspect().find("index").is_empty())
  assert_false(compact.render(Mermaid).contains("index"))
  assert_true(order.is_empty())
  full.run()
  assert_true(
    order is ["load", "stats", "index", "publish"] ||
    order is ["load", "index", "stats", "publish"],
  )
  order.clear()
  compact.run()
  assert_eq(order, ["load", "stats", "publish"])
}

///|
async test "a synchronous builder labels command and closure steps without running either" {
  fn build(dir : String, verify : async () -> Unit) -> @sh.Plan raise {
    let sh = @sh.context().at(dir)
    let Step(create) = sh["Create"] <+ "touch artifact"
    let Step(check) = sh["Check"][verify]
    create + check
  }

  let dir = @fs.tmpdir(prefix="moonsh-task")
  defer @fs.remove(dir, recursive=true)
  let file = dir + "/artifact"
  let mut checked = false
  let plan = build(dir, () => {
    assert_true(@fs.exists(file))
    checked = true
  })
  let view = plan.inspect()
  assert_eq(view.nodes().map(n => n.label()), ["Create", "Check"])
  assert_true(plan.preview().contains("Check [MoonBit]"))
  assert_false(@fs.exists(file))
  assert_false(checked)
  plan.run()
  assert_true(checked)
}

///|
async test "named closures expose labels and keep captures out of graphs and diagnostics" {
  let mut calls = 0
  fn reject(detail : String) -> async () -> Unit {
    () => {
      calls += 1
      raise Failure(detail)
    }
  }

  @sh.script(sh => {
    let detail = "private revision"
    let Step(check) = sh.stage("Validate")[reject(detail)]
    let view = check.inspect()
    for text in [check.preview(), view.to_mermaid(), view.to_dot()] {
      assert_true(text.contains("Validate"))
      assert_false(text.contains(detail))
    }
    assert_eq(calls, 0)
    assert_eq(stage_message(check), "Validate failed")
    assert_eq(calls, 1)
  })
}

///|
async test "named tasks share execution and refreshed copies use the same job limit" {
  let mut calls = 0
  let mut active = 0
  let task = @sh.task("Package", () => {
    calls += 1
    active += 1
    @async.pause()
    assert_eq(active, 1)
    active -= 1
  })
  let copy = task.refresh()
  let plan = task & task & copy
  let view = plan.inspect()
  assert_eq(view.node(task).occurrences().length(), 2)
  assert_eq(calls, 0)
  let reports = []
  plan.run(jobs=1, on_report=r => reports.push(r))
  assert_eq(calls, 2)
  guard reports is [report] else { fail("Expected a single report") }
  assert_eq(report.entries().length(), 2)
  assert_true(report.outcome(view.node(task)) is Some(Succeeded))
  assert_true(report.outcome(view.node(copy)) is Some(Succeeded))
}

///|
async test "cancelling a named closure skips dependent tasks" {
  let reports = []
  @async.with_task_group(group => {
    let Step(stop) = @sh.context()["Stop"][() => group.return_immediately()]
    let next = @sh.task("Publish", () => fail("unexpected execution"))
    (stop + next).run(on_report=r => reports.push(r))
  })
  assert_true(reports is [report] && report.cause() is Some(Interrupted))
  assert_true(
    reports[0].entries().map(e => e.1.outcome) is [Cancelled, Skipped],
  )
}
