# Compared to Colima

Colima is the mature answer to this problem and this page does not pretend
otherwise. What follows is a row-by-row comparison of what their README lists
against what is in this tree today.

## Feature parity

| Capability | Colima | capybara | Note |
| --- | --- | --- | --- |
| `start` / `stop` / `status` | yes | yes | the daemon, sockets and VM lifecycle work |
| Runs a guest VM | yes | **kernel only** | a kernel boots and reaches the console; there is no userspace to boot into |
| Container runtime in the guest | Docker, containerd, Incus | **none** | no rootfs, no engine, so `docker run` cannot work |
| Automatic image download | yes | **no** | you supply the kernel; nothing is fetched |
| Port forwarding | automatic | **no** | |
| Volume mounts | configurable | **fixed** | one share, `$HOME/.capybara`, tag `capyfs` |
| Multiple instances | yes | **no** | one VM, one daemon |
| Kubernetes | optional | **no** | |
| `nerdctl`, `incus` | yes | **no** | |
| `ssh` into the VM | yes | **no** | |
| Config file / `--edit` | yes | **no** | flags only |
| `delete`, `list` | yes | **no** | `ps` reports the one machine |
| Disk management | yes | **no** | |
| Docker context activation | yes | **no** | you set `DOCKER_HOST` yourself |
| Rosetta / x86 emulation | yes | **no** | arm64 guest only |
| macOS Intel | yes | **no** | Virtualization.framework needs Apple Silicon |
| Linux host | yes | **no** | needs a KVM backend |
| GPU accelerated containers | yes | **no** | |

## What is actually done

The parts that are finished are the ones Colima does not expose:

| | |
| --- | --- |
| the host VMM | written directly against Virtualization.framework, no Lima, no QEMU |
| the socket proxy | kqueue, fixed rings, no allocation after startup |
| the daemon | fork, pid file, control socket, one thread, two sockets |
| the CLI | start/stop/status/ps/stat/selftest/bench, bilingual |
| the build | one `make`, 20 assembly files, 127 KiB, no runtime |

## Where the distance is

Counted by what a user can do with it, parity is roughly a third of the
interface and none of the capability: nothing can run a container yet.

Every missing row above is downstream of one thing:

> There is no guest userspace.

A kernel boots into nothing. Until an initramfs with this project's init and a
container engine exists, the daemon has a working proxy with nothing on the far
end of it.

## What closing it takes

In order, because each step needs the one before it:

1. **initramfs** — link `guest/init.s`, package it, boot to a prompt. Proves the
   guest half runs at all.
2. **guest rootfs with an engine** — a minimal Linux userspace with containerd
   or dockerd, reachable over the vsock relay.
3. **a network device** — the VM configuration has serial, virtiofs and vsock
   today and no NIC. Without one the guest cannot resolve or reach a registry,
   so `docker pull` would still fail with a working engine inside.
4. **provisioning** — `capybara start` fetches or builds the image, creates the
   disk, boots, waits for the engine, and sets the Docker context. This is what
   makes it "just works" rather than "bring your own kernel".
5. **then the conveniences** — mounts, ports, profiles, `delete`, `list`,
   `ssh`, Kubernetes.

Steps 1 to 3 are what turn a working VMM into a working container host. Steps 4
and 5 are what make it competitive with Colima rather than merely functional.

## Where capybara could win

Not on features — Colima has years of them. On the shape of the host process:

| | Colima | capybara |
| --- | --- | --- |
| host binary | Go + Lima, tens of megabytes | 127 KiB, static |
| host memory when idle | a Go runtime with a heap | ~1 MiB resident |
| allocation in the data path | Go runtime | none after startup |
| restart cost | VM + daemon | trivial |

That is the bet: same containers, far less machinery around them. It only pays
off once the guest exists.
