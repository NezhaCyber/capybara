# Protocol

capybara exposes two local Unix sockets on the host (`control.sock` and `docker.sock`) and communicates with the guest over `AF_VSOCK` and VirtioFS.

## Control Socket

Path: `$HOME/.capybara/control.sock` (`AF_UNIX`, `SOCK_STREAM`, permissions governed by `umask` inside the `0700` `~/.capybara` directory).

Each connection carries a single command: the client writes one newline-terminated uppercase verb and reads until EOF. The daemon closes the connection after sending the response.

Commands are capped at 63 bytes; longer inputs are truncated and rejected as unknown commands (prefix matching is not performed).

| Command | Response |
| --- | --- |
| `PING` | `pong` |
| `STATUS` | `state=`, `pid=`, `cpus=`, `mem=`, `active=`, `rx=`, `tx=` |
| `PS` | `name=`, `state=`, `cpus=`, `mem=` |
| `STAT` | `STATUS` fields plus `uptime_s=`, `rss_kb=`, `rss_peak_kb=`, `slots=`, `kernel=`, `initrd=` |
| `READY` | `ok` (running), `starting` (booting), or `failed` |
| `STOP` | `ok`, followed by daemon shutdown |
| Any other input | `error unknown command` |

### Wire format example

```text
$ printf 'STATUS\n' | nc -U "$HOME/.capybara/control.sock"
state=running
pid=40231
cpus=4
mem=4096
active=1
rx=118420
tx=942113
```

`state` values: `idle` (used with `--no-vm`), `starting`, `running`, `stopping`, `stopped`, `failed`.

`rx` and `tx` are cumulative byte counts across all proxied connections since daemon start (`tx` is host-to-guest, `rx` is guest-to-host).

`STAT` collects `rss_kb` via `task_info(TASK_BASIC_INFO_64)` and `rss_peak_kb` via `getrusage` inside the daemon. On the wire, responses are `key=value` lines; `capybara stat` formats them as an aligned table:

```text
$ capybara stat
capybara · stat
──────────────────────────────
state         : running
pid           : 40231
uptime_s      : 5307
cpus          : 4
mem           : 4096
rss_kb        : 10000
rss_peak_kb   : 16144
slots         : 16
active        : 2
rx            : 118420
tx            : 942113
kernel        : /Users/you/.capybara/vmlinuz
initrd        : /Users/you/.capybara/initramfs.cpio.gz
```

The control socket reports host daemon state only; container lists belong to `docker ps` over `docker.sock`.

### Client and daemon timeouts

- **CLI client**: Treats connection refusal as "daemon not running". During `capybara start`, the parent polls `control.sock` every 1 ms for up to 1 s until the daemon responds. If a live PID file exists while `STATUS` reports `stopping`, `start` waits up to 3 s for the PID file to disappear before starting a new daemon.
- **Daemon**: Accepted control sockets are set non-blocking and read with a 50-round, 1 ms budget (50 ms maximum) so a silent or half-open control connection cannot stall the event loop.

## Data Socket

Path: `$HOME/.capybara/docker.sock` (`DOCKER_HOST=unix://$HOME/.capybara/docker.sock`).

The data socket is a raw byte-stream proxy with no HTTP parsing or custom framing. Each accepted client connection opens a dedicated `AF_VSOCK` stream to port `2375` in the guest:

```text
docker CLI -> docker.sock -> proxy slot -> vsock:2375 -> guest relay -> /var/run/docker.sock
```

Connection lifecycle rules:

- While `~/.capybara/engine-ready` is absent, accepted slots remain in `CONNECTING`, buffer incoming client bytes into ring A, and retry every 300 ms up to 300 times (90 s).
- A guest hangup before `engine-ready` exists triggers a retry; a hangup or vsock connect failure after `engine-ready` exists closes the slot with EOF.
- `ECONNRESET` and `EPIPE` close the slot; clean slot release waits until both directions reach EOF and both 32 KiB rings drain.

## Guest Wire Interface

Inside the VM, `guest/init.s` binds `AF_VSOCK` port `2375` on `VMADDR_CID_ANY`. For each accepted vsock connection, it forks a relay child that connects to `/var/run/docker.sock` and copies bytes in both directions.

Kernel command line configured by `src/vmm/vz_vm.s`:

```text
console=hvc0 rootfstype=virtiofs root=capyfs rw init=/init quiet capyhome=/Users/you
```

Attached VirtioFS shares:

| Tag | Host Path | Guest Use |
| --- | --- | --- |
| `capyfs` | `$HOME/.capybara` | Holds `engine-ready`, `dockerd.log`, and host-guest coordination files. |
| `home` | `$HOME` | Mounted at the absolute path passed in `capyhome=`, preserving host bind-mount paths. |

The initramfs must include `/init` (linked from `guest/init.s`) and pre-created mountpoint directories `/proc`, `/sys`, `/dev`, and `/mnt/host` (plus `/mods` for kernel modules).

## Locale Contract

Human-readable CLI output (help text, status notices, errors) follows `LC_ALL`, `LC_MESSAGES`, `LANG`, macOS locale, and finally English. Control protocol keys (`state`, `pid`, `rss_kb`, etc.) and wire responses are always English.

## Exit Codes

| Code | Meaning |
| --- | --- |
| `0` | Success |
| `1` | Operational failure (daemon not running, invalid kernel, VM rejected) |
| `2` | Usage or argument error |

`capybara status` returns exit code `1` when no daemon is running.

## Failure Conditions

| Condition | Observable behavior |
| --- | --- |
| Invalid VM configuration | `status` reports `failed`; details written to `capybara.log` |
| Guest fails to boot | Completion block logs `NSError`; state transitions to `failed` |
| Guest `dockerd` never becomes ready | Docker clients wait 90 s then receive EOF; `status` stays `running`; `capybara.log` has no `engine ready` line |
| Vsock connection refused after `engine-ready` | Docker client receives EOF; error logged to `capybara.log` |
| Missing or invalid kernel file | `capybara start` exits `1` before forking and prints error to stderr |
