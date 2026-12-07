# Support

## Where to Go

| Goal | Channel |
| --- | --- |
| General questions | [GitHub Discussions](https://github.com/NezhaCyber/capybara/discussions) |
| Reproducible bug reports | [Bug report issue](https://github.com/NezhaCyber/capybara/issues/new?template=bug_report.yml) |
| Feature proposals | [Feature request issue](https://github.com/NezhaCyber/capybara/issues/new?template=feature_request.yml) |
| Security vulnerabilities | [Private security advisory](SECURITY.md) |
| Code contributions | [CONTRIBUTING.md](CONTRIBUTING.md) |

If GitHub Discussions is unavailable on the repository, open an issue instead.

## Before Opening an Issue

Check [Troubleshooting](docs/troubleshooting.md) first, and run:

```sh
capybara version
capybara doctor
capybara selftest
tail -40 ~/.capybara/capybara.log
```

`capybara selftest` exercises the host proxy without starting a VM, which helps separate host proxy failures from guest VM or `dockerd` failures.

## Information to Include

- `capybara version`
- `sw_vers -productVersion` and `uname -m`
- Installation method (Homebrew, release tarball, or source build)
- Exact command(s) run and full output
- Relevant lines from `~/.capybara/capybara.log` (and `~/.capybara/dockerd.log` if engine startup failed)

## Support Scope

This is a community-maintained open-source project without commercial SLAs. Issues are triaged on a best-effort basis, typically within a week.

Only the latest release is actively supported; please verify that an issue reproduces on the current version before filing.

### Outside Support Scope

- Production or server deployments (capybara is strictly a stateless local development and testing tool—not a replacement for Docker, Podman, or Colima)
- Bugs inside Docker (`dockerd`), `containerd`, or `runc` (report upstream unless triggered specifically by capybara)
- Custom Linux kernels or initramfs archives supplied via `--kernel` / `--initrd`
- macOS, `Virtualization.framework`, or third-party tooling issues
- Running the host daemon on Linux, Windows, or Termux (see [Platforms](docs/platforms.md))

## 中文

[SUPPORT.zh-CN.md](SUPPORT.zh-CN.md)
