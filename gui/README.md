# capybara-gui

A native macOS client for [capybara](../README.md). The daemon stays headless
and in assembly; this is a separate, small process that reads fixed-size structs
off a Unix socket and draws them.

## Build

Needs the V compiler (0.5.x) and clang. `make` on its own prints the targets:

```
$ make
capybara-gui · make
──────────────────────────────────────────────────

usage  make <target>

  build        build/capybara-gui, production, arm64
  mock         build/capybara-gui-mock with -d mock
  ...
```

```
make build      # build/capybara-gui
make mock       # build/capybara-gui-mock, -d mock
make run        # one mock report, no socket needed
make test       # ABI and label tests
make vet        # v vet src
```

Sources live in `src/`, so the compiler is pointed at that directory: `v -o
build/capybara-gui src`.

## Run

```
capybara-gui --mock --once          # generated data, one report
capybara-gui --once                 # read the daemon once
capybara-gui --poll 500             # keep printing, twice a second
capybara-gui --socket /tmp/x.sock   # somewhere else
```

`--once` and the plain loop are the current headless front end; the window and
the menu bar tray replace it. Until then this mode is how the IPC layer is
exercised without a GUI.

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
