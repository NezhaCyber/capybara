# Security policy

capybara runs a virtual machine and proxies a container engine's socket, so a
bug can be more than a crash. Report it privately.

## Reporting

Use GitHub's private reporting:
**[Report a vulnerability](https://github.com/NezhaCyber/capybara/security/advisories/new)**

Do not open a public issue, and do not post a working exploit in a discussion.

Include what you can of:

* what the bug lets an attacker do — read a file, escape the guest, reach a host
  socket they should not, crash the daemon
* the version from `capybara version`
* macOS version and chip
* steps, or a script, that reproduces it
* whether the daemon was running with `--no-vm` or a real guest

## What to expect

This is a small project with no security team and no SLA. Realistically:

| | |
| --- | --- |
| acknowledgement | within a week, usually sooner |
| assessment | whether it is a bug, how bad, and which version is affected |
| fix | as fast as the bug deserves; a guest escape jumps the queue |
| credit | in the advisory, unless you ask otherwise |

If a fix is going to take longer than a month you will be told that early rather
than left waiting.

## Supported versions

| Version | Supported |
| --- | --- |
| 0.1.x | yes |
| older | no |

Until 1.0, only the latest release gets fixes.

## Scope

In scope:

* the daemon and the control protocol (`src/daemon`)
* the socket proxy, ring buffers and event loop (`src/net`)
* the Virtualization configuration and the entitlement handling (`src/vmm`)
* the guest init and relay (`guest/init.s`)
* the install script, Homebrew formula and release artifacts

Out of scope:

* vulnerabilities in macOS, Virtualization.framework, or the Linux kernel
* vulnerabilities inside `dockerd`, `containerd` or `runc` — those belong
  upstream, though tell us if capybara makes them reachable
* missing hardening that requires an already-compromised host
* anything that needs the machine's administrator password first

## Security model

Being explicit about what is and is not defended:

* The control socket and the Docker socket are files under `$HOME/.capybara`.
  **Access control is filesystem permissions.** Any process running as your user
  can drive the daemon.
* The control protocol has no authentication and no encryption. It is a local
  unix socket and is not designed to be exposed to a network.
* The binary is ad-hoc signed with `com.apple.security.virtualization`. It is not
  notarised, so a downloaded copy needs its quarantine attribute cleared.
* The guest is assumed untrusted with respect to the host: it should not be able
  to reach host files outside the exported share. A way around that is a
  vulnerability and worth reporting.
* The guest kernel and initramfs are supplied by the user. A bad kernel is not
  a capybara vulnerability, but a capybara bug that lets a malformed kernel do
  something unexpected on the host is.
