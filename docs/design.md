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

The parser supports a small command language. It does not evaluate arbitrary shell source. Previews hide interpolations. Labels, literals and program output can still disclose data.

## From plan inspection to dependency scheduling

**Published behavior (v0.2.0).** The [scheduler](../schedule.mbt) traverses a [tree](../plan.mbt). Each occurrence can run. With a successful single step `p`, `p & p` runs twice. Each submission has its own job budget. Nested groups share it. A pipeline or MoonBit action occupies one slot. A deadline starts on entry to a subtree and includes time waiting for a slot.

**Planned breaking change.** The [roadmap](https://github.com/openlepus/moonsh/issues/22) adopts sharing by default within a run and `refresh()` for independent work. These features and the inspection examples below are design proposals for [M1](https://github.com/openlepus/moonsh/issues/20). The published package has neither API. Inspection and execution must agree before the change ships.

### M1a · Share dependencies within a run

A **plan** describes work. A **run** submits a plan once. An **occurrence** is a position in the expression, with its enclosing groups and deadlines. A **node** is the schedulable work behind a leaf. A node can have many occurrences and can start at most once per run.

Constructing a step gives it an identity. Aliases, `let Step(q) = sh[p]`, function arguments and composition preserve it. Constructing two steps separately keeps them independent, even for the same command or MoonBit function. Labels, command text, closure addresses and tree paths cannot identify nodes.

| Plan | Expected behavior when steps succeed |
| --- | --- |
| `p & p` | Two occurrences, one node, one invocation. |
| `p & p.refresh()` | Two independent nodes, eligible to run in parallel. |
| `let q = p.refresh()`, then `q & q` | Both occurrences share the copy. |
| `check + format + check.refresh()` | Check once before formatting and once afterwards. |
| `g + g.refresh()` | Start a second copy of the entire graph after the first succeeds. |

Each call to `refresh()` returns a lazy plan. Map each original node to one new identity and preserve internal sharing, order, labels and scopes. A schema export used by two branches of `g` runs once in each copy. The original plan stays intact. Captured state, files and running handles are unchanged. Repeated waits on a handle observe one execution. A new submission has its own execution state.

**Collect dependencies before starting work (fan-in).** In `(a + c) & (b + c)`, the single `c` must wait for both parents. Starting it when the first branch arrives would violate the other branch's sequence. Every `+` retains its barrier. A slot limit can delay a node without adding a dependency. The same rules apply to `seq` and `par`.

**Validate the complete graph.** Reject self-dependencies (`p + p`), cycles (`check + format + check`) and incompatible deadline or cancellation scopes before any step starts. Inspection and execution should identify the same problem using public labels and positions. Suggest `check.refresh()` for the second check. Give both references a common deadline with `(p & p).within(ms)`. Reject ambiguous ownership in `p.within(ms) & p` or use an independent copy for the second branch.

### M1b · Inspect a selected plan

The occurrence tree describes **containment**. The directed acyclic graph (DAG) describes **precedence** between execution nodes. Inspection exposes both in a single view.

Suppose contract tests need a compiled application and an exported schema. Documentation needs only the schema. Given four steps, the proposed API lets a test check this rule without starting any command or MoonBit action.

```moonbit
let verify = (compile & schema) + tests
let document = schema + docs
let pipeline = verify & document

let view = pipeline.inspect()
let export_node = view.node(schema)
let guide = view.node(docs)
assert_eq(view.nodes().length(), 4)
assert_eq(export_node.occurrences().length(), 2)
assert_true(view.node(tests).requires(export_node))
assert_true(guide.requires(export_node))
assert_false(guide.requires(view.node(compile)))
assert_true(view.node(tests).requires(view.node(compile)))
```

Compare this with `(compile & schema) + (tests & docs)`. That expression explicitly makes documentation wait for compilation. Both plans require the schema before tests. The graph belongs to the selected plan, so a dependency query needs that plan's view.

| Candidate API | Contract |
| --- | --- |
| `pipeline.inspect()` | Validate the plan and return a read-only view. Keep the plan executable. |
| `view.root()` | Walk the occurrence tree in source order. Expose kinds, public labels, ordered children, deadlines and a node reference for each leaf. |
| `view.nodes()`, `view.node(p)` | List distinct nodes or resolve a leaf by construction identity. Diagnose an absent or composite plan. |
| `view.find(label)` | Return all distinct nodes with the label, including independent copies. An absent label yields an empty collection. |
| `node.id()`, `node.occurrences()` | Correlate an opaque identity with all its positions. Preserve IDs across inspections of the same plan. |
| `node.requires(other)` | Check whether the other node must succeed before this node can start, including transitive prerequisites. A node never requires itself in a valid graph. Reject references from another view. |

For a separate package plan, the project labels each packaging step `Archive`. Require at least one match and check **every** distinct archive, including copies with the same label.

```moonbit
let view = pipeline.inspect()
let required = view.node(tests)
let archives = view.find("Archive")
assert_true(archives.length() > 0)
for output in archives {
  assert_true(output.requires(required))
}
```

- `(tests + archive) & archive` passes. Both occurrences refer to a single node guarded by tests.
- `(tests + archive) & archive.refresh()` is a valid graph that fails this project rule. The independent copy has no test prerequisite.
- `tests + validate + archive` passes through a transitive prerequisite. Reversing the order or making the two steps parallel fails.

**API review.** The current [Plan representation](../plan.mbt) wraps an async function. Allow `inspect()` in an async context. Check how to expose construction identity for `view.node(p)` without evaluating arbitrary user code before promising synchronous lookups. Keep callbacks, raw arguments, interpolated values and environment data out of the view. The names of inspection methods remain open.

### M2 · Report each node once

A [run report](https://github.com/openlepus/moonsh/issues/21) records one terminal outcome per selected node per run. Link it to every occurrence. Two submissions of `p & p` yield one outcome each. One submission of `p & p.refresh()` yields two. A failed shared prerequisite can block several consumers. A rejected graph starts no work.

Distinguish running work interrupted by cancellation, queued work skipped before it started and branches omitted during selection. Omitted branches have no entry. Record timeouts at their scope, preserve completed outcomes and finalize the report after cleanup.

### Execution roadmap

- **M3 · Execution policy.** Share a concurrency budget across submissions by opt-in. Keep their execution states independent. Check nested waits with one slot.
- **M4 · DAG scheduling.** Use available slots for ready nodes without inserting barriers between topological levels. With two slots and compilation still running, let documentation start as soon as the schema is ready in the first example. Preserve M1 dependencies and M2 outcomes.
- **M5 · Resources and failures.** Evaluate [resource pools](https://ninja-build.org/manual.html#ref_pool), scoped cleanup and keep-going alongside default fail-fast behavior. For first success, `(a | b) + c` requires one successful alternative. Neither alone is mandatory. In `(a | b) & (b + c)`, a win by `a` must leave `b` available to `c`. Isolate candidate failures and await cleanup of unneeded work.
- **M6 · Dynamic composition.** Distinguish choosing among known branches from generating new work from a typed result. Mark unresolved work in previews.

## Design references

- [sbt task graphs](https://www.scala-sbt.org/1.x/docs/Task-Graph.html) illustrate how multiple dependents can share one execution of a prerequisite.
- [Bun Shell](https://bun.com/docs/runtime/shell) inspired the treatment of interpolated strings as argument data. Moonsh implements this with [MoonBit template writes](https://www.moonbitlang.com/updates/2026/06/08/moonbit-0-10-0-release).
- [Boot tasks](https://github.com/boot-clj/boot/wiki/Tasks) compose Clojure middleware functions. Moonsh borrows the idea that a composition can be reused as another task. It represents the result as a plan.
- Andrey Mokhov, Neil Mitchell and Simon Peyton Jones, [*Build Systems à la Carte*](https://www.microsoft.com/en-us/research/publication/build-systems-la-carte/) (ICFP 2018). The distinction between scheduling and rebuilding informs the scope here. Moonsh schedules explicit work and leaves incremental rebuild decisions to the tools it runs.
- The MoonBit [operator table](https://docs.moonbitlang.com/en/stable/language/methods.html#operator-overloading) and [E4053](https://docs.moonbitlang.com/en/stable/language/error_codes/E4053.html) describe the operator and trait constraints behind the API.
