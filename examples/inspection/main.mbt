///|
using @sh {type Plan}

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

///|
priv suberror EmptyInput

///|
fn stage(label : String) -> Plan {
  @sh.task(label, () => println(label))
}

///|
fn select(args : Array[String]) -> @sh.PlanFormat? raise {
  match args {
    [_] | [_, "mermaid"] => Some(Mermaid)
    [_, "dot"] => Some(Dot)
    [_, "tree"] => Some(Tree)
    [_, "run"] | [_, "run", _] => None
    _ => fail("Choose mermaid, dot, tree or run")
  }
}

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

///|
fn workflow(value : String) -> Plan {
  let input = @sh.task("Input", () => {
    guard !value.is_empty() else { raise EmptyInput }
    println("Input")
  })
  let shared = stage("Shared")
  let left = stage("Left")
  let right = stage("Right")
  let join = stage("Join")
  connect(input, shared, left, right, join)
}

///|
async fn main {
  let args = @env.args()
  let format = select(args)
  let value = if args is [_, "run", value] { value } else { "sample" }
  present(workflow(value), format, jobs=2)
}
