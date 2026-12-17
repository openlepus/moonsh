# Which checks should run before packaging?

[Moonsh guide](../../README.mbt.md)

A [sample module](sample/) generates versioned archive names. A developer can check it quickly, let CI select work from the latest commit or create a local source ZIP after tests pass. All three use [one entry point](main.mbt) linked to the checkout's Moonsh package.

## Preview and run

Use stable MoonBit on Linux with Git, `mktemp`, `cp` and `unzip`. Start at the repository root and keep these commands in the same terminal. Copy the module outside this checkout so it has its own Git history and packaging rules. Moonsh's [.moonignore](../../.moonignore) excludes the entire `examples/` tree.

```sh
project=$(mktemp -d)
cp -R examples/build_workflow/sample/. "$project"
moon run --deny-warn examples/build_workflow -- "$project" package
```

The preview starts with `within 60000 ms`. The nested `parallel` groups contain formatting, compilation and a guide check. The `sequence` groups put tests after all three checks and the archive after tests. No planned step starts until you pass `--run`. The whole plan shares two job slots and a 60-second deadline.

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
| `package` | A successful CI plan reaches `Creating source archive`, then `moon package --list` writes a local ZIP and `unzip -tq` checks it. The sample has no publishing metadata, so warnings about the repository and license are expected. |
| `changed` | Check only the guide for a verified documentation-only commit. Otherwise run full CI or stop on a Git error. |

The final command is a separate [smoke check](sample/tools/verify_archive.mbtx) using Moonsh 0.2.0 from Mooncakes. Its first run may need network access. It checks ZIP integrity and the six expected files, including sources, tests and documentation. The [sample's packaging rules](sample/.moonignore) exclude `tools/`. Generated build directories also stay out of the ZIP. Nothing is published.

## Compose the plan

`let Step(compile)` describes a labelled command. `@sh.action` wraps the guide check and the archive function. The selector below accepts steps and a list of paths so you can test project policy independently of Git. `let @sh.Run = sh[plan]` submits the chosen plan.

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

## Verify failure handling

Run the same checks as [GitHub Actions](../../.github/workflows/check.yml) from the Moonsh repository root.

```sh
moon run --deny-warn .github/scripts/build_workflow.mbtx
moon run --deny-warn .github/scripts/build_workflow.mbtx -- --published
```

The [fixture](../../.github/scripts/build_workflow.mbtx) exercises commit selection, creates an archive, then introduces two failures separately. A wrong return type yields `Build library exited`. An incorrect test expectation yields `Unit tests exited`. Both produce a nonzero exit code without printing `Creating source archive`, the first action before the packaging command. The old ZIP remains byte-for-byte unchanged. Its presence alone cannot prove a successful build.

The [inspection tests](inspection_wbtest.mbt) supply paths directly to `select_plan` and check that every `Source archive` node requires the selected test step. A second reference to the same archive retains that dependency. Adding `archive.refresh()` in parallel creates an independent, unguarded copy. The tests run both variants with counters to confirm one or two calls per submission without writing a ZIP.
