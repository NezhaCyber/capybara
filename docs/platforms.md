# Platforms

capybara runs on macOS on Apple Silicon, and only there. This page is about why
that is a backend question rather than a packaging one, and what each extra
platform would actually cost.

## Support matrix

| Host | Hypervisor API | Event loop | Unix sockets | Status |
| --- | --- | --- | --- | --- |
| macOS arm64 | Virtualization.framework | kqueue | `AF_UNIX` | **shipped** |
| Linux x86_64 / arm64 | KVM (`/dev/kvm` ioctls) | epoll | `AF_UNIX` | not implemented |
| Windows 11 arm64 / x64 | WHPX | IOCP or select | named pipes | not implemented |

## Why Linux is not a rebuild

The host half of this program is a virtual machine monitor. On macOS the entire
hypervisor is a framework you call with messages; on Linux it is an ioctl
protocol you implement:

| Job | macOS | Linux |
| --- | --- | --- |
| create a VM | `[[VZVirtualMachine alloc] initWithConfiguration:]` | `ioctl(/dev/kvm, KVM_CREATE_VM)` |
| map guest memory | a property on the configuration | `KVM_SET_USER_MEMORY_REGION` |
| run a vcpu | the framework's own thread | `mmap` the vcpu, then `ioctl(KVM_RUN)` in a loop and decode every exit reason |
| virtio-vsock | `VZVirtioSocketDeviceConfiguration` | a user-space virtio device: queue pairs, descriptors, a `vhost-vsock` or hand-rolled transport |
| virtio-fs | `VZVirtioFileSystemDeviceConfiguration` | `virtiofsd`, the FUSE-over-virtio protocol, and a daemon to talk to |
| guest console | `VZVirtioConsoleDeviceSerialPortConfiguration` | another virtio device |

Everything in the right-hand column is work this repository has not done. The
macOS backend is roughly 3,600 lines of assembly across `src/vmm` and `src/net`;
a KVM backend is another one of those, not a recompile.

Windows is the same story with WHPX and Hyper-V instead of KVM, plus a different
process, socket and console model.

> There is a second reason nobody should want this on Linux: Linux already runs
> Linux containers natively. The wrapper stack this project exists to slim down
> — VM, supervisor, socket forwarder — does not exist there. A daemon on Linux
> would be competing with `dockerd` running on the bare kernel, which is faster
> than anything a VM can offer.

## What is portable today

| Module | Portable | Becomes |
| --- | --- | --- |
| `src/sys/mem.s`, `src/net/ringbuf.s`, `src/cli/argv.s` | yes | unchanged |
| `src/daemon/ipc.s` (control protocol) | yes | unchanged |
| `src/net/kqueue_loop.s` | no | epoll on Linux, IOCP on Windows |
| `src/daemon/daemon.s` | no | `fork` on Linux, `CreateProcess` on Windows |
| `src/vmm/*` | no | a new backend per platform |

The seam is written down in
[`src/common/platform.inc`](https://github.com/NezhaCyber/capybara/blob/main/src/common/platform.inc),
which lists the nine entry points a backend must provide.

## The realistic path to `apt` and `choco`

A package manager can only install something that runs. There are two artifacts
that would make sense before a full port:

1. **A client.** Split the CLI into a portable binary that speaks the control
   protocol to a daemon running on a Mac, over TCP or SSH. The protocol is one
   line of text per connection, so the client is small — tens of KiB, no
   hypervisor, no guest. That would give `apt`, `choco` and Termux something
   real: `capybara status --remote mac.local` telling you what your Mac's
   containers are doing.
2. **A KVM backend**, which is the actual port, and a much bigger project.

The client needs two things that do not exist yet: a network transport in the
daemon (it listens on a unix socket today), and a syscall shim, because this
codebase calls `libSystem` and a Linux build would map the same symbols onto
`svc #0`.

## Driving a Mac from another machine

The hypervisor has to be on the Mac. The *client* side does not, and that is
what makes this usable from Linux, WSL, Termux or a second Mac today — without
any binary built for those platforms.

The control plane is one line of text over a unix socket, and ssh can carry it:

```
ssh mac.local 'printf "STATUS\n" | nc -U ~/.capybara/control.sock'
```

`packaging/capybara-remote` wraps that:

```
capybara-remote mac.local status
capybara-remote mac.local stop
```

For the container sockets rather than the control plane, forward the unix
socket instead. OpenSSH 6.7 and later can forward unix sockets directly:

```
# on the Linux / WSL / Termux box
ssh -N -L /tmp/capybara-docker.sock:$HOME/.capybara/docker.sock mac.local &
export DOCKER_HOST=unix:///tmp/capybara-docker.sock
docker ps
```

The Docker CLI is unchanged, it is still talking to a unix socket, and the
bytes travel over ssh to the proxy on the Mac. Everything after that hop is the
same path a local client takes.

What this does not give you: a container engine on the local machine. The VM,
the proxy and the daemon stay on the Mac. That is the design, not a limitation
to be worked around.

## What a Linux package would contain, when it exists

```
/usr/bin/capybara           the client  (or the daemon, after a KVM backend)
/lib/systemd/system/capybara.service
/usr/share/doc/capybara/    this documentation
```

Windows the same with a `.nuspec` for Chocolatey, an install script that puts
the binary in `ProgramData`, and a service registration.

Neither exists. Adding them now would ship an installer for a binary that cannot
run, which is worse than shipping nothing.

## Roadmap

1. macOS — **shipped**: the guest boots, dockerd runs, compose works, the proxy
   carries Docker traffic
2. a host-side port forwarder, so published ports answer on `localhost`
3. remote control protocol over TCP
4. client packages: `apt`, `choco`, Termux
5. KVM backend for Linux
6. WHPX backend for Windows

Steps 2 and 3 are the ones that matter, and 3 is small enough to be the next
thing worth building.

## What we will not do

Ship an `apt` or `choco` package that installs a binary which fails on first
run. If `brew install capybara` works and `apt install capybara` refuses with a
clear reason, that is the honest pair of outcomes.
