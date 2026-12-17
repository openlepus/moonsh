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
fn stage(label : String) -> Plan {
  @sh.action(label, _ => fail("Unexpected execution of " + label), ())
}

///|
async fn main {
  let input = stage("Input")
  let shared = stage("Shared")
  let left = stage("Left")
  let right = stage("Right")
  let join = stage("Join")
  let plan = connect(input, shared, left, right, join)
  let view = plan.inspect()
  assert_eq(view.node(shared).occurrences().length(), 2)
  assert_true(view.node(left).requires(view.node(input)))
  assert_false(view.node(right).requires(view.node(input)))
  assert_true(view.node(join).requires(view.node(shared)))
  match @env.args() {
    [_] | [_, "mermaid"] => println(view.to_mermaid())
    [_, "dot"] => println(view.to_dot())
    [_, "tree"] => println(plan.preview())
    _ => fail("Choose mermaid, dot or tree")
  }
}
