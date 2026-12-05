# Compared to Colima

Colima is the mature answer to this problem and this page does not pretend
otherwise. What follows is a row-by-row comparison of what their README lists
against what is in this tree today.

## Feature parity

| Capability | Colima | capybara | Note |
| --- | --- | --- | --- |
| `start` / `stop` / `status` | yes | yes | the daemon, sockets and VM lifecycle work |
| Runs a guest VM | yes | yes | Virtualization.framework, an Alpine userspace and dockerd |
| Container runtime in the guest | Docker, containerd, Incus | Docker | the guest image carries dockerd 29.10 and containerd |
| `docker run` / `pull` / `build` | yes | yes | verified against a Docker 29.10 client; registry egress works over the guest NAT |
| Automatic image download | yes | yes | first `start` fetches `vmlinuz` + `initramfs.cpio.gz` (~110 MiB) from the release |
| Port forwarding | automatic | **no host forwarder** | published ports are served from the guest's address, not `127.0.0.1` |
| Volume mounts | configurable | **fixed** | `$HOME` shared at the same absolute path, plus `~/.capybara` (tag `capyfs`) |
| Multiple instances | yes | **no** | one VM, one daemon |
| Kubernetes | optional | **no** | |
| `nerdctl`, `incus` | yes | **no** | |
| `ssh` into the VM | yes | **no** | the control socket is the only interface |
| Config file / `--edit` | yes | **no** | flags only |
| `delete`, `list` | yes | **no** | `ps` reports the one machine |
| Disk management | yes | **no** | fixed 32 GiB sparse image, provisioned on first boot |
| Docker context activation | yes | yes | `start` creates and selects it; the selection is cached |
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
| the CLI | start/stop/status/ps/stat/doctor/selftest/bench, bilingual, ~100 ms to return |
| the guest | `guest/init.s` as PID 1, Alpine rootfs, dockerd/containerd, engine disk, NAT, vsock relay |
| provisioning | image download, disk format, engine wait, Docker context — no arguments |
| the build | one `make`, 20 assembly files, 137 KiB signed, no runtime |

The guest is not a custom container runtime: it is a stock `dockerd` in a small
Linux VM. What is custom is everything around it — the VMM, the proxy, the
daemon and the CLI are ~140 KiB of AArch64 with no Go runtime.

## Where the distance is

What is missing now is convenience rather than capability. A project with a
`Dockerfile` and a compose file builds and runs today, and the
[demo](video/demo.gif) is that flow, not a mock-up.

The remaining gaps, roughly in the order they matter for daily use:

1. **a host port forwarder** — published ports answer on the guest's address
   (printed in the log). Docker Desktop and Colima make them `localhost:port`.
2. **config file and multiple instances** — one guest, one engine, one disk.
3. **`ssh` and Kubernetes** — nothing to say beyond "not implemented".
4. **the platform matrix** — Rosetta, Intel Macs, Linux hosts and GPUs are all
   downstream of Virtualization.framework.
5. **mount configuration** — the shares are fixed to `$HOME` and
   `~/.capybara`, and there is no way to add a third directory.

## Where capybara could win

Not on features — Colima has years of them. On the shape of the host process:

| | Colima | capybara |
| --- | --- | --- |
| host binary | Go + Lima, tens of megabytes | 137 KiB signed, static |
| host memory when idle | a Go runtime with a heap | ~8 MiB resident |
| allocation in the data path | Go runtime | none after startup |
| `start` to prompt | seconds | ~100 ms |
| restart cost | VM + daemon | trivial |

The guest still runs a full `dockerd` and `containerd`, so pull, build and
container start are as fast as the guest and its disk make them. The bet is
that everything between `docker ps` and the guest should not need a runtime of
its own.
