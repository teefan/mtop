# TopTea feasibility report

**Date:** 2026-12-12
**Verdict:** **Feasible, and already demonstrated.** TopTea v0.1 builds, samples a
real machine, renders a full Raylib/Raygui UI, manages processes, imports btop
themes, passes its tests, and stays under a 10 ms steady-state sample on a
~600-process desktop.

This report is the honest engineering answer, not a pitch. It covers what was
proven, what is still missing, the Milk Tea gaps found, and the remaining work
to call TopTea a daily-driver replacement for btop.

## 1. What was requested and what was delivered

| Request | Result |
|---|---|
| Study PeekTea / Silent Contact | Read their source, gates, design docs, dogfooding notes, and the `mt-lang` review |
| Study btop source | Read `btop_shared.hpp`, `linux/btop_collect.cpp`, `btop_draw.cpp`, `btop_input.cpp`, themes, and the feature docs |
| Design TopTea | `design/toptea.md`: parity matrix, architecture, visuals, data sources, testing, risks |
| Build TopTea in Milk Tea + Raylib + Raygui | `src/` is 28 files, no hand-written C; `mtc build` emits the C |
| Linux only | Linux ABI bridge only |
| Report feasibility | This document |

## 2. Evidence

```text
$ ./scripts/check-toolchain.sh
Milk Tea 0.31.1 toolchain OK

$ mtc check . -Werror        # zero warnings
checked ...
$ mtc lint src tests         # clean 38 file(s)
$ mtc format src tests --check
all 38 file(s) already formatted
$ mtc test tests
10 test file(s), 0 failed

$ mtc build . --profile release
built . -> build/toptea-release      # 2.5 MB binary

$ MT_TOPTEA_SMOKE_FRAMES=1800 ./build/toptea-release
toptea smoke frames=1800 samples=31 procs=580 first_ms=17.55 sample_ms=4.21 slow=0 theme=toptea

$ MT_TOPTEA_UI_MAINBOARD=1 MT_TOPTEA_SMOKE_FRAMES=1800 ./build/toptea-release
toptea smoke frames=1800 samples=31 procs=580 first_ms=18.01 sample_ms=4.45 slow=0 theme=toptea
```

The hidden-window tour captures main, mainboard, help, options, signal, filter,
and tree screens, then runs a dashboard soak and a 3D mainboard soak. The
six-angle mainboard QA is in `docs/mainboard-*.png` and is reproducible with
`scripts/board-angles.sh`. The screenshots are in `docs/`.

## 3. btop parity

Legend: **Yes** = implemented and visible in v0.1; **Partial** = present but
with a known gap; **Deferred** = not in v0.1.

| btop capability | TopTea | Notes |
|---|---|---|
| Total CPU graph | Yes | 60 s, pixel-resolution area, hover readout not yet |
| Per-core usage | Yes | Heat grid with percentage per core |
| CPU model, frequency | Yes | `/proc/cpuinfo` + cpufreq fallback |
| CPU temperature | Yes | hwmon package sensors, thermal-zone fallback |
| Load average, uptime | Yes | Header + CPU card |
| Memory, cache, free, available | Yes | Separate meters and legend; real DIMM slots/modules from udev DMI |
| Swap | Yes | Meter + values |
| Disk capacity | Yes | Real mounts, filtered pseudo-fs; physical-drive grouping with internal/USB classification |
| Disk I/O | Yes | Aggregate + per-mount rates |
| Network down/up graphs | Yes | Smooth area graphs, auto-scale |
| Network totals | Yes | Session bytes for the selected interface |
| Network IP | Yes | One `ip -o -4 addr` call |
| Process list | Yes | 600 processes, cached identity strings |
| Sort by column | Yes | Click header, `S` cycles, `R` reverses |
| Filter | Yes | Live substring over name/cmd/user/PID |
| Tree view | Yes | Parent/child rows, click chevron to collapse |
| Process details | Yes | Always-on inspector |
| Send signals | Yes | TERM/KILL/INT/HUP/STOP/CONT |
| Pause process list | Yes | `Space`, footer banner |
| Mouse support | Yes | Rows, headers, wheel, buttons, overlays |
| Themes | Yes | Built-in + every btop `.theme` file |
| Options UI | Yes | Live theme/interval/history/tree/details/pause |
| Config | Yes | `~/.config/toptea/toptea.conf`, unknown keys kept |
| Battery | Yes | `/sys/class/power_supply` |
| NVIDIA GPU | Yes | Streamed `nvidia-smi -lms 1000`; utilization, VRAM, clocks, power, fan, encoder/decoder |
| AMD GPU | Partial | sysfs path implemented, not verified on AMD hardware |
| 3D mainboard | Yes (TopTea-only) | Core heat, DIMM slots, drive cages, GPU die/VRAM/power, fans, network/disk packets, hover |
| Presets | Deferred | Not in v0.1 |
| Logging / update check | Deferred | Deliberately out of scope |
| Mouse drag column resize | Deferred | Not in v0.1 |

## 4. Performance

Release build, 16-thread desktop, 32 GiB, discrete NVIDIA GPU, ~630 processes:

| Metric | Measured |
|---|---|
| First sample (identity pass) | 17–24 ms |
| Steady-state sample, debug | 8.3–9.5 ms |
| Steady-state sample, release | **4.5–6.6 ms** typical; 25 ms worst observed under host load |
| Frame rate, hidden | 400–600 fps dashboard, 160–670 fps mainboard |
| Visible 1600×1000 frame | 60 fps target, no observed drops in the tour |
| Release binary | 2.5 MB |
| RSS | ~285–300 MB |
| btop / PeekTea comparison | PeekTea (Raylib + libuv + Mesa) measured **289 MB** RSS on the same machine |

The RSS number is dominated by the Raylib/GL/Mesa/driver baseline, not by TopTea's
model. TopTea's own steady-state data is a few hundred KiB of process rows, a few
4 KiB histories, and the font atlases. A 30 MB RSS target is not achievable for
any Raylib app on this Mesa stack; the useful target is the app's delta, and
that is small.

The first sample is slower because it reads `comm`, `cmdline`, `status`, and
`stat` for every PID. Steady state rereads only `stat` with a fixed stack buffer
through `open`/`pread`/`close`, with no libuv dispatch and no per-PID heap
allocation. That is the main reason the steady sample is 4.5–6.6 ms in release.

## 5. Milk Tea findings

Verified against the pinned **0.31.1** release on 2026-12-13. The gate runs
`check -Werror`, `lint`, `format --check`, and `test`; `--full` adds a build and
the hidden smoke. Both format and lint read `.mt-lint.yml`, so the 88-column
house rule is enforced on both paths. None of the findings below blocked the
project; the open ones are reported rather than worked around silently.

The findings themselves were first verified against 0.29.9 and are retained as
the historical record. 0.30.0/0.30.1 tightened const-storage borrows and the C
warning gate; TopTea's only impact was `SYSTEM_FONTS.as_span()` in
`src/ui/font.mt`, fixed by copying the constant to a local array before taking
its span. 0.30.2/0.30.3 tightened diagnostics only; 0.31.0 added
`const_span[T]` and 0.31.1 added parallel split builds, both with a clean TopTea
gate.

### 5.1 `#` is the interpolation marker, not a literal

`f"pid #{pid}"` prints `pid 42`, not `pid #42`. `##` prints a literal `#`.
The manual documents interpolation but never pairs it with the `##` escape.
**Suggestion:** document `##` next to the format-string examples, or add a test
that pins it. **Status:** open.

### 5.2 `str.slice(start, count)` vs `str[start..stop]`

`slice` takes a length; range indexing takes a stop. Mixing them produced a
`str slice length out of bounds` at runtime during the first `/proc/stat`
parser. The `slice` method now lives in `std.str`, so it also needs
`import std.str`; the two adjacent APIs still invite the error.
**Suggestion:** add one example that shows both on the same string.
**Status:** open.

### 5.3 `let … else:` unwraps; match arms bind the option aggregate

```mt
let value = find(text, "x") else: return   # value is ptr_uint
match find(text, "x"):
    Option.some as value:                   # value is the Option aggregate
        use(value.value)                    # the payload is one level down
```

`mtc check` now rejects `found.value` on the let-else scalar
(`unknown field ptr_uint.value`), which catches the original mistake. The
asymmetry remains: the match arm binds the whole `Option`, while let-else binds
the payload. **Status:** partly fixed; the remaining form is covered by 5.9.

### 5.4 `external function` calls are not type-checked at the C boundary

An `external function` declared with `path: cstr` still accepts a `str`
argument in `mtc check`; the C compiler then rejects the call
(`incompatible type for argument 1 ... mt_str` vs `const char *`). TopTea builds
a `str_buffer` and passes `as_cstr()` at the call site.
**Suggestion:** reject a `str` argument at a `cstr` parameter in check, or
apply the documented `as cstr` projection at external call sites too.
**Status:** open in 0.29.9.

### 5.5 `str_buffer` cannot append a byte

`str_buffer` exposes `clear`, `assign`, `append`, `*_format`, `len`,
`capacity`, `as_str`, and `as_cstr`; there is no `push_byte`. Decoding `\040`
in `parse.unescape_mount` therefore builds a `String`.
**Suggestion:** add `push_byte(ubyte)` to the builtin `str_buffer` surface.
**Status:** open in 0.29.9.

### 5.6 No public `kill` in `std.process`

`std.process` has `ChildProcess.kill`, but a monitor needs `kill(pid, sig)` for
a PID it did not spawn. TopTea binds `kill(2)` directly in `src/c/linux.mt`.
**Suggestion:** add a one-function `std.process.signal(pid, sig)`.
**Status:** open in 0.29.9.

### 5.7 No `readlink` in `std.fs`

The inspector wants `/proc/<pid>/exe`. `fs.canonicalize` resolves it, so this
is a convenience gap rather than a blocker; a `read_link` would be clearer and
would not require the target to exist. **Status:** open in 0.29.9.

### 5.8 Lint defaults and `lint --init` disagree

`mtc lint --init` writes a config that selects every rule, including the style
hints (`prefer-inline-if`, `prefer-struct-with`, ...). The compiler repository's
checked-in `.mt-lint.yml` selects only the correctness rules, and the manual
says style rules are opt-in. TopTea now uses the correctness-first select list
plus `line-too-long` for its 88-column rule. **Status:** the TopTea config is
fixed; the `--init`/manual mismatch is open upstream.

### 5.9 Format interpolation accepts a matched `Option` aggregate

`mtc check` accepts an interpolated match binding that is still the `Option`
aggregate, then the C backend fails:

```mt
match value:
    Option.some as payload:
        io.print_line(f"payload=#{payload}")   # check passes, C fails
    Option.none:
        pass
```

The C error is `aggregate value used where an integer was expected`. The manual
says interpolations must be a `str`, `cstr`, `bool`, numeric primitive, enum,
flags, or a type with the format hooks; `Option[int]` is none of those.
**Suggestion:** reject non-formattable aggregate interpolations in check, or
make `Option` implement the format hooks. **Status:** open in 0.29.9.

### 5.10 Lint positions are empty for some rules

`prefer-try` prints `src/data/io.mt::` with an empty line and column because
the rule emits zero for both and the formatter still prints the separators.
**Suggestion:** anchor the warning at the scrutinee, or omit zero positions
from the output. **Status:** open in 0.29.9.

### 5.11 `mtc test` is not safe to run twice in one directory

Two concurrent `mtc test tests` runs see each other's generated
`tests/__mt_test_runner_<pid>.mt`, and one run can report five test files
instead of seven. TopTea's own fixtures no longer share fixed temp filenames, but
the runner still writes into the test tree. **Suggestion:** put the runner in
the build cache or exclude it from test discovery. **Status:** open in 0.29.9.

## 6. Risks and gaps

| Risk | Impact | Mitigation |
|---|---|---|
| AMD GPU path untested | AMD users may see no card | sysfs code is isolated; add hardware QA |
| Battery path untested | Desktop has no battery | code hides the pill; laptop QA needed |
| NVIDIA needs `nvidia-smi` | No GPU card without the tool | hide cleanly; NVML/dynlib is the upgrade |
| Per-SM/tensor telemetry | Consumer drivers expose only aggregate utilization | label the SM lane grid schematic; no per-core claims |
| DIMM inventory | SMBIOS is root-only | read the world-readable udev DMI record; fall back to the four-slot schematic |
| USB-SATA bridges | A bridge can report `ID_BUS=ata` | classify from the udev `ID_PATH`; USB is the external signal |
| GPU stream child on crash | A stray `nvidia-smi` could remain | normal exit kills it; add a crash-cleanup note |
| Wayland placement | Compositor owns window position | TopTea does not persist position |
| Signals need permission | Cannot signal another user's process as a normal user | show the failure toast; sudo is not attempted |
| Containers/cgroups | Process list is the host PID namespace | group-by-cgroup is a v0.2 feature |
| Tree ordering | Roots sorted by the active column; no collapse-all | add `C` collapse-all and saved expansion |
| Presets/layouts | No btop presets or per-layout config | deferred; config already stores the main switches |
| One-machine testing | Only Intel + NVIDIA + Wayland tested | add AMD, X11, laptop, and 4K QA |

## 7. Effort to a daily-driver v1.0

The hard parts are done. The remaining work is bounded:

| Work | Estimate |
|---|---|
| AMD GPU verification + NVML optional backend | 2–3 days |
| Presets, collapse-all, column order persistence | 2 days |
| Mouse-drag column resize and saved window size | 1–2 days |
| Manual daily-driver pass, 4K/HiDPI check, laptop QA | 2–3 days |
| Packaging (`install-local.sh`, desktop entry, icon) | 1 day |
| Theme polish and docs screenshots | 1 day |

**Total: roughly 1.5–2 focused weeks** to a confident v1.0, assuming one AMD
machine and one laptop for QA. The core monitor is already usable today.

## 8. Conclusion

TopTea is not a prototype that might become a monitor. It is a working monitor:
it reads the same Linux interfaces btop reads, renders at 60 fps in a real
window, controls processes, imports btop themes, and its steady-state sampling
is faster than the original design budget. It also goes beyond btop's terminal
parity with the 3D mainboard: a live, orbitable board where CPU cores, real
DIMM slots, filling internal/external drive cages, the GPU die's aggregate SM
lanes, VRAM activity, fans, and network/disk packets are the visualization.

The feasibility risk is low. The remaining gaps are feature breadth and hardware
coverage, not architecture. The one genuine compiler-level annoyance is the
check/C boundary for raw `external` calls; the rest are documentation and
convenience fixes that fit naturally into the next `mt-lang` dogfooding pass.
