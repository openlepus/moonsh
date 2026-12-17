# CLI regression tests

Run `moon testcli test examples/cli.md` from the repository root. Each `moonx` command below runs a package from this checkout. The linked walkthroughs show the equivalent `moon run` commands.

## [Sharing](sharing/README.md)

```mooncram openlepus/moonsh
$ moonx openlepus/moonsh/examples/sharing
p & p → nodes=1, starts=1
p & p.refresh() → nodes=2, starts=2
q & q → nodes=1, starts=1
p + p.refresh() → nodes=2, starts=2
Two comparisons completed with a shared limit of 2
```

## [Inspection](inspection/README.md)

The tree shows both uses of `Shared`. The graph has one shared node and two outgoing edges.

```mooncram openlepus/moonsh
$ moonx openlepus/moonsh/examples/inspection tree
sequence
  parallel
    sequence
      parallel
        Input [MoonBit]
        Shared [MoonBit]
      Left [MoonBit]
    sequence
      Shared [MoonBit]
      Right [MoonBit]
  Join [MoonBit]
$ moonx openlepus/moonsh/examples/inspection dot
digraph plan {
  rankdir=LR
  node [shape=box]
  n0 [label="Input"]
  n1 [label="Shared"]
  n2 [label="Left"]
  n3 [label="Right"]
  n4 [label="Join"]
  n0 -> n2
  n1 -> n2
  n1 -> n3
  n2 -> n4
  n3 -> n4
}
```

## [Selection](selection/README.md)

Only the durations vary. A failed prerequisite skips both outputs and reports the error on stderr.

```mooncram openlepus/moonsh
$ moonx openlepus/moonsh/examples/selection --summary
@STDOUT
3 terms
Index selection = omitted
Check input · succeeded \([0-9]+ ms\) (regex)
Count terms · succeeded \([0-9]+ ms\) (regex)
@STDERR (empty)
$ moonx openlepus/moonsh/examples/selection --fail
@STDOUT
Index selection = skipped
Check input · failed \(exit 1\) \([0-9]+ ms\) (regex)
Count terms · skipped
Print index · skipped
@STDERR
Check input exited with status 1
[1]
```

## [Workflow previews](build_workflow/README.md)

Both commands inspect the sample without running it. The integration test also checks for unexpected files in a temporary project.

```mooncram openlepus/moonsh
$ moonx openlepus/moonsh/examples/build_workflow build_workflow/sample package
Plan
└─ Deadline 60000 ms
   └─ Sequence
      ├─ Parallel
      │  ├─ Formatting
      │  ├─ Build library
      │  └─ Check guide link
      ├─ Unit tests
      └─ Source archive
$ moonx openlepus/moonsh/examples/build_workflow build_workflow/sample package --dot
digraph plan {
  rankdir=LR
  node [shape=box]
  n0 [label="Formatting"]
  n1 [label="Build library"]
  n2 [label="Check guide link"]
  n3 [label="Unit tests"]
  n4 [label="Source archive"]
  n0 -> n3
  n1 -> n3
  n2 -> n3
  n3 -> n4
}
```
