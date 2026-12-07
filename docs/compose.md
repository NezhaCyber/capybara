# Docker & Compose

capybara provides a Docker daemon endpoint at `~/.capybara/docker.sock` backed by `dockerd` inside the Linux arm64 guest VM. Once started, standard `docker` and `docker compose` workflows work against that endpoint.

## Typical Workflow

```sh
capybara start --cpus 4 --memory 8192
cd ~/projects/my-service
docker compose up -d --build
docker compose logs -f
```

`capybara start` returns as soon as the host control socket answers (~100 ms), selects the `capybara` Docker context, and continues booting the VM in the background.

If you run a `docker` command immediately after `start`, the proxy accepts the connection and waits for the guest engine rather than failing with EOF. The proxy checks for `~/.capybara/engine-ready` and retries the vsock connection every 300 ms for up to 90 s (300 retries). On a warm disk, the guest engine typically becomes ready in 15–20 s.

See the [demo recording](video/demo.gif) or [full MP4](video/demo.mp4) for an example startup and `docker compose up -d` run.

## First-Run Provisioning

On the first `capybara start` (without custom `--kernel` / `--initrd` paths), capybara performs the following steps automatically:

1. Downloads `vmlinuz` and `initramfs.cpio.gz` (~110 MiB total) from the matching release into `~/.capybara/`.
2. Creates a 32 GiB sparse disk image at `~/.capybara/disk.img`.
3. Boots the guest VM. Guest PID 1 (`guest/init.s`) loads the `vsock`, `virtio-net`, and `failover` kernel modules from `/mods`, mounts `/proc`, `/sys`, `/dev`, and the `capyfs` share, then chroots into the Alpine rootfs and runs `/etc/capybara-boot.sh`.
4. `/etc/capybara-boot.sh` obtains a DHCP lease over `VZNATNetworkDeviceAttachment`, formats `~/.capybara/disk.img` as ext4 on first boot, mounts it at `/var/lib/docker`, and starts `dockerd`.
5. Once `docker version` succeeds inside the guest, the boot script touches `~/.capybara/engine-ready`.

Subsequent starts reuse the downloaded guest image and formatted ext4 disk.

## Request Path and Networking

```text
docker CLI -> ~/.capybara/docker.sock -> kqueue proxy -> vsock:2375 -> guest relay -> /var/run/docker.sock
```

Each accepted Docker client connection opens its own `AF_VSOCK` stream to port `2375`, preserving Docker stream multiplexing end to end. The proxy moves raw bytes through two 32 KiB rings without parsing HTTP.

Outbound networking uses `VZNATNetworkDeviceAttachment` with DHCP inside the guest, allowing `docker pull` and build-time package managers (`apk`, `apt`, etc.) to reach external registries and mirrors.

## Published Ports

Published container ports are bound on the guest's network interface. capybara does not currently include a host-side port forwarder, so `-p 8080:80` is reachable at the guest IP address rather than `127.0.0.1:8080`.

Find the guest IP in `~/.capybara/capybara.log`:

```text
[guest] INFO :: guest network 192.168.64.131/24
```

Then connect to the guest address from macOS:

```sh
docker run -d -p 18080:80 nginx:alpine
curl -s -o /dev/null -w '%{http_code}\n' http://192.168.64.131:18080/
```

## Shared Directories (Bind Mounts)

Two VirtioFS shares are attached to the guest:

| Tag | Host Path | Guest Mountpoint | Purpose |
| --- | --- | --- | --- |
| `home` | `$HOME` | `$HOME` (same absolute path) | Allows relative and home-based bind mounts in Compose files to resolve identically on host and guest. |
| `capyfs` | `~/.capybara` | `/mnt/host` | Stores `engine-ready`, `dockerd.log`, and host-guest coordination files. |

Bind mounts outside `$HOME` are not currently exposed to the guest.

## Limits

- **Local development only (not for production)**: capybara is not a replacement for Docker, Podman, or Colima, and is built strictly for local development, QA testing, and AI engineering workflows on Apple Silicon Macs—never for production deployments.
- **Stateless by design**: The host daemon and ephemeral `tmpfs` guest OS do not track persistent runtime state across restarts. Stopping capybara or restarting your machine clears running workloads, runtime sockets, and VM memory cleanly so lingering state cannot slow down your Mac (`~/.capybara/disk.img` only caches `/var/lib/docker` images locally if kept on disk).
- **Single instance**: One daemon, one VM, one `dockerd`, and one 32 GiB disk image shared across all projects.
- **No host port forwarder**: Published ports must be accessed via the guest IP address.
- **ARM64 only**: No Rosetta or x86_64 emulation inside the guest.
- **Fixed mounts**: Only `$HOME` and `~/.capybara` are shared via VirtioFS; custom mount lists are not configurable.
- **Docker only**: No Kubernetes (`kubectl`), `nerdctl`, `incus`, or `capybara ssh`.

## Related

- [Usage & CLI](usage.md)
- [Troubleshooting](troubleshooting.md)
- [Compatibility](compatibility.md)
- [Comparison with Colima](comparison.md)
