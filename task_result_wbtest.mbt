///|
async test "a frozen zero-millisecond timer is distinct from a pending one" {
  let quick = task("Quick", () => ())
  let later = task("Later", () => ())
  let report = RunReport::new((quick + later).inspect())
  // Fix the elapsed time instead of assuming a real task finishes in <1 ms.
  report.timers[0] = Stopped(0L)
  report.results[0] = Succeeded
  guard report.entries() is [(first, done), (second, skipped)] else {
    fail("Expected two entries")
  }
  assert_eq(done.duration_ms, Some(0L))
  assert_eq(skipped.duration_ms, None)
  assert_eq(report.duration_ms(first), done.duration_ms)
  assert_eq(report.duration_ms(second), skipped.duration_ms)
  assert_true(report[quick] == Some(done))
  assert_true(report[later] == Some(skipped))
}
