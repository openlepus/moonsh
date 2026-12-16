# Working on Moonsh

Read [the API guide](README.mbt.md) and [the contribution guide](CONTRIBUTING.md). Fetch `origin/main` before branching and work on a feature branch. Use Conventional Commits and a squash PR.

Use stable MoonBit on Linux. Keep nightly confined to the LLVM compatibility job. Use `.mbtx` for MoonBit automation. The root package is the public library. Its black-box tests live in `*_test.mbt`. Keep the quick start and `examples/demo/main.mbt` in sync.

Preserve argument boundaries, lazy plans, shared job limits and cancellation cleanup. Keep user-supplied arguments out of previews and stage diagnostics. Cover behavior changes with assertions in black-box tests.

Run the checks in CONTRIBUTING.md, including coverage. Finish with `moon info && moon fmt`, format standalone scripts with `moon fmt .github/scripts/*.mbtx`, and review generated interface changes. Leave release versions, tags and publishing to the workflow.
