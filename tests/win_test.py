#!/usr/bin/env python3
"""Cross-platform integration and MCP test suite (designed for Windows CI and portable verification)."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EXE = ".exe" if os.name == "nt" else ""
BIN = ROOT / "build" / f"capybara{EXE}"
MCP = ROOT / "build" / f"capybara-mcp{EXE}"

passed = 0
failed = 0


def ok(name: str) -> None:
    global passed
    passed += 1
    print(f"ok   {name}")


def bad(name: str, detail: str = "") -> None:
    global failed
    failed += 1
    print(f"FAIL {name}{(': ' + detail) if detail else ''}")


def check(name: str, cond: bool, detail: str = "") -> None:
    if cond:
        ok(name)
    else:
        bad(name, detail)


def run_cmd(args, env, stdin_data=None):
    return subprocess.run(
        args,
        env=env,
        input=stdin_data,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=30,
    )


def test_cli() -> None:
    tmp = tempfile.mkdtemp(prefix="capy-win-test-")
    try:
        base_env = os.environ.copy()
        base_env["HOME"] = tmp
        base_env["USERPROFILE"] = tmp
        base_env.pop("LC_ALL", None)
        base_env.pop("LC_MESSAGES", None)
        base_env["LANG"] = "en_US.UTF-8"

        print("# cli surface")
        r = run_cmd([str(BIN), "version"], base_env)
        check("version exits 0", r.returncode == 0, f"got {r.returncode}")
        check("version prints a version", r.stdout.startswith("capybara "), repr(r.stdout[:40]))

        r = run_cmd([str(BIN), "help"], base_env)
        check("help exits 0", r.returncode == 0)
        check("help shows usage", "capybara <command> [options]" in r.stdout)
        check("help names docker.sock", "docker.sock" in r.stdout)

        r = run_cmd([str(BIN), "not-a-verb"], base_env)
        check("unknown verb exits 2", r.returncode == 2)
        r = run_cmd([str(BIN)], base_env)
        check("no verb exits 2", r.returncode == 2)

        print("# localization")
        zh_env = base_env.copy()
        zh_env["LANG"] = "zh_CN.UTF-8"
        r = run_cmd([str(BIN), "help"], zh_env)
        check("LANG=zh gets Chinese help", "capybara <命令>" in r.stdout)
        r = run_cmd([str(BIN), "bogus"], zh_env)
        check("LANG=zh localizes errors", "未知命令" in r.stderr)

        print("# data plane")
        r = run_cmd([str(BIN), "selftest"], base_env)
        check("selftest passes", r.returncode == 0, r.stdout + r.stderr)
        check("bytes cross to guest", "ok   client to guest" in r.stdout)
        check("bytes cross to host", "ok   guest to client" in r.stdout)
        check("byte counters agree", "ok   byte accounting" in r.stdout)

        print("# control plane down")
        for verb in ("status", "ps", "stop"):
            r = run_cmd([str(BIN), verb], base_env)
            check(f"{verb} without daemon exits 1", r.returncode == 1)

        print("# bad kernel check")
        capy_dir = Path(tmp) / ".capybara"
        capy_dir.mkdir(parents=True, exist_ok=True)
        (capy_dir / "vmlinuz").write_bytes(b"this is not a kernel")
        r = run_cmd([str(BIN), "start", "--backend", "qemu"], base_env)
        check("start rejects bogus kernel", r.returncode == 1)
        check("error names kernel path", "no kernel image at" in r.stderr)

        print("# daemon lifecycle")
        (capy_dir / "vmlinuz").write_bytes(b"\x1f\x8b\x08\x00")
        r = run_cmd([str(BIN), "start", "--no-vm", "--backend", "qemu"], base_env)
        check("start detaches", r.returncode == 0, r.stdout + r.stderr)

        r = run_cmd([str(BIN), "start", "--no-vm", "--backend", "qemu"], base_env)
        check("second start is a no-op", r.returncode == 0)

        r = run_cmd([str(BIN), "status"], base_env)
        check("status exits 0", r.returncode == 0, r.stderr)
        check("status reports state", "state" in r.stdout)
        check("status reports cpus 4", "4" in r.stdout)
        check("status reports mem 4096", "4096" in r.stdout)

        r = run_cmd([str(BIN), "ps"], base_env)
        check("ps lists capybara", "capybara" in r.stdout)

        r = run_cmd([str(BIN), "stat"], base_env)
        check("stat reports rss_kb", "rss_kb" in r.stdout)
        check("stat reports slots 16", "16" in r.stdout)
        check("stat reports platform", "platform" in r.stdout)

        r = run_cmd([str(BIN), "stop"], base_env)
        check("stop exits 0", r.returncode == 0, r.stderr)
        time.sleep(0.5)

        r = run_cmd([str(BIN), "status"], base_env)
        check("status after stop exits 1", r.returncode == 1)

        log_text = (capy_dir / "capybara.log").read_text(encoding="utf-8", errors="replace")
        check("daemon logged startup", "daemon up" in log_text)
        check("log records --no-vm", "VM start skipped" in log_text)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def test_mcp() -> None:
    tmp = tempfile.mkdtemp(prefix="capy-win-mcp-")
    try:
        session = "\n".join([
            '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"capy-test","version":"0"}}}',
            '{"jsonrpc":"2.0","method":"notifications/initialized"}',
            '{"jsonrpc":"2.0","id":2,"method":"tools/list"}',
            '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"capybara_version","arguments":{}}}',
            '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"capybara_logs","arguments":{"lines":3}}}',
            '{"jsonrpc":"2.0","id":5,"method":"prompts/list"}',
            '{"jsonrpc":"2.0","id":6,"method":"prompts/get","params":{"name":"setup"}}',
            '{"jsonrpc":"2.0","id":7,"method":"resources/list"}',
            '{"jsonrpc":"2.0","id":8,"method":"resources/read","params":{"uri":"capybara://reference/commands"}}',
            '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"capybara_nope"}}',
            '{"jsonrpc":"2.0","id":10,"method":"no/such/method"}',
            '{"jsonrpc":"2.0","id":11,"method":"ping"}',
            "",
            '{"jsonrpc":"2.0","id":"s-1","method":"tools/call","params":{"name":"capybara_version","arguments":{}}}',
        ]) + "\n"

        env = os.environ.copy()
        env["HOME"] = tmp
        env["USERPROFILE"] = tmp
        env["CAPYBARA_BIN"] = str(BIN)
        env["LC_ALL"] = "C"

        print("# mcp server (en)")
        r = run_cmd([str(MCP)], env, stdin_data=session)
        check("mcp exits 0", r.returncode == 0, r.stderr)
        msgs = [json.loads(line) for line in r.stdout.splitlines() if line.strip()]
        check("one reply per request", len(msgs) == 12, f"got {len(msgs)}")
        check("ids echoed in order", [m.get("id") for m in msgs] == [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, "s-1"])
        check("tools/list has 11 tools", len(msgs[1]["result"]["tools"]) == 11)
        check("capybara_version output returned", "capybara" in msgs[2]["result"]["content"][0]["text"])
        check("missing log reports error", msgs[3]["result"]["isError"] is True)
        check("unknown tool is -32602", msgs[8]["error"]["code"] == -32602)
        check("unknown method is -32601", msgs[9]["error"]["code"] == -32601)
        check("ping returns empty object", msgs[10]["result"] == {})
        check("string id preserved", msgs[11]["id"] == "s-1")

        print("# mcp server (zh)")
        env["LC_ALL"] = "zh_CN.UTF-8"
        zh_sess = "\n".join([
            '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}',
            '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"capybara_nope"}}',
        ]) + "\n"
        r = run_cmd([str(MCP)], env, stdin_data=zh_sess)
        check("mcp zh exits 0", r.returncode == 0, r.stderr)
        zmsgs = [json.loads(line) for line in r.stdout.splitlines() if line.strip()]
        check("zh instructions present", "虚拟机" in zmsgs[0]["result"]["instructions"])
        check("zh error message", zmsgs[1]["error"]["message"] == "没有这个工具")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main() -> int:
    mcp_only = "--mcp-only" in sys.argv
    if not mcp_only:
        test_cli()
    test_mcp()
    print(f"\n{passed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
