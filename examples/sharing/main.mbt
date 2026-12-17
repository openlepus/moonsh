///|
async fn count_starts() -> Unit {
  let mut starts = 0
  let p = @sh.task("Count", () => starts += 1)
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
async fn compare_indexes(sh : @sh.Shell) -> Unit {
  let compare = sh.scope("Compare indexes", child => {
    let before = "red\nblue\n"
    let after = "blue\nred\n"
    let @sh.Job(left) = child <+ "printf %s \{before} | sort"
    let @sh.Job(right) = child <+ "printf %s \{after} | sort"
    assert_eq(left.wait(), right.wait())
  })
  let @sh.Spawn(first) = sh[compare]
  let @sh.Spawn(second) = sh[compare]
  first.wait()
  second.wait()
}

///|
async fn main {
  count_starts()
  @sh.script(compare_indexes, jobs=2, shared=true)
  println("Two comparisons completed with a shared limit of 2")
}
