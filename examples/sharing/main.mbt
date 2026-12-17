///|
async fn count_starts() -> Unit {
  let mut starts = 0
  let p = @sh.action("Count", _ => starts += 1, ())
  let q = p.refresh()
  for
    (label, plan, expected) in [
      ("p & p", p & p, 1),
      ("p & p.refresh()", p & p.refresh(), 2),
      ("q & q", q & q, 1),
      ("p + p.refresh()", p + p.refresh(), 2),
    ] {
    starts = 0
    let nodes = plan.inspect().nodes().length()
    assert_eq(starts, 0)
    plan.run()
    assert_eq(starts, expected)
    println("\{label} → nodes=\{nodes}, starts=\{starts}")
  }
}

///|
async fn main {
  count_starts()
}
