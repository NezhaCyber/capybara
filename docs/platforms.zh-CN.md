# 平台支持

capybara 只跑在 Apple Silicon 的 macOS 上。这一页解释两件事：为什么这是一个“后端”
问题而不是“打包”问题，以及每多支持一个平台，实际要付出的代价有多大。

## 支持矩阵

| 宿主机 | 虚拟化接口 | 事件循环 | Unix 套接字 | 状态 |
| --- | --- | --- | --- | --- |
| macOS arm64 | Virtualization.framework | kqueue | `AF_UNIX` | **已发布** |
| Linux x86_64 / arm64 | KVM（`/dev/kvm` ioctl） | epoll | `AF_UNIX` | 未实现 |
| Windows 11 arm64 / x64 | WHPX | IOCP 或 select | 命名管道 | 未实现 |

## 为什么 Linux 版不是重新编译一下就行

这个项目的宿主机那一半，本质上就是一个虚拟机监控器。在 macOS 上，整套虚拟化能力是
一个用消息调用的框架；到了 Linux 上，就变成一套得自己实现的 ioctl 协议：

| 要做的事 | macOS | Linux |
| --- | --- | --- |
| 创建虚拟机 | `[[VZVirtualMachine alloc] initWithConfiguration:]` | `ioctl(/dev/kvm, KVM_CREATE_VM)` |
| 映射访客机内存 | 配置对象上的一个属性 | `KVM_SET_USER_MEMORY_REGION` |
| 跑 vcpu | 框架自己的线程 | `mmap` vcpu，再循环 `ioctl(KVM_RUN)`，逐个解码退出原因 |
| virtio-vsock | `VZVirtioSocketDeviceConfiguration` | 自己实现一个 virtio 设备（队列对、描述符），或者接 `vhost-vsock` |
| virtio-fs | `VZVirtioFileSystemDeviceConfiguration` | `virtiofsd`、virtio 上的 FUSE 协议，再加一个守护进程 |
| 访客机串口 | `VZVirtioConsoleDeviceSerialPortConfiguration` | 又是一个要自己实现的 virtio 设备 |

右边那一列，这个仓库还一行都没写。macOS 后端大约是 3,800 行汇编，分布在 `src/vmm` 和
`src/net` 两个目录里；KVM 后端是同样规模的一份工作量，不是重新编译一次就能得到的东西。

Windows 是同一件事的另一个版本：WHPX 和 Hyper-V 取代 KVM，再加上一套完全不同的进程、
套接字和控制台模型。

> 还有一个理由，说明 Linux 上根本不该有人需要它：Linux 本来就原生支持 Linux 容器。
> 这个项目存在的意义是砍掉那层封装，也就是虚拟机、管理进程和套接字转发，而这层东西
> 在 Linux 上根本不存在。在 Linux 上做一个守护进程，是在和直接跑在裸内核上的
> `dockerd` 竞争，而后者比任何虚拟机都快。

## 现在哪些代码可以移植

| 模块 | 可移植 | 换成什么 |
| --- | --- | --- |
| `src/sys/mem.s`、`src/net/ringbuf.s`、`src/cli/argv.s` | 是 | 不用改 |
| `src/daemon/ipc.s`（控制协议） | 是 | 不用改 |
| `src/net/kqueue_loop.s` | 否 | Linux 用 epoll，Windows 用 IOCP |
| `src/daemon/daemon.s` | 否 | Linux 用 `fork`，Windows 用 `CreateProcess` |
| `src/vmm/*` | 否 | 每个平台一份新后端 |

这条接缝已经写进代码了：
[`src/common/platform.inc`](https://github.com/NezhaCyber/capybara/blob/main/src/common/platform.inc)，
里面列出了后端必须提供的九个入口。

## 通往 `apt` 和 `choco` 的现实路径

包管理器只能安装真正能跑起来的东西。所以在一个完整移植完成之前，真正有意义的产物
只有两个：

1. **一个客户端。** 把 CLI 拆成一个可移植的二进制，通过 TCP 或 SSH 跟跑在 Mac 上的
   守护进程对话。控制协议每条连接只有一行文本，所以客户端可以做得很小：几十 KiB，
   没有虚拟机监控器，也没有访客机。这样 `apt`、`choco` 和 Termux 才有真东西可装：
   `capybara status --remote mac.local`，就能知道 Mac 上的容器在干什么。
2. **一个 KVM 后端。** 这才是真正的移植，也是一个大得多的项目。

客户端还缺两样目前不存在的东西：一是守护进程里的网络传输层（今天它只监听 Unix
套接字），二是一层系统调用封装，因为这套代码调用的是 `libSystem`，而 Linux 构建需要
把同名符号映射到 `svc #0`。

## 从另一台机器驱动一台 Mac

虚拟机监控器必须在 Mac 上，但**客户端**不必。这就是今天在 Linux、WSL、Termux 或者
第二台 Mac 上就能用它的原因，而且不需要为这些平台编译任何二进制。

控制面就是通过 Unix 套接字传的一行文本，而 ssh 可以原样把这一行带过去：

```
ssh mac.local 'printf "STATUS\n" | nc -U ~/.capybara/control.sock'
```

`packaging/capybara-remote` 只是把它包了一层：

```
capybara-remote mac.local status
capybara-remote mac.local stop
```

如果你要的是容器套接字而不是控制面，那就转发 Unix 套接字。OpenSSH 6.7 之后已经支持
直接转发 Unix 套接字：

```
# 在 Linux / WSL / Termux 那台机器上
ssh -N -L /tmp/capybara-docker.sock:$HOME/.capybara/docker.sock mac.local &
export DOCKER_HOST=unix:///tmp/capybara-docker.sock
docker ps
```

Docker CLI 完全没改，它仍然在跟一个 Unix 套接字说话，字节经 ssh 送到 Mac 上的代理。
过了这一跳之后，走的路径和本地客户端完全相同。

但它给不了你本机上的容器引擎：虚拟机、代理和守护进程都留在 Mac 上。这是设计，不是
需要想办法绕开的限制。

## 将来的 Linux 包里会有什么

```
/usr/bin/capybara           客户端（或者 KVM 后端完成之后的守护进程）
/lib/systemd/system/capybara.service
/usr/share/doc/capybara/    这份文档
```

Windows 同理：一个给 Chocolatey 用的 `.nuspec`、一个把二进制放进 `ProgramData` 的
安装脚本，以及一个服务注册。

这两样现在都还不存在。现在做出来，等于发一个“装完跑不起来”的安装包，那比不发更糟。

## 路线

1. macOS —— **已完成**：访客机能启动，dockerd 能跑，compose 能用，代理扛得住
   Docker 流量
2. 宿主机侧的端口转发，让发布端口在 `localhost` 上可用
3. 基于 TCP 的远程控制协议
4. 客户端包：`apt`、`choco`、Termux
5. Linux 的 KVM 后端
6. Windows 的 WHPX 后端

其中第 2 步和第 3 步才是要紧的，而第 3 步小到可以当作下一件该做的事。

## 我们不会做的事

发布一个 `apt` 或 `choco` 包，装完之后第一次运行就失败。如果 `brew install capybara`
能用，而 `apt install capybara` 明确拒绝并给出原因，这一对结果才是诚实的。
