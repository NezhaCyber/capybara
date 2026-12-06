<div align="center">

<h1>capybara</h1>

<p><b>想象一下 Docker 守护进程，但用汇编写。</b><br>
没有 Go 运行时。没有垃圾回收。没有包装进程。<br>
从 <code>docker ps</code> 到访客机里的 <code>containerd</code>，中间不到 140 KiB 的 AArch64。</p>

<p>
  <img src="https://img.shields.io/badge/%E5%AE%BF%E4%B8%BB-macOS%20arm64-000000?style=for-the-badge&logo=apple&logoColor=white" alt="宿主平台">
  <img src="https://img.shields.io/badge/%E5%AE%A2%E6%88%B7%E7%AB%AF-%E4%BB%BB%E6%84%8F%E7%B3%BB%E7%BB%9F%EF%BC%88ssh%EF%BC%89-2ea44f?style=for-the-badge&logo=openssh&logoColor=white" alt="客户端平台">
  <img src="https://img.shields.io/badge/%E8%AF%AD%E8%A8%80-ARM64%20%E6%B1%87%E7%BC%96-ff6600?style=for-the-badge" alt="语言">
  <img src="https://img.shields.io/badge/%E4%BA%A7%E7%89%A9-137%20KiB-2ea44f?style=for-the-badge" alt="体积">
  <img src="https://img.shields.io/badge/%E6%A3%80%E6%9F%A5-84%20%E9%A1%B9%E9%80%9A%E8%BF%87-2ea44f?style=for-the-badge" alt="测试">
  <img src="https://img.shields.io/badge/%E8%BF%90%E8%A1%8C%E6%97%B6-%E6%97%A0-critical?style=for-the-badge" alt="运行时">
  <a href="https://github.com/NezhaCyber/capybara/blob/main/LICENSE"><img src="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF%E8%AF%81-MIT-blue?style=for-the-badge" alt="许可证"></a>
</p>

<p>
  <a href="README.md">English</a> · <a href="README.zh-CN.md">简体中文</a> ·
  <a href="docs/zh/index.html">文档</a>
</p>

</div>

![capybara 在终端里的帮助输出](docs/images/help.png)

## 🎬 演示

`capybara start` 约 100 ms 就返回；访客机在后台继续启动，第一条 docker 命令会等
引擎就绪，而不是直接报 EOF —— 然后项目就起来了。

![capybara status、capybara start，然后 docker compose up](docs/video/demo.gif)

[完整演示，44 秒（MP4，1.4 MB）](docs/video/demo.mp4)

## 🔥 这是什么

一个跑在 Apple Silicon macOS 上的容器运行时宿主。Docker CLI 连接
`$HOME/.capybara/docker.sock`，套接字背后是 Virtualization.framework 的 VMM
控制器、kqueue 字节流代理，以及 Linux 访客机的 init，全部用 AArch64 汇编写成，
只链接 `libSystem`、`libobjc` 和 `Virtualization.framework`。

```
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

## 🎯 为什么要做它

> 守护进程，比它要跑的东西还重。

macOS 上的 Docker 是一台虚拟机、一套 Linux 用户态、一个 Go 守护进程、一个垃圾
回收器，外加每个容器一个管理进程。一天两次还行；本地跑模型、跑长期项目就不是
一天两次了 —— 镜像、镜像层、构建缓存越攒越多，负责管道的那部分内存跟着一起涨。
最能说明问题的是：大家给的标准答案是"重启一下虚拟机"。

守护进程更小，容器还是那些容器：

* **没有需要预热的运行时** —— 没有 GC 停顿，没有只涨不落的堆
* **没有包装层** —— 一个进程、一个 kqueue、一张连接表
* **启动之后不再分配** —— 每条连接两个固定环形缓冲区，从 1 MiB 静态池里切出来
* **重启是免费的** —— 137 KiB、无状态

不声称的：它不会让 `dockerd` 解压镜像层更快，也不会让访客机内核更快。那些仍然是
瓶颈。变便宜的是它们周围的一切 —— 启动、控制面，以及每条 `docker` 命令都要经过的
那段套接字路径。

[docs/why.zh-CN.md](docs/why.zh-CN.md)

## ⚡ 快在哪里

| 机制 | 换来什么 |
| --- | --- |
| 直接 `objc_msgSend` 调用 `Virtualization.framework` | 命令行到虚拟化层之间没有桥接层、没有 C++ 中间层 |
| 手写 Objective-C block 字面量 | 完成回调没有捕获上下文，也不碰堆 |
| 一个 kqueue，读事件电平触发、写事件边沿触发 | 环形缓冲区满了就停掉读侧，而不是让循环空转 |
| 直接在环的连续区间上 `read`/`write` | 一次系统调用进、一次出，热路径没有 `memcpy` |
| 每个槽位 16 位代数 | 被回收的连接不会收到过期的旧事件 |
| 所有缓冲区静态放在 `.bss` | 启动后零分配，也就没有每次请求的分配器开销 |

完整说明：[docs/architecture.zh-CN.md](docs/architecture.zh-CN.md)。

## 📦 安装

```sh
brew tap NezhaCyber/tap
brew trust NezhaCyber/tap      # 第三方 tap，Homebrew 要求先信任
brew install capybara
```

或者一行搞定，它会自动 tap：

```sh
brew install NezhaCyber/tap/capybara
```

单独敲 `brew install capybara` 是不行的：homebrew-core 里没有这个 formula，
必须先 tap 过，Homebrew 才知道这个名字。三条路 —— Homebrew、发布包、源码编译
—— 都写在 [docs/install.zh-CN.md](docs/install.zh-CN.md)。

```sh
# 或者直接从发布页安装
curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
```

安装脚本会先校验发布页上的 SHA-256，通过了才动手，然后清掉临时签名二进制必须
清掉的隔离属性。

> **平台。** 需要 Apple Silicon、macOS 13 以上。宿主这一半依赖
> Virtualization.framework，别处没有这个框架。Termux、Linux、Windows 都不支持
> —— [docs/platforms.zh-CN.md](docs/platforms.zh-CN.md) 写清楚了移植一个平台到底
> 要多少工作量，以及为什么今天发一个 `apt` 包等于骗人。

## ✅ 环境要求

| | |
| --- | --- |
| 宿主 | Apple Silicon，macOS 13 或更新 |
| Docker CLI | 带 Compose v2 插件，`docker compose version` 有输出 |
| Docker Buildx | `docker compose build` 要用，`docker buildx version` 有输出 |
| 访客机镜像 | 约 110 MiB，首次 `capybara start` 时下载一次 |
| 引擎磁盘 | 32 GiB，位于 `~/.capybara/disk.img`，首次启动时创建 |

`capybara doctor` 会逐项检查整条链路，缺什么就把安装命令印在旁边：

```
$ capybara doctor
capybara · doctor
──────────────────────────────
✔ docker CLI
✔ docker compose plugin
✔ guest image
✔ daemon
✔ docker endpoint (docker version over the capybara socket)
✔ docker context 'capybara'
```

如果 `docker buildx version` 报错，装好插件并链到 Docker CLI 会去找的位置：

```sh
brew install docker-buildx
mkdir -p ~/.docker/cli-plugins
ln -sfn "$(brew --prefix)/opt/docker-buildx/bin/docker-buildx" \
        ~/.docker/cli-plugins/docker-buildx
docker buildx version
```

没有它，Compose 会退回 classic builder，用到 `$BUILDPLATFORM` 的 Dockerfile 就会报
`failed to parse platform : "" is an invalid OS component`。

## 🚀 快速开始

```sh
capybara start
```

不需要任何参数。第一次运行会从发布页下载访客机镜像、启动它、并把代理拉起来：

```
$ capybara start
capybara · start
──────────────────────────────
✔ 已启动，pid 34649
✔ docker 上下文：capybara
· 访客机正在后台启动，docker 命令会等引擎就绪（首次启动会准备磁盘）
· 日志：/Users/you/.capybara/capybara.log
```

访客机把日志写进 `$HOME/.capybara/capybara.log`。它的 init 就是虚拟机里的 PID 1：

```
[guest] INFO :: starting
[guest] INFO :: vsock and net modules loaded
[guest] INFO :: mounts done
[guest] INFO :: listening on vsock 2375
```

它从 `/mods` 里加载 vsock、virtio-net，以及后者依赖的 failover，然后 chroot 进
Alpine 根文件系统，把启动交给 `/etc/capybara-boot.sh`。宿主机这边挂的是
`VZNATNetworkDeviceAttachment`，所以发行版里的 DHCP 客户端能拿到地址 —— 控制台上
是 `[guest] INFO :: guest network 192.168.64.11/24` —— `apk` 也连得上镜像站。
拉镜像要的就是这条出口。

内核起来之后，引擎还要一会儿才就绪。这时 `start` 早就返回了，于是第一条 docker
命令会等它 —— 上面演示里那段等待就是这件事 —— 之后 `docker compose up -d` 就把
项目跑起来。

`--kernel` 和 `--initrd` 仍然保留，用于指定自己的镜像。

`--no-vm` 会把守护进程和两个套接字都拉起来，只是不启动访客机。测试套件就是用它
来跑控制面的，这样不用下载镜像：

```sh
capybara start --no-vm
capybara status
capybara ps
capybara stop
```

### 给访客机分配资源

访客机默认 4 vCPU、4096 MiB，都在 `start` 时定：

```sh
capybara start --cpus 6 --memory 8192
```

`--memory` 的单位是 **MiB**，不是 GiB：8 GiB 要写 `8192`。`--memory 8` 会被忽略，
`--cpus` 超出 1–32 也一样。改配置之前先 `capybara stop`：守护进程已经在跑时，
`start` 只会提示它已在运行，新参数不会生效。磁盘没有参数可调：引擎盘固定 32 GiB，
路径是 `~/.capybara/disk.img`。

### 日志、状态与停止

```sh
tail -f ~/.capybara/capybara.log   # 宿主日志和访客机控制台，同一个文件
capybara status                    # 状态、pid、cpu、内存
capybara stop                      # 让访客机关机
capybara doctor                    # 从 CLI 到引擎逐项检查
```

`stop` 之后 Docker context 仍然停在 `capybara`：后面的 `docker` 命令会因为找不到
套接字而报错，而不是悄悄连到别的守护进程。交回去用 `docker context use default`。

### 一次完整会话

```sh
capybara start --cpus 4 --memory 8192
docker context ls                  # 当前应选中 capybara
docker compose up -d --build
docker compose logs -f
```

`start` 之后的第一条 `docker` 命令会等访客机引擎就绪，这是正常的；等待、端口和
其余细节见 [Dockerfile 与 compose（英文）](docs/compose.md)。

## 🌏 多语言

命令行跟随设备语言：优先 `LC_ALL`、`LC_MESSAGES`、`LANG`，没设就用 macOS 的区域设置，
再没有就英文。中文区域显示中文；如果显式设了非中文的区域（例如 `LANG=C`），就按英文走，
不会因为机器是中文就把英文覆盖掉。

```
$ LANG=en_US.UTF-8 capybara help
capybara -- Linux containers on a lightweight arm64 VM
```

`status`、`ps` 和 `stat` 的键名保持英文：那是给脚本解析的接口，`state` 不该因为笔记本
是中文就变样。值统一渲染成对齐的 `标签 : 值` 表格。

## 🧱 代码结构

```
src/cli/        命令分发、参数解析、控制套接字客户端
src/daemon/     fork/setsid、pid 文件、信号、事件循环、控制协议
src/vmm/        objc 运行时胶水、VZVirtualMachineConfiguration、block 字面量
src/net/        kqueue 原语、环形缓冲区、连接表、数据泵
src/sys/        mem/str、日志、路径、可变参数 libc 封装
src/common/     结构体偏移与常量
guest/init.s    Linux arm64 PID 1：模块、挂载、chroot、vsock 中继
docs/           markdown 源文件与生成的站点
packaging/      安装脚本与 Homebrew formula
tools/          站点生成器、终端录制与图片渲染
```

## 🧪 测试

```
make test
```

84 项检查，两层：

| 层次 | 数量 | 覆盖什么 |
| --- | --- | --- |
| `tests/unit.c` | 36 | 基础函数，直接链接真实目标文件：0–100 每种长度的 `memcpy`、`strlcpy` 截断、`utoa` 与 `snprintf` 对拍、环形缓冲区的回绕与区间截断 |
| `tests/run.sh` | 48 | 二进制本身：命令行、控制面、守护进程生命周期、套接字清理，以及 `capybara selftest` 用 socketpair 驱动代理 |

`make qa` 会把两套测试和实测数据一起跑一遍：137 KiB 二进制、空闲约 8 MiB 常驻、
约 115 ms 就绪、代理 585–868 MiB/s。这些数字是什么、不是什么，都写在
[docs/benchmarks.zh-CN.md](docs/benchmarks.zh-CN.md)。

测试套件完全不需要虚拟机，所以随便哪台机器都能跑，不用先下载访客机镜像。访客机
那一半由手工运行和发布镜像覆盖 —— 上面的演示就是其中一次。
[docs/testing.zh-CN.md](docs/testing.zh-CN.md) 分得很清楚。

![测试套件：36 项单元检查，48 项集成检查](docs/images/test-suite.png)

## 🩺 常见问题

| 现象 | 常见原因 | 处理 |
| --- | --- | --- |
| `buildx Docker CLI plugin not found: falling back to the classic builder` | Compose 找不到 buildx 插件 | 按上面的步骤安装并链接，再用 `docker buildx version` 确认 |
| `failed to parse platform : "" is an invalid OS component` | 退回 classic builder 后 `$BUILDPLATFORM` 为空 | 修好 buildx 再重新构建 |
| `failed to solve: Canceled: context canceled` | 构建超出访客机内存，或客户端被中断 | `capybara stop` 后用更大的 `--memory`（如 8192 或更多）重启；用 `.dockerignore` 排除 `node_modules`、`.git` |
| `docker compose` 连不上引擎 | context 不是 `capybara`，或守护进程没起 | `docker context ls`、`capybara status`、`capybara start` |
| `docker` 命令等一会儿后报 EOF | 访客机 90 秒内没把引擎拉起来 | `capybara doctor`；看 `~/.capybara/capybara.log` 与 `~/.capybara/dockerd.log` |
| 发布端口在 `127.0.0.1` 上访问不到 | 端口绑在访客机内部，没有宿主转发 | 用日志里的访客机地址（`[guest] INFO :: guest network …`） |
| `kubectl` 连不上集群 | capybara 只跑一个 Docker 守护进程，不是 Kubernetes 集群 | 不支持 —— 见 [限制（英文）](docs/compose.md#limits) |

## 📚 文档

渲染版：**[docs/zh/index.html](docs/zh/index.html)** —— 纯 HTML、CSS 加几行原生
JS，不需要构建、直接可读，就放在仓库里。

| | |
| --- | --- |
| [为什么](docs/why.zh-CN.md) | 问题是什么，守护进程到底应该有多重 |
| [安装](docs/install.zh-CN.md) | Homebrew、发布包、源码编译、Gatekeeper、发布流程 |
| [平台](docs/platforms.zh-CN.md) | 只支持 macOS，以及移植 Linux 或 Windows 的代价 |
| [与 Colima 对比（英文）](docs/comparison.md) | 逐项对比，包括还没做的部分 |
| [Dockerfile 与 compose（英文）](docs/compose.md) | 引擎等待、compose up、端口与排错 |
| [兼容性](docs/compatibility.zh-CN.md) | 跑过什么、预期可用什么、什么没测过 |
| [架构](docs/architecture.zh-CN.md) | 进程模型、状态机、环形缓冲区、事件标记 |
| [协议（英文）](docs/protocol.md) | 控制命令、数据套接字、访客机线上格式 |
| [构建（英文）](docs/building.md) | 工具链、签名、内核镜像、CI 运行器 |
| [测试](docs/testing.zh-CN.md) | 覆盖了什么，没覆盖什么 |
| [实测数据](docs/benchmarks.zh-CN.md) | `make qa`：体积、内存、启动、吞吐 |
| [ABI 笔记（英文）](docs/abi-notes.md) | arm64 Darwin 上值得写下来的坑 |
| [贡献指南](CONTRIBUTING.zh-CN.md) | 构建、约定、测试、什么会被拒绝 |
| [支持](SUPPORT.zh-CN.md) | 去哪儿问、要带什么、什么不管 |
| [安全策略](SECURITY.zh-CN.md) | 私密报告、支持版本、威胁模型 |
| [行为准则](CODE_OF_CONDUCT.zh-CN.md) | 很短，而且会执行 |

English: [README.md](README.md) · [docs/index.html](docs/index.html)

## 🤝 参与贡献

[CONTRIBUTING.zh-CN.md](CONTRIBUTING.zh-CN.md) · [SECURITY.zh-CN.md](SECURITY.zh-CN.md)

bug 和功能请求有 issue 模板；安全漏洞走私下报告，不要开公开 issue。

## 📄 许可证

MIT —— 见 [LICENSE](https://github.com/NezhaCyber/capybara/blob/main/LICENSE)。
