# MTop — a native Linux system monitor in Milk Tea

**Status:** design + v0.1 implementation
**Stack:** Milk Tea 0.29.9 → C → Raylib + Raygui, Linux only
**Reference:** btop++ (aristocratos/btop) studied at the `main` branch

## 1. Product statement

MTop is a fast, native, keyboard-and-mouse system monitor for Linux. It shows
the same truth btop shows — CPU, memory, disks, network, processes, battery,
GPU — but in a real GPU-rendered window instead of a terminal cell grid.

The design rule is:

> Every btop feature that changes a decision must be present. Everything that
> only exists because btop is a TUI should become better in a GUI.

That means parity on data and process control, and deliberately better on
typography, graph resolution, pointer interaction, theming, and layout under
resize.

## 2. Feature parity

| btop feature | MTop v0.1 | Notes |
|---|---|---|
| Total CPU graph | Yes | 120 s history, gradient area, hover readout |
| Per-core usage | Yes | Responsive heat grid, max/avg labels |
| CPU model, frequency | Yes | `/proc/cpuinfo`, `/sys/.../cpufreq` |
| CPU temperature | Yes | hwmon `coretemp`/`k10temp`/`zenpower`, thermal-zone fallback |
| Load average, uptime | Yes | `/proc/loadavg`, `/proc/uptime` |
| Memory + swap | Yes | used/available/cached/free, swap meters |
| Disk capacity | Yes | real mounts only, statvfs |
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
| Config persistence | Yes | `~/.config/mtop/mtop.conf` |
| Battery meter | Yes | `/sys/class/power_supply` |
| GPU card (optional) | Yes | NVIDIA `nvidia-smi` cache; AMD sysfs |
| Presets | Deferred | one clean default layout first |
| Logs/update check | Out of scope | not a monitor decision |

## 3. Why this is a good Milk Tea project

MTop is a first-party dogfooding project like Veil, Pearl, and Silent Contact.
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
| ABI | `c/statvfs.mt`, `c/posix.mt` | tiny, Linux-only, no policy |
| Parsing | `data/*.mt` | pure functions over `str`; testable |
| Sampling | `data/sample.mt`, `data/proc.mt` | owns PIDs and histories; no drawing |
| Model | `app.mt`, `config.mt`, `history.mt` | input edges, selection, settings |
| UI | `ui/*.mt` | immutable snapshot in, pixels out |
| Shell | `main.mt` | CLI, window flags, exit |

A UI module never reads `/proc`. A parser never opens a window.

### 4.1 Sampling model

- Default sample interval: **1 s** (configurable 250 ms–10 s).
- Default graph window: **60 s** (configurable 30–900 s).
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
| CPU frequency | `/sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq` |
| CPU temperature | `/sys/class/hwmon/*/temp*_input` + `name` |
| Memory / swap | `/proc/meminfo` |
| Load / uptime | `/proc/loadavg`, `/proc/uptime` |
| Network | `/proc/net/dev` |
| Disk capacity | `/proc/self/mounts` + `statvfs(3)` |
| Disk I/O | `/proc/diskstats` |
| Processes | `/proc/<pid>/{stat,status,comm,cmdline}` |
| Users | `/etc/passwd` |
| Battery | `/sys/class/power_supply/BAT*/` |
| OS / kernel | `/etc/os-release`, `/proc/sys/kernel/osrelease` |
| NVIDIA GPU | `nvidia-smi --query-gpu=...` every 5 s |
| AMD GPU | `/sys/class/drm/card*/device/` + hwmon |

## 5. Visual design

### 5.1 Layout (1600×1000 default)

```
┌ header ───────────────────────────────────────────────────────────────┐
│ MTOP  hostname · Arch Linux · kernel     CPU 62°C  BAT 84%   14:32:07 │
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

At narrow widths the grid collapses: CPU and memory stack, net/disk become a
row, and the process inspector moves below the table. The minimum usable size
is 960×640.

### 5.2 Materials

- Deep green-black canvas, slightly lifted cards, 1 px borders.
- A signature "milk tea" palette: matcha green, roasted amber, rose, cream.
- Numeric readouts in Inter SemiBold; labels in Inter Regular; commands in
  Inter Regular. All text is a real TTF atlas, not the Raygui bitmap font.
- Graphs are 1 px sample columns with a soft vertical gradient and a brighter
  leading edge. No braille, no terminal cell quantization: one sample per pixel
  column.
- Core heat uses green → amber → rose interpolation, never a flat rainbow.

### 5.3 Pixel rules

- All rectangles and text origins land on integer pixels.
- Font atlas sizes are exact draw sizes where possible (16 and 24).
- No fractional scaling of the UI; only the font atlas may be sampled.
- One accent per card, used for the title, the leading graph edge, and the
  selected row, so the eye can navigate the grid.

## 6. Interaction

| Input | Action |
|---|---|
| Mouse wheel over process table | Scroll |
| Click process row | Select + inspector |
| Click column header | Sort by that column; second click reverses |
| Double-click process row | Toggle details focus |
| `Up` / `Down` | Move selection |
| `Page Up` / `Page Down` | Move one screen |
| `Home` / `End` | First / last process |
| `S` | Cycle sort column |
| `R` | Reverse sort |
| `T` | Toggle process tree |
| `Space` | Pause/resume process list |
| `/` or `F` | Focus filter |
| `Esc` | Cancel filter, close overlay, or quit |
| `K` | Open signal menu for selected PID |
| `N` | Cycle network interface |
| `F1` / `?` | Help |
| `O` / `F2` | Options |
| `Q` | Quit |
| Window close | Quit |

Raygui handles the filter text field, option widgets, and buttons. Custom hit
rectangles handle table rows and headers so selection stays exact.

## 7. Themes and config

### 7.1 btop theme import

MTop parses the same `theme[key]="#RRGGBB"` files btop and bpytop use. It
searches:

1. `$XDG_CONFIG_HOME/btop/themes`
2. `$HOME/.config/btop/themes`
3. `/usr/share/btop/themes`
4. `/usr/local/share/btop/themes`
5. `$XDG_CONFIG_HOME/mtop/themes`
6. `$HOME/.config/mtop/themes`

Known keys map onto the MTop palette; unknown keys are ignored. This makes
every btop theme a drop-in MTop theme. MTop also ships four built-ins: `mtop`,
`nord`, `gruvbox`, `tokyo-night`.

### 7.2 Config

Plain `key=value` at `$XDG_CONFIG_HOME/mtop/mtop.conf`:

```ini
theme=mtop
interval_ms=1000
graph_seconds=120
proc_tree=false
proc_sort=cpu
proc_reverse=false
proc_paused=false
show_details=true
```

Unknown keys are preserved on save so a newer build does not erase settings.

## 8. Performance budget

| Budget | Target |
|---|---|
| Frame | ≤ 2 ms CPU at 1600×1000, 60 fps |
| Sample | ≤ 12 ms with 400 processes |
| Memory | app delta small; Raylib/Mesa baseline dominates RSS |
| Binary | ≤ 12 MB debug, ≤ 4 MB release |

The sampler caches per-PID strings, rereads only `stat` for known processes,
and uses fixed ring buffers. If sampling ever exceeds the budget, the next step
is a worker thread (`std.thread` + double-buffered snapshot), not a faster
parser that hides the stall.

## 9. Testing

- `tests/parse_test.mt` — synthetic `/proc/stat`, `/proc/meminfo`,
  `/proc/net/dev`, `/proc/diskstats`, and `/proc/<pid>/stat` fixtures.
- `tests/format_test.mt` — bytes, rates, durations, temperatures, percentages.
- `tests/theme_test.mt` — btop theme parsing, hex colors, fallback.
- `tests/config_test.mt` — defaults, unknown-key preservation, round trip.
- `tests/history_test.mt` — ring-buffer ordering and min/max.
- `tests/proc_test.mt` — CPU% math, sorting, tree flattening, filter match.
- `scripts/ui-tour.sh` — hidden-window screenshots and a 900-frame soak.
- The smoke line is machine-readable:

```
mtop smoke frames=1800 samples=31 procs=576 first_ms=17.6 sample_ms=4.3 slow=0 theme=mtop
```

The gate fails on a missing smoke line, a steady-state sample over 40 ms, or a
leaked process entry across a soak.

## 10. Feasibility

**Verdict: high.** Every required data source is a stable Linux interface.
Milk Tea already supplies the hard pieces used by Veil and Pearl: Raylib,
Raygui, TTF atlases, `std.fs`, `std.app`, `std.vec`, `std.map`, `std.time`,
`std.process`, real tests, and C FFI. The only new ABI surface is two small
functions (`statvfs`, `kill`), both proven in a probe before this design.

Risks, in order:

1. **Process-table cost.** 300–500 PIDs at 1 Hz can allocate heavily if every
   string is reread. Mitigation: per-PID cache and `stat`-only refresh.
2. **GPU breadth.** NVIDIA uses a 5 s `nvidia-smi` cache; AMD uses sysfs.
   Neither is required for v0.1 to be useful; the card hides cleanly.
3. **Font atlas coverage.** Process names can contain arbitrary UTF-8.
   Inter plus a DejaVu fallback covers ordinary desktop processes; invalid
   names are shown lossily rather than aborting a refresh.
4. **Theme drift.** btop's theme key set can grow. Unknown keys are ignored and
   a missing key falls back to the built-in palette.
5. **Wayland window control.** Same limitation as Veil: the compositor owns
   placement. MTop does not persist position, only size.

The project deliberately does not promise btop's presets, logging, or update
check in v0.1. Those are not monitor decisions; the parity table is explicit.

## 11. Milestones

- [x] Design, parity matrix, and FFI probes
- [x] Scaffold, pinned toolchain, gate, scripts
- [x] Parsers for CPU, memory, net, disk, process, system, battery, GPU
- [x] Fixed-history model and sampling loop
- [x] UI shell, cards, graphs, process table, inspector
- [x] Filter, sort, tree, pause, signals, help, options
- [x] btop theme import and config persistence
- [x] Hidden-window screenshots and soak
- [x] Feasibility report
- [ ] Manual daily-driver pass on a real desktop
- [ ] Worker-thread sampler if the 12 ms budget is exceeded
