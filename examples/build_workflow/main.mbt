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
/// Keep concurrent child output off the progress stream. With progress
/// disabled the commands inherit their usual stdout and stderr.
fn output(cmd : @process.Cmd, log : String?) -> @process.Cmd {
  match log {
    None => cmd
    Some(path) =>
      cmd.with_context(stdout=AppendFile(path[:]), stderr=DuplicateStdout)
  }
}

///|
async fn archive_source(input : (@sh.Context, String?)) -> Unit {
  let (sh, log) = input
  if log is None {
    @stdio.stdout.text.write("Creating source archive\n")
  }
  output(sh <+ "moon package --list", log).run() |> ignore
  // Packaging can succeed with an empty ZIP under a parent .moonignore.
  output(sh <+ "unzip -tq _build/publish/demo-release_name-0.1.0.zip", log).run()
  |> ignore
}

///|
fn stages(
  project : String,
  log? : String,
  demo~ : Bool = false,
) -> Stages raise {
  let sh = @sh.context().at(project)
  // Delays belong to the example tasks, never to the scheduler or clock.
  fn command(
    label : String,
    cmd : @process.Cmd,
    seconds : String,
  ) -> Plan raise {
    let task = if demo {
      @process.Cmd::sequence([sh.command("sleep", [seconds]), cmd])
    } else {
      cmd
    }
    @sh.step(label, output(task, log))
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
  let archive = @sh.action(
    "Source archive",
    input => {
      if demo {
        @async.sleep(1400)
      }
      archive_source(input)
    },
    (sh, log),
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
/// Count completed invocations, including failures. A skipped step never
/// starts, so only the final report accounts for it.
fn show_progress(total : Int32) -> (@sh.NodeRef, @sh.Progress) -> Unit {
  let mut finished = 0
  (node, event) => {
    let status = match event {
      Started => "running"
      Finished(outcome) => {
        finished += 1
        Show::to_string(outcome)
      }
    }
    println("[\{finished}/\{total}] \{node.label()} · \{status}")
  }
}

///|
fn report_text(report : @sh.RunReport) -> String {
  let lines = ["Run report"]
  for (node, outcome) in report.entries() {
    lines.push("  \{node.label()}: \{outcome}")
  }
  if stop_reason(report) is Some(reason) {
    lines.push(reason)
  }
  lines.join("\n")
}

///|
fn render_report(report : @sh.RunReport) -> Unit {
  println(report_text(report))
}

///|
fn stop_reason(report : @sh.RunReport) -> String? {
  match report.cause() {
    None => None
    Some(StepFailed(step)) => Some("Stopped by \{step.label()}")
    Some(DeadlineExceeded(_)) => Some("Deadline exceeded")
    Some(Interrupted) => Some("Interrupted")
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
  let dir = match execution {
    Execute(Auto | Demo | Tree | Plain) =>
      Some(@fs.tmpdir(prefix="moonsh-progress"))
    _ => None
  }
  defer (if dir is Some(path) { @fs.remove(path, recursive=true) })
  let log = dir.map(path => path + "/commands.log")
  let steps = stages(project, log?, demo=execution is Execute(Demo))
  let plan = select_plan(steps, mode, paths).within(60000)
  let view = plan.inspect()
  if mode == "package" {
    check_package(view, steps.tests)
  }
  match execution {
    Dot => @stdio.stdout.text.write(view.to_dot() + "\n")
    Preview => println(tree(view.root(), mode, Preview).join("\n"))
    Execute(Off) => plan.run(jobs=JOBS, on_report=render_report)
    Execute(display) => {
      errdefer @async.protect_from_cancel(() => replay_log(log))
      let prefer_tree = display is Tree ||
        (display is (Auto | Demo) && @env.get_env_var("CI") != Some("true"))
      if prefer_tree && interactive(sh) {
        run_live(plan, view, mode)
      } else {
        plan.run(
          jobs=JOBS,
          on_progress=show_progress(view.nodes().length()),
          on_report=render_report,
        )
      }
    }
  }
}

///|
/// Stream the log without loading it into memory. A missing log (for
/// example, a failed guide check) must never replace the original error.
async fn replay_log(log : String?) -> Unit {
  if log is Some(path) {
    try {
      let file = @fs.open(path, mode=ReadOnly)
      defer file.close()
      @stdio.stderr.write_reader(file)
    } catch {
      _ => ()
    }
  }
}

///|
async fn main {
  @sh.script(build, jobs=JOBS)
}
