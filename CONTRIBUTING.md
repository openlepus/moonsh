# Contributing to Moonsh

Use stable MoonBit on Linux. The default target is Wasm through `moonrun`. Native requires a C compiler. Nightly is used only by the LLVM compatibility job.

## Development branches

1. Record each outcome, its acceptance criteria and dependencies in a Moonsh issue. Use a short-lived branch named `<type>/<short-description>`, for example `feat/3-compose-tasks`, `fix/task-cleanup` or `ci/5-batch-releases`. Use lowercase letters and digits with single hyphens between words. An issue number can start the description.
2. Fetch `origin/main` before branching. Check the working tree and the author email with `git status -sb` and `git config --get user.email`. Use `git config --local user.email` with your own verified address for a project-specific identity.
3. Open a pull request into `main` and link the issues it addresses. Use [Conventional Commits](https://www.conventionalcommits.org/) for commits and the PR title. Include `!` in the subject of each breaking change and in the PR title if it contains one.
4. Keep the branch up to date, resolve review conversations and wait for **Required checks** on the latest revision. Merge through the PR. Changes accumulate on `main` and run CI without publishing.

Use a Conventional Commits type as the branch prefix. The accepted types are `feat`, `fix`, `perf`, `docs`, `test`, `refactor`, `build`, `chore`, `ci`, `style` and `revert`.

## Choose a merge method

| PR scope | Method | What reaches the release analyzer |
| --- | --- | --- |
| One outcome, including its tests and follow-up fixes | **Squash and merge** by default | One commit using the PR title. Include any breaking marker in that title. |
| Several independent outcomes that deserve separate release notes | **Rebase and merge** | The individual commit messages. Give each outcome a clear subject and mark breaking changes on the affected commits. |

Review the commit list before rebasing. Fold fixups and intermediate attempts into the change they belong to. Keep independently useful features and fixes separate. For example, a new inspection API and a graph exporter can each have their own entry. If the branch changes, wait for CI on the new revision. Both methods preserve a linear history on `main`.

## Project layout

Moonsh follows the [MoonBit module layout](https://docs.moonbitlang.com/en/stable/toolchain/moon/tutorial.html). Each package owns a `moon.pkg`, its sources, tests and generated interface.

| Path | Purpose |
| --- | --- |
| `.` | Composable shell API, command templates, labelled stages and plan scheduler |
| `console/` | Optional console reporters, task tree previews and timed run summaries |
| `jsonl/` | Versioned lifecycle events and opt-in command output for automation |
| `examples/agent_events/` | Correlate a failed task with its diagnostics in a JSON Lines stream |
| `examples/composition/` | Pass reusable plans to a function that forks and joins branches |
| `examples/sharing/` | Compare execution counts for shared steps and independent copies |
| `examples/inspection/` | Inspect a plan and export its graph as Mermaid or Graphviz DOT |
| `examples/selection/` | Compare plan membership with completed, omitted and skipped tasks |
| `examples/build_workflow/` | Select checks from a Git commit and package a tested sample module |
| `docs/` | [DSL design, terminology and references](docs/design.md) in English only |
| `.github/scripts/` | Standalone MoonBit scripts for CI and release automation |

Keep the [English](README.mbt.md) and [Simplified Chinese](README.zh-CN.md) quick starts in sync. Link both guides to the same English walkthrough in each example directory. Document the purpose, prerequisites, run command, steps and expected output in `README.md` alongside `main.mbt`.

Use `*_test.mbt` for public behavior and `*_wbtest.mbt` for package-private code.

## Local checks

```sh
moon version --all
moon info
moon fmt . .github/scripts/*.mbtx examples/composition/*.mbtx examples/build_workflow/sample/tools/*.mbtx
moon check --deny-warn
moon test --deny-warn
moon test --target native --deny-warn
moon testcli test --target wasm examples/cli.md
moon testcli test --target native examples/cli.md
moon run --deny-warn .github/scripts/examples.mbtx
moon run --deny-warn .github/scripts/build_workflow.mbtx
moon run --deny-warn .github/scripts/build_workflow.mbtx -- --published
moon package --list
```

Use [Mooncram cases](examples/cli.md) for deterministic CLI output and exit codes. Run `moon testcli update --dry-run examples/cli.md` to preview changes. Review each diff against the intended behavior, edit the affected expectations and rerun both targets. Match variable durations with numeric patterns. Keep checks for concurrent ordering, correlated events and terminal redraws in the standalone scripts.

Review the generated `.mbti` diff for public API changes. CI tests debug and release builds, runs the examples and checks the package. The examples script checks links from both root guides, compares their code blocks and verifies each walkthrough against its source. The build workflow script runs the README code in a temporary Git project and checks the diagram and the source ZIP. The examples and design notes stay out of the published package.

The [build workflow](examples/build_workflow/README.md) checks need Git, `cp` and `unzip`. They use a temporary project and the checkout's Moonsh code. The separate `--published` check runs the [introductory script](examples/composition/checks.mbtx), checks its manifest and runs the [ZIP verifier](examples/build_workflow/sample/tools/verify_archive.mbtx). Both scripts pin the same published Moonsh dependency. The first run may require network access to Mooncakes.

## Coverage

Use stable Wasm to reproduce the line coverage shown in the CI summary. The [Coveralls badge](https://coveralls.io/github/openlepus/moonsh?branch=main) tracks the latest uploaded report from `main`. Pull requests and local runs keep their reports local.

```sh
moon coverage clean
moon test --target wasm --deny-warn --enable-coverage
moon run --deny-warn .github/scripts/examples.mbtx -- --coverage
moon run --deny-warn .github/scripts/build_workflow.mbtx -- --coverage
moon coverage report -f coveralls -o _build/coveralls.json
moon run --deny-warn .github/scripts/summary.mbtx
```

## Build a release archive locally

The Check workflow and the semantic-release preparation hook use the same [Moonsh plan](.github/scripts/package.mbtx). Its standalone imports pin a published version of Moonsh and its console reporter. The library itself has no dependency on an earlier release. Update the two script imports together only after the new version resolves on Mooncakes.

Run this in a disposable checkout on Linux with stable MoonBit and `unzip`. The script writes the fixture version into `moon.mod`. It builds the Wasm target, packages the sources and checks ZIP integrity and the embedded manifest in parallel. A second Moonsh ZIP in the output directory fails verification because the release uploader would match both files.

```sh
moon update
moon run --deny-warn .github/scripts/package.mbtx -- 0.2.3
```

To reproduce the underlying build without downloading the orchestration dependency, use a fresh disposable checkout. The [version helper](.github/scripts/prepare.mbtx) uses only MoonBit Core.

```sh
moon run --deny-warn .github/scripts/prepare.mbtx -- 0.2.3
moon build --target wasm --deny-warn
moon package
unzip -tq _build/publish/openlepus-moonsh-0.2.3.zip
unzip -p _build/publish/openlepus-moonsh-0.2.3.zip moon.mod | cmp - moon.mod
```

Both paths create local artifacts. If the published dependency cannot be resolved, the workflow stops. Restore registry access or fix the pin through a PR before retrying the release. Previews use the Core helper in check-only mode for version validation. The Mooncakes job verifies the tag separately and keeps the publication credentials in its own step.

## Publish a batch

Maintainers choose when to ship a coherent set of changes. Review pending changes about every two weeks, or sooner for an urgent fix. There is no automatic schedule or minimum commit count. The [Check workflow](.github/workflows/check.yml) runs verification only, including when started manually.

1. Open **Actions → Release → Run workflow** on `main`. Leave **Preview the version and release notes without publishing** checked (`dry_run=true`, the default). Review the selected SHA, the proposed version and the notes in the **Preview the batch** step. Previews skip tagging, GitHub publication and the Mooncakes environment.
2. Once a maintainer decides to publish, confirm the same SHA is still at the tip of `main`. If it changed, preview again. Run **Release** on `main` with the preview checkbox cleared (`dry_run=false`). Each dispatch repeats the CI suite for its commit. The workflow stops if the branch has advanced before version calculation.
3. Verify the GitHub release, tag, attached source archive and Mooncakes version. The [Release workflow](.github/workflows/release.yml) serializes runs. There is no release branch, release PR or manual version bump.

[semantic-release](https://semantic-release.org/intro/) analyzes the commits on `main` since the previous release tag and selects the highest applicable version change for the batch. The [release configuration](.releaserc.json) uses Conventional Commits to generate GitHub release notes. Routine documentation and test commits can remain in history without appearing as separate release entries.

GitHub and Mooncakes use the same version. While [Mooncakes accepts only 0.x releases](https://www.moonbitlang.cn/updates/2026/11/05/index/), both features and breaking changes increment the minor version. Keep marking breaking changes with `!` or a `BREAKING CHANGE` footer so readers can identify them in the release notes. Preview and publication reject an unsupported version before creating a tag.

| Example title | Release |
| --- | --- |
| `fix(plan): cancel queued commands after failure` | Patch |
| `feat(script): support additional result types` | Minor |
| `feat(script)!: change the default result type` | Minor, listed as breaking |
| `docs: clarify argument boundaries` | None |

If the batch has no release-worthy commits, the workflow creates no version. Otherwise it stamps `moon.mod` in the runner checkout, builds a source archive and publishes the GitHub release. The version in a development checkout is a placeholder. Use the attached package or Mooncakes to obtain the versioned manifest.

Only `main` can use the `mooncakes` environment. For a transient registry failure, rerun the failed Mooncakes job from the original Release run. It checks the tag against the original SHA, verifies the public GitHub release and skips an already published version. Never move an existing tag.
