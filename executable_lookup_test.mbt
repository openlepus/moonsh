///|
async test "concurrent commands select explicit programs and receive separate child PATHs" {
  let parent = @env.get_env_var("PATH")
  let dir = @fs.tmpdir(prefix="moonsh-lookup")
  defer @fs.remove(dir, recursive=true)
  let pinned = dir + "/private bin"
  @fs.mkdir(pinned)
  let probe = pinned + "/moonsh-local-probe"
  @fs.symlink(target="/usr/bin/true", probe)
  assert_true(@sh.ok(@sh.context().command(probe, [])))
  // Give the private executable the same name but a different exit status.
  @fs.symlink(target="/usr/bin/false", pinned + "/true")
  @async.with_task_group(group => {
    for (bin, expected) in [(pinned, false), ("/usr/bin", true)] {
      group.spawn_bg(() => {
        let ctx = @sh.context().env({ "PATH": bin })
        let path = ctx.command("/usr/bin/printenv", ["PATH"])
        assert_eq(@sh.capture(path), bin + "\n")
        assert_eq(@sh.ok(ctx.command(bin + "/true", [])), expected)
      })
    }
  })
  assert_eq(@env.get_env_var("PATH"), parent)
}

///|
async test "a preceding step can provision an executable after preview" {
  let dir = @fs.tmpdir(prefix="moonsh-provision")
  defer @fs.remove(dir, recursive=true)
  let bin = dir + "/tool chain"
  let tool = bin + "/touch"
  let ctx = @sh.context().at(dir).env({ "PATH": bin })
  let install = @sh.action(
    "Install",
    path => {
      @fs.mkdir(bin)
      @fs.symlink(target="/usr/bin/touch", path)
    },
    tool,
  )
  let command = ctx.command(tool, ["file with spaces", "literal|pipe"])
  let plan = install + @sh.step("Stamp", command)
  assert_false(plan.preview().contains(dir))
  assert_false(plan.inspect().to_dot().contains(dir))
  assert_false(@fs.exists(bin))
  plan.run()
  assert_true(@fs.exists(dir + "/file with spaces"))
  assert_true(@fs.exists(dir + "/literal|pipe"))
}
