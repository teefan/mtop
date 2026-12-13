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
  --skip-build        use MTOP_BIN or the existing build/mtop-release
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
    rm -f "$BIN_DIR/mtop" "$APP_DIR/mtop.desktop" "$ICON_DIR/mtop.svg"
    echo "removed MTop from $PREFIX"
    exit 0
fi

BIN="${MTOP_BIN:-}"
if [ -z "$BIN" ]; then
    if [ "$SKIP_BUILD" = "1" ] && [ -x "$ROOT/build/mtop-release" ]; then
        BIN="$ROOT/build/mtop-release"
    else
        # shellcheck disable=SC1091
        source "$ROOT/toolchain.env"
        TMP="$(mktemp -d "${TMPDIR:-/tmp}/mtop-install-XXXXXX")"
        trap 'rm -rf "$TMP"' EXIT
        "$MTC_BIN" build "$ROOT" --profile release -o "$TMP/mtop"
        BIN="$TMP/mtop"
    fi
fi

[ -x "$BIN" ] || { echo "install.sh: not executable: $BIN" >&2; exit 1; }

install -Dm755 "$BIN" "$BIN_DIR/mtop"
install -Dm644 "$ROOT/packaging/mtop.desktop" "$APP_DIR/mtop.desktop"
install -Dm644 "$ROOT/packaging/mtop.svg" "$ICON_DIR/mtop.svg"

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APP_DIR" >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q "$PREFIX/share/icons/hicolor" >/dev/null 2>&1 || true
fi

echo "installed MTop to $PREFIX"
echo "  $BIN_DIR/mtop"
echo "  $APP_DIR/mtop.desktop"
echo "  $ICON_DIR/mtop.svg"
