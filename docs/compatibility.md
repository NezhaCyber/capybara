# Compatibility

What has been run, what should work, and what has not been tried. The third
column is the one that matters — a matrix that only lists successes is not a
matrix.

## Host

| | Status | Notes |
| --- | --- | --- |
| macOS 26 on arm64 | **tested** | the machine this is developed on (26.7.2, M2) |
| macOS 14, 15 on arm64 | expected | uses only APIs available since 13 |
| macOS 13 on arm64 | expected | the floor: `VZVirtioConsoleDeviceSerialPortConfiguration` is macOS 13 |
| macOS 11, 12 | not supported | console devices do not exist there |
| Intel Mac | not supported | Virtualization.framework needs Apple Silicon |
| macOS in a VM | untested | nested virtualisation is not available |

The minimum is set by the framework, not by choice: `socketDevices` and
`initWithConfiguration:queue:` are macOS 11, directory sharing is macOS 12, and
the serial console device is macOS 13.

## Toolchain

| | Tested | Notes |
| --- | --- | --- |
| Xcode command line tools 17 | **tested** | clang only; no full Xcode needed |
| Homebrew `clang` | not needed | the system toolchain is enough |
| `ld.lld` | absent | only affects `make guest`; `make guest-obj` works without it |
| Python 3 | tested | only for `make site` and `make shots` |

## Container side

| | Status | Notes |
| --- | --- | --- |
| Docker CLI over `docker.sock` | **tested** | Docker 29.10 client, API 1.57: `version`, `ps`, `pull`, `run -p`, `rm`, `compose up -d` |
| dockerd in the guest | **tested** | 29.10.0, unmodified, started by the guest boot script |
| containerd | **tested** (version not recorded) | dockerd runs on it; the guest image packs both |
| Podman | unlikely | it expects a different socket layout; not a goal |
| Docker Compose | **tested** | the demo recording is `docker compose up -d` on a real project |
| `docker build` | expected | dockerd builds inside the guest; layers land on the engine disk |

The proxy does not parse Docker's protocol, so a different CLI version should
not matter. "Should not" is not "tested" — the rows above say which are which.

## Guest

| | Status | Notes |
| --- | --- | --- |
| raw arm64 `Image` | **tested** | the released `vmlinuz` boots to userspace over the serial console |
| EFI-stub kernels (`MZ`) | **fails** | `VZErrorDomain Code=1`, "the virtual machine failed to start"; the boot loader will not take a PE image |
| gzip-compressed kernels | untested | accepted by the start-time check, never booted here |
| initramfs with `/init` | **tested** | the released image; guest init runs as PID 1, mounts `/proc`, `/sys`, `/dev`, then chroots into Alpine |
| AF_VSOCK in the kernel | **tested** | the relay listens on 2375 and carries the Docker stream |
| guest networking | **tested** | `VZNATNetworkDeviceAttachment` + DHCP; registry pulls succeeded |
| engine disk | **tested** | 32 GiB sparse virtio-blk, ext4 formatted on first boot, mounted at `/var/lib/docker` |
| host home share | **tested** | `$HOME` at the same absolute path, plus `~/.capybara` as tag `capyfs` |
| engine readiness | **tested** | the guest touches `~/.capybara/engine-ready` once `docker version` answers |

A useful detail learned the hard way: a distro kernel that is an **EFI-stub PE**
(the Alpine netboot `vmlinuz-virt`, for example) is accepted by the start-time
check and then refused by the boot loader with a bare `VZErrorDomain Code=1`.
A raw `Image` works. See [Testing](testing.md#what-is-not-covered).

The guest userspace is real and runs containers, but it is also deliberately
minimal: no `ssh`, no port forwarder and no multiple instances. Those are
listed, with everything else that is missing, in
[Compared to Colima](comparison.md#where-the-distance-is).

## Reporting a configuration

If you run capybara on something not listed, open an issue with the template and
say what worked. Rows move from "expected" and "untested" to "tested" when
someone reports a run, and the report is worth more than a guess.

## Related

* [Platforms](platforms.md) — Linux, Windows, Termux and what they would cost
* [Building](building.md) — toolchain and kernel requirements in detail
* [Testing](testing.md) — what the suite does and does not prove
