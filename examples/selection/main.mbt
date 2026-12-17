///|
using @sh {type Step, type Report}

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

///|
async fn main {
  @sh.script(sh => workflow(sh, @env.args()))
}
