# Installation

capybara runs on Apple Silicon Macs with macOS 13 or newer. You can install it via Homebrew, the release tarball installer, or from source.

None of these methods pre-install the Linux guest image. On the first `capybara start`, capybara downloads `vmlinuz` and `initramfs.cpio.gz` (~110 MiB total) from the matching GitHub release into `~/.capybara/`. To boot custom images instead, pass `--kernel` and `--initrd` (see [Building & Releasing](building.md#kernel-image)).

## Requirements

| Component | Requirement |
| --- | --- |
| Host | Apple Silicon (`arm64`), macOS 13 or newer |
| Docker CLI | `docker` with Compose v2 (`docker compose version`) and Buildx (`docker buildx version`) |
| Homebrew or source builds | Xcode Command Line Tools (`xcode-select --install`) |
| Release tarball | `curl`, `tar`, and `shasum` |
| First start | Internet access to download the ~110 MiB guest image |

Intel Macs (`x86_64`) are not supported because the host binary targets arm64 and `Virtualization.framework` Linux guest features used here require Apple Silicon. Verify your architecture with `uname -m` (expected output: `arm64`).

## Homebrew

The formula is hosted in `NezhaCyber/homebrew-tap` rather than `homebrew-core`. Tap and trust the repository before installing:

```sh
brew tap NezhaCyber/tap
brew trust NezhaCyber/tap
brew install capybara
```

Alternatively, install directly by full formula name after trusting the tap:

```sh
brew trust NezhaCyber/tap
brew install NezhaCyber/tap/capybara
```

Running `brew install capybara` without tapping fails with `No available formula with the name "capybara"`. Omitting `brew trust` causes Homebrew to refuse loading the formula from an untrusted third-party tap.

The Homebrew formula compiles both `capybara` and `capybara-mcp` locally and signs `capybara` with the virtualization entitlement. Because the binary is built locally rather than downloaded, macOS does not attach a Gatekeeper quarantine attribute.

## Release Tarball

### Automated install script

```sh
curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
```

The script resolves the latest GitHub release, downloads the tarball and `SHA256SUMS`, verifies the SHA-256 checksum, installs `capybara` and `capybara-mcp` into `/usr/local/bin` (configurable via `CAPYBARA_PREFIX`), and removes the `com.apple.quarantine` extended attribute.

Supported environment variables for `install.sh`:

| Variable | Default | Purpose |
| --- | --- | --- |
| `CAPYBARA_VERSION` | latest release | Install a specific version (e.g. `0.2.3`) |
| `CAPYBARA_PREFIX` | `/usr/local` | Installation prefix (`$PREFIX/bin`) |
| `CAPYBARA_REPO` | `NezhaCyber/capybara` | GitHub repository (`owner/name`) |
| `CAPYBARA_BASE` | GitHub releases URL | Override download base URL (requires `CAPYBARA_VERSION`) |

### Manual installation

```sh
version=0.2.3
base="https://github.com/NezhaCyber/capybara/releases/download/v$version"

curl -LO "$base/capybara-$version-arm64.tar.gz"
curl -LO "$base/SHA256SUMS"
shasum -a 256 -c SHA256SUMS

tar -xzf "capybara-$version-arm64.tar.gz"
sudo install -d /usr/local/bin
sudo install -m 0755 "capybara-$version-arm64/bin/capybara" /usr/local/bin/capybara
sudo install -m 0755 "capybara-$version-arm64/bin/capybara-mcp" /usr/local/bin/capybara-mcp
sudo xattr -d com.apple.quarantine /usr/local/bin/capybara /usr/local/bin/capybara-mcp
```

## From Source

```sh
git clone https://github.com/NezhaCyber/capybara.git
cd capybara
make
make sign
sudo make install
```

`make` builds `build/capybara` and `build/capybara-mcp`. `make sign` applies an ad-hoc signature carrying the `com.apple.security.virtualization` entitlement. Without `make sign`, `Virtualization.framework` rejects VM startup. Every rebuild overwrites the binary and drops the signature, so run `make sign` after rebuilding.

## Verify Installation

```sh
capybara version
codesign --display --entitlements - "$(command -v capybara)"
```

The `codesign` output should include `com.apple.security.virtualization`. If it reports that the binary is unsigned, re-run `make sign` and reinstall.

Run `capybara doctor` to verify the Docker CLI, Compose plugin, guest image, daemon, and Docker context.

## Gatekeeper and Signing

Prebuilt release binaries are ad-hoc signed (`codesign -s -`) with `capybara.entitlements`, not notarized with an Apple Developer ID. When downloaded via `curl` or a browser, macOS marks the file with `com.apple.quarantine`, which causes Gatekeeper to block execution. Clear the attribute with:

```sh
sudo xattr -d com.apple.quarantine /usr/local/bin/capybara
```

`install.sh` performs this step automatically. Homebrew installations build locally and are not quarantined.

## Unsupported Package Managers

| Package manager | Status | Notes |
| --- | --- | --- |
| `apt`, `dnf`, `pacman` | Not supported | Linux hosts lack `Virtualization.framework`. See [Platforms](platforms.md). |
| Chocolatey, winget, scoop | Not supported | Windows hosts lack `Virtualization.framework`. See [Platforms](platforms.md). |
| Termux (Android) | Not supported | Android/Termux cannot run the macOS VMM; use SSH to reach a Mac host. |
| MacPorts, Nix | Not yet available | Could build from source like Homebrew, but no package exists yet. |

## Upgrading

With Homebrew:

```sh
brew upgrade capybara
```

With the release script, re-run `install.sh` to install the latest release. Upgrading leaves `~/.capybara/` untouched, preserving your disk image and downloaded guest files.

## Uninstalling

Stop the daemon first if it is running, then remove the binaries and state directory:

```sh
capybara stop
brew uninstall capybara        # or: sudo rm -f /usr/local/bin/capybara /usr/local/bin/capybara-mcp
rm -rf ~/.capybara             # pid file, sockets, logs, kernel, initramfs, disk.img
```

If you switched to the `capybara` Docker context, restore the default context:

```sh
docker context use default
docker context rm capybara
```
