# MTop handoff

**Last touched:** 2026-12-13
**State:** v0.1 working monitor, **63 tests green**, hidden-window tour and
six-angle mainboard QA green.

## Read this first

- `README.md` — what it is, screenshots, controls, build.
- `design/mtop.md` — parity matrix, architecture, data sources, layout.
- `design/mainboard-activity.md` — activity sources, animation mapping, roadmap.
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

The pin is Milk Tea 0.31.1 at `~/.local/opt/mtc/0.31.1/bin/mtc`.

## What changed in this pass

### Board activity tier 1

- `src/data/disk.mt` now parses the full `/proc/diskstats` counter set:
  completed reads/writes, sectors, in-flight I/O, `io_ticks`, and weighted
  time.  Per-device deltas feed read/write rates, IOPS, busy percentage, and
  average await; a reset counter is zero traffic, not a spike.
- `DeviceActivity` exposes those numbers without leaking device internals.
  `DiskState` also carries aggregate IOPS for the global disk packet stream.
- `src/data/net.mt` now keeps packet, error, and drop counters, computes
  packets/s and per-sample error/drop deltas, and reads the negotiated link
  speed from `/sys/class/net/<if>/speed`.  Virtual and Wi-Fi interfaces keep
  `-1` (unknown) and the UI hides the rate.
- `src/ui/board.mt`: M.2, SATA, and USB cages have per-drive activity LEDs
  (blink from IOPS/busy, color from await), up to four in-flight queue marks,
  and visible idle status.  RJ45 LEDs blink from packet rate, show a red blip
  on errors/drops, and the world label reads `LAN 1G` / `WLAN` when known.
  Packet orbs spawn from `max(byte level, packet level)` and grow with average
  packet or I/O size; the pulse pool is 32 with a two-pulse per-kind cap.
- Hover adds link speed, packets/s, and drop counts for LAN, and read/write
  IOPS, queue depth, and worst await for M.2, SATA, and USB groups.
- Tests: `tests/parse_test.mt` covers the diskstat fields, two-sample activity
  deltas, and network packet/error deltas; `tests/board_test.mt` covers packet
  and activity levels, queue/latency scaling, and pulse sizing.

### Board activity tier 2: real thermal and fan data

- `src/data/sensors.mt` is a cached hwmon inventory.  Discovery reads names
  and labels once; each refresh reads cached paths through fixed stack buffers.
- `coretemp` package and per-core temperatures are mapped to logical CPUs
  through `topology/core_id`.  `asusec` supplies Chipset, VRM, and a labelled
  CPU fan; `jc42` supplies the four DIMM sensors; `nvme` supplies the composite
  drive temperature; the CPU package throttle count comes from
  `thermal_throttle/package_throttle_count`.
- A worker thread owns the slow banks (chipset/VRM/fan, DIMM, NVMe) and
  publishes a scalar snapshot under a mutex every second.  The sample path only
  copies that snapshot; the first sample still does discovery and one
  synchronous slow read.  Core temperatures and throttle deltas stay per-sample.
- The unlabelled nct6798 fan and PWM banks are skipped: tracing showed reads
  up to 133 ms, and the max of seven unlabelled headers is not a CPU fan.
  The labelled ASUS CPU fan drives the tower fan animation; boards without a
  labelled CPU fan fall back to the temperature curve.
- `src/ui/board.mt` now blends per-core temperature into the die heat, tints
  the package lid, DIMM PCBs, NVMe sticks, VRM heatsinks, and chipset from
  their own sensors, drives the CPU tower fan from measured RPM, drives the
  chipset fan from the chipset sensor, and flashes a red package outline when
  the package throttle counter increments.
- Hover adds `fan/RPM · core max`, DIMM slot/module/temperature, chipset/VRM/
  fan, and NVMe composite temperature.  The DDR4 line was shortened to fit the
  300 px panel.
- A hover QA pass caught a millidegree bug: hwmon values such as 86000 were
  used as Celsius, turning the whole board red.  `read_celsius` now scales by
  1000 and the live sensor test asserts a 0–200 °C range.

### Board activity tier 3

- The GPU stream now carries P-state, current/max PCIe generation and width,
  instant power, max graphics/memory clocks, and four clock-throttle reasons.
  The board draws a 16-lane PCIe edge strip (current width, generation color),
  scales the SM lane shimmer by the clock ratio, draws a red card outline when
  power/thermal throttling is active, and adds `300/2205 MHz · x16 g1 · P8` to
  the hover.
- `src/data/mem.mt` adds dirty/writeback bytes, swap-in/out rates, page-in/out,
  and reclaim from `/proc/vmstat`.  The board spawns amber swap-out, green
  swap-in, and rose writeback pulses along a DIMM → PCH → M.2 path.  The DDR4
  hover gains a third line: `swap ↓ … ↑ … · dirty … · scan …/s`.
- `src/data/irq.mt` classifies `snd_hda_intel`, `iwlwifi`, `nvidia`, `nvme`,
  `xhci_hcd`, and wired-network lines from `/proc/interrupts`, keeps per-core
  deltas, and ignores timer/IPI noise.  Per-core deltas brighten the CPU die;
  the audio island gets an LED from real audio IRQs.
- `src/data/wireless.mt` parses `/proc/net/wireless` (no `iw` child).  A real
  M.2 E-key Wi-Fi card appears with two antennas, five signal bars, an iwlwifi
  activity LED, a `WIFI` label, and a hover with interface/dBm/quality.  It is
  hidden when no wireless interface exists.
- `src/data/sensors.mt` reads the NVMe PCI device `current_link_speed` and
  `current_link_width`; the M.2 sticks get a four-lane bar and the hover gains
  `x4 g3`.
- GPU per-client accounting uses a second `nvidia-smi
  --query-compute-apps=pid,used_memory -lms 5000` stream.  The hover gains
  `clients N · X GiB VRAM`; it is hover-only and never feeds the animation.
- Tests grew to **13 files / 63 tests**, adding `tests/irq_test.mt`,
  `tests/wireless_test.mt`, GPU client-batch parsing, PCIe/pstate and
  memory-activity cases, and the swap path orthogonality check.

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

### Toolchain 0.31.1

- Pin moved to 0.31.1 (`c7f1e528`). 0.31.0 introduced `const_span[T]` read-only
  views; 0.31.1 added bounded parallel split builds and compact object-cache
  keys. MTop compiled unchanged on both.
- `./scripts/check-toolchain.sh` → OK.
- `./test.sh --full` → 13 files / 63 tests, debug `sample_ms=16.92`,
  `slow=0`.
- `./test.sh --full --release` → `sample_ms=5.91`, `slow=0`.
- `./scripts/ui-tour.sh` → all seven screens; Wayland soaks 9.43/7.48 ms,
  X11 soaks 12.27/6.84 ms, all `slow=0`.

### Toolchain 0.30.3 and cleanup

- Pin moved to 0.30.3 (`efe64404`). 0.30.0's const-storage rule already
  required the `SYSTEM_FONTS` copy in `src/ui/font.mt`; 0.30.2 and 0.30.3 are
  diagnostic-only and needed no code change.
- Removed dead `take_process`, unused guest counters, unused `Layout` fields
  and `Metrics.content`, and three unused imports.
- Shared `dimm_layout`, `overlay_panel`, `format_scaled`, and the theme name
  lookup/step so the memory scene, trace branches, overlay chrome, and theme
  cycling cannot drift.
- `play.sh --rebuild` now maps to `mtc build --no-cache` instead of being a
  no-op.

### Optional polish

- Storage hovers now resolve individual M.2, SATA, and USB drives inside the
  cage: model, name/kind, used/total, partition and mount counts, NVMe
  temperature, and live I/O.  The aggregate cage hover remains when the pointer
  is on the cage but not on a drive.
- `scripts/install.sh` installs the release binary, desktop entry, and scalable
  icon under `PREFIX` (default `~/.local`) without sudo; `--uninstall` removes
  them.  `packaging/mtop.desktop` and `packaging/mtop.svg` are the assets.
- Window geometry is saved as `window_w`/`window_h` on a normal interactive
  exit and restored on launch, clamped to 1100×700…7680×4320.  Headless and
  screenshot runs do not touch the config.

### Tests and docs

- 13 test files / **63 tests**. New `tests/dimm_test.mt`, `tests/gpu_test.mt`,
  `tests/sensors_test.mt`, `tests/irq_test.mt`, `tests/wireless_test.mt`;
  drive bus classification in `tests/parse_test.mt`; chip-fill math and signal
  bars in `tests/board_test.mt`; disk/memory/network activity deltas in
  `tests/parse_test.mt`; activity-level and pulse-size math in
  `tests/board_test.mt`; sensor label/index/PCIe math and live discovery in
  `tests/sensors_test.mt`; interrupt and wireless fixtures in their own files.
- README, design docs, HANDOFF, screenshots and six-angle images refreshed.
- `docs/mainboard-visible.png` is a real visible X11 window under Xvfb, not the
  hidden screenshot path.

## Data sources added

| Data | Source |
|---|---|
| DIMM slots/modules | `/run/udev/data/+dmi:id` (world-readable udev DMI) |
| Drive model/bus | `/run/udev/data/b<major>:<minor>` |
| Drive IOPS/queue/busy/await | `/proc/diskstats` fields 0–10 |
| Packet/error/drop rates | `/proc/net/dev` fields 1–3 and 9–11 |
| NIC link speed | `/sys/class/net/<if>/speed` |
| CPU package/core temperature | `coretemp` hwmon + topology mapping |
| Chipset / VRM / CPU fan | `asusec` hwmon |
| DIMM temperature | four `jc42` SMBus sensors |
| NVMe composite temperature / PCIe link | `nvme` hwmon + PCI sysfs |
| CPU throttle events | `thermal_throttle/package_throttle_count` |
| Swap / page / reclaim activity | `/proc/vmstat` |
| Device interrupt deltas | `/proc/interrupts` |
| Wi-Fi signal | `/proc/net/wireless` |
| GPU clocks/power/fan/enc/dec, PCIe, P-state, throttle | streamed `nvidia-smi` CSV |

## Measured

- Release steady state: **4.5–7.6 ms** typical, ~600 processes; first sample
  29–80 ms (identity pass, hwmon discovery, and one slow read).
- Debug steady state: ~10 ms.
- Occasional host-load spikes reach ~25 ms; the hidden smoke's 40 ms ceiling
  stays green (`slow=0`).
- Latest UI tours: dashboard **9.43 ms** (Wayland) / **12.27 ms** (X11),
  mainboard **7.48 ms** / **6.84 ms**; all `slow=0`.
- Release gate: `./test.sh --full --release` (smoke runs `--no-config`) →
  13 files / 63 tests, `sample_ms=5.91`, `slow=0`.
- Window geometry QA: 1280×800 restored from config, resized to 1440×900,
  saved on `Q`; a 60-frame headless smoke left the config unchanged.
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
- ASUS EC, SMBus, and NVMe thermal reads can block for 50–80 ms. They now run
  on a worker thread and never block the main sample. The first sample still
  pays discovery and one synchronous slow read.
- Unlabelled nct6798 fan/PWM banks are skipped (reads reached 133 ms). The
  labelled ASUS CPU fan drives the tower; boards without a labelled CPU fan
  fall back to the temperature curve.
- DIMM temperature sensors are mapped in discovery order; the SPD sensor order
  is not standardized, so the per-module tint is sensor order, not a guaranteed
  slot map. NVMe uses the composite temperature only; its PCIe generation and
  width are read at discovery, not refreshed.
- GPU per-client accounting is deferred: it would need a second slow
  `nvidia-smi` process and is hover-only, not an animation source.
- Swap/writeback pulses are wired and unit-tested, but this machine has no
  active swap to exercise them visually. Page-in/out rates are used as activity
  levels, not displayed in bytes.
- Wi-Fi bitrate needs the `iw` child and is not shown; the card reports signal
  level, quality, and iwlwifi interrupt activity only.
- Interrupt sparks classify by device name and ignore timer/IPI lines, so they
  mean real device work, not scheduler noise. The audio LED is dark when no
  audio IRQ delta is present.
- Battery path is untested (desktop has no battery).
- The streaming `nvidia-smi` child is killed on normal exit and `Q`; an
  external SIGKILL of MTop can orphan it.
- Process tree roots are sorted by the active column; no collapse-all, no saved
  expansion.
- No presets and no mouse-drag column resize. The window size is saved on a
  normal interactive exit and restored on launch.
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
2. AMD GPU and laptop battery QA.
3. Dynamic SATA/USB bay counts and eSATA classification, if hardware warrants.
4. Presets, collapse-all, and mouse-drag column widths.
5. Tune the sensor worker cadence if EC/NVMe reads contend with foreground work.
