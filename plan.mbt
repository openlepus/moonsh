///|
/// A reusable description of ordered and independent work. Only run executes it.
enum Plan {
  Command(String, String, @process.Cmd)
  Action(String, async () -> Unit)
  Serial(Array[Plan])
  Parallel(Array[Plan])
  Deadline(Int32, Plan)
}

///|
/// Execute in order, stopping on the first failure. The list is snapshotted.
pub fn seq(children : ArrayView[Plan]) -> Plan {
  Serial(children.to_owned())
}

///|
/// Mark independent children. All branches share one budget at run time.
pub fn par(children : ArrayView[Plan]) -> Plan {
  Parallel(children.to_owned())
}

///|
/// Run the right child only after the left child succeeds.
pub impl Add for Plan with fn add(left, right) {
  Serial([left, right])
}

///|
/// Run two independent children under the enclosing plan's job limit.
pub impl BitAnd for Plan with fn land(left, right) {
  Parallel([left, right])
}

///|
/// Wrap an existing command whose argv, cwd and environment stay opaque.
pub fn step(label : String, cmd : @process.Cmd) -> Plan {
  Command(label, "<command>", cmd)
}

///|
/// Delay a named MoonBit function. Its input is evaluated at construction.
/// Example: @sh.action("Check header", check_header, path).
pub fn[A] action(label : String, f : async (A) -> Unit, input : A) -> Plan {
  Action(label, () => f(input))
}

///|
/// Apply a deadline to this whole subtree, including time queued for a slot.
pub fn Plan::within(self : Plan, ms : Int32) -> Plan raise {
  guard ms > 0 else { fail("Expected a positive timeout in milliseconds") }
  Deadline(ms, self)
}

///|
/// Preview the structure without running any command or native action.
/// Labels and literal template text are public. Keep private data in interpolations.
pub fn Plan::preview(self : Plan) -> String {
  let lines = []
  fn render(plan : Plan, indent : String) -> Unit {
    match plan {
      Command(label, summary, _) => {
        lines.push(indent + label)
        for line in summary.split("\n") {
          lines.push(indent + "  $ " + line.to_owned())
        }
      }
      Action(label, _) => lines.push(indent + label + " [MoonBit]")
      Serial(steps) | Parallel(steps) => {
        lines.push(
          indent + (if plan is Serial(_) { "sequence" } else { "parallel" }),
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
