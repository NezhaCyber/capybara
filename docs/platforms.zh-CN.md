# 平台支持与远程访问

capybara 现已原生支持 **macOS（Apple Silicon）**、**Linux（`x86_64` / `arm64`）**、**Termux（Android `aarch64` / `x86_64`）** 以及 **Windows 10/11（`x64` / `arm64`）**。各平台提供完全一致的命令行界面、控制协议（`control.sock`）、Docker 数据套接字（`docker.sock`）、1 MiB 静态 `.bss` 环形缓冲区代理以及 `capybara-mcp` JSON-RPC 服务器。

## 支持矩阵

| 宿主机系统 | 实现方式 | 虚拟化 / 运行时后端 | 事件循环 | 进程间通信 | 状态 |
| --- | --- | --- | --- | --- | --- |
| macOS（`arm64`，13+） | AArch64 汇编（`src/`） | `Virtualization.framework`（`AF_VSOCK` + `virtiofs`） | `kqueue` | `AF_UNIX` | 已支持 |
| Linux（`x86_64` / `arm64`） | 零依赖 C11（`src/portable/`） | QEMU + KVM（`/dev/kvm`，自动回退 TCG，`vhost-vsock` / TCP，`virtio-9p`）或 `--backend native` | `epoll` + `eventfd` | `AF_UNIX` | 已支持 |
| Termux（Android `aarch64` / `x86_64`） | 零依赖 C11（`src/portable/`） | QEMU（`qemu-system-aarch64-headless`，TCG 或可用时自动启用 KVM，`virtio-9p`） | `epoll` + `eventfd` | `AF_UNIX` | 已支持 |
| Windows 10 1803+ / 11（`x64` / `arm64`） | 零依赖 C11（`src/portable/`） | QEMU + WHPX（`-accel whpx`，自动回退 TCG）或 `--backend wsl`（WSL2） | `WSAPoll` | 原生 `AF_UNIX` | 已支持 |

## 各平台后端说明

### macOS（Apple Silicon）

macOS 后端保持纯 AArch64 汇编实现（`src/vmm/`、`src/net/kqueue_loop.s`、`src/daemon/`），通过 `objc_msgSend` 和静态 Objective-C block 直接驱动 `Virtualization.framework`，不依赖 QEMU。

### Linux（`x86_64` / `arm64`）

- **默认模式（`--backend auto` / `--backend qemu`）**：通过 `qemu-system-x86_64` 或 `qemu-system-aarch64` 启动 Linux 访客机；当 `/dev/kvm` 可读写时自动启用 `-enable-kvm -cpu host`，否则自动回退至 TCG（`-accel tcg -cpu max`）。数据通道优先使用 `vhost-vsock-pci`，否则自动通过本机回环 TCP 端口转发；目录共享使用 `virtio-9p`，无需 root 或额外运行 `virtiofsd`。
- **原生套接字直连（`--backend native`）**：将 capybara 零分配环形缓冲区代理直接对接到本机或 rootless `dockerd` 套接字（`$CAPYBARA_NATIVE_SOCKET`、`$XDG_RUNTIME_DIR/docker.sock` 或 `/var/run/docker.sock`），无需启动嵌套虚拟机。

### Termux（Android）

- 自动识别 Android/Termux 环境（`__ANDROID__`、`$TERMUX_VERSION` 或包含 `com.termux` 的 `$PREFIX`）。
- 状态目录位于 `$HOME/.capybara`，临时目录自动遵守 `$TMPDIR` / `$PREFIX/tmp`，不硬编码 `/tmp` 或 `/usr/bin/curl`。
- 通过 `qemu-system-aarch64`（`pkg install qemu-system-aarch64-headless`）+ `virtio-9p` 共享目录 + 用户态网络启动访客机，全程无需 root。
- `capybara doctor` 会检查 Termux 依赖并直接给出 `pkg install` 修复命令。

### Windows（10 1803+ / 11）

- 编译为原生 `capybara.exe` 与 `capybara-mcp.exe`，使用 Winsock2 原生 `AF_UNIX` 套接字（可直接配合 `docker --host unix://...`）、`WSAPoll`、`CreateProcessA` 后台守护进程、`GetProcessMemoryInfo` 内存统计以及 `GetUserDefaultUILanguage` 自动中英文切换。
- **QEMU + WHPX（`--backend qemu`）**：检测到 `WinHvPlatform.dll` 时自动启用 Windows Hypervisor Platform（`-accel whpx,kernel-irqchip=off`），否则回退至 TCG。
- **WSL2（`--backend wsl`，或在未安装 QEMU 且存在 `wsl.exe` 时自动选择）**：将 `%USERPROFILE%\.capybara\docker.sock` 桥接到 WSL2 内的 `dockerd`。

## 模块架构对照

| 模块层级 | macOS（`arm64`） | Linux / Termux | Windows |
| --- | --- | --- | --- |
| 内存与环形缓冲区 | `src/sys/mem.s`、`src/net/ringbuf.s` | `src/portable/mem.c`、`src/portable/ringbuf.c` | `src/portable/mem.c`、`src/portable/ringbuf.c` |
| 事件循环 | `src/net/kqueue_loop.s` | `src/portable/event_epoll.c` | `src/portable/event_win.c` |
| 守护进程与套接字 | `src/daemon/daemon.s`、`src/daemon/spawn.s` | `src/portable/daemon_posix.c` | `src/portable/daemon_win.c` |
| 虚拟化 / 运行时 | `src/vmm/vz_vm.s`、`src/vmm/objc.s` | `src/portable/vmm_posix.c` | `src/portable/vmm_win.c` |
| MCP 服务器 | `src/mcp/*.s` | `src/portable/mcp_main.c`、`mcp_text.c` | `src/portable/mcp_main.c`、`mcp_text.c` |

后端边界定义在 [`src/common/platform.inc`](https://github.com/NezhaCyber/capybara/blob/main/src/common/platform.inc) 与 [`src/portable/capy.h`](https://github.com/NezhaCyber/capybara/blob/main/src/portable/capy.h)。

## 通过 SSH 远程控制宿主机

仍可通过 SSH 远程控制另一台机器上的 capybara 守护进程：

```sh
capybara-remote mac.local status
capybara-remote mac.local stop
```

或者使用 OpenSSH 6.7+ 转发 Docker 套接字：

```sh
ssh -N -L /tmp/capybara-docker.sock:$HOME/.capybara/docker.sock mac.local &
export DOCKER_HOST=unix:///tmp/capybara-docker.sock
docker ps
```

## 打包与分发

- **macOS**：Homebrew（`NezhaCyber/tap`）、`packaging/install.sh`、发布包。
- **Linux**：`packaging/install.sh`、发布包（`linux-amd64`、`linux-arm64`）、源码编译（`make host`）。
- **Termux**：`packaging/install.sh`（自动安装至 `$PREFIX/bin`）、Termux 构建配方（`packaging/termux/build.sh`）、源码编译（`make host`）。
- **Windows**：PowerShell 安装脚本（`packaging/install.ps1`）、Scoop 清单（`packaging/windows/capybara.json`）、发布 zip 包（`windows-amd64`）、源码编译（`make PLAT=windows`）。
