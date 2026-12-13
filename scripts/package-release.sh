#!/usr/bin/env bash
# Build the release binary and a small, reproducible source/docs tarball.
#
# Usage: ./scripts/package-release.sh [output-dir]
#   default output-dir: ./dist
#
# The archive contains the release binary, README, changelog, license, desktop
# entry, and icon. It does not contain the compiler or local handoff notes.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../toolchain.env
source "$ROOT/toolchain.env"

VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' "$ROOT/package.toml" | head -n1)"
OUT="${1:-$ROOT/dist}"
NAME="mtop-$VERSION-linux-x86_64"
STAGE="$OUT/$NAME"

[ -x "$MTC_BIN" ] || {
    echo "package-release: compiler not executable: $MTC_BIN" >&2
    exit 1
}
[ -n "$VERSION" ] || {
    echo "package-release: cannot read the version from package.toml" >&2
    exit 1
}

mkdir -p "$OUT"
rm -rf "$STAGE"
mkdir -p "$STAGE/share/applications"
mkdir -p "$STAGE/share/icons/hicolor/scalable/apps"

echo "building mtop $VERSION with $("$MTC_BIN" version)"
(
    cd "$ROOT"
    "$MTC_BIN" build . --profile release -o "$STAGE/mtop"
)
chmod 755 "$STAGE/mtop"
rm -f "$STAGE/mtop.mtdbg.json"

cp "$ROOT/README.md" "$ROOT/CHANGELOG.md" "$ROOT/LICENSE" "$STAGE/"
cp "$ROOT/packaging/mtop.desktop" "$STAGE/share/applications/"
cp "$ROOT/packaging/mtop.svg" "$STAGE/share/icons/hicolor/scalable/apps/"

tar -C "$OUT" -czf "$OUT/$NAME.tar.gz" "$NAME"
(
    cd "$OUT"
    sha256sum "$NAME.tar.gz" > "$NAME.tar.gz.sha256"
)

echo "packaged $OUT/$NAME.tar.gz"
cat "$OUT/$NAME.tar.gz.sha256"
