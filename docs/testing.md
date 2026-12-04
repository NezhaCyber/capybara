# Testing

```
make test        # sh tests/run.sh
```

35 checks, three groups. Every case runs with its own `$HOME` under
`/tmp/capy-test.*`, so the suite never reads or writes the real
`~/.capybara`, and a failed run leaves its scratch directory behind on purpose.

![test suite: unit then integration](images/test-suite.png)

## What is covered

| Group | Checks |
| --- | --- |
| CLI surface | version, help text, unknown verb, no verb |
| Paths | `$HOME/.capybara` created, mode 0700 |
| Data plane | `capybara selftest` — both directions, byte accounting |
| Control plane down | status / ps / stop exit 1 when there is no daemon |
| Kernel guard | a non-kernel file is refused with the expected message |
| Daemon lifecycle | start, second start is a no-op, both sockets, pid file, status keys, ps, stat keys, `--stat`, stop, cleanup, status after stop |
| Log | startup line present, `--no-vm` recorded |
| Localization | `LANG=en` English help, `LANG=zh` Chinese help, localized errors, device locale when unset |

## The data plane test

`capybara selftest` is the only check that exercises the proxy code paths rather
than the CLI around them. It builds two socketpairs, wires one end of each into
proxy slot 0 through the same table the real proxy uses, and then drives the
real `capy_fill` / `capy_flush` code:

```
peer(client) -> [slot 0: ring a] -> peer(guest)     "ping!"
peer(guest)  -> [slot 0: ring b] -> peer(client)    "pong!"
```

It also reads the byte counters back, so a transfer that moves bytes without
accounting for them fails.

No kqueue is involved: with six-byte transfers nothing backpressures, so the
event bookkeeping never runs. The far ends are set `O_NONBLOCK` so a broken pump
fails the test instead of parking the process in `read`.

## What is not covered

| Area | Why | How to check by hand |
| --- | --- | --- |
| guest boot | needs a kernel image | `--foreground`, watch `capybara.log` |
| vsock connect | needs a running guest | `DOCKER_HOST=...; docker info` |
| guest init execution | needs a linked init and an initramfs | serial console output |
| entitlement | needs signing | `codesign --display --entitlements - build/capybara` |
| ELF linking | `ld.lld` is not installed | `make guest-obj` proves it assembles |

The last one is the honest gap: `guest/init.s` is assembled but never executed
in this tree. Treat it as reviewed, not as tested.

## Writing a check

The helpers at the top of `tests/run.sh` are the whole API:

```sh
check_status 1 "status without a daemon exits 1" "$BIN" status
check_grep '^pid=' "status reports a pid" /tmp/capy-test-out
```

`check_status` takes the wanted exit code, a description and the command.
`check_grep` takes a pattern, a description and a file, and dumps the first
eight lines of that file when it fails — which is usually enough to see what
actually happened.

Anything that starts a daemon must stop it. The suite leaves no processes
behind: if it did, the next run's `start` would be talking to the previous run's
daemon, and the failure would look like a product bug rather than a test bug.
That is exactly what happened once while writing these checks.

## Regenerating the images

```
make shots
```

Captures the binary's real output into `docs/captures/*.txt`, then renders each
one to `docs/images/*.png` with `tools/render_terminal.py`. The text files are
committed, so a documentation change shows up as a readable diff rather than a
binary blob, and the images can always be rebuilt from them.

`docs/images/help.png` is the exception: a real screenshot of `capybara help` in
a terminal, replaced by hand when the help text changes. Everything else is
generated.
