# Did the glossary index run?

[Moonsh guide](../../README.mbt.md) · [Source](main.mbt)

A glossary can show just the term count or include an alphabetical index. Empty input must block both outputs. The same `index` variable answers two questions. Did the caller select it? If so, what happened during execution?

Run from the repository root on Linux with stable MoonBit and the `test`, `printf` and `sort` utilities. The example uses an in-memory list and writes only to the terminal.

```sh
moon run --deny-warn examples/selection
moon run --deny-warn examples/selection -- --summary
moon run --deny-warn examples/selection -- --fail
```

| Mode | `view.contains(index)` | `report[index]` | Expected output |
| --- | --- | --- | --- |
| Default | true | `Some` with `Succeeded` | The count and sorted terms, then `Index selection = succeeded`. |
| `--summary` | false | `None` | Only the count, then `Index selection = omitted`. The report has two rows. |
| `--fail` | true | `Some` with `Skipped` | `Index selection = skipped`. The report records the failed check and both skipped outputs. The process exits unsuccessfully. |

## Compose commands and a function

The command `test -n` checks for nonempty input. After it succeeds, a MoonBit function prints the count and a process pipeline sorts the terms. The two outputs may arrive in either order. The `&` operator allows them to run concurrently.

```moonbit nocheck
///|
async fn workflow(sh : @sh.Shell, args : Array[String]) -> Unit {
  let sample = ["task", "dependency", "plan"]
  let (terms, indexed) = match args {
    [_] => (sample, true)
    [_, "--summary"] => (sample, false)
    [_, "--fail"] => ([], true)
    _ => fail("Expected --summary or --fail")
  }
  let text = terms.join("\n")
  async fn print_count() -> Unit {
    @stdio.stdout.text.write("\{terms.length()} terms\n")
  }
  let Step(check) = sh.stage("Check input") <+ "test -n \{text}"
  let Step(count) = sh.stage("Count terms")[print_count]
  let Step(index) = sh.stage("Print index") <+ "printf %s \{text} | sort"

  let outputs = if indexed { count & index } else { count }
  run_checked(sh, check + outputs, check, index)
}
```

## Check dependencies and inspect results

`plan.inspect()` validates the selected plan once without starting tasks or opening a listener. The same snapshot answers both questions. Guard `requires(index, check)` with `contains(index)` because an omitted index has no node. A missing check raises `MissingNode`. An independent check fails the application rule below.

The `Report` submission resolves the plan again. Reuse the original steps so their identities match. A custom `Input` must return a stable descriptor to support identity queries.

```moonbit nocheck
///|
async fn run_checked(
  sh : @sh.Shell,
  plan : @sh.Plan,
  check : @sh.Plan,
  index : @sh.Plan,
) -> Unit {
  let view = plan.inspect()
  if view.contains(index) && !view.requires(index, check) {
    fail("The index requires an input check")
  }

  let Report(report) = sh[plan]
  let status = match report[index] {
    None => "omitted"
    Some(result) => "\{result.outcome}"
  }
  println("Index selection = \{status}")
  for (task, result) in report.entries() {
    let elapsed = match result.duration_ms {
      Some(ms) => " (\{ms} ms)"
      None => ""
    }
    println("\{task.label()} · \{result.outcome}\{elapsed}")
  }
  report.check()
}
```

## Read the completed run

Both lookup and iteration expose `outcome` and `duration_ms`. An omitted task has no row. A skipped task has no duration. A task that completed in less than a millisecond can show `0 ms`. The last line of the function propagates the original failure after printing the report. Use `let @sh.Run = sh[plan]` when you only need automatic error propagation.

A step keeps its identity when reused. If you create an independent copy with `let copy = index.refresh()`, save `copy` for its own queries. To check **every** task with the same label, use [one snapshot](../../docs/design.md#inspect-a-selected-plan) and iterate over `view.find("Print index")`.
