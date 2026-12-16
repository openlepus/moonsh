///|
/// MoonBit can wrap a named async function as Input[Unit]. A Plan has the
/// same input shape but returns a node, so sh[plan] can reuse the index.
pub(all) struct Input[T](async () -> T)

///|
/// A reusable description. Only submission or run starts the work.
pub type Plan = Input[Node]

///|
enum Node {
  Command(String, String, @process.Cmd)
  Action(String, async () -> Unit)
  Serial(Array[Plan])
  Parallel(Array[Plan])
  Deadline(Int32, Plan)
}

///|
/// Capture the finished node once, including any snapshot of child plans.
fn plan(node : Node) -> Plan {
  Input(() => node)
}

///|
/// Execute in order, stopping on the first failure.
pub fn seq(children : ArrayView[Plan]) -> Plan {
  plan(Serial(children.to_owned()))
}

///|
/// All independent children share one budget at run time.
pub fn par(children : ArrayView[Plan]) -> Plan {
  plan(Parallel(children.to_owned()))
}

///|
pub impl Add for Input[Node] with fn add(left, right) {
  plan(Serial([left, right]))
}

///|
pub impl BitAnd for Input[Node] with fn land(left, right) {
  plan(Parallel([left, right]))
}

///|
/// Wrap an existing command whose argv, cwd and environment stay opaque.
pub fn step(label : String, cmd : @process.Cmd) -> Plan {
  plan(Command(label, "<command>", cmd))
}

///|
/// Delay a named MoonBit function. Its input is evaluated at construction.
pub fn[A] action(label : String, f : async (A) -> Unit, input : A) -> Plan {
  plan(Action(label, () => f(input)))
}

///|
/// Apply a deadline to this whole subtree, including time queued for a slot.
pub fn Input::within(self : Plan, ms : Int32) -> Plan raise {
  guard ms > 0 else { fail("Expected a positive timeout in milliseconds") }
  plan(Deadline(ms, self))
}

///|
/// Preview the structure without running any command or native action.
/// Labels and literal template text are public. Keep private data in interpolations.
pub async fn Input::preview(self : Plan) -> String {
  let lines = []
  async fn render(plan : Plan, indent : String) -> Unit {
    let node = plan()
    match node {
      Command(label, summary, _) => {
        lines.push(indent + label)
        for line in summary.split("\n") {
          lines.push(indent + "  $ " + line.to_owned())
        }
      }
      Action(label, _) => lines.push(indent + label + " [MoonBit]")
      Serial(steps) | Parallel(steps) => {
        lines.push(
          indent + (if node is Serial(_) { "sequence" } else { "parallel" }),
        )
        for step in steps {
          render(step, indent + "  ")
        }
      }
      Deadline(ms, child) => {
        lines.push(indent + "within \{ms} ms")
        render(child, indent + "  ")
      }
    }
  }
  render(self, "")
  lines.join("\n")
}
