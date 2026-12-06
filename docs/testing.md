# Testing

```
make test        # tests/unit.c, then sh tests/run.sh
```

84 checks: 36 unit checks and 48 integration checks. Every integration case runs
with its own `$HOME` under `/tmp/capy-test.*`, so the suite never reads or writes
the real `~/.capybara`, and a failed run leaves its scratch directory behind on
purpose.

![test suite: unit then integration](images/test-suite.png)

## What is covered

| Group | Checks | What |
| --- | --- | --- |
| Unit (`tests/unit.c`) | 36 | the primitives, linked against the real objects: `memcpy` at every length 0–100, `strlcpy` truncation, `utoa` against `snprintf`, ring wraparound and span clamping |
| CLI surface | 7 | version, help text, unknown verb, no verb, the usage text naming the socket |
| Localization | 5 | `LANG=en` English help, `LANG=zh` Chinese help, localized errors, device locale when unset |
| Paths | 2 | `$HOME/.capybara` created, mode 0700 |
| Data plane | 4 | `capybara selftest` passes, both directions cross, byte accounting agrees |
| Control plane down | 3 | status / ps / stop exit 1 when there is no daemon |
| Kernel guard | 2 | a non-kernel file is refused, the error names the path |
| Guest readiness | 1 | `start` says why a missing initramfs will panic |
| Daemon lifecycle | 22 | start, second start is a no-op, both sockets, pid file, status keys, ps, stat keys, `--stat`, stop, cleanup, status after stop |
| Log | 2 | startup line present, `--no-vm` recorded |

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
| guest boot | needs the released kernel and initramfs | `--foreground`, watch `capybara.log` |
| vsock connect and the engine wait | needs a running guest | start the VM, then `docker version` |
| a project with compose | needs the guest engine | the [demo](video/demo.gif) is exactly that |
| entitlement | needs signing | `codesign --display --entitlements - build/capybara` |
| ELF linking | `ld.lld` is not installed | `make guest-obj` proves it assembles |

The suite is host-only on purpose: it runs anywhere without downloading a guest
image, and a failure is a bug in this tree rather than in the environment. The
guest half is exercised by the released image and by hand — the demo recording
is one of those runs, not a mock-up.

The one honest gap left is that `guest/init.s` is assembled but not executed by
`make test`; the image that boots in the demo was built from it by the release
process. Treat the guest half as reviewed and demonstrated, not as unit-tested.

## The MCP server

`make mcp-test` is a third suite, and the only one that does not link the C
objects: it starts `build/capybara-mcp`, feeds it a scripted session on stdin
and checks the replies as JSON with `python3`. One case per message shape —
handshake, both lists, a tool that runs the real CLI, a tool that cannot, the
two error paths, a string id — plus the silence a notification has to produce.

It stays out of `make test` because it needs the second binary and a working
`python3`, neither of which the C suites care about.

## Writing a check

The helpers at the top of `tests/run.sh` are the whole API:

```sh
check_status 1 "status without a daemon exits 1" "$BIN" status
check_grep '^pid *:' "status reports a pid" /tmp/capy-test-out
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
binary blob, and the images can always be rebuilt from them. `tools/capture.sh`
pins `LANG=en_US.UTF-8` so the captures do not flip language with the machine
that runs them.

Every image is generated from a capture, `help.png` included, so there is no
hand-made screenshot to forget: a change to the help text shows up as a
`docs/captures/help.txt` diff before it shows up in the image. The captures pin
`LANG=en_US.UTF-8` and strip the CLI's ANSI sequences, so the committed text is
plain and readable.
