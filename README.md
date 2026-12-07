# capybara

A lightweight local container runtime host for macOS, Linux, Termux (Android), and Windows.

[![Platform](https://img.shields.io/badge/platform-macOS%20%7C%20Linux%20%7C%20Termux%20%7C%20Windows-black)](docs/platforms.md)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[English](README.md) · [简体中文](README.zh-CN.md) · [Documentation](docs/index.md)

## Overview

> **Local development only — do not use in production.** capybara is **not** a replacement for Docker, Podman, or Colima. It is a stateless-by-design local container runtime host built specifically for running heavy containers on a MacBook with minimal host memory, without hanging your machine.

capybara runs a lightweight Linux VM (or bridges to a local/WSL2 engine) and exposes `dockerd` over a local Unix socket (`~/.capybara/docker.sock`). On Apple Silicon macOS, the host controller, `kqueue` socket proxy, CLI, and guest PID 1 init are written in AArch64 assembly, linking only against `libSystem`, `libobjc`, `Foundation`, and `Virtualization.framework`. On Linux, Termux (Android), and Windows, a zero-dependency portable C11 host mirrors the exact same static ring-buffer proxy (`epoll` on Linux/Termux, `WSAPoll` + native `AF_UNIX` on Windows) with QEMU/KVM, QEMU/TCG, QEMU/WHPX, WSL2, and native Docker socket backends.

Inside the VM, standard `dockerd` and `containerd` handle image pulls, builds, and container execution. capybara replaces only the host-side VM manager and socket proxy with a ~80–160 KiB binary that uses static ring buffers and performs no heap allocations on the data path.

```text
macOS host (arm64)                              Linux guest (arm64)
+--------------------------------+              +--------------------------------+
| docker CLI / compose           |              | containerd / dockerd           |
|   |                            |              |   ^                            |
|   v                            |              |   | /var/run/docker.sock       |
| ~/.capybara/docker.sock        |              |   |                            |
|   |                            |              | guest init + relay             |
|   v                            |              |   ^                            |
| kqueue proxy  (src/net)        |=== vsock ===>|   | AF_VSOCK 2375              |
|   |                            |              |   |                            |
| VZVirtualMachine (src/vmm)     |== virtiofs =>| /mnt/host                      |
+--------------------------------+              +--------------------------------+
```

## Intended Use & Scope

- **Not a replacement for Docker, Podman, or Colima**: capybara does not replace Docker (it runs standard `dockerd` inside the VM and works with the `docker` CLI), and it does not aim to replace general-purpose runtimes like Podman or Colima.
- **Built for local machines, never for production**: Do **not** run capybara in production. On a server, workloads run headless with few competing desktop processes. On a local MacBook, browsers, IDEs, multiple desktop apps, and local LLM models all compete for memory at the same time. Heavy container stacks like Docker Desktop tend to consume growing amounts of memory and cause your MacBook to lag or hang over time.
- **Who it is for**: **Software engineers, QA testers, and AI engineers** who want to run and test heavy containers locally without relying heavily on Docker Desktop or memory-hungry host daemons. By calling macOS `Virtualization.framework` directly at the core level with minimal host memory, capybara keeps local container workloads from freezing your machine.
- **Stateless by design**: capybara's virtualization and runtime layer is intentionally stateless—it does not track or persist runtime state across restarts. When you stop capybara or restart your machine, runtime and VM state are cleared and running workloads are gone. In local development, you do not want lingering state accumulating in the background and jamming your computer over time; clearing state on stop is deliberate, and it is a primary reason capybara must not be used in production.

## Demo

![capybara status, capybara start, and docker compose up](docs/video/demo.gif)

[Full recording (44 s, MP4, 1.4 MB)](docs/video/demo.mp4)

## Requirements

- **Host**:
  - **macOS**: Apple Silicon (`arm64`), macOS 13+ (`Virtualization.framework` + `kqueue`)
  - **Linux**: `x86_64` or `arm64` (`epoll` + QEMU/KVM or `--backend native`)
  - **Termux (Android)**: `aarch64` or `x86_64` (`epoll` + `qemu-system-aarch64-headless`)
  - **Windows**: Windows 10 1803+ / Windows 11 (`x64` or `arm64`, `WSAPoll` + `AF_UNIX` + QEMU/WHPX or `--backend wsl`)
  See [Platforms](docs/platforms.md) for backend details and SSH remote usage.
- **Docker CLI**: `docker` with the Compose v2 plugin (`docker compose version`) and Buildx (`docker buildx version`) for builds.
- **Disk & network**: The first `capybara start` downloads the ~110 MiB guest image and creates a 32 GiB sparse disk image at `~/.capybara/disk.img`.

## Install

### Homebrew

```sh
brew tap NezhaCyber/tap
brew trust NezhaCyber/tap
brew install capybara
```

### Release binary (macOS, Linux, Termux)

```sh
curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
```

### Windows (PowerShell / Scoop)

```powershell
irm https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.ps1 | iex
```

The installers verify the release SHA-256 checksum (and clear `com.apple.quarantine` on macOS). See [Installation](docs/install.md) for Termux, Linux, Windows Scoop, manual installation, and building from source.

## Quick Start

Start the daemon and boot the guest VM:

```sh
capybara start
```

`capybara start` returns as soon as the control socket is ready (~100 ms) and selects the `capybara` Docker context. The guest boots in the background, and the first `docker` command waits automatically until `dockerd` is ready inside the VM.

```sh
docker compose up -d
capybara status
capybara stop
```

To allocate more resources to the guest (defaults: 4 vCPUs, 4096 MiB RAM):

```sh
capybara start --cpus 6 --memory 8192
```

To check that the Docker CLI, guest image, daemon, and socket are wired correctly:

```sh
capybara doctor
```

See [Usage & CLI](docs/usage.md), [Docker & Compose](docs/compose.md), and [Troubleshooting](docs/troubleshooting.md) for full options, guest port access, bind mounts, and common issues.

## Key Features

- **Minimal host footprint**: ~80–160 KiB binary; idle daemon RSS is ~1–8 MiB (`--no-vm`); static 1 MiB `.bss` ring buffers with zero per-request allocations.
- **Native per-platform backends**: Direct `Virtualization.framework` + `kqueue` on macOS, `epoll` + QEMU/KVM (or `--backend native`) on Linux, `epoll` + QEMU on Termux, and `WSAPoll` + `AF_UNIX` + QEMU/WHPX or `--backend wsl` on Windows.
- **MCP server**: Includes `capybara-mcp` (`capybara mcp`) for driving capybara from MCP clients over stdio JSON-RPC on all supported platforms. See [MCP Server](docs/mcp.md).
- **Desktop client**: A native V/`gg` window with container and image management, a details drawer, deletion, themes, and English/Chinese UI. See [Desktop Client](docs/gui.md).
- **Bilingual CLI**: Automatically matches `LC_ALL` / `LC_MESSAGES` / `LANG` or OS locale (English and Simplified Chinese), while keeping machine-parsed keys in English.

## Building and Testing

`Makefile` auto-detects macOS, Linux, Termux, and Windows (or override via `PLAT=macos|linux|termux|windows`):

```sh
git clone https://github.com/NezhaCyber/capybara.git
cd capybara
make            # print every target, then pick one
make all        # build build/capybara and build/capybara-mcp
make sign       # macOS only: ad-hoc sign with com.apple.security.virtualization
make test       # 36 unit checks + 48 integration checks
make mcp-test   # JSON-RPC session tests for capybara-mcp
make gui        # open the V desktop client (needs vlang)
make gui-test   # ABI, label and mock-delete tests for the client
```

See [Building & Releasing](docs/building.md) and [Testing](docs/testing.md) for guest builds, CI details, and benchmarks.

### Desktop client

The client in [`gui/`](gui/README.md) is a native macOS window written in **V** — <https://github.com/vlang/v> — with `gg` for drawing: no Electron, no web view. It lists containers and images, opens a details drawer for the selection, and can start, stop, kill or delete containers and delete images. It follows the macOS appearance and switches between English and Simplified Chinese.

![capybara desktop client with the details drawer open](docs/images/gui-light.png)

It has its own icon (`gui/assets/logo.png`): an orange tile with a white capybara, generated by `tools/gen_gui_logo.py` and packed into `build/Capybara.app` as an `.icns`. See the [desktop client documentation](docs/gui.md) and the [client README](gui/README.md).

## Documentation

Browse the markdown files below or open the generated static site at [docs/index.html](docs/index.html).

### Getting Started
- [Installation](docs/install.md): Homebrew, release tarballs, source builds, signing, and uninstalling
- [Usage & CLI](docs/usage.md): commands, flags, guest sizing, Docker context, logs, and remote SSH access
- [Docker & Compose](docs/compose.md): first-run provisioning, engine startup wait, published ports, and bind mounts
- [Troubleshooting](docs/troubleshooting.md): `capybara doctor`, Buildx setup, OOM builds, timeouts, and logs
- [Desktop Client](docs/gui.md): the native V window, containers and images, details drawer, delete actions, themes, and languages

### Background
- [Motivation](docs/why.md): local-only scope, stateless design, and host vs. guest overhead
- [Platforms & Remote Access](docs/platforms.md): macOS-only host rationale, remote control over SSH, and roadmap
- [Compatibility](docs/compatibility.md): tested macOS versions, Docker versions, and kernel requirements
- [Comparison with Colima](docs/comparison.md): positioning, feature comparison, and host footprint

### Technical Reference
- [Architecture](docs/architecture.md): process model, kqueue proxy, ring buffers, and connection state machine
- [Protocol](docs/protocol.md): control socket verbs, data socket forwarding, and guest kernel parameters
- [MCP Server](docs/mcp.md): tools, prompts, resources, and stdio wire format
- [Building & Releasing](docs/building.md): toolchain, entitlements, guest initramfs, CI, and release steps
- [Testing](docs/testing.md): unit, integration, selftest, and MCP test suites
- [Benchmarks](docs/benchmarks.md): `make qa` measurements and methodology
- [ARM64 ABI Notes](docs/abi-notes.md): Darwin AArch64 and Linux guest assembly details

### Project
- [Contributing](CONTRIBUTING.md) · [Support](SUPPORT.md) · [Security](SECURITY.md) · [Code of Conduct](CODE_OF_CONDUCT.md)

## License

MIT. See [LICENSE](LICENSE).
