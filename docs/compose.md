# Running a project with a Dockerfile and docker-compose

A project with a `Dockerfile` and a `docker-compose.yml` needs one thing from
the host: a Docker endpoint that can build and run it. capybara is that
endpoint. `capybara start` brings up a guest with dockerd in it and points the
Docker context at `$HOME/.capybara/docker.sock`; `docker compose up -d` works
from there.

## The normal flow

```
$ capybara start
capybara · start
──────────────────────────────
✔ started, pid 34649
✔ docker context: capybara
· guest booting in the background; docker commands wait for the engine (first start provisions the disk)
· log: /Users/you/.capybara/capybara.log

$ cd ~/projects/my-service
$ docker compose up -d
[+] up 2/2
 ✔ Network my-service_default  Created
 ✔ Container my-service-app    Started
```

Two things are worth knowing about the order:

* `start` returns as soon as the daemon answers on its control socket, in
  roughly 100 ms. Booting the guest continues in the daemon.
* the first `docker` command after `start` **waits** for the guest engine. The
  proxy holds the client while the guest boots and retries the vsock connection
  every 300 ms. On a warm disk the engine answers in about 15–20 s; a client
  that never sees an engine is given EOF after 90 s instead of hanging forever.

That wait is what the [demo recording](video/demo.gif) shows. Start with the
[full MP4](video/demo.mp4) if you want the console tour.

## First run

`start` needs no arguments. On the first run it:

1. downloads `vmlinuz` and `initramfs.cpio.gz` from the current release into
   `~/.capybara` (about 110 MiB, once),
2. creates a 32 GiB sparse disk image, `~/.capybara/disk.img`,
3. boots the guest; `/etc/capybara-boot.sh` formats the disk on first use,
   mounts it at `/var/lib/docker`, and starts `dockerd`,
4. waits for `docker version` to answer inside the guest and touches
   `~/.capybara/engine-ready` — that file is what the host proxy waits for.

Later starts reuse all of it, so they skip the download and the provisioning.

Pass `--kernel PATH` or `--initrd PATH` to boot your own images instead, and
`--cpus N` / `--memory MB` to size the guest (defaults: 4 vCPU, 4096 MiB).

## How a request gets there

```
docker CLI ──► ~/.capybara/docker.sock ──► kqueue proxy ──► vsock 2375
                                                              │
                                              guest relay ────┘
                                                    │
                                                    ▼
                                           /var/run/docker.sock
```

Each accepted client gets its own vsock connection, so Docker's stream
multiplexing is preserved end to end. The proxy does not parse HTTP; it moves
bytes through two fixed 32 KiB rings and accounts for them.

The guest has its own NAT network device, so `docker pull` reaches a registry
and the guest keeps its own Docker cache and layers on `/var/lib/docker`
(the engine disk). On a 32 GiB disk that is the partition to watch.

## Ports and files

Published ports are bound **inside the guest**, on the guest's address. There is
no host-side port forwarder, so `docker run -p 8080:80` is not on
`127.0.0.1:8080`; the address is the one in the log:

```
[guest] INFO :: guest network 192.168.64.131/24
```

so from the host:

```
$ docker run -d -p 18080:80 nginx:alpine
$ curl -s -o /dev/null -w '%{http_code}\n' http://192.168.64.131:18080/
200
```

The host `$HOME` is shared with the guest at the same absolute path, which is
why bind mounts in a compose file resolve to paths that exist on both sides.
`~/.capybara` is a second share, tag `capyfs`, and the guest mounts it at
`/mnt/host`.

## Working with the context

`start` creates the `capybara` Docker context and selects it. That selection is
cached in `~/.capybara/context-ok`: later starts skip the `docker` CLI unless
`~/.docker/config.json` has changed since (which is what any
`docker context use` does). `stop` leaves the context on `capybara`, like
Colima does, so a `docker` command after a stop fails with a missing socket
instead of silently going somewhere else. Hand it back with:

```
docker context use default
```

## When it does not work

`capybara doctor` checks the chain from the CLI to the engine in one pass:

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

If a docker command waits and then fails with EOF, the guest never reached its
engine within 90 s. What to look at, in order:

| | |
| --- | --- |
| `capybara status` | `running` / `starting` / `failed`; `failed` means the VM refused |
| `~/.capybara/capybara.log` | host and guest logs; look for `engine ready`, `provisioning engine disk`, or a kernel panic |
| `~/.capybara/dockerd.log` | the tail of the guest's `/var/log/dockerd.log` |
| `~/.capybara/engine-ready` | exists once `docker version` answered inside the guest |
| `~/.capybara/disk.img` | 32 GiB sparse; first boot formats it as ext4 |

`capybara stat` is the machine-readable version of the same picture: state, pid,
uptime, RSS, connection slots, byte counters, kernel and initramfs paths.

## Limits

One VM and one daemon. No multiple instances, no `capybara ssh`, no Kubernetes,
no Rosetta (the guest is arm64 only), and no per-project isolation — every
compose project shares the same guest, the same engine and the same disk. There
is no host-side port forwarder and no configurable mount list: the shares are
`$HOME` and `~/.capybara`.

The guest's own limits are the Docker defaults plus whatever `--memory` gives
it; containers run inside that.

## Related

* [Compatibility](compatibility.md) — what has actually been run
* [Compared to Colima](comparison.md) — including the rows capybara does not have
* [Protocol](protocol.md) — the control socket and the data socket wire format
