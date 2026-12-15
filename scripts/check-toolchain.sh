#!/usr/bin/env bash
# Verify the pinned Milk Tea toolchain and everything TopTea depends on.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# shellcheck disable=SC1091
source toolchain.env

fail() {
    echo "check-toolchain: $*" >&2
    exit 1
}

[ -x "$MTC_BIN" ] || fail "compiler not executable: $MTC_BIN (install mtc $MT_LANG_VERSION)"

REPORTED="$("$MTC_BIN" version)"
[ "$REPORTED" = "mtc $MT_LANG_VERSION" ] || fail "expected 'mtc $MT_LANG_VERSION', got '$REPORTED'"

MTC_REAL="$(readlink -f "$MTC_BIN")"
MTC_ROOT="$(cd "$(dirname "$MTC_REAL")/.." && pwd)"
[ -d "$MTC_ROOT/std" ] || fail "std/ not found under $MTC_ROOT"

for module in \
    std/app.mt \
    std/raylib.mt \
    std/raygui.mt \
    std/fs.linux.mt \
    std/path.mt \
    std/string.mt \
    std/str.mt \
    std/input.mt \
    std/env.mt \
    std/stdio.mt \
    std/libc.mt \
    std/process.mt \
    std/time.mt \
    std/vec.mt; do
    [ -f "$MTC_ROOT/$module" ] || fail "missing $module in $MTC_ROOT"
done

"$MTC_BIN" check . -Werror
"$MTC_BIN" lint src tests
"$MTC_BIN" format src tests --check
"$MTC_BIN" test tests

WORK="$(mktemp -d "${TMPDIR:-/tmp}/toptea-toolchain-XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
"$MTC_BIN" build . --profile debug -o "$WORK/toptea"
if [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
    MT_TOPTEA_SMOKE_FRAMES=300 "$WORK/toptea" >"$WORK/smoke.log" 2>&1
    grep -q "toptea smoke frames=" "$WORK/smoke.log" || {
        cat "$WORK/smoke.log" >&2
        fail "hidden-window smoke produced no smoke line"
    }
    grep -q "slow=0" "$WORK/smoke.log" || {
        cat "$WORK/smoke.log" >&2
        fail "steady-state sample exceeded the 40 ms budget"
    }
else
    echo "check-toolchain: no display, skipping the hidden-window smoke"
fi

echo "Milk Tea $MT_LANG_VERSION toolchain OK"
