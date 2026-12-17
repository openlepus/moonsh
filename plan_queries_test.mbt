///|
async test "direct queries reuse the original steps without submitting the plan" {
  let dir = @fs.tmpdir(prefix="moonsh-queries")
  defer @fs.remove(dir, recursive=true)
  let mut calls = 0
  let mut runs = 0
  async fn check() -> Unit {
    calls += 1
    @async.pause()
  }

  @sh.script(
    sh => {
      let Step(fetch) = sh.at(dir) <+ "touch input"
      let Step(load) = sh[check]
      let Step(index) = sh[check]
      let Step(shared) = sh[index]
      let plan = ((fetch + index) & (load + shared)).within(3000)
      plan.validate()
      assert_true(plan.contains(shared))
      assert_true(plan.requires(index, fetch))
      assert_true(plan.requires(index, load))
      assert_false(plan.requires(fetch, load))
      assert_false(plan.requires(fetch, index))
      assert_false(plan.requires(index, shared))
      let view = plan.inspect()
      assert_true(view.contains(shared))
      for leaf in [fetch, load, index] {
        assert_true(view.contains(leaf))
        for target in [fetch, load, index] {
          let expected = view.node(target).requires(view.node(leaf))
          assert_eq(plan.requires(target, leaf), expected)
          assert_eq(view.requires(target, leaf), expected)
        }
      }
      assert_eq(runs, 0)
      assert_eq(calls, 0)
      assert_false(@fs.exists(dir + "/input"))
      let @sh.Report(report) = sh[plan]
      report.check()
      assert_eq(runs, 1)
      assert_eq(calls, 2)
      assert_true(@fs.exists(dir + "/input"))
      assert_true(report[index] == report[shared])
    },
    jobs=1,
    reporter=_ => {
      runs += 1
      @sh.listener()
    },
  )
}

///|
async test "direct queries distinguish copies, omitted leaves and composite arguments" {
  let a = @sh.task("Same", () => ())
  let b = @sh.task("Same", () => ())
  let c = a.refresh()
  let plan = a + b + c
  let view = plan.inspect()
  assert_true(view.contains(c))
  assert_false(view.contains(a.refresh()))
  assert_true(view.requires(c, a))
  assert_false(view.requires(a, c))
  assert_false(a.contains(b))
  assert_false((a & a).contains(c))
  assert_true(plan.contains(c))
  assert_true(plan.requires(c, a))
  assert_false(plan.requires(a, c))
  let missing = @sh.task("Missing", () => ())
  for (target, prerequisite) in [(missing, a), (a, missing)] {
    let err = @test.expect_error_async(() => {
      ignore(plan.requires(target, prerequisite))
    })
    assert_true(err is @sh.MissingNode("Missing"))
    assert_true(
      @test.expect_error_async(() => ignore(view.requires(target, prerequisite)))
      is @sh.MissingNode("Missing"),
    )
  }
  for group in [a + b, a & b, a.within(100)] {
    assert_true(
      @test.expect_error_async(() => ignore(view.contains(group)))
      is @sh.CompositePlan,
    )
    assert_true(
      @test.expect_error_async(() => ignore(view.requires(group, b)))
      is @sh.CompositePlan,
    )
    assert_true(
      @test.expect_error_async(() => ignore(view.requires(b, group)))
      is @sh.CompositePlan,
    )
    assert_true(
      @test.expect_error_async(() => ignore(plan.contains(group)))
      is @sh.CompositePlan,
    )
    assert_true(
      @test.expect_error_async(() => ignore(plan.requires(group, b)))
      is @sh.CompositePlan,
    )
    assert_true(
      @test.expect_error_async(() => ignore(plan.requires(b, group)))
      is @sh.CompositePlan,
    )
  }
}

///|
async test "all direct queries validate unrelated branches before answering" {
  let a = @sh.task("Read", () => ())
  let b = @sh.task("Check", () => ())
  let p = @sh.task("Invalid", () => ())
  for invalid in [p + p, p.within(1000) & p] {
    let plan = (a + b) & invalid
    let expected = invalid_plan_message(() => ignore(plan.inspect()))
    assert_true(expected.contains("Invalid"))
    assert_eq(invalid_plan_message(() => plan.validate()), expected)
    assert_eq(invalid_plan_message(() => ignore(plan.contains(a))), expected)
    assert_eq(invalid_plan_message(() => ignore(plan.requires(b, a))), expected)
  }
}

///|
async test "each query resolves the receiver once and each shared child slot once" {
  let a = @sh.task("Input", () => ())
  let b = @sh.task("Process", () => ())
  let mut slots = 0
  let child : @sh.Plan = @sh.Input(() => {
    slots += 1
    a()
  })
  let shared = child & child
  let mut roots = 0
  let plan : @sh.Plan = @sh.Input(() => {
    roots += 1
    ((shared & shared) + b)()
  })
  plan.validate()
  assert_eq((roots, slots), (1, 2))
  assert_true(plan.contains(a))
  assert_eq((roots, slots), (2, 4))
  assert_true(plan.requires(b, a))
  assert_eq((roots, slots), (3, 6))
  let view = plan.inspect()
  assert_true(view.contains(a))
  assert_true(view.requires(b, a))
  assert_eq((roots, slots), (4, 8))
  assert_true(view.contains(child))
  assert_eq((roots, slots), (4, 9))
  plan.run()
  assert_eq((roots, slots), (5, 11))
}

///|
async test "a newly constructed argument cannot match an earlier snapshot" {
  let fresh : @sh.Plan = @sh.Input(() => @sh.task("A", () => ())())
  let view = fresh.inspect()
  assert_false(view.contains(fresh))
  assert_eq(view.find("A").length(), 1)
}
