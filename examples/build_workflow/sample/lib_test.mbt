///|
test "versioned source archive name" {
  assert_eq(@release_name.archive_name("widget", "0.1.0"), "widget-0.1.0.zip")
}
