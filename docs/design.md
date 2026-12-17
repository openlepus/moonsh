# Moonsh DSL design

[Moonsh guide](../README.mbt.md)

## Everything is a Plan

Every unit of **schedulable work** has the same type, `Plan`. A command, a deferred MoonBit function and a group of tasks can occupy the same position in a composition. Sequence (`+`), parallel composition (`&`), `seq`, `par`, `within` and `refresh` all return a plan. A helper can accept and return plans without knowing how its inputs were built. Applications choose dependencies, resource lifetimes and error presentation.

| Intent | Interface | Lifetime |
| --- | --- | --- |
| Define and combine work | `let Step(p) = sh <+ "moon test"`, `let Step(q) = sh[work]`, `p + q` | Reusable description. Composition starts no work. |
| Inspect or submit it | `plan.render(Tree)`, `let @sh.Run = sh[plan]`, `plan.run()` | Inspection validates without running tasks. Each submission schedules its own work. |
| Explain a submission | `RunReport` | One completed run. Repeated or overlapping runs have independent outcomes and timings. |

The pattern on the left selects the operation. `Step` binds a plan. Direct command capture still yields text. A handle observes work that has already started. Turning a handle into a step schedules a wait, so even a refreshed wait observes the same job.

Scripts can keep the original step variables from composition through inspection. For repeated queries, graph exports or custom reporters, a read-only `PlanView` exposes identities and positions in one validated snapshot. The [reporting interfaces](#run-reports) keep run-specific state separate from the reusable plan.

## Named functions

`@sh.task(label, work)` builds a plan from an `async () -> Unit` closure. The equivalent binding is `let Step(p) = sh.stage(label)[work]`, or `let Step(p) = ctx[label][work]` in a synchronous builder. Only the label is taken from the stage. A closure controls its own working directory and environment. Evaluating a closure factory happens when constructing the plan. Invoking its result waits for scheduler admission.

The public label appears in previews, graphs, events, reports and errors. It does not determine identity. Use `@sh.action(label, f, input)` for an already evaluated argument.

## Plan-time analysis

A higher-order function can validate configuration and choose a closure before returning it. For example, the [versioned manifest](../examples/build_workflow/README.md#generate-an-artifact-manifest) checks a revision and computes a destination while constructing the plan. The closure performs filesystem operations only during execution.

To make a decision visible in the dependency graph, select **plans** before composing them. In the [optional index test](../named_task_test.mbt), publication waits for statistics and, when selected, an index. Omitting the index removes its node entirely. This differs from a selected task that the scheduler skips after a failure.

Inspection checks the resulting graph, including cycles, scope conflicts and prerequisite relationships. It cannot infer the behavior of a closure or predict results produced during execution. A factory is ordinary MoonBit code and runs even when the caller only requests a preview. Keep it free of resource acquisition and other external effects when previews must be inert.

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

## Plan identity and inspection

### Why a plan contains more than a dependency graph

The [graph builder](../graph.mbt) resolves a plan before preview, inspection or execution. A well-formed expression can contain a dependency cycle, as in `(a + b) & (b + a)`. Validation must succeed before the [scheduler](../schedule.mbt) admits any task.

| Representation | What it preserves |
| --- | --- |
| Expression tree | Ordered positions, nested groups and ownership of deadlines. A shared leaf may appear at several paths. |
| Dependency graph | One vertex per distinct leaf, indexed by identity. Each vertex collects the direct prerequisites from all positions. After validation this graph is a DAG. |
| Executable work | The command or function associated with each vertex. Inspection and report snapshots need only metadata. |

For example, `(a + b).within(1000)` and `a.within(1000) + b.within(1000)` both have the edge `a → b`. The first gives both tasks one shared second. The second starts a separate deadline for each task. The scheduler needs both the scope tree and the precedence edges.

Keep the dependency graph internal. A [MoonBit type alias](https://docs.moonbitlang.com/en/stable/language/fundamentals.html#type-alias) makes two names interchangeable. Aliasing `Plan` to the graph would erase the distinction between a composable description and a validated projection. The current [`Plan = Input[Node]`](../plan.mbt) alias serves a different purpose. It lets plans share the `sh[…]` input convention with bare functions and handles.

Dependencies belong to the enclosing plan. In `a + b + c`, the direct predecessor of `c` is `b`, yet running `b` by itself would omit `a`. A list of predecessors describes adjacency. Extracting an executable subplan would also require transitive prerequisites, sharing, sequence barriers and enclosing deadlines.

Each submission has its own job budget. Nested groups share it. A pipeline or MoonBit action occupies one slot. Waiting for a prerequisite or for an already running node uses no slot. A deadline starts on entry to its subtree and includes time waiting for a slot.

### Share dependencies within a run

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

**Validate the complete graph.** Reject self-dependencies (`p + p`), cycles (`check + format + check`) and incompatible deadline or cancellation scopes before any step starts. Inspection and execution identify the same problem using public labels. Suggest `check.refresh()` for the second check. Give both references a common deadline with `(p & p).within(ms)`. Reject ambiguous ownership in `p.within(ms) & p` or use an independent copy for the second branch.

### Inspect a selected plan

Use `plan.render(Tree)`, `plan.render(Mermaid)` or `plan.render(Dot)` for text. Each option reuses the corresponding preview or graph exporter. No task runs and no output is written. Use `plan.inspect()` for queries or to export both diagrams from one validated view. Execution still goes through `plan.run(...)` or the shell receiver. The [inspection example](../examples/inspection/README.md#share-the-decision-at-the-application-boundary) maps its own input to a format and handles an application-specific failure.

The occurrence tree describes **containment**. The directed acyclic graph (DAG) describes **precedence** between execution nodes. Inspection exposes both in a single view.

Suppose contract tests need a compiled application and an exported schema. Documentation needs only the schema. Given four steps, the [inspection API](../inspection.mbt) lets a test check this rule without starting any command or MoonBit action.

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

Compare this with `(compile & schema) + (tests & docs)`. That expression explicitly makes documentation wait for compilation. Both plans require the schema before tests. Each answer depends on the selected composition.

**Direct queries and snapshots.** For one question, use a direct query such as `pipeline.requires(docs, schema)`. It validates the whole plan. For several questions, inspect once and call `view.contains(docs)` and `view.requires(docs, schema)`. Both use the same validated graph. They resolve only their leaf arguments, so a hand-written input that constructs a fresh leaf on every call cannot match its earlier identity. A later submission resolves the plan independently.

| Direct query | Semantics |
| --- | --- |
| `plan.validate()` | Check cycles and scope ownership without starting tasks or opening a reporter. |
| `plan.contains(step)` | Check selection by leaf identity. An omitted leaf returns false. |
| `plan.requires(target, prerequisite)` | Test strict precedence, including transitive dependencies. A missing endpoint raises `MissingNode`. A selected leaf never requires itself in a valid plan. |

Groups and deadline wrappers are valid receivers. Passing one as a leaf argument raises `CompositePlan`. Use the inspection view below to traverse groups, inspect individual positions or check all tasks sharing a label.

| API | Contract |
| --- | --- |
| `pipeline.inspect()` | Validate the plan and return a read-only view. Keep the plan executable. |
| `view.contains(step)`, `view.requires(target, prerequisite)` | Use the same identity, precedence and errors as direct queries on the plan. |
| `view.root()` | Walk the occurrence tree in source order. Expose kinds, public labels, ordered children, deadlines and a node reference for each leaf. |
| `view.nodes()`, `view.node(p)` | List distinct nodes or resolve a leaf by construction identity. Diagnose an absent or composite plan. |
| `view.find(label)` | Return all distinct nodes with the label, including independent copies. An absent label yields an empty collection. |
| `node.id()`, `node.occurrences()` | Correlate an opaque identity with all its positions. Preserve IDs across inspections of the same plan. |
| `occurrence.path()`, `occurrence.node()` | Follow zero-based child indices from the root. A leaf resolves to its execution node. A group or deadline returns `None`. |
| `node.predecessors()` | List distinct direct prerequisites contributed by all occurrences. |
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

**Inspection boundary.** Library-created plans wrap immutable descriptors. `inspect()` and `view.node(p)` are async because they obtain these descriptors through the [input type](../plan.mbt). The public `Input` constructor enables the compiler to wrap a bare function in `sh[build]`. Each inspection or run resolves a hand-written `Input` once per child position in its parent descriptor, even when the parent appears more than once. Return a stable descriptor to preserve identity across inspections. To defer a function until execution, use `sh[build]`, `@sh.task` or `@sh.action`. Neither the view nor its exports retain callbacks, raw arguments, interpolations or environment values.

### Export the graph

`view.to_mermaid()` and `view.to_dot()` return diagram source for [Mermaid](https://mermaid.js.org/syntax/flowchart.html) and [Graphviz DOT](https://graphviz.org/doc/info/lang.html). The [exporters](../graph_export.mbt) assign the same local IDs in order of first appearance. These IDs disambiguate repeated labels within one diagram. Use `node.id()` for identity across inspections of the same plan.

Each distinct execution node appears once, even if isolated. Arrows go from each direct prerequisite to its dependent. Scopes, job limits and observed timing add no arrows. Use the [inspection walkthrough](../examples/inspection/README.md) to compare the tree and both graphs. Rendering is a separate operation.

## Job limits across submissions

Each `plan.run(jobs=2)` and each default script submission owns its limit. Two concurrent submissions can therefore run four tasks. Set `@sh.script(workflow, jobs=2, shared=true)` to give all submissions through that receiver a single pool. Derived receivers such as `sh.at(dir)` use the same pool. Separate scripts and standalone calls such as `plan.run()` and `@sh.capture(cmd)` remain independent.

When submissions overlap, each plan can have at most `jobs` workers running or waiting for a shared slot. Other ready leaves wait within their own submission. A wide plan cannot fill the shared queue with all its remaining leaves. This limit applies per submission. It does not specify an order between independent tasks.

Each ordinary function, command or process pipeline occupies one slot through cleanup, regardless of the number of OS processes. Direct `Run`, `Line`, `Text`, `Job` and `Spawn` commands participate. Constructing a command or plan, waiting on a handle, joining an existing occurrence and waiting for prerequisites use no shared slots. A queued task can time out before admission. Its result is `Skipped`. Each submission retains its own graph, run ID, failure state and report. An unhandled background failure still propagates through its owning script group.

Use [`sh.scope(label, body)`](../examples/sharing/README.md#share-a-job-limit) when a step submits and waits for children. It captures the command context, then opens a nested script under the submitting executor. Its body coordinates work without a shared slot. Its child receiver shares the limit and reporter, and joins its own children on completion or cancellation. The outer graph sees one action. Plans submitted inside the body have separate graphs and reports. A scope and a handle wait can appear active alongside all workers, so `jobs` counts workers rather than visible rows.

Ordinary `sh[fn]` and `@sh.task` functions hold their slots for their entire invocation. A function awaiting new work in the same saturated pool can deadlock. Express known dependencies with `+` and `&`, or make the parent a scope and use its child receiver for nested work.

## Run reports

The application selects a plan and defines its own rules. Moonsh schedules the selected nodes. For example, the [workflow](../examples/build_workflow/main.mbt) reads Git paths and checks archive prerequisites in MoonBit. The scheduler has no knowledge of Git, build phases or artifacts.

Each selected leaf has one outcome and an optional elapsed time in a given submission. An omitted task has no entry. A skipped task has an entry with no duration. Zero milliseconds is a valid measurement. Iteration uses the completed snapshot and never resolves the original plan again. Summing leaf durations double-counts overlapping work.

The [glossary example](../examples/selection/README.md) uses `report[step]` to look up an original leaf. To read every selected task, iterate over `report.entries()` synchronously. Each pair contains a read-only `NodeRef` and the same `TaskResult` fields available through lookup. The progress event `Finished` still carries an `Outcome`.

### Reporters

Pass `reporter=@console.plain` or `reporter=@console.tree` to `@sh.script` for all submissions through its receiver, or to `plan.run` for a single submission. The [console package](../console/README.md) owns terminal detection and formatting. By default the scheduler emits no progress and allocates a report only when requested.

Use `@sh.reporters([@console.tree, events])` to observe a single submission from multiple destinations. Listeners share the run ID, node identities and timing data. Each notification visits subscribed listeners in declaration order. All refresh activities stop before final reports. A [JSON Lines reporter](../jsonl/README.md) emits lifecycle events by default, even when the console displays command output. Enable `logs=true` for each destination that should receive command text. Keep the machine-readable stream separate from human output.

Only an `on_output` subscription redirects inherited streams of scheduled commands through Moonsh. Each channel has a concurrent reader that awaits its subscribers, bounding memory and applying backpressure. Fragments preserve order within a channel. Separate channels and concurrent tasks can interleave. Pipe payloads, explicit redirects, captured output and arbitrary writes by MoonBit functions retain their own destinations. The report stores no logs. Treat child text as untrusted input.

Each validated submission opens one listener, including a plan submitted with `Spawn`. A direct command, a preview, a `Step` binding or a wait on a handle opens none. Explicitly composing a handle into a plan with `Step` creates an observable wait node when that plan runs. Derived receivers inherit the script's reporter. Direct calls to `plan.run` use their own options.

A custom `@sh.Reporter` is a non-raising async function from `@sh.RunInfo` to `@sh.Listener`. Allocate counters and buffers inside this function so overlapping submissions stay independent. Use `run.id()`, `run.view()` and `run.jobs()` for correlation and `@sh.listener(on_progress=..., on_report=...)` to subscribe. Setup can suspend for a terminal probe. Keep it short. A listener can supply a cooperative `background` activity for periodic updates. The scheduler stops and joins it before the final report. A reporter receives each notification before the corresponding callback supplied directly to `plan.run`.

Cancellation is cooperative. A custom reporter receives its final report once its factory has returned a listener. Keep setup short and release any resources acquired before a suspended factory is cancelled. If the built-in terminal probe is cancelled, Tree switches to Plain to report the interruption.

Parallel branches, deadlines and background refresh can put an action inside a nested task group. An action that requests cancellation of an enclosing group with `group.return_immediately()` should return immediately afterwards. The request can return to the action before cancellation reaches the nested group. Use `defer` for cleanup and raise a task error when a failure must block dependent work.

### Run duration

`report.elapsed_ms()` measures a single submission in whole milliseconds on a monotonic clock. Timing starts after validation, before reporter setup. It includes time waiting for dependencies and job slots, output handling, task cleanup and shutdown of reporter background activities. Overlapping tasks count once. An empty or fast run may take zero milliseconds.

Moonsh freezes the value before the first final report callback, including when cancellation interrupts reporter setup. All listeners, the direct callback and the `Report` binding see the same value. Final report delivery is outside the interval. Waiting on a completed handle leaves the measurement unchanged. Each submission has its own clock, even when two runs of the same plan overlap. JSON Lines v1 continues to report individual task durations.

### Task duration

The scheduler starts a monotonic timer at admission, after dependency and slot waits, and freezes it after invocation cleanup, before notifying listeners of completion. `run.elapsed_ms(node)` reads the active or frozen value. `report.duration_ms(node)` returns the same final value in whole milliseconds. A fast task can take zero milliseconds. A skipped or absent node returns `None`. All occurrences of a shared node use one measurement per run. A refreshed node has its own timer.

### Events and outcomes

Progress and reporting are independent. A synchronous `on_progress(node, event)` callback observes `Started` after admission and `Finished(outcome)` as the invocation leaves it. A shared node emits one pair per run. Waiting for the same node, waiting for a slot or skipping a step generates no event. Callbacks run inline, so keep them brief. Events follow actual execution order and may interleave.

Pass a synchronous, non-raising function to `plan.run(on_report=...)` to observe a completed submission. Validation happens first. An invalid plan or job limit starts no work and produces no report. After the task group has joined all children and finished cleanup, Moonsh calls the function once before returning or propagating an error. The default execution path allocates no report.

```moonbit
fn show_progress(node : @sh.NodeRef, event : @sh.Progress) -> Unit {
  match event {
    Started => println("\{node.label()} started")
    Finished(result) => println("\{node.label()} \{result}")
  }
}

fn show_results(report : @sh.RunReport) -> Unit {
  for (node, result) in report.entries() {
    println("\{node.label()}: \{result.outcome}")
  }
}

async fn run_tasks(plan : @sh.Plan) -> Unit {
  plan.run(jobs=2, on_progress=show_progress, on_report=show_results)
}
```

The correlation key is `(report.id(), node.id())`. The report exposes the validated view used by the scheduler. Entries follow the order of first appearance in the plan, independently of task completion order. Each node has one outcome shared by all its occurrences. `report.outcome(node)` accepts a reference from an earlier inspection by construction identity. It returns `None` for an omitted node, even if a selected node has the same label.

| Outcome | Meaning |
| --- | --- |
| `Succeeded` | The step completed successfully, even if a later step failed. |
| `Failed(reason)` | The step failed with `ExitCode(code)`, `SystemCode(code)` or `ActionError`. |
| `Cancelled` | The scheduler invoked the step and cancellation interrupted it. |
| `Skipped` | The scheduler never invoked the selected step. Waiting for dependencies or a free slot does not count as starting. |

`report.cause()` records the first reason admission stopped. `StepFailed(node)` identifies the failing node. In the report's view, `skipped.requires(node)` distinguishes a blocked dependent from unrelated work stopped by the same failure. `DeadlineExceeded(scope)` identifies the deadline occurrence, including its path and duration. A timeout can cancel running work while queued nodes stay skipped. `Interrupted` indicates external cancellation. Successful submissions return `None`.

### Binding a report

`let @sh.Report(report) = sh[plan]` submits a plan once and returns its completed report after cleanup. A stage failure stops admission as usual. Call `report.check()` after inspecting the results to propagate that failure. Use `Run` or `plan.run()` to propagate errors immediately after cleanup. Waiting on an existing handle creates no report.

| Stop cause | `succeeded()` | `failed()` | `check()` |
| --- | --- | --- | --- |
| None | true | false | Returns normally |
| StepFailed | false | true | Raises the original stage error |
| DeadlineExceeded | false | true | Raises the timeout, even if no leaf failed |
| Interrupted | false | false | No stage error to raise |

External cancellation unwinds the submission. Open observers can inspect the interrupted report. Calling `check()` repeatedly leaves the original error intact. Every trusted listener with the report can recover that error. Holding a failed report keeps its payload alive, including data attached by an action. The built-in summaries and lifecycle events use public labels, outcomes and timing only. Keep labels suitable for logs.

Use `report[step]` or `report.lookup(step)` from an async caller. Both resolve the leaf by identity and return `TaskResult?`. An omitted task gives `None`, a skipped task has an outcome with no duration, and completed work can take zero milliseconds. A refreshed copy has its own identity. Save the copy used in the plan for later queries. A sequence, parallel group or deadline wrapper raises `CompositePlan`. Synchronous callbacks can still use `NodeRef` accessors.

## Compatibility

Review upgrades against the generated interfaces in [v0.5.0](https://github.com/openlepus/moonsh/tree/v0.5.0) and the last published tag. Review source compatibility, observable behavior and the event protocol separately.

| Surface | Contract within a compatible release |
| --- | --- |
| Script source | Keep `sh <+`, `sh[fn]`, `sh[plan]`, `sh[handle]`, the documented binding patterns, operators and their result types. Adding a separate convenience method is additive. Check inferred function types and exhaustive matches when changing signatures or enums. |
| Execution | Preserve argument boundaries, lazy steps, dependency ordering, per-submission sharing, independent `refresh()` copies, default job limits, cancellation and cleanup. A changed default can break scripts even when they still compile. |
| Results | Preserve identity lookup, omitted vs skipped results, and one entry per selected node in first-appearance order. Changing `entries()` from outcomes to task results in [#62](https://github.com/openlepus/moonsh/issues/62) required a breaking change. |
| Inspection and reporting | Review public view methods, reporter callbacks and event ordering as source and behavioral contracts. Keep node IDs opaque. Console layout, graph formatting and the relative order of independent tasks can vary. |
| [JSON Lines v1](../jsonl/README.md#version-1) | Consumers ignore extra fields, skip unknown event types and reject unsupported versions before interpreting records. Preserve required fields, types and meanings. A string in place of integer `duration_ms` would require a new protocol version. |
| Implementation | Traversal, scheduler queues, internal representations and timing precision below a millisecond are private. Tests should check dependencies and limits without depending on a particular queue order. |

Prefer an additive alternative and deprecate the old entry point with a replacement before removal. If keeping both would be unsafe or ambiguous, explain the exception, affected callers and alternative in the issue and PR for maintainer review. Mark incompatible changes with `!` or a `BREAKING CHANGE` footer and describe the impact and replacement in the release notes. Under the [0.x policy](../CONTRIBUTING.md#publish-a-batch), features and breaking changes both advance the minor version. A package version never implicitly changes the wire version.

For each upgrade, run `moon info` and review `git diff v0.5.0 -- '*.mbti'` and the corresponding diff against the latest release. Run representative consumers on stable Wasm and Native using the [local checks](../CONTRIBUTING.md#local-checks), including selection and report lookups. Replay the recorded [v1 transcript](../jsonl/README.md#version-1) through the consumer alongside a fresh agent example. Check run and node correlation, task outcomes and completion, allowing identifiers and durations to vary.

## Design references

- [sbt task graphs](https://www.scala-sbt.org/1.x/docs/Task-Graph.html) illustrate how multiple dependents can share one execution of a prerequisite.
- [Bun Shell](https://bun.com/docs/runtime/shell) inspired the treatment of interpolated strings as argument data. Moonsh implements this with [MoonBit template writes](https://www.moonbitlang.com/updates/2026/06/08/moonbit-0-10-0-release).
- [Boot tasks](https://github.com/boot-clj/boot/wiki/Tasks) compose Clojure middleware functions. Moonsh borrows the idea that a composition can be reused as another task. It represents the result as a plan.
- Andrey Mokhov, Neil Mitchell and Simon Peyton Jones, [*Build Systems à la Carte*](https://www.microsoft.com/en-us/research/publication/build-systems-la-carte/) (ICFP 2018). The distinction between scheduling and rebuilding informs the scope here. Moonsh schedules explicit work and leaves incremental rebuild decisions to the tools it runs.
- The MoonBit [operator table](https://docs.moonbitlang.com/en/stable/language/methods.html#operator-overloading) and [E4053](https://docs.moonbitlang.com/en/stable/language/error_codes/E4053.html) describe the operator and trait constraints behind the API.
