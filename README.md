# capybara

A container runtime host for macOS on Apple Silicon. Three pieces, all in
AArch64 assembly:

* a Virtualization.framework VMM controller, driven through `objc_msgSend` from
  hand-written calls rather than a compiled language runtime
* a kqueue byte-stream proxy that carries the Docker API socket into the guest
  over virtio-vsock, with fixed ring buffers and no allocation after startup
* a Linux arm64 guest init that mounts the host share, listens on vsock and
  copies bytes to the container engine's unix socket

The Docker CLI talks to `$HOME/.capybara/docker.sock`. Nothing else about the
host changes.

## Status

| Piece | State |
| --- | --- |
| CLI, paths, control socket, daemon lifecycle | works, covered by `make test` |
| kqueue proxy engine, ring buffers, byte accounting | works, covered by `capybara selftest` |
| Virtualization configuration (boot loader, virtiofs, vsock, entropy, console) | validates with the entitlement; needs a real kernel image to boot |
| Guest init (`guest/init.s`) | assembles to an ELF arm64 object; link needs `ld.lld` |
| Booting a guest end to end | not done here: no kernel image in the repo |

Two things are required before `capybara start` can produce a running guest,
and both are environmental rather than code:

1. **The entitlement.** Virtualization.framework refuses a VM to any process
   without `com.apple.security.virtualization`, sandboxed or not. `make sign`
   applies it ad hoc. Without it the configuration validates and then comes back
   with `The process doesn't have the "com.apple.security.virtualization"
   entitlement.`
2. **A kernel.** An arm64 Linux `Image`, an EFI-stub kernel or a gzip archive at
   `$HOME/.capybara/vmlinuz`, or wherever `--kernel` points. `start` checks the
   first 64 bytes before forking, because `VZLinuxBootLoader` raises an
   exception rather than returning an error for a file it cannot parse.

## Build

```
make            # build/capybara
make sign       # ad-hoc sign with the virtualization entitlement
make test       # the suite in tests/run.sh
make guest-obj  # guest/init.s -> ELF arm64 relocatable objects
make guest      # same, linked; needs ld.lld, skipped otherwise
```

Requires the command line tools only: `clang`, `as`, `ld`, `codesign`. No
package manager, no Swift, no Rust.

## Usage

```
capybara start [--kernel PATH] [--initrd PATH] [--cpus N] [--memory MB] [--foreground] [--no-vm]
capybara stop
capybara status
capybara ps
capybara selftest
capybara version
```

Point the Docker CLI at the proxy:

```
export DOCKER_HOST=unix://$HOME/.capybara/docker.sock
docker ps
```

`--no-vm` runs the control plane and both sockets without booting a guest. It
exists so the proxy and daemon can be tested on a machine with no kernel image.

Control protocol, if you want to drive it by hand:

```
printf 'STATUS\n' | nc -U $HOME/.capybara/control.sock
```

Verbs are `PING`, `STATUS`, `PS`, `STOP`, newline terminated, one command per
connection. Replies are `key=value` lines.

## Layout

```
src/cli/main.s        verb dispatch, start/stop/status, kernel check
src/cli/argv.s        flag scanning
src/cli/client.s      control socket client
src/daemon/daemon.s   fork/setsid, pid file, signals, unix listener
src/daemon/run.s      startup order and the event loop
src/daemon/ipc.s      control protocol handlers
src/vmm/objc.s        class lookup, selectors, NSString/NSURL/NSArray builders
src/vmm/vz_vm.s       VZVirtualMachineConfiguration, block literals, vsock connect
src/net/kqueue_loop.s kqueue primitives, wakeup channel, timed wait
src/net/ringbuf.s     the two fixed rings per connection
src/net/proxy.s       connection table, fill/flush, event dispatch
src/net/selftest.s    proxy exercise over socketpairs, no VM needed
src/sys/mem.s         memset/memcpy/strlen/strcmp/strlcpy/utoa/atou
src/sys/log.s         stderr formatting, errno, termination
src/sys/paths.s       $HOME expansion and the .capybara directory
src/sys/libc.s        shims for variadic libSystem calls
src/common/*.inc      struct offsets and constants
guest/init.s          Linux arm64 PID 1 and vsock relay
tests/run.sh          the suite
```

## Design notes

**Why the proxy is the interesting part.** VM boot happens once; the socket path
runs on every `docker` call and every layer pull. Bytes move through two 32 KiB
rings per connection, carved from a static 1 MiB pool, so the data path performs
no allocation and no copy that is not a `read`/`write` into or out of a ring.

**Read events are level triggered, write events are not.** When a ring fills the
read side is disarmed instead of being left to fire again; that is what keeps a
slow guest from turning the loop into a spin. Writes only arm an `EVFILT_WRITE`
after a write actually returned `EAGAIN`.

**Slots carry a generation number.** A kevent that was queued before a
connection closed must not be applied to whoever moved into the slot, so every
event's `udata` holds slot, generation and kind, and stale generations are
dropped.

**Objective-C blocks are built by hand.** `startWithCompletionHandler:` and
`connectToPort:completionHandler:` need a block literal. Both are static global
blocks in `.bss` — `isa`, flags with `BLOCK_IS_GLOBAL`, an invoke pointer and a
descriptor — so the runtime never copies them and no heap is involved. The vsock
completion recovers its proxy slot from the block's own address, since the block
pool is a fixed-stride array.

**One thread mutates the connection table.** VM callbacks arrive on the VM's
dispatch queue and only store a file descriptor and a state word, then trigger
`EVFILT_USER`. The kqueue thread notices the wakeup and promotes the slot. That
keeps every table mutation on one thread without a lock.

**`fcntl` and `open` are variadic.** On arm64 Darwin the third argument goes on
the stack, not in `x2`. Calling it the register way silently does nothing. See
`src/sys/libc.s`.

## Limitations

* The guest needs a kernel image; none is vendored. `guest/init.s` produces the
  initramfs payload but the cpio archive itself is not built here.
* Guest networking is not configured. The proxy only needs vsock; adding egress
  means a `VZFileHandleNetworkDeviceAttachment` on the host and netlink bring-up
  in the guest.
* `ld.lld` is not part of the command line tools. Without it `make guest` stops
  at relocatable objects, which is enough to check that the guest code assembles.
* The relay inside the guest forks twice per connection rather than polling.
  Simple and correct, one process pair per proxied socket.

## License

Not chosen yet.
