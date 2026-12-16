# <img src="https://raw.githubusercontent.com/openlepus/moonsh/main/assets/moonsh.png" width="72" height="72" alt=""> Moonsh

[![CI](https://github.com/openlepus/moonsh/actions/workflows/check.yml/badge.svg?branch=main)](https://github.com/openlepus/moonsh/actions/workflows/check.yml)
[![Coverage Status](https://coveralls.io/repos/github/openlepus/moonsh/badge.svg?branch=main)](https://coveralls.io/github/openlepus/moonsh?branch=main)
[![GitHub release](https://img.shields.io/github/v/release/openlepus/moonsh)](https://github.com/openlepus/moonsh/releases/latest)
[![Mooncakes](https://img.shields.io/badge/Mooncakes-openlepus%2Fmoonsh-7151ba)](https://mooncakes.io/docs/openlepus/moonsh)
[![MoonBit stable](https://img.shields.io/badge/MoonBit-stable-356ac3)](https://www.moonbitlang.com/download/)
[![License](https://img.shields.io/github/license/openlepus/moonsh)](https://github.com/openlepus/moonsh/blob/main/LICENSE)

English · [简体中文](https://github.com/openlepus/moonsh/blob/main/README.zh-CN.md)

**Moonsh lets you compose shell commands and MoonBit functions into a single plan.** For example, can you recover your documentation from last night's backup?

```moonbit nocheck
let backup = archive_docs & hash_originals
let restore = extract_backup + verify_files
let @sh.Run = sh[backup + restore]
```

The archive and the checksums come from the same source files, so they can run together (`&`). Once both succeed, extract the backup and compare the restored files with the originals in order (`+`). A failed check stops the plan.

Moonsh runs programs directly through `moonbitlang/core/async/process`. Use stable MoonBit on Linux with Wasm via `moonrun` or Native. CI also checks LLVM on nightly. Browser targets cannot start host processes.

## Quick start

Run either example from a checkout of `main`. Both use local sample data. The source tree may include features that have yet to reach Mooncakes.

```sh
moon run --deny-warn cmd/verify_backup
moon run --deny-warn cmd/incident_report
```

### Can we restore both documents from a backup?

[Run the restore check](https://github.com/openlepus/moonsh/tree/main/cmd/verify_backup) with `tar` and `sha256sum` on your path. It creates `guide.md` and `release notes.md` in a temporary directory and simulates a backup and restore. A successful run ends with two matching checksums. A missing or changed file fails the last step. The example removes all temporary files on exit.

```text
sequence
  parallel
    Back up both documents
      $ tar -cf ../docs.tar -- <args>
    Record original checksums [MoonBit]
  sequence
    Restore into an empty directory
      $ tar -xf ../docs.tar
    Compare restored files with the originals
      $ sha256sum -c ../original.sha256
guide.md: OK
'release notes.md': OK
Backup verified. Both restored documents match the originals.
```

The preview names each step before any work begins. The MoonBit function writes checksums **from the originals**, so the last command checks the extracted documents against an independent record. Interpolating the file list keeps `release notes.md` in one argument.

The [executable package](https://github.com/openlepus/moonsh/blob/main/cmd/verify_backup/moon.pkg) imports `"openlepus/moonsh" @sh`, `async/fs` and `async/stdio`. Use `using @sh {type Step, type Text}` in the source.

```moonbit nocheck
///|
fn restore_check(shell : @sh.Shell, root : String) -> @sh.Plan raise {
  let source = shell.at(root + "/source")
  let restored = shell.at(root + "/restored")
  let files = ["guide.md", "release notes.md"]

  async fn write_manifest(paths : Array[String]) -> Unit {
    let Text(checksums) = source <+ "sha256sum -- \{paths}"
    @fs.write_text(root + "/original.sha256", checksums)
  }

  let Step(archive_docs) = source.stage("Back up both documents") <+
    "tar -cf ../docs.tar -- \{files}"
  let hash_originals = @sh.action(
    "Record original checksums", write_manifest, files,
  )
  let Step(extract_backup) = restored.stage("Restore into an empty directory") <+
    "tar -xf ../docs.tar"
  let Step(verify_files) = restored.stage(
    "Compare restored files with the originals",
  ) <+
    "sha256sum -c ../original.sha256"
  (archive_docs & hash_originals) + (extract_backup + verify_files)
}
```

### Which endpoint should we investigate first?

[Run the incident report](https://github.com/openlepus/moonsh/tree/main/cmd/incident_report) with `printf`, `cut`, `sort` and `wc`. Seven requests arrive in one minute. One client retries checkout, and a request for a missing icon returns 404. The report counts each 5xx response, counts each affected client once and identifies the route with the most failures.

```text
HTTP 5xx responses    4 of 7
Affected clients      3
Check first           /api/checkout
Failures on route     3
Clients on route      2
```

Start with `/api/checkout`. It accounts for three of the four server errors and affects two clients. The 404 does not count. If there are no 5xx responses, the report says so and skips the pipelines.

Each sample row contains a time, client, route and status separated by tabs. The example imports `using @sh {type Job, wait}`. MoonBit selects the failed requests. Three jobs then collect the sorted routes, count affected clients and list distinct client–route pairs. They all start before the first `wait`. The sample fits in an argument list. For large logs, stream from a file.

```moonbit nocheck
///|
async fn incident_report(shell : @sh.Shell, rows : Array[String]) -> String {
  let failures = rows.filter(is_server_error)
  if failures.is_empty() {
    return "No HTTP 5xx responses. Requests checked = \{rows.length()}"
  }

  // Keep retries in the request count, but count each affected client once.
  let sh = shell.env({ "LC_ALL": "C" })
  let format = "%s\n"
  let Job(failed_routes) = sh <+ "printf \{format} \{failures} | cut -f3 | sort"
  let Job(affected_clients) = sh <+
    "printf \{format} \{failures} | cut -f2 | sort -u | wc -l"
  let Job(clients_by_route) = sh <+
    "printf \{format} \{failures} | cut -f2,3 | sort -u"

  let (endpoint, peak) = most_frequent_failure(wait <| failed_routes)
  let affected = (wait <| affected_clients).trim()
  let pairs = wait <| clients_by_route
  let impacted = pairs
    .split("\n")
    .count_if(pair => pair.has_suffix("\t\{endpoint}"))
  (
    $|HTTP 5xx responses    \{failures.length()} of \{rows.length()}
    $|Affected clients      \{affected}
    $|Check first           \{endpoint}
    $|Failures on route     \{peak}
    $|Clients on route      \{impacted}
  )
}
```

## Choose the result

The left-hand pattern selects a result. Commands, named functions and plans share three modes.

| Intent | Command | Named function | Plan |
| --- | --- | --- | --- |
| Describe work | `let Step(p) = sh <+ "tar -tf \{archive}"` | `let Step(p) = sh[verify_guide]` | `let Step(p) = sh[plan]` |
| Run and wait | `let @sh.Run = sh <+ "tar -tf \{archive}"` | `let @sh.Run = sh[verify_guide]` | `let @sh.Run = sh[plan]` |
| Start a task | `let Spawn(t) = sh <+ "tar -tf \{archive}"` | `let Spawn(t) = sh[verify_guide]` | `let Spawn(t) = sh[plan]` |

`Step` stores a description. A preview never starts a command or calls a named action. Each run executes the plan again. A second `wait <| t` observes the same task. The script joins outstanding tasks even when you drop the handle. A failed task cancels siblings.

Use a named `async () -> Unit` function for `sh[verify_guide]`. It can capture local values or run other commands. Evaluate pure inputs while constructing a plan and keep effects inside the function. A plan that captures a live receiver must finish inside its script scope. Plans containing only independent commands can outlive the scope.

Use `@sh.seq(steps)` and `@sh.par(steps)` for dynamic lists. Both copy the list at construction. The default job limit is two per submitted plan. Set it with `@sh.script(verify_backup, jobs=4)` or `plan.run(jobs=4)`. A separate `Spawn` starts its own run. To enforce one budget, compose the tasks first and submit the entire plan.

### Wait for a task

Import `using @sh {type Await}` to write `let Await(result) = sh[task]`. Waiting on a handle observes the same execution every time. Task failures propagate even when you discard the result.

```mbt check
///|
async test "extract a route while checking the request status" {
  let row = "alice\t/docs\t200"
  @sh.script(sh => {
    let @sh.Job(route) = sh <+ "printf %s \{row} | cut -f2"
    let @sh.Spawn(check) = sh <+ "printf %s \{row} | cut -f3 | grep -qx 200"
    let @sh.Await(path) = sh[route]
    let @sh.Await(_) = sh[check]
    assert_eq(path, Some("/docs\n"))
  })
}
```

`Await` binds a `String?`. A `Job` yields `Some(text)`, including `Some("")` for empty output. A `Spawn` yields `None`. To get the original `String` or `Unit` directly, use `wait <| task`.

`Await` works with indexed inputs. Applied to `sh[plan]` or `sh[verify_guide]`, it runs the work like `Run` and yields `None`. For direct command capture with `sh <+ "…"`, use `Line` or `Text`.

### Command results

For command templates, import the tuple types you need with `using @sh {type Cmd, type Step, type Line, type Text, type Spawn, type Job}`. Keep the enum constructor `@sh.Run` qualified.

| Pattern before `= sh <+ "…"` | When it runs | Bound value |
| --- | --- | --- |
| `let Cmd(c)` | Later, for example with `c.run()` | Reusable process command |
| `let Step(p)` | Later, with `p.run()` | Previewable plan |
| `let @sh.Run` | Now, waiting with live output | None |
| `let Line(s)` | Now, waiting for UTF-8 stdout | Text without trailing LF characters |
| `let Text(s)` | Now, waiting for UTF-8 stdout | Text including line endings |
| `let Spawn(t)` | Now, in the script task group | Task returning `Unit` |
| `let Job(t)` | Now, in the script task group | Task returning UTF-8 stdout |

Choose the mode explicitly. An untyped wildcard cannot select a result. Use `wait <| t` to retrieve a `Job` result.

## Labelled stages

Give a command a name with `sh.stage("Copy the user guide")` inside a script. For a synchronous helper, use `ctx["Create distribution directory"]` on a context created by `@sh.context()`. Both produce the same `@sh.Plan` and compose directly with MoonBit actions. Labels appear in previews and failure messages.

```mbt check
///|
async test "stage a document and verify its contents in MoonBit" {
  let dir = @fs.tmpdir(prefix="moonsh-stage")
  defer @fs.remove(dir, recursive=true)
  let ctx = @sh.context().at(dir)
  let name = "user guide.md"
  @fs.write_text(dir + "/" + name, "# Guide\n")
  let create_dist : @sh.Plan = ctx["Create distribution directory"] <+
    "mkdir -p dist"
  async fn verify_guide() -> Unit {
    assert_eq(@fs.read_text(dir + "/dist/" + name), "# Guide\n")
  }

  async fn stage_user_guide(shell : @sh.Shell) -> Unit {
    let sh = shell.at(dir)
    let copy_guide : @sh.Plan = sh.stage("Copy the user guide") <+
      "cp -- \{name} dist/"
    let @sh.Step(check_contents) = sh[verify_guide]
    let stage_for_distribution = create_dist + copy_guide + check_contents
    assert_true(
      stage_for_distribution.preview().contains("Copy the user guide"),
    )
    assert_false(stage_for_distribution.preview().contains(name))
    assert_false(@fs.exists(dir + "/dist"))
    let @sh.Spawn(staging) = sh[stage_for_distribution]
    let @sh.Await(_) = sh[staging]
  }

  @sh.script(stage_user_guide)
}
```

## Arguments and pipes

A string interpolation contributes data to one argument. An `Array[String]` takes up a whole argument position and expands into zero or more arguments. Empty strings stay empty. Use `--` before filenames when the program supports it and filenames could begin with a dash.

```mbt check
///|
async test "list unique asset names without splitting filenames" {
  let assets = ["logo mark.svg", "a|b.png", "logo mark.svg"]
  let format = "%s\n"
  @sh.script(shell => {
    let sh = shell.env({ "LC_ALL": "C" })
    let @sh.Line(unique) = sh <+ "printf \{format} \{assets} | sort -u"
    assert_eq(unique, "a|b.png\nlogo mark.svg")
  })
}
```

Literal spaces and tabs separate words. Literal newlines sequence commands. A literal `|` connects stdout to the next stdin. A rejected stage in a pipeline fails the pipeline. Shell quoting, redirects, globbing, command substitution and `&&` are unsupported. Interpolate values containing special characters. Use `sh.command(program, args)` for a dynamic executable or exact argv. Use the underlying command's `with_context` or `spawn` for file redirection and binary streams.

## Configuration and failures

A search with no matches returns status 1. Check it as a condition, or explicitly accept that status to collect an empty result. Status 2 still fails.

```mbt check
///|
async test "treat an empty search as an expected result" {
  let sh = @sh.context()
  let log = "INFO build complete\n"
  let pattern = "ERROR"
  let @sh.Cmd(probe) = sh <+ "printf %s \{log} | grep -F \{pattern}"
  assert_false(@sh.ok(probe))
  let search = sh.accept([0, 1])
  let @sh.Cmd(query) = search <+ "printf %s \{log} | grep -F \{pattern}"
  assert_eq(@sh.capture(query), "")
}
```

Derive settings with `sh.at(path)`, `sh.env(vars, unset=names)` and `sh.accept(codes)`. Removing a variable snapshots the inherited environment. Use absolute paths for pinned executables, since a runtime can resolve the program before applying the child environment.

By default only status zero succeeds. `@sh.ok` converts a rejected exit to `false` and propagates launch errors. Short text capture is limited to 65,536 bytes before UTF-8 decoding. Exceeding that limit cancels the command and raises `@sh.OutputTooLarge`. Set a different limit with `@sh.capture(cmd, max_bytes=1024)`.

## Plans and deadlines

Build one check for each file in a list. Give the entire group three seconds and run up to two checks at a time.

```mbt check
///|
async test "check a list of deliverables under a shared deadline" {
  let dir = @fs.tmpdir(prefix="moonsh-artifacts")
  defer @fs.remove(dir, recursive=true)
  let ctx = @sh.context().at(dir)
  let checks : Array[@sh.Plan] = []
  for
    (file, label) in [
      ("guide.md", "Check the user guide"),
      ("notes.md", "Check release notes"),
      ("index.md", "Check the documentation index"),
    ] {
    @fs.write_text(dir + "/" + file, "# Documentation\n")
    checks.push(ctx[label] <+ "test -s \{file}")
  }
  let validate_docs = @sh.par(checks).within(3000)
  assert_true(validate_docs.preview().contains("test -s <arg>"))
  validate_docs.run(jobs=2)
}
```

The job budget is shared across nested parallel groups. Each pipeline or MoonBit action counts as one slot. A deadline covers queue time and the entire subtree. The scheduler waits for cleanup after cancellation. `StageError` carries the failed stage's label. Preview hides interpolated command arguments, while labels and literal text remain visible. Programs can still print sensitive data in their output.

Use `@sh.action(label, function, input)` to defer a named async MoonBit function. Constructing the plan evaluates its input immediately. Keep side effects inside the function so previews remain inert.

## Template lifetime

Moonsh uses the compiler's `<+` interpolation callbacks. Bind each template immediately and use a separate receiver per concurrent producer. Avoid nesting writes on the same receiver. After an interrupted interpolation, construct a fresh receiver before retrying. Each use of `sh.stage("label")` or `ctx["label"]` creates an isolated writer. The script receiver's direct `sh <+` syntax requires an async function.

## GitHub Actions

Use the same executable locally and in a [workflow step](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#jobsjob_idsteps). After checkout and stable MoonBit setup, these steps run both examples from the current checkout.

```yaml
- name: Restore and verify a documentation backup
  run: moon run --deny-warn cmd/verify_backup
- name: Locate the route with the most HTTP 5xx responses
  run: moon run --deny-warn cmd/incident_report
```

In your own project, give the step the path to your automation package or `.mbtx` file. Let errors propagate so the runner can mark the step failed. Keep the runner matrix, permissions, secrets and release environments in Actions. Use Moonsh for dependencies and concurrency inside a job. Use separate steps when you need individual status checks.

## Design limits and when to revisit them

These choices were checked with stable `moon 0.1.20261207`. Revisit them when a stable compiler can express the same behavior in ordinary MoonBit source.

| Current choice | Reason | Revisit when MoonBit supports |
| --- | --- | --- |
| `sh <+ "echo \{value}"` | The writer receives literal text and typed values separately. Ordinary string interpolation inside `[]` would lose argument boundaries. | Typed template literals in argument position that preserve each interpolation |
| `sh[verify_guide]` and `sh[plan]` | Bare function types cannot implement a custom trait directly. MoonBit can implicitly wrap a function in a single-field struct, letting one index accept either input. | Trait implementations for function types or typed index overloads |
| `sh.stage("label")` | The shell's index accepts functions and plans. A context can use `ctx["label"]` because it only constructs descriptions. | An additional index overload for string labels on the same receiver |
| `let @sh.Run`, `wait <\| task` | Importing an enum type alone does not bring its constructor into scope. `await` is reserved. | Constructor imports or a native task-wait expression |
| `a + (b & c)`, `seq(steps)` | Mixed operators need explicit grouping under strict warnings. Lists handle arbitrary numbers of steps. | Unambiguous operator mixing or user-defined variadic arguments |

The parser supports a small command language. It does not evaluate arbitrary shell source. The scheduler executes the supplied tree each time, with no implicit deduplication or build cache. Moonsh previews hide interpolations. They cannot hide data printed by a program or written into a literal or label.

## Design references

- [Bun Shell](https://bun.com/docs/runtime/shell) inspired the treatment of interpolated strings as argument data. Moonsh implements this with [MoonBit template writes](https://www.moonbitlang.com/updates/2026/06/08/moonbit-0-10-0-release).
- [Boot tasks](https://github.com/boot-clj/boot/wiki/Tasks) compose Clojure middleware functions. Moonsh borrows the idea that a composition can be reused as another task. It represents the result as a plan.
- Andrey Mokhov, Neil Mitchell and Simon Peyton Jones, [*Build Systems à la Carte*](https://www.microsoft.com/en-us/research/publication/build-systems-la-carte/) (ICFP 2018). The distinction between scheduling and rebuilding informs the scope here. Moonsh schedules explicit work and leaves incremental rebuild decisions to the tools it runs.
- The MoonBit [operator table](https://docs.moonbitlang.com/en/stable/language/methods.html#operator-overloading) and [E4053](https://docs.moonbitlang.com/en/stable/language/error_codes/E4053.html) describe the operator and trait constraints behind the API.

## License

Apache-2.0. See the [license](https://github.com/openlepus/moonsh/blob/main/LICENSE).
