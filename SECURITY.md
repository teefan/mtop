# Security policy

TopTea is a system monitor. It reads `/proc`, `/sys`, udev data, `/etc/passwd`,
and user configuration/theme files. It has no network code, telemetry, or
background service. The only writes are the user's `toptea.conf` and theme/config
files; the only process control is the explicit TERM / KILL / STOP / CONT action
for the selected PID.

## Reporting a vulnerability

Use GitHub's private vulnerability reporting on this repository
(**Security -> Report a vulnerability**) for anything that could:

- execute a command or open a path from untrusted config, theme, or process
  data;
- send a signal to a PID other than the explicitly selected process;
- write outside the documented config/theme locations;
- crash or corrupt state through a malformed `/proc`/`/sys` record, config
  value, or terminal input in a way that can be used for privilege escalation;
- expose local data over the network.

Please do not open a public issue for those reports first.

Viewing process names, command lines, users, mounts, sensor data, and GPU
telemetry is the intended function of the monitor. Sending a signal is
intentional after the user opens the signal menu or presses the documented
control. Those are documented behavior, not vulnerabilities.

## Scope

The supported build is the pinned Milk Tea toolchain in
[`toolchain.env`](toolchain.env). Reports that reproduce only on a different
compiler or a modified `std/` are still useful, but say so.
