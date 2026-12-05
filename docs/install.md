# Install

capybara is a macOS host daemon. There is one supported target — Apple Silicon,
macOS 13 or newer — and three ways to get it there: Homebrew, a release tarball,
or building it yourself.

None of them install a guest: the first `capybara start` downloads the kernel
and initramfs from the same release (about 110 MiB, once). There is no separate
guest install step. `--kernel PATH` and `--initrd PATH` still boot your own
images; see [Building](building.html#kernel-image).

## Requirements

| | |
| --- | --- |
| Host | Apple Silicon (arm64), macOS 13 or newer |
| For Homebrew / source | Xcode command line tools (`xcode-select --install`) |
| For the release tarball | nothing beyond `curl` and `tar` |
| First start | network access, for the ~110 MiB guest image download |

Intel Macs are not supported: Virtualization.framework needs Apple Silicon.
Check with `uname -m`; it must print `arm64`.

## Homebrew

```
brew tap NezhaCyber/tap
brew trust NezhaCyber/tap
brew install capybara
```

`brew trust` is not optional: Homebrew refuses to load a formula from a
third-party tap until it is trusted, and answers with

```
Error: Refusing to load formula nezhacyber/tap/capybara from untrusted tap
```

Tapping and installing in one command works the same way, and asks for trust at
the same point:

```
brew trust NezhaCyber/tap
brew install NezhaCyber/tap/capybara
```

**`brew install capybara` alone does not work.** The formula lives in
`NezhaCyber/homebrew-tap`, not in homebrew-core, so Homebrew has no idea the
name exists until the tap is added. It will answer
`No available formula with the name "capybara"` and suggest `payara`, which is a
different thing entirely.

The formula builds from source on your machine and signs the result locally.
That is not laziness — it is the only path that avoids Gatekeeper entirely,
because a binary compiled locally was never downloaded and so was never
quarantined.

## Release tarball

```
curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
```

The script resolves the latest release, downloads it, verifies the SHA-256
against the published `SHA256SUMS`, and only then installs. It clears the
quarantine attribute afterwards, which is required for an ad-hoc signed binary
and is not hidden.

Doing it by hand, if you would rather see every step:

```
version=0.1.6
base="https://github.com/NezhaCyber/capybara/releases/download/v$version"

curl -LO "$base/capybara-$version-arm64.tar.gz"
curl -LO "$base/SHA256SUMS"
shasum -a 256 -c SHA256SUMS

tar -xzf "capybara-$version-arm64.tar.gz"
sudo install -d /usr/local/bin
sudo install -m 0755 "capybara-$version-arm64/bin/capybara" /usr/local/bin/capybara
sudo xattr -d com.apple.quarantine /usr/local/bin/capybara
```

## From source

```
git clone https://github.com/NezhaCyber/capybara
cd capybara
make
make sign
sudo make install
```

`make` alone produces an unsigned binary that will build a VM configuration and
then be refused by the framework. `make sign` is what applies
`com.apple.security.virtualization`. Rebuilding drops the signature, so sign
again after every change.

## Verify

```
capybara version
codesign --display --entitlements - "$(command -v capybara)"
```

The second command should print a dictionary containing
`com.apple.security.virtualization`. If it prints `code object is not signed at
all`, run `make sign` against that binary.

## Gatekeeper

The binary is ad-hoc signed (`codesign -s -`), not notarised. macOS quarantines
anything downloaded, and an ad-hoc signature cannot satisfy Gatekeeper's
notarisation check, so a downloaded copy needs the attribute cleared:

```
xattr -d com.apple.quarantine /usr/local/bin/capybara
```

`install.sh` does this for you. Homebrew does not need it, because it builds
from source.

Proper notarisation needs a Developer ID certificate and an Apple account. If
this ever ships to people who should not have to read this section, that is the
change to make — the release workflow already has the signing step isolated.

## What we do not ship

| Manager | Why not |
| --- | --- |
| `apt`, `dnf`, `pacman` | a Linux host has no Virtualization.framework. The Linux component here is the guest, not an install target — [docs/platforms.md](platforms.md) has the full argument |
| Chocolatey, winget, scoop | same reason, on Windows |
| MacPorts, Nix | possible, both would build from source like the Homebrew formula; nothing exists yet |

The guest is not something you install either. `guest/init.s` compiles into the
initramfs the release ships, and `capybara start` fetches it into `~/.capybara`;
it never runs on the host.

### Termux and Android

Termux is a Linux arm64 userland. The guest half of capybara is also Linux
arm64, which makes the confusion understandable — but the host half drives
Virtualization.framework, and that exists only on macOS. Android has no VMM this
project can talk to, so there is no daemon to install and the installer will
refuse on purpose rather than leave a broken binary behind.

What a real Termux story would need: the CLI split out as a portable client that
reaches a daemon over TCP or SSH, with the daemon still running on a Mac. The
control protocol is one line of text per connection, so that client would be
small — but there is no remote transport today, and adding one is a design
change, not a packaging change. It is not on the roadmap until the Mac side is
finished.

## Upgrading

```
brew upgrade capybara
```

or re-run the install script, which always takes the latest release. The state
directory `~/.capybara` is left alone, so a running configuration survives an
upgrade.

## Uninstalling

```
brew uninstall capybara        # or: sudo rm /usr/local/bin/capybara
rm -rf ~/.capybara             # pid file, sockets, log, kernel, initramfs, disk image
```

## Cutting a release

Maintainers, once the version in `src/cli/main.s` is what you want to publish:

```
make test
git tag -a v0.1.6 -m v0.1.6
git push origin v0.1.6
```

The release workflow then:

1. builds and signs on an arm64 runner (`macos-14`),
2. refuses to continue if the tag and the compiled version disagree,
3. runs the test suite,
4. packages `capybara-<version>-arm64.tar.gz` with `SHA256SUMS`,
5. publishes a GitHub release with both attached,
6. prints the source-archive `sha256` for the Homebrew formula in the job
   summary.

Copy that hash into `packaging/homebrew/capybara.rb`, push it to the tap, and
`brew` users get the new version.
