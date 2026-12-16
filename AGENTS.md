# Working on Moonsh

Read [the API guide](README.mbt.md) and [the contribution guide](CONTRIBUTING.md). Track the outcome and acceptance criteria in a Moonsh issue. Fetch `origin/main` before branching and work on a short-lived feature branch. Use the repository-local author identity and Conventional Commits. Target `main`, keep the branch current, resolve reviews and wait for Required checks before squash merging. Never push directly to `main`.

Ordinary changes accumulate on `main`. Only create a `release/<batch>` branch and PR when a maintainer requests a release. Follow [the release procedure](CONTRIBUTING.md#publish-a-batch). Keep release PRs separate from feature work and leave versions, tags and publishing to the workflow.

Use stable MoonBit on Linux. Keep nightly confined to the LLVM compatibility job. Use `.mbtx` for MoonBit automation. The root package is the public library. Its black-box tests live in `*_test.mbt`. Keep the quick start and `examples/demo/main.mbt` in sync.

Preserve argument boundaries, lazy plans, shared job limits and cancellation cleanup. Keep user-supplied arguments out of previews and stage diagnostics. Cover behavior changes with assertions in black-box tests.

Run the checks in CONTRIBUTING.md, including coverage. Finish with `moon info && moon fmt`, format standalone scripts with `moon fmt .github/scripts/*.mbtx`, and review generated interface changes.
