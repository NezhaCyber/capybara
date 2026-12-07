# 与 Colima 对比

> **capybara 不是 Docker、Podman 或 Colima 的替代品，也严禁用于生产环境。** 它是一个边界明确、刻意按无状态原则设计的本地运行时宿主，专门面向在 Apple Silicon Mac 上同时运行浏览器、IDE、各类桌面应用和本地大模型（LLM）的软件工程师、QA 测试工程师和 AI 工程师，帮助他们在本地运行高负载容器而不让电脑卡死。

[Colima](https://github.com/abiosoft/colima) 是基于 Go 和 Lima 构建的成熟容器运行时管理工具，支持 macOS 与 Linux，功能完整。capybara 并不试图取代 Colima、Docker 或 Podman，而是聚焦在窄得多的本地开发与测试场景，将宿主机内存占用和中间层压缩到最低。

## 功能对比

| 功能 | Colima | capybara | 说明 |
| --- | --- | --- | --- |
| 适用范围 | 通用容器运行时管理 | 仅限本地开发 / QA / AI 测试 | 严禁用于生产环境；无状态设计，停止即清理运行状态 |
| `start` / `stop` / `status` | 支持 | 支持 | 完整的守护进程、套接字与虚拟机生命周期管理 |
| Linux 访客虚拟机 | 支持 | 支持 | 基于 `Virtualization.framework`，内置 Alpine 与 `dockerd` |
| 访客机容器运行时 | Docker、containerd、Incus | Docker | 发布版访客机包含 `dockerd` 29.10 与 `containerd` |
| `docker run` / `pull` / `build` / `compose` | 支持 | 支持 | 已用 Docker 29.10 CLI 验证，访客机经 NAT 访问镜像仓库 |
| 自动下载访客机镜像 | 支持 | 支持 | 首次 `start` 自动下载 `vmlinuz` 与 `initramfs.cpio.gz`（约 110 MiB） |
| 自动切换 Docker 上下文 | 支持 | 支持 | `start` 自动创建并激活 `capybara` 上下文（带缓存） |
| 宿主机端口转发（`localhost`） | 自动 | 不支持 | 容器端口绑定在访客机 IP 上 |
| 目录挂载配置 | 可配置 | 固定 | 仅挂载 `$HOME`（同路径）与 `~/.capybara`（`capyfs`） |
| 多实例 / 多配置文件 | 支持 | 不支持 | 单守护进程、单虚拟机 |
| 磁盘容量管理 | 支持 | 不支持 | 固定为 `~/.capybara/disk.img`（32 GiB 稀疏镜像） |
| 配置文件 / `--edit` | 支持 | 不支持 | 仅支持命令行参数（`--cpus`、`--memory`、`--kernel`、`--initrd`） |
| `ssh` 登录虚拟机 | 支持 | 不支持 | 仅提供控制套接字与日志 |
| Kubernetes | 可选 | 不支持 | |
| `nerdctl` / `incus` | 支持 | 不支持 | |
| Rosetta / x86_64 模拟 | 支持 | 不支持 | 仅支持 ARM64 访客机 |
| Intel Mac（`x86_64`） | 支持 | 不支持 | 仅支持 Apple Silicon |
| Linux 宿主机 | 支持 | 不支持 | 需要另行实现 KVM 后端 |
| GPU 加速 | 支持 | 不支持 | |

## 宿主机架构与资源占用

| 对比项 | Colima | capybara |
| --- | --- | --- |
| 宿主机技术栈 | Go 二进制 + Lima + QEMU/VZ | 单个 AArch64 汇编二进制，直接调用 `Virtualization.framework` |
| 宿主机二进制体积 | 数十 MiB（Colima + Lima） | 160 KiB（已签名）/ 142 KiB（未签名） |
| 宿主机空闲内存（`--no-vm`） | Go 运行时与管理进程堆内存 | 约 8 MiB RSS（主要为映射的 Apple 系统框架） |
| 数据路径堆分配 | Go 运行时分配 | 启动后零分配（`.bss` 静态环形缓冲区） |
| `start` 命令返回耗时 | 数秒 | 约 100 ms（访客机在后台异步启动） |

在访客机内部，两者都运行标准的 `dockerd` 与 `containerd`，因此镜像拉取、层解压和容器启动速度同样取决于访客机内核、网络与磁盘性能。

## 当前主要缺失项

capybara 的边界刻意限定在本地开发与测试——切勿用于生产环境，也不要将其视为 Docker、Podman 或 Colima 的直接替代品。如果日常工作依赖以下特性，Colima（或 Docker Desktop / Podman）会更合适：

1. 面向多项目的通用容器管理或跨重启持久化运行状态。
2. 自动将 `-p` 端口转发到宿主机 `localhost`。
3. 多虚拟机实例、自定义磁盘大小或挂载 `$HOME` 之外的目录。
4. SSH 进入虚拟机或内置 Kubernetes 集群。
5. x86_64 镜像模拟（Rosetta）、Intel Mac 或 Linux 宿主机支持。
