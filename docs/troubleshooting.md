# Troubleshooting

Start by running `capybara doctor`, which checks each component from the Docker CLI to the guest engine and prints remediation steps for anything missing:

```text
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

## Common Issues

### `buildx Docker CLI plugin not found` or `$BUILDPLATFORM` parse error

If `docker compose build` prints:

```text
buildx Docker CLI plugin not found: falling back to the classic builder
```

or fails with:

```text
failed to parse platform : "" is an invalid OS component
```

install the Buildx plugin and symlink it into Docker's CLI plugins directory:

```sh
brew install docker-buildx
mkdir -p ~/.docker/cli-plugins
ln -sfn "$(brew --prefix)/opt/docker-buildx/bin/docker-buildx" \
        ~/.docker/cli-plugins/docker-buildx
docker buildx version
```

### `failed to solve: Canceled: context canceled` during image build

This typically happens when the guest runs out of memory during a build or when the build context is very large.

1. Restart capybara with more memory (note that `--memory` is in MiB):
   ```sh
   capybara stop
   capybara start --memory 8192
   ```
2. Add a `.dockerignore` file to exclude large directories such as `node_modules` and `.git` from the build context.

### `docker` or `docker compose` cannot connect to the daemon

Verify that the `capybara` context is selected and the daemon is running:

```sh
docker context ls
capybara status
```

If the daemon is stopped, start it with `capybara start`. If another context is active, switch with `docker context use capybara`.

### `docker` command waits for ~90 s and fails with EOF

The host proxy holds incoming Docker connections for up to 90 s while waiting for `~/.capybara/engine-ready`. If the command times out with EOF, the guest engine did not come up in time.

Check these in order:

| Check | What to look for |
| --- | --- |
| `capybara status` | `failed` indicates `Virtualization.framework` rejected the VM; `starting` or `running` means the VM booted but `dockerd` did not report ready. |
| `~/.capybara/capybara.log` | Look for `engine ready`, `provisioning engine disk`, DHCP address lines, or kernel panics after the timestamp of your latest `start`. |
| `~/.capybara/dockerd.log` | Tail of the guest's `/var/log/dockerd.log` for Docker daemon startup errors. |
| `~/.capybara/engine-ready` | Created once `docker version` responds inside the guest. |
| `~/.capybara/disk.img` | 32 GiB sparse ext4 image mounted at `/var/lib/docker`; check host free disk space if disk provisioning failed. |

Note that `~/.capybara/capybara.log` is append-only across restarts, so check the first error after the most recent startup timestamp rather than only the final line.

### Published ports do not respond on `127.0.0.1`

capybara does not run a host-side port forwarder. Published ports bind on the guest's IP address, logged as:

```text
[guest] INFO :: guest network 192.168.64.x/24
```

Use that IP address instead of `127.0.0.1` when connecting from macOS.

### `not entitled` or `The process doesn't have the "com.apple.security.virtualization" entitlement`

The binary was built without code signing or recompiled after signing. Re-sign it:

```sh
make sign
codesign --display --entitlements - build/capybara
```

### `no kernel image at ...` or `VZErrorDomain Code=1`

- If `capybara start` refuses a custom `--kernel` file, check that it is a valid arm64 Linux kernel image.
- Note that some distribution kernels packaged as EFI-stub PE binaries (starting with `MZ`, such as Alpine netboot `vmlinuz-virt`) pass the initial magic-byte check but are rejected by `VZLinuxBootLoader` with `VZErrorDomain Code=1`. Use a raw arm64 `Image` instead.

### `status` reports `stopping`

A previous `capybara stop` is waiting for the guest VM to shut down (up to 2 s). Running `capybara start` waits for the PID file to clear (up to 3 s) before starting a new daemon.

### `kubectl` cannot connect to a cluster

capybara runs a single `dockerd` instance and does not provide a Kubernetes cluster. See [Docker & Compose limits](compose.md#limits).

## Collecting Diagnostics

When reporting a bug, collect the following outputs:

```sh
capybara version
capybara selftest
capybara stat
tail -50 ~/.capybara/capybara.log
```

`capybara selftest` tests the host proxy ring buffers without starting a VM, which helps separate host proxy bugs from guest VM or `dockerd` issues.
