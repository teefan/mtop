# Contributing to TopTea

Thanks for helping. TopTea is a Linux system monitor written in Milk Tea, a
compiler that emits C. The monitor is read-only by default: it reads `/proc`,
`/sys`, udev data, and configuration files, and writes only its own config.
The TERM / KILL / STOP / CONT controls send real POSIX signals, but only after
an explicit user action.

## Before you start

- Read [`README.md`](README.md), [`design/toptea.md`](design/toptea.md), and
  [`design/mainboard-activity.md`](design/mainboard-activity.md).
- Keep the data and UI layers separate. `src/data/` parses and samples; it must
  not import `std.raylib`, `std.raygui`, or any UI module. `src/ui/` draws from
  immutable snapshots and never reads `/proc` directly.
- `src/c/linux.mt` is the entire raw ABI surface. Keep it to the documented
  calls (`statvfs`, `kill`, `getpagesize`, `sysconf`, `open`, `pread`, `close`).
- Process identity strings are cached per PID. A steady-state refresh reads only
  `/proc/<pid>/stat`; do not reintroduce `comm`/`cmdline`/`status` reads on every
  sample.
- GPU queries must not block a frame. NVIDIA uses the streaming child and its
  separate slow client stream; the one-shot fallback stays bounded and the card
  hides cleanly when no GPU is usable.
- Keep the 3D board honest: hover reports measured values, and schematic
  geometry must not imply telemetry the kernel does not expose.

## Toolchain

TopTea is pinned to Milk Tea 0.31.1 in [`toolchain.env`](toolchain.env). Install
the compiler from the public
[v0.31.1 release](https://github.com/teefan/mt-lang/releases/tag/v0.31.1):

```bash
curl -LO https://github.com/teefan/mt-lang/releases/download/v0.31.1/mtc-0.31.1-linux-x86_64.tar.gz
tar -xzf mtc-0.31.1-linux-x86_64.tar.gz
./mtc-0.31.1-linux-x86_64/install.sh
```

The compiler needs glibc 2.38+ and OpenSSL 3 (`libssl.so.3`). On Arch/Manjaro,
install `openssl-3`; those distributions default to OpenSSL 4.

Put `mtc` on `PATH`, or point `MTC_BIN` at it:

```bash
export MTC_BIN="$HOME/.local/opt/mtc/0.31.1/bin/mtc"
./scripts/check-toolchain.sh
```

The check runs `mtc check -Werror`, lint, format, the in-language tests, a build,
and a hidden-window smoke when a display is available. For UI changes, also run:

```bash
./scripts/ui-tour.sh /tmp/toptea-ui-tour
```

The tour is hidden-window only and uses its own output directory, so it is safe
on a live desktop.

## Upstream first

TopTea dogfoods Milk Tea. If the app exposes a real gap in the compiler or `std/`:

1. Reproduce it with a minimal case and decide whether it is verifiable and
   sensible to fix upstream.
2. Fix it in the sibling `mt-lang` checkout with a regression test.
3. Bump the compiler version, run the release gates, commit, tag, and publish.
4. Move `toolchain.env` to the new version and commit hash, then re-run
   `./scripts/check-toolchain.sh`.
5. Record the finding and resolution in
   [`design/feasibility.md`](design/feasibility.md).

Do not fork, vendor, or silently work around a fixable upstream defect. If a
finding is real but not sensible to fix, document the workaround.

## Pull requests

- Keep `mtc check . -Werror`, `mtc lint src tests`,
  `mtc format src tests --check`, and `mtc test tests` clean.
- Add a test for every new pure rule. Add or update a tour case for every new
  data or input path.
- Update the relevant design document and the README module/test tables when a
  contract changes. Add a [`CHANGELOG.md`](CHANGELOG.md) entry for a release.
- Keep comments and docs in the present tense and free of local absolute paths,
  handoff notes, or private machine details.
- Do not commit generated screenshots unless you are intentionally refreshing
  `docs/`; run the tour and compare its output before changing them.
- Do not commit `HANDOFF.md`, `.commandcode/`, build output, or release staging.

## License

By contributing, you agree that your contribution is licensed under the
[MIT License](LICENSE).

## Releasing

1. Bump `package.toml` and `src/app.mt` (`VERSION`).
2. Update `CHANGELOG.md`, the README, and the committed screenshots.
3. Run `./test.sh --full --release` and the hidden-window tour.
4. Run `./scripts/package-release.sh` and attach the tarball and checksum to a
   GitHub release.
