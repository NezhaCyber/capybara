#!/bin/sh
# tools/qa.sh -- measure what the thing costs and what it does.
#
# Everything printed here comes from running the binary, not from a design
# document. The numbers are machine specific; the header records the machine so
# a future run can be compared honestly.

set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

BIN=build/capybara
[ -x "$BIN" ] || { echo "no binary at $BIN; run make first" >&2; exit 1; }

row() { printf '  %-26s %s\n' "$1" "$2"; }

echo
echo "capybara QA"
os_desc=$(sw_vers -productVersion 2>/dev/null || uname -sr)
cpu_desc=$(sysctl -n machdep.cpu.brand_string 2>/dev/null || awk -F': ' '/model name/{print $2; exit}' /proc/cpuinfo 2>/dev/null || uname -m)
echo "  $(uname -m) · $os_desc · $cpu_desc"
echo "  built $(date -r "$BIN" '+%Y-%m-%d %H:%M')"

echo
echo "build"
size=$(stat -c%s "$BIN" 2>/dev/null || stat -f%z "$BIN")
row "binary size" "$((size / 1024)) KiB"
bss_hex=$(otool -l "$BIN" 2>/dev/null | awk '/sectname __bss/{n=1} n && /size 0x/{print $2; exit}')
if [ -n "${bss_hex:-}" ]; then
    bss=$(printf '%d' "$bss_hex")
    row "static memory (__bss)" "$((bss / 1024)) KiB"
elif command -v size >/dev/null 2>&1; then
    bss=$(size "$BIN" 2>/dev/null | awk 'NR==2{print $3}')
    [ -n "${bss:-}" ] && row "static memory (.bss)" "$((bss / 1024)) KiB"
fi

echo
echo "tests"
QA_TMP=$(mktemp -d "${TMPDIR:-/tmp}/capy-qa-out.XXXXXX")
QA_HOME=""
trap 'rm -rf "$QA_TMP" ${QA_HOME:+"$QA_HOME"}' EXIT INT TERM
UNIT_OUT="$QA_TMP/unit.txt"
INT_OUT="$QA_TMP/int.txt"
SELF_OUT="$QA_TMP/selftest.txt"

unit_rc=0
"$(dirname "$BIN")/unittest" --no-color >"$UNIT_OUT" 2>&1 || unit_rc=$?
row "unit checks" "$(tail -1 "$UNIT_OUT")"
if [ "$unit_rc" -ne 0 ]; then
    echo "  unit test failures:"
    grep -E 'FAIL|diagnostic:' "$UNIT_OUT" | sed 's/^/    /'
fi

echo
echo "unit suites (QA breakdown)"
awk '/^  Suite /,/^====/' "$UNIT_OUT" | grep -v '^====' | sed 's/^/  /'
if [ "${QA_VERBOSE:-0}" = "1" ]; then
    echo
    echo "unit trace (verbose)"
    sed 's/^/  /' "$UNIT_OUT"
fi

echo
int_rc=0
env -u LC_ALL -u LC_MESSAGES LANG=en_US.UTF-8 sh tests/run.sh >"$INT_OUT" 2>&1 || int_rc=$?
row "integration checks" "$(tail -1 "$INT_OUT")"
if [ "$int_rc" -ne 0 ]; then
    echo "  integration failures:"
    grep '^FAIL' "$INT_OUT" | sed 's/^/    /'
fi

self_rc=0
"./$BIN" selftest >"$SELF_OUT" 2>&1 || self_rc=$?
row "proxy self-test" "$(grep -c '^ok' "$SELF_OUT") checks"

echo
echo "runtime"
QA_HOME=$(mktemp -d "${TMPDIR:-/tmp}/capy-qa.XXXXXX")
export HOME="$QA_HOME"
mkdir -p "$HOME/.capybara"
printf '\037\213\010\000' >"$HOME/.capybara/vmlinuz"

start=$(python3 -c 'import time; print(time.time())')
"./$BIN" start --no-vm >/dev/null 2>&1
for _ in $(seq 1 200); do
    if "./$BIN" status >/dev/null 2>&1; then break; fi
    sleep 0.01
done
ready=$(python3 -c 'import time; print(time.time())')
row "daemon ready" "$(python3 -c "print(f'{($ready-$start)*1000:.0f} ms')")"

pid=$(cat "$HOME/.capybara/capybara.pid" 2>/dev/null || echo 0)
if [ "$pid" != "0" ]; then
    rss=$(ps -o rss= -p "$pid" 2>/dev/null | tr -d ' ')
    [ -n "${rss:-}" ] && row "idle resident set" "$((rss / 1024)) MiB"
fi

rtt=$(python3 - "$HOME" "$ROOT/$BIN" <<'PY'
import subprocess, sys, time
home, bin = sys.argv[1], sys.argv[2]
env = {"HOME": home, "PATH": "/usr/bin:/bin"}
n = 20
t0 = time.time()
for _ in range(n):
    subprocess.run([bin, "status"], env=env, capture_output=True)
print(f"{(time.time() - t0) / n * 1000:.1f}")
PY
)
row "status round trip" "$rtt ms (includes process spawn)"

echo
echo "data plane"
"./$BIN" bench | sed 's/^/  /'

"./$BIN" stop >/dev/null 2>&1 || true

echo
echo "  The throughput figure is the proxy: write, pump through the rings, read."
echo "  It is not a container pull and not a dockerd measurement."

if [ "$unit_rc" -ne 0 ] || [ "$int_rc" -ne 0 ] || [ "$self_rc" -ne 0 ]; then
    exit 1
fi
