///|
/// Validation and lookup failures only contain public labels.
pub suberror PlanError {
  Cycle(Array[String])
  ScopeConflict(String)
  MissingNode(String)
  CompositePlan
  ForeignView
}

///|
pub impl Show for PlanError with fn output(self, logger) {
  match self {
    Cycle(path) =>
      logger.write_string(
        "Dependency cycle: " +
        path.join(" + ") +
        ". For independent work, use " +
        path.join(" + ") +
        ".refresh()",
      )
    ScopeConflict(label) =>
      logger.write_string(
        "Conflicting deadlines for \{label}. Apply a common deadline or use refresh()",
      )
    MissingNode(label) =>
      logger.write_string("\{label} is absent from this plan")
    CompositePlan =>
      logger.write_string("Expected a command or action, got a composite plan")
    ForeignView =>
      logger.write_string("Both nodes must belong to the same plan view")
  }
}

///|
/// A validated snapshot. Its tree and dependency graph contain only metadata.
struct PlanView {
  tree : Position
  vertices : Array[Vertex]
  index : Map[NodeId, Int32]
}

///|
/// A reference to one distinct execution node in a particular view.
struct NodeRef {
  view : PlanView
  index : Int32
}

///|
/// One position in a plan, including its original grouping.
struct Occurrence {
  view : PlanView
  position : Position
}

///|
#derive(Eq)
pub(all) enum OccurrenceKind {
  Command
  Action
  Sequence
  Parallel
  Deadline(Int32)
}

///|
/// Validate and inspect a plan without starting its commands or actions.
pub async fn Input::inspect(self : Plan) -> PlanView {
  self.compile_plan().view
}

///|
/// Check the entire plan for cycles and incompatible scopes without
/// starting tasks or reporters. Use inspect() to retain the validated view.
pub async fn Input::validate(self : Plan) -> Unit {
  self.inspect() |> ignore
}

///|
/// Check whether this plan selects a leaf by identity. An omitted leaf
/// returns false. A group or deadline wrapper raises CompositePlan.
pub async fn Input::contains(self : Plan, step : Plan) -> Bool {
  self.inspect().contains(step)
}

///|
/// Check if prerequisite must succeed before target can start, directly
/// or transitively. Both arguments must be selected leaves. An absent leaf
/// raises MissingNode and a group or deadline wrapper raises CompositePlan.
///
/// ```mbt check
/// async test {
///   let read = @sh.task("Read", () => ())
///   let verify = @sh.task("Verify", () => ())
///   let publish = @sh.task("Publish", () => ())
///   let plan = read + verify + publish
///   let view = plan.inspect()
///   assert_true(view.contains(verify))
///   assert_true(view.requires(publish, read))
/// }
/// ```
pub async fn Input::requires(
  self : Plan,
  target : Plan,
  prerequisite : Plan,
) -> Bool {
  self.inspect().requires(target, prerequisite)
}

///|
/// Resolve only the leaf argument and look up its identity in this snapshot.
/// An absent leaf returns false. Groups and deadlines raise CompositePlan.
pub async fn PlanView::contains(self : PlanView, step : Plan) -> Bool {
  let (id, _) = step.resolve_leaf()
  self.index.contains(id)
}

///|
/// Test strict, transitive precedence in this snapshot. Both arguments
/// must be selected leaves, as for node().
pub async fn PlanView::requires(
  self : PlanView,
  target : Plan,
  prerequisite : Plan,
) -> Bool {
  self.node(target).requires(self.node(prerequisite))
}

///|
/// The outermost group or leaf of the selected expression.
pub fn PlanView::root(self : PlanView) -> Occurrence {
  { view: self, position: self.tree, }
}

///|
/// All distinct leaves in order of first appearance.
pub fn PlanView::nodes(self : PlanView) -> Array[NodeRef] {
  Array::makei(self.vertices.length(), i => { view: self, index: i, })
}

///|
/// Resolve a leaf by identity. Groups and absent leaves are errors.
pub async fn PlanView::node(self : PlanView, plan : Plan) -> NodeRef {
  let (id, label) = plan.resolve_leaf()
  match self.index.get(id) {
    Some(index) => { view: self, index, }
    None => raise MissingNode(label)
  }
}

///|
async fn Input::resolve_leaf(self : Plan) -> (NodeId, String) {
  let node = self()
  match node.expr {
    Command(label, _, _) | Action(label, _) => (node.id, label)
    _ => raise CompositePlan
  }
}

///|
/// Match public labels, including any independent copies.
pub fn PlanView::find(self : PlanView, label : String) -> Array[NodeRef] {
  self.nodes().filter(n => n.label() == label)
}

///|
/// The construction identity, independent of the current view or run.
pub fn NodeRef::id(self : NodeRef) -> NodeId {
  self.view.vertices[self.index].positions[0].id
}

///|
/// The public label of this step.
pub fn NodeRef::label(self : NodeRef) -> String {
  self.view.vertices[self.index].positions[0].label
}

///|
/// Every referring position, in source order.
pub fn NodeRef::occurrences(self : NodeRef) -> Array[Occurrence] {
  self.view.vertices[self.index].positions.map(position => {
    view: self.view,
    position,
  })
}

///|
/// The immediate prerequisites contributed by all occurrences.
pub fn NodeRef::predecessors(self : NodeRef) -> Array[NodeRef] {
  [
    for index in self.view.vertices[self.index].parents => {
      { view: self.view, index, }
    }
  ]
}

///|
/// Strict transitive precedence. Both references must come from one view.
pub fn NodeRef::requires(self : NodeRef, other : NodeRef) -> Bool raise {
  guard physical_equal(self.view, other.view) else { raise ForeignView }
  let seen = Set([self.index])
  let pending = [self.index]
  while pending.pop() is Some(index) {
    for parent in self.view.vertices[index].parents {
      if parent == other.index {
        return true
      }
      if seen.insert_and_check(parent) {
        pending.push(parent)
      }
    }
  }
  false
}

///|
/// Whether this position is a command, action, sequence, parallel group or deadline.
pub fn Occurrence::kind(self : Occurrence) -> OccurrenceKind {
  self.position.kind
}

///|
/// Ordered child positions. Leaves have no children.
pub fn Occurrence::children(self : Occurrence) -> Array[Occurrence] {
  self.position.children.map(position => { view: self.view, position, })
}

///|
/// Resolve a leaf to its node. Groups and deadlines have no execution node.
pub fn Occurrence::node(self : Occurrence) -> NodeRef? {
  self.view.index
  .get(self.position.id)
  .map(index => { view: self.view, index, })
}

///|
/// Zero-based child indices from the root, including deadline wrappers.
pub fn Occurrence::path(self : Occurrence) -> Array[Int32] {
  self.position.path.to_array().rev()
}
