#!/usr/bin/env bash
# Build and launch TopTea.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

# shellcheck disable=SC1091
source toolchain.env

PROFILE="debug"
REBUILD=0
EXTRA=()
for arg in "$@"; do
    case "$arg" in
        --release) PROFILE="release" ;;
        --rebuild) REBUILD=1 ;;
        *) EXTRA+=("$arg") ;;
    esac
done

OUT="$ROOT/build/toptea-$PROFILE"
mkdir -p "$ROOT/build"
BUILD_ARGS=()
if [ "$REBUILD" = "1" ]; then
    BUILD_ARGS+=("--no-cache")
fi
"$MTC_BIN" build . --profile "$PROFILE" -o "$OUT" "${BUILD_ARGS[@]}"
exec "$OUT" "${EXTRA[@]}"
