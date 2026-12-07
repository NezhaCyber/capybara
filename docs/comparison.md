# Comparison with Colima

[Colima](https://github.com/abiosoft/colima) is a mature, full-featured container runtime manager for macOS and Linux built on Go and Lima. capybara covers a much narrower feature set with a focus on minimizing the host-side daemon and removing intermediate layers.

## Feature Comparison

| Capability | Colima | capybara | Notes |
| --- | --- | --- | --- |
| `start` / `stop` / `status` | Yes | Yes | Full daemon, socket, and VM lifecycle |
| Linux guest VM | Yes | Yes | `Virtualization.framework` with Alpine userspace and `dockerd` |
| Guest container runtimes | Docker, containerd, Incus | Docker | Released guest bundles `dockerd` 29.10 and `containerd` |
| `docker run` / `pull` / `build` / `compose` | Yes | Yes | Verified with Docker 29.10 CLI; registry access via guest NAT |
| Automatic guest image download | Yes | Yes | First `start` downloads `vmlinuz` and `initramfs.cpio.gz` (~110 MiB) |
| Docker context activation | Yes | Yes | `start` creates and activates `capybara` context (cached) |
| Host port forwarding (`localhost`) | Automatic | No | Published ports bind on the guest IP address |
| Volume mounts | Configurable | Fixed | `$HOME` (same path) and `~/.capybara` (`capyfs`) |
| Multiple VM instances / profiles | Yes | No | Single daemon and single VM |
| Disk sizing and management | Yes | No | Fixed 32 GiB sparse image at `~/.capybara/disk.img` |
| Config file / `--edit` | Yes | No | CLI flags only (`--cpus`, `--memory`, `--kernel`, `--initrd`) |
| `ssh` into VM | Yes | No | Control socket and log file only |
| Kubernetes | Optional | No | |
| `nerdctl` / `incus` | Yes | No | |
| Rosetta / x86_64 emulation | Yes | No | ARM64 guest only |
| Intel Macs (`x86_64`) | Yes | No | Apple Silicon only |
| Linux host | Yes | No | Requires a KVM backend (not implemented) |
| GPU acceleration | Yes | No | |

## Host Architecture and Footprint

| Metric | Colima | capybara |
| --- | --- | --- |
| Host stack | Go binary + Lima + QEMU/VZ | Single AArch64 assembly binary calling `Virtualization.framework` directly |
| Host binary size | Tens of MiB (Colima + Lima) | 137 KiB signed (118 KiB unsigned) |
| Idle host memory (`--no-vm`) | Go runtime + supervisor heap | ~8 MiB RSS (mostly mapped Apple frameworks) |
| Data-path heap allocation | Go runtime | None after startup (static `.bss` rings) |
| `start` command return time | Seconds | ~100 ms (guest boots asynchronously) |

Inside the guest VM, both run standard `dockerd` and `containerd`, so image pulls, layer extraction, and container startup speeds are bounded by the Linux guest, network, and disk.

## Summary of Current Gaps

If you rely on any of the following for daily work, Colima is currently the better fit:

1. Automatic `localhost` port forwarding for `-p` bindings.
2. Multiple VM profiles, configurable disk sizes, or custom host mount paths outside `$HOME`.
3. `ssh` access into the VM or built-in Kubernetes support.
4. x86_64 emulation (Rosetta), Intel Mac support, or Linux host support.
