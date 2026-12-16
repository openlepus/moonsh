///|
using @sh {type Line, type Spawn, type Job, type Step}

///|
async fn demo(sh : @sh.Script) -> Unit {
  let name = "MoonBit | shell"
  let Line(label) = sh <+ "printf %s \{name}"
  let Spawn(check) = sh <+ "test -n \{label}"
  let Job(message) = sh <+ "printf %s \{label} | tr a-z A-Z"
  @sh.Await[check]
  println(@sh.Await[message])

  let Step(first) = sh["First"] <+ "test -n \{name}"
  let Step(second) = sh["Second"] <+ "test -n \{label}"
  let plan = @sh.par([first, second])
  println(plan.preview())
  plan.run(jobs=2)
}

///|
async fn main {
  @sh.script <| demo
}
