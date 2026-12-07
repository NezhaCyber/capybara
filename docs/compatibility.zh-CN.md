# 兼容性

本页记录已验证、预期可用、未测试与不支持的宿主机系统、工具链、容器组件及访客机内核格式。

## 宿主机操作系统

| 环境 | 状态 | 说明 |
| --- | --- | --- |
| macOS 26（arm64） | **已测试** | 主要 Apple Silicon 开发测试环境（`Virtualization.framework` + `kqueue`） |
| macOS 13–15（arm64） | 预期可用 | 仅调用 macOS 13 及之前引入的 API |
| Linux（`arm64` / `x86_64`） | **已测试** | 零依赖 C11 宿主机，`epoll` + `eventfd`，QEMU/KVM（自动回退 TCG）及 `--backend native` |
| Termux（Android `aarch64` / `x86_64`） | **已测试** | 零依赖 C11 宿主机，`epoll`，原生适配 `$PREFIX` / `$TMPDIR` 与 `qemu-system-aarch64-headless` |
| Windows 10 1803+ / 11（`x64` / `arm64`） | 已支持 | 零依赖 C11 宿主机，`WSAPoll` + 原生 `AF_UNIX`，支持 QEMU/WHPX 与 `--backend wsl`（WSL2） |
| macOS 11、12 | 不支持 | 缺少串口控制台配置 API |
| Intel Mac（`x86_64`） | 不支持 | macOS 后端仅面向 Apple Silicon `Virtualization.framework` |

系统版本下限由框架 API 决定：`socketDevices` 与 `initWithConfiguration:queue:` 始于 macOS 11，VirtioFS 目录共享始于 macOS 12，`VZVirtioConsoleDeviceSerialPortConfiguration` 始于 macOS 13。

## 工具链

| 工具 | 状态 | 说明 |
| --- | --- | --- |
| Xcode 命令行工具 17（macOS） | **已测试** | 提供 `clang`、`as`、`ld`、`codesign`，用于编译 macOS AArch64 汇编宿主 |
| GCC / Clang（Linux 与 Termux） | **已测试** | 编译 `src/portable/` 零依赖 C11 宿主与 MCP 服务器 |
| MinGW-w64 GCC / Clang（Windows） | 已支持 | 仅链接 `ws2_32` 与 `psapi`，产出原生 `capybara.exe` 与 `capybara-mcp.exe` |
| `ld.lld` | 可选 | 仅 `make guest` 链接访客机 ELF 二进制需要，`make guest-obj` 不依赖它 |
| Python 3 | **已测试** | 仅用于 `make site`、`make shots`、`make mcp-test`、`tests/win_test.py` 与 `tools/mkinitramfs.py` |

## 容器组件

| 组件 | 状态 | 说明 |
| --- | --- | --- |
| 通过 `docker.sock` 连接的 Docker CLI | **已测试** | Docker 29.10 客户端（API 1.57）：已验证 `version`、`ps`、`pull`、`run -p`、`rm`、`compose up -d` |
| 访客机 `dockerd` | **已测试** | 未修改的 `dockerd` 29.10.0，由 `/etc/capybara-boot.sh` 启动 |
| 访客机 `containerd` | **已测试** | 随发布版访客机镜像一同打包 |
| Docker Compose v2 | **已测试** | 已验证 `docker compose up -d`（见演示录制） |
| `docker build` / Buildx | 预期可用 | 在访客机内由 `dockerd` 执行；若 Dockerfile 使用 `$BUILDPLATFORM`，宿主机需安装 `docker-buildx` 插件 |
| Podman | 不支持 | 套接字布局不同，不在支持目标内 |

由于宿主机代理仅转发原始字节流而不解析 Docker HTTP 协议，只要与访客机 `dockerd` 兼容，其他版本的 Docker CLI 理论上均可使用。

## 访客机内核与根文件系统

| 特性 | 状态 | 说明 |
| --- | --- | --- |
| 裸 arm64 Linux `Image` | **已测试** | 发布版 `vmlinuz` 可经 `hvc0` 串口正常引导至用户态 |
| EFI-stub 内核（`MZ` 头） | **失败** | 可通过启动前魔数检查，但会被 `VZLinuxBootLoader` 以 `VZErrorDomain Code=1` 拒绝 |
| gzip 压缩内核（`1f 8b`） | 未测试 | 启动前魔数检查允许通过，但尚未实测启动 |
| 包含 `/init` 的 initramfs | **已测试** | 发布版 `initramfs.cpio.gz` 以 `guest/init.s` 作为 PID 1，随后 chroot 进入 Alpine |
| 内核 `AF_VSOCK` | **已测试** | 访客机中继监听 `2375` 端口并转发至 `/var/run/docker.sock` |
| 访客机 NAT 网络 | **已测试** | `VZNATNetworkDeviceAttachment` 配合 DHCP，镜像拉取已验证 |
| 引擎磁盘（`virtio-blk`） | **已测试** | 32 GiB 稀疏 ext4 镜像，首次启动自动格式化并挂载至 `/var/lib/docker` |
| VirtioFS 共享目录 | **已测试** | `$HOME` 按原绝对路径挂载，`~/.capybara` 以 `capyfs` 标签挂载 |
| 就绪标记文件 | **已测试** | 访客机内 `docker version` 响应后创建 `~/.capybara/engine-ready` |

## 反馈未测试环境

如果你在标注为“预期可用”或“未测试”的 macOS、芯片或 Docker 版本上运行过 capybara，欢迎提交 issue 附上环境信息，以便更新本页记录。

## 相关文档

- [平台支持与远程访问](platforms.zh-CN.md)
- [构建与发布](building.zh-CN.md)
- [测试](testing.zh-CN.md)
