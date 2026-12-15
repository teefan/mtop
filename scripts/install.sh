#!/usr/bin/env bash
# User-level install of the release binary, desktop entry, and icon.
# No sudo is used; set PREFIX if the target needs different privileges.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

PREFIX="${PREFIX:-$HOME/.local}"
BIN_DIR="$PREFIX/bin"
APP_DIR="$PREFIX/share/applications"
ICON_DIR="$PREFIX/share/icons/hicolor/scalable/apps"
UNINSTALL=0
SKIP_BUILD=0

usage() {
    cat <<'EOF'
usage: ./scripts/install.sh [--uninstall] [--skip-build]

  PREFIX=...          install root (default: ~/.local)
  --skip-build        use TOPTEA_BIN or the existing build/toptea-release
  --uninstall         remove the installed binary, desktop entry, and icon
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --uninstall) UNINSTALL=1 ;;
        --skip-build) SKIP_BUILD=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "install.sh: unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

if [ "$UNINSTALL" = "1" ]; then
    rm -f "$BIN_DIR/toptea" "$APP_DIR/toptea.desktop" "$ICON_DIR/toptea.svg"
    echo "removed TopTea from $PREFIX"
    exit 0
fi

BIN="${TOPTEA_BIN:-}"
if [ -z "$BIN" ]; then
    if [ "$SKIP_BUILD" = "1" ] && [ -x "$ROOT/build/toptea-release" ]; then
        BIN="$ROOT/build/toptea-release"
    else
        # shellcheck disable=SC1091
        source "$ROOT/toolchain.env"
        TMP="$(mktemp -d "${TMPDIR:-/tmp}/toptea-install-XXXXXX")"
        trap 'rm -rf "$TMP"' EXIT
        "$MTC_BIN" build "$ROOT" --profile release -o "$TMP/toptea"
        BIN="$TMP/toptea"
    fi
fi

[ -x "$BIN" ] || { echo "install.sh: not executable: $BIN" >&2; exit 1; }

install -Dm755 "$BIN" "$BIN_DIR/toptea"
install -Dm644 "$ROOT/packaging/toptea.desktop" "$APP_DIR/toptea.desktop"
install -Dm644 "$ROOT/packaging/toptea.svg" "$ICON_DIR/toptea.svg"

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APP_DIR" >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q "$PREFIX/share/icons/hicolor" >/dev/null 2>&1 || true
fi

echo "installed TopTea to $PREFIX"
echo "  $BIN_DIR/toptea"
echo "  $APP_DIR/toptea.desktop"
echo "  $ICON_DIR/toptea.svg"
