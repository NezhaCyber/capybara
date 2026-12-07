# capybara

基于 AArch64 汇编的 macOS（Apple Silicon）容器运行时宿主。

[![平台](https://img.shields.io/badge/platform-macOS%20arm64-black)](docs/platforms.zh-CN.md)
[![许可证](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[English](README.md) · [简体中文](README.zh-CN.md) · [文档](docs/index.zh-CN.md)

## 简介

capybara 通过 `Virtualization.framework` 运行一台轻量 Linux arm64 虚拟机，并将虚拟机内部的 `dockerd` 通过本地 Unix 套接字（`~/.capybara/docker.sock`）暴露给 macOS 宿主机。宿主机端的虚拟机控制器、`kqueue` 字节流代理、命令行工具以及虚拟机内的 PID 1 init 均使用 AArch64 汇编编写，仅链接 `libSystem`、`libobjc`、`Foundation` 和 `Virtualization.framework`。

容器的镜像拉取、构建与运行仍由虚拟机内标准的 `dockerd` 和 `containerd` 负责。capybara 只替换宿主机侧的虚拟机管理与套接字转发层：已签名二进制体积约 137 KiB，数据路径使用静态环形缓冲区，启动后不进行堆内存分配。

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

## 演示

![capybara status、capybara start 与 docker compose up](docs/video/demo.gif)

[完整演示视频（44 秒，MP4，1.4 MB）](docs/video/demo.mp4)

## 环境要求

- **宿主机**：Apple Silicon Mac，macOS 13 或更新版本。（不支持 Linux 和 Windows 宿主机；通过 SSH 远程连接 Mac 请见[平台支持与远程访问](docs/platforms.zh-CN.md)。）
- **Docker CLI**：需要 `docker` 及 Compose v2 插件（`docker compose version`）；构建镜像需要 Buildx（`docker buildx version`）。
- **磁盘与网络**：首次执行 `capybara start` 会下载约 110 MiB 的访客机镜像，并在 `~/.capybara/disk.img` 创建 32 GiB 稀疏磁盘镜像。

## 安装

### Homebrew

```sh
brew tap NezhaCyber/tap
brew trust NezhaCyber/tap
brew install capybara
```

### 发布包安装脚本

```sh
curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
```

脚本会校验发布页的 SHA-256，并在安装后清除临时签名二进制上的 `com.apple.quarantine` 属性。手动安装、源码编译以及 Gatekeeper 说明见[安装文档](docs/install.zh-CN.md)。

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

- **极低宿主机开销**：已签名二进制 137 KiB，`--no-vm` 空闲常驻内存约 8 MiB，数据路径使用 `.bss` 静态环形缓冲区，无按请求分配。
- **直接调用 Virtualization.framework**：通过 `objc_msgSend` 与静态全局 Objective-C block 直接驱动虚拟化层，不依赖 QEMU 或 Lima。
- **内置 MCP 服务器**：提供 `capybara-mcp`（可通过 `capybara mcp` 启动），支持 MCP 客户端通过 stdio JSON-RPC 调用 capybara。详见 [MCP 服务器](docs/mcp.zh-CN.md)。
- **中英文命令行界面**：按 `LC_ALL` / `LC_MESSAGES` / `LANG` 或 macOS 系统区域自动切换英文与简体中文，面向脚本解析的字段键名保持英文。

## 编译与测试

编译需要 Apple Silicon 上的 Xcode 命令行工具：

```sh
git clone https://github.com/NezhaCyber/capybara.git
cd capybara
make            # 编译 build/capybara 与 build/capybara-mcp
make sign       # 附加 com.apple.security.virtualization 临时签名
make test       # 运行 36 项单元测试与 48 项集成测试
make mcp-test   # 运行 capybara-mcp 的 JSON-RPC 会话测试
```

访客机镜像制作、CI 配置与性能测量见[构建与发布](docs/building.zh-CN.md)和[测试](docs/testing.zh-CN.md)。

## 文档

可直接阅读以下 Markdown 文档，或打开生成的静态站点 [docs/zh/index.html](docs/zh/index.html)。

### 开始使用
- [安装](docs/install.zh-CN.md)：Homebrew、发布包、源码编译、签名与卸载
- [使用与命令行](docs/usage.zh-CN.md)：子命令、启动参数、资源配置、Docker 上下文、日志与 SSH 远程访问
- [Docker 与 Compose](docs/compose.zh-CN.md)：首次初始化、引擎等待机制、端口访问与目录共享
- [故障排查](docs/troubleshooting.zh-CN.md)：`capybara doctor`、Buildx 配置、构建 OOM、超时与日志排查

### 背景与对比
- [设计动机](docs/why.zh-CN.md)：设计目标与边界说明
- [平台支持与远程访问](docs/platforms.zh-CN.md)：macOS 宿主机限制、SSH 远程控制与路线图
- [兼容性](docs/compatibility.zh-CN.md)：已测 macOS 版本、Docker 版本与内核要求
- [与 Colima 对比](docs/comparison.zh-CN.md)：功能清单与架构差异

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
