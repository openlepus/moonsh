# Contributing to Moonsh

Use stable MoonBit on Linux. The default target is Wasm through `moonrun`. Native requires a C compiler. Nightly is used only by the LLVM compatibility job.

## Development branches

1. Record the outcome, acceptance criteria and dependencies in a Moonsh issue. Keep one change on one short-lived branch, for example `feat/plan-preview` or `fix/task-cleanup`. Reserve `release/*` for publishing.
2. Fetch `origin/main` before branching. Check the working tree and the author email with `git status -sb` and `git config --get user.email`. Use `git config --local user.email` with your own verified address for a project-specific identity.
3. Open a pull request into `main` and link the issue. Use [Conventional Commits](https://www.conventionalcommits.org/) for commits and the PR title. GitHub uses the title for the squash commit, so include `!` in the title for a breaking change.
4. Keep the branch up to date, resolve review conversations and wait for **Required checks** on the latest revision. Squash and merge through the PR. Ordinary merges accumulate on `main` and run CI without publishing.

## Local checks

```sh
moon version --all
moon info
moon fmt . .github/scripts/*.mbtx
moon check --deny-warn
moon test --deny-warn
moon test --target native --deny-warn
moon test --deny-warn .github/scripts/release-pr.mbtx
moon run --deny-warn examples/demo
moon package --list
```

Review the generated `.mbti` diff for public API changes. CI runs tests in debug and release mode, executes the demo and checks the package. The README test blocks run with the library tests.

## Coverage

Use stable Wasm to reproduce the line coverage shown in the CI summary. The [Coveralls badge](https://coveralls.io/github/openlepus/moonsh?branch=main) tracks the latest uploaded report from `main`. Pull requests and local runs keep their reports local.

```sh
moon coverage clean
moon test --target wasm --deny-warn --enable-coverage
moon coverage report -f coveralls -p openlepus/moonsh -o _build/coveralls.json
moon run --deny-warn .github/scripts/summary.mbtx
```

## Publish a batch

1. When ready to ship, review the commits since the latest release tag. Create a short-lived branch such as `release/plan-composition` from the latest `origin/main` in this repository. Keep feature changes on their own PRs.
2. Add the batch's release notes or migration guidance. Open a PR into `main` with a neutral title such as `chore(release): publish the plan composition batch`. Summarize the included issues and any compatibility changes. Leave `moon.mod` and the version tags to CI.
3. Refresh the batch if more changes land. Once reviews and checks pass, squash and merge. Allow publication to finish before merging the next change.
4. Verify the release tag, GitHub source archive and matching Mooncakes version. Delete the short-lived branch if GitHub has not already removed it.

On a push to `main`, the workflow checks the merged PR's source repository, `release/` branch prefix, target branch and exact squash SHA. Only a matching merge that passes the main checks can publish. PR checks and manual workflow dispatches cannot publish. Re-running the original release push retains its eligibility.

[semantic-release](https://github.com/semantic-release/semantic-release) considers every squash commit since the last tag and selects the highest applicable version change. A neutral release PR adds no version bump by itself.

| Example title | Release |
| --- | --- |
| `fix(plan): cancel queued commands after failure` | Patch |
| `feat(script): support additional result types` | Minor |
| `feat(script)!: change the default result type` | Major |
| `docs: clarify argument boundaries` or `chore(release): publish the batch` | None |

If the batch has no release-worthy commits, the workflow creates no version. Otherwise it stamps `moon.mod` in the runner checkout, builds a source archive and publishes the GitHub release. The version in a development checkout is a placeholder. Use the attached package or Mooncakes to obtain the versioned manifest.

The Mooncakes job uses the same commit and tag. Only the `main` branch can use the `mooncakes` environment. If registry publication fails, rerun that job on the original commit. It checks whether the version already exists. Never move a published tag or commit a release bump to `main`.
