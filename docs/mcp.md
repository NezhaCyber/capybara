# MCP server

`capybara-mcp` speaks the Model Context Protocol on stdin and stdout, so an LLM
client can run capybara, read what it printed, and walk a user through setup
without inventing command lines. It is a second binary, built from `src/mcp/`
in the same assembly as the rest of the tree. It links no hypervisor framework
-- only CoreFoundation, because the locale logic it shares with the CLI asks
the device for its language -- and keeps no state of its own.

## Setup

Two commands, and one of them is the build:

```sh
make mcp          # build/capybara-mcp
sudo make install # /usr/local/bin/{capybara,capybara-mcp}
```

Then paste the snippet the binary prints:

```sh
$ capybara mcp --print-config
{"mcpServers":{"capybara":{"command":"/usr/local/bin/capybara-mcp"}}}
```

`capybara mcp` is the same server: the CLI verb is a thin `exec` of the sibling
binary, which is why `capybara help` lists it and why a client can point at
either name. Arguments after `mcp` are passed through untouched.

For Claude Desktop that object goes in
`~/Library/Application Support/Claude/claude_desktop_config.json`. Every other
MCP client takes the same `command`, so the snippet is the whole configuration.

There is nothing else to configure. The server finds the capybara binary next
to itself, and the two are installed side by side.

## What the model gets

Eleven tools, one per command:

| Tool | What it runs |
| --- | --- |
| `capybara_version` | `capybara version` |
| `capybara_doctor` | `capybara doctor` |
| `capybara_status` | `capybara status` |
| `capybara_start` | `capybara start`, with optional `cpus` and `memory` |
| `capybara_stop` | `capybara stop` |
| `capybara_ps` | `capybara ps` |
| `capybara_stat` | `capybara stat` |
| `capybara_logs` | the tail of `~/.capybara/capybara.log`, with `lines` |
| `capybara_selftest` | `capybara selftest` |
| `capybara_bench` | `capybara bench` |
| `capybara_help` | `capybara help` |

Three prompts, which are the three questions people actually ask:

* `setup` — install, size the guest, first container
* `troubleshoot` — find out why docker cannot reach the socket
* `size-the-guest` — choose `--cpus` and `--memory` for this machine

Four resources, readable in full without a shell:

* `capybara://reference/commands`
* `capybara://reference/config`
* `capybara://reference/troubleshooting`
* `capybara://reference/mcp`

## Languages

The server answers in the language the CLI would use: `LC_ALL`, then
`LC_MESSAGES`, then `LANG`, then the device setting, then English. A locale
that is set and is not Chinese wins, so `LC_ALL=C` stays English on a Chinese
machine.

Translated: tool descriptions and argument schemas, prompt descriptions and
their bodies, resource names and their bodies, the `instructions` field,
`--help`, and the protocol error messages.

Not translated: tool names, prompt names, resource URIs, and the `status` /
`ps` / `stat` keys inside the CLI's own output. Identifiers do not move between
languages -- a model that saw a call recorded in English has to be able to
repeat it on a Chinese machine.

## What it is not

It does not replace the CLI. There is no state to get out of sync, no cache, no
daemon of its own: every tool call forks the real `capybara` and returns what it
printed, with `isError` set from the exit status. The model therefore cannot
be told a command succeeded when it did not.

It also never loads Virtualization.framework. A crash here cannot take the
daemon with it.

## Finding the capybara binary

In this order:

1. `$CAPYBARA_BIN`, if it is set and executable
2. the directory this executable sits in, plus `capybara`
3. `capybara` on `PATH`

Case 2 is why the default install needs no configuration, and case 3 is the
escape hatch when the binary is somewhere else.

## The wire

Newline-delimited JSON-RPC 2.0, one object per line, both directions.

* `initialize` answers `2024-11-05` and advertises `tools`, `prompts` and
  `resources`.
* Notifications (`notifications/…`) are never answered.
* `tools/call` returns `content[]` with `isError` from the child's exit status.
* Errors use the spec codes: `-32600` invalid request, `-32601` method not
  found, `-32602` bad params. An error is only sent when there was an id, which
  is what the spec requires.

A 64 KiB line limit applies to input; no client sends one that long.

## Checking it

```sh
make mcp-test
```

That runs a scripted session over the real transport — handshake, lists, a tool
that works, a tool that cannot, both error paths, a string id — and checks the
replies as JSON with `python3`.

## Flags

```
capybara-mcp --print-config   the JSON snippet, with this binary's real path
capybara-mcp --version        one line
capybara-mcp --help           usage
```
