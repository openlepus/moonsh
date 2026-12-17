///|
using @sh {type Plan, type Text, type Line}

///|
priv struct Stages {
  format : Plan
  compile : Plan
  guide : Plan
  tests : Plan
  archive : Plan
}

///|
const JOBS = 2

///|
async fn check_guide(project : String) -> Unit {
  let readme = @fs.read_text(project + "/README.md")
  guard readme.contains("](docs/usage.md)") else { fail("Missing guide link") }
  guard !@fs.read_text(project + "/docs/usage.md").trim().is_empty() else {
    fail("Empty guide")
  }
}

///|
fn stages(project : String, demo~ : Bool = false) -> Stages raise {
  let sh = @sh.context().at(project)
  // Keep real command output visible briefly before successful tasks fold.
  // A failed command still stops the sequence immediately.
  fn command(
    label : String,
    cmd : @process.Cmd,
    seconds : String,
  ) -> Plan raise {
    let task = if demo {
      @process.Cmd::sequence([cmd, sh.command("sleep", [seconds])])
    } else {
      cmd
    }
    @sh.step(label, task)
  }
  let format = command("Formatting", sh <+ "moon fmt --check", "2.8")
  let compile = command("Build library", sh <+ "moon build --deny-warn", "2.6")
  let tests = command("Unit tests", sh <+ "moon test --deny-warn", "1.8")
  let guide = @sh.action(
    "Check guide link",
    path => {
      if demo {
        @async.sleep(1400)
      }
      check_guide(path)
    },
    project,
  )
  // One command sequence keeps packaging and ZIP validation in the same
  // observable step. A parent .moonignore can leave a successful ZIP empty.
  let zip = "_build/publish/demo-release_name-0.1.0.zip"
  let archive_checks : Array[@process.Cmd] = [
    sh <+ "echo Creating source archive",
    sh <+ "moon package --list",
    sh <+ "unzip -tq \{zip}",
  ]
  if demo {
    // Check the sample's required entries one by one so the live tail
    // advances while the archive task is running.
    for
      file in [
        "moon.mod", "moon.pkg", "lib.mbt", "lib_test.mbt", "README.md", "docs/usage.md",
      ] {
      archive_checks.push(sh <+ "unzip -tqq \{zip} \{file}")
      archive_checks.push(sh <+ "echo Verified \{file}")
      archive_checks.push(sh <+ "sleep 0.55")
    }
  }
  let archive = @sh.step(
    "Source archive",
    @process.Cmd::sequence(archive_checks),
  )
  { format, compile, guide, tests, archive, }
}

///|
fn select_plan(
  steps : Stages,
  mode : String,
  paths : Array[String],
) -> Plan raise {
  let quick = steps.format & steps.compile
  let ci = (quick & steps.guide) + steps.tests
  match mode {
    "quick" => quick
    "ci" => ci
    "package" => ci + steps.archive
    "changed" => {
      let docs_only = !paths.is_empty() &&
        paths.iter().all(path => path == "README.md" || path == "docs/usage.md")
      if docs_only {
        steps.guide
      } else {
        ci
      }
    }
    _ => fail("Choose quick, ci, changed or package")
  }
}

///|
/// Preserve both sides of renames and consider every parent of a merge.
/// A shallow boundary or a change outside this module requires full CI.
async fn changed_paths(sh : @sh.Shell) -> Array[String] {
  let Line(shallow) = sh <+ "git rev-parse --is-shallow-repository"
  guard shallow == "false" else { return [] }
  let Line(prefix) = sh <+ "git rev-parse --show-prefix"
  let Text(names) = sh <+
    "git diff-tree --root -m -r -z --no-renames --no-relative --no-commit-id --name-only HEAD --"
  guard names.strip_suffix("\u0000") is Some(records) else { return [] }
  let paths = []
  for name in records.split("\u0000") {
    guard name.strip_prefix(prefix) is Some(path) else { return [] }
    paths.push(path.to_owned())
  }
  paths
}

///|
priv enum Execution {
  Preview
  Dot
  Execute(Display)
}

///|
priv enum Display {
  Auto
  Demo
  Plain
  Tree
  Off
}

///|
fn parse_args(args : Array[String]) -> (String, String, Execution) raise {
  match args {
    [_, project, mode] | [_, project, mode, "--no-progress"] =>
      (project, mode, Preview)
    [_, project, mode, "--dot"] => (project, mode, Dot)
    [_, project, mode, "--run"] => (project, mode, Execute(Auto))
    [_, project, mode, "--run", "--demo"]
    | [_, project, mode, "--demo", "--run"] => (project, mode, Execute(Demo))
    [_, project, mode, "--run", "--progress=plain"]
    | [_, project, mode, "--progress=plain", "--run"] =>
      (project, mode, Execute(Plain))
    [_, project, mode, "--run", "--progress=tree"]
    | [_, project, mode, "--progress=tree", "--run"] =>
      (project, mode, Execute(Tree))
    [_, project, mode, "--run", "--no-progress"]
    | [_, project, mode, "--no-progress", "--run"] =>
      (project, mode, Execute(Off))
    _ =>
      fail(
        "Usage: moon run examples/build_workflow -- PROJECT MODE [--dot | --run [--progress=plain | --progress=tree | --no-progress | --demo]]",
      )
  }
}

///|
/// This project's rule applies to every distinct output, even when two
/// archive steps have the same public label.
async fn check_package(view : @sh.PlanView, tests : Plan) -> Unit {
  let archives = view.find("Source archive")
  guard !archives.is_empty() else { fail("Missing source archive") }
  let required = view.node(tests)
  for archive in archives {
    guard archive.requires(required) else {
      fail("Every source archive must depend on unit tests")
    }
  }
}

///|
async fn build(sh : @sh.Shell) -> Unit {
  let (project, mode, execution) = parse_args(@env.args())
  workflow(sh, project, mode, execution)
}

///|
async fn workflow(
  sh : @sh.Shell,
  project : String,
  mode : String,
  execution : Execution,
) -> Unit {
  let paths = if mode == "changed" { changed_paths(sh.at(project)) } else { [] }
  let steps = stages(project, demo=execution is Execute(Demo))
  let plan = select_plan(steps, mode, paths).within(60000)
  let view = plan.inspect()
  if mode == "package" {
    check_package(view, steps.tests)
  }
  match execution {
    Dot => @stdio.stdout.text.write(view.to_dot() + "\n")
    Preview => println(@console.preview(view))
    Execute(Off) =>
      plan.run(jobs=JOBS, on_report=report => {
        println(@console.report_text(report))
      })
    Execute(Plain) => plan.run(jobs=JOBS, reporter=@console.plain)
    Execute(Auto | Demo | Tree) => plan.run(jobs=JOBS, reporter=@console.tree)
  }
}

///|
async fn main {
  @sh.script(build, jobs=JOBS)
}
