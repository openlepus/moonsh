///|
async test "inspection defaults to Mermaid and rejects unsupported arguments" {
  assert_eq(render(["inspect"]), render(["inspect", "mermaid"]))
  for args in [["inspect", "unknown"], ["inspect", "dot", "tree"]] {
    let error = @test.expect_error_async(() => render(args))
    assert_true(
      error is Failure(msg) && msg.contains("Choose mermaid, dot or tree"),
    )
  }
}
