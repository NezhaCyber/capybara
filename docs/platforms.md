# Platforms & Remote Access

capybara's host daemon currently runs only on Apple Silicon macOS (arm64, macOS 13+). This page explains the platform boundary, how to drive a Mac host remotely from other operating systems, and what additional backends would require.

## Support Matrix

| Host OS | Hypervisor API | Event Loop | IPC Transport | Status |
| --- | --- | --- | --- | --- |
| macOS (arm64) | `Virtualization.framework` | `kqueue` | `AF_UNIX` | Supported |
| Linux (`x86_64` / `arm64`) | KVM (`/dev/kvm` ioctls) | `epoll` | `AF_UNIX` | Not implemented |
| Windows 11 (`arm64` / `x64`) | WHPX | IOCP / select | Named pipes | Not implemented |

## Why Other Host Platforms Require New Backends

The host binary is a virtual machine monitor built directly on `Virtualization.framework`. Supporting Linux or Windows requires writing a separate VMM backend rather than recompiling the existing source:

| Subsystem | macOS (`Virtualization.framework`) | Linux (KVM) |
| --- | --- | --- |
| VM creation | `[[VZVirtualMachine alloc] initWithConfiguration:]` | `ioctl(/dev/kvm, KVM_CREATE_VM)` |
| Guest memory | Configuration property | `KVM_SET_USER_MEMORY_REGION` |
| vCPU execution | Managed by framework threads | `mmap` vCPU and decode exits in a `KVM_RUN` loop |
| virtio-vsock | `VZVirtioSocketDeviceConfiguration` | Userspace virtio queue implementation or `vhost-vsock` |
| virtio-fs | `VZVirtioFileSystemDeviceConfiguration` | `virtiofsd` and FUSE-over-virtio daemon |
| Serial console | `VZVirtioConsoleDeviceSerialPortConfiguration` | Userspace virtio console device |

Across `src/vmm` and `src/net`, the macOS backend is roughly 3,800 lines of assembly. A KVM backend (or a Windows WHPX backend) would require an equivalent platform implementation.

On Linux specifically, native `dockerd` already runs containers directly on the host kernel without a VM layer, so running a VM-based Docker host there has limited practical benefit. Moreover, Linux servers typically run headless workloads with few competing desktop applications, whereas capybara is built strictly for local MacBook development and testing—where browsers, IDEs, desktop apps, and local LLM models all share memory—and is not intended for production or server deployments.

## Module Portability

| Module | Portable | Platform Replacement |
| --- | --- | --- |
| `src/sys/mem.s`, `src/net/ringbuf.s`, `src/cli/argv.s` | Yes | Unchanged |
| `src/daemon/ipc.s` | Yes | Unchanged |
| `src/net/kqueue_loop.s` | No | `epoll` (Linux) / IOCP (Windows) |
| `src/daemon/daemon.s` | No | `fork` (Linux) / `CreateProcess` (Windows) |
| `src/vmm/*` | No | Platform-specific hypervisor backend |

The backend interface boundary is defined in [`src/common/platform.inc`](https://github.com/NezhaCyber/capybara/blob/main/src/common/platform.inc), which documents the nine entry points a host backend must implement.

## Driving a Mac Host from Linux, WSL, or Termux

Although the daemon runs on macOS, any machine with SSH can send control commands and forward the Docker socket without installing a native capybara binary.

### Control commands

```sh
ssh mac.local 'printf "STATUS\n" | nc -U ~/.capybara/control.sock'
```

Or use the included `packaging/capybara-remote` wrapper:

```sh
capybara-remote mac.local status
capybara-remote mac.local stop
```

### Forwarding the Docker socket

OpenSSH 6.7+ supports forwarding Unix domain sockets directly:

```sh
# On the Linux, WSL, or Termux client
ssh -N -L /tmp/capybara-docker.sock:$HOME/.capybara/docker.sock mac.local &
export DOCKER_HOST=unix:///tmp/capybara-docker.sock
docker ps
```

In this setup, the VM, proxy, and container engine stay on the Mac while the remote Docker CLI communicates with them over SSH.

## Packaging for Non-macOS Systems

Linux (`apt`, `dnf`, `pacman`), Windows (Chocolatey, winget), and Termux packages are not published today because the current binary cannot execute on those hosts.

Shipping packages for those platforms makes sense once one of the following exists:

1. A standalone remote CLI client (talking to a Mac daemon over TCP or SSH), or
2. A native hypervisor backend (KVM on Linux, WHPX on Windows).

## Roadmap

1. **macOS host (shipped)**: VM lifecycle, `dockerd` guest, Compose support, `kqueue` vsock proxy, MCP server.
2. **Host-side port forwarder**: Expose published container ports on `127.0.0.1`.
3. **Remote TCP control transport**: Support remote CLI connections without manual SSH wrappers.
4. **Remote client packages**: `apt`, Chocolatey, and Termux packages for the portable client.
5. **KVM backend (Linux)** and **WHPX backend (Windows)**.
