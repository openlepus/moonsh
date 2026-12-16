///|
/// Template fragments preserve argument boundaries. Only literal pipes
/// and newlines separate commands. No shell parses the interpolated values.
pub enum Part {
  Literal(String)
  Arg(String)
  Args(Array[String])
}

///|
pub trait ShellArg {
  fn part(Self) -> Part
}

///|
pub impl ShellArg for String with fn part(self) {
  Arg(self)
}

///|
pub impl ShellArg for Array[String] with fn part(self) {
  Args(self.copy())
}

///|
priv struct Template {
  parts : Array[Part]
}

///|
/// Preserve argument boundaries, then let the standard library own execution.
fn Template::compile(t : Template, ctx : Context) -> @process.Cmd raise {
  let steps : Array[@process.Cmd] = []
  let mut pipe : @process.Cmd? = None
  let words : Array[String] = []
  let mut word : StringBuilder? = None
  let mut after_list = false
  fn append(s : String) -> Unit raise {
    guard !after_list else { fail("Array must occupy a whole argument") }
    let buf = word.unwrap_or_else(() => StringBuilder())
    buf.write_string(s)
    word = Some(buf)
  }
  fn space() -> Unit {
    if word is Some(buf) {
      words.push(buf.to_string())
      word = None
    }
    after_list = false
  }
  fn finish(more : Bool) -> Unit raise {
    space()
    if !more && pipe is None && words.is_empty() {
      return
    }
    guard words is [name, .. args] else { fail("Missing pipeline command") }
    guard !words.any(w => w.contains("\u0000")) else { fail("NUL in argument") }
    let next = ctx.command(name, args)
    let stage = match pipe {
      Some(previous) => previous | next
      None => next
    }
    words.clear()
    if more {
      pipe = Some(stage)
    } else {
      steps.push(stage)
      pipe = None
    }
  }
  for part in t.parts {
    match part {
      Arg(value) => {
        guard !words.is_empty() else {
          fail("Use argv for a dynamic executable")
        }
        append(value)
      }
      Args(values) => {
        guard !words.is_empty() && word is None && !after_list else {
          fail("Array must occupy a whole argument after the executable")
        }
        words.append(values)
        after_list = true
      }
      Literal(s) =>
        for c in s {
          match c {
            ' ' | '\t' => space()
            '|' => finish(true)
            '\n' => finish(false)
            'a'..<='z'
            | 'A'..<='Z'
            | '0'..<='9'
            | '_'
            | '-'
            | '.'
            | '/'
            | '%'
            | '='
            | ','
            | ':'
            | '+' => append(c.to_string())
            _ => fail("Unsupported syntax in literal: \{c}")
          }
        }
    }
  }
  finish(false)
  guard !steps.is_empty() else { fail("Empty template") }
  @process.Cmd::sequence(steps)
}

///|
pub impl ShellArg for Int32 with fn part(self) {
  Arg(self.to_string())
}
