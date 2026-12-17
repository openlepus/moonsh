///|
using @sh {type Plan, type Step, type Spawn, type Await}

///|
fn fork_join(start : Plan, branches : Array[Plan], finish : Plan) -> Plan {
  start + @sh.par(branches) + finish
}

///|
async fn joined() -> Unit {
  @stdio.stdout.text.write("Joined\n")
}

///|
async fn compose(sh : @sh.Shell) -> Unit {
  let Step(start) = sh <+ "echo Start"
  let Step(left) = sh <+ "echo Left"
  let Step(right) = sh <+ "echo Right"
  let Step(finish) = sh[joined]
  let flow = fork_join(start, [left, right], finish)
  let Spawn(job) = sh[flow]
  let Await(_) = sh[job]
}

///|
async fn main {
  @sh.script(compose, jobs=2)
}
