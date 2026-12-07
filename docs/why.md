# Motivation

Running Docker on macOS requires a Linux VM plus a host-side control stack (VM manager, socket forwarder, and CLI wrapper). capybara focuses specifically on minimizing that host-side layer while keeping a standard Linux container engine inside the guest.

## Host vs. Guest Overhead

Over long-running local development sessions (especially when sharing laptop RAM with local models or large builds), resource usage grows across both sides of the VM boundary:

| Source | Location | Behavior |
| --- | --- | --- |
| Image layers | Guest disk and page cache | Unused build layers accumulate on disk and consume guest page cache. |
| Build cache | Guest disk | Unbounded by default until pruned. |
| Container logs | Guest disk | Default `json-file` logs do not rotate automatically. |
| Stopped containers | Guest metadata | Retain shims and writable layers until removed. |
| Host daemon heap | Host memory | Managed runtimes (such as Go) hold onto peak heap memory and incur GC overhead. |
| VM RAM allocation | Host memory | Guest memory stays reserved at the configured `--memory` ceiling. |

## What capybara Changes

capybara keeps `dockerd`, `containerd`, and `runc` unmodified inside an Alpine Linux guest, and replaces the host-side VM controller and socket proxy with a small AArch64 assembly binary:

- **No managed runtime on the host**: Links directly against `libSystem`, `libobjc`, `Foundation`, and `Virtualization.framework` with no Go runtime or garbage collector.
- **Static data-path memory**: Allocates a 1 MiB ring pool, 1 KiB connection table, and 4 KiB event batch statically in `.bss`. Active proxy transfers do not call `malloc`.
- **Single-threaded event loop**: One `kqueue` thread owns the connection table. `Virtualization.framework` completion handlers run on a serial libdispatch queue and notify the loop via `EVFILT_USER`, avoiding mutexes on the data path.
- **Fast control plane**: `capybara start` forks, execs the daemon, binds both Unix sockets, and returns in ~100 ms while the guest continues booting asynchronously.

## What capybara Does Not Change

- **Image layer unpacking and container execution**: Still performed by `dockerd` and `runc` inside the guest at guest disk speed.
- **Guest Linux boot**: Boot time depends on the minimal device set and Alpine initramfs, not a custom kernel.
- **VirtioFS throughput**: File sharing across `$HOME` has standard VirtioFS boundary overhead on large directory trees.
- **Benchmark scope**: Figures in [Benchmarks](benchmarks.md) measure host binary size, idle host RSS, daemon startup, and proxy ring throughput. They do not benchmark `docker pull`, layer unpacking, or container builds.
