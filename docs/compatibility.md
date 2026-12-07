# Compatibility

This matrix records which host versions, toolchains, container tools, and guest formats have been verified, which are expected to work, and which are unsupported or untested.

## Host Operating System

| Environment | Status | Notes |
| --- | --- | --- |
| macOS 26 (arm64) | **Tested** | Primary development machine (macOS 26.7.2, Apple M2). |
| macOS 14, 15 (arm64) | Expected | Uses only APIs introduced in macOS 13 or earlier. |
| macOS 13 (arm64) | Expected | Minimum version; `VZVirtioConsoleDeviceSerialPortConfiguration` requires macOS 13. |
| macOS 11, 12 | Unsupported | Missing serial console configuration APIs. |
| Intel Mac (`x86_64`) | Unsupported | Binary is arm64 and `Virtualization.framework` Linux guest features require Apple Silicon. |
| macOS inside a VM | Untested | Nested virtualization is not available. |

Minimum API requirements: `socketDevices` and `initWithConfiguration:queue:` (macOS 11), VirtioFS directory sharing (macOS 12), and `VZVirtioConsoleDeviceSerialPortConfiguration` (macOS 13).

## Toolchain

| Tool | Status | Notes |
| --- | --- | --- |
| Xcode Command Line Tools 17 | **Tested** | Provides `clang`, `as`, `ld`, and `codesign`; full Xcode is not required. |
| Homebrew `clang` | Not needed | System Command Line Tools are sufficient. |
| `ld.lld` | Optional | Required only for `make guest`; `make guest-obj` works without it. |
| Python 3 | **Tested** | Used only for `make site`, `make shots`, `make mcp-test`, and `tools/mkinitramfs.py`. |

## Container Stack

| Component | Status | Notes |
| --- | --- | --- |
| Docker CLI over `docker.sock` | **Tested** | Docker 29.10 client (API 1.57): `version`, `ps`, `pull`, `run -p`, `rm`, `compose up -d`. |
| Guest `dockerd` | **Tested** | Unmodified `dockerd` 29.10.0 started by `/etc/capybara-boot.sh`. |
| Guest `containerd` | **Tested** | Bundled with the released guest image alongside `dockerd`. |
| Docker Compose v2 | **Tested** | Verified with `docker compose up -d` (recorded in the demo). |
| `docker build` / Buildx | Expected | Executed by `dockerd` inside the guest; requires the host `docker-buildx` CLI plugin for `$BUILDPLATFORM`. |
| Podman | Unsupported | Expects a different socket layout; not a target. |

Because the host proxy forwards raw bytes without parsing Docker HTTP traffic, other Docker CLI versions should work as long as they are compatible with the guest `dockerd`.

## Guest Kernel and Rootfs

| Feature | Status | Notes |
| --- | --- | --- |
| Raw arm64 Linux `Image` | **Tested** | Released `vmlinuz` boots cleanly to userspace over `hvc0`. |
| EFI-stub kernels (`MZ` header) | **Fails** | Passes initial magic check, then rejected by `VZLinuxBootLoader` with `VZErrorDomain Code=1`. |
| Gzip-compressed kernels (`1f 8b`) | Untested | Accepted by the magic-byte check, not yet booted. |
| Initramfs with `/init` | **Tested** | Released `initramfs.cpio.gz` runs `guest/init.s` as PID 1 and chroots into Alpine. |
| Kernel `AF_VSOCK` | **Tested** | Guest relay listens on port `2375` and forwards to `/var/run/docker.sock`. |
| Guest NAT networking | **Tested** | `VZNATNetworkDeviceAttachment` with DHCP; registry pulls verified. |
| Engine disk (`virtio-blk`) | **Tested** | 32 GiB sparse ext4 image formatted on first boot and mounted at `/var/lib/docker`. |
| VirtioFS shares | **Tested** | `$HOME` mounted at the same absolute path; `~/.capybara` mounted under tag `capyfs`. |
| Readiness marker | **Tested** | Guest writes `~/.capybara/engine-ready` once `docker version` responds. |

## Reporting Untested Configurations

If you run capybara on a macOS version, chip, or Docker version currently marked *Expected* or *Untested*, open an issue with your environment details so this table can be updated.

## Related

- [Platforms & Remote Access](platforms.md)
- [Building & Releasing](building.md)
- [Testing](testing.md)
