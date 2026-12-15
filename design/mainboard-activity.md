# Mainboard activity and animation data

**Status:** design + tier 1 + tier 2 + tier 3 implementation
**Scope:** what the 3D board can animate from real Linux telemetry, and how
**Related:** [`toptea.md`](toptea.md), [`feasibility.md`](feasibility.md), `AGENTS.md`

## 1. Why this exists

The board already has the right geometry, but several components still animate
from aggregate rates or fixed sines:

| Component | Current driver |
|---|---|
| CPU dies | logical-core utilization plus `sin(clock)` breathing |
| CPU / chipset fans | `snapshot.cpu.temp_c` only |
| DIMM packages | system-wide used ratio plus a fixed pulse |
| M.2 sticks | one aggregate disk read+write rate for both slots |
| SATA / USB cages | connected state plus a fixed blink |
| RJ45 LEDs | link state plus a fixed 8 Hz blink |
| Packet orbs | aggregate bytes/s only |
| VRM, audio island, CMOS | static |

The goal is to make activity **causal and per-component** without inventing
data. A sensor that is absent hides; a schematic aggregate is labelled as such.

## 2. Rules

1. **Real data only.** No fake per-SM, per-package VRAM, or per-DIMM bandwidth.
2. **No privileged reads.** RAPL energy and SATA/USB SMART are root-only; they
   stay out.
3. **No UI file I/O.** `src/ui/` draws from the immutable `Snapshot`. All reads
   live in `src/data/`.
4. **Cheap and cached.** Reuse files TopTea already reads. Cache sysfs paths at
   discovery time; use fixed buffers for per-sample sensor reads.
5. **Non-blocking.** Never spawn a process on the frame path. The NVIDIA
   telemetry and client streams are long-lived children; their stdout is read
   non-blocking, and no other process is spawned per frame.
6. **Graceful absence.** Missing hwmon labels, a missing battery, an AMD card,
   or a virtual interface must not break the board.
7. **Visual scaling is explicit.** Fan RPM and packet counts are scaled for
   legibility; hover shows the measured value, not the animation rate.

## 3. Signal catalog

### Tier 1 — same file or one cheap read, implemented here

| Signal | Source | Cost | Board use |
|---|---|---|---|
| Read/write IOPS | `/proc/diskstats` fields 0 and 4 | same read | Drive LED blink rate |
| Queue depth | field 8 (in flight) | same read | Small queue marks above a cage |
| Busy percentage | field 9 (`io_ticks`) delta | same read | Cage activity brightness |
| Average await | field 10 (weighted ms) delta / completed ops | same read | LED color (green/amber/rose) |
| Per-device rates | fields 2 and 6, as today | same read | Orb speed and size |
| Packet rate | `/proc/net/dev` packet fields | same read | LED blink rate, orb spawn rate |
| Errors / drops | `/proc/net/dev` error and drop fields | same read | Red port blip, hover health |
| Link speed | `/sys/class/net/*/speed` | one tiny read per iface | `LAN 1G` label and hover |
| Average packet size | bytes/s ÷ packets/s | free | Orb size |
| Average I/O size | bytes/s ÷ IOPS | free | Orb size |

### Tier 2 — cached hwmon inventory (implemented)

| Signal | Source on this machine | Board use |
|---|---|---|
| CPU package / per-core temperature | `coretemp` 53–89 °C | Die heat blend, package tint |
| CPU fan RPM | labelled `asusec CPU_Opt` 1.2–1.8k RPM | Tower fan spin, hover RPM |
| Chipset temperature | `asusec Chipset` 67–75 °C | Chipset heatsink/fan |
| VRM temperature | `asusec VRM` 42–46 °C | VRM heatsink tint |
| DIMM temperature | four `jc42` at 43–55 °C | Per-module tint; sensor order caveat |
| NVMe temperature | `nvme` composite | M.2 tint; per-drive hover |
| CPU throttling | `thermal_throttle/*_count` | Package warning flash |

A worker thread owns the slow banks (EC, SMBus, NVMe) and publishes a scalar
snapshot under a mutex every second; the sample path only copies that snapshot.
The unlabelled `nct6798` fan and PWM banks are skipped: a traced read reached
133 ms, and the maximum of seven unlabelled headers is not a CPU fan.

### Tier 3 — implemented

| Signal | Source | Board use |
|---|---|---|
| Per-device interrupt deltas | `/proc/interrupts` | Audio island, Wi-Fi, per-core IRQ sparks |
| Swap / writeback / reclaim | `/proc/vmstat`, meminfo `Dirty`/`Writeback` | DIMM ↔ disk causal packets |
| Wi-Fi signal | `/proc/net/wireless` | Wi-Fi card / antenna bars |
| GPU PCIe link | `nvidia-smi` link fields | Lane count and generation |
| GPU P-state / clocks / throttle | `nvidia-smi` extra fields | Clock shimmer, hover, warning |
| GPU clients | `nvidia-smi --query-compute-apps -lms 5000` | Hover: client count and VRAM |
| NVMe PCIe link | `/sys/bus/pci/devices/*/current_link_*` | M.2 lane bar and hover |

Interrupts only classify device lines (`snd_hda_intel`, `iwlwifi`, `nvidia`,
`nvme`, `xhci_hcd`, wired network); timer and IPI lines are ignored.  The Wi-Fi
card is hidden when `/proc/net/wireless` has no interface.  Swap and writeback
pulses are unit-tested but this machine has no active swap to exercise them.
GPU clients are a separate five-second stream because `nvidia-smi` accepts only
one `--query-*` switch; the hover shows count and total VRAM, not process names.

## 4. Tier 1 data model

### `src/data/disk.mt`

`DeviceIo` gains raw and measured fields:

- raw: `read_ops`, `write_ops`, `in_flight`, `io_ticks_ms`, `weighted_ms`
- measured: `read_rate`, `write_rate`, `read_iops`, `write_iops`,
  `busy_percent`, `await_ms`
- previous counters for the deltas

A pure `parse_diskstat_line(line)` keeps the parser testable. A public
`consume_diskstats_text(text, elapsed)` accepts a synthetic fixture. Normal
refresh calls it after reading `/proc/diskstats` once.

A read-only `DeviceActivity` value is exposed by
`activity_for(disks, name)`, so the board never reaches into storage internals.
`DiskState` also holds aggregate `read_iops` / `write_iops` for the global disk
packet stream.

### `src/data/net.mt`

`NetIface` gains:

- cumulative `rx_packets`, `tx_packets`, `rx_errors`, `tx_errors`,
  `rx_dropped`, `tx_dropped`
- measured `rx_pps`, `tx_pps`
- per-sample `rx_error_delta`, `tx_error_delta`, `rx_drop_delta`,
  `tx_drop_delta`
- `link_speed_mbps` (`-1` when unknown: Wi-Fi and virtual interfaces)

The `/proc/net/dev` parser keeps the existing byte fields and captures the
packet/error/drop fields. Deltas use the elapsed sample interval and tolerate
counter resets.

### `src/data/sensors.mt` (tier 2)

`Sensors` discovers hwmon paths and labels once, then reads cached paths
through fixed stack buffers.  It stores package/core/dimm/nvme/board
temperatures in Celsius, fan RPM raw, and the package throttle counter.

- `coretemp` labels map physical cores; `topology/core_id` maps them to logical
  CPUs so SMT siblings share a sensor.
- `asusec` supplies Chipset, VRM, and the labelled CPU fan.
- `jc42` supplies the DIMM sensors in discovery order.
- `nvme` supplies the composite temperature per controller.
- `thermal_throttle/package_throttle_count` supplies the per-sample delta.

The slow banks (EC, SMBus, NVMe) live in a `SlowContext`.  A worker thread reads
them every second and publishes a `SlowData` scalar snapshot under a mutex; the
main `Sensors.refresh` only copies that snapshot.  The first refresh still does
discovery and one synchronous slow read so the board has values immediately.
Core temperatures and throttle deltas stay per-sample.  A live test asserts
sensor values are in a 0–200 °C range, which catches a millidegree regression.

### Memory, interrupt, and wireless data (tier 3)

`src/data/mem.mt` now keeps `Dirty`/`Writeback` bytes and computes swap-in/out
bytes/s, page-in/out counters/s, and reclaim pages/s from `/proc/vmstat`.
`src/data/irq.mt` classifies device lines from `/proc/interrupts` into audio,
Wi-Fi, GPU, NVMe, wired network, and USB, and stores per-core deltas.
`src/data/wireless.mt` parses the interface, link quality, level, and noise from
`/proc/net/wireless`.

### GPU and NVMe link (tier 3)

The NVIDIA CSV now has 25 fields: the original 13 plus P-state, current/max
PCIe generation and width, instant power, max graphics/memory clocks, and four
clock-throttle reasons.  `parse_nvidia_line` rejects a short line, keeps `[N/A]`
sentinels, and treats only `Active` as a throttle bit.

A second `nvidia-smi --query-compute-apps=pid,used_memory -lms 5000` stream
feeds the hover.  Each batch repeats the full client list, so the parser starts
a new batch on a repeated first PID, a descending PID, or a gap over four
seconds.  A batch older than 15 seconds is cleared.  The stream does not affect
the card animation.

`src/data/sensors.mt` reads the NVMe controller's PCI
`current_link_speed`/`current_link_width` at discovery and stores generation
and width per controller.  The M.2 hover shows `x4 g3`; the lane bar is
schematic, the count and generation color are real.

## 5. Board mapping

### Drive cages

- LED blink frequency follows `read_iops + write_iops`.
- LED color follows `await_ms`: green below 5 ms, amber below 20 ms, rose above.
- Up to four small marks above a cage show `in_flight`.
- Capacity fill remains the existing `used / total` gauge.
- Empty bays stay dark; a connected drive with no counters keeps a dim LED.
- M.2 sticks use their own drive activity, not the aggregate disk rate.
- Hovering a specific M.2/SATA/USB drive shows its model, name/kind, used/total,
  partition and mount counts, NVMe temperature, and live I/O.  Hovering the cage
  but not a drive keeps the aggregate kind summary.

### Network

- RX and TX LEDs blink from packet rates, not a fixed sine.
- A drop/error delta adds a red blip at the port.
- Packet spawn level is `max(byte level, packet level)`.
- Orb size follows average packet size; disk orb size follows average I/O size.
- The LAN label includes the known link speed (`LAN 1G`, `WLAN` for a wireless
  interface).
- Hover shows link speed, packet rates, and cumulative drops.

### Thermal and fans

- CPU die heat blends utilization with the mapped per-core temperature; the
  package lid follows the package sensor.  A throttle delta draws a red package
  outline until the next sample.
- DIMM PCBs and their top accent follow the `jc42` temperatures; the hover
  reports the sensor range and slot/module summary.
- M.2 PCBs follow the composite NVMe temperature; hover appends it to the
  IOPS/queue/await line.
- The chipset heatsink/fan and VRM heatsinks follow their own `asusec`
  temperatures instead of the CPU sensor.
- The tower fan uses measured labelled CPU RPM, visually scaled; a board with
  no labelled fan falls back to the CPU temperature curve.
- CPU hover adds `fan N RPM · core max N °C`; chipset hover adds
  `chipset N °C · VRM N °C · fan N RPM`.

### GPU link and throttle

- A 16-lane strip on the GPU card front edge lights `pcie_width` lanes in the
  generation color; generation 3 and newer are green, older links cyan.
- The SM-lane shimmer speed follows `sm_clock / max_graphics_clock`.
- A red card outline appears when power or thermal throttling is active; idle
  is not a warning.  Hover adds `300/2205 MHz · x16 g1 · P8`, and a third line
  `clients N · X GiB VRAM` when the compute-app stream has a current batch.

### Memory causality

- Swap-out pulses run DIMM → PCH → M.2 in amber; swap-in runs the reverse path
  in green; writeback/reclaim runs DIMM → M.2 in rose.
- The DDR4 hover has a third line: `swap ↓ … ↑ … · dirty … MiB · scan …/s`.
- The swap path is orthogonal and tested alongside the network and disk paths.

### Interrupts and Wi-Fi

- Per-core device-IRQ deltas brighten the CPU die; the audio island LED pulses
  from `snd_hda_intel` deltas.
- A real Wi-Fi card appears only when `/proc/net/wireless` has an interface:
  two antennas, five signal bars, an iwlwifi activity LED, and hover.
- The card is a schematic M.2 E-key device; the signal bars and activity are
  real.

### Pulse pool

`Pulse` gains a `size`; the pool grows to 48 and each kind spawns at most two
pulses per update so the seven network, disk, swap, and writeback sources share
it.  GPU-client accounting is not a pulse source and remains deferred.

## 6. Honesty boundaries

- `await` is kernel weighted time divided by completed operations; it is an
  average, not a percentile.
- `busy_percent` comes from `io_ticks`, which counts time with I/O in flight.
- Average I/O size is derived; flash and controller behavior still dominate.
- Packet rate is not throughput; the orb size uses bytes per packet.
- Link speed is the negotiated rate, not current utilization.
- A virtual interface such as `CloudflareWARP` has no link speed; it hides.
- Tier 2 DIMM sensor order is not standardized; label it as sensor order or
  aggregate it rather than claiming a slot mapping.
- hwmon temperature inputs are millidegrees Celsius; fan inputs are RPM.  The
  two must not share a scaling path.
- EC, SMBus, and NVMe thermal reads can block for 50–80 ms.  They run on a
  worker thread and never block the main sample; the first sample still pays
  discovery and one synchronous slow read.
- The unlabelled nct6798 fan/PWM banks are skipped rather than presented as a
  CPU fan.  NVMe uses the composite sensor, not the controller hotspot.
- Interrupt sparks classify by device name and ignore timer/IPI lines; they are
  device work, not scheduler load.  A renamed driver line simply stops glowing.
- Wi-Fi signal is not bitrate.  Reading bitrate would need an `iw` child, so the
  card shows level, quality, and iwlwifi IRQ activity only.
- Swap/writeback pulses are unit-tested but this machine has no active swap to
  exercise them visually.  Page-in/out counters are used as activity levels,
  not displayed as bytes because the kernel unit is not guaranteed.
- GPU per-client accounting is deferred; it needs a second slow process and
  would be hover-only.  NVMe link state is read at discovery, not refreshed.

## 7. Acceptance criteria for tiers 1–3

- `./test.sh` passes; parser, activity, sensor, interrupt, wireless, and GPU
  mapping tests cover the added fields, including a live 0–200 °C range check.
- `./test.sh --full --release` reaches the smoke line with `slow=0`.
- The 3D mainboard at 1600×1000 shows per-drive LED/queue behavior, packet-rate
  LEDs, average-size orbs, thermal tint, measured fan RPM, GPU PCIe/P-state,
  swap/writeback pulses, audio/per-core IRQ sparks, the Wi-Fi card, and NVMe
  link bars; a hidden screenshot is inspected.
- 1280×800 and 1100×700 captures show no new overlap; the header is unchanged.
- No new file I/O in `src/ui/`; no frame-path process spawn.
- Hover text stays inside its panel and reports the new values.
- Steady-state sample time stays comfortably below the 40 ms smoke ceiling.
  The first sample may be higher because it pays the one-time hwmon/EC
  discovery and first slow read; later slow reads run on the worker thread.

## 8. Tier 1–3 evidence

- `./test.sh --full --release`: 13 files / 63 tests, `sample_ms=5.91`,
  `slow=0`; the first sample is 29 ms in the warm case, up to ~80 ms when the
  EC path is cold.
- Final UI-tour soaks: dashboard 9.43 ms (Wayland) / 12.27 ms (X11),
  mainboard 7.48 ms / 6.84 ms; all `slow=0`.
- GPU hover capture: `clients 4 · 8.17 GiB VRAM` fits the panel.
- Per-drive captures: M.2 model/temp/IOPS, SATA model/parts/mounts/IOPS, USB
  model/parts all fit their panels.
- A live I/O capture at 1600×1000 showed per-drive LEDs, queue marks, packet
  orbs, the Wi-Fi card with signal bars, and the `LAN 1G` label.
- Xvfb hover captures: CPU `fan 1814 RPM · core max 81 °C`, DDR4
  `4/4 slots · 4×8 GiB · DDR4-3200 · 52-55 °C` plus
  `swap ↓0 B/s ↑0 B/s · dirty 2 MiB · scan 0/s`, M.2 `… · 58 °C · x4 g3`,
  CHIPSET `75 °C · VRM 46 °C · fan 1814 RPM`, GPU
  `300/2205 MHz · 32/180 W · fan 56% · x16 g1 · P8`, and WIFI
  `wlp5s0 · -36 dBm · quality 70 · iwlwifi 2/s`.
- A hover pass caught the millidegree bug (86000 °C); `read_celsius` now scales
  hwmon temperature inputs, and the live sensor test asserts 0–200 °C.
- 1280×800 and 1100×700 board captures showed no new overlap. The existing
  1100×700 dashboard inspector/footer crowding is unchanged and remains a
  known compact-layout gap.

## 9. Follow-ups

1. Revisit the 48-slot pulse budget if swap/disk/network activity saturates it;
   per-kind quotas may need a token bucket rather than a fixed spawn cap.
2. Hardware QA for AMD GPUs, laptops, and X11; Wi-Fi and audio only appear when
   the hardware is present.
3. Tune the worker cadence if the slow EC/NVMe reads contend with foreground
   work; one second is the current trade-off.
