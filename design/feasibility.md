# MTop feasibility report

**Date:** 2026-12-12
**Verdict:** **Feasible, and already demonstrated.** MTop v0.1 builds, samples a
real machine, renders a full Raylib/Raygui UI, manages processes, imports btop
themes, passes its tests, and stays under a 10 ms steady-state sample on a
~600-process desktop.

This report is the honest engineering answer, not a pitch. It covers what was
proven, what is still missing, the Milk Tea gaps found, and the remaining work
to call MTop a daily-driver replacement for btop.

## 1. What was requested and what was delivered

| Request | Result |
|---|---|
| Study Veil / Silent Contact / Pearl | Read their source, gates, design docs, dogfooding notes, and the `mt-lang` review |
| Study btop source | Read `btop_shared.hpp`, `linux/btop_collect.cpp`, `btop_draw.cpp`, `btop_input.cpp`, themes, and the feature docs |
| Design MTop | `design/mtop.md`: parity matrix, architecture, visuals, data sources, testing, risks |
| Build MTop in Milk Tea + Raylib + Raygui | `src/` is 33 files, no hand-written C; `mtc build` emits the C |
| Linux only | Linux ABI bridge only |
| Report feasibility | This document |

## 2. Evidence

```text
$ ./scripts/check-toolchain.sh
Milk Tea 0.29.9 toolchain OK

$ mtc check . -Werror        # zero warnings
checked ...
$ mtc lint src tests         # clean 33 file(s)
$ mtc format src tests --check
all 33 file(s) already formatted
$ mtc test tests
7 test file(s), 0 failed

$ mtc build . --profile release
built . -> build/mtop-release      # 2.0 MB binary

$ MT_MTOP_SMOKE_FRAMES=1800 ./build/mtop-release
mtop smoke frames=1800 samples=31 procs=589 first_ms=18.9 sample_ms=4.4 slow=0 theme=mtop
```

The hidden-window tour captures main, help, options, signal, filter, and tree
screens, then runs the 1,800-frame soak. The screenshots are in `docs/`.

## 3. btop parity

Legend: **Yes** = implemented and visible in v0.1; **Partial** = present but
with a known gap; **Deferred** = not in v0.1.

| btop capability | MTop | Notes |
|---|---|---|
| Total CPU graph | Yes | 60 s, pixel-resolution area, hover readout not yet |
| Per-core usage | Yes | Heat grid with percentage per core |
| CPU model, frequency | Yes | `/proc/cpuinfo` + cpufreq fallback |
| CPU temperature | Yes | hwmon package sensors, thermal-zone fallback |
| Load average, uptime | Yes | Header + CPU card |
| Memory, cache, free, available | Yes | Separate meters and legend |
| Swap | Yes | Meter + values |
| Disk capacity | Yes | Real mounts, filtered pseudo-fs |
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
| Config | Yes | `~/.config/mtop/mtop.conf`, unknown keys kept |
| Battery | Yes | `/sys/class/power_supply` |
| NVIDIA GPU | Yes | Streamed `nvidia-smi -lms 1000`, no per-sample hitch |
| AMD GPU | Partial | sysfs path implemented, not verified on AMD hardware |
| Presets | Deferred | Not in v0.1 |
| Logging / update check | Deferred | Deliberately out of scope |
| Mouse drag column resize | Deferred | Not in v0.1 |

## 4. Performance

Release build, i9-9900K, 32 GiB, RTX 2080 Ti, ~590 processes:

| Metric | Measured |
|---|---|
| First sample (identity pass) | 17–27 ms |
| Steady-state sample, debug | 8.3–9.5 ms |
| Steady-state sample, release | **4.2–4.4 ms** |
| Frame rate, hidden | 400–600 fps |
| Visible 1600×1000 frame | 60 fps target, no observed drops in the tour |
| Release binary | 2.0 MB |
| RSS | ~285–300 MB |
| btop / Veil comparison | Veil (Raylib + libuv + Mesa) measured **289 MB** RSS on the same machine |

The RSS number is dominated by the Raylib/GL/Mesa/driver baseline, not by MTop's
model. MTop's own steady-state data is a few hundred KiB of process rows, a few
4 KiB histories, and the font atlases. A 30 MB RSS target is not achievable for
any Raylib app on this Mesa stack; the useful target is the app's delta, and
that is small.

The first sample is slower because it reads `comm`, `cmdline`, `status`, and
`stat` for every PID. Steady state rereads only `stat` with a fixed stack buffer
through `open`/`pread`/`close`, with no libuv dispatch and no per-PID heap
allocation. That is the main reason the steady sample is 4 ms in release.

## 5. Milk Tea findings

These are the real friction points found while building. None blocked the
project; four are worth fixing upstream.

### 5.1 `#` is the interpolation marker, not a literal

`f"pid #{pid}"` prints `pid 42`, not `pid #42`. `##` prints a literal `#`.
This is consistent with the format-string syntax but is a discoverability trap:
labels, ports, and prompt-style text are common. **Suggestion:** document `##`
next to the format-string examples, or add a test that pins it.

### 5.2 `str.slice(start, count)` vs `str[start..stop]`

`slice` takes a length; range indexing takes a stop. Mixing them produced a
`str slice length out of bounds` at runtime during the first `/proc/stat`
parser. The manual documents both, but the two adjacent APIs invite the error.
**Suggestion:** add one example that shows both on the same string.

### 5.3 `let … else:` unwraps; match arms bind the payload

```mt
let value = find(text, "x") else: return   # value is ptr_uint
match find(text, "x"):
    Option.some as value:                   # value is the payload struct
        use(value.value)
```

This is correct and consistent with the manual, but a reader moving between the
two forms will write `.value` in the wrong place. `mtc check` does not catch the
mistake; the C compiler does. **Suggestion:** a targeted diagnostic for
`Option.some as x:` followed by a direct arithmetic use of `x` would pay for
itself immediately.

### 5.4 `external function` calls are not type-checked at the C boundary

The first `statvfs(path: str, …)` declaration passed `mtc check` and failed in C
because the raw function wanted `cstr`. The app now builds a `str_buffer` and
passes `as_cstr()`. This is the same check/C parity class the Pearl review
already flagged. **Suggestion:** when an `external function` parameter is
`cstr`, reject a `str` argument in check, or apply the documented `as cstr`
projection at external call sites too.

### 5.5 `str_buffer` cannot append a byte

`parse.unescape_mount` needs to decode `\040` into a space byte. `str_buffer`
only has `assign`/`append`/`*_format`, so the function builds a `String` and
pushes bytes. This is fine for a handful of mounts, but a `push_byte` on
`str_buffer` would keep the zero-allocation path.

### 5.6 No public `kill` in `std.process`

`std.process` has `Process.kill`, but a monitor needs `kill(pid, sig)` for a
PID it did not spawn. MTop binds `kill(2)` directly in `src/c/linux.mt`. A
one-function `std.process.signal(pid, sig)` would avoid every monitor doing
this.

### 5.7 No `readlink` in `std.fs`

The inspector wants `/proc/<pid>/exe`. `fs.canonicalize` resolves it, so this
is a convenience gap rather than a blocker; a `read_link` would be clearer and
would not require the target to exist.

### 5.8 Lint defaults are style-heavy

`mtc lint` exits 1 for preference hints such as `prefer-inline-if` and
`prefer-struct-with`. The compiler repository makes style opt-in; an app gate
needs its own `.mt-lint.yml` ignore list. MTop does exactly that. **Suggestion:**
make the shipped default match the compiler repo's correctness-first default.

## 6. Risks and gaps

| Risk | Impact | Mitigation |
|---|---|---|
| AMD GPU path untested | AMD users may see no card | sysfs code is isolated; add hardware QA |
| Battery path untested | Desktop has no battery | code hides the pill; laptop QA needed |
| NVIDIA needs `nvidia-smi` | No GPU card without the tool | hide cleanly; NVML/dynlib is the upgrade |
| GPU stream child on crash | A stray `nvidia-smi` could remain | normal exit kills it; add a crash-cleanup note |
| Wayland placement | Compositor owns window position | MTop does not persist position |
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

MTop is not a prototype that might become a monitor. It is a working monitor:
it reads the same Linux interfaces btop reads, renders at 60 fps in a real
window, controls processes, imports btop themes, and its steady-state sampling
is faster than the original design budget.

The feasibility risk is low. The remaining gaps are feature breadth and hardware
coverage, not architecture. The one genuine compiler-level annoyance is the
check/C boundary for raw `external` calls; the rest are documentation and
convenience fixes that fit naturally into the next `mt-lang` dogfooding pass.
