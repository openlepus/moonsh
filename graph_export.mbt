///|
/// A task tree preserves occurrences. Graph formats show each node once.
pub(all) enum PlanFormat {
  Tree
  Mermaid
  Dot
}

///|
/// Validate a plan and return text without executing tasks or writing output.
pub async fn Input::render(self : Plan, format : PlanFormat) -> String {
  match format {
    Tree => self.preview()
    Mermaid => self.inspect().to_mermaid()
    Dot => self.inspect().to_dot()
  }
}

///|
/// Export a Mermaid flowchart without Markdown fences. Only public labels
/// and the immediate dependencies between execution nodes are included.
pub fn PlanView::to_mermaid(self : PlanView) -> String {
  self.diagram(Mermaid)
}

///|
/// Export a Graphviz DOT digraph. The graph-local IDs and edges agree
/// with to_mermaid(). Rendering is left to the caller.
pub fn PlanView::to_dot(self : PlanView) -> String {
  self.diagram(Dot)
}

///|
priv enum DiagramFormat {
  Mermaid
  Dot
}

///|
/// Use the view's first-occurrence indices, never global construction IDs.
/// Show IDs on ambiguous labels so independent copies are easy to spot.
fn PlanView::diagram(self : PlanView, format : DiagramFormat) -> String {
  let nodes = self.nodes()
  let counts : Map[String, Int32] = Map([])
  for node in nodes {
    counts[node.label()] = counts.get_or_default(node.label(), 0) + 1
  }
  let lines = match format {
    Mermaid => ["flowchart LR"]
    Dot => ["digraph plan {", "  rankdir=LR", "  node [shape=box]"]
  }
  let used = Set([])
  for node in nodes {
    let id = "n\{node.index}"
    let label = node.label()
    let caption = if label.trim().is_empty() {
      id
    } else if counts[label] > 1 {
      "\{label} (\{id})"
    } else {
      label
    }
    // A literal label can already look like a generated caption or ID.
    let mut text = format.escape_label(caption)
    while !used.insert_and_check(text) {
      text += " (\{id})"
    }
    lines.push(
      match format {
        Mermaid => "  \{id}[\"\{text}\"]"
        Dot => "  \{id} [label=\"\{text}\"]"
      },
    )
  }
  let arrow = match format {
    Mermaid => "-->"
    Dot => "->"
  }
  for node in nodes {
    let parents = node.predecessors().map(parent => parent.index)
    parents.sort()
    for parent in parents {
      lines.push("  n\{parent} \{arrow} n\{node.index}")
    }
  }
  if format is Dot {
    lines.push("}")
  }
  lines.join("\n")
}

///|
/// Both formats accept quoted strings but have different escape rules.
/// Mermaid entities keep label text out of directives, HTML and icons.
/// In DOT, a bare backslash could substitute a node or graph name.
fn DiagramFormat::escape_label(self : DiagramFormat, label : String) -> String {
  let out = StringBuilder()
  for ch in label.replace_all(old="\r\n", new="\n") {
    match (self, ch) {
      (_, '\n' | '\r') => out.write_string("\\n")
      (_, '\t') => out.write_char(' ')
      (Dot, '"') => out.write_string("\\\"")
      (Dot, '\\') => out.write_string("\\\\")
      (Mermaid, '"' | '#' | '&' | '<' | '>' | '\\' | '%' | '$' | ':' | '`') =>
        out.write_string("#\{ch.to_int()};")
      (_, c) if c.to_int() < 32 => out.write_char('\uFFFD')
      (_, c) => out.write_char(c)
    }
  }
  out.to_string()
}
