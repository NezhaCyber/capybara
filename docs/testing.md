# Testing

```sh
make test        # runs tests/unit.c (36 checks), then tests/run.sh (48 checks)
make mcp-test    # runs tests/mcp.sh against build/capybara-mcp
```

`make test` runs 84 automated checks across two layers. Each integration test uses an isolated temporary `$HOME` under `/tmp/capy-test.*` so the suite never modifies `~/.capybara/`. Failed runs leave their temporary directory intact for inspection.

![test suite output: unit and integration checks](images/test-suite.png)

## Test Coverage

| Suite / Group | Checks | Scope |
| --- | --- | --- |
| Unit (`tests/unit.c`) | 36 | Linked directly against `mem.o` and `ringbuf.o`: `memcpy` across lengths 0–100, `strlcpy` truncation and NUL termination, `utoa` vs. `snprintf` (including `UINT64_MAX`), `atou`, ring wraparound, span clamping, full-ring handling, and reset. |
| CLI surface (`tests/run.sh`) | 7 | `version`, `help`, unknown/missing verbs, socket path in usage output. |
| Localization | 5 | `LANG=en` and `LANG=zh` help output, localized error strings, default device locale. |
| State paths | 2 | `$HOME/.capybara` creation and `0700` permissions. |
| Data plane | 4 | `capybara selftest` pass status, bidirectional delivery, byte counter verification. |
| Control plane (stopped) | 3 | `status`, `ps`, and `stop` exit with status `1` when no daemon is running. |
| Kernel validation | 2 | Rejects non-kernel files and includes the offending path in stderr. |
| Guest initrd notice | 1 | Warns when starting without an initramfs. |
| Daemon lifecycle | 22 | `start`, duplicate `start` no-op, socket and PID file creation, `status`, `ps`, `stat`, `--stat`, `stop`, socket/PID cleanup, post-stop `status`. |
| Logging | 2 | Startup entry and `--no-vm` mode recorded in `capybara.log`. |

## Proxy Self-Test (`capybara selftest`)

`capybara selftest` exercises the proxy data path directly using two socketpairs wired into slot `0` of the real connection table, driving `capy_fill` and `capy_flush` in both directions:

```text
peer(client) -> [slot 0: ring A] -> peer(guest)     "ping!"
peer(guest)  -> [slot 0: ring B] -> peer(client)    "pong!"
```

It also asserts that `bytes_a` and `bytes_b` match the transferred payload sizes. Both far ends are set `O_NONBLOCK` so a stalled transfer fails rather than blocking on `read()`. Note that `selftest` does not exercise `kqueue` backpressure because the 6-byte payloads fit comfortably within the 32 KiB rings.

## MCP Server Tests (`make mcp-test`)

`tests/mcp.sh` launches `build/capybara-mcp` and feeds a scripted JSON-RPC 2.0 session over stdin/stdout, validating each response with Python's `json` module. It covers `initialize`, `tools/list`, `prompts/list`, `resources/list`, successful and failing `tools/call` invocations, JSON-RPC error codes, string request IDs, and verifying that notifications produce no output.

## Desktop Client Tests

The V client has its own suite:

```sh
make gui-build
make gui-test
```

`v test gui/src` asserts the packed ABI sizes and label mappings and exercises
the mock backend's container and image deletion; `make gui-build` compiles the
binary and `make gui-app` assembles the bundle. These run on macOS in the
`build-gui` CI job and do not boot a guest or need a Docker daemon.

## Scope Not Covered by Automated Suites

| Area | Reason | Manual verification |
| --- | --- | --- |
| Guest kernel boot | Requires downloaded kernel and initramfs | `capybara start --foreground` and inspect `capybara.log` |
| Vsock dial and engine wait | Requires running guest VM | `capybara start`, then `docker version` |
| Docker Compose workflow | Requires guest `dockerd` | Run `docker compose up -d` (as in [demo](video/demo.gif)) |
| Code signing entitlement | Requires `make sign` | `codesign --display --entitlements - build/capybara` |
| Guest ELF linking | Requires `ld.lld` | `make guest-obj` verifies assembly syntax |

`make test` runs entirely on the host without downloading a guest image or booting a VM. `guest/init.s` is assembled in CI (`make guest-obj`) and verified end-to-end when building and running release guest images.

## Adding Integration Checks

`tests/run.sh` exposes two helper functions:

```sh
check_status 1 "status without a daemon exits 1" "$BIN" status
check_grep '^pid *:' "status reports a pid" /tmp/capy-test-out
```

- `check_status <expected_code> <description> <cmd...>` checks the exit status.
- `check_grep <pattern> <description> <file>` checks file contents and prints the first eight lines on failure.

Any test case that starts a daemon must stop it before returning so background processes do not interfere with subsequent runs.

## Regenerating Terminal Screenshots

```sh
make shots
```

`tools/capture.sh` runs the binary with `LANG=en_US.UTF-8`, strips ANSI escape sequences, and writes plain-text transcripts to `docs/captures/*.txt`. `tools/render_terminal.py` then renders those transcripts into `docs/images/*.png`. Both the text captures and PNG images are committed so CLI output changes are visible in plain-text diffs.
