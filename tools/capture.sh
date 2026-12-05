#!/bin/sh
# tools/capture.sh -- record what the binary actually prints, for the docs.
#
# Writes plain text sessions into docs/captures/. Lines starting with "$ " are
# commands; tools/render_terminal.py draws them with a prompt. Keeping this
# separate from the renderer means the images can be regenerated when the
# behaviour changes, and a reviewer can read the session without opening a PNG.

set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

BIN=build/capybara
CAP=docs/captures
mkdir -p "$CAP"

[ -x "$BIN" ] || { echo "no binary at $BIN; run make first" >&2; exit 1; }

# The captures are part of the English documentation, so pin the locale: on a
# Chinese machine the CLI would otherwise answer in Chinese and the images
# would flip language. Menlo has no CJK glyphs either. LANG only: setting
# LC_ALL would override the per-case LANG=zh_CN.UTF-8 the localization tests
# pass to the binary and turn three of them into failures.
unset LC_ALL LC_MESSAGES
export LANG=en_US.UTF-8

# A throwaway home so nothing here can read or write the real ~/.capybara.
DEMO_HOME=$(mktemp -d /tmp/capybara-demo.XXXXXX)
export HOME="$DEMO_HOME"
mkdir -p "$DEMO_HOME/.capybara"
# enough of a header for the start-time kernel check to accept it
printf '\037\213\010\000' >"$DEMO_HOME/.capybara/vmlinuz"

# ---------------------------------------------------------------------------
# quickstart: build, start, inspect, stop
{
    echo '$ make'
    # force one unit so the capture shows a real build rather than "up to date"
    touch src/sys/mem.s
    # long command lines get elided in the middle so the image stays readable;
    # the "..." is the only editorialising this capture does
    make --no-print-directory host 2>&1 | sed 's|^clang -arch arm64 [^ ]*|<clang>|' \
        | awk '{ if (length($0) > 74) print substr($0,1,44) " ... " substr($0,length($0)-24); else print }'
    echo '$ ./build/capybara start --no-vm'
    "$BIN" start --no-vm 2>&1
    echo '$ ./build/capybara status'
    "$BIN" status 2>&1
    echo '$ ./build/capybara ps'
    "$BIN" ps 2>&1
    echo '$ ./build/capybara stop'
    "$BIN" stop 2>&1
} | perl -pe 's/\e\[[0-9;]*m//g' >"$CAP/quickstart.txt"

# ---------------------------------------------------------------------------
# selftest: the proxy data plane without a VM
{
    echo '$ ./build/capybara selftest'
    "$BIN" selftest 2>&1
} >"$CAP/selftest.txt"

# ---------------------------------------------------------------------------
# suite: both layers, trimmed to the last lines so the image stays readable.
# The unit run's own summary line is inside the window, so nothing is hidden
# about what ran -- only the per-check lines above it are cut.
{
    echo '$ make test'
    make --no-print-directory test 2>&1 | tail -n 46
} >"$CAP/suite.txt"

# ---------------------------------------------------------------------------
# help: the hero image. Generated like the rest now, so the screenshot cannot
# drift from the binary's actual help text.
{
    echo '$ ./build/capybara help'
    "$BIN" help 2>&1
} >"$CAP/help.txt"

echo "wrote:"
for f in "$CAP"/*.txt; do
    printf '  %s (%s lines)\n' "$f" "$(wc -l <"$f" | tr -d ' ')"
done
