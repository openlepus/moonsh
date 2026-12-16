# Contributing to Moonsh

Start a feature branch from the latest `origin/main`. Use stable MoonBit on Linux. The default target is Wasm through `moonrun`. Native requires a C compiler. Nightly is used only by the LLVM compatibility job.

## Local checks

```sh
moon version --all
moon info
moon fmt . .github/scripts/*.mbtx
moon check --deny-warn
moon test --deny-warn
moon test --target native --deny-warn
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

## Pull requests and releases

Use [Conventional Commits](https://www.conventionalcommits.org/) for commits and the PR title. Squash merges use the PR title as the commit subject. Keep the branch up to date, resolve review conversations and wait for **Required checks**.

| Example title | Release |
| --- | --- |
| `fix(plan): cancel queued commands after failure` | Patch |
| `feat(script): support additional result types` | Minor |
| `feat(script)!: change the default result type` | Major |
| `docs: clarify argument boundaries` | None |

On a successful main build, [semantic-release](https://github.com/semantic-release/semantic-release) computes the next version from the latest release tag and the merged commits. It stamps `moon.mod` in the runner checkout, builds a source archive and publishes the GitHub release. The version in a development checkout is a placeholder. Use the attached package or Mooncakes to obtain the versioned manifest.

The Mooncakes job uses the same commit and tag. Only the `main` branch can use the `mooncakes` environment. If registry publication fails, rerun that job on the original commit. It checks whether the version already exists. Never move a published tag or commit a release bump to `main`.
