///|
async test "walk ordered occurrences and resolve all positions of a shared leaf" {
  let dir = @fs.tmpdir(prefix="moonsh-inspect")
  defer @fs.remove(dir, recursive=true)
  let private_arg = "private filename"
  let ctx = @sh.context().at(dir).env({ "HIDDEN": "private value" })
  let build : @sh.Plan = ctx["Build"] <+ "touch \{private_arg}"
  let mut calls = 0
  let check = @sh.action("Check", _ => calls += 1, ())
  let pipeline = ((build + check) & build).within(3000)
  let repeated = pipeline + pipeline.refresh()
  let view = repeated.inspect()
  let again = repeated.inspect()
  let root = view.root()
  assert_true(root.kind() is Sequence)
  assert_true(root.node() is None)
  assert_eq(root.path(), [])
  let first = root.children()[0]
  assert_true(first.kind() is Deadline(3000))
  assert_true(first.node() is None)
  let pair = first.children()[0]
  assert_true(pair.kind() is Parallel)
  let children = pair.children()[0].children()
  assert_true(children[0].kind() is Command)
  assert_true(children[1].kind() is Action)
  assert_true(children[1].children().is_empty())
  let node = view.node(build)
  assert_true(children[0].node().unwrap().id() == node.id())
  assert_eq(node.occurrences().map(o => o.path()), [[0, 0, 0, 0], [0, 0, 1]])
  for occurrence in node.occurrences() {
    let mut position = root
    for index in occurrence.path() {
      position = position.children()[index]
    }
    assert_true(position.node().unwrap().id() == node.id())
  }
  assert_eq(view.nodes().map(n => n.label()), [
    "Build", "Check", "Build", "Check",
  ])
  let copies = view.find("Build")
  assert_true(copies[0].id() != copies[1].id())
  assert_true(copies[1].id() == again.find("Build")[1].id())
  assert_true(view.find("missing").is_empty())
  root.children().clear()
  view.nodes().clear()
  node.occurrences().clear()
  view.node(check).predecessors().clear()
  assert_eq(root.children().length(), 2)
  assert_eq(view.nodes().length(), 4)
  assert_eq(node.occurrences().length(), 2)
  assert_true(view.node(check).requires(node))
  assert_false(@fs.exists(dir + "/" + private_arg))
  assert_eq(calls, 0)
  for run in 1..<=2 {
    repeated.run()
    assert_true(@fs.exists(dir + "/" + private_arg))
    assert_eq(calls, 2 * run)
  }
}

///|
async test "lookup distinguishes missing steps, composite plans and foreign views" {
  let p = @sh.action("Check", _ => (), ())
  let plan = p & p
  let view = plan.inspect()
  let missing = try {
    ignore(view.node(p.refresh()))
    false
  } catch {
    @sh.MissingNode("Check") as e => Show::to_string(e).contains("Check")
    e => raise e
  }
  assert_true(missing)
  let composite = try {
    ignore(view.node(plan))
    false
  } catch {
    @sh.CompositePlan as e => Show::to_string(e).contains("composite")
    e => raise e
  }
  assert_true(composite)
  let other = plan.inspect().node(p)
  assert_true(view.node(p).id() == other.id())
  let foreign = try {
    ignore(view.node(p).requires(other))
    false
  } catch {
    @sh.ForeignView as e => Show::to_string(e).contains("same plan view")
    e => raise e
  }
  assert_true(foreign)
}

///|
async test "a barrier constrains both consumers while separate branches only share B" {
  let a = @sh.action("A", _ => (), ())
  let b = @sh.action("B", _ => (), ())
  let c = @sh.action("C", _ => (), ())
  let d = @sh.action("D", _ => (), ())
  let barrier = (a & b) + (c & d)
  let graph = ((a & b) + c) & (b + d)
  for plan in [barrier, graph] {
    let view = plan.inspect()
    let tests = view.node(c)
    assert_true(tests.requires(view.node(a)))
    assert_true(tests.requires(view.node(b)))
    assert_false(tests.requires(tests))
    assert_false(tests.requires(view.node(d)))
    assert_false(view.node(d).requires(tests))
    assert_true(view.node(d).requires(view.node(b)))
    assert_eq(tests.predecessors().length(), 2)
    plan.run(jobs=1)
  }
  let first = barrier.inspect()
  let second = graph.inspect()
  assert_true(first.node(d).requires(first.node(a)))
  assert_false(second.node(d).requires(second.node(a)))
  let empty = @sh.seq([])
  assert_true(empty.inspect().nodes().is_empty())
  let view = @sh.seq([a, empty, @sh.par([]), b]).inspect()
  assert_true(view.node(b).requires(view.node(a)))
}

///|
async fn guarded(plan : @sh.Plan, tests : @sh.Plan) -> Bool {
  let view = plan.inspect()
  let required = view.node(tests) catch {
    @sh.MissingNode(_) => return false
    e => raise e
  }
  let outputs = view.find("Archive")
  !outputs.is_empty() && outputs.iter().all(output => output.requires(required))
}

///|
async test "a project rule must check every distinct archive, including independent copies" {
  let tests = @sh.action("Tests", _ => fail("inspection started tests"), ())
  let validate = @sh.action(
    "Validate",
    _ => fail("inspection started validation"),
    (),
  )
  let archive = @sh.action(
    "Archive",
    _ => fail("inspection started packaging"),
    (),
  )
  for
    plan in [
      tests + archive,
      tests + validate + archive,
      (tests + archive) & archive,
    ] {
    assert_true(guarded(plan, tests))
  }
  for
    plan in [
      (tests + archive) & archive.refresh(),
      tests & archive,
      archive + tests,
      tests,
      archive,
    ] {
    assert_false(guarded(plan, tests))
  }
}
