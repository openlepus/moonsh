///|
/// Compare node declarations and edges without relying on their layout.
/// Sorting (instead of a set) also detects a duplicate declaration or arrow.
fn check_graph(
  view : @sh.PlanView,
  captions : Array[String],
  edges : Array[(Int32, Int32)],
) -> Unit raise {
  let mermaid = ["flowchart LR"]
  let dot = ["digraph build {", "  rankdir=LR", "  node [shape=box]", "}"]
  for i, caption in captions {
    mermaid.push("  n\{i}[\"\{caption}\"]")
    dot.push("  n\{i} [label=\"\{caption}\"]")
  }
  for edge in edges {
    let (from, to) = edge
    mermaid.push("  n\{from} --> n\{to}")
    dot.push("  n\{from} -> n\{to}")
  }
  fn compare(text : String, expected : Array[String]) -> Unit raise {
    let lines = [ for line in text.split("\n") => line.to_owned() ]
    lines.sort()
    expected.sort()
    assert_eq(lines, expected)
  }
  compare(view.to_mermaid(), mermaid)
  compare(view.to_dot(), dot)
}

///|
async test "schema export is shared without imposing a compile barrier on docs" {
  let labels = [
    "Compile", "Export schema", "Contract tests", "Generate docs", "Package",
  ]
  let mut calls = 0
  let steps = labels.map(label => @sh.action(label, _ => calls += 1, ()))
  guard! steps is [compile, schema, tests, docs, archive]
  let verify = (compile & schema) + tests
  let document = schema + docs
  let plan = (verify & document) + archive
  let view = plan.inspect()
  let edges = [(0, 2), (1, 2), (1, 3), (2, 4), (3, 4)]
  check_graph(view, labels, edges)
  let barrier = (compile & schema) + (tests & docs) + archive
  check_graph(barrier.inspect(), labels, [..edges, (0, 3)])
  let mermaid = view.to_mermaid()
  let dot = view.to_dot()
  assert_eq(view.to_mermaid(), mermaid)
  assert_eq(view.to_dot(), dot)
  assert_eq(calls, 0)
  for jobs in [1, 2] {
    plan.run(jobs~)
    let next = plan.inspect()
    assert_eq(next.to_mermaid(), mermaid)
    assert_eq(next.to_dot(), dot)
  }
  assert_eq(calls, 10)
}

///|
async test "diagrams expose unguarded copies, isolated vertices and direct edges" {
  let ctx = @sh.context()
  let tests : @sh.Plan = ctx["Tests"] <+ "true"
  let lint : @sh.Plan = ctx["Lint"] <+ "true"
  let archive : @sh.Plan = ctx["Archive"] <+ "true"
  let guarded = tests + archive
  check_graph((archive & archive).inspect(), ["Archive"], [])
  check_graph((archive & guarded).inspect(), ["Archive", "Tests"], [(1, 0)])
  check_graph(
    (archive & archive.refresh()).inspect(),
    ["Archive (n0)", "Archive (n1)"],
    [],
  )
  check_graph(
    (guarded & archive.refresh()).inspect(),
    ["Tests", "Archive (n1)", "Archive (n2)"],
    [(0, 1)],
  )
  check_graph(
    (guarded & guarded).within(3000).inspect(),
    ["Tests", "Archive"],
    [(0, 1)],
  )
  check_graph(
    (tests + lint + archive).inspect(),
    ["Tests", "Lint", "Archive"],
    [(0, 1), (1, 2)],
  )
  check_graph(@sh.seq([]).inspect(), [], [])
}

///|
async test "generated captions stay distinct from literal node IDs and suffixes" {
  let labels = ["Archive", "Archive", "Archive (n0)", "", "n3"]
  let plan = @sh.par(labels.map(label => @sh.action(label, _ => (), ())))
  check_graph(
    plan.inspect(),
    ["Archive (n0)", "Archive (n1)", "Archive (n0) (n2)", "n3", "n3 (n4)"],
    [],
  )
}

///|
async test "diagrams disclose public labels only, never commands, arguments or callbacks" {
  let secret = "private"
  let ctx = @sh.context().env({ "MOONSH_PRIVATE": secret })
  let unnamed : @sh.Plan = ctx <+ "private-command --private \{secret}"
  let raw = @sh.step("", ctx.command("private", [secret]))
  let mut calls = 0
  let private_action = @sh.action("Publish", _ => calls += 1, secret)
  let invalid = private_action + private_action
  let rejected = try {
    ignore(invalid.inspect().to_dot())
    false
  } catch {
    @sh.Cycle(_) => true
    e => raise e
  }
  assert_true(rejected)
  let plan = unnamed & raw & private_action
  check_graph(plan.inspect(), ["Command", "n1", "Publish"], [])
  assert_eq(calls, 0)
}

///|
async test "quoted labels cannot break out of a node or add directives" {
  let ctx = @sh.context()
  let label = "发布🌙 \"x\"] --> n9\r\n\\N & <b>#34; %%{init:}\r`$$`\t\u0000"
  let plan : @sh.Plan = ctx[label] <+ "false"
  let view = plan.inspect()
  assert_eq(
    view.to_mermaid(),
    (
      #|flowchart LR
      #|  n0["发布🌙 #34;x#34;] --#62; n9\n#92;N #38; #60;b#62;#35;34; #37;#37;{init#58;}\n#96;#36;#36;#96; �"]
    ),
  )
  assert_eq(
    view.to_dot(),
    (
      #|digraph build {
      #|  rankdir=LR
      #|  node [shape=box]
      #|  n0 [label="发布🌙 \"x\"] --> n9\n\\N & <b>#34; %%{init:}\n`$$` �"]
      #|}
    ),
  )
}
