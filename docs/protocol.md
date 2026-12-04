# Protocol

Two sockets, one private and one public, plus the guest half of the wire.

## Control socket

`$HOME/.capybara/control.sock`, `AF_UNIX`, `SOCK_STREAM`, mode from `umask`.

One command per connection. The client connects, writes one newline-terminated
line and reads until EOF. The daemon closes after replying, so EOF is the end of
the reply — there is no length prefix and nothing to parse beyond lines.

Commands are uppercase and at most 63 bytes. Anything longer is truncated and
therefore matches no verb, which fails safe: no command is recognised by a
prefix.

| Verb | Reply |
| --- | --- |
| `PING` | `pong` |
| `STATUS` | `state=`, `pid=`, `cpus=`, `mem=`, `active=`, `rx=`, `tx=` |
| `PS` | `name=`, `state=`, `cpus=`, `mem=` |
| `STAT` | `STATUS` plus `uptime_s=`, `rss_kb=`, `rss_peak_kb=`, `slots=`, `kernel=`, `initrd=` |
| `STOP` | `ok`, then shutdown |
| anything else | `error unknown command` |

Example:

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

`state` is one of `idle`, `starting`, `running`, `stopping`, `stopped`,
`failed`. With `--no-vm` the daemon stays at `idle` because no guest was
attempted.

`rx` and `tx` are cumulative bytes across all connections since the daemon
started, counted at delivery time (`tx` is what left the host toward the guest).

`STAT` is the report `capybara stat` prints. `rss_kb` and `rss_peak_kb` come
from `task_info(TASK_BASIC_INFO_64)` and `getrusage` inside the daemon, so they
are the daemon's own numbers and not a guess made from outside:

```
$ capybara stat
state=running
pid=40231
uptime_s=5307
cpus=4
mem=4096
rss_kb=1072
rss_peak_kb=1088
slots=16
active=2
rx=118420
tx=942113
kernel=/Users/you/.capybara/vmlinuz
initrd=/Users/you/.capybara/initramfs.cpio.gz
```

There is deliberately no per-container section: without a guest userspace there
is no container to enumerate, and a zero there would read as "no containers
running" instead of "cannot know".

### Client behaviour

The CLI treats "cannot connect" as "not running", not as an error to retry.
`start` is the exception: after forking it polls the control socket every 50 ms
for up to two seconds so that "started" means "answering".

### Daemon behaviour

The accepted socket is set non-blocking and the command is gathered with a
budget of fifty one-millisecond rounds. A client that connects and says nothing
therefore costs 50 ms and one slot, not the whole event loop. This is not
theoretical: before that budget existed, a half-open control connection could
stall the data plane, and the test suite caught it about one run in fifteen.

## Data socket

`$HOME/.capybara/docker.sock` is a plain byte-stream proxy. There is no HTTP
awareness and no framing of our own — Docker's protocol already frames itself,
and anything that tries to parse it would be a liability.

```
DOCKER_HOST=unix://$HOME/.capybara/docker.sock
```

Each accepted client gets its own vsock connection, because Docker's stream
multiplexing happens above the socket, not below it:

```
docker CLI -> docker.sock -> proxy slot -> vsock 2375 -> guest relay -> /var/run/docker.sock
```

`ECONNRESET` and `EPIPE` close the slot; both directions must reach EOF with
both rings empty before the slot is released, so a truncated transfer is not
reported as a clean close.

## Guest side

The guest init binds `AF_VSOCK` port 2375 on `VMADDR_CID_ANY` and, per accepted
connection, connects to `/var/run/docker.sock` and copies bytes both ways.

Kernel command line, set by `src/vmm/vz_vm.s`:

```
console=hvc0 rootfstype=virtiofs root=capyfs rw init=/init quiet
```

The virtiofs tag is `capyfs` on both sides and must stay in step:

| Where | Value |
| --- | --- |
| `src/net/proxy.s` / `vz_vm.s` | host exports `$HOME/.capybara` |
| `guest/init.s` | `mount("capyfs", "/mnt/host", "virtiofs", ...)` |

The initramfs must contain `/init` (the built `guest/init.o`), and the
directories `/proc`, `/sys`, `/dev`, `/mnt/host` — the init mounts onto them but
does not create them, because doing so before the mounts exist is the sort of
thing that works until it does not.

## Language

The CLI answers in the device language (`LC_ALL`, `LC_MESSAGES`, `LANG`, then the
macOS locale, then English). Protocol keys are **not** translated: `state=`,
`rss_kb=`, `pid=` and the rest stay English so a parser does not depend on the
machine it happens to run against. Only what a person reads — help, errors,
notes — follows the locale.

## Exit codes

| Code | Meaning |
| --- | --- |
| 0 | success |
| 1 | operation failed (no daemon, bad kernel, VM refused) |
| 2 | usage error |

`capybara status` outside a running daemon is a 1, not a 2: it is a legitimate
question with a negative answer.

## Failure surfaces

| What | Where it shows up |
| --- | --- |
| configuration rejected | `status` reports `failed`, reason in `capybara.log` |
| guest will not boot | completion block logs the `NSError`, state becomes `failed` |
| vsock connect refused | the client gets EOF, log records the reason |
| no kernel image | `start` refuses before forking, stderr |
