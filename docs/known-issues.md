# Known issues and runtime limits

[Moonsh guide](../README.mbt.md) · [Execution semantics](design.md)

## A private PATH may select the wrong program

[`Context.env`](../context.mbt) configures the child process. With the Linux Core process implementations tested in [#41](https://github.com/openlepus/moonsh/issues/41), a bare program name can still resolve against the parent’s `PATH`. A tool available only on the child’s path can fail to start with OS error 2. If a program with the same name exists on the parent’s path, the command can succeed using the wrong version.

Pass an absolute executable path when the choice matters. Supply arguments individually, including paths with spaces. Set a private `PATH` separately for programs that the child launches.

```moonbit nocheck
fn convert(bin : String, source : String) -> @sh.Plan raise {
  let ctx = @sh.context().env({ "PATH": bin + ":/usr/bin" })
  let cmd = ctx.command(bin + "/convert", [source, "result.png"])
  @sh.step("Convert image", cmd)
}
```

Here `bin` is an absolute directory. `ctx.at(dir)` can set a different working directory without changing the selected executable. Construction and inspection never probe the program, so an earlier step can install it. For immediate execution with captured stdout, use `@sh.capture(cmd)`.

Avoid changing the parent environment to influence concurrent commands. Launching through [GNU env](https://man7.org/linux/man-pages/man1/env.1.html) also changes error handling. A missing program or one that cannot be invoked can produce exit status 127 or 126 instead of a launch error.

## A child process has its own PID

Moonsh starts and waits for children. A supervisor that must signal the final program by the launcher's PID needs a separate native or shell launcher that ends in [exec](https://man7.org/linux/man-pages/man2/execve.2.html). A successful process replacement cannot return to the scheduler, run deferred cleanup or deliver a final report. See [#40](https://github.com/openlepus/moonsh/issues/40).

## A copied plan can still share a temporary directory

`refresh()` creates new task identities. Closures retain their captured values, including filesystem paths. Acquire a private directory inside a task when only that task needs it. For several tasks, give each execution its own resource scope and keep acquisition out of the inspection path.

Use exclusive creation under the intended parent when a same-filesystem rename is required. Remove only a directory acquired by this invocation. Preserve the original failure if cleanup also fails. Moonsh does not manage temporary directories, publication or rollback. See [#43](https://github.com/openlepus/moonsh/issues/43).
