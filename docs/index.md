# capybara Documentation

capybara is a lightweight local container runtime host for macOS, Linux, Termux (Android), and Windows. On Apple Silicon macOS it is written in AArch64 assembly driving `Virtualization.framework` and `kqueue`; on Linux, Termux, and Windows a zero-dependency portable C11 host implements the same static ring-buffer proxy (`epoll` / `WSAPoll`) over `~/.capybara/docker.sock` with QEMU/KVM, QEMU/TCG, QEMU/WHPX, WSL2, and native socket backends.

> **Local development only — do not use in production.** capybara is **not** a replacement for Docker, Podman, or Colima. It is built specifically for software engineers, QA testers, and AI engineers who want to run heavy containers locally on a MacBook—alongside browsers, IDEs, desktop apps, and local LLM models—using minimal host memory without hanging their machine. Its virtualization runtime is intentionally stateless and clears runtime state when stopped. See [Motivation](why.md) for full scope and rationale.

![capybara help output](images/help.png)

## Getting Started

- [Installation](install.md): system requirements, Homebrew, release binaries, source builds, signing, and uninstalling.
- [Usage & CLI](usage.md): commands, startup options, guest sizing, Docker contexts, logs, locale rules, and SSH remote access.
- [Docker & Compose](compose.md): first-run initialization, engine startup wait, published ports, bind mounts, and limits.
- [Troubleshooting](troubleshooting.md): `capybara doctor`, Buildx configuration, out-of-memory builds, connection timeouts, and log inspection.
- [Desktop Client](gui.md): the native V window, containers and images, the details drawer, delete actions, themes, and languages.

## Background

- [Motivation](why.md): local-only scope, why not production, stateless design, and host vs. guest overhead.
- [Platforms & Remote Access](platforms.md): macOS, Linux, Termux, and Windows backends, architecture details, and SSH remote workflows.
- [Compatibility](compatibility.md): tested macOS, Linux, Termux, and Windows environments, toolchains, Docker components, and guest kernel formats.
- [Comparison with Colima](comparison.md): positioning, feature parity, and host footprint comparison.

## Technical Reference

- [Architecture](architecture.md): process model, threading, startup sequence, connection state machine, ring buffers, and event tagging.
- [Protocol](protocol.md): control socket wire protocol, data socket forwarding, guest kernel arguments, and exit codes.
- [MCP Server](mcp.md): `capybara-mcp` setup, tools, prompts, resources, locale handling, and JSON-RPC wire format.
- [Building & Releasing](building.md): build targets, linked frameworks, code signing, guest initramfs packaging, CI, and release steps.
- [Testing](testing.md): unit tests, integration tests, proxy selftest, MCP tests, and terminal screenshot regeneration.
- [Benchmarks](benchmarks.md): `make qa` measurements, memory breakdown, and scope of throughput benchmarks.
- [ARM64 ABI Notes](abi-notes.md): Darwin AArch64 calling conventions, GOT addressing, static Objective-C blocks, and Linux guest syscalls.

## Project

- [Contributing](../CONTRIBUTING.md)
- [Support](../SUPPORT.md)
- [Security Policy](../SECURITY.md)
- [Code of Conduct](../CODE_OF_CONDUCT.md)
