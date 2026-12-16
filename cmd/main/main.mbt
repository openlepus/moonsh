///|
using @sh {type Step, type Spawn, type Line, wait}

///|
async fn demo(sh : @sh.Shell) -> Unit {
  let name = "MoonBit | shell"
  async fn check_output() -> Unit {
    let Line(label) = sh <+ "printf %s \{name} | tr a-z A-Z"
    assert_eq(label, "MOONBIT | SHELL")
  }

  let Step(prepare) = sh <+ "test -n \{name}"
  let Step(show) = sh <+ "echo \{name}"
  let Step(check) = sh[check_output]
  let plan = prepare + (show & check)
  println(plan.preview())
  let Spawn(job) = sh[plan]
  wait <| job
  let @sh.Run = sh <+ "echo done"
}

///|
async fn main {
  @sh.script <| demo
}
