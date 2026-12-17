# Moonsh DSL design

English · [简体中文](design.zh-CN.md) · [Moonsh](../README.mbt.md)

## Template lifetime

Moonsh uses the compiler's `<+` interpolation callbacks. Bind each template immediately and use a separate receiver per concurrent producer. Avoid nesting writes on the same receiver. After an interrupted interpolation, construct a fresh receiver before retrying. Each use of `sh.stage("label")` or `ctx["label"]` creates an isolated writer. The script receiver's direct `sh <+` syntax requires an async function.

## Design limits and when to revisit them

These choices were checked with stable `moon 0.1.20261207`. Revisit them when a stable compiler can express the same behavior in ordinary MoonBit source.

| Current choice | Reason | Revisit when MoonBit supports |
| --- | --- | --- |
| `sh <+ "echo \{value}"` | The writer receives literal text and typed values separately. Ordinary string interpolation inside `[]` would lose argument boundaries. | Typed template literals in argument position that preserve each interpolation |
| `sh[build]` and `sh[plan]` | Bare function types cannot implement a custom trait directly. MoonBit can implicitly wrap a function in a single-field struct, letting one index accept either input. | Trait implementations for function types or typed index overloads |
| `sh.stage("label")` | The shell's index accepts functions and plans. A context can use `ctx["label"]` because it only constructs descriptions. | An additional index overload for string labels on the same receiver |
| `let @sh.Run`, `wait <\| task` | Importing an enum type alone does not bring its constructor into scope. `await` is reserved. | Constructor imports or a native task-wait expression |
| `a + (b & c)`, `seq(steps)` | Mixed operators need explicit grouping under strict warnings. Lists handle arbitrary numbers of steps. | Unambiguous operator mixing or user-defined variadic arguments |

The parser supports a small command language. It does not evaluate arbitrary shell source. The scheduler executes the supplied tree each time, with no implicit deduplication or build cache. Moonsh previews hide interpolations. They cannot hide data printed by a program or written into a literal or label.

## From plan inspection to dependency scheduling

The [roadmap](https://github.com/openlepus/moonsh/issues/22) separates the work a project describes from decisions about when to run it. The stages below are design proposals. API names and storage formats remain open.

### Current behavior

The [plan](../plan.mbt) is a tree. `a + b` waits for all of `a` to succeed before starting `b`. The branches of `a & b` may overlap. Each call to [`run`](../schedule.mbt) has its own job budget, shared by nested groups. One pipeline or MoonBit action occupies one slot. A deadline starts on entry to its subtree and includes time waiting for a slot. Separate submissions through the same [script](../script.mbt) have independent budgets.

### M1 · Inspect structure and precedence

[Plan inspection](https://github.com/openlepus/moonsh/issues/20) should answer two questions without executing a step or parsing the text preview.

- **Containment** tells a reader where a step appears. Preserve ordered children, group boundaries, public labels and deadline scopes.
- **Precedence** tells a test which steps must succeed before another can start. Expose dependency edges or equivalent queries. In `a + (b & c)`, both branches require `a`. Even with `jobs=1`, neither branch requires the other.

Keep these identities separate in the read-only view.

| Term | Meaning |
| --- | --- |
| Occurrence | One placement in the composition, with its surrounding scopes. |
| Node | A schedulable unit of work. An occurrence of a leaf refers to a node. |
| Run | One submission of the selected plan. |

In `p & p`, a single-step plan has two occurrences and two nodes. A later explicit sharing operation could let two occurrences refer to one node. A label, command string or tree path cannot serve as the node's identity. Opaque identities should be stable across inspections of the same plan. No identity needs to survive reconstruction. Keep callbacks, raw arguments and environment values private.

### A dependency that crosses groups

Suppose A builds an application, B exports an API schema, C runs contract tests and D generates documentation.

| Plan | Prerequisites of C | Prerequisites of D |
| --- | --- | --- |
| Current expression `(A & B) + (C & D)` | A and B | A and B |
| Proposed explicit dependencies | A and B | B |

In the second row, D becomes ready as soon as B succeeds, even while A is running. The first row contains an explicit barrier. A scheduler must preserve it. M1 should let a test prove the barrier exists today and leave room to represent the missing A → D edge in the second row. Constructing and executing a general directed acyclic graph (DAG) belongs to M4.

### M2 · Report each node once

A [run report](https://github.com/openlepus/moonsh/issues/21) associates one terminal outcome with each selected node in a run. Link it back to every occurrence. A running peer interrupted by failure is cancelled. A queued node that never started is skipped. A branch omitted during selection has no entry. Record a group timeout at its scope and preserve completed results. Finalize the report after cancellation cleanup.

### Execution roadmap

- **M3 · Execution policy.** Offer a shared concurrency budget across submissions while retaining per-run defaults. Check nested submissions and waits with a single slot to avoid deadlock.
- **M4 · DAG scheduling.** Validate dependencies and cycles before starting work. Require explicit sharing and resolve deadline and cancellation ownership before sharing across scopes. Schedule ready nodes as prerequisites complete. A shared node runs at most once per run. Each new run starts fresh.
- **M5 · Resources and failures.** Evaluate [resource pools](https://ninja-build.org/manual.html#ref_pool) under the overall job limit. Keep fail-fast as the default. A keep-going policy can continue independent work while skipping descendants of a failed node.
- **M6 · Dynamic composition.** Distinguish choosing among known branches from generating new work from a typed result. Mark unresolved work in previews.

## Design references

- [Bun Shell](https://bun.com/docs/runtime/shell) inspired the treatment of interpolated strings as argument data. Moonsh implements this with [MoonBit template writes](https://www.moonbitlang.com/updates/2026/06/08/moonbit-0-10-0-release).
- [Boot tasks](https://github.com/boot-clj/boot/wiki/Tasks) compose Clojure middleware functions. Moonsh borrows the idea that a composition can be reused as another task. It represents the result as a plan.
- Andrey Mokhov, Neil Mitchell and Simon Peyton Jones, [*Build Systems à la Carte*](https://www.microsoft.com/en-us/research/publication/build-systems-la-carte/) (ICFP 2018). The distinction between scheduling and rebuilding informs the scope here. Moonsh schedules explicit work and leaves incremental rebuild decisions to the tools it runs.
- The MoonBit [operator table](https://docs.moonbitlang.com/en/stable/language/methods.html#operator-overloading) and [E4053](https://docs.moonbitlang.com/en/stable/language/error_codes/E4053.html) describe the operator and trait constraints behind the API.
