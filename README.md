# capybara

**Imagine the Docker daemon, but in assembly.** No Go runtime, no garbage
collector, no wrapper binary — under 120 KiB of AArch64 between `docker ps` and
the guest's `containerd`.

The host side is a Virtualization.framework VMM controller, a kqueue byte-stream
proxy and a CLI/daemon, linked against `libSystem`, `libobjc` and
`Virtualization.framework` with no runtime of their own. The guest side is a
Linux arm64 init that mounts the host share and relays vsock to the engine.

![capybara help in a terminal](docs/images/help.png)

The Docker CLI talks to `$HOME/.capybara/docker.sock`. Nothing else about the
host changes.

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

## Status

| Piece | State |
| --- | --- |
| CLI, paths, control socket, daemon lifecycle | works, 35 checks in `make test` |
| kqueue proxy engine, rings, byte accounting | works, `capybara selftest` |
| Virtualization configuration | validates; needs a kernel image to boot |
| Guest init | assembles to ELF arm64; linking needs `ld.lld` |
| Booting a guest end to end | not done in this tree — no kernel vendored |

![selftest](docs/images/selftest.png)

Two things stand between this tree and a running container, and both are
environmental rather than code:

1. **The entitlement.** Virtualization.framework refuses a VM to any process
   without `com.apple.security.virtualization`, sandboxed or not. `make sign`
   applies it.
2. **A kernel.** An arm64 `Image`, an EFI-stub kernel or a gzip archive at
   `$HOME/.capybara/vmlinuz`, or wherever `--kernel` points.

## Install

```
brew tap NezhaCyber/tap
brew install capybara
```

Or take the release tarball, or build it yourself — [docs/install.md](docs/install.md)
covers all three, the Gatekeeper story, and why there is no `apt` package.

## Quickstart

```
make                    # build/capybara
make sign               # ad-hoc sign with the virtualization entitlement
make test               # the suite
./build/capybara start --no-vm     # daemon, sockets, no guest
./build/capybara status
./build/capybara stop
```

![quickstart](docs/images/quickstart.png)

With a kernel in place, drop `--no-vm` and point Docker at the socket:

```
./build/capybara start --kernel /path/to/Image --initrd /path/to/initramfs
export DOCKER_HOST=unix://$HOME/.capybara/docker.sock
docker ps
```

Re-signing is needed after every rebuild; linking drops the signature.

## Commands

```
capybara start [--kernel PATH] [--initrd PATH] [--cpus N] [--memory MB]
               [--foreground] [--no-vm]
capybara stop
capybara status
capybara ps
capybara selftest
capybara version
```

`--no-vm` runs the control plane and both sockets without booting a guest, so
the proxy and the daemon can be tested anywhere. `--foreground` keeps the
daemon attached and logs to stderr.

The control socket speaks a line protocol, if you would rather not use the CLI:

```
$ printf 'STATUS\n' | nc -U "$HOME/.capybara/control.sock"
state=running
pid=40231
cpus=4
mem=4096
active=1
rx=118420
tx=942113
```

## Why it is shaped this way

The VM boots once. The socket path runs on every `docker` call and every layer
pull, which is where the CPU time and the latency actually live. So the proxy is
the part written with the most care: two fixed rings per connection carved from
a static 1 MiB pool, `read`/`write` straight at the ring's contiguous span, no
allocation after startup, no `memcpy` in the common case.

Read events are level triggered and get disarmed when a ring fills; write events
are edge triggered and only armed after a write returned `EAGAIN`. That
combination is what keeps a slow guest from turning the loop into a spin, and
every kevent carries a slot generation so an event queued before a connection
closed cannot be applied to whoever moved into the slot.

None of this needs to be assembly to be fast, and pretending otherwise would be
the easy lie. It is assembly because that was the brief, and the parts where the
language genuinely pays — direct `objc_msgSend`, hand-built block literals, a
data path with no runtime between the syscall and the ring — are the parts that
would otherwise have had a runtime underneath them.

## Layout

```
src/cli/        verb dispatch, args, control socket client
src/daemon/     fork/setsid, pid file, signals, event loop, control protocol
src/vmm/        objc runtime glue, VZVirtualMachineConfiguration, blocks
src/net/        kqueue primitives, rings, connection table, the pump
src/sys/        mem/str, logging, paths, variadic libc shims
src/common/     struct offsets and constants
guest/init.s    Linux arm64 PID 1: mounts, vsock listener, relay
docs/           markdown sources and the generated site (index.html + assets/)
packaging/      install script and the Homebrew formula
tools/          site generator, terminal capture and image renderer
```

## Documentation

The same pages, rendered: **[docs/index.html](docs/index.html)** — plain HTML and
CSS, no build step needed to read it. `make site` regenerates it from the
markdown, `make site-check` fails when a page has drifted from its source.

| | |
| --- | --- |
| [docs/install.md](docs/install.md) | Homebrew, release tarball, source, Gatekeeper, cutting a release |
| [docs/architecture.md](docs/architecture.md) | process model, state machine, data path, event tagging, memory |
| [docs/protocol.md](docs/protocol.md) | control verbs, data socket, guest wire format, exit codes |
| [docs/building.md](docs/building.md) | toolchain, linker symbols, signing, kernel image, troubleshooting |
| [docs/testing.md](docs/testing.md) | what the suite covers, what it does not, how to add a check |
| [docs/abi-notes.md](docs/abi-notes.md) | the arm64 Darwin traps: variadic args, errno, GOT, blocks, struct layouts |

## Limitations

* No kernel image is vendored, so the tree builds and tests but does not boot.
* Guest networking is not configured. The proxy only needs vsock; egress would
  need a `VZFileHandleNetworkDeviceAttachment` on the host and netlink bring-up
  in the guest.
* `ld.lld` is not part of the command line tools. `make guest` stops at
  relocatable objects without it, which is enough to prove the guest code
  assembles.
* The guest relay forks twice per connection rather than polling. One process
  pair per proxied socket: simple and correct, not clever.
* Single-user model. The sockets are ordinary files under `$HOME` and the
  control plane has no authentication beyond filesystem permissions.

## License

Not chosen yet.
