#!/usr/bin/env bash
# Hidden-window UI tour and screenshots.  Never maps a window and never reads
# or moves the OS pointer.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# shellcheck disable=SC1091
source toolchain.env

OUT="${1:-/tmp/opencode/mtop-ui-tour}"
DOCS="${MTOP_DOCS:-0}"
mkdir -p "$OUT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/mtop-tour-XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

BIN="$WORK/mtop"
"$MTC_BIN" build . --profile release -o "$BIN"

shot() {
    local name="$1"
    shift
    rm -f "$OUT/$name.png"
    env MT_MTOP_SMOKE_FRAMES=3600 \
        MT_MTOP_SCREENSHOT_FRAME=3300 \
        MT_MTOP_SCREENSHOT_PATH="$OUT/$name.png" \
        "$@" "$BIN" --no-config >"$OUT/$name.log" 2>&1
    grep -q "mtop smoke frames=" "$OUT/$name.log" || {
        cat "$OUT/$name.log" >&2
        echo "ui-tour: $name produced no smoke line" >&2
        exit 1
    }
    [ -s "$OUT/$name.png" ] || {
        echo "ui-tour: $name produced no screenshot" >&2
        exit 1
    }
    echo "  $name"
}

echo "mtop ui tour:"
shot main env
shot mainboard env MT_MTOP_UI_MAINBOARD=1
shot help env MT_MTOP_UI_OVERLAY=help
shot options env MT_MTOP_UI_OVERLAY=options
shot signal env MT_MTOP_UI_OVERLAY=signal
shot filter env MT_MTOP_UI_FILTER=opencode
shot tree env MT_MTOP_UI_TREE=1

echo "mtop ui soak:"
env MT_MTOP_SMOKE_FRAMES=1800 "$BIN" --no-config >"$OUT/soak.log" 2>&1
grep -q "slow=0" "$OUT/soak.log" || {
    cat "$OUT/soak.log" >&2
    echo "ui-tour: soak exceeded the sample budget" >&2
    exit 1
}
grep "mtop smoke" "$OUT/soak.log"

echo "mtop mainboard soak:"
env MT_MTOP_SMOKE_FRAMES=1800 MT_MTOP_UI_MAINBOARD=1 "$BIN" --no-config >"$OUT/soak-3d.log" 2>&1
grep -q "slow=0" "$OUT/soak-3d.log" || {
    cat "$OUT/soak-3d.log" >&2
    echo "ui-tour: 3D soak exceeded the sample budget" >&2
    exit 1
}
grep "mtop smoke" "$OUT/soak-3d.log"

if [ "$DOCS" = "1" ]; then
    mkdir -p "$ROOT/docs"
    cp "$OUT/main.png" "$ROOT/docs/mtop.png"
    cp "$OUT/mainboard.png" "$ROOT/docs/mainboard.png"
    cp "$OUT/help.png" "$ROOT/docs/help.png"
    cp "$OUT/options.png" "$ROOT/docs/options.png"
    cp "$OUT/signal.png" "$ROOT/docs/signal.png"
    cp "$OUT/filter.png" "$ROOT/docs/filter.png"
    cp "$OUT/tree.png" "$ROOT/docs/tree.png"
    echo "docs screenshots refreshed"
fi

echo "mtop ui tour OK ($OUT)"
