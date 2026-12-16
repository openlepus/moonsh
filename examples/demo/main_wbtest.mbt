///|
/// The example also works with a single slot. The named action must
/// be able to run its own command without waiting for a second slot.
async test "quick start with a single plan slot" {
  @sh.script(demo, jobs=1)
}
