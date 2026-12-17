# Working on Moonsh

Read [the API guide](README.mbt.md) and [the contribution guide](CONTRIBUTING.md). Track the outcome and acceptance criteria in a Moonsh issue. Fetch `origin/main` and branch from it using `<type>/<short-description>`, for example `feat/3-compose-tasks` or `ci/5-batch-releases`. Follow the [branch naming rules](CONTRIBUTING.md#development-branches). Use the repository-local author identity and Conventional Commits. Target `main`, keep the branch current, resolve reviews and wait for Required checks on the latest revision. Never push directly to `main`.

Choose the [merge method](CONTRIBUTING.md#choose-a-merge-method) by outcome. Default to **Squash and merge** for a single change. For multiple independent changes in one PR, use **Rebase and merge** to preserve their release notes. Keep a clear Conventional Commit for each change and consolidate intermediate fixes before review.

Changes accumulate on `main`. Merging a PR runs CI only. Use the [on-demand Release workflow](CONTRIBUTING.md#publish-a-batch) on `main` when a maintainer requests a preview or release. Keep dry run enabled for previews. Only disable it with explicit authorization to publish. Leave version calculation, tags and publication to the workflow.

Use stable MoonBit on Linux. Keep nightly confined to the LLVM compatibility job. Use `.mbtx` for MoonBit automation. Keep commands, plans and the script receiver in the root package. Use a single plan type for labelled commands, functions and composition. Put black-box tests in `*_test.mbt` alongside the package they exercise.

Keep the root guides focused on a short demo and usage. Link to each walkthrough in its `examples/` directory. Maintain the root README in English and Simplified Chinese. Keep a single English README.md per example and link to it from both root guides. Maintain one [design document](docs/design.md) in English. Keep priorities, sequencing and proposals for future work in GitHub Projects.

Preserve argument boundaries, lazy plans, shared job limits and cancellation cleanup. Keep user-supplied arguments out of previews and stage diagnostics. Cover behavior changes with assertions in black-box tests.

Run the checks in CONTRIBUTING.md, including coverage. Finish with `moon info && moon fmt`, format standalone scripts with `moon fmt .github/scripts/*.mbtx examples/build_workflow/sample/tools/*.mbtx`, and review generated interface changes.
