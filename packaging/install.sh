#!/bin/sh
# install.sh -- install a released capybara binary on macOS, Linux, or Termux.
#
#   curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
#
# Downloads the release tarball for this machine, checks it against the
# published SHA256SUMS, and installs capybara + capybara-mcp. Nothing is
# executed until the checksum matches.
#
# Environment:
#   CAPYBARA_VERSION   release to install, default: the latest one
#   CAPYBARA_PREFIX    where to install (default: $PREFIX on Termux, /usr/local elsewhere)
#   CAPYBARA_BASE      override the download base (file:// works, used in tests)
#   CAPYBARA_REPO      owner/name, default NezhaCyber/capybara
#
# Windows users: use packaging/install.ps1 (PowerShell).
# Homebrew users on macOS: brew tap NezhaCyber/tap && brew install capybara.

set -eu

REPO=${CAPYBARA_REPO:-NezhaCyber/capybara}
VERSION=${CAPYBARA_VERSION:-}

say()  { printf '%s\n' "$*"; }
die()  { printf 'install: %s\n' "$*" >&2; exit 1; }

need() {
    command -v "$1" >/dev/null 2>&1 || die "missing $1"
}

sha256_file() {
    if command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{ print $1 }'
    elif command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{ print $1 }'
    else
        die "missing shasum or sha256sum"
    fi
}

OS=$(uname -s)
RAW_ARCH=$(uname -m)
IS_TERMUX=0

case "$RAW_ARCH" in
    arm64|aarch64) ARCH="arm64" ;;
    x86_64|amd64)  ARCH="amd64" ;;
    *)             die "unsupported architecture: $RAW_ARCH" ;;
esac

case "$OS" in
    Darwin)
        [ "$ARCH" = "arm64" ] || die "capybara on macOS requires Apple Silicon (found $RAW_ARCH)"
        PLAT="macos"
        ;;
    Linux)
        if [ -n "${TERMUX_VERSION:-}" ] || [ "$(uname -o 2>/dev/null || true)" = "Android" ] || \
           case "${PREFIX:-}" in *com.termux*) true ;; *) false ;; esac; then
            IS_TERMUX=1
            PLAT="termux"
        else
            PLAT="linux"
        fi
        ;;
    *)
        die "unsupported OS: $OS (on Windows, run packaging/install.ps1 in PowerShell)"
        ;;
esac

if [ -n "${CAPYBARA_PREFIX:-}" ]; then
    INSTALL_PREFIX="$CAPYBARA_PREFIX"
elif [ "$IS_TERMUX" -eq 1 ]; then
    INSTALL_PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
else
    INSTALL_PREFIX="/usr/local"
fi

need curl
need tar

if [ -z "$VERSION" ]; then
    [ -z "${CAPYBARA_BASE:-}" ] || die "set CAPYBARA_VERSION when CAPYBARA_BASE is used"

    api="https://api.github.com/repos/$REPO/releases/latest"
    VERSION=$(curl -fsSL "$api" \
        | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"v\{0,1\}\([^"]*\)".*/\1/p' \
        | head -1)
    [ -n "$VERSION" ] || die "could not read the latest release from $api"
fi

if [ "$PLAT" = "macos" ]; then
    NAME="capybara-$VERSION-arm64"
else
    NAME="capybara-$VERSION-$PLAT-$ARCH"
fi

BASE=${CAPYBARA_BASE:-https://github.com/$REPO/releases/download/v$VERSION}

say "capybara $VERSION for $PLAT/$ARCH"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/capybara-install.XXXXXX")
trap 'rm -rf "$TMP"' EXIT INT TERM

say "  downloading $BASE/$NAME.tar.gz"
curl -fsSL "$BASE/$NAME.tar.gz" -o "$TMP/$NAME.tar.gz" || die "download failed"
curl -fsSL "$BASE/SHA256SUMS" -o "$TMP/SHA256SUMS" || die "checksum download failed"

want=$(awk -v n="$NAME.tar.gz" '$2 == n { print $1 }' "$TMP/SHA256SUMS")
[ -n "$want" ] || die "no entry for $NAME.tar.gz in SHA256SUMS"

got=$(sha256_file "$TMP/$NAME.tar.gz")
[ "$want" = "$got" ] || die "checksum mismatch: expected $want, got $got"
say "  checksum ok"

tar -xzf "$TMP/$NAME.tar.gz" -C "$TMP"

as_root() {
    if [ "$IS_TERMUX" -eq 1 ] || [ -w "$INSTALL_PREFIX/bin" ] 2>/dev/null || [ -w "$INSTALL_PREFIX" ] 2>/dev/null; then
        "$@"
    elif command -v sudo >/dev/null 2>&1; then
        say "  (using sudo for $INSTALL_PREFIX)"
        sudo "$@"
    else
        "$@"
    fi
}

as_root install -d "$INSTALL_PREFIX/bin"
as_root install -m 0755 "$TMP/$NAME/bin/capybara" "$INSTALL_PREFIX/bin/capybara"

if [ -f "$TMP/$NAME/bin/capybara-mcp" ]; then
    as_root install -m 0755 "$TMP/$NAME/bin/capybara-mcp" "$INSTALL_PREFIX/bin/capybara-mcp"
fi

if [ "$PLAT" = "macos" ]; then
    xattr -d com.apple.quarantine "$INSTALL_PREFIX/bin/capybara" 2>/dev/null || true
    xattr -d com.apple.quarantine "$INSTALL_PREFIX/bin/capybara-mcp" 2>/dev/null || true
fi

say ""
say "installed $INSTALL_PREFIX/bin/capybara"
"$INSTALL_PREFIX/bin/capybara" version 2>/dev/null | sed 's/^/  /' || true

case ":$PATH:" in
    *":$INSTALL_PREFIX/bin:"*) ;;
    *) say ""
       say "note: $INSTALL_PREFIX/bin is not on PATH" ;;
esac

say ""
say "next:"
if [ "$PLAT" = "termux" ]; then
    say "  pkg install qemu-system-aarch64-headless docker"
    say "  capybara doctor"
    say "  capybara start"
elif [ "$PLAT" = "linux" ]; then
    say "  capybara doctor"
    say "  capybara start        # QEMU/KVM VM (or: capybara start --backend native)"
else
    say "  capybara start"
fi
say "  export DOCKER_HOST=unix://\$HOME/.capybara/docker.sock"
if [ -x "$INSTALL_PREFIX/bin/capybara-mcp" ]; then
    say ""
    say "to let an MCP client drive it, add this to its config:"
    "$INSTALL_PREFIX/bin/capybara-mcp" --print-config | sed 's/^/  /'
fi
