# Which checks should run before packaging?

[Moonsh guide](../../README.mbt.md)

The [example script](main.mbt) decides which tasks a [sample module](sample/) needs for a quick check, CI or local packaging. Moonsh schedules the selected tasks and reports their outcomes. The Git rules and the requirement to test before packaging belong to this example.

## Preview and run

Use stable MoonBit on Linux with Git, `mktemp`, `cp`, `unzip`, `sed` and `sha256sum`. Start at the repository root and keep these commands in the same terminal. Copy the module outside this checkout so it has its own Git history and packaging rules. Moonsh's [.moonignore](../../.moonignore) excludes the entire `examples/` tree.

```sh
project=$(mktemp -d)
cp -R examples/build_workflow/sample/. "$project"
moon run --deny-warn examples/build_workflow -- "$project" package
```

The preview shows a tree. The three children of `Parallel` can run independently. The enclosing `Sequence` waits for all three checks before testing, then waits for tests before packaging. The whole plan shares two job slots and a 60-second deadline. No planned step starts until you pass `--run`.

The [live tree recording](../../assets/workflow.gif) uses a temporary Bash alias. After creating the sample copy above, run these lines from the repository root. In demo mode, `Source archive` checks six ZIP entries one at a time. Brief pauses let you see the latest three lines scroll under the task. On success, the logs fold into a single line count. Omit `--demo` to skip the pauses and the per-entry checks.

```sh
alias workflow='moon run examples/build_workflow -- "$project"'
workflow package --run --demo
```

The second scene uses `workflow package --run` after [changing the expected filename](#did-this-run-produce-the-archive) in the sample test. The failed task keeps the diff visible, and the archive step is skipped.

```sh
moon run --deny-warn examples/build_workflow -- "$project" quick --run
moon run --deny-warn examples/build_workflow -- "$project" ci --run
moon run --deny-warn examples/build_workflow -- "$project" package --run
archive="$project/_build/publish/demo-release_name-0.1.0.zip"
moon run --deny-warn "$project/tools/verify_archive.mbtx" -- "$archive"
```

| Mode | What to expect |
| --- | --- |
| `quick` | `moon fmt --check` and `moon build --deny-warn` can run together. |
| `ci` | A MoonBit function also checks that the README links to a nonempty usage guide. Then the sample's one test passes. |
| `package` | After tests pass, `moon package --list` writes a local ZIP and `unzip -tq` checks it. The sample omits publishing metadata, so the raw log can include repository and license warnings. |
| `changed` | Check only the guide for a verified documentation-only commit. Otherwise run full CI or stop on a Git error. |

The final command runs a [standalone verifier](sample/tools/verify_archive.mbtx) using the same published Moonsh dependency as the [introductory script](../composition/checks.mbtx). Its first run may need network access to Mooncakes. It checks ZIP integrity and the six expected files, including sources, tests and documentation. The [sample's packaging rules](sample/.moonignore) exclude `tools/`. Generated build directories also stay out of the ZIP. Nothing is published.

## Select output for a terminal or a script

The example selects a [console reporter](../../console/README.md) at submission time. The same plan supports a static preview, a live tree, an append-only log or a final report alone.

| Arguments after the mode | Output |
| --- | --- |
| None | A static tree with the deadline, sequential groups and parallel groups. |
| `--run` | In an interactive terminal, recent output appears beneath each task. The final tree is the report. In CI and redirected output, each event gets a separate line. |
| `--run --progress=plain` | Task-labelled output, `[finished/selected] task · status` events and the report, even when an agent allocates a terminal. |
| `--run --progress=tree` | Request the live tree. CI, redirection and unsupported terminals always use plain lines. |
| `--run --no-progress` | Child process output and the report, with progress disabled. |
| `--run --demo` | Pauses between tasks and ZIP entry checks to show scheduling and scrolling logs. |
| `--dot` | DOT source on stdout, without starting the selected tasks. |

The live tree needs stdout and stderr on the same terminal, enough room for the selected plan, a usable `TERM`, and the Linux `test` and `stty` utilities. Try a 90-column, 24-row terminal for this example. Each timer starts when a task acquires a slot and freezes after cleanup. Elapsed time uses `MM:SS.mmm` and excludes queue time. A skipped task has no duration. All modes preserve a nonzero exit on failure.

```sh
workflow package
workflow ci --run --progress=plain
workflow ci --run --no-progress
```

Tree shows up to three recent lines under each running task, folds successful output into a line count and keeps up to ten lines on failure. To preserve a full transcript, choose Plain from the start. Plain prints `[Unit tests] Total tests: 1, passed: 1, failed: 0.` on stdout and prefixes build diagnostics with `[Build library stderr]` on stderr. Redirect any sensitive output before sharing a transcript.

Use `--dot` to write only the selected plan's DOT source to standard output. It is a preview option and cannot be combined with `--run`. [Graphviz](https://graphviz.org/doc/info/command.html) is optional. To render the package graph as a file, run the following in the same terminal.

```sh
moon run --deny-warn examples/build_workflow -- "$project" package --dot > plan.dot
dot -Tsvg plan.dot -o plan.svg
dot -Tpng plan.dot -o plan.png
```

For inline display in [Kitty](https://sw.kovidgoyal.net/kitty/kittens/icat/), pipe the PNG to `kitten icat`. [WezTerm](https://wezterm.org/cli/imgcat.html) and [iTerm2](https://iterm2.com/documentation-images.html) provide their own image viewers.

```sh
moon run --deny-warn examples/build_workflow -- "$project" package --dot \
  | dot -Tpng | kitten icat
```

![Graphviz rendering of the selected package plan](../../assets/workflow-plan.png)

The image uses custom Graphviz colors. Compare `package --dot` with `changed --dot` after the guide-only commit below. The latter selects just one node.

## Compose the plan

`@sh.step` names each command. Packaging and ZIP validation share a single `Source archive` step through `@process.Cmd::sequence`, so all commands in the sequence stream output under that label. `@sh.action` wraps the guide check, a MoonBit function that reads files directly. Commands started inside a function would bypass the console reporter. Both kinds of step produce a `Plan`. The selector below accepts steps and a list of paths so you can test project policy independently of Git.

```moonbit nocheck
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
```

## Select work at HEAD

Make two local commits in the temporary copy. The initial commit includes code and runs full CI. The second changes only `docs/usage.md`, so its preview contains just `Check guide link` under the deadline.

```sh
git -C "$project" init -q -b example
git -C "$project" add .
git -C "$project" -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit -qm "test: add the module"
moon run --deny-warn examples/build_workflow -- "$project" changed --run

printf '\nKeep the exact version.\n' >> "$project/docs/usage.md"
git -C "$project" add docs/usage.md
git -C "$project" -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false commit -qm "docs: clarify usage"
moon run --deny-warn examples/build_workflow -- "$project" changed --run
```

Even a `changed` **preview** reads Git before building the plan. These queries run in the sample directory, outside the plan deadline.

```sh
git rev-parse --is-shallow-repository
git rev-parse --show-prefix
git diff-tree --root -m -r -z --no-renames --no-relative --no-commit-id --name-only HEAD --
```

`Line` captures the shallow flag and directory prefix. `Text` preserves NUL-separated paths, including spaces and newlines. Rename detection is disabled so moving a file into the allowlist still exposes its original name. A root commit is compared with an empty tree and a merge with each parent. An empty diff, a shallow clone or a change outside this module selects full CI. Git errors, invalid UTF-8 and output above the 65,536-byte capture limit stop the command.

This compares **one commit**. A pull request can include earlier source changes, so use a merge base and fetch the required history for a full PR comparison. Selection ignores uncommitted changes. Checks read the working tree, so use a clean checkout in CI.

## Did this run produce the archive?

In `package` mode the script verifies that every `Source archive` node depends on the selected `Unit tests` step. It then submits the same plan with the requested reporter. In plain mode the call is equivalent to the following.

```moonbit nocheck
plan.run(jobs=JOBS, reporter=@console.plain)
```

The progress counter shows finished invocations over selected nodes. With two slots, two steps can show `[0/5]` while both are running. After cleanup the report lists one outcome per distinct node in plan order. If a failure stops work at `[4/5]`, the report accounts for the fifth step as `skipped`.

Keep the ZIP from a successful run. In the temporary project, change one test expectation and repeat the same command.

```sh
sha256sum "$archive"
sed -i 's/widget-0\.1\.0\.zip/widget-0.2.0.zip/' "$project/lib_test.mbt"
moon run --deny-warn examples/build_workflow -- "$project" package --run --progress=plain
```

The script exits unsuccessfully. The report includes the test process's exit code and identifies the step that stopped the run. Timings vary.

```text
Run report
  Formatting: succeeded  00:00.045
  Build library: succeeded  00:00.112
  Check guide link: succeeded  00:00.001
  Unit tests: failed (exit 2)  00:00.063
  Source archive: skipped
Stopped by Unit tests
```

Compare the checksum with the previous result and restore the test.

```sh
sha256sum "$archive"
git -C "$project" restore lib_test.mbt
```

`skipped` means the scheduler never started the archive step. The existing ZIP belongs to a previous run. A `cancelled` step had already started when it was interrupted. In the documentation-only `changed` plan, the report contains only `Check guide link`. Unselected tasks have no entry.

## Generate an artifact manifest

Tests and API documentation share one build step. Tests also require a successful formatting check. Once both branches succeed, `moon package` creates the source ZIP. A MoonBit closure then records the Git commit hash and artifact filenames in `manifest.json`.

```mermaid
flowchart LR
  n0["Check formatting"]
  n1["Build"]
  n2["Tests"]
  n3["API docs"]
  n4["ZIP"]
  n5["Artifact manifest"]
  n0 --> n2
  n1 --> n2
  n1 --> n3
  n2 --> n4
  n3 --> n4
  n4 --> n5
```

`a + b` starts `b` only after `a` succeeds. `a & b` allows concurrent execution. Both branches reference `compile`, so the plan invokes `moon build` once per run.

```moonbit nocheck
///|
using @sh {type Step, type Line}

///|
fn write_manifest(rev : String) -> (async () -> Unit) raise {
  guard !rev.is_empty() else { fail("Missing revision") }
  let out = "_build/\{rev}"
  () => {
    let files = @fs.readdir("\{out}/publish", sort=true)
    let info : Json = { "commit": Json(rev), "files": Json(files) }
    @fs.write_text("\{out}/manifest.json", info.stringify())
  }
}

///|
fn pipeline(sh : @sh.Shell, rev : String) -> @sh.Plan raise {
  let Step(format) = sh.stage("Check formatting") <+ "moon fmt --check"
  let Step(compile) = sh.stage("Build") <+ "moon build --deny-warn"
  let Step(tests) = sh.stage("Tests") <+ "moon test --deny-warn"
  let Step(docs) = sh.stage("API docs") <+ "moon doc --target-dir _build/api"
  let Step(zip) = sh.stage("ZIP") <+ "moon package --target-dir _build/\{rev}"
  let Step(manifest) = sh.stage("Artifact manifest")[write_manifest(rev)]

  let verify = (format & compile) + tests
  let document = compile + docs
  (verify & document) + zip + manifest
}

///|
async fn build(sh : @sh.Shell) -> Unit {
  let Line(rev) = sh <+ "git rev-parse --short HEAD"
  let plan = pipeline(sh, rev).within(120_000)
  println(plan.render(Mermaid))
  let @sh.Run = sh[plan]
}

///|
async fn main {
  @sh.script(build, jobs=2)
}
```

`Step` defines a command or function for later execution. `write_manifest(rev)` checks the revision and computes the output path when constructing the plan. Its returned closure reads the directory and writes the manifest only after packaging succeeds.

`Line` runs Git immediately and captures the commit hash. The script exports the graph as Mermaid, then `Run` executes the plan with a limit of two concurrent tasks and a 120-second timeout. If tests fail, the script skips packaging and manifest generation and exits with a nonzero status.

`sh.stage(label)` lets the synchronous `pipeline` function name each step. Labels appear in previews, progress and errors, so keep private data out of them.

For default labels, declare `async fn pipeline(sh : @sh.Shell, rev : String) -> @sh.Plan` and omit `stage`. The direct bindings `let Step(compile) = sh <+ "moon build"` and `let Step(manifest) = sh[write_manifest(rev)]` require an async function and use `Command` and `Function` respectively. Both steps remain deferred.

For a published version, run `moon add openlepus/moonsh` and use the [guide for that version](https://mooncakes.io/docs/openlepus/moonsh). Named function steps require a version with `Stage::task`. To use a local checkout, run `moon work init /path/to/project /path/to/moonsh` in a shared parent directory after adding the dependency.

This standalone variant needs at least one Git commit. Save the example as `tools/ci/main.mbt` and declare the dependencies and package type in `tools/ci/moon.pkg`.

```text
import {
  "moonbitlang/core/async/fs",
  "openlepus/moonsh" @sh,
}

pkgtype(kind: "executable")
```

Run `moon run tools/ci`. The output directory `_build/<commit>/` contains `manifest.json` and the source ZIP under `publish/`. Add `/tools/` to `.moonignore` to exclude build scripts from the archive.

## Verify the example

Run the same checks as [GitHub Actions](../../.github/workflows/check.yml) from the Moonsh repository root.

```sh
moon run --deny-warn .github/scripts/build_workflow.mbtx
moon run --deny-warn .github/scripts/build_workflow.mbtx -- --published
```

The [fixture](../../.github/scripts/build_workflow.mbtx) exercises commit selection, checks a successful ZIP and introduces compilation and test failures separately. It compares the report with the number of times packaging started and the bytes of the previous ZIP.

The separate `--published` check runs the introductory script in a temporary copy of the sample, checks the archive name in `_build/manifest.json` and runs the standalone ZIP verifier. Both scripts resolve Moonsh from Mooncakes.

The [inspection tests](inspection_wbtest.mbt) compare node IDs and occurrence paths across the preview and two runs. Reusing the archive in parallel preserves the dependency and yields one outcome for both references. Adding `archive.refresh()` in parallel creates a valid graph that violates the example's rule. The tests use harmless counters for both variants. Moonsh rejects cycles and conflicting deadlines before it starts a run or produces a report.
