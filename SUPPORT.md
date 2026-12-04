# Support

Where to ask, and what to include. Read this before opening anything.

## Pick the right door

| You want | Go here |
| --- | --- |
| to know if something is broken | [Discussions](https://github.com/NezhaCyber/capybara/discussions) |
| to report a reproducible bug | [new issue](../issues/new?template=bug_report.yml) |
| to propose a change | [new issue](../issues/new?template=feature_request.yml) |
| to report a vulnerability | [private advisory](SECURITY.md) — never a public issue |
| to contribute code | [CONTRIBUTING.md](CONTRIBUTING.md) |

Discussions has to be enabled on the repository for that link to work. If it is
not, use an issue and it will be moved.

## Before you ask

Three commands answer most questions:

```sh
capybara version
capybara selftest
tail -40 ~/.capybara/capybara.log
```

`selftest` exercises the proxy without a guest, so a failure there is a
different bug from a failure that only appears after the VM boots. Say which one
you have.

## What to include

* `capybara version`
* `sw_vers -productVersion` and `uname -m`
* how you installed it: Homebrew, release tarball, or source
* the exact command and the output, pasted
* `~/.capybara/capybara.log` if the daemon was involved

## What support looks like

This is a small project with no support contract. Realistically:

| | |
| --- | --- |
| issue triage | when someone is free, usually within a week |
| questions | best effort; another user may answer first |
| security | see [SECURITY.md](SECURITY.md) for the timelines |
| commercial support | none exists |

If nobody answers, it is usually one of: the report did not include enough to
reproduce, the question is answered in the docs, or the topic is out of scope
(Linux, Windows, Termux — see [Platforms](docs/platforms.md)).

## Supported versions

Only the latest release gets fixes and answers. If you are on something older,
reproduce on the current version before filing.

## What is not supported here

* Docker or containerd bugs — those belong upstream, though tell us if capybara
  makes them reachable
* the Linux kernel or initramfs you supply
* macOS itself, Virtualization.framework, or third-party tools
* Linux, Windows and Termux hosts — [Platforms](docs/platforms.md) explains why
  and what it would take

## 中文

[SUPPORT.zh-CN.md](SUPPORT.zh-CN.md)
