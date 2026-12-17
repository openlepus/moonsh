///|
/// Tree positions preserve order and scope. Only leaves have graph vertices.
priv struct Position {
  path : @list.List[Int32]
  id : NodeId
  kind : OccurrenceKind
  label : String
  children : Array[Position]
}

///|
priv struct Vertex {
  positions : Array[Position]
  parents : Set[Int32]
  scopes : Array[NodeId]
}

///|
/// The index into this table is also the index into PlanView.vertices.
/// Dropping the table after inspection releases all private inputs.
priv struct Work {
  summary : String?
  invoke : async ((async (Output) -> Unit noraise)?) -> Unit
}

///|
priv struct Compiled {
  view : PlanView
  work : Array[Work]
}

///|
priv struct Builder {
  vertices : Array[Vertex]
  index : Map[NodeId, Int32]
  work : Array[Work]
  children : Map[(NodeId, Int32), Node]
  active : Set[NodeId]
}

///|
async fn Input::compile_plan(self : Plan) -> Compiled {
  let builder = Builder::{
    vertices: [],
    index: Map([]),
    work: [],
    children: Map([]),
    active: Set([]),
  }
  let (tree, _, _) = builder.visit(self(), @list.List([]), [])
  builder.validate()
  let view = PlanView::{
    tree,
    vertices: builder.vertices,
    index: builder.index,
  }
  { view, work: builder.work, }
}

///|
/// Resolve each child slot once per compilation. A hand-written Input may
/// produce fresh nodes, but all occurrences of a shared deadline must wait
/// for the same work. Only the position paths vary between occurrences.
async fn Builder::resolve(
  self : Builder,
  parent : NodeId,
  slot : Int32,
  input : Plan,
) -> Node {
  let key = (parent, slot)
  match self.children.get(key) {
    Some(node) => node
    None => {
      let node = input()
      self.children[key] = node
      node
    }
  }
}

///|
/// Return the entry and exit vertices of each subtree. Sequence wires one
/// frontier to the next. Parallel unions them without introducing a barrier.
async fn Builder::visit(
  self : Builder,
  node : Node,
  path : @list.List[Int32],
  scopes : Array[NodeId],
) -> (Position, Set[Int32], Set[Int32]) {
  let { id, expr, } = node
  guard self.active.insert_and_check(id) else {
    fail("Recursive Input refers to its enclosing plan")
  }
  defer self.active.remove(id)
  match expr {
    Command(label, summary, cmd) =>
      self.leaf({ path, id, kind: Command, label, children: [], }, scopes, {
        summary: Some(summary),
        invoke: emit => {
          match emit {
            Some(send) => run_streamed(cmd, send)
            None => cmd.run() |> ignore
          }
        },
      })
    Action(label, invoke) =>
      self.leaf({ path, id, kind: Action, label, children: [], }, scopes, {
        summary: None,
        invoke: _ => invoke(),
      })
    Deadline(ms, child) => {
      let (child, entries, exits) = self.visit(
        self.resolve(id, 0, child),
        @list.cons(0, path),
        [..scopes, id],
      )
      (
        { path, id, kind: Deadline(ms), label: child.label, children: [child], },
        entries,
        exits,
      )
    }
    Serial(parts) | Parallel(parts) => {
      let serial = expr is Serial(_)
      let children = []
      let entries = Set([])
      let mut exits = Set([])
      for i, part in parts {
        let (child, first, last) = self.visit(
          self.resolve(id, i, part),
          @list.cons(i, path),
          scopes,
        )
        children.push(child)
        if first.is_empty() {
          continue
        }
        if serial {
          if entries.is_empty() {
            entries.union_in_place(first)
          }
          for index in first {
            self.vertices[index].parents.union_in_place(exits)
          }
          exits = last
        } else {
          entries.union_in_place(first)
          exits.union_in_place(last)
        }
      }
      let kind : OccurrenceKind = if serial { Sequence } else { Parallel }
      let label = if serial { "sequence" } else { "parallel" }
      ({ path, id, kind, label, children, }, entries, exits)
    }
  }
}

///|
fn Builder::leaf(
  self : Builder,
  leaf : Position,
  scopes : Array[NodeId],
  work : Work,
) -> (Position, Set[Int32], Set[Int32]) raise {
  let index = match self.index.get(leaf.id) {
    Some(index) => {
      let vertex = self.vertices[index]
      guard vertex.scopes == scopes else { raise ScopeConflict(leaf.label) }
      vertex.positions.push(leaf)
      index
    }
    None => {
      let index = self.vertices.length()
      self.index[leaf.id] = index
      self.vertices.push({ positions: [leaf], parents: Set([]), scopes, })
      self.work.push(work)
      index
    }
  }
  let frontier = Set([index])
  (leaf, frontier, frontier)
}

///|
/// Walk prerequisites before scheduling anything. A back edge points to
/// the start of the cycle, so only include that part of the public path.
fn Builder::validate(self : Builder) -> Unit raise {
  let done = Set([])
  let active : Map[Int32, Int32] = Map([])
  let path = []
  fn visit(index : Int32) -> Unit raise {
    if done.contains(index) {
      return
    }
    let vertex = self.vertices[index]
    let label = vertex.positions[0].label
    if active.get(index) is Some(start) {
      let cycle = path[start:].to_owned()
      cycle.push(label)
      raise Cycle(cycle.rev())
    }
    active[index] = path.length()
    path.push(label)
    for parent in vertex.parents {
      visit(parent)
    }
    ignore(path.pop())
    active.remove(index)
    done.insert(index)
  }
  for i in 0..<self.vertices.length() {
    visit(i)
  }
}

///|
/// Show containment, public labels and redacted template text.
pub async fn Input::preview(self : Plan) -> String {
  let compiled = self.compile_plan()
  let lines = []
  fn render(p : Position, indent : String) -> Unit {
    match p.kind {
      Command => {
        lines.push(indent + p.label)
        let summary = compiled.work[compiled.view.index[p.id]].summary.unwrap()
        for line in summary.split("\n") {
          lines.push(indent + "  $ " + line.to_owned())
        }
      }
      Action => lines.push(indent + p.label + " [MoonBit]")
      Sequence | Parallel => lines.push(indent + p.label)
      Deadline(ms) => lines.push(indent + "within \{ms} ms")
    }
    for child in p.children {
      render(child, indent + "  ")
    }
  }
  render(compiled.view.tree, "")
  lines.join("\n")
}
