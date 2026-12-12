#!/usr/bin/env bash
# Build and launch MTop.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT"

# shellcheck disable=SC1091
source toolchain.env

PROFILE="debug"
EXTRA=()
for arg in "$@"; do
    case "$arg" in
        --release) PROFILE="release" ;;
        --rebuild) ;;
        *) EXTRA+=("$arg") ;;
    esac
done

OUT="$ROOT/build/mtop-$PROFILE"
mkdir -p "$ROOT/build"
"$MTC_BIN" build . --profile "$PROFILE" -o "$OUT"
exec "$OUT" "${EXTRA[@]}"
