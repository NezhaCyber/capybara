# MCP Server

`capybara-mcp` implements the Model Context Protocol over stdin and stdout so MCP clients can invoke `capybara` commands, inspect logs, and read built-in reference docs. It is a standalone AArch64 assembly binary built from `src/mcp/` that links only `CoreFoundation` (for system locale detection) and does not link `Virtualization.framework` or maintain daemon state.

## Setup

Both Homebrew (`brew install capybara`) and the release tarball install `capybara-mcp` alongside `capybara`. If building from source:

```sh
make mcp           # builds build/capybara-mcp
sudo make install  # installs /usr/local/bin/{capybara,capybara-mcp}
```

Generate the MCP client configuration snippet:

```sh
$ capybara mcp --print-config
{"mcpServers":{"capybara":{"command":"/usr/local/bin/capybara-mcp"}}}
```

`capybara mcp` execs the sibling `capybara-mcp` binary and forwards all trailing arguments unchanged. Add the printed JSON object to your MCP client's configuration (for example, `~/Library/Application Support/Claude/claude_desktop_config.json` for Claude Desktop).

## Exposed Capabilities

### Tools

Each tool invokes the `capybara` CLI directly and returns its output with `isError` set from the process exit status:

| Tool | Command / Action |
| --- | --- |
| `capybara_version` | `capybara version` |
| `capybara_doctor` | `capybara doctor` |
| `capybara_status` | `capybara status` |
| `capybara_start` | `capybara start` (optional `cpus` and `memory` parameters) |
| `capybara_stop` | `capybara stop` |
| `capybara_ps` | `capybara ps` |
| `capybara_stat` | `capybara stat` |
| `capybara_logs` | Tail of `~/.capybara/capybara.log` (optional `lines` parameter) |
| `capybara_selftest` | `capybara selftest` |
| `capybara_bench` | `capybara bench` |
| `capybara_help` | `capybara help` |

### Prompts

- `setup`: Installation, guest sizing, and running a first container.
- `troubleshoot`: Diagnosing Docker socket connectivity and startup failures.
- `size-the-guest`: Selecting `--cpus` and `--memory` values for the host machine.

### Resources

- `capybara://reference/commands`
- `capybara://reference/config`
- `capybara://reference/troubleshooting`
- `capybara://reference/mcp`

## Binary Resolution Order

`capybara-mcp` locates the `capybara` executable in the following order:

1. `$CAPYBARA_BIN`, if set and executable.
2. `capybara` in the same directory as `capybara-mcp`.
3. `capybara` on `PATH`.

## Localization

`capybara-mcp` follows the same locale precedence as the CLI: `LC_ALL`, `LC_MESSAGES`, `LANG`, macOS system locale, then English. Any explicitly set non-Chinese locale (such as `LC_ALL=C`) selects English even on a Chinese-locale host.

- **Localized**: Tool descriptions, argument descriptions, prompt descriptions and bodies, resource names and bodies, `instructions`, `--help`, and protocol error strings.
- **Always English**: Tool names, prompt names, resource URIs, and key names in CLI `status`/`ps`/`stat` output.

## Wire Format

Newline-delimited JSON-RPC 2.0 (one JSON object per line in both directions, 64 KiB maximum input line length):

- `initialize` responds with protocol version `2024-11-05` and advertises `tools`, `prompts`, and `resources`.
- Notifications (`notifications/...`) produce no response.
- `tools/call` returns `content[]` with `isError` derived from the child exit status.
- Standard JSON-RPC error codes: `-32600` (invalid request), `-32601` (method not found), `-32602` (invalid params). Errors are returned only for requests that include an `id`.

## Flags

```text
capybara-mcp --print-config   Print the MCP client JSON snippet with this binary's path
capybara-mcp --version        Print the version string
capybara-mcp --help           Print usage
```

## Testing

```sh
make mcp-test
```

`tests/mcp.sh` runs a scripted JSON-RPC session over stdin/stdout covering `initialize`, tool/prompt/resource listing, successful and failing tool calls, error responses, string IDs, and notification silence, validating all replies with Python's `json` module.
