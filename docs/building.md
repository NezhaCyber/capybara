# Building

## Requirements

* macOS on Apple Silicon, 13 or newer (Virtualization.framework and
  `VZVirtualMachine socketDevices`)
* Command line tools: `clang`, `as`, `ld`, `codesign`
* `python3` with Pillow, only for `make shots`

No package manager, no Swift toolchain, no Rust. `make` is the whole build
system: 24 assembly files and two link steps, one per binary.

```
make            # build/capybara and build/capybara-mcp
make host       # just the CLI and the daemon
make mcp        # just the MCP server
make sign       # ad-hoc sign with the virtualization entitlement
make test       # the suite
make mcp-test   # a scripted MCP session, checked as JSON
make shots      # regenerate docs/images from the binary's own output
make site       # markdown -> docs/*.html and docs/assets/style.css
make site-check # fail if the committed HTML is stale
make guest-obj  # guest/init.s -> ELF arm64 relocatable object
make guest      # same, linked; needs ld.lld, skipped with a note otherwise
make install    # /usr/local/bin/{capybara,capybara-mcp}
```

## What the linker needs

| Symbol | From | Why |
| --- | --- | --- |
| `_objc_msgSend`, `_sel_registerName` | `libobjc` | all framework calls |
| `_NSSetUncaughtExceptionHandler` | Foundation | exception diagnostics |
| `_dispatch_queue_create` | libSystem (libdispatch) | the VM's serial queue |
| `__NSConcreteGlobalBlock` | `libsystem_blocks` | isa for the static blocks |
| `VZ*` classes | Virtualization.framework | the VM itself |

`__NSConcreteGlobalBlock` is imported data, so it is loaded through the GOT
(`@GOTPAGE` / `@GOTPAGEOFF`), not with `adrp`/`add`. `adrp` cannot reach a
symbol in another dylib's data segment and the linker says so, unhelpfully, as
`target does not have address`.

## Signing and the entitlement

Virtualization.framework refuses to hand out a VM to any process without

```
com.apple.security.virtualization
```

sandboxed or not. `capybara.entitlements` carries it and `make sign` applies it
ad hoc:

```
codesign --force --sign - --entitlements capybara.entitlements build/capybara
```

Without it the configuration still builds and still passes
`validateWithError:`; the call comes back with

```
The process doesn't have the "com.apple.security.virtualization" entitlement.
```

which is a surprisingly late place for that check to live, and the reason it is
documented here rather than left to be discovered.

Re-signing is required after every rebuild: linking rewrites the binary and
drops the signature.

The linked binary is 118 KiB; the ad-hoc signature adds 19 KiB of code directory
and per-page hashes, for 137 KiB on disk.

## Kernel image

`start` wants an arm64 Linux kernel at `$HOME/.capybara/vmlinuz` or wherever
`--kernel` points. It is fetched from the release on the first run, so a normal
install does not have to care; the check below runs before forking on whatever
file ended up there. The first 64 bytes are checked before forking:

| Magic | Accept |
| --- | --- |
| `1f 8b` | gzip compressed kernel |
| `MZ` | EFI stub kernel |
| `41 52 4d 64` at offset 0x38 | arm64 `Image` header |

Anything else is refused with the path and what was expected. This check exists
because `VZLinuxBootLoader` raises an Objective-C exception for a file it cannot
parse rather than returning an error, and an uncaught raise kills the daemon
with nothing in the log.

`--initrd` is fetched the same way. It is optional for the kernel, but a guest
without one has no `/init` to run: `start` says so before forking, and the guest
boots a kernel and panics.

## Guest build

`guest/init.s` targets `aarch64-unknown-linux-gnu` and assembles with the same
clang:

```
make guest-obj     # build/guest/init.o, ELF 64-bit LSB relocatable ARM aarch64
```

Linking it needs an ELF linker. Apple ships `ld64`, which cannot, so `make
guest` looks for `ld.lld` on `PATH` and skips with a note if it is not there.
With lld installed it produces a static `-nostdlib -e _start` binary.

Packaging is `tools/mkinitramfs.py`: it writes the newc archive itself and gzips
it, so the guest image is built on the same machine as the host binary with no
container involved. The layout the init expects:

```
/init            the linked guest binary
/mods            kernel modules it loads: vsock, virtio-net, failover
/proc /sys /dev  empty directories, mounted at boot
/mnt/host        virtiofs mountpoint for the host share
/rootfs          distro rootfs; the init chroots here and runs /etc/capybara-boot.sh
```

```
tools/mkinitramfs.py -o build/guest/initramfs.cpio.gz \
    --dirs /proc /sys /dev /mnt/host mods \
    --file build/guest/init:/init \
    --tree <distro-rootfs>:/rootfs \
    --tree <modules>:/mods
```

Two details that cost an afternoon each if they are wrong:

* `/mods` has to match the kernel exactly. A raw `Image` from a newer
  `linux-image-*` package accepts the file and then refuses the load on vermagic,
  and from the console that looks like a kernel with no vsock at all: the guest
  keeps `lo` and the relay never listens.
* the archive needs a `mods` directory entry, not just `mods/foo.ko`. Without the
  parent name the kernel cannot create the file, and the init prints `EE7` —
  `E` plus its openat sentinel, 999 & 0xff. Give `--dirs` the name as well.

## Documentation site

`docs/index.html` and the pages beside it are generated from the markdown
by `tools/build_site.py` and committed, so the site is readable straight out of
a clone and GitHub Pages can serve it from `/docs` with no action beyond picking
that folder. `docs/.nojekyll` stops Jekyll from touching the assets.

The generator is deliberately small and dependency-free: it understands the
markdown this repository uses and nothing else. The page shell (sticky header,
grouped sidebar, on-this-page rail, theme toggle, copy buttons, language switch)
is `tools/site.css` plus the inline script in `build_site.py`; there is no
framework and no bundle. Two details that matter:

* every build verifies that each relative `href` and `src` resolves on disk, so
  a renamed page fails the build instead of shipping a 404;
* `make site-check` compares the committed HTML against what would be generated
  and fails on drift, which is the check worth running in CI.

Edit the markdown, not the HTML. The HTML is an output.

## Continuous integration

`.github/workflows/ci.yml` runs three jobs, split by what they actually need.

| Job | Runner | What it does |
| --- | --- | --- |
| `changes` | `ubuntu-latest` | decides whether anything other than markdown changed, so a docs-only commit does not queue a scarce Mac |
| `docs` | `ubuntu-latest` | `make site-check`: generated pages are current, every relative link resolves, every workflow file parses |
| `build` | arm64 macOS | builds, signs, assembles the guest objects, runs the suite, packages |

The `docs` job needs nothing but python3, so it answers in seconds and catches
the cheap mistakes — a stale generated page, a link to a page that moved.
`make site-check` verifies links as well as freshness; `make site` refuses to
leave a page with a `href` or `src` that does not resolve.

### Runner labels

The build job needs Apple Silicon, and the label is indirect:

```
runs-on: ${{ vars.CAPYBARA_MACOS_RUNNER || 'macos-15' }}
```

`macos-14` is deliberately not the default. On organisations without access to
that image the job is cancelled about a second after it starts, before any step
runs, with a single annotation:

```
The configuration 'macos-14-arm64-us-default' is not supported
```

`ubuntu-latest` in the same workflow run was unaffected, so this is a macOS
arm64 entitlement, not a repository setting. `macos-15` and `macos-13` queue
normally instead of being rejected.

To point the job at a self-hosted Mac — which is the cheapest way to get real
arm64 capacity — register it under *Settings → Actions → Runners* and set:

```
gh variable set CAPYBARA_MACOS_RUNNER --body self-hosted
```

### What CI cannot check

Only an Apple Silicon machine can execute the arm64 binary. A job on `macos-13`
(x86_64) can still cross-compile and package — `clang -arch arm64` works there —
but `make test` cannot run, so the suite is only executed where it can mean
something. Everything else in the pipeline works anywhere.

## Troubleshooting

| Symptom | Cause |
| --- | --- |
| `daemon did not come up` | read `$HOME/.capybara/capybara.log` |
| `not entitled` in the log | binary was rebuilt without `make sign` |
| `no kernel image at ...` | `--kernel` path wrong, or the file is not a kernel |
| `daemon is not running` on `status` | no daemon, or it died; check the pid file |
| `status` says `failed` | VM refused; the reason is the last line of the log |
| docker waits ~15 s then works | normal: the proxy is waiting for the guest engine |
| docker waits, then EOF after 90 s | the guest never wrote `engine-ready`; the log has no `engine ready` line |
| `status` says `stopping` | a previous `stop` is still waiting for the guest to exit; a following `start` waits it out |

The log is append-only and survives restarts, so the interesting failure is
usually not the last line but the first one after the timestamp of the `start`
you care about.
