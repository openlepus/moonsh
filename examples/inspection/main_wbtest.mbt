///|
test "inspection defaults to Mermaid and rejects unsupported arguments" {
  assert_true(select(["inspect"]) is Some(Mermaid))
  assert_true(select(["inspect", "run"]) is None)
  for args in [["inspect", "unknown"], ["inspect", "dot", "tree"]] {
    let error = @test.expect_error(() => select(args) |> ignore)
    assert_true(
      error is Failure(msg) && msg.contains("Choose mermaid, dot, tree or run"),
    )
  }
}

///|
async test "only the left branch requires both inputs" {
  let input = stage("Input")
  let shared = stage("Shared")
  let left = stage("Left")
  let right = stage("Right")
  let join = stage("Join")
  let view = connect(input, shared, left, right, join).inspect()
  assert_eq(view.node(shared).occurrences().length(), 2)
  assert_true(view.node(left).requires(view.node(input)))
  assert_false(view.node(right).requires(view.node(input)))
  assert_true(view.node(join).requires(view.node(shared)))
}

///|
async test "the CLI formats only public failures and leaves other causes intact" {
  let error = @test.expect_error_async(() => present(workflow(""), None, jobs=1))
  assert_true(error is Failure("Input requires a value"))
  let task = @sh.task("Private", () => raise Failure("secret detail"))
  let error = @test.expect_error_async(() => present(task, None, jobs=2))
  assert_true(error is @sh.ActionFailed("Private", Failure("secret detail")))
  assert_eq(error.to_string(), "Private failed")
}
