# Platforms & Remote Access

capybara runs natively on **macOS (Apple Silicon)**, **Linux (`x86_64` / `arm64`)**, **Termux (Android `aarch64` / `x86_64`)**, and **Windows 10/11 (`x64` / `arm64`)**. Every platform exposes the same CLI, control protocol (`control.sock`), Docker data socket (`docker.sock`), static 1 MiB `.bss` ring-buffer proxy, and `capybara-mcp` JSON-RPC server.

## Support Matrix

| Host OS | Implementation | VM / Runtime Backend | Event Loop | IPC Transport | Status |
| --- | --- | --- | --- | --- | --- |
| macOS (`arm64`, 13+) | AArch64 assembly (`src/`) | `Virtualization.framework` (`AF_VSOCK` + `virtiofs`) | `kqueue` | `AF_UNIX` | Supported |
| Linux (`x86_64` / `arm64`) | Portable C11 (`src/portable/`) | QEMU + KVM (`/dev/kvm`, TCG fallback, `vhost-vsock` / TCP, `virtio-9p`) or `--backend native` | `epoll` + `eventfd` | `AF_UNIX` | Supported |
| Termux (Android `aarch64` / `x86_64`) | Portable C11 (`src/portable/`) | QEMU (`qemu-system-aarch64-headless`, TCG or KVM when accessible, `virtio-9p`) | `epoll` + `eventfd` | `AF_UNIX` | Supported |
| Windows 10 1803+ / 11 (`x64` / `arm64`) | Portable C11 (`src/portable/`) | QEMU + WHPX (`-accel whpx`, TCG fallback) or `--backend wsl` (WSL2) | `WSAPoll` | Native `AF_UNIX` | Supported |

## Backend Details by Platform

### macOS (Apple Silicon)

The macOS backend stays in pure AArch64 assembly (`src/vmm/`, `src/net/kqueue_loop.s`, `src/daemon/`), driving `Virtualization.framework` directly via `objc_msgSend` and static Objective-C blocks without QEMU.

### Linux (`x86_64` / `arm64`)

- **Default (`--backend auto` / `--backend qemu`)**: Boots the Linux guest via `qemu-system-x86_64` or `qemu-system-aarch64`, automatically enabling `-enable-kvm -cpu host` when `/dev/kvm` is accessible and falling back to TCG (`-accel tcg -cpu max`) otherwise. Uses `vhost-vsock-pci` when `/dev/vhost-vsock` is accessible and user-mode loopback TCP forwarding otherwise, plus `virtio-9p` for `$HOME/.capybara` and `$HOME` without needing root or external `virtiofsd`.
- **Native socket passthrough (`--backend native`)**: Connects capybara's zero-allocation static ring-buffer proxy directly to an existing local or rootless `dockerd` socket (`$CAPYBARA_NATIVE_SOCKET`, `$XDG_RUNTIME_DIR/docker.sock`, or `/var/run/docker.sock`) without booting a nested VM.

### Termux (Android)

- Detects Android/Termux automatically (`__ANDROID__`, `$TERMUX_VERSION`, or `$PREFIX` containing `com.termux`).
- Uses `$HOME/.capybara` for state and `$TMPDIR` / `$PREFIX/tmp` for temporary files (never hardcoding `/tmp` or `/usr/bin/curl`).
- Boots the guest via `qemu-system-aarch64` (`pkg install qemu-system-aarch64-headless`) with `virtio-9p` host directory sharing and user-mode networking—no root required.
- `capybara doctor` checks Termux dependencies and prints `pkg install` fixes.

### Windows (10 1803+ / 11)

- Builds native `capybara.exe` and `capybara-mcp.exe` using Winsock2 native `AF_UNIX` sockets (compatible with `docker --host unix://...`), `WSAPoll`, `CreateProcessA` detached daemons, `GetProcessMemoryInfo`, and `GetUserDefaultUILanguage` for automatic English/Chinese locale detection.
- **QEMU + WHPX (`--backend qemu`)**: Enables Windows Hypervisor Platform (`-accel whpx,kernel-irqchip=off`) when `WinHvPlatform.dll` is present, with automatic TCG fallback.
- **WSL2 (`--backend wsl`, or auto-selected when QEMU is absent and `wsl.exe` is installed)**: Bridges `%USERPROFILE%\.capybara\docker.sock` to `dockerd` inside WSL2.

## Module Architecture

| Layer | macOS (`arm64`) | Linux / Termux | Windows |
| --- | --- | --- | --- |
| Memory & ring buffers | `src/sys/mem.s`, `src/net/ringbuf.s` | `src/portable/mem.c`, `src/portable/ringbuf.c` | `src/portable/mem.c`, `src/portable/ringbuf.c` |
| Event loop | `src/net/kqueue_loop.s` | `src/portable/event_epoll.c` | `src/portable/event_win.c` |
| Daemon & sockets | `src/daemon/daemon.s`, `src/daemon/spawn.s` | `src/portable/daemon_posix.c` | `src/portable/daemon_win.c` |
| VMM / runtime | `src/vmm/vz_vm.s`, `src/vmm/objc.s` | `src/portable/vmm_posix.c` | `src/portable/vmm_win.c` |
| MCP server | `src/mcp/*.s` | `src/portable/mcp_main.c`, `mcp_text.c` | `src/portable/mcp_main.c`, `mcp_text.c` |

The backend contract is documented in [`src/common/platform.inc`](https://github.com/NezhaCyber/capybara/blob/main/src/common/platform.inc) and [`src/portable/capy.h`](https://github.com/NezhaCyber/capybara/blob/main/src/portable/capy.h).

## Driving a Remote Host over SSH

You can still control a capybara daemon running on another machine over SSH without installing anything locally:

```sh
capybara-remote mac.local status
capybara-remote mac.local stop
```

Or forward the Docker socket with OpenSSH 6.7+:

```sh
ssh -N -L /tmp/capybara-docker.sock:$HOME/.capybara/docker.sock mac.local &
export DOCKER_HOST=unix:///tmp/capybara-docker.sock
docker ps
```

## Packaging

- **macOS**: Homebrew (`NezhaCyber/tap`), `packaging/install.sh`, release tarballs.
- **Linux**: `packaging/install.sh`, release tarballs (`linux-amd64`, `linux-arm64`), source builds (`make host`).
- **Termux**: `packaging/install.sh` (installs into `$PREFIX/bin`), Termux package recipe (`packaging/termux/build.sh`), source builds (`make host`).
- **Windows**: PowerShell installer (`packaging/install.ps1`), Scoop manifest (`packaging/windows/capybara.json`), release zips (`windows-amd64`), source builds (`make PLAT=windows`).
