# Compose a fork and a join

[Moonsh guide](../../README.mbt.md)

[The introductory script](checks.mbtx) runs `moon build` once. Tests and documentation can start together after the build succeeds. Packaging waits for both. The final MoonBit function lists the files in `_build/publish/` and writes `_build/manifest.json`. Save the script as `tools/checks.mbtx` in a MoonBit module and run `moon run tools/checks.mbtx` at the project root. It imports Moonsh 0.3.0 from Mooncakes and only creates local artifacts.

The script calls `write_manifest("_build")` when defining the plan. The returned closure reads and writes files only when its step runs. The [versioned manifest example](../build_workflow/README.md#generate-an-artifact-manifest) uses a separate output directory for each Git revision.

[The program](main.mbt) treats commands and a named MoonBit function as interchangeable plans. A regular function can accept a variable number of branches and return a reusable plan.

```moonbit nocheck
///|
fn fork_join(start : Plan, branches : Array[Plan], finish : Plan) -> Plan {
  start + @sh.par(branches) + finish
}
```

Run from the repository root on Linux with stable MoonBit.

```sh
moon run --deny-warn examples/composition
```

The first line is `Start`. Next come `Left` and `Right` in either order, followed by `Joined`. With two slots both branches can run together. If a branch fails, the join is skipped.

`Step` builds the descriptions. `Spawn` starts the combined plan and returns a handle. `Await` waits for the same submission.
