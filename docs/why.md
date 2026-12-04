# Why capybara exists

## The short version

Docker on a Mac is a wrapper stack: a VM, a Linux userspace, a Go daemon, a
garbage collector, and a supervisor process per container. For a laptop that
runs `docker ps` twice a day that stack is fine. For someone running models and
long-lived projects locally it is not, because the images accumulate, the build
cache accumulates, and the memory the plumbing needs grows alongside the work it
was supposed to serve.

We think the daemon should be the smallest thing in that picture.

## What actually piles up

Being specific matters here, because "Docker is slow" is not a useful
diagnosis.

| What accumulates | Where it lives | Why it matters |
| --- | --- | --- |
| image layers | guest disk + page cache | every build that is not reused adds layers; the host VM's memory is what caches them |
| build cache | guest disk | unbounded by default, and it is the first thing to make a laptop VM feel heavy |
| container logs | guest disk | the default json-file driver never rotates on its own |
| stopped containers | guest metadata | each one still has a shim and a writable layer until it is pruned |
| the daemon's own heap | host memory | a Go runtime that has grown does not return memory quickly; the RSS stays high |
| the wrapper VM | host memory | fixed RAM allocation that does not shrink when the workload does |

None of these is a bug. Together they describe a system whose baseline creeps
upward while the workload stays the same size.

The giveaway is the advice everyone gives: **restart the VM**. If the correct
answer to "it got slow" is "reboot the thing that runs your containers", the
thing that runs your containers is too big.

## What we believe

* the host-side control plane should be small enough to be disposable
* memory should be flat when idle, not merely lower
* a restart should be free, so that restarting is never a decision
* the socket path that every `docker` command crosses should not allocate

Those are design constraints, not goals. They are the reason this project is
written the way it is.

## What that changed

**No runtime.** There is no garbage collector in the host process, so there is
no GC pause and no heap that only grows. The process is a 116 KiB Mach-O image
mapped in and left alone.

**No allocation after startup.** Every buffer is static: a 1 MiB ring pool, a
1 KiB connection table, a 4 KiB event batch. A connection carries bytes by
`read`ing into a ring's contiguous span and `write`ing out of the other end, so
a chunk of traffic costs two syscalls and no copy.

**One thread, one loop.** The kqueue loop is the only thread that mutates the
connection table. The VM's dispatch queue hands over a file descriptor and rings
a user event; it never takes a lock because it never touches shared state.

**Nothing to warm up.** There is no JIT, no interpreter, no lazy initialisation
path that has to run once before the first request is fast.

## What it does not change

This is the honest part, and it belongs in the same document as the pitch.

* **Layer unpacking is still `dockerd`'s job**, inside the guest, at guest
  disk speed. Capybara does not touch it.
* **The guest kernel is still a Linux kernel.** Boot is faster because the
  device set is minimal, not because the kernel is magic.
* **VirtioFS is still a boundary.** Large trees crossing it cost what they
  cost. If your build is 200k files of `node_modules`, the host proxy will not
  save you.
* **We have not published benchmarks.** What this project has is structural
  arguments and a test suite, not a graph. When there is a graph, it will say
  what machine, what kernel and what workload, or it will not be published.

## The shape of the thing

The container engine stays where it belongs — inside the guest, unchanged and
unmodified. What Capybara replaces is the part host-side that got heavy: the VM
supervisor, the socket forwarding, and the control plane. That is why `docker
ps` behaves exactly as you expect and why `docker run` still runs a real Linux
container under a real `runc`.

It is a smaller wrapper, not a new container engine.

## Who this is for

* people running containers and models on the same Apple Silicon laptop, who
  want the container side to be forgettable
* people who care what the daemon costs when it is doing nothing
* people who think the interesting layer of this problem is the bottom one

If you want a cluster, use Kubernetes. If you want the Docker experience on a
Mac with the least possible amount of machinery underneath it, that is this.
