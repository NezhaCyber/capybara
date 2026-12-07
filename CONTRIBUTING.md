# Contributing

Contributions are welcome. Keep changes focused, readable, and backed by tests.

## Getting Started

| Type | Where to start |
| --- | --- |
| Bug report | Open an issue using the bug report template |
| Security vulnerability | Report privately via [SECURITY.md](SECURITY.md) |
| Feature proposal | Open an issue to discuss scope before writing code |
| Documentation fix | Submit a pull request directly |

## Local Development Setup

Requirements: Apple Silicon Mac (macOS 13+) and Xcode Command Line Tools.

```sh
git clone https://github.com/NezhaCyber/capybara.git
cd capybara
make            # builds build/capybara and build/capybara-mcp
make sign       # ad-hoc sign build/capybara with virtualization entitlement
make test       # 36 unit checks and 48 integration checks
make mcp-test   # JSON-RPC tests for capybara-mcp
```

`Virtualization.framework` requires `com.apple.security.virtualization`, so run `make sign` after every rebuild.

Additional targets:

```sh
make site        # regenerate docs/*.html and docs/zh/*.html from markdown
make site-check  # verify generated HTML matches markdown sources
make shots       # regenerate terminal captures and images under docs/
make dist        # build the release tarball and SHA256SUMS
make guest-obj   # assemble guest/init.s to ELF arm64
```

## Repository Layout

```text
src/cli/       command dispatch, argv parsing, control client, doctor, fetcher
src/daemon/    fork/exec daemonization, pid file, signals, event loop, control protocol
src/vmm/       Objective-C runtime glue, VZ configuration, static blocks
src/net/       kqueue wrappers, ring buffers, connection table, proxy, selftest/bench
src/sys/       mem/str helpers, logging, paths, variadic libc shims, i18n
src/common/    struct offsets, constants, backend interface
src/mcp/       capybara-mcp stdio server
guest/init.s   Linux arm64 PID 1
tests/         unit.c, run.sh, mcp.sh
tools/         site generator, capture script, terminal renderer, mkinitramfs
```

## Assembly Guidelines

- **Callee-saved registers**: `x19`–`x28` and `d8`–`d15` must be preserved across calls; `x0`–`x18` are caller-saved.
- **Stack alignment**: Keep `sp` 16-byte aligned at every `bl`.
- **Local labels**: Keep local label names unique within a file to avoid collisions.
- **Address loading**: Use `adrp`/`add` with `@PAGE`/`@PAGEOFF` for symbols in the same image; use `@GOTPAGE`/`@GOTPAGEOFF` for imported data from external dylibs (see `src/vmm/objc.s`).
- **Variadic libc calls**: On Darwin arm64, variadic arguments are passed on the stack. Route `fcntl`, `open`, and similar calls through `src/sys/libc.s` and review [docs/abi-notes.md](docs/abi-notes.md).
- **Comments**: Place a brief comment above routines stating their signature and contract. Avoid decorative banner dividers or comments that merely restate an instruction; document non-obvious ABI or invariant constraints.

```asm
// int capy_fill(int idx /w0/, int dir /w1/)
// Read from the source fd into the ring until short, EAGAIN or ring full.
_capy_fill:
```

## Testing Expectations

Behavior changes should include corresponding tests:

- Pure assembly helpers: add a test in `tests/unit.c` linked against the real object file.
- CLI and daemon behavior: add a check in `tests/run.sh`.
- Proxy data path: update `capybara selftest` if applicable.
- MCP server changes: add a case in `tests/mcp.sh`.

Run `make test` (and `make mcp-test` if touching `src/mcp/`) before opening a pull request.

## Documentation Changes

Edit the markdown source files rather than generated HTML under `docs/`, then regenerate and verify:

```sh
make site
make site-check
```

Documentation is maintained in both English and Simplified Chinese. When editing a page, update both versions if possible, or note in the PR if a translation update is needed.

## Commit Messages and Pull Requests

- Keep commits scoped to a single logical change, with a concise subject (`subsystem: summary`) and a body explaining why when non-obvious.
- Fill out the PR template with actual test commands and outputs.

## Out-of-Scope Pull Requests

- Linux or Windows build changes that lack a working hypervisor backend (see [docs/platforms.md](docs/platforms.md)).
- Third-party build dependencies requiring external package managers.
- Manual edits to generated HTML under `docs/`.
- Reformatting-only PRs.

## 中文

[CONTRIBUTING.zh-CN.md](CONTRIBUTING.zh-CN.md)
