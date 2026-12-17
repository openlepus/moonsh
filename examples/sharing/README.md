# Share a step or repeat it

[Moonsh guide](../../README.mbt.md)

[Count actual starts](main.mbt) to see how a plan's identity affects execution. One closure records every invocation, including those in independent copies.

```moonbit nocheck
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
```

Run from the repository root on Linux with stable MoonBit.

```sh
moon run --deny-warn examples/sharing
```

The four lines show **1, 2, 1, 2** starts respectively. Inspection alone leaves the counter at zero. Reusing `q` shares the copy, and `p + p.refresh()` runs the two steps in order. A new submission starts with a fresh execution state.

Try replacing the final expression with `p + p`. The step would depend on itself, so validation fails before starting either occurrence.
