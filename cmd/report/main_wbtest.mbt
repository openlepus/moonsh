///|
async test "report counts distinct clients and routes, and only 5xx errors" {
  @sh.script(sh => {
    assert_eq(
      report(sh, sample),
      "requests=6 clients=3 routes=4 server_errors=2",
    )
    let rows = ["a\t/docs | help\t404", "a\t/docs | help\t200"]
    assert_eq(report(sh, rows), "requests=2 clients=1 routes=1 server_errors=0")
    assert_eq(report(sh, []), "requests=0 clients=0 routes=0 server_errors=0")
  })
}
