# Changelog

## 0.1.0 — 2026-12-13

Initial public release.

- CPU totals, per-core heat, frequency, temperature, load, and a fixed history
  window.
- Memory, swap, dirty/writeback, swap activity, page and reclaim counters.
- Network rates, packet/error/drop activity, link speed, and interface cycling.
- Disks and mounts with capacity, per-device I/O rates, IOPS, queue depth,
  busy percentage, await, and internal/external/USB classification.
- Process table with sort, filter, tree, inspector, pause, and explicit POSIX
  signal controls.
- Battery, NVIDIA streaming telemetry (utilization, VRAM, clocks, power, fan,
  encoder/decoder, PCIe link, P-state, throttle reasons, compute clients), and
  AMD sysfs telemetry.
- 3D virtual mainboard with real per-component activity, thermal tint, fan RPM,
  memory/disk/network pulses, interrupts, Wi-Fi, NVMe link state, and per-drive
  hover detail.
- btop theme import, options panel, persisted window geometry, user-level
  install script, desktop entry, and scalable icon.
- 13 test files / 63 in-language tests; hidden-window UI tour and 1,800-frame
  dashboard/mainboard soaks.
