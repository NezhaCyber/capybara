# 平台支持与远程访问

capybara 宿主机守护进程目前仅支持 Apple Silicon macOS（arm64，macOS 13 及以上版本）。本页说明平台依赖边界、从其他系统通过 SSH 远程操作 Mac 宿主机的方法，以及跨平台后端所需的工作量。

## 支持矩阵

| 宿主机系统 | 虚拟化接口 | 事件循环 | 进程间通信 | 状态 |
| --- | --- | --- | --- | --- |
| macOS（arm64） | `Virtualization.framework` | `kqueue` | `AF_UNIX` | 已支持 |
| Linux（`x86_64` / `arm64`） | KVM（`/dev/kvm` ioctl） | `epoll` | `AF_UNIX` | 未实现 |
| Windows 11（`arm64` / `x64`） | WHPX | IOCP / select | 命名管道 | 未实现 |

## 为什么其他平台需要独立后端

宿主机二进制直接基于 `Virtualization.framework` 实现虚拟机监控器。支持 Linux 或 Windows 需要编写对应平台的 VMM 后端，而非重新编译现有代码：

| 子系统 | macOS（`Virtualization.framework`） | Linux（KVM） |
| --- | --- | --- |
| 创建虚拟机 | `[[VZVirtualMachine alloc] initWithConfiguration:]` | `ioctl(/dev/kvm, KVM_CREATE_VM)` |
| 映射访客内存 | 配置对象属性 | `KVM_SET_USER_MEMORY_REGION` |
| 运行 vCPU | 由框架线程托管 | `mmap` vCPU 并在 `KVM_RUN` 循环中处理退出原因 |
| virtio-vsock | `VZVirtioSocketDeviceConfiguration` | 用户态 virtio 队列实现或对接 `vhost-vsock` |
| virtio-fs | `VZVirtioFileSystemDeviceConfiguration` | `virtiofsd` 与 FUSE-over-virtio 守护进程 |
| 串口控制台 | `VZVirtioConsoleDeviceSerialPortConfiguration` | 用户态 virtio 串口设备 |

`src/vmm` 与 `src/net` 中的 macOS 后端约 3,800 行汇编代码。Linux KVM 后端或 Windows WHPX 后端都需要同等规模的独立实现。

此外，Linux 宿主机本身就可以直接在内核上原生运行 `dockerd`，并不存在 macOS 上的虚拟机封装层。同时，Linux 服务器大多运行无界面（headless）服务，没有大量桌面应用争抢内存；capybara 专为本地 MacBook 上同时开着浏览器、IDE、各类桌面应用和本地大模型（LLM）的开发与测试场景而设计，不面向服务器或生产环境部署。

## 代码模块可移植性

| 模块 | 是否可移植 | 跨平台替换方案 |
| --- | --- | --- |
| `src/sys/mem.s`、`src/net/ringbuf.s`、`src/cli/argv.s` | 是 | 无需修改 |
| `src/daemon/ipc.s` | 是 | 无需修改 |
| `src/net/kqueue_loop.s` | 否 | Linux 换为 `epoll`，Windows 换为 IOCP |
| `src/daemon/daemon.s` | 否 | Linux 使用 `fork`，Windows 使用 `CreateProcess` |
| `src/vmm/*` | 否 | 按平台实现独立虚拟化后端 |

后端接口边界定义在 [`src/common/platform.inc`](https://github.com/NezhaCyber/capybara/blob/main/src/common/platform.inc)，列出了宿主机后端需提供的九个入口点。

## 从 Linux、WSL 或 Termux 远程访问 Mac

虽然守护进程必须运行在 Mac 上，但任何具备 SSH 客户端的系统都可以远程控制 capybara 并使用其 Docker 套接字，无需在客户端安装原生二进制。

### 远程控制命令

```sh
ssh mac.local 'printf "STATUS\n" | nc -U ~/.capybara/control.sock'
```

也可以使用仓库自带的封装脚本 `packaging/capybara-remote`：

```sh
capybara-remote mac.local status
capybara-remote mac.local stop
```

### 转发 Docker 套接字

OpenSSH 6.7 及以上版本支持直接转发 Unix 域套接字：

```sh
# 在 Linux、WSL 或 Termux 客户端上执行
ssh -N -L /tmp/capybara-docker.sock:$HOME/.capybara/docker.sock mac.local &
export DOCKER_HOST=unix:///tmp/capybara-docker.sock
docker ps
```

虚拟机、代理和容器引擎仍在 Mac 上运行，远端 Docker CLI 通过 SSH 隧道与宿主机套接字通信。

## 非 macOS 系统的打包说明

由于当前二进制无法在 Linux、Windows 或 Android/Termux 上执行，项目暂不发布 `apt`、`dnf`、`pacman`、Chocolatey、winget 或 Termux 软件包。

在以下条件之一实现后，再发布对应平台包才具备实际可用性：

1. 将 CLI 拆分为可移植的远程客户端（通过 TCP 或 SSH 连接 Mac 守护进程）；或
2. 实现对应平台的原生虚拟化后端（Linux KVM 或 Windows WHPX）。

## 路线图

1. **macOS 宿主机（已实现）**：虚拟机生命周期、`dockerd` 访客机、Compose 支持、`kqueue` vsock 代理与 MCP 服务器。
2. **宿主机侧端口转发**：将容器发布端口映射到 `127.0.0.1`。
3. **基于 TCP 的远程控制传输**：支持远程 CLI 直接连接。
4. **远程客户端软件包**：提供 `apt`、Chocolatey 与 Termux 客户端包。
5. **Linux KVM 后端**与 **Windows WHPX 后端**。
