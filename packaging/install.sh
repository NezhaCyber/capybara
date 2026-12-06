#!/bin/sh
# install.sh -- put a released capybara on the PATH.
#
#   curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
#
# Downloads the release tarball for this machine, checks it against the
# published SHA256SUMS, and installs the binary. Nothing is executed until the
# checksum matches.
#
# Environment:
#   CAPYBARA_VERSION   release to install, default: the latest one
#   CAPYBARA_PREFIX    where to install, default: /usr/local
#   CAPYBARA_BASE      override the download base (file:// works, used in tests)
#   CAPYBARA_REPO      owner/name, default NezhaCyber/capybara
#
# Homebrew users do not need this; see docs/install.md.

set -eu

REPO=${CAPYBARA_REPO:-NezhaCyber/capybara}
VERSION=${CAPYBARA_VERSION:-}
PREFIX=${CAPYBARA_PREFIX:-/usr/local}

say()  { printf '%s\n' "$*"; }
die()  { printf 'install: %s\n' "$*" >&2; exit 1; }

need() {
    command -v "$1" >/dev/null 2>&1 || die "missing $1"
}

# ---------------------------------------------------------------------------
# this binary is useless anywhere else: Virtualization.framework is macOS on
# Apple Silicon, and nothing in the guest can be installed on the host

[ "$(uname -s)" = "Darwin" ] || die "capybara runs on macOS only (found $(uname -s))"
[ "$(uname -m)" = "arm64" ]  || die "capybara needs Apple Silicon (found $(uname -m))"

need curl
need tar
need shasum

if [ -z "$VERSION" ]; then
    [ -z "${CAPYBARA_BASE:-}" ] || die "set CAPYBARA_VERSION when CAPYBARA_BASE is used"

    api="https://api.github.com/repos/$REPO/releases/latest"
    VERSION=$(curl -fsSL "$api" \
        | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"v\{0,1\}\([^"]*\)".*/\1/p' \
        | head -1)
    [ -n "$VERSION" ] || die "could not read the latest release from $api"
fi

NAME="capybara-$VERSION-arm64"
BASE=${CAPYBARA_BASE:-https://github.com/$REPO/releases/download/v$VERSION}

say "capybara $VERSION for arm64"

TMP=$(mktemp -d "${TMPDIR:-/tmp}/capybara-install.XXXXXX")
trap 'rm -rf "$TMP"' EXIT INT TERM

say "  downloading $BASE/$NAME.tar.gz"
curl -fsSL "$BASE/$NAME.tar.gz" -o "$TMP/$NAME.tar.gz" || die "download failed"
curl -fsSL "$BASE/SHA256SUMS" -o "$TMP/SHA256SUMS" || die "checksum download failed"

want=$(awk -v n="$NAME.tar.gz" '$2 == n { print $1 }' "$TMP/SHA256SUMS")
[ -n "$want" ] || die "no entry for $NAME.tar.gz in SHA256SUMS"

got=$(shasum -a 256 "$TMP/$NAME.tar.gz" | awk '{ print $1 }')
[ "$want" = "$got" ] || die "checksum mismatch: expected $want, got $got"
say "  checksum ok"

tar -xzf "$TMP/$NAME.tar.gz" -C "$TMP"

# ---------------------------------------------------------------------------
# /usr/local normally needs root; fall back to sudo rather than failing with a
# bare permission error

as_root() {
    if [ -w "$(dirname "$1")" ] 2>/dev/null; then
        "$@"
    else
        say "  (using sudo for $PREFIX)"
        sudo "$@"
    fi
}

as_root install -d "$PREFIX/bin"
as_root install -m 0755 "$TMP/$NAME/bin/capybara" "$PREFIX/bin/capybara"

# The MCP server is a second binary in the same tarball. Older releases do not
# carry it, so its absence is not an error: the CLI is what was asked for.
if [ -f "$TMP/$NAME/bin/capybara-mcp" ]; then
    as_root install -m 0755 "$TMP/$NAME/bin/capybara-mcp" "$PREFIX/bin/capybara-mcp"
fi

# The binary is ad-hoc signed, which is enough for Virtualization.framework but
# not notarised, so Gatekeeper quarantines a downloaded copy. Clearing the
# attribute is the documented step, not a hidden workaround.
xattr -d com.apple.quarantine "$PREFIX/bin/capybara" 2>/dev/null || true
xattr -d com.apple.quarantine "$PREFIX/bin/capybara-mcp" 2>/dev/null || true

say ""
say "installed $PREFIX/bin/capybara"
"$PREFIX/bin/capybara" version 2>/dev/null | sed 's/^/  /' || true

case ":$PATH:" in
    *":$PREFIX/bin:"*) ;;
    *) say ""
       say "note: $PREFIX/bin is not on PATH" ;;
esac

say ""
say "next:"
say "  capybara start --kernel /path/to/Image --initrd /path/to/initramfs.cpio.gz"
say "  export DOCKER_HOST=unix://\$HOME/.capybara/docker.sock"
if [ -x "$PREFIX/bin/capybara-mcp" ]; then
    say ""
    say "to let an MCP client drive it, add this to its config:"
    "$PREFIX/bin/capybara-mcp" --print-config | sed 's/^/  /'
fi
