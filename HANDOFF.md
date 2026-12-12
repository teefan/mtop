# MTop handoff

**Last touched:** 2026-12-12
**State:** v0.1 working monitor, **46 tests green**, hidden-window tour and
six-angle mainboard QA green.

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

The pin is Milk Tea 0.30.1 at `~/.local/opt/mtc/0.30.1/bin/mtc`.

## What changed in this pass

### GPU full pass

- `src/data/gpu.mt` now streams `utilization.gpu`, `utilization.memory`,
  memory used/total, temperature, SM/memory clocks, `power.draw`,
  `power.limit`, `fan.speed`, and encoder/decoder utilization in one
  `nvidia-smi -lms 1000` child. `[N/A]` becomes a sentinel the UI hides.
- `src/ui/board.mt` draws a raised GPU die with a **32-lane aggregate SM
  grid**, eight VRAM packages driven by memory-interface activity, NVENC and
  NVDEC tiles, two 8-pin blocks, four power segments, and measured fan speed.
- The die is explicitly an aggregate schematic. `nvidia-smi` exposes no
  per-SM or per-tensor-core counters on GeForce; tensor activity is not faked.
- The GPU hover is two lines: SM/VRAM/temp/clock, then power/fan/encoder/
  decoder. A QA pass caught and fixed a `str_buffer` lifetime bug in it.
- The eight VRAM packages are now raised blocks with a capacity ladder: a
  recessed top bar and side window fill from `mem_used / mem_total`, while the
  package tint tracks memory-interface activity. The fill is an aggregate
  gauge; the driver exposes no per-package VRAM counter.
- A vertical tower fan sits east of the CPU socket with its axis along x, so
  its frame is parallel to the socket side. Its open frame, ring, and blades
  keep the core heat map readable; speed follows CPU temperature.
- Coplanar detail layers (fan blade faces and spars, VRAM and DIMM windows,
  fills, and level edges) were separated so consecutive visible frames no
  longer z-fight.

### Storage: real drives with contents

- `src/data/disk.mt` groups mounts into physical drives by base device.
  Partitions sum; btrfs subvolumes of one device count once. udev block data
  supplies the model and bus, and USB-SATA bridges are external from their
  `ID_PATH` even when `ID_BUS=ata`.
- The board draws two M.2 slots with capacity bars, a two-bay SATA cage, and
  three external USB enclosures. Each cage is a wireframe shell with a solid
  fill block inside; empty bays are dark cavities. Fill is gold, amber near
  80 %, rose near 92 %.
- Hover summaries show count, used/total, and percentage for M.2/SATA/USB.
- Detected on this machine: 2 NVMe, 1 SATA, 3 USB. The drive probe cache avoids
  re-reading udev records every ten-second mount rescan. Aggregate disk I/O
  now deduplicates devices so btrfs subvolumes do not multiply the rate.

### DIMM inventory and fill

- `src/data/dimm.mt` reads `/run/udev/data/+dmi:id` — no root and no
  `dmidecode` prompt. It parses `MEMORY_DEVICE_n_SIZE/LOCATOR/TYPE/SPEED_MTS`
  and the array slot count.
- The board draws the real slots; empty sockets show a dark cavity. Each
  populated stick has **eight memory packages per face**. Package windows fill
  progressively from the near end, with a thin top gauge for the total.
- Current machine: **4 slots, 4 populated, 4 × 8 GiB DDR4-3200**. The DDR4
  hover reports the slot/module summary.
- Fill is the system-wide used ratio because DRAM pages interleave; it is an
  honest aggregate, not a per-stick measurement. An all-empty DMI record with
  installed RAM is treated as bad data and falls back to the four-slot
  schematic.
- Package windows and the top gauge are now placed relative to the module
  center (`RAM_Z`); they had been drawn in absolute Z, 0.5 units toward the
  near end, so the first package and the gauge hung past the PCB. Covered by
  `dimm_chip_offset` in `tests/board_test.mt`.

### Orthogonal board routing

- `draw_traces` now uses Manhattan lanes: memory and I/O north of the DIMMs,
  DMI south of them, and vertical lanes beside the socket, VRM, and PCH.
  PCIe, M.2, SATA, front-panel, USB, and power links each follow one lane; no
  trace crosses an unrelated component.
- Data traces sit above power traces, so the one data/power crossing reads as
  a layer change rather than a junction. Right-angle elbows are filled with a
  small sphere so a route reads as one continuous trace.
- `net_path` and `disk_path` follow the same routes; `tests/board_test.mt`
  checks every packet path is orthogonal.

### Toolchain 0.30.1 and cleanup

- Pin moved to 0.30.1 (`55c9bed0`). The only compiler-required change is in
  `src/ui/font.mt`: copy `SYSTEM_FONTS` to a local array before `as_span()`,
  because 0.30.0 rejects mutable borrows of constants.
- Removed dead `take_process`, unused guest counters, unused `Layout` fields
  and `Metrics.content`, and three unused imports.
- Shared `dimm_layout`, `overlay_panel`, `format_scaled`, and the theme name
  lookup/step so the memory scene, trace branches, overlay chrome, and theme
  cycling cannot drift.
- `play.sh --rebuild` now maps to `mtc build --no-cache` instead of being a
  no-op.

### Tests and docs

- 10 test files / **46 tests**. New `tests/dimm_test.mt`, `tests/gpu_test.mt`;
  drive bus classification in `tests/parse_test.mt`; chip-fill math in
  `tests/board_test.mt`.
- README, design docs, HANDOFF, screenshots and six-angle images refreshed.
- `docs/mainboard-visible.png` is a real visible X11 window under Xvfb, not the
  hidden screenshot path.

## Data sources added

| Data | Source |
|---|---|
| DIMM slots/modules | `/run/udev/data/+dmi:id` (world-readable udev DMI) |
| Drive model/bus | `/run/udev/data/b<major>:<minor>` |
| GPU clocks/power/fan/enc/dec | streamed `nvidia-smi` CSV |

## Measured

- Release steady state: **4.5–6.6 ms** typical, ~630 processes; first sample
  18–30 ms (identity pass).
- Debug steady state: ~10 ms.
- Occasional host-load spikes reach ~25 ms; the hidden smoke's 40 ms ceiling
  stays green (`slow=0`).
- Latest clean UI-tour soaks: dashboard **4.56 ms**, mainboard **4.69 ms**.
- Release gate: `./test.sh --full --release` → 10 files / 46 tests, `slow=0`.
- Hidden frame rate remains above 60 fps; the mainboard was 300–500 fps in
  release during the final soaks.

## Known gaps

- AMD GPU sysfs path is implemented but untested on AMD hardware.
- The GPU SM grid is aggregate/schematic; per-SM and per-tensor telemetry is
  not part of the public consumer NVIDIA interface.
- DIMM slots require the udev DMI record; without udev the board keeps its
  four-slot schematic and the DDR4 tooltip omits the slot line.
- The board draws two M.2 slots, two SATA bays, and three USB docks. Extra
  drives of a kind appear in the hover count but have no bay.
- External classification is USB-driven; an eSATA drive can look internal.
- Package fill is system-wide because DRAM interleaves; there is no per-stick
  used counter.
- Battery path is untested (desktop has no battery).
- The streaming `nvidia-smi` child is killed on normal exit and `Q`; an
  external SIGKILL of MTop can orphan it.
- Process tree roots are sorted by the active column; no collapse-all, no saved
  expansion.
- No presets, no mouse-drag column resize, no saved window size.
- Compact layout is usable at 1100×700 but that is the minimum; 1280×800 is the
  comfortable floor.
- Layout rectangles can land on fractional pixels when the window divides
  unevenly; full pixel snapping is still a UI QA gap.
- `begin_drawing` does not clear the depth buffer. The mainboard path must call
  `clear_background` before `begin_mode_3d`; hidden screenshots use a fresh
  offscreen target and can hide a stale-depth regression. Check a real window
  (`./play.sh --release`) after 3D changes.
- `design/feasibility.md` lists the open Milk Tea check, std, and lint findings.

## Next steps

1. Manual daily-driver pass; watch for sample spikes over 40 ms under load.
2. AMD GPU, laptop battery, and X11 QA.
3. Dynamic SATA/USB bay counts and eSATA classification, if hardware warrants.
4. Presets, collapse-all, mouse-drag column widths, persisted window geometry.
5. Install script, desktop entry, icon.
6. Worker-thread sampler if the 40 ms smoke ceiling is ever approached.
