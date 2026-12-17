# Share a step or repeat it

[Moonsh guide](../../README.mbt.md)

[Count actual starts](main.mbt) to see how a plan's identity affects execution. One closure records every invocation, including those in independent copies.

```moonbit nocheck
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
```

Run from the repository root on Linux with stable MoonBit.

```sh
moon run --deny-warn examples/sharing
```

The first four lines show **1, 2, 1, 2** starts respectively. Inspection alone leaves the counter at zero. Reusing `q` shares the copy, and `p + p.refresh()` runs the two steps in order. A new submission starts with a fresh execution state.

Try replacing the final expression with `p + p`. The step would depend on itself, so validation fails before starting either occurrence.

## Share a job limit

The program also calls `@sh.script(compare_indexes, jobs=2, shared=true)`. Two submissions compare the same pair of indexes independently. Each comparison starts two pipelines. At most two pipelines can run at once across both submissions.

```moonbit nocheck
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
```

`sh.scope` defines a parent step for nested submissions. Its body uses the child receiver to start and wait for work without taking a shared slot itself. Try `jobs=1`. Both comparisons still finish, with one pipeline at a time. Each pipeline counts as one job even though it starts both `printf` and `sort`.

Ordinary functions hold their slots until they return. Use a scope if the parent must wait for children from the same pool. For dependencies known in advance, prefer composing steps directly with `+` and `&` so inspection can see every step. See [job limits](../../docs/design.md#job-limits-across-submissions).
