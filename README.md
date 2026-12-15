# TopTea

[![CI](https://github.com/teefan/toptea/actions/workflows/ci.yml/badge.svg)](https://github.com/teefan/toptea/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**A native Linux system monitor, on par with btop and built for a real window.**

TopTea shows CPU, memory, disks, network, processes, battery, and NVIDIA/AMD GPU
telemetry in one dense, keyboard-and-mouse Raylib window. It is written in
**[Milk Tea](https://github.com/teefan/mt-lang) 0.31.1** and compiled to C; there
is no hand-written C in the app. Source and releases:
<https://github.com/teefan/toptea>.

![TopTea](docs/toptea.png)

*The default 1600×1000 view: total CPU with a 60-second graph, per-core heat,
memory and swap, network up/down, disk capacity and I/O, and a sortable process
table with a live inspector. The bar at the top is the machine, not the
terminal.*

![TopTea 3D mainboard](docs/mainboard.png)

*The 3D mainboard (`M`): a wireframe CPU package with one hot die per core,
real DIMM slots, a PCIe card with a live SM-lane die and fans, M.2 and SATA
drive cages, external USB enclosures with fill gauges, and packets flowing
along the network and storage traces.*

## Why another monitor?

btop is excellent, but it is a terminal program: braille cells, a fixed cell
grid, and keyboard-first interaction. TopTea keeps every btop decision — the same
`/proc` truth, the same process controls, the same themes — and spends the GUI
budget on things a terminal cannot do:

- a real 60 fps graph drawn at pixel resolution with a smooth area;
- actual typography (Inter at five sizes), not a 10-pixel bitmap;
- click-to-sort column headers, exact row hit-testing, wheel scrolling;
- an always-visible process inspector with TERM/KILL/STOP/CONT buttons;
- **a virtual 3D mainboard** with a live core heat map, filling DIMMs, spinning
  fans, and packets moving along the network and storage traces;
- **drop-in btop `.theme` import**;
- a native options panel and a 60-second config.

The parity matrix is in [`design/toptea.md`](design/toptea.md), the feasibility
report is in [`design/feasibility.md`](design/feasibility.md), and the board
activity data map is in [`design/mainboard-activity.md`](design/mainboard-activity.md).

## Features

- **CPU** — total and per-core usage, model, frequency, package temperature,
  load averages, uptime, 60 s history, per-core heat grid.
- **Memory** — used / available / cached / free, swap, stacked meters; real
  DIMM slot and module counts (including empty sockets) from the udev DMI
  database. Each populated stick has eight memory packages per face; the
  package windows fill progressively with total usage, plus a thin top gauge
  for the overall level.
- **Network** — per-interface download/upload rates, session totals, auto-scale
  graphs, IPv4 address, `N` cycles interfaces.
- **Disks** — real mounts only, capacity bars, aggregate and per-mount I/O;
  internal M.2/SATA and external USB drive cages with fill gauges on the 3D
  board.
- **Processes** — CPU, memory, user, state, threads, command; sortable columns;
  live filter; tree view with collapsible nodes; pause; inspector with parent,
  nice, start time, RSS/VSZ, disk I/O, executable, and signals.
- **GPU** — NVIDIA via a one-second `nvidia-smi` stream; AMD via sysfs; a lit
  SM-activity die (aggregate utilization; the lane layout is schematic), VRAM
  activity, NVENC/NVDEC tiles, PCIe link and P-state, throttle reasons, board
  power, and real fan speed on the 3D board.
- **3D mainboard** — a virtual board built from Raylib primitives: wireframe
  CPU package with one heat-colored die per core and a tower fan, real DIMM
  slots, a GPU die with aggregate SM lanes, VRAM capacity blocks, a PCIe lane
  strip, and throttle warnings; populated/empty M.2 and SATA drive cages with
  per-drive activity LEDs, in-flight queue marks, await-colored latency, and
  PCIe lane bars; external USB enclosures with fill gauges and activity; a
  real Wi-Fi card with signal bars and iwlwifi activity; temperature-tinted
  cores, DIMMs, NVMe, VRM, and chipset; a real-RPM CPU tower fan; throttle
  flashes; audio and per-core interrupt sparks; swap/writeback packets; and
  orthogonally routed board traces. Drag to orbit, wheel to zoom, hover a
  component for live details.
- **Battery** — percentage, charge state, and time remaining in the header pill.
- **Themes** — built-in *toptea* palette plus every btop/bpytop theme in the
  standard directories.
- **Read-only by default** — the only writes are your own config and an explicit
  signal you send from the inspector.

## Controls

| Input | Action |
|---|---|
| Click a column header | Sort by it; click again to reverse |
| Click a process row | Select it and update the inspector |
| Click a tree arrow | Collapse or expand that node |
| Mouse wheel | Scroll the process table |
| `Up` / `Down` | Move selection |
| `Page Up` / `Page Down` | Move one screen |
| `Home` / `End` | First / last row |
| `/` or `F` | Focus the filter |
| `Esc` | Close the filter/overlay, or clear the filter |
| `T` | Tree view |
| `S` | Cycle the sort column |
| `R` | Reverse the sort |
| `Space` | Pause or resume the process list |
| `K` | Signal menu for the selected PID |
| `N` | Next network interface |
| `M` | Toggle the 3D mainboard |
| Drag (3D) | Orbit the mainboard |
| Wheel (3D) | Zoom the mainboard |
| `V` / `A` | Reset the 3D camera / toggle auto-orbit |
| Arrows (3D) | Nudge the camera |
| `F1` | Help |
| `O` / `F2` | Options |
| `Q` | Quit |

The inspector's **TERM / KILL / STOP / CONT** buttons and the signal menu send
real POSIX signals. Everything else is read-only.

## Screens

| Mainboard |
|---|
| ![Mainboard](docs/mainboard.png) |

| Help | Options |
|---|---|
| ![Help](docs/help.png) | ![Options](docs/options.png) |

| Signals | Filter |
|---|---|
| ![Signals](docs/signal.png) | ![Filter](docs/filter.png) |

| Process tree |
|---|
| ![Tree](docs/tree.png) |

### 3D angles

| Front | Left | Right |
|---|---|---|
| ![Front](docs/mainboard-front.png) | ![Left](docs/mainboard-left.png) | ![Right](docs/mainboard-right.png) |

| Back | Top | Low |
|---|---|---|
| ![Back](docs/mainboard-back.png) | ![Top](docs/mainboard-top.png) | ![Low](docs/mainboard-low.png) |

`docs/mainboard-visible.png` is a capture of a real visible X11 window (under
Xvfb), not the hidden screenshot path. The 3D path clears depth explicitly: a
2D gradient does not clear the depth buffer, and hidden captures use a fresh
offscreen target, so a stale-depth regression only shows up in a real window.

## Build and run

```bash
./scripts/check-toolchain.sh   # pin, check, lint, format, tests, hidden smoke
./test.sh                      # fast gate
./test.sh --full               # + 600-frame hidden smoke
./play.sh                      # build and launch the debug binary
./play.sh --release            # build and launch the release binary
```

The project pins Milk Tea **0.31.1** at
`~/.local/opt/mtc/0.31.1/bin/mtc`. Set `MTC_BIN` to override. The compiler
emits C and links the vendored Raylib, Raygui, and libuv.

Supported platform: **Linux only**. There is no Windows or macOS target.

### Install

```bash
./scripts/install.sh                 # build and install to ~/.local
./scripts/install.sh --uninstall     # remove those files
./scripts/package-release.sh         # write dist/toptea-0.1.0-linux-x86_64.tar.gz
```

The installer copies the release binary to `~/.local/bin/toptea` and adds the
desktop entry and scalable icon. It never calls `sudo`; set `PREFIX` for a
different install root, or use `--skip-build` with an existing
`build/toptea-release` / `TOPTEA_BIN`. The release package includes the binary,
README, changelog, license, desktop entry, and icon, plus a SHA-256 checksum.

## CLI

```text
toptea [options]

  --config PATH       configuration file
  --no-config         do not load the config file
  --theme NAME        start with a theme
  --interval MS       sample interval (250..10000)
  --hidden            start with the window hidden
  --smoke N           run N hidden frames and exit
  --screenshot PATH   write a PNG after --screenshot-frame
  --screenshot-frame N
  -h, --help          show this help
  -V, --version       show the version
```

Headless runs never map a window and print one machine-readable line:

```text
toptea smoke frames=1800 samples=31 procs=628 first_ms=29.3 sample_ms=7.3 slow=0 theme=toptea
```

`first_ms` is the one-time identity pass over every PID, hwmon discovery, and
one slow read; a cold EC path can push it to ~80 ms.  `sample_ms` is the
steady-state maximum; `slow` counts samples over 40 ms.  Slow EC, SMBus, and
NVMe thermal banks are read by a worker thread every second and published as a
mutex-protected scalar snapshot, so they never block the sample path.

## Data sources

| Metric | Source |
|---|---|
| CPU totals / per core | `/proc/stat` |
| CPU model / frequency | `/proc/cpuinfo`, `scaling_cur_freq` fallback |
| CPU temperature | `/sys/class/hwmon/*/temp*_input` + thermal-zone fallback |
| Per-core / DIMM / NVMe / VRM / chipset temperature, fan RPM | `/sys/class/hwmon/*` (`coretemp`, `asusec`, `jc42`, `nvme`) |
| CPU throttle events | `/sys/devices/system/cpu/cpu0/thermal_throttle/package_throttle_count` |
| Memory / swap | `/proc/meminfo` (incl. dirty/writeback) |
| Swap / page / reclaim activity | `/proc/vmstat` |
| DIMM slots / modules | `/run/udev/data/+dmi:id` (udev DMI database) |
| Load / uptime | `/proc/loadavg`, `/proc/uptime` |
| Network | `/proc/net/dev`, `/sys/class/net/*/operstate`, one `ip` call |
| Device interrupt deltas | `/proc/interrupts` |
| Wi-Fi signal | `/proc/net/wireless` |
| Mounts / capacity | `/proc/self/mounts`, `statvfs(3)` |
| Drive model / bus | `/run/udev/data/b<major>:<minor>` (USB vs internal) |
| Disk I/O / IOPS / queue / await | `/proc/diskstats` |
| NVMe link generation / width | `/sys/bus/pci/devices/*/current_link_*` |
| Processes | `/proc/<pid>/{stat,status,comm,cmdline}` |
| Users | `/etc/passwd` |
| Battery | `/sys/class/power_supply/BAT*/` |
| NVIDIA GPU | `nvidia-smi -lms 1000` (streamed; utilization, memory, clocks, power, fan, encoder/decoder, PCIe link, P-state, throttle reasons) |
| NVIDIA GPU clients | `nvidia-smi --query-compute-apps` (separate 5 s hover stream) |
| AMD GPU | `/sys/class/drm/card*/device/` |

## Architecture

```
/proc + /sys + statvfs + nvidia-smi stream
                    │
            data/ parsers and sampler
                    │
        Snapshot + fixed-size histories
                    │
        view state (selection, filter)
                    │
            ui/ immediate-mode frame
                    │
        Raylib + Raygui + Inter TTF
```

- `src/data/` parses and samples. It imports no UI module.
- `src/ui/` draws from immutable snapshots. It reads `/proc` only through the
  snapshot, and handles pointer input where the hit rectangles live.
- `src/app.mt` owns the clock, input edges, overlays, and screenshot/exit.
- `src/c/linux.mt` is the whole raw ABI surface: `statvfs`, `kill`,
  `getpagesize`, `sysconf`, `open`, `pread`, `close`.

Process identity strings are cached per PID; a steady-state sample rereads only
`/proc/<pid>/stat` with a fixed buffer (no libuv, no heap allocation per PID).
That is why the steady-state sample is 4–10 ms typical; a busy host can
occasionally push one wall-clock sample to ~25 ms, but the 40 ms smoke gate
still passes.

## Repository layout

| Path | Purpose |
|---|---|
| `src/main.mt` | CLI, window flags, `std.app` entry |
| `src/app.mt` | Sampling clock, input edges, layout, overlays, screenshot, exit |
| `src/view.mt` | Selection, scroll, filter, sort, overlay, inspector cache |
| `src/config.mt` | `key=value` persistence with unknown-key preservation |
| `src/history.mt` | Fixed-capacity float history |
| `src/format.mt` | Bytes, rates, durations, percentages, temperatures |
| `src/sys.mt` | `statvfs`, `kill`, page size, clock ticks, fast file read |
| `src/c/linux.mt` | The entire raw Linux ABI surface |
| `src/data/` | `/proc` and `/sys` parsers, DIMM inventory, drive grouping, the snapshot |
| `src/data/dimm.mt` | DIMM slots/modules from the udev DMI record; no root |
| `src/data/sensors.mt` | Cached hwmon temperatures/fans, CPU throttle counters, NVMe link state |
| `src/data/irq.mt` | Per-device and per-core interrupt deltas |
| `src/data/wireless.mt` | Wi-Fi link quality from `/proc/net/wireless` |
| `src/ui/` | Theme, fonts, layout, cards, process table, chrome, draw helpers |
| `src/ui/board.mt` | The 3D mainboard scene, camera, packets, HUD, hover |
| `tests/` | 13 files / 63 tests: parsers, DIMM inventory, sensors, interrupts, wireless, drive classification, disk/network activity, GPU telemetry and clients, format, history, proc, theme, config, board math, real `/proc` |
| `design/toptea.md` | Parity matrix, architecture, visual and data design |
| `design/feasibility.md` | Feasibility report, Milk Tea findings, gaps, effort |
| `design/mainboard-activity.md` | Board activity sources, animation mapping, roadmap |
| `scripts/check-toolchain.sh` | Pin, check, lint, format, tests, hidden smoke |
| `scripts/install.sh` | User-level binary, desktop entry, and icon install |
| `scripts/package-release.sh` | Release tarball and SHA-256 checksum |
| `packaging/` | Desktop entry and scalable application icon |
| `scripts/ui-tour.sh` | Hidden screenshots and two 1,800-frame soaks |
| `scripts/board-angles.sh` | Six-angle 3D screenshots for QA and docs |
| `test.sh` / `play.sh` | Fast gate / build and launch |
| `toolchain.env` | Pinned Milk Tea 0.31.1 |
| `LICENSE` | MIT license |
| `CONTRIBUTING.md` / `SECURITY.md` | Contribution rules and vulnerability reporting |
| `CHANGELOG.md` | User-visible release history |
| `.github/workflows/ci.yml` | Arch-container checks and X11 UI tour |

## Themes

TopTea reads the same theme files as btop and bpytop:

```ini
theme[main_bg]="#121212"
theme[main_fg]="#f5f5f5"
theme[title]="#f5f5f5"
theme[hi_fg]="#37d2cf"
...
```

Search order:

1. `$XDG_CONFIG_HOME/toptea/themes` / `~/.config/toptea/themes`
2. `$XDG_CONFIG_HOME/btop/themes` / `~/.config/btop/themes`
3. `/usr/local/share/btop/themes`
4. `/usr/share/btop/themes`

The built-in **toptea** theme is always present. Theme selection is persisted in
`~/.config/toptea/toptea.conf`; unknown keys are preserved on save. The options
panel (`O`) changes the theme, sample interval, history window, tree, inspector,
mainboard, and pause state live. The window size is saved on a normal
interactive exit and restored on the next launch (clamped to the 1100×700
minimum).

## Tests and UI tour

```bash
mtc test tests
./scripts/check-toolchain.sh
./scripts/ui-tour.sh /tmp/toptea-ui-tour
./scripts/board-angles.sh /tmp/toptea-angles
TOPTEA_DOCS=1 ./scripts/ui-tour.sh /tmp/toptea-ui-tour
```

Thirteen test files cover synthetic `/proc` fixtures, DIMM inventory and drive
classification, disk/network activity deltas, memory swap/reclaim counters,
sensor label/index math and live hwmon discovery, NVIDIA telemetry CSV
(including `[N/A]` sentinels and PCIe/P-state fields), interrupt and wireless
parsing, number formatting, history ring behaviour, sorting/filtering/tree
rows, btop theme parsing, config round trips, 3D packet/path/lane math, and a
real two-sample `/proc` integration run.

The UI tour is hidden-window only. It captures main, mainboard, help, options,
signal, filter, and tree screens; then runs a 1,800-frame dashboard soak and a
1,800-frame 3D soak, failing if a steady-state sample exceeds the 40 ms budget.
`scripts/board-angles.sh` captures the 3D board from the front, left, right,
back, top, and low angles. `TOPTEA_DOCS=1` refreshes the images under `docs/`.

## Measured

On a 16-thread development desktop with 32 GiB RAM and a discrete NVIDIA GPU
(release build):

| Metric | Value |
|---|---|
| Steady-state sample, ~630 processes | **4.5–7.6 ms** typical; 25 ms worst observed under host load |
| First sample (identity + hwmon discovery + one slow read) | 29–80 ms |
| Hidden frame rate | 400–600 fps dashboard, 160–670 fps mainboard |
| Release binary | 2.5 MB |
| RSS | ~285–300 MB (Raylib/Mesa/driver baseline; PeekTea measures 289 MB) |
| Tests | 13 files, 63 tests, 0 failures |

## Status

- [x] CPU / per-core / frequency / temperature / load
- [x] Memory + swap
- [x] Network graphs + totals + interface cycling
- [x] Disks + per-mount I/O
- [x] Process table, sort, filter, tree, inspector, signals, pause
- [x] 3D mainboard: CPU, GPU, DIMM and drive scene, packets, hover
- [x] Battery + NVIDIA streaming + AMD sysfs
- [x] GPU die: aggregate SM lanes, VRAM activity, NVENC/NVDEC, power, real fan
- [x] Real DIMM slots and internal/external drive cages with fill
- [x] Per-drive hover: model, partitions/mounts, NVMe temperature, live I/O
- [x] Real fan RPM, per-core/DIMM/NVMe/VRM/chipset thermal tint, throttle flash
- [x] GPU PCIe/P-state/throttle, per-client hover, NVMe link state,
  swap/writeback pulses
- [x] Audio/per-core interrupt sparks and a real Wi-Fi card with signal bars
- [x] btop theme import, options panel, config, saved window geometry
- [x] User-level install script, desktop entry, icon
- [x] Hidden-window tour, screenshots, soak (Wayland and X11)
- [ ] Manual daily-driver pass on a real desktop
- [ ] AMD GPU verification on real hardware
- [ ] Process presets and saved layouts
- [ ] Mouse-drag column resizing

TopTea is a first-party Milk Tea dogfooding project. Language and library gaps
found while building it are reported and fixed upstream where sensible; the
compiler emits all C. The open findings are in
[`design/feasibility.md`](design/feasibility.md).

## Contributing

Read [`CONTRIBUTING.md`](CONTRIBUTING.md) before changing the data/UI boundary,
the process sampler, the GPU streams, or the 3D board. Security reports follow
[`SECURITY.md`](SECURITY.md). Release history is in
[`CHANGELOG.md`](CHANGELOG.md).

## License

TopTea is released under the [MIT License](LICENSE).
