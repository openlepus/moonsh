# Moonsh DSL design

English · [简体中文](design.zh-CN.md) · [Moonsh](../README.mbt.md)

## Template lifetime

Moonsh uses the compiler's `<+` interpolation callbacks. Bind each template immediately and use a separate receiver per concurrent producer. Avoid nesting writes on the same receiver. After an interrupted interpolation, construct a fresh receiver before retrying. Each use of `sh.stage("label")` or `ctx["label"]` creates an isolated writer. The script receiver's direct `sh <+` syntax requires an async function.

## Design limits and when to revisit them

These choices were checked with stable `moon 0.1.20261207`. Revisit them when a stable compiler can express the same behavior in ordinary MoonBit source.

| Current choice | Reason | Revisit when MoonBit supports |
| --- | --- | --- |
| `sh <+ "echo \{value}"` | The writer receives literal text and typed values separately. Ordinary string interpolation inside `[]` would lose argument boundaries. | Typed template literals in argument position that preserve each interpolation |
| `sh[build]` and `sh[plan]` | Bare function types cannot implement a custom trait directly. MoonBit can implicitly wrap a function in a single-field struct, letting one index accept either input. | Trait implementations for function types or typed index overloads |
| `sh.stage("label")` | The shell's index accepts functions and plans. A context can use `ctx["label"]` because it only constructs descriptions. | An additional index overload for string labels on the same receiver |
| `let @sh.Run`, `wait <\| task` | Importing an enum type alone does not bring its constructor into scope. `await` is reserved. | Constructor imports or a native task-wait expression |
| `a + (b & c)`, `seq(steps)` | Mixed operators need explicit grouping under strict warnings. Lists handle arbitrary numbers of steps. | Unambiguous operator mixing or user-defined variadic arguments |

The parser supports a small command language. It does not evaluate arbitrary shell source. The scheduler executes the supplied tree each time, with no implicit deduplication or build cache. Moonsh previews hide interpolations. They cannot hide data printed by a program or written into a literal or label.

## Design references

- [Bun Shell](https://bun.com/docs/runtime/shell) inspired the treatment of interpolated strings as argument data. Moonsh implements this with [MoonBit template writes](https://www.moonbitlang.com/updates/2026/06/08/moonbit-0-10-0-release).
- [Boot tasks](https://github.com/boot-clj/boot/wiki/Tasks) compose Clojure middleware functions. Moonsh borrows the idea that a composition can be reused as another task. It represents the result as a plan.
- Andrey Mokhov, Neil Mitchell and Simon Peyton Jones, [*Build Systems à la Carte*](https://www.microsoft.com/en-us/research/publication/build-systems-la-carte/) (ICFP 2018). The distinction between scheduling and rebuilding informs the scope here. Moonsh schedules explicit work and leaves incremental rebuild decisions to the tools it runs.
- The MoonBit [operator table](https://docs.moonbitlang.com/en/stable/language/methods.html#operator-overloading) and [E4053](https://docs.moonbitlang.com/en/stable/language/error_codes/E4053.html) describe the operator and trait constraints behind the API.
