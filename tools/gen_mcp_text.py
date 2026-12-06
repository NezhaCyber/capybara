#!/usr/bin/env python3
"""Generate src/mcp/text.s: the static MCP payloads.

Kept as a one-shot generator rather than a checked-in build step because the
output is data: the payloads are reviewed as assembly in the tree, and the
site/test suite only ever reads the generated file. Run from the repo root:

    python3 tools/gen_mcp_text.py
"""

import json

WIDTH = 96


def d(o):
    return json.dumps(o, separators=(",", ":"), ensure_ascii=False)


empty_schema = {"type": "object", "properties": {}, "additionalProperties": False}

tools = [
    ("capybara_version",
     "Print the installed capybara version. Run this first to confirm the binary is on PATH.",
     empty_schema),
    ("capybara_doctor",
     "Check the whole chain: docker CLI, compose plugin, buildx, guest image, daemon, the "
     "capybara socket and the docker context. Prints the fix next to anything missing. Start "
     "here when something does not work.",
     empty_schema),
    ("capybara_status",
     "Report daemon state: whether the guest is running, its pid, vCPU count and memory.",
     empty_schema),
    ("capybara_start",
     "Start the guest VM and the socket proxy. Returns in about 100 ms; the first docker command "
     "waits for the engine. cpus and memory size the guest and only take effect at start time.",
     {"type": "object",
      "properties": {
          "cpus": {"type": "integer", "minimum": 1, "maximum": 32,
                   "description": "vCPU count, default 4"},
          "memory": {"type": "integer", "minimum": 512, "maximum": 262144,
                     "description": "guest memory in MiB, not GiB: 8 GiB is 8192, default 4096"}},
      "additionalProperties": False}),
    ("capybara_stop",
     "Ask the guest to stop. The docker context stays on capybara afterwards, so docker commands "
     "fail loudly instead of hitting another daemon.",
     empty_schema),
    ("capybara_ps",
     "List the containers the guest engine knows about, through the capybara socket.",
     empty_schema),
    ("capybara_stat",
     "One block of numbers: memory, uptime, connection count and the paths in use.",
     empty_schema),
    ("capybara_logs",
     "Tail the host log and the guest console, which share one file at ~/.capybara/capybara.log.",
     {"type": "object",
      "properties": {
          "lines": {"type": "integer", "minimum": 1, "maximum": 2000,
                    "description": "trailing lines to return, default 80"}},
      "additionalProperties": False}),
    ("capybara_selftest",
     "Drive the socket proxy over a socketpair, without a VM. A failure here is a proxy bug, not "
     "an environment problem.",
     empty_schema),
    ("capybara_bench",
     "Push 16 MiB through the proxy and report MiB/s. Measures the host-side data path only, not "
     "image pulls or container starts.",
     empty_schema),
    ("capybara_help",
     "Print the full command line help, including every option.",
     empty_schema),
]

tools_json = {"tools": [{"name": n, "description": t, "inputSchema": s} for n, t, s in tools]}

prompts_json = {"prompts": [
    {"name": "setup",
     "description": "Install capybara and get the first container running on this Mac",
     "arguments": []},
    {"name": "troubleshoot",
     "description": "Work out why docker cannot reach the capybara socket",
     "arguments": []},
    {"name": "size-the-guest",
     "description": "Pick --cpus and --memory for this machine",
     "arguments": []},
]}

resources_json = {"resources": [
    {"uri": "capybara://reference/commands", "name": "Command reference",
     "description": "Every capybara command, its options and what it changes",
     "mimeType": "text/markdown"},
    {"uri": "capybara://reference/config", "name": "Configuration and paths",
     "description": "Where state lives, what can be configured, and what cannot",
     "mimeType": "text/markdown"},
    {"uri": "capybara://reference/troubleshooting", "name": "Troubleshooting",
     "description": "The known failure modes and the fix for each",
     "mimeType": "text/markdown"},
    {"uri": "capybara://reference/mcp", "name": "MCP wiring",
     "description": "How to add this server to a client",
     "mimeType": "text/markdown"},
]}

setup = """Help me get capybara running on this Mac.

Work in this order, and stop to report as soon as a step fails.

1. capybara_version. If it fails, capybara is not installed. Say so, and offer
   the Homebrew route: brew tap NezhaCyber/tap, brew trust NezhaCyber/tap,
   brew install capybara. The tap has to be trusted before the formula loads.
2. capybara_doctor. Each line is one link in the chain. For a missing item,
   quote the install command the tool prints, and nothing more.
3. capybara_start, with cpus and memory chosen for this machine. Ask for the
   RAM and core count if you cannot see them. The guest image downloads on
   first run, about 110 MiB, once.
4. Verify, do not assume: capybara_status, capybara_ps, and the guest console
   lines in capybara_logs.

Report only what the commands actually printed. Do not call a step done
because the documentation says it should work."""

trouble = """docker cannot reach capybara. Work out why, in this order.

1. capybara_status. Not running means start it. Running means the proxy is up
   and the fault is on the guest or engine side.
2. capybara_selftest. It drives the proxy over a socketpair with no VM. A
   failure here is a proxy bug; a pass narrows the problem to the guest.
3. capybara_logs with lines=200. Look for the engine-ready marker, EOF on a
   client connection, and the guest network line.
4. capybara_doctor. It checks the docker context and the CLI plugins, the two
   things people forget. A context that is not capybara explains the symptom
   on its own: docker is talking to another daemon or to nothing.
5. If everything passes, the answer is in what the failing docker command
   printed. Ask for it rather than guessing.

Name the command that produced the evidence for your conclusion."""

size = """Choose cpus and memory for this capybara guest.

Defaults are 4 vCPU and 4096 MiB. memory is MiB, not GiB: 8 GiB is 8192.
Neither can be changed while the daemon runs; stop it first.

Rules of thumb:
- leave at least half of physical RAM to macOS, so on a 16 GiB machine the
  guest should not exceed 8192
- builds (compose build, npm install) need more than running containers do;
  6144 is a reasonable floor for builds
- vCPUs above half the physical core count rarely help
- disk is not a flag: the engine disk is fixed at 32 GiB, sparse, at
  ~/.capybara/disk.img

If you do not know the machine, ask for RAM and core count, then give exactly
one command line to run."""

commands_md = """# capybara commands

  capybara start [options]
  capybara stop
  capybara status
  capybara ps
  capybara stat
  capybara version
  capybara selftest
  capybara doctor
  capybara bench
  capybara help

## start

Boots the guest and the socket proxy. Returns in about 100 ms, before the
guest is up: the first docker command waits for the engine instead of failing
with EOF. Downloads the guest image on first run, about 110 MiB, once.

  --cpus N        vCPU count, 1-32, default 4
  --memory MB     guest memory in MiB, not GiB. Default 4096; 8 GiB is 8192
  --kernel PATH   arm64 kernel image, default <state>/vmlinuz
  --initrd PATH   initramfs, default <state>/initramfs.cpio.gz
  --no-vm         start the daemon and both sockets without booting the guest

Sizes are fixed at start time. To change them, stop first: while the daemon is
running, start only reports that it is already running.

## stop

Asks the guest to stop. The docker context stays on capybara, so later docker
commands fail with a missing socket rather than silently reaching a different
daemon. Switch back with: docker context use default

## status, ps, stat

status  the two things people ask first: is it running, and how big is it
ps      containers the guest engine knows about
stat    memory, uptime, connection count and paths, one block

Field names stay English in every locale: they are a scripting interface.

## version, help

version prints one line: capybara <version>.
help prints the full option list.

## selftest, bench

selftest  drives the proxy over a socketpair with no VM. A failure is a proxy
          bug, not an environment problem
bench     pushes 16 MiB through the proxy and reports MiB/s; host-side data
          path only

## doctor

Checks the whole chain and prints the fix next to anything missing: docker
CLI, compose plugin, buildx, guest image, daemon, the capybara socket, and the
docker context. Exit code is non-zero when something is missing."""

config_md = """# Paths and configuration

Everything lives under ~/.capybara:

  docker.sock    DOCKER_HOST=unix://$HOME/.capybara/docker.sock
  control.sock   line protocol: STATUS, PS, STAT, STOP, READY
  capybara.log   host log and guest console in one file
  dockerd.log    engine log, written inside the guest
  disk.img       engine disk: 32 GiB, sparse, ext4, created on first start
  pid            daemon pid, removed when the daemon stops cleanly
  engine-ready   written by the guest once docker version answers
  context-ok     cache: the docker context has already been switched

## Docker context

capybara start switches the docker context to capybara and stop leaves it
there on purpose. Switch back with: docker context use default

## Language

The CLI reads LC_ALL, LC_MESSAGES, LANG, then the macOS locale, then English.
A non-Chinese locale stays English even on a Chinese machine: the explicit
setting wins. status, ps and stat keys are always English.

## What cannot be configured

There is no config file. Sizes are flags, paths are fixed under the state
directory, and the engine disk has no size option. That is deliberate: a
config file would be a second source of truth for values the daemon already
reports."""

trouble_md = """# Troubleshooting

## buildx plugin not found, falling back to the classic builder

Compose cannot find the buildx plugin. Install it and link it where the docker
CLI looks:

  brew install docker-buildx
  mkdir -p ~/.docker/cli-plugins
  ln -sfn "$(brew --prefix)/opt/docker-buildx/bin/docker-buildx" \\
          ~/.docker/cli-plugins/docker-buildx
  docker buildx version

## failed to parse platform : "" is an invalid OS component

The classic builder leaves $BUILDPLATFORM empty. Fix buildx first.

## failed to solve: Canceled: context canceled

The build ran out of guest memory, or the client was interrupted. Stop,
restart with a larger --memory (8192 or more), and exclude node_modules and
.git with .dockerignore.

## docker compose cannot reach the engine

Either the context is not capybara or the daemon is not running. Check in that
order: docker context ls, capybara status, capybara start.

## docker commands fail with EOF after a wait

The guest did not bring the engine up within 90 seconds. Run capybara doctor,
then read ~/.capybara/capybara.log and ~/.capybara/dockerd.log.

## Published ports are not reachable on 127.0.0.1

Ports are bound inside the guest; the host does not forward them yet. Use the
guest address from the log line: [guest] INFO :: guest network <addr>

## kubectl cannot reach a cluster

capybara runs one Docker daemon, not a Kubernetes cluster. Unsupported.

## Everything fails and the binary is new

Run capybara selftest. It needs no VM. If it fails, the problem is in the
proxy, not in your setup."""

mcp_md = """# MCP wiring

The server is a separate binary: capybara-mcp, built by make mcp and installed
next to capybara. It speaks JSON-RPC 2.0 over stdin and stdout, one object per
line. No network, no config file, no daemon of its own.

## Claude Desktop

Add this to ~/Library/Application Support/Claude/claude_desktop_config.json:

  {"mcpServers":{"capybara":{"command":"/usr/local/bin/capybara-mcp"}}}

capybara-mcp --print-config prints exactly that, with the real absolute path.

## What the model gets

  tools       one per capybara command, plus a log tail
  prompts     setup, troubleshoot, size-the-guest
  resources   capybara://reference/commands, /config, /troubleshooting, /mcp

## Finding the capybara binary

In this order: $CAPYBARA_BIN, the directory this executable sits in, then
PATH. Install both binaries side by side and there is nothing to configure.

## Why a separate binary

The MCP server never loads Virtualization.framework and never touches the VM.
It runs capybara as a child process like any other client, so a bug here
cannot take the daemon down with it."""

help_text = """capybara-mcp -- MCP server for capybara, on stdio

usage: capybara-mcp [--print-config] [--help] [--version]

  --print-config   print the JSON snippet a client needs, with this binary's
                   absolute path
  --help           this text
  --version        print the version and exit

Speaks JSON-RPC 2.0, one object per line, on stdin and stdout. The model gets
one tool per capybara command, three prompts and four reference resources.

The capybara binary is looked up as $CAPYBARA_BIN, then next to this
executable, then on PATH."""


def asm_text(label, text):
    out = [f".globl {label}", f"{label}:"]
    for line in text.split("\n"):
        esc = line.replace("\\", "\\\\").replace('"', '\\"')
        out.append(f'    .ascii "{esc}\\n"')
    out.append("    .byte 0")
    return "\n".join(out)


def asm_json(label, value):
    s = d(value)
    out = [f".globl {label}", f"{label}:"]
    for i in range(0, len(s), WIDTH):
        chunk = s[i:i + WIDTH].replace("\\", "\\\\").replace('"', '\\"')
        out.append(f'    .ascii "{chunk}"')
    out.append("    .byte 0")
    return "\n".join(out)


HEADER = """// text.s -- every byte the server says that is not derived from a request.
//
// Keeping the payloads out of the dispatch keeps the code readable and makes
// the contract reviewable in one place: this file is what a model sees when it
// lists tools, and what it reads when it opens a resource.
//
// The tool descriptions are written for a reader with no shell: what the tool
// does, when to reach for it, and the one caveat that bites (memory is MiB,
// sizes only take effect at start).
//
// Generated by tools/gen_mcp_text.py; edit that and re-run, do not hand-edit.

.section __TEXT,__const
"""

parts = [
    HEADER,
    asm_json("_mcp_txt_tools", tools_json),
    asm_json("_mcp_txt_prompts", prompts_json),
    asm_json("_mcp_txt_resources", resources_json),
    asm_text("_mcp_prompt_setup", setup),
    asm_text("_mcp_prompt_trouble", trouble),
    asm_text("_mcp_prompt_size", size),
    asm_text("_mcp_res_commands", commands_md),
    asm_text("_mcp_res_config", config_md),
    asm_text("_mcp_res_trouble", trouble_md),
    asm_text("_mcp_res_mcp", mcp_md),
    asm_text("_mcp_help", help_text),
]

with open("src/mcp/text.s", "w", encoding="utf-8") as f:
    f.write("\n\n".join(parts) + "\n")
print("wrote src/mcp/text.s")
