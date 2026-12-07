# Desktop Client

capybara ships with a native macOS desktop client in `gui/`, written in
[V](https://github.com/vlang/v) with `gg` for drawing. There is no Electron and
no web view: the window talks to the same sockets as the CLI — the control
socket `~/.capybara/control.sock` for engine state, and the Docker socket
`~/.capybara/docker.sock` for containers and images.

![capybara desktop client with the details drawer open](images/gui-light.png)

## What it does

- **Containers**: list, select, start, stop, kill and delete. CPU, memory,
  network and uptime are read live.
- **Images**: list repository, image ID, size and age; delete an image. The
  daemon refuses the delete while a container still uses it, and the error is
  surfaced in the window.
- **Details drawer**: opens when a row is clicked. `Overview` shows CPU,
  memory, RX/TX cards plus id, image, uptime and port rows; `Logs` and
  `Terminal` are secondary tabs until the daemon exposes those channels.
- **Confirmation**: container and image deletion goes through an AlertDialog
  before `DELETE /containers/{name}?force=1` or
  `DELETE /images/{id}?force=1` is sent over `~/.capybara/docker.sock`.
- **Appearance and language**: follow the macOS appearance or pin light/dark;
  the native titlebar follows the theme. English and Simplified Chinese switch
  live from the sidebar.
- **Offline mock**: without a daemon the window opens on generated fixtures and
  marks the data as `mock data`, so the UI can be exercised without a VM.

## Build and run

```sh
make gui            # build, then open the window
make gui-app        # build/Capybara.app, double-clickable
make gui-open       # build the app bundle and open it
make gui-mock       # build the -d mock binary
make gui-test       # ABI, label and mock delete tests
```

`make gui` needs V 0.5.x and clang. With no daemon at the control socket the
window opens in mock mode; start the daemon with `capybara start` for live
data. The `build-gui` CI job builds the binary and the app bundle and runs the
client tests on macOS.

## The details drawer

Selecting a row opens a details drawer on the right. The `X` button or
`Escape` closes it; the header `Details` button reopens it for the current
selection. The drawer is not modal, so the table stays interactive while it is
open. Start, stop, kill and delete live in the drawer footer and are enabled
according to the container state. The table uses the full window width when the
drawer is closed.

Images use the same drawer with size and created cards, id and tag rows, and a
Delete action.

## Appearance

The client uses shadcn/ui's zinc tokens: a 14 px Inter base with 24 px page
titles and 12 px metadata, a muted workspace behind white cards, a header band
with live counts, tinted table headers and a footer with the current summary and
update age. Inter Regular and SemiBold are embedded from `gui/assets/fonts/`
(SIL OFL, see `Inter-LICENSE.txt`); SF Mono is used for numbers and a system CJK
face for Chinese because fontstash has no fallback chain.

![capybara desktop client, dark theme](images/gui-dark.png)

The Images page uses the same table, stats and drawer:

![capybara desktop client, Images page](images/gui-images.png)

## Limits

The daemon still does not serve the fixed binary `get_stats` endpoint described
in [Building & Releasing](building.md); the window reads the engine from the
`STAT` control reply and containers/images from the Docker Engine API. Logs and
Terminal remain placeholders, as do Volumes and Runtime in the sidebar. The
[client README](https://github.com/NezhaCyber/capybara/blob/main/gui/README.md)
has the build layout and the wire contract.
