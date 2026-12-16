///|
async test "checkout retries count as requests from the same client" {
  @sh.script(sh => {
    assert_eq(
      incident_report(sh, access_log),
      (
        #|HTTP 5xx responses    4 of 7
        #|Affected clients      3
        #|Check first           /api/checkout
        #|Failures on route     3
        #|Clients on route      2
      ),
    )
  })
}

///|
async test "the status column decides whether a request failed" {
  let rows = [
    "09:30:12\t192.0.2.5\t/docs | 503\t404", "09:30:23\t192.0.2.6\t/docs | 503\t200",
  ]
  @sh.script(sh => {
    assert_eq(
      incident_report(sh, rows),
      "No HTTP 5xx responses. Requests checked = 2",
    )
    assert_eq(
      incident_report(sh, []),
      "No HTTP 5xx responses. Requests checked = 0",
    )
  })
}

///|
async test "ties use the full path, including spaces and literal pipes" {
  let rows = [
    "09:30:01\t192.0.2.6\t/upload\t599", "09:30:02\t192.0.2.6\t/docs | help\t500",
    "09:30:03\t192.0.2.7\t/docs | help\t404",
  ]
  @sh.script(sh => {
    let reordered = [rows[1], rows[2], rows[0]]
    assert_eq(incident_report(sh, rows), incident_report(sh, reordered))
    assert_eq(
      incident_report(sh, rows),
      (
        #|HTTP 5xx responses    2 of 3
        #|Affected clients      1
        #|Check first           /docs | help
        #|Failures on route     1
        #|Clients on route      1
      ),
    )
  })
}
