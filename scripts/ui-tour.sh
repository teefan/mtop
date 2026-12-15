#!/usr/bin/env bash
# Hidden-window UI tour and screenshots.  Never maps a window and never reads
# or moves the OS pointer.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# shellcheck disable=SC1091
source toolchain.env

OUT="${1:-/tmp/opencode/toptea-ui-tour}"
DOCS="${TOPTEA_DOCS:-0}"
mkdir -p "$OUT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/toptea-tour-XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

BIN="$WORK/toptea"
"$MTC_BIN" build . --profile release -o "$BIN"

shot() {
    local name="$1"
    shift
    rm -f "$OUT/$name.png"
    env MT_TOPTEA_SMOKE_FRAMES=3600 \
        MT_TOPTEA_SCREENSHOT_FRAME=3300 \
        MT_TOPTEA_SCREENSHOT_PATH="$OUT/$name.png" \
        "$@" "$BIN" --no-config >"$OUT/$name.log" 2>&1
    grep -q "toptea smoke frames=" "$OUT/$name.log" || {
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

echo "toptea ui tour:"
shot main env
shot mainboard env MT_TOPTEA_UI_MAINBOARD=1
shot help env MT_TOPTEA_UI_OVERLAY=help
shot options env MT_TOPTEA_UI_OVERLAY=options
shot signal env MT_TOPTEA_UI_OVERLAY=signal
shot filter env MT_TOPTEA_UI_FILTER=bash
shot tree env MT_TOPTEA_UI_TREE=1

echo "toptea ui soak:"
env MT_TOPTEA_SMOKE_FRAMES=1800 "$BIN" --no-config >"$OUT/soak.log" 2>&1
grep -q "slow=0" "$OUT/soak.log" || {
    cat "$OUT/soak.log" >&2
    echo "ui-tour: soak exceeded the sample budget" >&2
    exit 1
}
grep "toptea smoke" "$OUT/soak.log"

echo "toptea mainboard soak:"
env MT_TOPTEA_SMOKE_FRAMES=1800 MT_TOPTEA_UI_MAINBOARD=1 "$BIN" --no-config >"$OUT/soak-3d.log" 2>&1
grep -q "slow=0" "$OUT/soak-3d.log" || {
    cat "$OUT/soak-3d.log" >&2
    echo "ui-tour: 3D soak exceeded the sample budget" >&2
    exit 1
}
grep "toptea smoke" "$OUT/soak-3d.log"

if [ "$DOCS" = "1" ]; then
    mkdir -p "$ROOT/docs"
    cp "$OUT/main.png" "$ROOT/docs/toptea.png"
    cp "$OUT/mainboard.png" "$ROOT/docs/mainboard.png"
    cp "$OUT/help.png" "$ROOT/docs/help.png"
    cp "$OUT/options.png" "$ROOT/docs/options.png"
    cp "$OUT/signal.png" "$ROOT/docs/signal.png"
    cp "$OUT/filter.png" "$ROOT/docs/filter.png"
    cp "$OUT/tree.png" "$ROOT/docs/tree.png"
    echo "docs screenshots refreshed"
fi

echo "toptea ui tour OK ($OUT)"
