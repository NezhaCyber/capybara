# Security Policy

Because capybara manages a virtual machine and proxies the Docker socket, please report security issues privately rather than in public issues or discussions.

## Reporting a Vulnerability

Use GitHub's private security advisory flow:
**[Report a vulnerability](https://github.com/NezhaCyber/capybara/security/advisories/new)**

Please include:

- Impact summary (for example, unauthorized file access, guest escape, local socket abuse, or daemon crash)
- Output of `capybara version`
- macOS version and chip (`sw_vers -productVersion` and `uname -m`)
- Reproduction steps or minimal proof of concept
- Whether the issue occurs under `--no-vm` or with a running guest VM

## Response Expectations

This is a small open-source project maintained on a best-effort basis:

| Stage | Typical timeline |
| --- | --- |
| Acknowledgement | Within 7 days |
| Assessment | Confirmation, severity evaluation, and affected versions |
| Fix | Prioritized by severity (guest escape issues take top priority) |
| Credit | Included in the advisory unless you request anonymity |

If a fix requires more than 30 days, we will communicate an updated timeline.

## Supported Versions

| Version | Supported |
| --- | --- |
| `0.2.x` (latest release) | Yes |
| `< 0.2.0` | No |

Prior to 1.0, security fixes apply only to the latest release series.

## Scope

### In scope

- Host daemon and control protocol (`src/daemon`)
- Socket proxy, ring buffers, and event loop (`src/net`)
- Virtualization configuration and entitlements (`src/vmm`)
- MCP server (`src/mcp`)
- Guest PID 1 init and vsock relay (`guest/init.s`)
- Install script, Homebrew formula, and release artifacts

### Out of scope

- Vulnerabilities in macOS, `Virtualization.framework`, or the Linux kernel itself
- Vulnerabilities inside `dockerd`, `containerd`, or `runc` (report upstream, though let us know if capybara exposes them unexpectedly)
- Issues requiring an already-compromised host account or administrator password

## Security Model

- **Local development only (not for production)**: capybara is a stateless-by-design local development and testing tool—not a production container platform and not a replacement for Docker, Podman, or Colima. Do not deploy it in production or on multi-tenant servers.
- **Local socket permissions**: `control.sock` and `docker.sock` reside in `$HOME/.capybara` (mode `0700`). Any process running as your macOS user can access them.
- **No network authentication**: The control protocol has no authentication or encryption and is intended strictly for local Unix socket use.
- **Code signing**: Prebuilt binaries are ad-hoc signed with `com.apple.security.virtualization` and are not notarized.
- **Guest isolation**: The guest VM should not be able to access host files outside the exported VirtioFS shares (`$HOME` and `~/.capybara`). Any bypass of that boundary is a reportable vulnerability.
- **Custom guest images**: When users supply custom `--kernel` or `--initrd` files, bugs inside those images are outside scope, but host-side memory corruption or unintended host behavior triggered in capybara by malformed inputs is in scope.

## 中文

[SECURITY.zh-CN.md](SECURITY.zh-CN.md)
