# Read a plan as a tree and a dependency graph

[Moonsh guide](../../README.mbt.md)

[The program](main.mbt) uses one plan for inspection and execution. Only the left branch needs both inputs. The right branch can start as soon as `Shared` succeeds and a slot is free.

```moonbit nocheck
///|
fn connect(
  input : Plan,
  shared : Plan,
  left : Plan,
  right : Plan,
  join : Plan,
) -> Plan {
  let first = (input & shared) + left
  let second = shared + right
  (first & second) + join
}
```

Run from the repository root on Linux with stable MoonBit.

```sh
moon run --deny-warn examples/inspection -- tree
moon run --deny-warn examples/inspection -- mermaid
moon run --deny-warn examples/inspection -- dot > plan.dot
moon run --deny-warn examples/inspection -- run
```

The text preview contains two occurrences of `Shared`. Both exports contain five distinct nodes and five prerequisite edges. Only `run` starts the tasks. Each prints its name once and `Join` finishes last. To add a barrier that also makes `Right` wait for `Input`, use `(input & shared) + (left & right) + join`. That adds exactly one edge. The [dependency test](main_wbtest.mbt) will then fail.

Wrap Mermaid output in a `mermaid` code fence on GitHub. To render DOT locally with Graphviz, run `dot -Tsvg plan.dot -o plan.svg`. Moonsh only generates text.

```mermaid
flowchart LR
  n0["Input"]
  n1["Shared"]
  n2["Left"]
  n3["Right"]
  n4["Join"]
  n0 --> n2
  n1 --> n2
  n1 --> n3
  n2 --> n4
  n3 --> n4
```

## Share the decision at the application boundary

The caller maps its arguments to `Some(Tree)`, `Some(Mermaid)`, `Some(Dot)` or `None` for execution. This example defaults to Mermaid and rejects unknown arguments. Another caller can select a format from a UI or save the returned text to a file.

```moonbit nocheck
///|
async fn present(plan : Plan, format : @sh.PlanFormat?, jobs~ : Int32) -> Unit {
  if format is Some(output) {
    println(plan.render(output))
    return
  }
  plan.run(jobs~) catch {
    @sh.ActionFailed(label, EmptyInput) =>
      raise Failure("\{label} requires a value")
    e => raise e
  }
}
```

Use the same function from multiple entry points that share these conventions. Attach progress and report callbacks to `plan.run` as needed. Rendering validates the plan without calling either hook.

Try `moon run examples/inspection -- run ""`. The CLI recognizes the application error `EmptyInput` and reports `Input requires a value`. It leaves every other exception intact. This keeps the original label and cause available to a caller without exposing arbitrary error messages.
