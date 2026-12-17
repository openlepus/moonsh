///|
/// MoonBit can wrap a named async function as Input[Unit]. A Plan has the
/// same input shape but returns a node, so sh[plan] can reuse the index.
pub(all) struct Input[T](async () -> T)

///|
/// A reusable description. Only submission or run starts the work.
pub type Plan = Input[Node]

///|
priv enum Expression {
  Command(String, String, @process.Cmd)
  Action(String, async () -> Unit)
  Serial(Array[Plan])
  Parallel(Array[Plan])
  Deadline(Int32, Plan)
}

///|
struct Node {
  id : NodeId
  expr : Expression
}

///|
/// Opaque construction identity. Comparable across views of the same plan.
#derive(Eq, Hash)
struct NodeId {
  serial : UInt64
}

///|
let next_id : Ref[UInt64] = Ref(0UL)

///|
fn new_id() -> NodeId {
  next_id.val += 1
  { serial: next_id.val, }
}

///|
/// Allocate once at construction, never per occurrence or submission.
fn plan(expr : Expression) -> Plan {
  let node = Node::{ id: new_id(), expr, }
  Input(() => node)
}

///|
/// Make an independent copy. Repeated references in this copy still share
/// one identity. Commands, closures and captured resources are unchanged.
pub fn Input::refresh(self : Plan) -> Plan {
  let ids : Map[NodeId, NodeId] = Map([])
  fn copy(p : Plan) -> Plan {
    Input(() => {
      let original = p()
      let id = match ids.get(original.id) {
        Some(id) => id
        None => {
          let id = new_id()
          ids[original.id] = id
          id
        }
      }
      let expr = match original.expr {
        Serial(children) => Serial(children.map(copy))
        Parallel(children) => Parallel(children.map(copy))
        Deadline(ms, child) => Deadline(ms, copy(child))
        leaf => leaf
      }
      { id, expr, }
    })
  }
  copy(self)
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
/// Defer a closure until the plan runs. Only the label appears in previews
/// and stage diagnostics, so keep private values in the closure.
pub fn task(label : String, work : async () -> Unit) -> Plan {
  plan(Action(label, work))
}

///|
/// Delay a named MoonBit function. Its input is evaluated at construction.
pub fn[A] action(label : String, f : async (A) -> Unit, input : A) -> Plan {
  task(label, () => f(input))
}

///|
/// Apply a deadline to this whole subtree, including time queued for a slot.
pub fn Input::within(self : Plan, ms : Int32) -> Plan raise {
  guard ms > 0 else { fail("Expected a positive timeout in milliseconds") }
  plan(Deadline(ms, self))
}
