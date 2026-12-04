# Compatibility

What has been run, what should work, and what has not been tried. The third
column is the one that matters — a matrix that only lists successes is not a
matrix.

## Host

| | Status | Notes |
| --- | --- | --- |
| macOS 26 on arm64 | **tested** | the machine this is developed on |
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
| Docker CLI over `docker.sock` | untested end to end | the proxy is a byte stream; it has no opinion about the protocol |
| dockerd 24, 25, 26 | untested | inside the guest, unmodified |
| containerd 1.7, 2.x | untested | ditto |
| Podman | unlikely | it expects a different socket layout; not a goal |
| Docker Compose | expected | it speaks the same API through the same socket |

The proxy does not parse Docker's protocol, so the CLI version should not
matter. "Should not" is not "tested" — that is why this row says untested.

## Guest

| | Status | Notes |
| --- | --- | --- |
| raw arm64 `Image` | **tested** | Debian 6.12 arm64 boots and reaches userspace |
| EFI-stub kernels (`MZ`) | **fails** | `VZErrorDomain Code=1`, "the virtual machine failed to start"; the boot loader will not take a PE image |
| gzip-compressed kernels | untested | accepted by the kernel check, never booted here |
| initramfs with `/init` | **tested** | `make initramfs` builds one; the guest init runs as PID 1 and mounts `/proc`, `/sys`, `/dev` |
| AF_VSOCK in the kernel | **fails on the test kernel** | `socket(AF_VSOCK)` returns an error on the Debian netboot kernel. The cause is not established: the image embeds no build config, so vsock may be absent, or present as a module this initramfs cannot load |
| guest networking | **absent** | the VM has serial, virtiofs and vsock only; there is no network device, so no registry is reachable |

The host side boots a kernel: `capybara start --foreground` with a raw arm64
`Image` reaches the serial console and panics only because there is no `/init`.
What does not exist yet is the guest userspace — an initramfs containing this
project's init and a container engine.

A useful detail learned the hard way: a distro kernel that is an **EFI-stub PE**
(the Alpine netboot `vmlinuz-virt`, for example) is accepted by the start-time
check and then refused by the boot loader with a bare `VZErrorDomain Code=1`.
A raw `Image` works. See [Testing](testing.md#what-is-not-covered).

## Reporting a configuration

If you run capybara on something not listed, open an issue with the template and
say what worked. Rows move from "expected" and "untested" to "tested" when
someone reports a run, and the report is worth more than a guess.

## Related

* [Platforms](platforms.md) — Linux, Windows, Termux and what they would cost
* [Building](building.md) — toolchain and kernel requirements in detail
* [Testing](testing.md) — what the suite does and does not prove
