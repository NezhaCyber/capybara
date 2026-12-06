<div align="center">

<h1>capybara</h1>

<p><b>Imagine the Docker daemon, but in assembly.</b><br>
No Go runtime. No garbage collector. No wrapper binary.<br>
Under 140 KiB of AArch64 between <code>docker ps</code> and the guest's <code>containerd</code>.</p>

<p>
  <img src="https://img.shields.io/badge/host-macOS%20arm64-000000?style=for-the-badge&logo=apple&logoColor=white" alt="Host platform">
  <img src="https://img.shields.io/badge/client-any%20OS%20over%20ssh-2ea44f?style=for-the-badge&logo=openssh&logoColor=white" alt="Client platforms">
  <img src="https://img.shields.io/badge/language-ARM64%20Assembly-ff6600?style=for-the-badge" alt="Language">
  <img src="https://img.shields.io/badge/binary-137%20KiB-2ea44f?style=for-the-badge" alt="Binary size">
  <img src="https://img.shields.io/badge/checks-84%20passing-2ea44f?style=for-the-badge" alt="Tests">
  <img src="https://img.shields.io/badge/runtime-none-critical?style=for-the-badge" alt="Runtime">
  <a href="https://github.com/NezhaCyber/capybara/blob/main/LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue?style=for-the-badge" alt="License"></a>
</p>

<p>
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> ·
  <a href="docs/index.html">Docs</a>
</p>

</div>

![capybara help in a terminal](docs/images/help.png)

## 🎬 Demo

`capybara start` returns in about 100 ms. The guest keeps booting, and the first
`docker` command waits for its engine instead of failing with EOF — then the
project comes up.

![capybara status, capybara start, then docker compose up](docs/video/demo.gif)

[Full demo, 44 s (MP4, 1.4 MB)](docs/video/demo.mp4)

## 🔥 What this is

A container runtime host for macOS on Apple Silicon. The Docker CLI connects to
`$HOME/.capybara/docker.sock`; behind that socket sit a Virtualization.framework
VMM controller, a kqueue byte-stream proxy and a Linux guest init, all written in
AArch64 assembly and linked against `libSystem`, `libobjc` and
`Virtualization.framework`.

```
macOS host (arm64)                              Linux guest (arm64)
+--------------------------------+              +--------------------------------+
| docker CLI / compose           |              | containerd / dockerd           |
|   |                            |              |   ^                            |
|   v                            |              |   | /var/run/docker.sock       |
| ~/.capybara/docker.sock        |              |   |                            |
|   |                            |              | guest init + relay             |
|   v                            |              |   ^                            |
| kqueue proxy  (src/net)        |=== vsock ===>|   | AF_VSOCK 2375              |
|   |                            |              |   |                            |
| VZVirtualMachine (src/vmm)     |== virtiofs =>| /mnt/host                      |
+--------------------------------+              +--------------------------------+
```

## 🎯 Why we built it

> The daemon got bigger than the thing it runs.

Docker on a Mac is a VM, a Linux userspace, a Go daemon, a garbage collector and
a supervisor process per container. Twice a day that is fine. Running models and
long-lived projects locally is not twice a day: images, layers and build cache
pile up, and the memory the plumbing needs grows with them. The tell is that the
standard fix is "restart the VM".

Smaller daemon, same containers:

* **no runtime to warm up** — no GC pause, no heap that only grows
* **no wrapper layers** — one process, one kqueue, one connection table
* **nothing allocated after startup** — two fixed rings per connection, from a 1 MiB static pool
* **restart is free** — 137 KiB and no state

Not claimed: this does not make `dockerd` unpack layers faster and it does not
make the guest kernel faster. Those are still the bottlenecks. What gets cheap
is everything around them — boot, control plane, and the socket path that every
`docker` call crosses.

[docs/why.md](docs/why.md)

## ⚡ Where the speed comes from

| Mechanism | What it buys |
| --- | --- |
| Direct `objc_msgSend` into `Virtualization.framework` | no bridge layer, no C++ shim between the CLI and the hypervisor |
| Hand-built Objective-C block literals | completion handlers with no captured context and no heap |
| One kqueue, level-triggered reads, edge-triggered writes | a full ring parks the read side instead of spinning the loop |
| `read`/`write` straight at the ring's contiguous span | one syscall in, one syscall out, no `memcpy` on the hot path |
| 16-bit generation per slot | recycled connections cannot receive a stale event |
| Static `.bss` for every buffer | zero allocation after startup, so zero allocator work per request |

Full write-up: [docs/architecture.md](docs/architecture.md).

## 📦 Install

```sh
brew tap NezhaCyber/tap
brew trust NezhaCyber/tap      # Homebrew asks for this on third-party taps
brew install capybara
```

Or in one line, which taps it for you:

```sh
brew install NezhaCyber/tap/capybara
```

`brew install capybara` on its own will not work: there is no formula in
homebrew-core, so Homebrew only knows the name after the tap. Three ways in —
Homebrew, release tarball, source — are covered in
[docs/install.md](docs/install.md).

```sh
# or, straight from a release
curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
```

The installer verifies the published SHA-256 before it runs anything, and clears
the quarantine bit that an ad-hoc signed binary needs.

> **Platform.** Apple Silicon, macOS 13 or newer. The host half needs
> Virtualization.framework, which exists nowhere else. Termux, Linux and Windows
> are not supported — [docs/platforms.md](docs/platforms.md) explains what a
> port would actually take, and why an `apt` package would be a lie today.

## ✅ Requirements

| | |
| --- | --- |
| Host | Apple Silicon, macOS 13 or newer |
| Docker CLI | with the Compose v2 plugin — `docker compose version` answers |
| Docker Buildx | for `docker compose build` — `docker buildx version` answers |
| Guest image | about 110 MiB, downloaded once on the first `capybara start` |
| Engine disk | 32 GiB at `~/.capybara/disk.img`, created on the first start |

`capybara doctor` checks each link in the chain and prints the install command
next to whatever is missing:

```
$ capybara doctor
capybara · doctor
──────────────────────────────
✔ docker CLI
✔ docker compose plugin
✔ guest image
✔ daemon
✔ docker endpoint (docker version over the capybara socket)
✔ docker context 'capybara'
```

If `docker buildx version` fails, install the plugin and link it where the
Docker CLI looks:

```sh
brew install docker-buildx
mkdir -p ~/.docker/cli-plugins
ln -sfn "$(brew --prefix)/opt/docker-buildx/bin/docker-buildx" \
        ~/.docker/cli-plugins/docker-buildx
docker buildx version
```

Without it Compose falls back to the classic builder, and a Dockerfile that
uses `$BUILDPLATFORM` fails with `failed to parse platform : "" is an invalid
OS component`.

## 🚀 Quickstart

```sh
capybara start
```

No arguments. On first run it downloads the guest image from the release, boots
it, and starts the proxy:

```
$ capybara start
capybara · start
──────────────────────────────
✔ started, pid 34649
✔ docker context: capybara
· guest booting in the background; docker commands wait for the engine (first start provisions the disk)
· log: /Users/you/.capybara/capybara.log
```

The guest logs to `$HOME/.capybara/capybara.log`. Its init is PID 1 in the VM:

```
[guest] INFO :: starting
[guest] INFO :: vsock and net modules loaded
[guest] INFO :: mounts done
[guest] INFO :: listening on vsock 2375
```

It loads vsock, virtio-net and the failover module the latter depends on out of
`/mods`, then chroots into the Alpine rootfs and hands the boot to
`/etc/capybara-boot.sh`. The host attaches `VZNATNetworkDeviceAttachment`, so the
distro's DHCP client gets a lease — `[guest] INFO :: guest network
192.168.64.11/24` in the log — and `apk` can reach a mirror. That egress is what
a registry pull needs.

The engine needs a moment after the kernel is up. `start` has already returned
by then, so the first `docker` command waits for it — that wait is the one in
the demo above — and `docker compose up -d` runs the project from there.

`--kernel` and `--initrd` still exist for pointing at your own images.

`--no-vm` brings the daemon and both sockets up without a guest. That is how
the test suite exercises the control plane without downloading an image:

```sh
capybara start --no-vm
capybara status
capybara ps
capybara stop
```

### Sizing the guest

The guest defaults to 4 vCPU and 4096 MiB, both given to the VM at `start`:

```sh
capybara start --cpus 6 --memory 8192
```

`--memory` is in **MiB**, not GiB: 8192 is 8 GiB, and `--memory 8` is ignored,
as are `--cpus` values outside 1–32. Both are read only when a daemon starts;
if one is already running, `start` just reports that it is up, so run
`capybara stop` first. There is no disk-size flag either: the engine disk is a
fixed 32 GiB image at `~/.capybara/disk.img`.

### Logs, status, stop

```sh
tail -f ~/.capybara/capybara.log   # host log and guest console, in one file
capybara status                    # state, pid, cpus, memory
capybara stop                      # asks the guest to power off
capybara doctor                    # checks the chain from CLI to engine
```

`stop` leaves the Docker context on `capybara`: a later `docker` command fails
on the missing socket instead of quietly reaching another daemon. Hand it back
with `docker context use default`.

### The usual loop

```sh
capybara start --cpus 4 --memory 8192
docker context ls                  # capybara should be selected
docker compose up -d --build
docker compose logs -f
```

The first `docker` command after `start` waits for the guest engine; that is
expected. [docs/compose.md](docs/compose.md) covers the wait, the guest-side
ports and the rest.

## 🛠 MCP server

`capybara-mcp` lets an MCP client drive capybara: one tool per command, three
prompts for setup, troubleshooting and sizing the guest, and the reference
pages as resources. Build it, then hand the client the snippet it prints:

```sh
make mcp                 # build/capybara-mcp
capybara mcp --print-config
```

`capybara mcp` runs the server: the verb is a thin exec of the sibling binary,
so `capybara help` lists it and there is only one command name to remember.
There is nothing else to configure: the server looks for `capybara` next to
itself, then on `PATH`. It answers in English or Chinese, following the same locale
rules as the CLI. The tool list and the wire format are in
[docs/mcp.md](docs/mcp.md).

## 🌏 Language

The CLI answers in the device language: `LC_ALL`, `LC_MESSAGES` or `LANG` if set,
otherwise the macOS locale, otherwise English. Chinese locales get Chinese; a
locale that is set and is not Chinese wins, so `LANG=C` stays English on a
Chinese machine.

```
$ LANG=zh_CN.UTF-8 capybara help   # LC_ALL/LC_MESSAGES unset
capybara · 帮助
────────────────────────────────────────────────────
跑在轻量 arm64 虚拟机上的 Linux 容器
```

Keys in `status`, `ps` and `stat` stay English on purpose: the labels are the
surface a script parses, so `state` does not change because the laptop is
Chinese. Values are printed as an aligned `label : value` table.

## 🧱 How it is put together

```
src/cli/        verb dispatch, arguments, control socket client
src/daemon/     fork/setsid, pid file, signals, event loop, control protocol
src/vmm/        objc runtime glue, VZVirtualMachineConfiguration, block literals
src/net/        kqueue primitives, rings, connection table, the pump
src/sys/        mem/str, logging, paths, variadic libc shims
src/common/     struct offsets and constants
src/mcp/        MCP server: JSON-RPC on stdio, one tool per verb
guest/init.s    Linux arm64 PID 1: modules, mounts, chroot, vsock relay
docs/           markdown sources and the generated site
packaging/      install script and the Homebrew formula
tools/          site generator, terminal capture and image renderer
```

## 🧪 Tests

```
make test
```

84 checks, two layers:

| Layer | Count | Covers |
| --- | --- | --- |
| `tests/unit.c` | 36 | the primitives, linked against the real objects: `memcpy` at every length 0–100, `strlcpy` truncation, `utoa` against `snprintf`, ring wraparound and span clamping |
| `tests/run.sh` | 48 | the binary: CLI surface, control plane, daemon lifecycle, socket cleanup, and `capybara selftest` driving the proxy over socketpairs |

`make qa` runs both suites plus the measurements: 137 KiB binary, about 8 MiB
resident when idle, ~115 ms to ready, 585–868 MiB/s through the proxy. The
numbers and what they do not mean are in [docs/benchmarks.md](docs/benchmarks.md).

`make mcp-test` is separate: it drives the MCP server over its real transport
and checks the replies as JSON.

Nothing in the suite needs a VM, so it runs anywhere without downloading a guest
image. The guest half is exercised by hand and by the released image — the demo
above is one of those runs. [docs/testing.md](docs/testing.md) is explicit about
which half is which.

![test suite: 36 unit checks then 48 integration checks](docs/images/test-suite.png)

## 🩺 Troubleshooting

| Symptom | Likely cause | What to do |
| --- | --- | --- |
| `buildx Docker CLI plugin not found: falling back to the classic builder` | Compose cannot find the buildx plugin | install and link it (above), then `docker buildx version` |
| `failed to parse platform : "" is an invalid OS component` | the classic builder has no `$BUILDPLATFORM` | fix buildx and rebuild |
| `failed to solve: Canceled: context canceled` | the build ran out of guest memory, or the client was interrupted | `capybara stop`, then start with `--memory 8192` or more; keep `node_modules` and `.git` out with `.dockerignore` |
| `docker compose` cannot reach the engine | the context is not `capybara`, or the daemon is stopped | `docker context ls`, `capybara status`, `capybara start` |
| a `docker` command waits, then fails with EOF | the guest did not reach its engine within 90 s | `capybara doctor`; read `~/.capybara/capybara.log` and `~/.capybara/dockerd.log` |
| published ports do not answer on `127.0.0.1` | ports are bound inside the guest; there is no host forwarder | use the guest address from the log (`[guest] INFO :: guest network …`) |
| `kubectl` cannot reach a cluster | capybara runs one Docker daemon, not a Kubernetes cluster | not supported — see [limits](docs/compose.md#limits) |

## 📚 Documentation

Rendered: **[docs/index.html](docs/index.html)** — plain HTML, CSS and a few
lines of vanilla JS, no build step needed to read it, served straight out of the
repository.

| | |
| --- | --- |
| [Why](docs/why.md) | the problem, and what we think the daemon should weigh |
| [Install](docs/install.md) | Homebrew, release tarball, source, Gatekeeper, releases |
| [Platforms](docs/platforms.md) | macOS only, and what Linux or Windows would cost |
| [Compared to Colima](docs/comparison.md) | feature by feature, including what is missing |
| [Dockerfile & compose](docs/compose.md) | the engine wait, compose up, ports and troubleshooting |
| [Compatibility](docs/compatibility.md) | what has been run, what is expected, what is untested |
| [Architecture](docs/architecture.md) | process model, state machine, rings, event tagging |
| [Protocol](docs/protocol.md) | control verbs, data socket, guest wire format |
| [MCP server](docs/mcp.md) | the stdio server, its tools, prompts and resources |
| [Building](docs/building.md) | toolchain, signing, kernel image, CI runners |
| [Testing](docs/testing.md) | what the suite covers, what it does not |
| [Measurements](docs/benchmarks.md) | `make qa`: size, memory, startup, throughput |
| [ABI notes](docs/abi-notes.md) | the arm64 Darwin traps worth writing down |
| [Contributing](CONTRIBUTING.md) | build, conventions, tests, what gets turned down |
| [Support](SUPPORT.md) | where to ask, what to include, what is out of scope |
| [Security](SECURITY.md) | private reporting, supported versions, the threat model |
| [Code of conduct](CODE_OF_CONDUCT.md) | short, and enforced |

中文文档：[README.zh-CN.md](README.zh-CN.md) · [docs/zh/index.html](docs/zh/index.html)

## 🤝 Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md)

Bugs and features have issue templates. Vulnerabilities go private, never into a
public issue.

## 📄 License

MIT — see [LICENSE](https://github.com/NezhaCyber/capybara/blob/main/LICENSE).
