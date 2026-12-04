# Running a project with a Dockerfile and docker-compose

A project with a `Dockerfile` and a `docker-compose.yml` needs one thing from
the host: a Docker endpoint that can build and run it. This page is about where
that stands.

## Today: the VM starts, the project does not

```
$ capybara start
capybara: no guest image yet, downloading it from the release (about 36 MiB, once)
capybara: daemon up
capybara: guest is running

capybara guest init: starting
capybara guest init: mounts done
capybara guest init: AF_VSOCK socket failed (kernel has no vsock?)

$ docker compose up --build
error during connect: ... EOF
```

`start` needs no arguments now — it fetches the kernel and initramfs, boots them,
and the guest init runs as PID 1. It also sets the Docker context, and then
tells you the truth:

```
capybara: the docker socket is up but nothing answers behind it: the guest has
no container engine yet, so docker compose will fail.
```

`capybara doctor` reports the same thing as a failure against
`docker version` over the capybara socket, because a running daemon with an
empty socket passes every other check and still cannot build anything.

The proxy accepts the connection, finds no guest on the other side, and closes
it. Everything up to that point is real and tested; nothing beyond it exists.

Three things are missing, and all of them are the guest:

| | |
| --- | --- |
| initramfs with `/init` | the kernel boots into nothing |
| containerd or dockerd in the guest | nothing to receive the build |
| a network device on the VM | no registry, no DNS, no package downloads |

The VM configuration has a serial console, a virtiofs share and a vsock socket.
It has no NIC, so even a guest with a working engine could not pull a base
image.

## The flow this is being built for

The target is the same shape as Colima, with no setup step:

```
$ capybara start
  downloading guest image ............ 68 MiB
  creating disk ...................... 20 GiB
  booting ............................. 3.1 s
  waiting for the engine .............. 0.8 s
  DOCKER_HOST=unix:///Users/you/.capybara/docker.sock

$ cd ~/projects/my-service
$ docker compose up --build
```

For that to be true, `capybara start` has to do what it does not do yet:

1. fetch or build a guest image, and cache it under `~/.capybara`
2. create or resize the disk image
3. boot the VM and wait until the container engine answers over vsock
4. only then report started, and set the Docker context

Step 4 is the one that matters for the user experience: `start` returning before
the engine is ready is how you get `docker compose up` racing a boot.

## What to use in the meantime

Colima, and this is not a joke at its expense — it does the job today:

```
brew install colima docker docker-compose
colima start
cd ~/projects/my-service
docker compose up --build
```

Capybara is not a drop-in replacement for that yet. When it is, the commands in
this section will be identical apart from the first line.

## What has to be built, in order

1. link `guest/init.s`, package an initramfs, boot until it prints over vsock

   Verified starting point: the shipped kernel reports itself as
   `6.12.117+deb13-arm64` and `socket(AF_VSOCK)` fails in the guest. Debian's
   `linux-image-6.12.107+deb13-arm64` package (92 MB, from trixie arm64) carries
   both `/boot/vmlinuz-...` and `/lib/modules/<ver>/kernel/net/vmw_vsock/*.ko`.
   Shipping that kernel plus those modules in the initramfs, and calling
   `finit_module` from `guest/init.s` before `socket()`, is the shortest route
   to a guest that can reach the host.
2. add a network device and a minimal guest userspace with an engine
3. provisioning: image, disk, boot, wait, context — the step that makes
   `capybara start` enough on its own

Until step 1 lands, this page is a specification rather than a guide. It is
linked from the error message the CLI prints, so nobody has to guess why their
compose project does not run.
