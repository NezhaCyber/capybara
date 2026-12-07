# Architecture

capybara consists of one host daemon process (`capybara`) on macOS and one guest PID 1 process (`guest/init.s`) inside the Linux arm64 VM.

## Source Layout

```text
src/cli/        verb dispatch, argv parsing, control socket client, doctor, image fetcher
src/daemon/     fork/exec daemonization, pid file, signals, event loop, control protocol
src/vmm/        Objective-C runtime glue, VZVirtualMachineConfiguration, static blocks
src/net/        kqueue wrappers, ring buffers, connection table, data proxy, selftest/bench
src/sys/        memory/string routines, logging, paths, variadic libc wrappers, i18n
src/common/     struct offsets, constants, platform backend interface
src/mcp/        standalone capybara-mcp JSON-RPC stdio server
guest/init.s    Linux arm64 PID 1 (module loading, mounts, chroot, vsock relay)
```

## Process Model

```text
capybara start
   |
   +-- fork() ------------------------------+
   |                                        |
   v (parent)                               v (child)
 poll control.sock in 1 ms steps        setsid(), stdin -> /dev/null,
 (1 s timeout), print pid, select       stdout/stderr -> capybara.log,
 docker context, exit 0                 exec self as __daemon, write
                                        pid file, enter event loop
```

`capybara start` returns as soon as the control socket answers (~100 ms). Guest boot, disk provisioning, and `dockerd` startup continue asynchronously in the daemon.

The forked child calls `exec` on itself with the internal verb `__daemon` rather than launching the VM directly after `fork()`. `Virtualization.framework` rejects VM startup in a forked process that has inherited a Mach task and Foundation runtime state (failing with `VZErrorDomain Code=1`). Passing `--kernel`, `--initrd`, `--cpus`, `--memory`, and `--no-vm` in `argv` allows the exec'd daemon to reuse the standard CLI argument parser.

On the CLI side, `start` caches Docker context selection in `~/.capybara/context-ok` and only invokes `docker context use` again if `~/.docker/config.json` has a newer mtime.

## Threading and Synchronization

capybara runs a single application thread dedicated to the `kqueue` event loop and creates no pthreads. `Virtualization.framework` receives a dedicated serial dispatch queue (`dispatch_queue_create("dev.capybara.vm", NULL)`), and its completion blocks execute on libdispatch worker threads.

The connection table is mutated exclusively on the `kqueue` thread. When a `connectToPort:` completion block finishes on the VM queue, it stores the resulting file descriptor and state word for its slot and triggers an `EVFILT_USER` event (`NOTE_TRIGGER`) on ident `1` (registered once via `capy_kq_arm_user`).

```text
VZ dispatch queue            kqueue thread
-----------------            -------------
connect completes  ------->  EVFILT_USER (ident 1)
store fd & state    wake     scan slots, promote CONNECTING -> ACTIVE,
                             arm EVFILT_READ on guest fd
```

Because `kevent` with `EVFILT_USER` / `NOTE_TRIGGER` is thread-safe, no locks are needed in the proxy data path.

## Startup Sequence

Before spawning the daemon, the CLI removes any previous `~/.capybara/engine-ready` file so incoming Docker clients cannot mistake a stale marker for a running engine.

Inside `__daemon`, initialization proceeds in this order:

1. `signals_install`: ignore `SIGPIPE`; handle `SIGTERM` and `SIGHUP` by setting `_capy_stop`.
2. `listen_unix(control.sock)`: bind the control socket first so the parent CLI's readiness poll completes quickly.
3. `listen_unix(docker.sock)`: bind the Docker data socket before starting the guest.
4. `kqueue` + `proxy_init`: register both listening sockets and the `EVFILT_USER` wakeup event.
5. `vz_start`: build `VZVirtualMachineConfiguration` and start the VM asynchronously; completion arrives on the VM dispatch queue.

Because `docker.sock` accepts connections before the guest finishes booting, early `docker` requests are buffered in ring A while the slot remains in `CONNECTING`. The proxy does not dial `vsock:2375` until `~/.capybara/engine-ready` exists (touched by the guest after `docker version` succeeds). Until then, the slot retries every 300 ms for up to 300 attempts (90 s), avoiding premature EOFs from dialing the guest relay before `dockerd` is listening.

## Connection State Machine

The connection table holds 16 fixed slots of 48 bytes each:

| Offset | Field | Description |
| --- | --- | --- |
| 0 | `client_fd` | Accepted host socket descriptor (`-1` when unused) |
| 4 | `vsock_fd` | Guest vsock descriptor (`-1` until connected) |
| 8 | `state` | `FREE`, `CONNECTING`, `ACTIVE`, or `DEAD` |
| 12 | `flags` | EOF, backpressure, and in-flight dial flags |
| 16 | `bytes_a` | Client-to-guest byte count |
| 24 | `bytes_b` | Guest-to-client byte count |
| 32 | `gen` | 16-bit generation counter, incremented on slot reuse |
| 40 | `retries` | Engine-wait retry counter (max 300) |

```text
        accept                  vsock connect ok
FREE ----------> CONNECTING -------------------> ACTIVE
                     |  \                          |
   engine not ready: |   \ connect failed          | both EOF and both rings empty
   retry (300 ms)    |    \ after engine-ready     v
                     |     v                     FREE
                     |    DEAD
                     +---> retry up to 300 times (90 s)
```

During `CONNECTING`, host client reads are already armed and buffered into ring A. A failed vsock dial transitions the slot to `DEAD` only after `engine-ready` is present; prior to that, it schedules another retry.

## Data Path and Ring Buffers

Each connection slot has two 32 KiB ring buffers (ring A: client to guest, ring B: guest to client) carved at startup from a static 1 MiB `.bss` pool (`2 * 16 * 32 KiB`). Each ring stores `{buf, cap, mask, head, tail}` using monotonic 32-bit indices and a power-of-two mask, so readable bytes equal `tail - head`.

The proxy reads and writes directly against the ring's contiguous spans without intermediate temporary buffers:

```text
read(src, ring_tail_span)     -> advance tail
write(dst, ring_head_span)    -> advance head
```

- **Read events (level-triggered)**: When a ring becomes full, `EVFILT_READ` is disarmed on the source descriptor until space opens up, preventing busy-loop wakeups.
- **Write events (edge-triggered)**: `EVFILT_WRITE` is registered with `EV_ADD | EV_CLEAR` only after a `write()` returns `EAGAIN`, and removed once the ring drains.

## Event Tagging

Each `kevent` encodes routing metadata in its 64-bit `udata` field:

```text
 63      32 31      16 15        0
+----------+-----------+-----------+
|   kind   |    gen    |   slot    |
+----------+-----------+-----------+
```

`kind` is one of `CONTROL`, `DOCKER`, `USER`, `C_RX`, `V_RX`, `C_TX`, or `V_TX`. On dispatch, the 16-bit `gen` field is compared against the slot's current generation; mismatched events queued before a slot was recycled are discarded.

## Static Memory Layout

After startup, capybara performs no `malloc` calls. The daemon's own static buffers in `.bss` are:

- 1 MiB ring buffer pool
- 1 KiB connection table
- 4 KiB `kevent` batch buffer, 4 KiB control-reply buffer, and scratch space

Foundation and `libobjc` allocate heap objects once while constructing the VM configuration.

## Shutdown Sequence

A `STOP` control command, `SIGTERM`, or `SIGHUP` sets `_capy_stop`. After completing the current `kevent` batch, the daemon:

1. Unlinks `control.sock` and `docker.sock` so concurrent `capybara status` checks immediately report not running.
2. Calls `vz_stop`: if the VM is still `starting`, waits for it to settle (avoiding `VZErrorDomain` invalid state transition errors); treats `failed` as already stopped; otherwise requests shutdown and polls in 5 ms steps for up to 2 s.
3. Removes `capybara.pid`.

Because the daemon owns cleanup of sockets and the PID file, stale files only remain after `SIGKILL`. `listen_unix` unlinks any stale socket path before calling `bind()`.
