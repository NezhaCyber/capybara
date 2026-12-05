# Why capybara exists

Docker on a Mac is a wrapper stack. This project replaces the wrapper, not the
engine.

## What piles up

| What accumulates | Where it lives | Effect |
| --- | --- | --- |
| image layers | guest disk + page cache | every build not reused adds layers the host VM then caches |
| build cache | guest disk | unbounded by default; the usual reason a laptop VM feels heavy |
| container logs | guest disk | json-file does not rotate on its own |
| stopped containers | guest metadata | each keeps a shim and a writable layer until pruned |
| the daemon's heap | host memory | a Go runtime that grew does not return memory quickly; RSS stays high |
| the wrapper VM | host memory | fixed RAM that does not shrink when the workload does |

None of this is a bug. Together it is a system whose baseline creeps upward
while the workload stays the same size.

## The tell

The standard fix for "it got slow" is "restart the VM". If that is the answer,
the thing running your containers is too heavy.

## What changed

* **No runtime.** No garbage collector in the host process, so no GC pause and
  no heap that only grows.
* **No allocation after startup.** 1 MiB ring pool, 1 KiB connection table,
  4 KiB event batch. A chunk costs two syscalls and no copy.
* **One thread, one loop.** The kqueue loop is the only thread that mutates the
  connection table. The VM queue hands over a descriptor and rings an event; it
  never takes a lock because it never touches shared state.
* **Nothing to warm up.** No JIT, no interpreter, no lazy path before the first
  request is fast.

## What it does not fix

* **Layer unpacking is still `dockerd`'s job**, in the guest, at guest disk
  speed.
* **The guest kernel is still a Linux kernel.** Boot is faster because the
  device set is minimal, not because the kernel is special.
* **VirtioFS is still a boundary.** Large trees cost what they cost.
* **The numbers are the host's.** [Measurements](benchmarks.md) has the binary,
  memory, startup and proxy figures from a named machine. Nothing there
  benchmarks a layer unpack, a boot or a container start.

## Shape

The container engine stays in the guest, unmodified. Capybara replaces the host
side: VM supervision, socket forwarding, control plane. `docker ps` behaves as
expected and `docker run` still runs a real Linux container under a real `runc`.

A smaller wrapper, not a new engine.

## Who this is for

* people running containers and models on the same laptop, who want the
  container side to be forgettable
* people who care what the daemon costs while doing nothing
* people who think the interesting layer of this problem is the bottom one
