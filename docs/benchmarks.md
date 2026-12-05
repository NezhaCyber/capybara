# Measurements

Everything on this page came from running the binary, not from a design
document. Reproduce it with:

```
make qa
```

One run on an Apple M2, macOS 26.7.2, arm64:

| | |
| --- | --- |
| binary, signed | 137 KiB |
| binary, before signing | 118 KiB (the ad-hoc signature adds ~19 KiB) |
| static memory reserved (`.bss`) | 1,078 KiB |
| idle resident set, daemon with `--no-vm` | ~8 MiB |
| daemon ready after `start` | 115 ms |
| `capybara status` round trip | 10.5 ms, including process spawn |
| proxy throughput | roughly 600–870 MiB/s |

## Tests

| | |
| --- | --- |
| unit checks | 36, no failures |
| integration checks | 48, no failures |
| proxy self-test | 3 checks |

`make test` runs both suites. The unit layer links against the real objects, so
a broken `memcpy` fails there rather than in a daemon that stops answering.

## What the throughput figure is

`capybara bench` writes a chunk to a socketpair, runs the real `capy_fill` and
`capy_flush` over the ring, and reads it back on the other side. It measures
this:

```
write() -> ring a -> write()          syscalls in, syscalls out
```

It does **not** measure:

* how fast `dockerd` unpacks a layer
* how fast VirtioFS moves files
* how fast the guest kernel boots
* anything about Docker's protocol, which the proxy does not parse

The number moves between runs (585–868 MiB/s observed) because it is dominated
by scheduler noise on a laptop. Treat it as an order of magnitude, not a spec.

## What the memory figures mean

* **`.bss` 1 MiB** — the ring pool (2 × 16 × 32 KiB) plus the connection table
  and event batch. Reserved at load, touched on demand.
* **RSS ~8 MiB idle** — the daemon with `--no-vm`. The binary links Foundation
  and Virtualization at load, so the frameworks are mapped even when no guest
  runs; that is most of the 8 MiB. A running VM adds the guest's memory, which
  is the number you configured with `--memory`.
* **137 KiB on disk** — 118 KiB of code and data; the ad-hoc signature adds
  ~19 KiB of code directory and page hashes.

## What is not measured

The host path above is what `make qa` measures. Not benchmarked: guest boot to
`engine-ready` (observed at roughly 15–20 s on a warm disk, longer on the first
start while the disk is provisioned), image pulls, container start and compose
builds. Those depend on the guest image, the network and the disk, so a single
number would be a story rather than a measurement.

## Reproducing on your machine

```
git clone https://github.com/NezhaCyber/capybara
cd capybara
make && make sign
make qa
```

`make qa` starts a daemon with `--no-vm`, measures it, and stops it. It touches
nothing under your real `$HOME`.
