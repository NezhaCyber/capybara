# Measurements

Everything on this page came from running the binary, not from a design
document. Reproduce it with:

```
make qa
```

One run on an Apple M2, macOS 26.7.2, arm64:

| | |
| --- | --- |
| binary, signed | 127 KiB |
| static memory reserved (`.bss`) | 1,067 KiB |
| idle resident set, daemon running | 1 MiB |
| daemon ready after `start` | 102 ms |
| `capybara status` round trip | 7.3 ms, including process spawn |
| proxy throughput | 680–824 MiB/s |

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

The number moves between runs (680–824 MiB/s observed) because it is dominated
by scheduler noise on a laptop. Treat it as an order of magnitude, not a spec.

## What the memory figures mean

* **`.bss` 1 MiB** — the ring pool (2 × 16 × 32 KiB) plus the connection table
  and event batch. Reserved at load, touched on demand.
* **RSS 1 MiB idle** — with `--no-vm`, so no guest and no Foundation allocations
  yet. A running VM adds the guest's memory, which is the number you configured
  with `--memory`.
* The binary is 109 KiB before signing; the ad-hoc signature adds 18 KiB of code
  directory and page hashes.

## What is not measured

There are no benchmarks for a booted guest, a container start, or an image pull.
Those need a guest userspace that does not exist yet (see
[Compatibility](compatibility.md#guest)). Publishing a number for them now would
mean inventing it.

## Reproducing on your machine

```
git clone https://github.com/NezhaCyber/capybara
cd capybara
make && make sign
make qa
```

`make qa` starts a daemon with `--no-vm`, measures it, and stops it. It touches
nothing under your real `$HOME`.
