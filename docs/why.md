# Motivation

Running containers on macOS requires a Linux VM plus a host-side control stack (VM manager, socket forwarder, and CLI wrapper). capybara focuses specifically on minimizing that host-side layer at the core level via macOS `Virtualization.framework` while keeping a standard Linux container engine inside the guest.

> **Do not use capybara in production.** capybara is **not** a replacement for Docker, Podman, or Colima. It is built strictly to solve local development and testing issues on Apple Silicon Macs, and its virtualization runtime is stateless by design.

## Local Machines vs. Headless Servers

capybara exists to solve a local-machine problem, not a production server problem:

- **On a server**, almost everything runs headless. There are no web browsers, IDEs, or dozens of desktop applications competing for memory alongside containers.
- **On a local MacBook**, the environment is very different: you have browsers with many tabs, IDEs, multiple desktop applications, local LLM models, and other tools all running at the same time.
- Under that load, heavyweight container desktop stacks (such as Docker Desktop and memory-hungry host daemon layers) tend to accumulate memory over time and cause your MacBook to slow down, jam, or hang.

capybara steps in at the core level by driving macOS `Virtualization.framework` directly with minimal host memory, so you can run heavy-loaded containers locally without hanging your computer.

## Who capybara Is Built For

capybara is built for **software engineers, QA testers, and AI engineers** who want to build, test, and run heavy containers locally without heavily relying on Docker Desktop or high-overhead host daemons.

It is **not** intended to replace:

- **Docker**: capybara runs standard `dockerd` inside the guest VM and works with the standard `docker` CLI.
- **Podman or Colima**: those are full-featured, general-purpose container platforms. capybara is a narrow, lightweight local runtime host focused solely on keeping host overhead minimal during local development and testing.
- **Production infrastructure**: capybara is never meant for production workloads or server deployments.

## Stateless by Design (Why Not Production)

**Do not run capybara in production.** Its virtualization layer and host runtime are intentionally stateless:

- capybara does not track persistent operational state, supervise long-lived production services, or maintain recovery state across restarts.
- The guest OS root filesystem runs in ephemeral RAM (`tmpfs`), and stopping capybara (`capybara stop`) or restarting your machine tears down the VM, removes runtime sockets and PID state, and clears running workloads and host memory completely.
- That behavior is **intended design**. In local development and QA testing, you do not want lingering runtime state hanging around in the background and periodically jamming or freezing your MacBook. Clearing that state off when you stop capybara keeps your machine clean and responsive—and makes it fundamentally unsuitable for production use.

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
