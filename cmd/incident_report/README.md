# Which endpoint should we investigate first?

English · [简体中文](README.zh-CN.md) · [Moonsh guide](../../README.mbt.md)

When HTTP 5xx responses spike, retries can make a single client's problem look widespread. This report ranks endpoints by failed requests and counts distinct clients to show the impact.

## Run the report

Use stable MoonBit on Linux with `printf`, `cut`, `sort` and `wc` on your PATH. Run this from the repository root.

```sh
moon run --deny-warn cmd/incident_report
```

[main.mbt](main.mbt) includes seven synthetic requests from one minute of traffic. Each row holds the time, client IP, path and HTTP status, separated by tabs. The example needs no log file or live service.

```text
HTTP 5xx responses    4 of 7
Affected clients      3
Check first           /api/checkout
Failures on route     3
Clients on route      2
```

**Start with `/api/checkout`.** It accounts for three of the four failures. Client `192.0.2.10` received two 503s and `192.0.2.12` received a 502. The remaining failure was a 500 on `/api/cart` for a third client.

## How the report works

`is_server_error` selects status codes 500–599. The missing icon's 404 stays in the request total. If no requests match, the function returns immediately.

The [package](moon.pkg) imports Moonsh as `@sh`. With `using @sh {type Job, wait}`, three independent pipelines start before the first `wait`. Each row passed to `printf` stays one argument, even if its path contains spaces or a literal pipe.

| Job | What the output tells us |
| --- | --- |
| `failed_routes` | Sorting groups repeated paths. `most_frequent_failure` counts each group and picks the first in C sort order on ties. |
| `affected_clients` | Counting distinct IP addresses gives the total number of affected clients across all routes. |
| `clients_by_route` | Deduplicating IP and path pairs lets MoonBit count each client once on the selected route. |

```moonbit nocheck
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
```

## Limits

This example treats an IP address as a client and ranks routes by failure count. Each pipeline receives the sample as command arguments and captures up to 65,536 bytes of output. For large logs, stream records from a file and aggregate before capturing results.

The [tests](main_wbtest.mbt) cover retries, ties, paths with spaces and pipes, and inputs with no server errors.
