#!/usr/bin/env bash
# Fast gate: pin, check, lint, format, tests.  --full adds the hidden smoke.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

# shellcheck disable=SC1091
source toolchain.env

FULL=0
RELEASE=0
for arg in "$@"; do
    case "$arg" in
        --full) FULL=1 ;;
        --release) RELEASE=1 ;;
        *) echo "usage: ./test.sh [--full] [--release]" >&2; exit 2 ;;
    esac
done

[ -x "$MTC_BIN" ] || {
    echo "test: compiler not executable: $MTC_BIN" >&2
    exit 1
}

REPORTED="$("$MTC_BIN" version)"
[ "$REPORTED" = "mtc $MT_LANG_VERSION" ] || {
    echo "test: expected 'mtc $MT_LANG_VERSION', got '$REPORTED'" >&2
    exit 1
}

"$MTC_BIN" check . -Werror
"$MTC_BIN" lint src tests
"$MTC_BIN" format src tests --check
"$MTC_BIN" test tests

PROFILE="debug"
if [ "$RELEASE" = "1" ]; then
    PROFILE="release"
fi

if [ "$FULL" = "1" ]; then
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/toptea-gate-XXXXXX")"
    trap 'rm -rf "$WORK"' EXIT
    "$MTC_BIN" build . --profile "$PROFILE" -o "$WORK/toptea"
    MT_TOPTEA_SMOKE_FRAMES=600 "$WORK/toptea" --no-config >"$WORK/smoke.log" 2>&1
    grep -q "toptea smoke frames=" "$WORK/smoke.log" || {
        cat "$WORK/smoke.log" >&2
        exit 1
    }
    grep -q "slow=0" "$WORK/smoke.log" || {
        cat "$WORK/smoke.log" >&2
        exit 1
    }
    cat "$WORK/smoke.log" | grep "toptea smoke"
fi

echo "toptea gate OK ($PROFILE)"
