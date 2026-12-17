///|
using @sh {type Plan, type Step, type Text, type Line}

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
async fn archive_source(sh : @sh.Shell) -> Unit {
  @stdio.stdout.text.write("Creating source archive\n")
  let @sh.Run = sh <+ "moon package --list"
  // Packaging can succeed with an empty ZIP under a parent .moonignore.
  let @sh.Run = sh <+ "unzip -tq _build/publish/demo-release_name-0.1.0.zip"
}

///|
fn stages(shell : @sh.Shell, project : String) -> Stages raise {
  let sh = shell.at(project)
  let Step(format) = sh.stage("Formatting") <+ "moon fmt --check"
  let Step(compile) = sh.stage("Build library") <+ "moon build --deny-warn"
  let Step(tests) = sh.stage("Unit tests") <+ "moon test --deny-warn"
  let guide = @sh.action("Check guide link", check_guide, project)
  let archive = @sh.action("Source archive", archive_source, sh)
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
fn parse_args(args : Array[String]) -> (String, String, Bool) raise {
  match args {
    [_, project, mode] => (project, mode, false)
    [_, project, mode, "--run"] => (project, mode, true)
    _ => fail("Usage: moon run examples/build_workflow -- PROJECT MODE [--run]")
  }
}

///|
async fn build(sh : @sh.Shell) -> Unit {
  let (project, mode, run) = parse_args(@env.args())
  let paths = if mode == "changed" { changed_paths(sh.at(project)) } else { [] }
  let plan = select_plan(stages(sh, project), mode, paths).within(60000)
  @stdio.stdout.text.write("Plan\n" + plan.preview() + "\n")
  if run {
    @stdio.stdout.text.write("\nExecuting plan (jobs=\{JOBS})\n")
    let @sh.Run = sh[plan]
  }
}

///|
async fn main {
  @sh.script(build, jobs=JOBS)
}
