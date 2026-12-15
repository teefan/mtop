# TopTea project rules

## Upstream first

TopTea is a first-party Milk Tea dogfooding project, like Veil, Pearl, and Silent
Contact. When the app exposes a real gap in `mt-lang` or `std/`:

1. Reproduce it with a minimal case and decide whether it is verifiable and
   sensible to fix upstream.
2. Fix it in the sibling `mt-lang` checkout with a regression test.
3. Bump the compiler version, run the release gates, commit, tag, and publish.
4. Move `toolchain.env` here to the new version and commit hash, then re-run
   `./scripts/check-toolchain.sh`.
5. Record the finding and resolution in `design/feasibility.md`.

Do not fork, vendor, or silently work around a fixable upstream defect. If a
finding is real but not sensible to fix, document it.

## Stack rules

- The compiler emits C. There is no hand-written C in the app.
- `src/data/` parses and samples; it must not import `std.raylib`, `std.raygui`,
  or any UI module. This keeps `mtc test` able to drive it headlessly.
- `src/ui/` draws from immutable snapshots. It never reads `/proc` directly.
- `src/c/linux.mt` is the entire raw ABI surface: `statvfs`, `kill`,
  `getpagesize`, `sysconf`, `open`, `pread`, `close`. Keep it that small.
- Process identity strings are cached per PID. A steady-state refresh must read
  only `/proc/<pid>/stat`; do not reintroduce a `comm`/`cmdline`/`status` read
  on every sample.
- GPU queries must not block a frame. NVIDIA uses the streaming child; keep the
  fallback bounded and hide the card cleanly when no GPU is usable.
- House style is 88 columns, checked by `mtc format` and `mtc lint`.
- Add a source file only with a README layout-table entry and, when it holds
  rules, tests.

## UI QA

Every UI change is checked at 1600×1000 before it counts as done:

- **Pixel snapping.** Card edges, dividers, graph baselines, table rows, and hit
  rectangles land on integer pixels. Text goes through `src/ui/font.mt`; do not
  draw UI text with `rl.draw_text`.
- **Overlap.** No label, button, or panel overlaps another. Check the header at
  1600, 1280, and 1100 widths; the compact layout hides OS/kernel and shows the
  two-column card grid.
- **Visual check.** A clean build is not UI success. Take a hidden screenshot
  and look at it. Keep the smoke line's `theme=` field.
- **Graph density.** A graph should fill its card after the configured history
  window. Do not render one pixel per sample and leave 90% empty.

## Public repository hygiene

- Track only source, tests, scripts, docs, screenshots, packaging, and the
  pinned `toolchain.env`.
- Do not commit local handoff notes, `.commandcode/`, absolute home paths,
  private machine details, credentials, or generated build output.
- Keep `README.md`, the module/test tables, the screenshots, and the design
  documents in step with the code.

## Gate

`./test.sh` is the fast gate: pin, check `-Werror`, lint, format, tests.
`./test.sh --full` adds the hidden 600-frame smoke; `--release` builds the
release profile. `./scripts/ui-tour.sh` captures the screens and runs the
1,800-frame soak. A change is not done until the relevant gate passes.
