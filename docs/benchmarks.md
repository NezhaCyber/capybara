# Benchmarks

All measurements on this page are produced by `make qa` (`tools/qa.sh`).

## Sample Run

Measured on an Apple M2 running macOS 26.7.2 (arm64) with `make qa` on 2026-12-08:

| Metric | Result |
| --- | --- |
| Signed binary (`build/capybara`) | 160 KiB |
| Unsigned binary | 142 KiB (~18 KiB added by ad-hoc signature) |
| Static memory (`.bss`) | 1,082 KiB |
| Idle daemon RSS (`--no-vm`) | ~8 MiB |
| `capybara start` to control socket ready | 58 ms |
| `capybara status` round-trip (including process spawn) | 9.3 ms |
| Proxy ring throughput (`capybara bench`) | ~846 MiB/s |

## Throughput Methodology

`capybara bench` writes 16 MiB into a local socketpair, pumps it through `capy_fill` and `capy_flush` over the 32 KiB ring buffer, and reads it back on the opposite end:

```text
write() -> ring A -> write()
```

Observed throughput varies between ~585 and ~868 MiB/s due to laptop CPU scheduling noise.

This benchmark measures only the host proxy ring path. It does not measure:

- `dockerd` image layer extraction
- VirtioFS file I/O throughput
- Guest kernel or `dockerd` boot time
- Docker HTTP protocol overhead

## Memory Breakdown

- **`.bss` (1,082 KiB)**: Static ring buffer pool (`2 * 16 * 32 KiB = 1 MiB`), 1 KiB connection table, `kevent` batch buffer, and control/scratch buffers. Reserved at load time and faulted in on demand.
- **Idle RSS (~8 MiB with `--no-vm`)**: Mostly reflects macOS system frameworks (`Foundation`, `Virtualization.framework`, `libobjc`) mapped at process startup. When a VM is active, total memory also includes the guest RAM configured via `--memory`.
- **Disk size (160 KiB)**: 142 KiB of Mach-O code and data plus ~18 KiB of ad-hoc code directory and page hashes.

## Unmeasured Guest Workloads

Guest boot to `engine-ready` (typically ~15–20 s on an already-provisioned disk, longer on first boot while formatting `disk.img`), image pulls, container startup, and Compose builds depend heavily on network bandwidth, disk speed, and workload size, and are not included in `make qa`.

## Reproducing Locally

```sh
git clone https://github.com/NezhaCyber/capybara.git
cd capybara
make && make sign
make qa
```

`make qa` starts a temporary `--no-vm` daemon under an isolated `/tmp/capy-qa.*` directory, runs the measurements, and stops the daemon without touching `$HOME/.capybara`.
