# Usage & CLI

This page covers all `capybara` commands, startup flags, guest resource configuration, state files, locale behavior, and remote access over SSH.

## Commands

```text
usage: capybara <command> [options]
```

| Command | Description |
| --- | --- |
| `start` | Start the daemon, boot the Linux guest VM, and select the `capybara` Docker context. |
| `stop` | Ask the guest VM to power off, clear runtime state and VM memory, and stop the daemon. |
| `status` | Report daemon state, PID, CPU count, memory size, active connections, and rx/tx byte counters. |
| `ps` | List the managed VM (`name`, `state`, `cpus`, `mem`). |
| `stat` / `--stat` | Detailed daemon metrics: state, PID, uptime, CPU/memory, current and peak RSS, slot count, active connections, rx/tx bytes, kernel and initrd paths. |
| `doctor` | Check the Docker CLI, Compose plugin, guest image, daemon, Docker endpoint, and Docker context. |
| `selftest` | Exercise the proxy ring buffers and byte accounting over socketpairs without starting a VM. |
| `bench` | Push 16 MiB through the proxy ring path over a socketpair and report throughput in MiB/s. |
| `mcp` | Launch the sibling `capybara-mcp` stdio MCP server (passes all trailing flags through). |
| `version` | Print the `capybara` version string. |
| `help` | Print command usage. |

## `start` Options

| Option | Default | Description |
| --- | --- | --- |
| `--cpus N` | `4` | Number of vCPUs allocated to the guest (valid range: `1` to `32`; out-of-range values are ignored). |
| `--memory MB` | `4096` | Guest RAM in **MiB** (e.g. `8192` for 8 GiB; small invalid values like `8` are ignored). |
| `--kernel PATH` | `~/.capybara/vmlinuz` | Path to an arm64 Linux kernel image. |
| `--initrd PATH` | `~/.capybara/initramfs.cpio.gz` | Path to the guest initramfs archive. |
| `--foreground` | off | Run the daemon in the foreground and write logs to stderr instead of detaching. |
| `--no-vm` | off | Start the daemon and sockets without booting a guest VM (used for control-plane testing). |

### Sizing the Guest

CPU count and memory are applied when the daemon starts:

```sh
capybara start --cpus 6 --memory 8192
```

If a daemon is already running, `capybara start` reports that it is already up and ignores new flags. Stop the daemon first to change CPU or memory:

```sh
capybara stop
capybara start --cpus 6 --memory 8192
```

There is no disk-size flag. The engine disk at `~/.capybara/disk.img` is a fixed 32 GiB sparse image created on first start.

### Running Without a VM

To test the daemon control plane and sockets without downloading or booting a guest image:

```sh
capybara start --no-vm
capybara status
capybara ps
capybara stop
```

## Docker Context Behavior

`capybara start` creates a Docker context named `capybara` pointing to `unix://$HOME/.capybara/docker.sock` and selects it. To avoid spawning the `docker` CLI on every start, the selection is cached in `~/.capybara/context-ok` and refreshed automatically if `~/.docker/config.json` changes.

`capybara stop` leaves the active Docker context set to `capybara` so subsequent `docker` commands fail on the missing socket rather than silently targeting another daemon. Switch back manually with:

```sh
docker context use default
```

You can also target the socket directly without changing contexts:

```sh
DOCKER_HOST=unix://$HOME/.capybara/docker.sock docker ps
```

## Logs and State Files

capybara is **stateless by design** for local development (not production): the guest OS runs in ephemeral RAM (`tmpfs`), and `capybara stop` or a host reboot tears down the VM, clears running workloads, removes `control.sock`, `docker.sock`, and `capybara.pid`, and releases host VM memory so lingering runtime state cannot accumulate and hang your Mac.

Runtime sockets, logs, downloaded guest images, and the local Docker image cache live under `~/.capybara/` (created with mode `0700`):

| Path | Description |
| --- | --- |
| `~/.capybara/capybara.log` | Append-only combined log for the host daemon and guest serial console. |
| `~/.capybara/dockerd.log` | Tail of the guest's `/var/log/dockerd.log`, written through the shared `capyfs` mount. |
| `~/.capybara/control.sock` | Local Unix socket for control commands (`status`, `stop`, `ps`, `stat`). |
| `~/.capybara/docker.sock` | Local Unix socket proxied to the guest's `/var/run/docker.sock`. |
| `~/.capybara/capybara.pid` | Daemon PID file. |
| `~/.capybara/vmlinuz` | Downloaded arm64 Linux kernel image. |
| `~/.capybara/initramfs.cpio.gz` | Downloaded guest initramfs containing `/init`, kernel modules, and Alpine rootfs. |
| `~/.capybara/disk.img` | 32 GiB sparse ext4 disk image mounted at `/var/lib/docker` inside the guest. |
| `~/.capybara/engine-ready` | Marker file created by the guest once `docker version` succeeds; cleared before each `start`. |
| `~/.capybara/context-ok` | Timestamp cache for Docker context selection. |

Follow host and guest logs in real time:

```sh
tail -f ~/.capybara/capybara.log
```

## Language and Locale

The CLI selects English or Simplified Chinese using this precedence order:

1. `LC_ALL`
2. `LC_MESSAGES`
3. `LANG`
4. macOS system locale (`CFLocaleCopyCurrent`)
5. English (default fallback)

Any locale starting with `zh` (case-insensitive) selects Simplified Chinese. Any other explicitly set locale selects English, so `LANG=C` or `LANG=en_US.UTF-8` forces English even on a Chinese-locale macOS system:

```sh
LANG=zh_CN.UTF-8 capybara help   # when LC_ALL / LC_MESSAGES are unset
LANG=en_US.UTF-8 capybara help
```

Field keys in `status`, `ps`, and `stat` (`state`, `pid`, `cpus`, `mem`, `rss_kb`, etc.) remain in English across all locales so scripts can parse them reliably.

## Remote Access Over SSH

The VM and daemon must run on a Mac, but any machine with SSH (Linux, WSL, Termux, or another Mac) can control capybara and use its Docker socket.

Control commands use single-line text over `control.sock`:

```sh
ssh mac.local 'printf "STATUS\n" | nc -U ~/.capybara/control.sock'
```

The `packaging/capybara-remote` helper script wraps this pattern:

```sh
capybara-remote mac.local status
capybara-remote mac.local stop
```

To use the remote Docker engine from another machine, forward the Unix socket with OpenSSH (6.7+):

```sh
ssh -N -L /tmp/capybara-docker.sock:$HOME/.capybara/docker.sock mac.local &
export DOCKER_HOST=unix:///tmp/capybara-docker.sock
docker ps
```
