# TopTea — a native Linux system monitor in Milk Tea

**Status:** design + v0.1 implementation
**Stack:** Milk Tea 0.31.1 → C → Raylib + Raygui, Linux only
**Reference:** btop++ (aristocratos/btop) studied at the `main` branch

## 1. Product statement

TopTea is a fast, native, keyboard-and-mouse system monitor for Linux. It shows
the same truth btop shows — CPU, memory, disks, network, processes, battery,
GPU — but in a real GPU-rendered window instead of a terminal cell grid.

The design rule is:

> Every btop feature that changes a decision must be present. Everything that
> only exists because btop is a TUI should become better in a GUI.

That means parity on data and process control, and deliberately better on
typography, graph resolution, pointer interaction, theming, and layout under
resize.

## 2. Feature parity

| btop feature | TopTea v0.1 | Notes |
|---|---|---|
| Total CPU graph | Yes | 60 s history, pixel area, no hover readout yet |
| Per-core usage | Yes | Responsive heat grid, max/avg labels |
| CPU model, frequency | Yes | `/proc/cpuinfo`, `/sys/.../cpufreq` |
| CPU temperature | Yes | hwmon `coretemp`/`k10temp`/`zenpower`, thermal-zone fallback |
| Load average, uptime | Yes | `/proc/loadavg`, `/proc/uptime` |
| Memory + swap | Yes | used/available/cached/free, real DIMM slots, swap meters |
| Disk capacity | Yes | real mounts, statvfs; physical-drive grouping with USB classification |
| Disk I/O | Yes | aggregate read/write from `/proc/diskstats` |
| Network graphs | Yes | per-interface, auto-selected by traffic, down/up |
| Network totals | Yes | session totals plus current rate |
| Process list | Yes | CPU, memory, user, state, threads, command |
| Sort by column | Yes | click headers; `S` cycles; `R` reverses |
| Filter | Yes | live text field, `/` focuses |
| Tree view | Yes | parent/child ordering, collapsible nodes |
| Process details | Yes | always-on inspector, `/proc` facts |
| Send signal | Yes | TERM/KILL/INT/HUP/STOP/CONT menu |
| Pause process list | Yes | `Space`, banner |
| Mouse support | Yes | rows, headers, buttons, wheel, options |
| Themes | Yes | built-in + **btop `.theme` import** |
| Options UI | Yes | live settings overlay |
| Config persistence | Yes | `~/.config/toptea/toptea.conf` |
| Battery meter | Yes | header pill: percent, charge state, time left |
| GPU card (optional) | Yes | NVIDIA streamed `nvidia-smi`; AMD sysfs; aggregate SM die |
| 3D mainboard | Yes | TopTea-only: core heat, DIMM fill, GPU PCIe/SM die, Wi-Fi card, live packets |
| Presets | Deferred | one clean default layout first |
| Logs/update check | Out of scope | not a monitor decision |

## 3. Why this is a good Milk Tea project

TopTea is a first-party dogfooding project like PeekTea and Silent Contact.
It stresses different parts of the stack than a game:

- heavy text parsing from `/proc` and `/sys` at a steady cadence;
- a large, long-lived model built from owned `String`/`Vec` values;
- responsive immediate-mode UI with dense hit-testing;
- a small, explicit FFI bridge (`statvfs`, `kill`);
- pure data functions that `mtc test` can drive without a window.

The renderer is ordinary Raylib: no hand-written C, no external UI toolkit.

## 4. Architecture

```
/proc, /sys, statvfs, nvidia-smi
              │
        data/ sampler  ── pure parse functions over str
              │
        Snapshot + histories
              │
     app step / input state
              │
        ui/ immediate-mode frame
              │
       Raylib + Raygui + Inter
```

Layers:

| Layer | Modules | Rule |
|---|---|---|
| ABI | `c/linux.mt` | tiny, Linux-only, no policy |
| Parsing | `data/*.mt` | pure functions over `str`; testable |
| Sampling | `data/sample.mt`, `data/proc.mt` | owns PIDs and histories; no drawing |
| Model | `app.mt`, `config.mt`, `history.mt` | input edges, selection, settings |
| UI | `ui/*.mt` | immutable snapshot in, pixels out |
| 3D | `ui/board.mt` | snapshot in, Raylib 3D primitives out; no `/proc` |
| Shell | `main.mt` | CLI, window flags, exit |

A UI module never reads `/proc`. A parser never opens a window.

### 4.1 Sampling model

- Default sample interval: **1 s** (configurable 250 ms–10 s).
- Default graph window: **60 s** (configurable 30–900 s).
- Default window: **1600×1000** (minimum 1100×700); size is persisted.
- Sampling happens on the UI thread at a scheduled frame. `/proc` reads are
  cheap; the app reports the measured sample time in the footer.
- Process names, users, and command lines are cached by PID and reread only
  when a PID first appears. Every sample rereads only `/proc/<pid>/stat`.
- Histories are fixed-capacity ring buffers, not `Vec` shifts.
- Graph windows are time-based; changing the interval keeps a stable window.

### 4.2 Process CPU

```
proc_cpu% = Δ(proc utime + stime) / Δ(total cpu jiffies) × core_count × 100
```

The denominator is the sum of the first eight fields of `/proc/stat`'s `cpu`
line. This matches btop's method and is independent of sample interval.

### 4.3 Data sources

| Metric | Source |
|---|---|
| CPU totals / cores | `/proc/stat` |
| CPU model | `/proc/cpuinfo` |
| CPU frequency | `/proc/cpuinfo`, `scaling_cur_freq` fallback |
| CPU / board / DIMM / NVMe temperature, fan RPM | `/sys/class/hwmon/*` (`coretemp`, `asusec`, `jc42`, `nvme`) |
| Memory / swap, dirty / writeback | `/proc/meminfo` |
| Swap / page / reclaim activity | `/proc/vmstat` |
| DIMM slots / modules | `/run/udev/data/+dmi:id` (world-readable udev DMI) |
| Load / uptime | `/proc/loadavg`, `/proc/uptime` |
| Network | `/proc/net/dev`, `operstate`, one `ip -o -4 addr` call |
| Device interrupt deltas | `/proc/interrupts` |
| Wi-Fi signal | `/proc/net/wireless` |
| Disk capacity | `/proc/self/mounts` + `statvfs(3)` |
| Drive model / bus | `/run/udev/data/b<major>:<minor>` (USB vs internal) |
| Disk I/O / IOPS / queue / await | `/proc/diskstats` |
| NVMe link generation / width | `/sys/bus/pci/devices/*/current_link_*` |
| Processes | `/proc/<pid>/{stat,status,comm,cmdline}` |
| Users | `/etc/passwd` |
| Battery | `/sys/class/power_supply/BAT*/` |
| OS / kernel | `/etc/os-release`, `/proc/sys/kernel/osrelease` |
| NVIDIA GPU | `nvidia-smi -lms 1000`, streamed; utilization, VRAM, clocks, power, fan, encoder/decoder, PCIe link, P-state, throttle reasons |
| NVIDIA GPU clients | separate `nvidia-smi --query-compute-apps -lms 5000` stream |
| AMD GPU | `/sys/class/drm/card*/device/` + hwmon |

## 5. Visual design

### 5.1 Layout (1600×1000 default)

```
┌ header ───────────────────────────────────────────────────────────────┐
│ TOPTEA  hostname · Arch Linux · kernel  CPU 62°C PWR 84% 2h10m 14:32:07 │
├───────────────────────────────────────┬───────────────────────────────┤
│ CPU                                    │ MEMORY                        │
│  big total graph + live stat strip     │  used / available meters      │
│  per-core heat grid                    │  swap                         │
├───────────────────┬───────────────────┼───────────────────────────────┤
│ NETWORK           │ DISKS             │ PROCESSES                     │
│  down/up graphs   │  mount bars       │  sortable table + inspector   │
│  totals           │  read/write rate  │  filter, tree, signals        │
├───────────────────┴───────────────────┴───────────────────────────────┤
│ 1s sample · 60 fps · 7.2 ms sample · F1 help · O options · Q quit     │
└───────────────────────────────────────────────────────────────────────┘
```

At narrow widths the grid collapses: CPU and memory stack on the left, network
and disks on the right, and the process table spans the bottom. The inspector
hides when the table cannot keep 720 px. The minimum window is 1100×700;
1280×800 is the comfortable floor. `M` replaces this grid with the 3D mainboard
described in §5.4.

### 5.2 Materials

- Deep green-black canvas, slightly lifted cards, 1 px borders.
- A signature "milk tea" palette: matcha green, roasted amber, rose, cream.
- Numeric readouts in Inter SemiBold; labels in Inter Regular; commands in
  Inter Regular. All text is a real TTF atlas, not the Raygui bitmap font.
- Graphs are drawn one pixel column at a time, interpolating between samples,
  with a soft vertical gradient and a brighter leading edge. No braille, no
  terminal cell quantization.
- Core heat uses green → amber → rose interpolation, never a flat rainbow.

### 5.3 Pixel rules

- The UI draws at native scale; there is no fractional UI scale factor.
  Rectangles are computed from the window size, so a card edge or core cell
  may land on a fractional pixel; hit rectangles follow the drawn rows.
- Font atlas sizes are exact draw sizes (12/14/16/24/32).
- No fractional scaling of the UI; only the font atlas may be sampled.
- One accent per card, used for the title and the leading graph edge, so the eye
  can navigate the grid.

### 5.4 3D mainboard

`M` swaps the dashboard for a virtual motherboard drawn with Raylib 3D
primitives. The board is an X-ray, not a photograph: it keeps the same theme
palette and the same snapshot, and every data-driven part has a physical
meaning.

- **CPU** — a dark socket and substrate under a wireframe package. One box per
  logical core sits in a 4×4 (up to 6×6/8×8) grid; the die color is
  `theme.heat(percent)` and hot cores get a translucent halo. The glass lid is
  wireframe only so the heat map is readable from every angle. A vertical
  tower fan sits east of the socket with its axis along x, so the frame is
  parallel to the socket side; the frame, ring, and blades are open so the
  heat map stays readable through it.
- **Memory** — real DIMM sockets from the udev DMI record.  Each populated
  module is a PCB with eight memory packages per face; the package windows
  fill progressively so their sum is the system-wide used ratio, and a thin
  top gauge shows the overall level.  Empty sockets show contacts and a dark
  cavity.  Memory pages interleave across channels, so the fill is honestly an
  aggregate, not a per-stick figure.  Four slots use the wide pitch; 5–8 slots
  switch to the dense server pitch.  When the DMI record is absent the board
  keeps its four-slot schematic.
- **GPU** — a PCIe card with a raised die between two fans. The die carries an
  8 × 4 **SM lane grid**: the lit count is the real aggregate `utilization.gpu`
  (the distribution is schematic, because consumer drivers do not expose
  per-SM counters). Eight raised VRAM packages form a capacity ladder: a
  recessed top bar and a side window fill from `mem_used / mem_total`, while
  the package tint tracks `utilization.memory`. The eight-package fill is an
  aggregate gauge because the driver exposes no per-package VRAM counter.
  NVENC and NVDEC tiles light independently, a four-segment bar shows
  `power.draw.instant / power.limit`, and the fans use the measured `fan.speed`
  (`0 %` is a real zero-fan stop). A 16-lane PCIe strip on the card edge lights
  the current link width in the current generation's color; the SM-lane
  shimmer follows the graphics clock ratio. A red card outline appears when
  power or thermal throttling is active. An empty machine shows the bare slot.
  The hover reports SM, VRAM, current/max clocks, instant power, fan,
  encoder/decoder, PCIe width/generation, P-state, and a client count/total VRAM
  line from a separate five-second query; no per-tensor-core activity is
  implied because `nvidia-smi` cannot report it.
- **Storage** — the M.2 slots, a two-bay internal SATA cage, and a row of
  external USB enclosures.  Every cage is a wireframe shell with a solid fill
  block inside, so a drive visibly contains something; the block height and
  color track `used / total` (gold, amber near 80 %, rose near 92 %).  Empty
  bays show a dark cavity instead of a fake drive.  Drive grouping is by
  physical device: partitions sum, btrfs subvolumes count once, and USB-SATA
  bridges are classified external from their udev path even when the bridge
  reports an ATA bus.  Per-drive IOPS drive the LEDs, queue depth adds marks,
  and await colors the LED. Disk read/write rates spawn packets along the
  M.2 → PCH → CPU trace. M.2 link bars and hover show the real PCIe width and
  generation, and hovering an individual drive adds its model, partition and
  mount counts, NVMe temperature, and live I/O. Swap and writeback use a
  DIMM → PCH → M.2 path.
- **Network** — an RJ45 cage, link LEDs, and the NIC. Download packets run from
  the port toward the CPU; upload packets run the other way. Packet rates drive
  the LEDs, errors add a red blip, and the label shows the negotiated speed.
  A real M.2 E-key Wi-Fi card appears when `/proc/net/wireless` has an
  interface, with signal bars and an iwlwifi activity LED.
- **Board details** — VRM heatsinks, 24-pin ATX, 8-pin EPS, chipset fan, CMOS
  cell, audio island, SATA/front-panel headers, mounting holes, silkscreen, and
  a floor grid. CPU/DIMM/NVMe/VRM/chipset tint and fan RPM come from hwmon; a
  throttle delta flashes the CPU package, and audio interrupts pulse the audio
  island.
- **Traces** — every bus is Manhattan-routed in the gaps between components: a
  north channel between the DIMMs and the M.2/NIC row, a south channel between
  the DIMMs/CPU and the GPU/PCH, and vertical lanes beside the socket, VRM, and
  PCH. Power runs on a lower layer than data, so the single data/power crossing
  is a layer change rather than a junction. No trace crosses an unrelated
  component.
- **Motion** — CPU dies breathe with load, DIMM fills pulse, the GPU/chipset
  fans spin from the measured or estimated speed (a zero-fan stop stays
  still), and packet orbs carry a short spark and trail. Packets are drawn over
  the components (depth test disabled) so a busy trace never disappears behind
  a DIMM.
- **Camera** — drag to orbit, wheel to zoom, arrow keys to nudge, `V` to reset,
  `A` to toggle a slow auto-orbit. The camera distance scales with window
  height and pitch so 1100×700 and the top-down view still frame the whole
  board.
- **Fill gauge** — DIMM fill is drawn as thin panels on all four faces plus a
  bright level edge, not a solid block, so a 30% stick does not look full from
  above.
- **Hover** — a ray-box test over the CPU, DIMMs, GPU, PCH, M.2, SATA, USB, Wi-Fi,
  and LAN draws a highlight and a live tooltip.  The DDR4 tooltip reports the
  slot/module count; the storage groups report drive count, used/total, and
  fill percentage.

The HUD shows the same CPU/MEM/NET/DISK/GPU rows as the dashboard, the number
of live packets, and a core-heat legend. The header, footer, theme, and options
panel stay the same in both views.

The mainboard path calls `rl.clear_background` before `begin_mode_3d`.
`begin_drawing` does not clear the depth buffer, and a 2D gradient does not
either: without the explicit clear the board draws against the previous frame's
depth and large parts of it vanish in a real window. Hidden screenshots can mask
this because their offscreen target starts with a fresh depth buffer, so visible
X11 and Wayland captures are part of the QA evidence.

## 6. Interaction

| Input | Action |
|---|---|
| Mouse wheel over process table | Scroll |
| Click process row | Select + inspector |
| Click column header | Sort by that column; second click reverses |
| `Up` / `Down` | Move selection |
| `Page Up` / `Page Down` | Move one screen |
| `Home` / `End` | First / last process |
| `S` | Cycle sort column |
| `R` | Reverse sort |
| `T` | Toggle process tree |
| `Space` | Pause/resume process list |
| `/` or `F` | Focus filter |
| `Esc` | Close the overlay, or clear/focus-out the filter |
| `K` | Open signal menu for selected PID |
| `N` | Cycle network interface |
| `M` | Toggle the 3D mainboard |
| Drag (3D) | Orbit the board |
| Wheel (3D) | Zoom the board |
| `V` / `A` | Reset camera / toggle auto-orbit |
| Arrows (3D) | Nudge the camera |
| `F1` | Help |
| `O` / `F2` | Options |
| `Q` | Quit |
| Window close | Quit |

Raygui handles the filter text field, option widgets, and buttons. Custom hit
rectangles handle table rows and headers so selection stays exact.

## 7. Themes and config

### 7.1 btop theme import

TopTea parses the same `theme[key]="#RRGGBB"` files btop and bpytop use. It
searches:

1. `$XDG_CONFIG_HOME/toptea/themes` / `$HOME/.config/toptea/themes`
2. `$XDG_CONFIG_HOME/btop/themes` / `$HOME/.config/btop/themes`
3. `/usr/local/share/btop/themes`
4. `/usr/share/btop/themes`

Known keys map onto the TopTea palette; unknown keys are ignored. This makes
every btop theme a drop-in TopTea theme. The built-in `toptea` palette is always
present; any other name resolves to a btop theme file.

### 7.2 Config

Plain `key=value` at `$XDG_CONFIG_HOME/toptea/toptea.conf`:

```ini
theme=toptea
interval_ms=1000
graph_seconds=60
proc_tree=false
proc_sort=cpu
proc_reverse=false
proc_paused=false
show_details=true
mainboard=false
window_w=1600
window_h=1000
```

Unknown keys are preserved on save so a newer build does not erase settings.

## 8. Performance budget

| Budget | Target |
|---|---|
| Frame | ≤ 2 ms CPU at 1600×1000, 60 fps |
| 3D frame | ≥ 60 fps at 1600×1000 with the full board |
| Sample | ≤ 12 ms with 400 processes |
| Memory | app delta small; Raylib/Mesa baseline dominates RSS |
| Binary | ≤ 12 MB debug, ≤ 4 MB release |

Measured steady-state sampling is 4.5–7.6 ms typical at ~630 processes.  A busy
host can occasionally make one wall-clock sample ~25 ms; the hidden smoke's
40 ms ceiling is the gate, not the 12 ms target.

The sampler caches per-PID strings, rereads only `stat` for known processes,
and uses fixed ring buffers.  The slow hwmon banks (EC, SMBus, NVMe) run on a
worker thread that publishes a mutex-protected scalar snapshot every second;
the sample path only copies it.  The first sample still pays discovery and one
synchronous slow read.  If another source blocks, move it to that worker rather
than hiding the stall in a faster parser.

## 9. Testing

- `tests/parse_test.mt` — synthetic `/proc/stat`, `/proc/meminfo`,
  `/proc/net/dev`, `/proc/diskstats`, and `/proc/<pid>/stat` fixtures; drive
  bus classification and virtual-device filters.
- `tests/dimm_test.mt` — populated/empty DIMM slots from a synthetic udev DMI
  record.
- `tests/sensors_test.mt` — hwmon label/index math, PCIe parsing, and live
  discovery with a 0–200 °C range check.
- `tests/irq_test.mt` — device interrupt classification and per-core deltas.
- `tests/wireless_test.mt` — Wi-Fi link-quality parsing.
- `tests/gpu_test.mt` — NVIDIA CSV telemetry, PCIe/P-state fields, `[N/A]`
  sentinels, and compute-client batch accounting.
- `tests/format_test.mt` — bytes, rates, durations, temperatures, percentages.
- `tests/theme_test.mt` — btop theme parsing, hex colors, fallback.
- `tests/config_test.mt` — defaults, window clamping, unknown-key
  preservation, round trip.
- `tests/history_test.mt` — ring-buffer ordering and min/max.
- `tests/proc_test.mt` — CPU% math, sorting, tree flattening, filter match.
- `tests/board_test.mt` — packet/activity levels, paths, signal bars, pulse size.
- `tests/integration_test.mt` — a real two-sample `/proc` run.
- `scripts/ui-tour.sh` — hidden-window screenshots, a dashboard soak, and a 3D
  mainboard soak.
- `scripts/board-angles.sh` — front/left/right/back/top/low 3D screenshots.
- The smoke line is machine-readable:

```
toptea smoke frames=1800 samples=31 procs=600 first_ms=75.6 sample_ms=5.9 slow=0 theme=toptea
```

The hidden smoke fails on an unparsable smoke line or a steady-state sample
over 40 ms; the UI tour additionally fails on a missing screenshot.

## 10. Feasibility

**Verdict: high.** Every required data source is a stable Linux interface.
Milk Tea already supplies the hard pieces used by PeekTea and Silent Contact: Raylib,
Raygui, TTF atlases, `std.fs`, `std.app`, `std.vec`, `std.map`, `std.time`,
`std.process`, real tests, and C FFI. The only new ABI surface is small
(`statvfs`, `kill`, `open`/`pread`/`close`, `getpagesize`, `sysconf`), proven
in a probe before this design.

Risks, in order:

1. **Process-table cost.** 300–500 PIDs at 1 Hz can allocate heavily if every
   string is reread. Mitigation: per-PID cache and `stat`-only refresh.
2. **GPU breadth.** NVIDIA uses a streaming `nvidia-smi -lms 1000` child; AMD
   uses sysfs. Neither is required for v0.1 to be useful; the card hides
   cleanly. Only aggregate utilization is guaranteed: the SM lane grid is
   schematic, and per-SM/per-tensor counters are not part of the public
   consumer interface.
3. **DIMM inventory.** SMBIOS is root-only. TopTea reads the world-readable udev
   DMI record; when udev is absent the board keeps its four-slot schematic and
   the tooltip omits the slot line. USB-SATA bridges are classified external
   from the udev path because their `ID_BUS` can still say `ata`.
4. **Font atlas coverage.** Process names can contain arbitrary UTF-8.
   Inter plus a DejaVu fallback covers ordinary desktop processes; invalid
   names are shown lossily rather than aborting a refresh.
5. **Theme drift.** btop's theme key set can grow. Unknown keys are ignored and
   a missing key falls back to the built-in palette.
6. **Wayland window control.** Same limitation as PeekTea: the compositor owns
   placement. TopTea does not persist position, only size.

The project deliberately does not promise btop's presets, logging, or update
check in v0.1. Those are not monitor decisions; the parity table is explicit.

## 11. Milestones

- [x] Design, parity matrix, and FFI probes
- [x] Scaffold, pinned toolchain, gate, scripts
- [x] Parsers for CPU, memory, net, disk, process, system, battery, GPU
- [x] Fixed-history model and sampling loop
- [x] UI shell, cards, graphs, process table, inspector
- [x] Filter, sort, tree, pause, signals, help, options
- [x] 3D mainboard: core heat, real DIMM slots, GPU die, drive fill cages,
      packets, hover
- [x] btop theme import and config persistence
- [x] Window geometry persistence
- [x] Hidden-window screenshots and soak
- [x] Feasibility report
- [x] Worker-thread sampler for the slow hwmon banks
- [ ] Manual daily-driver pass on a real desktop
