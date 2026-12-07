# capybara

面向 macOS、Linux、Termux（Android）与 Windows 的轻量本地容器运行时宿主。

[![平台](https://img.shields.io/badge/platform-macOS%20%7C%20Linux%20%7C%20Termux%20%7C%20Windows-black)](docs/platforms.zh-CN.md)
[![许可证](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[English](README.md) · [简体中文](README.zh-CN.md) · [文档](docs/index.zh-CN.md)

## 简介

> **仅用于本地开发与测试——请勿用于生产环境。** capybara **不是** Docker、Podman 或 Colima 的替代品。它是一个按无状态原则设计的本地容器运行时宿主，专门用于在 MacBook 上以极低宿主机内存运行高负载容器，避免电脑卡顿或死机。

capybara 运行一台轻量 Linux 虚拟机（或桥接至本地/WSL2 引擎），并将 `dockerd` 通过本地 Unix 套接字（`~/.capybara/docker.sock`）暴露给宿主机。在 Apple Silicon macOS 上，宿主机虚拟机控制器、`kqueue` 字节流代理、命令行工具以及访客机 PID 1 init 使用 AArch64 汇编编写，仅链接 `libSystem`、`libobjc`、`Foundation` 和 `Virtualization.framework`；在 Linux、Termux（Android）与 Windows 上，零外部依赖的便携 C11 宿主机采用完全相同的静态环形缓冲区代理架构（Linux/Termux 使用 `epoll`，Windows 使用 `WSAPoll` 与原生 `AF_UNIX`），支持 QEMU/KVM、QEMU/TCG、QEMU/WHPX、WSL2 以及原生 Docker 套接字后端。

容器的镜像拉取、构建与运行仍由标准的 `dockerd` 和 `containerd` 负责。capybara 只替换宿主机侧的虚拟机管理与套接字转发层：二进制体积约 80–210 KiB，数据路径使用静态环形缓冲区，启动后不进行堆内存分配。

```text
macOS 宿主机 (arm64)                            Linux 访客机 (arm64)
+--------------------------------+              +--------------------------------+
| docker CLI / compose           |              | containerd / dockerd           |
|   |                            |              |   ^                            |
|   v                            |              |   | /var/run/docker.sock       |
| ~/.capybara/docker.sock        |              |   |                            |
|   |                            |              | 访客机 init 与中继              |
|   v                            |              |   ^                            |
| kqueue 代理  (src/net)         |=== vsock ===>|   | AF_VSOCK 2375              |
|   |                            |              |   |                            |
| VZVirtualMachine (src/vmm)     |== virtiofs =>| /mnt/host                      |
+--------------------------------+              +--------------------------------+
```

## 定位与适用范围

- **不是 Docker、Podman 或 Colima 的替代品**：capybara 并不替代 Docker（访客机内部运行的仍是标准 `dockerd`，宿主机侧依然使用 `docker` CLI），也不试图取代 Podman 或 Colima 这类功能全面的通用容器工具。
- **专为本地机器打造，严禁用于生产环境**：请**不要**在生产环境或服务器上运行 capybara。服务器上大部分任务以无界面（headless）方式运行，几乎没有大量桌面应用同时争抢资源；而在本地 MacBook 上，浏览器、IDE、多个桌面应用以及本地大模型（LLM）往往同时开启。Docker Desktop 等重型宿主机容器栈长时间运行后会消耗大量内存，容易导致 MacBook 逐渐卡顿甚至死机。
- **面向的目标用户**：**软件工程师、QA 测试工程师和 AI 工程师**——需要在本地测试和运行高负载容器，同时不想重度依赖 Docker Desktop 或高内存宿主机守护进程。capybara 在底层直接调用 macOS 原生 `Virtualization.framework`，以极低的宿主机内存占用运行容器，从根源上缓解本地多任务卡死的问题。
- **刻意设计的无状态架构**：capybara 的虚拟化与运行时层在设计上是完全无状态的——它不会追踪或维护跨重启的运行状态；一旦停止工具或重启设备，运行时和虚拟机状态就会被清空，所有运行中的工作负载都会消失。这是刻意为之：本地开发不需要残留状态在后台长期堆积并时不时拖慢电脑，停止时自动清理状态能让机器保持清爽，同时这也是严禁将其用于生产环境的根本原因。

## 演示

![capybara status、capybara start 与 docker compose up](docs/video/demo.gif)

[完整演示视频（44 秒，MP4，1.4 MB）](docs/video/demo.mp4)

## 环境要求

- **宿主机**：
  - **macOS**：Apple Silicon（`arm64`），macOS 13+（`Virtualization.framework` + `kqueue`）
  - **Linux**：`x86_64` 或 `arm64`（`epoll` + QEMU/KVM 或 `--backend native`）
  - **Termux（Android）**：`aarch64` 或 `x86_64`（`epoll` + `qemu-system-aarch64-headless`）
  - **Windows**：Windows 10 1803+ / Windows 11（`x64` 或 `arm64`，`WSAPoll` + `AF_UNIX` + QEMU/WHPX 或 `--backend wsl`）
  详见[平台支持与远程访问](docs/platforms.zh-CN.md)。
- **Docker CLI**：需要 `docker` 及 Compose v2 插件（`docker compose version`）；构建镜像需要 Buildx（`docker buildx version`）。
- **磁盘与网络**：首次执行 `capybara start` 会下载约 110 MiB 的访客机镜像，并在 `~/.capybara/disk.img` 创建 32 GiB 稀疏磁盘镜像。

## 安装

### Homebrew

```sh
brew tap NezhaCyber/tap
brew trust NezhaCyber/tap
brew install capybara
```

### 发布包安装脚本（macOS / Linux / Termux）

```sh
curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
```

### Windows（PowerShell / Scoop）

```powershell
irm https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.ps1 | iex
```

安装脚本会校验发布页的 SHA-256（macOS 下同时自动清除 `com.apple.quarantine` 属性）。Termux、Linux、Windows Scoop、手动安装与源码编译见[安装文档](docs/install.zh-CN.md)。

## 快速开始

启动守护进程和虚拟机：

```sh
capybara start
```

`capybara start` 在控制套接字就绪后即返回（约 100 ms），并自动切换到 `capybara` Docker 上下文。虚拟机在后台继续启动，首次执行 `docker` 命令时会自动等待访客机内的 `dockerd` 就绪。

```sh
docker compose up -d
capybara status
capybara stop
```

指定虚拟机的 CPU 和内存（默认 4 vCPU、4096 MiB 内存）：

```sh
capybara start --cpus 6 --memory 8192
```

检查 Docker CLI、访客机镜像、守护进程与套接字链路状态：

```sh
capybara doctor
```

完整命令行参数、端口访问、目录挂载与排错方法见[使用与命令行](docs/usage.zh-CN.md)、[Docker 与 Compose](docs/compose.zh-CN.md) 和[故障排查](docs/troubleshooting.zh-CN.md)。

## 主要特性

- **极低宿主机开销**：二进制体积约 80–210 KiB，`--no-vm` 空闲常驻内存约 1–8 MiB，数据路径使用 1 MiB `.bss` 静态环形缓冲区，无按请求分配。
- **按平台原生集成**：macOS 直接调用 `Virtualization.framework` + `kqueue`；Linux 使用 `epoll` + QEMU/KVM（或 `--backend native`）；Termux 使用 `epoll` + QEMU；Windows 使用 `WSAPoll` + `AF_UNIX` + QEMU/WHPX 或 `--backend wsl`。
- **内置 MCP 服务器**：全平台提供 `capybara-mcp`（可通过 `capybara mcp` 启动），支持 MCP 客户端通过 stdio JSON-RPC 调用 capybara。详见 [MCP 服务器](docs/mcp.zh-CN.md)。
- **桌面客户端**：原生 V/`gg` 窗口，支持容器与镜像管理、详情抽屉、删除、主题与中英文界面。详见[桌面客户端](docs/gui.zh-CN.md)。
- **中英文命令行界面**：按 `LC_ALL` / `LC_MESSAGES` / `LANG` 或系统区域自动切换英文与简体中文，面向脚本解析的字段键名保持英文。

## 编译与测试

`Makefile` 会自动识别 macOS、Linux、Termux 与 Windows（也可以通过 `PLAT=macos|linux|termux|windows` 指定）：

```sh
git clone https://github.com/NezhaCyber/capybara.git
cd capybara
make            # 打印全部目标，再从中挑一个
make all        # 编译 build/capybara 与 build/capybara-mcp
make sign       # 仅 macOS：附加 com.apple.security.virtualization 临时签名
make test       # 运行 36 项单元测试与 48 项集成测试
make mcp-test   # 运行 capybara-mcp 的 JSON-RPC 会话测试
make gui        # 打开 V 桌面客户端（需要 vlang）
make gui-test   # 客户端的 ABI、标签与 mock 删除测试
```

访客机镜像制作、CI 配置与性能测量见[构建与发布](docs/building.zh-CN.md)和[测试](docs/testing.zh-CN.md)。

### 桌面客户端

`gui/` 里的客户端是原生 macOS 窗口，用 **V** 编写（<https://github.com/vlang/v>），绘制用 `gg`。没有 Electron，也没有 web view。它可以列出容器与镜像、选中后打开详情抽屉，并支持启动、停止、结束或删除容器以及删除镜像；窗口跟随 macOS 外观，支持中英文切换。

![已打开详情抽屉的 capybara 桌面客户端](docs/images/gui-light.png)

它有自己的图标（`gui/assets/logo.png`）：橙底白色的水豚，由 `tools/gen_gui_logo.py` 生成，打包进 `build/Capybara.app` 的 `.icns`。详见[桌面客户端文档](docs/gui.zh-CN.md)与[客户端说明](gui/README.zh-CN.md)。

## 文档

可直接阅读以下 Markdown 文档，或打开生成的静态站点 [docs/zh/index.html](docs/zh/index.html)。

### 开始使用
- [安装](docs/install.zh-CN.md)：Homebrew、发布包、源码编译、签名与卸载
- [使用与命令行](docs/usage.zh-CN.md)：子命令、启动参数、资源配置、Docker 上下文、日志与 SSH 远程访问
- [Docker 与 Compose](docs/compose.zh-CN.md)：首次初始化、引擎等待机制、端口访问与目录共享
- [故障排查](docs/troubleshooting.zh-CN.md)：`capybara doctor`、Buildx 配置、构建 OOM、超时与日志排查
- [桌面客户端](docs/gui.zh-CN.md)：原生 V 窗口、容器与镜像、详情抽屉、删除操作、主题与语言

### 背景与对比
- [设计动机](docs/why.zh-CN.md)：仅限本地开发的定位、无状态设计与宿主机/访客机开销分析
- [平台支持与远程访问](docs/platforms.zh-CN.md)：macOS 宿主机限制、SSH 远程控制与路线图
- [兼容性](docs/compatibility.zh-CN.md)：已测 macOS 版本、Docker 版本与内核要求
- [与 Colima 对比](docs/comparison.zh-CN.md)：定位差异、功能清单与宿主机开销对比

### 技术参考
- [架构](docs/architecture.zh-CN.md)：进程模型、kqueue 代理、环形缓冲区与连接状态机
- [协议](docs/protocol.zh-CN.md)：控制套接字协议、数据套接字转发与访客机内核参数
- [MCP 服务器](docs/mcp.zh-CN.md)：工具、提示模板、资源与 stdio 通信格式
- [构建与发布](docs/building.zh-CN.md)：工具链、授权签名、initramfs 构建、CI 与发版流程
- [测试](docs/testing.zh-CN.md)：单元测试、集成测试、代理自检与 MCP 测试
- [性能数据](docs/benchmarks.zh-CN.md)：`make qa` 实测数据与测量范围
- [ARM64 ABI 笔记](docs/abi-notes.zh-CN.md)：Darwin AArch64 与 Linux 访客机汇编细节

### 项目
- [贡献指南](CONTRIBUTING.zh-CN.md) · [支持](SUPPORT.zh-CN.md) · [安全策略](SECURITY.zh-CN.md) · [行为准则](CODE_OF_CONDUCT.zh-CN.md)

## 许可证

MIT，详见 [LICENSE](LICENSE)。
