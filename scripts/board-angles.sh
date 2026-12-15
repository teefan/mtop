#!/usr/bin/env bash
# Hidden-window 3D mainboard angle shots for QA and docs.
# The camera overrides are MT_TOPTEA_UI_BOARD_YAW / PITCH / DIST.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# shellcheck disable=SC1091
source toolchain.env

OUT="${1:-/tmp/opencode/toptea-angles}"
mkdir -p "$OUT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/toptea-angles-XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

BIN="$WORK/toptea"
"$MTC_BIN" build . --profile release -o "$BIN"

while read -r name yaw pitch dist; do
    rm -f "$OUT/$name.png"
    env MT_TOPTEA_UI_MAINBOARD=1 \
        MT_TOPTEA_UI_BOARD_YAW="$yaw" \
        MT_TOPTEA_UI_BOARD_PITCH="$pitch" \
        MT_TOPTEA_UI_BOARD_DIST="$dist" \
        MT_TOPTEA_SMOKE_FRAMES=700 \
        MT_TOPTEA_SCREENSHOT_FRAME=640 \
        MT_TOPTEA_SCREENSHOT_PATH="$OUT/$name.png" \
        "$BIN" --no-config >"$OUT/$name.log" 2>&1
    grep -q "toptea smoke frames=" "$OUT/$name.log" || {
        cat "$OUT/$name.log" >&2
        echo "board-angles: $name produced no smoke line" >&2
        exit 1
    }
    grep -q "slow=0" "$OUT/$name.log" || {
        cat "$OUT/$name.log" >&2
        echo "board-angles: $name exceeded the sample budget" >&2
        exit 1
    }
    [ -s "$OUT/$name.png" ] || {
        echo "board-angles: $name produced no screenshot" >&2
        exit 1
    }
    echo "  $name"
done <<'EOF'
front 0.0 0.50 28
left -1.57 0.50 28
right 1.57 0.50 28
back 3.14 0.50 28
top 0.42 1.25 28
low 0.42 0.18 28
EOF

echo "toptea mainboard angles OK ($OUT)"
