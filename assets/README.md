# Moonsh artwork

[Workflow recording](workflow.gif) shows the [build workflow](../examples/build_workflow/README.md#preview-and-run) in Kitty. Three independent checks share two job slots. Logs appear beneath their tasks, then fold as each task succeeds. The second run keeps a failed test's diff visible above the skipped archive.

The terminal uses `workflow` as an alias for `moon run examples/build_workflow -- "$project"`. Run `workflow package --run --demo` on a clean sample. The archive task pauses between ZIP entry checks so you can see the latest three lines scroll. Change the [test expectation](../examples/build_workflow/README.md#did-this-run-produce-the-archive) in the temporary copy and run `workflow package --run`. Kitty used an underline cursor for the recording (`-o cursor_shape=underline`). FFmpeg captured both runs on a dedicated X display and encoded the GIF at 1200 × 675.

[Workflow graph](workflow-plan.png) is the package plan rendered with Graphviz. Regenerate it from the repository root with DejaVu Sans installed.

```sh
moon run examples/build_workflow -- examples/build_workflow/sample package --dot \
  | dot -Tpng -Gdpi=144 -Gbgcolor="#101923" -Gpad=0.3 -Gnodesep=0.3 -Granksep=0.7 \
    -Nstyle=rounded,filled -Nfillcolor="#1c2f3f" -Ncolor="#4c817f" -Nfontcolor="#edf7ff" \
    -Nfontname="DejaVu Sans" -Nmargin=0.20,0.12 -Ecolor="#62d8b1" -Epenwidth=1.8 \
    -o assets/workflow-plan.png
```

[Project icon](moonsh.png) and [GitHub social preview](social.png). Rebuild the preview with `rsvg-convert assets/social.svg -o assets/social.png` from the repository root using Noto Sans.

The icon was created with the built-in ImageGen tool using this prompt.

> Original flat geometric Moonsh project icon, square transparent PNG. A solid midnight navy disk fills 94% of the canvas. A bold pale butter-yellow crescent cradles a mint-green terminal prompt “>_” in its open right side. Thick precise strokes, balanced negative space, legible at 32 px. Only these three colors. Transparent outside the disk. No letters, border, texture, gradient, shadow or mockup.
