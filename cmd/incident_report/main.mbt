///|
using @sh {type Job, wait}

///|
/// One minute of synthetic access logs. Columns are time, client, path and status.
let access_log : Array[String] = [
  "12:41:03\t192.0.2.10\t/api/cart\t200", "12:41:09\t192.0.2.10\t/api/checkout\t503",
  "12:41:12\t192.0.2.10\t/api/checkout\t503", "12:41:20\t192.0.2.11\t/favicon.ico\t404",
  "12:41:27\t192.0.2.12\t/api/checkout\t502", "12:41:38\t192.0.2.13\t/api/cart\t500",
  "12:41:55\t192.0.2.12\t/api/checkout\t200",
]

///|
fn is_server_error(row : String) -> Bool {
  guard row.split("\t").to_array() is [_, _, _, status] else { return false }
  let code = @string.parse_int(status, radix=10) catch { _ => return false }
  code >= 500 && code < 600
}

///|
/// Sorted routes make retries consecutive. The first route wins a tie.
fn most_frequent_failure(paths : String) -> (String, Int32) {
  let mut previous = ""
  let mut count = 0
  let mut endpoint = ""
  let mut peak = 0
  for line in paths.split("\n") {
    if line.is_empty() {
      continue
    }
    let path = line.to_owned()
    count = if path == previous { count + 1 } else { 1 }
    previous = path
    if count > peak {
      endpoint = path
      peak = count
    }
  }
  (endpoint, peak)
}

///|
async fn incident_report(shell : @sh.Shell, rows : Array[String]) -> String {
  let failures = rows.filter(is_server_error)
  if failures.is_empty() {
    return "No HTTP 5xx responses. Requests checked = \{rows.length()}"
  }

  // Keep retries in the request count, but count each affected client once.
  let sh = shell.env({ "LC_ALL": "C" })
  let format = "%s\n"
  let Job(failed_routes) = sh <+ "printf \{format} \{failures} | cut -f3 | sort"
  let Job(affected_clients) = sh <+
    "printf \{format} \{failures} | cut -f2 | sort -u | wc -l"
  let Job(clients_by_route) = sh <+
    "printf \{format} \{failures} | cut -f2,3 | sort -u"

  let (endpoint, peak) = most_frequent_failure(wait <| failed_routes)
  let affected = (wait <| affected_clients).trim()
  let pairs = wait <| clients_by_route
  let impacted = pairs
    .split("\n")
    .count_if(pair => pair.has_suffix("\t\{endpoint}"))
  (
    $|HTTP 5xx responses    \{failures.length()} of \{rows.length()}
    $|Affected clients      \{affected}
    $|Check first           \{endpoint}
    $|Failures on route     \{peak}
    $|Clients on route      \{impacted}
  )
}

///|
async fn triage_checkout_errors(sh : @sh.Shell) -> Unit {
  println(incident_report(sh, access_log))
}

///|
async fn main {
  @sh.script <| triage_checkout_errors
}
