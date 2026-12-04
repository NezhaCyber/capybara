# Contributing

capybara is assembly, a hypervisor driver and a socket proxy in one tree. The
bar is not "clever"; it is "someone can check this in ten minutes".

## Before you start

| | |
| --- | --- |
| Bug | open an issue with the bug template |
| Vulnerability | [SECURITY.md](SECURITY.md), never a public issue |
| Feature | open an issue first; the answer may be no |
| Typo in the docs | just send the pull request |

For anything larger than a typo, say what you plan to do in an issue before
writing it. It is cheaper to disagree about a paragraph than about a branch.

## Get it building

```sh
git clone https://github.com/NezhaCyber/capybara
cd capybara
make            # build/capybara, unsigned
make sign       # ad-hoc sign with the virtualization entitlement
make test       # 36 unit checks, then 35 integration checks
```

Requirements: macOS on Apple Silicon, Xcode command line tools. Nothing else —
no package manager, no Swift, no Rust.

`make` on its own produces a binary that builds a VM configuration and is then
refused by the framework, because the entitlement is missing. `make sign` is
part of the loop, not a release step.

Other targets:

```sh
make site        # regenerate docs/*.html from the markdown
make site-check  # fail if the committed HTML is stale
make shots       # regenerate the terminal images in docs/images
make dist        # the release tarball
make guest-obj   # assemble guest/init.s to ELF arm64
```

## Where things live

```
src/cli/       command dispatch, arguments, control client
src/daemon/    fork/setsid, pid file, signals, event loop, control protocol
src/vmm/       objc glue, VZ configuration, block literals
src/net/       kqueue, rings, connection table, the pump
src/sys/       mem/str, logging, paths, variadic libc shims
src/common/    struct offsets, constants, the backend seam
guest/init.s   Linux arm64 PID 1
tests/         unit.c and run.sh
tools/         site generator, capture, image renderer
```

## Assembly conventions

These are not style preferences; they are the reasons the tree works.

* **Save what you use.** `x19`–`x28` and `d8`–`d15` survive a call, `x0`–`x18` do
  not. A helper that keeps something in `x21` saves `x21`, even if it is twelve
  instructions long.
* **Keep `sp` 16-byte aligned** at every `bl`.
* **Name locals uniquely within a file.** `.Lfoo` collides across files silently.
* **Load addresses with `adrp`/`add` and `@PAGE`/`@PAGEOFF`.** Imported *data*
  from another dylib needs `@GOTPAGE` instead — see `src/vmm/objc.s`.
* **Variadic calls put their extra argument on the stack.** `fcntl`, `open` and
  friends go through `src/sys/libc.s`. See [docs/abi-notes.md](docs/abi-notes.md)
  before adding one.

Comments:

* a short block above a routine saying what it promises, not how it works
* no banner comments, no ruled lines, no `// ----` separators
* no comment that restates the instruction under it
* if a line looks wrong and is right anyway, that is the line to comment

```asm
// int capy_fill(int idx /w0/, int dir /w1/)
// Read from the source fd into the ring until short, EAGAIN or ring full.
_capy_fill:
```

Not this:

```asm
// ==================== FILL ====================
// This function fills the ring buffer.
// r0 = index
// r1 = direction
_capy_fill:
```

## Tests

Every behaviour change needs one of:

* a check in `tests/unit.c`, if it is a pure function — link against the real
  object, never a reimplementation
* a check in `tests/run.sh`, if it is something the binary does
* a new case in `capybara selftest`, if it is the proxy data path

Run `make test` before you push. A pull request that adds behaviour without a
test will be asked for one.

## Documentation

The markdown is the source; the HTML under `docs/` is generated.

```sh
make site        # after editing any .md
make site-check  # what CI runs
```

Every page has an English and a Chinese version under `docs/zh/`. If you change
a user-facing page, change both, or say in the pull request that the Chinese
version needs a follow-up.

## Commits

One change per commit, and a message that says what changed and why:

```
net: disarm the read event when the ring is full

A full ring left the read side armed, so kevent returned the same event
forever and the loop spun. The read event is now dropped when the ring
cannot take more and re-armed after the flush drains it.
```

Not `fix bug` and not a paragraph describing the diff — the diff already says
what changed.

## Pull requests

The template asks for the commands you ran. Fill it in with output, not
adjectives. Expect a review that asks for a test, a smaller diff, or a comment
removed.

## What will be turned down

* a Linux or Windows build without a hypervisor backend — see
  [docs/platforms.md](docs/platforms.md)
* dependencies that make `make` need a package manager
* generated files edited by hand
* comment-only pull requests that reformat the tree
* a feature that makes the daemon bigger without a measured reason

## 中文

[CONTRIBUTING.zh-CN.md](CONTRIBUTING.zh-CN.md)
