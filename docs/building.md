# Building & Releasing

## Build Requirements

- Apple Silicon Mac running macOS 13 or newer
- Xcode Command Line Tools (`clang`, `as`, `ld`, `codesign`)
- Optional: `ld.lld` (only for linking `guest/init.s` into an ELF binary via `make guest`)
- Optional: Python 3 (for `make site`, `make site-check`, `make mcp-test`, `tools/mkinitramfs.py`) and Pillow (for `make shots`)
- Optional: V compiler 0.5.x and clang for the desktop client (`make gui-build`, `make gui-app`, `make gui-test`, `make gui`)

The build uses `make` directly with no external package managers: 23 host assembly files (`src/*/*.s` excluding `src/mcp/`), 3 MCP server assembly files (`src/mcp/*.s`), and 1 guest init file (`guest/init.s`). On Linux, Termux (Android), and Windows the portable C11 host builds with `make PLAT=linux|termux|windows`; the rest of this page covers the macOS arm64 assembly build.

## Make Targets

```text
make            # print the target list
make all        # build build/capybara and build/capybara-mcp
make host       # build build/capybara only
make mcp        # build build/capybara-mcp only
make sign       # ad-hoc sign build/capybara with virtualization entitlement
make test       # run unit (36) and integration (48) checks
make mcp-test   # run scripted JSON-RPC tests for capybara-mcp
make qa         # run tests plus size, memory, startup, and throughput report
make guest-obj  # assemble guest/init.s to ELF arm64 object (build/guest/init.o)
make guest      # link static guest ELF init (requires ld.lld on PATH)
make site       # generate docs/*.html, docs/zh/*.html, and docs/assets/style.css
make site-check # verify committed HTML matches markdown sources and has no broken links
make shots      # regenerate docs/captures/*.txt and docs/images/*.png
make dist       # package build/dist/capybara-<version>-arm64.tar.gz and SHA256SUMS
make install    # install capybara and capybara-mcp into $(DESTDIR)/usr/local/bin
make gui-build  # build the V desktop client to build/capybara-gui
make gui-app    # assemble build/Capybara.app from the client binary and icon
make gui-test   # run the client's ABI, label and mock-delete tests
```

## Linked Frameworks and Symbols

| Symbol(s) | Library / Framework | Purpose |
| --- | --- | --- |
| `_objc_msgSend`, `_sel_registerName` | `libobjc` | Calling `Virtualization.framework` and Foundation methods |
| `_NSSetUncaughtExceptionHandler` | `Foundation` | Logging uncaught Objective-C exceptions |
| `_dispatch_queue_create` | `libSystem` (`libdispatch`) | Serial VM dispatch queue |
| `__NSConcreteGlobalBlock` | `libsystem_blocks` | `isa` pointer for static global Objective-C blocks |
| `VZ*` classes | `Virtualization.framework` | VM configuration and lifecycle |

`__NSConcreteGlobalBlock` is imported data from another dylib and must be loaded via `@GOTPAGE` / `@GOTPAGEOFF` rather than `adrp`/`add` (see [ARM64 ABI Notes](abi-notes.md#imported-data-needs-the-got)).

`capybara-mcp` links only `CoreFoundation` (required by `src/sys/i18n.s` for system locale detection) and does not link `Virtualization.framework`.

## Signing and Virtualization Entitlement

`Virtualization.framework` requires the `com.apple.security.virtualization` entitlement on every process that starts a VM, whether sandboxed or not. `make sign` applies `capybara.entitlements` with an ad-hoc signature:

```sh
codesign --force --sign - --entitlements capybara.entitlements build/capybara
```

Without signing, VM configuration passes `validateWithError:` but VM startup fails with:

```text
The process doesn't have the "com.apple.security.virtualization" entitlement.
```

Re-run `make sign` after every rebuild, as linking removes the previous signature. The unsigned binary is 142 KiB; the ad-hoc code signature adds ~18 KiB (160 KiB total).

## Kernel Image

`capybara start` looks for an arm64 Linux kernel at `~/.capybara/vmlinuz` (or the `--kernel` path). On first run without `--kernel`, it downloads the release kernel and initramfs automatically.

Before forking the daemon, `capybara start` inspects the first 64 bytes of the kernel file:

| Magic bytes | Format |
| --- | --- |
| `1f 8b` | Gzip-compressed kernel |
| `MZ` | EFI-stub kernel |
| `41 52 4d 64` at offset `0x38` | Raw arm64 `Image` header |

Files failing this check are rejected before `VZLinuxBootLoader` is called (which would otherwise raise an Objective-C exception). Note that EFI-stub PE kernels (`MZ`) pass the magic check but are rejected by `VZLinuxBootLoader` with `VZErrorDomain Code=1`; use a raw arm64 `Image`.

## Guest Initramfs Build

`guest/init.s` targets `aarch64-unknown-linux-gnu`:

```sh
make guest-obj   # outputs build/guest/init.o (ELF 64-bit LSB relocatable, aarch64)
make guest       # links static -nostdlib -e _start build/guest/init (requires ld.lld)
```

`tools/mkinitramfs.py` builds a gzipped `newc` cpio archive directly on macOS without requiring a container:

```sh
tools/mkinitramfs.py -o build/guest/initramfs.cpio.gz \
    --dirs /proc /sys /dev /mnt/host mods \
    --file build/guest/init:/init \
    --tree <distro-rootfs>:/rootfs \
    --tree <modules>:/mods
```

Expected initramfs layout:

```text
/init            statically linked guest/init.s binary (PID 1)
/mods            kernel modules matching the exact kernel vermagic (vsock, virtio-net, failover)
/proc /sys /dev  empty mountpoints
/mnt/host        VirtioFS mountpoint for capyfs
/rootfs          Alpine rootfs containing /etc/capybara-boot.sh
```

Two packaging requirements:

- Kernel modules under `/mods` must match the exact `vermagic` of the booted kernel; otherwise `finit_module` rejects `vsock` and `virtio-net` and the guest relay cannot start.
- Include `mods` in `--dirs` so the parent directory entry exists in the cpio archive before `mods/*.ko` entries.

## Documentation Site

The HTML pages under `docs/` and `docs/zh/` are generated from the repository markdown files by `tools/build_site.py` and committed to Git so GitHub Pages can serve `/docs` directly (`docs/.nojekyll` disables Jekyll processing).

Edit the markdown source files only, then regenerate and verify:

```sh
make site
make site-check
```

`build_site.py` verifies that every relative `href` and `src` resolves on disk, and `make site-check` fails if committed HTML diverges from markdown sources.

## Continuous Integration

`.github/workflows/ci.yml` runs one job per target:

| Job | Runner | Purpose |
| --- | --- | --- |
| `changes` | `ubuntu-latest` | Detects whether non-documentation files changed so docs-only commits skip the build jobs. |
| `docs` | `ubuntu-latest` | Runs `make site-check` and validates the YAML of every workflow file, `.gitlab-ci.yml` included. |
| `build-macos` | `${{ vars.CAPYBARA_MACOS_RUNNER \|\| 'macos-15' }}` | Builds `capybara` and `capybara-mcp`, signs, assembles `guest/init.s`, runs `make test` and `make mcp-test`, and packages `make dist`. |
| `build-gui` | `${{ vars.CAPYBARA_MACOS_RUNNER \|\| 'macos-15' }}` | Installs the V compiler, builds `build/capybara-gui` and `build/Capybara.app`, runs `make gui-test`, and uploads `capybara-gui-macos-arm64.tar.gz`. |
| `build-linux` | `ubuntu-latest`, `ubuntu-24.04-arm` | Builds and tests the portable C host for both architectures and packages it. |
| `build-termux` | `ubuntu-latest` | Builds and tests the Termux target with the host compiler. |
| `build-windows` | `windows-latest` | Builds and tests the Win32 target with `gcc`, packages the zip. |

`.gitlab-ci.yml` mirrors the pipeline for a GitLab mirror: the Linux build, test and docs jobs run on shared runners, packaging runs on tags, and the V client is a manual `gui:macos` job that needs a self-hosted runner tagged `macos` (it is allowed to fail, so a mirror without that runner still has a green pipeline).

To use a self-hosted Apple Silicon runner instead of `macos-15`, register the runner in GitHub repository settings and set the repository variable:

```sh
gh variable set CAPYBARA_MACOS_RUNNER --body self-hosted
```

## Cutting a Release

1. Update `L_version` in `src/cli/main.s` to the target version (for example `capybara 0.2.3\n`).
2. Run `make test`, `make mcp-test`, and `make site-check`.
3. Tag and push:
   ```sh
   git tag -a v0.2.3 -m v0.2.3
   git push origin v0.2.3
   ```
4. The release workflow (`.github/workflows/release.yml`) builds and signs on arm64 macOS, verifies that the Git tag matches `L_version`, runs the test suite, publishes `capybara-<version>-arm64.tar.gz` and `SHA256SUMS` to GitHub Releases, and prints the source-archive SHA-256 in the job summary.
5. Update `url` and `sha256` in `packaging/homebrew/capybara.rb` and copy it to `NezhaCyber/homebrew-tap` (`Formula/capybara.rb`).
