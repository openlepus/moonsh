///|
using @sh {type Job, wait}

///|
/// A small access log with tab-separated client, route and HTTP status.
let sample : Array[String] = [
  "alice\t/docs\t200", "bob\t/api\t503", "alice\t/api\t200", "chen\t/missing\t404",
  "bob\t/upload\t500", "chen\t/docs\t304",
]

///|
async fn report(sh : @sh.Shell, rows : Array[String]) -> String {
  // Each row is one argument. Launch all three queries before waiting.
  let format = "%s\n"
  let Job(clients) = sh <+ "printf \{format} \{rows} | cut -f1 | sort -u"
  let Job(routes) = sh <+ "printf \{format} \{rows} | cut -f2 | sort -u"
  let Job(statuses) = sh <+ "printf \{format} \{rows} | cut -f3"
  let users = (wait <| clients).split("\n").count_if(s => !s.is_empty())
  let paths = (wait <| routes).split("\n").count_if(s => !s.is_empty())
  let errors = (wait <| statuses).split("\n").count_if(s => s.has_prefix("5"))
  "requests=\{rows.length()} clients=\{users} routes=\{paths} server_errors=\{errors}"
}

///|
async fn demo(sh : @sh.Shell) -> Unit {
  println(report(sh, sample))
}

///|
async fn main {
  @sh.script <| demo
}
