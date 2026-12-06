#!/bin/sh
# tests/run.sh -- what actually works, checked against a real binary.
#
# Every case runs with its own $HOME so the suite never touches the real
# ~/.capybara. Anything that needs a guest VM is out of scope here: the VMM is
# checked by `capybara selftest` for the data plane and by hand for the
# configuration, because booting a guest needs a kernel image and the
# com.apple.security.virtualization entitlement.

set -u

BIN=${BIN:-build/capybara}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BIN="$ROOT/$BIN"

pass=0
fail=0

ok()   { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
bad()  { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; }

check_status() {          # check_status <expect> <desc> <cmd...>
    want=$1; desc=$2; shift 2
    "$@" >/tmp/capy-test-out 2>/tmp/capy-test-err
    got=$?
    if [ "$got" -eq "$want" ]; then ok "$desc"; else
        bad "$desc (exit $got, wanted $want)"
        sed 's/^/     /' /tmp/capy-test-err | head -5
    fi
}

check_grep() {            # check_grep <pattern> <desc> <file>
    if grep -q "$1" "$3" 2>/dev/null; then
        ok "$2"
    else
        bad "$2"
        sed 's/^/     | /' "$3" 2>/dev/null | head -8
    fi
}

[ -x "$BIN" ] || { echo "no binary at $BIN, run make first"; exit 1; }

HOME=$(mktemp -d /tmp/capy-test.XXXXXX) || exit 1
export HOME
trap 'rm -rf "$HOME"' EXIT INT TERM

echo "# cli surface"
check_status 0 "version exits 0" "$BIN" version
"$BIN" version >/tmp/capy-test-out 2>&1
check_grep '^capybara [0-9]' "version prints a version" /tmp/capy-test-out

check_status 0 "help exits 0" "$BIN" help
"$BIN" help >/tmp/capy-test-out 2>&1
check_grep 'capybara <command> \[options\]' "help shows usage" /tmp/capy-test-out
check_grep 'docker.sock' "help names the docker socket" /tmp/capy-test-out

check_status 2 "unknown verb exits 2" "$BIN" not-a-verb
check_status 2 "no verb exits 2" "$BIN"

echo "# localization"
# These cases are about LANG specifically, so LC_ALL and LC_MESSAGES have to be
# out of the way: either one outranks it by design, and a CI image that exports
# LC_ALL=en_US.UTF-8 would otherwise turn every Chinese assertion into an
# English one. The last case inverts it and lets the device decide.
env -u LC_ALL -u LC_MESSAGES LANG=en_US.UTF-8 "$BIN" help >/tmp/capy-test-out 2>&1
check_grep 'capybara <command> \[options\]' "LANG=en gets English help" /tmp/capy-test-out
env -u LC_ALL -u LC_MESSAGES LANG=zh_CN.UTF-8 "$BIN" help >/tmp/capy-test-out 2>&1
check_grep 'capybara <命令>' "LANG=zh gets Chinese help" /tmp/capy-test-out
env -u LC_ALL -u LC_MESSAGES LANG=zh_CN.UTF-8 "$BIN" bogus >/dev/null 2>/tmp/capy-test-err
check_grep '未知命令' "LANG=zh localizes errors" /tmp/capy-test-err
env -u LANG -u LC_ALL -u LC_MESSAGES "$BIN" help >/tmp/capy-test-out 2>&1
check_grep 'capybara · ' "with no locale set the device decides" /tmp/capy-test-out
env -u LC_ALL -u LC_MESSAGES LANG=zh_CN.UTF-8 "$BIN" stat >/dev/null 2>/tmp/capy-test-err
check_grep '守护进程' "LANG=zh localizes the not-running message" /tmp/capy-test-err

echo "# paths"
[ -d "$HOME/.capybara" ] && ok "created \$HOME/.capybara" || bad "created \$HOME/.capybara"
mode=$(stat -f '%Lp' "$HOME/.capybara" 2>/dev/null)
[ "$mode" = "700" ] && ok "state directory is 0700" || bad "state directory mode is $mode"

echo "# data plane"
"$BIN" selftest >/tmp/capy-test-out 2>&1
if [ $? -eq 0 ]; then ok "selftest passes"; else
    bad "selftest failed"
    sed 's/^/     /' /tmp/capy-test-out
fi
check_grep 'ok   client to guest' "bytes cross to the guest" /tmp/capy-test-out
check_grep 'ok   guest to client' "bytes cross to the host" /tmp/capy-test-out
check_grep 'ok   byte accounting' "byte counters agree" /tmp/capy-test-out

echo "# control plane down"
check_status 1 "status without a daemon exits 1" "$BIN" status
check_status 1 "ps without a daemon exits 1" "$BIN" ps
check_status 1 "stop without a daemon exits 1" "$BIN" stop

echo "# start refuses a bad kernel"
printf 'this is not a kernel' >"$HOME/.capybara/vmlinuz"
"$BIN" start >/tmp/capy-test-out 2>/tmp/capy-test-err
[ $? -eq 1 ] && ok "start rejects a non-kernel file" || bad "start accepted a bogus kernel"
check_grep 'no kernel image at' "error names the kernel path" /tmp/capy-test-err

echo "# guest readiness"
# the stub kernel satisfies the start-time check so the initramfs warning is
# actually reached
printf '\037\213\010\000' >"$HOME/.capybara/vmlinuz"
LANG=en_US.UTF-8 "$BIN" start --no-vm >/dev/null 2>/tmp/capy-test-err
check_grep 'no initramfs' "start says why the guest will panic" /tmp/capy-test-err
"$BIN" stop >/dev/null 2>&1
sleep 1

echo "# daemon lifecycle"
# gzip magic is enough for the sanity check; --no-vm skips the guest entirely
printf '\037\213\010\000' >"$HOME/.capybara/vmlinuz"
check_status 0 "start detaches" "$BIN" start --no-vm
"$BIN" start --no-vm >/dev/null 2>&1
[ $? -eq 0 ] && ok "second start is a no-op" || bad "second start errored"

[ -S "$HOME/.capybara/control.sock" ] && ok "control socket exists" || bad "control socket missing"
[ -S "$HOME/.capybara/docker.sock" ]  && ok "docker socket exists"  || bad "docker socket missing"
[ -f "$HOME/.capybara/capybara.pid" ] && ok "pid file exists"       || bad "pid file missing"

"$BIN" status >/tmp/capy-test-out 2>&1
check_grep '^state *:' "status reports a state" /tmp/capy-test-out
check_grep '^pid *:' "status reports a pid" /tmp/capy-test-out
check_grep '^cpus *: 4' "status reports the default cpu count" /tmp/capy-test-out
check_grep '^mem *: 4096' "status reports the default memory size" /tmp/capy-test-out

"$BIN" ps >/tmp/capy-test-out 2>&1
check_grep '^name *: capybara' "ps lists the machine" /tmp/capy-test-out

"$BIN" stat >/tmp/capy-test-out 2>&1
check_grep '^rss_kb *:' "stat reports resident memory" /tmp/capy-test-out
check_grep '^rss_peak_kb *:' "stat reports peak memory" /tmp/capy-test-out
check_grep '^uptime_s *:' "stat reports uptime" /tmp/capy-test-out
check_grep '^slots *: 16' "stat reports the connection table size" /tmp/capy-test-out
check_grep '^kernel *:' "stat reports the kernel path" /tmp/capy-test-out

"$BIN" --stat >/tmp/capy-test-out 2>&1
check_grep '^rss_kb *:' "--stat is the same report" /tmp/capy-test-out
check_status 0 "the daemon survives a stat" "$BIN" status

check_status 0 "stop exits 0" "$BIN" stop
sleep 1

[ -e "$HOME/.capybara/capybara.pid" ] && bad "pid file survived stop" || ok "pid file removed on stop"
[ -e "$HOME/.capybara/control.sock" ] && bad "control socket survived stop" || ok "control socket removed on stop"
[ -e "$HOME/.capybara/docker.sock" ]  && bad "docker socket survived stop"  || ok "docker socket removed on stop"
check_status 1 "status after stop exits 1" "$BIN" status

echo "# log"
check_grep 'daemon up' "daemon logged its startup" "$HOME/.capybara/capybara.log"
check_grep 'VM start skipped' "log records --no-vm" "$HOME/.capybara/capybara.log"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
