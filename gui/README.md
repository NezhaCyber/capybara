# capybara-gui

A native macOS client for [capybara](../README.md). The daemon stays headless
and in assembly; this is a separate, small process that reads fixed-size structs
off a Unix socket and draws them.

## Build

Needs the V compiler (0.5.x) and clang. There is no Makefile in this
directory: the targets live in the repository root, next to the assembly and
C ones, so `make` has one help screen and one set of names.

```
make gui        # build/capybara-gui
make gui-mock   # build/capybara-gui-mock, -d mock
make gui-run    # build, then one mock report
make gui-test   # ABI and label tests
make gui-fmt    # v fmt -w gui/src
make gui-vet    # v vet gui/src
```

Sources live in `gui/src/`; the root Makefile points the compiler at them, and the binary lands in the same `build/` as the assembly and C ones.

## Run

```
make gui                       # build, then open the window
make gui-app                   # build/Capybara.app, double-clickable
make gui-open                  # build the bundle and open it

build/capybara-gui         # the window against /tmp/capybara.sock
build/capybara-gui --mock  # the window on generated data
build/capybara-gui --headless --once   # text report, one shot
```

Without a daemon at the socket the window still opens, on generated data, and
the header says `mock`; the toast says what it could not reach.

The window: sidebar on the left, the containers table in the middle, the
inspector under it with Logs / Inspect / Stats / Terminal tabs, and the engine
line at the bottom. Click a row to select it, `start`/`stop`/`kill` act on the
selection, arrow keys move it, the wheel scrolls, Escape quits.

## Languages and themes

English and Chinese, with the same precedence the CLI uses: `LC_ALL`, then
`LC_MESSAGES`, then `LANG`, then the device language, then English. An explicit
non-Chinese locale wins, so a Chinese Mac running with `LANG=C` stays English.
The sidebar pill switches live; `--lang en|zh` pins it.

Three themes. `auto` follows the system appearance (`AppleInterfaceStyle`,
polled every few seconds so a switch in System Settings shows up without a
restart), `light` and `dark` pin one. The sidebar pill cycles auto → light →
dark, `--theme auto|light|dark` starts on one.

```
build/capybara-gui --mock --lang zh --theme light
build/capybara-gui --mock --theme dark
```

The Logs and Terminal tabs are honest placeholders: `stream_logs` has no reply
in the binary protocol yet, and attach needs a TTY channel the stats socket
does not carry.

Environment: `CAPYBARA_SOCKET`, `CAPYBARA_POLL_MS`, `CAPYBARA_MOCK=1`.

## Wire contract

`src/ipc/protocol.v` is the authority. Every struct is `@[packed]` and every
multi-byte field is little endian, so the AArch64 side writes memory directly.

```
command      36 B   op u8, pad 3, name 32
stats header 32 B   magic u32, version u16, count u16, engine u8,
                    pad 3, cpu_permil u16, pad 2, mem_kib u64, uptime_sec u64
container   135 B   id 16, name 32, image 48, state u8, cpu_permil u16,
                    mem_kib, net_rx_kb, net_tx_kb, uptime_sec (u64 each),
                    host_port, guest_port (u16 each)
reply         8 B   code u8, pad 7
```

`get_stats` answers with the header and `count` containers. `start_app`,
`stop_app` and `kill_app` carry a container name and answer with one reply.
The sizes are asserted in `src/ipc/protocol_test.v`; a change there is a
protocol break, not a refactor.

## Status

The socket client is written against `/tmp/capybara.sock`, which the capybara
daemon does not serve yet: today it speaks the line protocol on
`~/.capybara/control.sock`. Use `--mock` until the assembly endpoint exists.
