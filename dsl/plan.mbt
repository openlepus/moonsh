///|
/// MoonBit can implicitly wrap a named function in a single-field struct.
/// Only Unit actions and the library's opaque plan descriptions are inputs.
pub(all) struct Input[T](async () -> T)

///|
/// Distinguish an already prepared tree from a user function returning a
/// core Plan. The latter must never be invoked implicitly by a preview.
struct Prepared(@core.Plan)

///|
/// Use Step or from_plan to construct a reusable plan.
pub type Plan = Input[Prepared]

///|
/// Lift a labelled stage or an existing scheduler plan into the DSL.
pub fn from_plan(plan : @core.Plan) -> Plan {
  Input(() => Prepared(plan))
}

///|
/// Resolve the composition into a scheduler tree without starting any leaves.
pub async fn Input::resolve(self : Plan) -> @core.Plan {
  let Prepared(plan) = self()
  plan
}

///|
/// Render the tree. Commands and named actions stay inert.
pub async fn Input::preview(self : Plan) -> String {
  self.resolve().preview()
}

///|
/// Run the tree using one shared job budget.
pub async fn Input::run(self : Plan, jobs~ : Int32 = 2) -> Unit {
  self.resolve().run(jobs~)
}

///|
/// Apply a deadline to a whole subtree, including queue time.
pub fn Input::within(self : Plan, ms : Int32) -> Plan raise {
  guard ms > 0 else { fail("Expected a positive timeout in milliseconds") }
  Input(() => Prepared(self.resolve().within(ms)))
}

///|
fn compose(children : ArrayView[Plan], parallel~ : Bool) -> Plan {
  let snapshot = children.to_owned()
  Input(() => {
    let plans = []
    for child in snapshot {
      plans.push(child.resolve())
    }
    Prepared(if parallel { @core.par(plans) } else { @core.seq(plans) })
  })
}

///|
/// Snapshot an ordered list of steps.
pub fn seq(children : ArrayView[Plan]) -> Plan {
  compose(children, parallel=false)
}

///|
/// Snapshot a list of independent steps.
pub fn par(children : ArrayView[Plan]) -> Plan {
  compose(children, parallel=true)
}

///|
pub impl Add for Input[Prepared] with fn add(left, right) {
  seq([left, right])
}

///|
pub impl BitAnd for Input[Prepared] with fn land(left, right) {
  par([left, right])
}
