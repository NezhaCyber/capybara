# Architecture

Capybara is one host process plus one guest process. Everything below is about
how those two are wired.

## Process model

```
capybara start
   |
   +-- fork() ------------------------------+
   |                                        |
   v (parent)                               v (child)
 poll the control socket in             setsid(), stdin /dev/null,
 1 ms steps (1 s ceiling), print        stdout+stderr -> capybara.log,
 the pid, select the docker             exec itself as __daemon, write
 context, exit 0                       the pid file, run the loop
```

`start` returns when the **control socket** answers, which is roughly 100 ms,
not when the guest is ready. Everything after that — the boot, the engine, the
disk — belongs to the daemon, and the docker clients that arrive in the
meantime wait for it (see "Connection state machine" below).

`capybara start` forks and then **execs itself as `__daemon`**. The exec is not
decoration: a forked child inherits a mach task and a Foundation runtime that
Virtualization.framework refuses to start in, and it fails with a bare
`VZErrorDomain Code=1`. Only a process that never forked can own a VM.

The configuration travels to the exec'd process as argv (`--kernel`, `--initrd`,
`--cpus`, `--memory`, `--no-vm`), so the daemon re-parses it through the same
code path the user's command used.

Inside the daemon there is exactly one thread of ours. The kqueue loop owns it.
Virtualization.framework gets its own serial dispatch queue
(`dispatch_queue_create("dev.capybara.vm", NULL)`) and runs completion blocks
on libdispatch's worker threads. No pthreads are created by Capybara.

The CLI side of `start` is also worth one line: it caches the docker context
selection in `~/.capybara/context-ok` and only reruns `docker context use` when
`~/.docker/config.json` is newer, so a warm start does not pay for two docker
CLI launches.

The consequence worth stating plainly: **the connection table is only mutated
on the kqueue thread.** The VM completion block never touches it beyond storing
a file descriptor and a state word, then ringing the doorbell.

```
VZ dispatch queue            kqueue thread
-----------------            -------------
connect completes  ------->  EVFILT_USER on ident 1
store fd, state    wake      scan slots, promote CONNECTING -> ACTIVE,
                             arm EVFILT_READ on the guest fd
```

The doorbell is a kqueue user event, registered once by
`capy_kq_arm_user`. `kevent` with `EVFILT_USER` / `NOTE_TRIGGER` is safe from
any thread and is the only cross-thread call in the data path.

## Startup order

The order matters, and it is not the obvious one:

1. `signals_install` — SIGPIPE ignored, SIGTERM and SIGHUP set `_capy_stop`.
2. `listen_unix(control.sock)` — the control plane must answer before anything
   slow happens, because the CLI is waiting on it.
3. `listen_unix(docker.sock)` — the proxy also accepts before the guest exists.
4. `kqueue` + `proxy_init` — registers both listeners and the user event.
5. `vz_start` — builds the configuration and starts the guest; returns
   immediately, the outcome arrives on the VM queue.

A Docker client that connects during boot is accepted, its first request is
buffered into ring a, and it is served the moment the guest channel appears.
Nothing is refused because the VM is not ready yet.

One detail decides whether that works: the proxy does **not** dial the vsock
port until the guest says its engine is up. The relay starts listening on 2375
in the first second of the boot, long before dockerd exists; a connect there
succeeds and is closed at once, which arrives in the docker client as EOF. So
the slot stays `CONNECTING` and a retry is queued every 300 ms until
`<dir>/engine-ready` exists — the guest touches it only after `docker version`
has answered. A guest that never gets there is closed after 90 s rather than
held forever.

The CLI removes the previous boot's `engine-ready` marker before the daemon is
spawned, so no client can be served against a stale one.

## Connection state machine

Slot struct, 48 bytes, 16 slots:

| Offset | Field | Meaning |
| --- | --- | --- |
| 0 | `client_fd` | accepted host socket, -1 when unused |
| 4 | `vsock_fd` | guest channel, -1 until connected |
| 8 | `state` | FREE / CONNECTING / ACTIVE / DEAD |
| 12 | `flags` | EOF and backpressure bits |
| 16 | `bytes_a` | client to guest, for `status` |
| 24 | `bytes_b` | guest to client |
| 32 | `gen` | generation, bumped on reuse |
| 40 | `retries` | vsock dials while the engine boots, 300 max |

```
        accept                  vsock connect ok
FREE ----------> CONNECTING -------------------> ACTIVE
                     |  \                          |
        engine not   |   \ connect failed          | both EOF, both rings empty
        ready: retry |    \ after engine-ready     v
        (300 ms)     |     v                     FREE
                     |    DEAD
                     +---> back to CONNECTING, up to 300 times (90 s)
```

`CONNECTING` is not a waiting room with no work: client reads are already armed
and fill ring a. That is what lets a request sent during boot survive. A failed
dial only ends the slot when the engine is ready — while the guest is booting
it is the expected answer and the slot is retried.

## Data path

Two rings per connection, 32 KiB each, cut from one static 1 MiB `.bss` pool at
startup. A ring is `{buf, cap, mask, head, tail}` with monotonic 32-bit indices
and a power-of-two mask; readable is `tail - head`, and wraparound is free.

The pump never copies into a temporary:

```
read(fd, ring_tail_span)      -> one syscall into the ring
write(dst, ring_head_span)    -> one syscall out of the ring
advance_tail / advance_head
```

`read` and `write` are applied directly at the ring's contiguous span, so a
chunk costs two syscalls and no `memcpy` in the common case.

**Read events are level triggered.** When a ring fills, the read side is
disarmed rather than left armed. This is the difference between a stalled
transfer and a busy loop: a level-triggered read event that cannot make
progress is re-reported by every `kevent` call.

**Write events are edge triggered** (`EV_ADD | EV_CLEAR`) and are only armed
after a write actually returned `EAGAIN`, then dropped as soon as the ring
drains.

## Event tagging

Every kevent carries `udata`:

```
 63      32 31      16 15        0
+----------+-----------+-----------+
|   kind   |    gen    |   slot    |
+----------+-----------+-----------+
```

Kinds are `CONTROL`, `DOCKER`, `USER`, `C_RX`, `V_RX`, `C_TX`, `V_TX`. A slot
number alone is not enough: an event queued while a connection was alive can be
delivered after that slot has been recycled, so the generation is compared on
dispatch and stale events are dropped. This is the ABA problem that every
connection-pooling proxy has to answer, answered with 16 bits.

## Memory

Nothing is allocated after startup. The binary's resident set is the Mach-O
image plus:

* 1 MiB of ring pool
* 1 KiB of connection table
* 4 KiB event batch, 4 KiB control-reply and scratch buffers

`malloc` is never called; the only heap in the process belongs to Foundation and
libobjc, which allocate when the VM configuration is built and never again.

## Shutdown

`STOP` on the control socket, SIGTERM or SIGHUP all set `_capy_stop`. The loop
finishes the current event batch, then:

1. unlink both sockets — a `status` that connects during the guest-exit wait
   must get "not running" immediately, not a socket nobody is serving;
2. `vz_stop` — if the machine is still `starting`, wait for it to settle first
   (VZ raises "Invalid virtual machine state transition" otherwise), treat
   `failed` as already stopped, then ask it to stop and wait up to two seconds
   in 5 ms steps;
3. remove the pid file — it is the signal a following `start` waits on.

Sockets and pid file are removed by the daemon rather than the CLI, so a
`kill -9` followed by a restart is the only case that leaves stale files, and
`listen_unix` unlinks before binding to handle exactly that.
