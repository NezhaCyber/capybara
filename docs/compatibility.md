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
| Linux kernel 5.4+ arm64 | untested | 5.4 is where virtiofs landed |
| Linux kernel 6.x arm64 | untested | the target configuration |
| EFI-stub kernels | untested | accepted by the kernel check, never booted here |
| gzip-compressed kernels | untested | accepted by the kernel check, never booted here |
| initramfs with `/init` | untested | `guest/init.s` builds; it has never run |

Everything in the guest column is honest absence: this repository builds and
tests the host side, and no guest has been booted from it. See
[Testing](testing.md#what-is-not-covered).

## Reporting a configuration

If you run capybara on something not listed, open an issue with the template and
say what worked. Rows move from "expected" and "untested" to "tested" when
someone reports a run, and the report is worth more than a guess.

## Related

* [Platforms](platforms.md) — Linux, Windows, Termux and what they would cost
* [Building](building.md) — toolchain and kernel requirements in detail
* [Testing](testing.md) — what the suite does and does not prove
