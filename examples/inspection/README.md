# Read a plan as a tree and a dependency graph

[Moonsh guide](../../README.mbt.md)

[The program](main.mbt) checks the graph without invoking any step. Each action deliberately fails if it runs. Only the left branch needs both inputs. The right branch can start as soon as `Shared` succeeds and a slot is free.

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
```

The text preview contains two occurrences of `Shared`. Both exports contain five distinct nodes and five prerequisite edges. To add a barrier that also makes `Right` wait for `Input`, use `(input & shared) + (left & right) + join`. That adds exactly one edge. The original independence assertion will then fail.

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
