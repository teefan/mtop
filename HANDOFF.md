# MTop handoff

**Last touched:** 2026-12-12
**State:** v0.1 working monitor, 35 tests green, hidden-window tour green.
Dashboard + 3D mainboard, dead code removed, docs synced, and the Milk Tea
0.29.9 audit findings recorded.

## Read this first

- `README.md` — what it is, screenshots, controls, build.
- `design/mtop.md` — parity matrix, architecture, data sources, layout.
- `design/feasibility.md` — what was proven, Milk Tea findings, gaps, effort.
- `AGENTS.md` — project rules and UI QA.

## Run it

```bash
./scripts/check-toolchain.sh
./play.sh --release
MT_MTOP_SMOKE_FRAMES=1800 ./build/mtop-release
MT_MTOP_UI_MAINBOARD=1 MT_MTOP_SMOKE_FRAMES=1800 ./build/mtop-release
MTOP_DOCS=1 ./scripts/ui-tour.sh /tmp/opencode/mtop-ui-tour
./scripts/board-angles.sh /tmp/opencode/mtop-angles
```

The pin is Milk Tea 0.29.9 at `~/.local/opt/mtc/0.29.9/bin/mtc`.

## What works

CPU (total/per-core/frequency/temp/load), memory/swap, network rates and
history, disk capacity/I/O, process table with sort/filter/tree/pause, inspector
with signals, header battery/GPU pills, btop theme import, options panel, config
persistence, hidden smoke, screenshots, 1,800-frame dashboard + 3D soaks.

The 3D mainboard (`M`) shows a wireframe CPU package with one heat-colored die
per core, four filling DIMM bars, a GPU with spinning fans, M.2/SATA storage,
VRM/power connectors, and network/storage packets. Drag orbits, wheel zooms,
`V` resets, `A` toggles auto-orbit, arrows nudge, and hovering a component
shows a live tooltip. DIMM fills are four-face gauge panels, and the camera
auto-fits low windows and top-down angles; angle QA is in `docs/mainboard-*.png`
and `scripts/board-angles.sh`.

Steady state on the development machine: **4.0–5.8 ms** per sample in release,
~9 ms in debug, ~580 processes. First sample 17–24 ms (identity pass).

## Known gaps

- AMD GPU sysfs path is implemented but untested on AMD hardware.
- Battery path is untested (desktop has no battery).
- NVIDIA uses a streaming `nvidia-smi` child; if the process is killed with
  SIGKILL the helper may survive. Normal exit kills it.
- Process tree roots are sorted by the active column; no collapse-all, no saved
  expansion.
- No presets, no mouse-drag column resize, no saved window size.
- Compact layout is usable at 1100×700 but the minimum is 1100×700; 1280×800 is
  the comfortable floor.
- Layout rectangles can land on fractional pixels when the window divides
  unevenly; full pixel snapping is still a UI QA gap.
- `begin_drawing` does not clear the depth buffer. The mainboard path must call
  `clear_background` before `begin_mode_3d`; hidden screenshots use a fresh
  offscreen target and can hide a stale-depth regression. Check a real window
  (`./play.sh --release`) after 3D changes.
- `design/feasibility.md` lists the open Milk Tea check, std, and lint findings.

## Next steps

1. Manual daily-driver pass; note any sample spikes over 40 ms.
2. AMD GPU and laptop battery QA.
3. Presets + collapse-all.
4. Mouse-drag column widths and persisted window geometry.
5. Install script, desktop entry, icon.
