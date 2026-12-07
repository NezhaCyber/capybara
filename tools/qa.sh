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
row "unit checks" "$("$(dirname "$BIN")/unittest" 2>/dev/null | tail -1)"
row "integration checks" "$(sh tests/run.sh 2>&1 | tail -1)"
row "proxy self-test" "$("./$BIN" selftest 2>&1 | grep -c '^ok') checks"

echo
echo "runtime"
export HOME=$(mktemp -d "${TMPDIR:-/tmp}/capy-qa.XXXXXX")
trap 'rm -rf "$HOME"' EXIT INT TERM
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
