#!/bin/sh
# tests/mcp.sh -- the MCP server, driven over the transport a client uses.
#
# The session below is one message of every shape the server handles: the
# handshake, a notification that must stay unanswered, list calls, a tool that
# really runs the CLI, a tool that cannot, and the two error paths. The replies
# are then checked as JSON rather than as text, because the contract is JSON.
#
# HOME points at a scratch directory so the log tool sees a log that is not
# there -- that is the point of the logs case -- and the real ~/.capybara is
# never read.

set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
MCP=${MCP:-$ROOT/build/capybara-mcp}
CAPY=${CAPY:-$ROOT/build/capybara}

if [ ! -x "$MCP" ]; then
    printf 'mcp-test: no %s (run make mcp)\n' "$MCP" >&2
    exit 1
fi

TMP=$(mktemp -d "${TMPDIR:-/tmp}/capy-mcp.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT INT TERM

cat > "$TMP/session.jsonl" <<'SESSION'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"capy-test","version":"0"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"capybara_version","arguments":{}}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"capybara_logs","arguments":{"lines":3}}}
{"jsonrpc":"2.0","id":5,"method":"prompts/list"}
{"jsonrpc":"2.0","id":6,"method":"prompts/get","params":{"name":"setup"}}
{"jsonrpc":"2.0","id":7,"method":"resources/list"}
{"jsonrpc":"2.0","id":8,"method":"resources/read","params":{"uri":"capybara://reference/commands"}}
{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"capybara_nope"}}
{"jsonrpc":"2.0","id":10,"method":"no/such/method"}
{"jsonrpc":"2.0","id":11,"method":"ping"}

{"jsonrpc":"2.0","id":"s-1","method":"tools/call","params":{"name":"capybara_version","arguments":{}}}
SESSION

# LC_ALL pins the language for both passes: the server reads it before LANG,
# and the ambient environment of whoever runs the suite must not decide what
# the assertions below are allowed to expect.
HOME="$TMP" CAPYBARA_BIN="$CAPY" LC_ALL=C \
    "$MCP" < "$TMP/session.jsonl" > "$TMP/out.jsonl" 2> "$TMP/err"
srv_status=$?

if [ "$srv_status" -ne 0 ]; then
    printf 'FAIL server exited %s\n' "$srv_status" >&2
    sed 's/^/     /' "$TMP/err" | head -5
    exit 1
fi

python3 - "$TMP/out.jsonl" <<'PY'
import json
import sys

path = sys.argv[1]
raw = [l for l in open(path, encoding="utf-8").read().splitlines() if l.strip()]
try:
    msgs = [json.loads(l) for l in raw]
except json.JSONDecodeError as exc:
    print("FAIL a reply is not JSON: %s" % exc)
    print("     " + (raw[exc.lineno - 1][:200] if exc.lineno <= len(raw) else ""))
    sys.exit(1)

pass_ = 0
fail = 0


def ok(name):
    global pass_
    pass_ += 1
    print("ok   %s" % name)


def bad(name, detail=""):
    global fail
    fail += 1
    print("FAIL %s%s" % (name, (": " + detail) if detail else ""))


def check(name, cond, detail=""):
    ok(name) if cond else bad(name, detail)


# one notification and one blank line are in the session and must be silent
check("one reply per request", len(msgs) == 12, "got %d" % len(msgs))
ids = [m.get("id") for m in msgs]
want = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, "s-1"]
check("ids echoed in order", ids == want, "got %r" % (ids,))
check("every reply is jsonrpc 2.0", all(m.get("jsonrpc") == "2.0" for m in msgs))

init = msgs[0]["result"]
check("initialize names the protocol version",
      init.get("protocolVersion") == "2024-11-05", repr(init.get("protocolVersion")))
check("initialize names the server",
      init.get("serverInfo", {}).get("name") == "capybara", repr(init.get("serverInfo")))
check("initialize advertises tools",
      "tools" in init.get("capabilities", {}), repr(init.get("capabilities")))

tools = [t["name"] for t in msgs[1]["result"]["tools"]]
check("tools/list has eleven tools", len(tools) == 11, "%d: %r" % (len(tools), tools))
for name in ("capybara_start", "capybara_stop", "capybara_status", "capybara_ps",
             "capybara_stat", "capybara_doctor", "capybara_selftest", "capybara_bench",
             "capybara_version", "capybara_help", "capybara_logs"):
    check("tool %s is offered" % name, name in tools)

ver = msgs[2]["result"]
check("a tool call is not an error", ver.get("isError") is False, repr(ver.get("isError")))
check("a tool call returns the CLI output",
      "capybara" in ver["content"][0]["text"], repr(ver["content"][0]["text"][:60]))

logs = msgs[3]["result"]
check("the log tool reports a missing log",
      logs.get("isError") is True and "no log yet" in logs["content"][0]["text"],
      repr(logs["content"][0]["text"][:80]))

prompts = [p["name"] for p in msgs[4]["result"]["prompts"]]
check("prompts/list has three prompts", prompts == ["setup", "troubleshoot", "size-the-guest"],
      repr(prompts))
msg = msgs[5]["result"]["messages"][0]
check("prompts/get returns a user message",
      msg["role"] == "user" and msg["content"]["type"] == "text"
      and "capybara" in msg["content"]["text"], repr(msg["content"]["text"][:60]))

uris = [r["uri"] for r in msgs[6]["result"]["resources"]]
check("resources/list has four resources", len(uris) == 4, repr(uris))
check("resources/read returns markdown",
      msgs[7]["result"]["contents"][0]["text"].startswith("# capybara commands"),
      repr(msgs[7]["result"]["contents"][0]["text"][:40]))

check("an unknown tool is -32602",
      msgs[8]["error"]["code"] == -32602, repr(msgs[8].get("error")))
check("an unknown method is -32601",
      msgs[9]["error"]["code"] == -32601, repr(msgs[9].get("error")))
check("ping answers an empty result", msgs[10]["result"] == {}, repr(msgs[10].get("result")))
check("a string id comes back as a string", msgs[11]["id"] == "s-1", repr(msgs[11]["id"]))

print("\n%d passed, %d failed" % (pass_, fail))
sys.exit(1 if fail else 0)
PY

# Second pass: the same server, asked for Chinese. Only a few payloads are
# checked -- the full session is language-independent, the prose is not.
cat > "$TMP/session-zh.jsonl" <<'SESSION'
{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}
{"jsonrpc":"2.0","id":2,"method":"tools/list"}
{"jsonrpc":"2.0","id":3,"method":"prompts/get","params":{"name":"setup"}}
{"jsonrpc":"2.0","id":4,"method":"resources/read","params":{"uri":"capybara://reference/commands"}}
{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"capybara_nope"}}
SESSION

HOME="$TMP" CAPYBARA_BIN="$CAPY" LC_ALL=zh_CN.UTF-8 \
    "$MCP" < "$TMP/session-zh.jsonl" > "$TMP/out-zh.jsonl" 2> "$TMP/err-zh" || {
    printf 'FAIL chinese pass exited %s\n' "$?" >&2
    sed 's/^/     /' "$TMP/err-zh" | head -5
    exit 1
}

python3 - "$TMP/out-zh.jsonl" <<'PY'
import json
import sys

msgs = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8") if l.strip()]
pass_ = 0
fail = 0


def check(name, cond, detail=""):
    global pass_, fail
    if cond:
        pass_ += 1
        print("ok   %s" % name)
    else:
        fail += 1
        print("FAIL %s%s" % (name, (": " + detail) if detail else ""))


init = msgs[0]["result"]
check("zh: initialize carries Chinese instructions",
      "capybara" in init.get("instructions", "") and "虚拟机" in init.get("instructions", ""),
      repr(init.get("instructions", "")[:60]))

tools = msgs[1]["result"]["tools"]
ver = [t for t in tools if t["name"] == "capybara_version"][0]
check("zh: tool descriptions are Chinese", "打印" in ver["description"], repr(ver["description"][:40]))

start = [t for t in tools if t["name"] == "capybara_start"][0]
check("zh: schema descriptions are Chinese",
      "MiB" in start["inputSchema"]["properties"]["memory"]["description"]
      and "访客机" in start["inputSchema"]["properties"]["memory"]["description"],
      repr(start["inputSchema"]["properties"]["memory"]["description"][:40]))

body = msgs[2]["result"]["messages"][0]["content"]["text"]
check("zh: prompt bodies are Chinese", body.startswith("帮我把这台 Mac"), repr(body[:30]))

res = msgs[3]["result"]["contents"][0]["text"]
check("zh: resource bodies are Chinese", res.startswith("# capybara 命令"), repr(res[:30]))

err = msgs[4]["error"]["message"]
check("zh: error messages are Chinese", err == "没有这个工具", repr(err))

print("\n%d passed, %d failed" % (pass_, fail))
sys.exit(1 if fail else 0)
PY
