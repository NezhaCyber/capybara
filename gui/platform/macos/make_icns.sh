#!/bin/sh
# make_icns.sh <logo.png> <out.icns>
#
# macOS ships sips and iconutil, so the app icon needs no extra tooling: resize
# the committed PNG into the ten slots iconutil expects, then pack them.
set -eu

png=${1:?usage: make_icns.sh <logo.png> <out.icns>}
out=${2:?usage: make_icns.sh <logo.png> <out.icns>}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/capybara-icon.XXXXXX")
trap 'rm -rf "$tmp"' EXIT INT TERM

mkdir -p "$tmp/Capybara.iconset"

slot() {
    sips -z "$1" "$1" "$png" --out "$tmp/Capybara.iconset/$2" >/dev/null
}

slot 16 icon_16x16.png
slot 32 icon_16x16@2x.png
slot 32 icon_32x32.png
slot 64 icon_32x32@2x.png
slot 128 icon_128x128.png
slot 256 icon_128x128@2x.png
slot 256 icon_256x256.png
slot 512 icon_256x256@2x.png
slot 512 icon_512x512.png
slot 1024 icon_512x512@2x.png

iconutil -c icns "$tmp/Capybara.iconset" -o "$out"
echo "built $out"
