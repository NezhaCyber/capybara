<div align="center">

<h1>capybara</h1>

<p><b>如果 Docker 守护进程是用汇编写成的，大概就是这个样子。</b><br>
不依赖 Go 运行时，没有垃圾回收器，也不再额外套一层包装进程。<br>
从 <code>docker ps</code> 到访客机里的 <code>containerd</code>，中间只有不到 140 KiB 的 AArch64 代码。</p>

<p>
  <img src="https://img.shields.io/badge/%E5%AE%BF%E4%B8%BB-macOS%20arm64-000000?style=for-the-badge&logo=apple&logoColor=white" alt="宿主机平台">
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

`capybara start` 大约 100 ms 就会返回，访客机在后台继续启动；这期间敲的第一条
`docker` 命令不会直接报 EOF，而是先等访客机里的引擎就绪，然后项目就跑起来了。

![capybara status、capybara start，然后 docker compose up](docs/video/demo.gif)

[完整演示，44 秒（MP4，1.4 MB）](docs/video/demo.mp4)

## 🔥 这是什么

这是一个跑在 Apple Silicon macOS 上的容器运行时宿主。Docker CLI 连接到
`$HOME/.capybara/docker.sock`，套接字背后是 Virtualization.framework 的 VMM 控制器、
一个 kqueue 字节流代理，以及 Linux 访客机的 init。它们全部用 AArch64 汇编写成，且只
链接 `libSystem`、`libobjc` 和 `Virtualization.framework`。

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

> 守护进程本身，已经比它要运行的东西还重。

在 Mac 上跑 Docker，等于同时背着一台虚拟机、一套 Linux 用户态、一个 Go 守护进程、一个
垃圾回收器，以及每个容器一个管理进程。偶尔用两次还看不出代价；可如果是天天在本地跑
模型、跑长期项目，镜像、镜像层和构建缓存就会不断堆积，维护这套管道所需的内存也随之
上涨。最能说明问题的是：当它变慢时，大家给出的标准答案竟然是“重启一下虚拟机”。

守护进程更小，容器还是那些容器：

* **没有需要预热的运行时**：没有 GC 停顿，也没有只涨不落的堆
* **没有多余的包装层**：一个进程、一个 kqueue、一张连接表
* **启动之后不再分配**：每条连接两个固定环形缓冲区，都从 1 MiB 静态池里切出来
* **重启是免费的**：137 KiB，而且无状态

它不承诺什么：不会让 `dockerd` 解压镜像层更快，也不会让访客机内核更快，这两件事
仍然是瓶颈。变便宜的只是它们周围的一切，也就是启动、控制面，以及每条 `docker` 命令
都要经过的那段套接字路径。

[docs/why.zh-CN.md](docs/why.zh-CN.md)

## ⚡ 快在哪里

| 机制 | 换来什么 |
| --- | --- |
| 直接 `objc_msgSend` 调用 `Virtualization.framework` | 命令行到虚拟化层之间不再有桥接层和 C++ 中间层 |
| 手写 Objective-C block 字面量 | 完成回调不捕获上下文，也不碰堆 |
| 单个 kqueue，读事件电平触发、写事件边沿触发 | 环形缓冲区满了就停掉读侧，而不是让循环空转 |
| 直接在环的连续区间上 `read`/`write` | 进出各一次系统调用，热路径上不需要 `memcpy` |
| 每个槽位带 16 位代际号 | 连接回收之后，不会再收到迟到的旧事件 |
| 所有缓冲区静态放在 `.bss` | 启动后零分配，也就不再有每次请求的分配器开销 |

完整说明见 [docs/architecture.zh-CN.md](docs/architecture.zh-CN.md)。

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

只敲 `brew install capybara` 是不行的：homebrew-core 里没有这个 formula，必须先 tap 过
一次，Homebrew 才知道这个名字。Homebrew、发布包、源码编译这三条路都写在
[docs/install.zh-CN.md](docs/install.zh-CN.md)。

```sh
# 或者直接从发布页安装
curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
```

安装脚本会先用发布页上的 SHA-256 校验一遍，全部通过才开始安装，最后清掉隔离属性；
临时签名的二进制必须有这一步。

> **平台。** 需要 Apple Silicon 和 macOS 13 以上。宿主机这一半依赖
> Virtualization.framework，换到别处没有这个框架。Termux、Linux、Windows 一律不支持，
> 移植一个平台的实际工作量、以及为什么今天发一个 `apt` 包是不诚实的，都写在
> [docs/platforms.zh-CN.md](docs/platforms.zh-CN.md)。

## ✅ 环境要求

| | |
| --- | --- |
| 宿主机 | Apple Silicon，macOS 13 或更新 |
| Docker CLI | 带 Compose v2 插件，`docker compose version` 有输出 |
| Docker Buildx | `docker compose build` 要用，`docker buildx version` 有输出 |
| 访客机镜像 | 约 110 MiB，首次 `capybara start` 时下载一次 |
| 引擎磁盘 | 32 GiB，位于 `~/.capybara/disk.img`，首次启动时创建 |

`capybara doctor` 会把整条链路逐项检查一遍，缺什么就把安装命令印在旁边：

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

如果 `docker buildx version` 报错，把插件装好，再链接到 Docker CLI 会去找的位置：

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

不需要任何参数。第一次运行会从发布页下载访客机镜像，启动虚拟机，再拉起代理：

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

它先从 `/mods` 加载 vsock、virtio-net 以及 virtio-net 依赖的 failover，然后 chroot 进
Alpine 根文件系统，把启动交给 `/etc/capybara-boot.sh`。宿主机这一侧挂的是
`VZNATNetworkDeviceAttachment`，所以发行版自带的 DHCP 客户端能正常拿到地址（控制台上
是 `[guest] INFO :: guest network 192.168.64.11/24`），`apk` 也因此连得上镜像站。
拉镜像靠的就是这条出口。

虚拟机启动之后，引擎还要过一会儿才就绪，而这时 `start` 早就返回了。第一条 `docker`
命令会一直等它，也就是演示里那段等待；引擎一就绪，`docker compose up -d` 就把项目
跑起来。

`--kernel` 和 `--initrd` 仍然保留，用来指定自己的镜像。

`--no-vm` 会拉起守护进程和两个套接字，只是不启动访客机。测试套件正是用它来跑控制面，
这样就不必先下载镜像：

```sh
capybara start --no-vm
capybara status
capybara ps
capybara stop
```

### 给访客机分配资源

访客机默认 4 vCPU、4096 MiB，都在 `start` 时一次定下来：

```sh
capybara start --cpus 6 --memory 8192
```

注意 `--memory` 的单位是 **MiB** 而不是 GiB：8 GiB 要写 `8192`。`--memory 8` 会被
忽略，`--cpus` 超出 1–32 也一样。想改配置得先 `capybara stop`：守护进程已经在跑时，
`start` 只会提示它已在运行，新参数不会生效。磁盘没有可调参数，引擎盘固定 32 GiB，
路径是 `~/.capybara/disk.img`。

### 日志、状态与停止

```sh
tail -f ~/.capybara/capybara.log   # 宿主机日志和访客机控制台，同一个文件
capybara status                    # 状态、pid、cpu、内存
capybara stop                      # 让访客机关机
capybara doctor                    # 从 CLI 到引擎逐项检查
```

`stop` 之后 Docker context 仍然停在 `capybara`：后续的 `docker` 命令会因为找不到套接字
而报错，不会悄悄连到别的守护进程上。要交回去，用 `docker context use default`。

### 一次完整会话

```sh
capybara start --cpus 4 --memory 8192
docker context ls                  # 当前应选中 capybara
docker compose up -d --build
docker compose logs -f
```

`start` 之后的第一条 `docker` 命令会等访客机里的引擎就绪，这是正常现象。等待、端口
和其余细节见 [Dockerfile 与 compose（英文）](docs/compose.md)。

## 🛠 MCP 服务器

`capybara-mcp` 让 MCP 客户端直接驱动 capybara：一个命令一个工具，外加三个提示模板
（装好、排错、给访客机定尺寸），参考文档则作为资源来读。编译之后，把二进制自己打印
出来的那段配置交给客户端就行：

```sh
make mcp                 # build/capybara-mcp
capybara mcp --print-config
```

`capybara mcp` 就是启动服务器：这个动词只是 exec 同目录下的二进制，所以 `capybara
help` 里列得出来，也只有一个命令名要记。其余都不需要配：服务器先在自己旁边找
`capybara`，找不到再走 `PATH`。界面语言和命令行同一
套规则，中文环境就是中文。工具清单和协议格式见 [docs/mcp.zh-CN.md](docs/mcp.zh-CN.md)。

## 🌏 多语言

命令行界面跟随设备语言：依次读 `LC_ALL`、`LC_MESSAGES`、`LANG`，三者都没设就取 macOS
的区域设置，再取不到就用英文。区域设置是中文就显示中文；如果显式设成非中文（例如
`LANG=C`），界面就走英文，不会因为机器本身是中文而被覆盖回来。

```
$ LANG=en_US.UTF-8 capybara help   # 未设 LC_ALL/LC_MESSAGES
capybara · help
────────────────────────────────────────────────────────
Linux containers on a lightweight arm64 VM
```

`status`、`ps` 和 `stat` 的键名固定用英文：这几个字段是给脚本解析的接口，`state` 不该
因为笔记本的语言是中文就换个名字。值统一渲染成对齐的 `标签 : 值` 表格。

## 🧱 代码结构

```
src/cli/        命令分发、参数解析、控制套接字客户端
src/daemon/     fork/setsid、pid 文件、信号、事件循环、控制协议
src/vmm/        objc 运行时胶水、VZVirtualMachineConfiguration、block 字面量
src/net/        kqueue 原语、环形缓冲区、连接表、数据泵
src/sys/        mem/str、日志、路径、可变参数 libc 封装
src/common/     结构体偏移与常量
src/mcp/        MCP 服务器：stdio 上的 JSON-RPC，一个命令一个工具
guest/init.s    Linux arm64 PID 1：模块、挂载、chroot、vsock 中继
docs/           markdown 源文件与生成的站点
packaging/      安装脚本与 Homebrew formula
tools/          站点生成器、终端录制与图片渲染
```

## 🧪 测试

```
make test
```

84 项检查，分两层：

| 层次 | 数量 | 覆盖什么 |
| --- | --- | --- |
| `tests/unit.c` | 36 | 基础函数，直接链接真实目标文件：0–100 每种长度的 `memcpy`、`strlcpy` 截断、`utoa` 与 `snprintf` 对拍、环形缓冲区的回绕与区间截断 |
| `tests/run.sh` | 48 | 二进制本身：命令行、控制面、守护进程生命周期、套接字清理，以及 `capybara selftest` 用 socketpair 驱动代理 |

`make qa` 会把两套测试和实测数据一次跑完：二进制 137 KiB，空闲时常驻约 8 MiB，约
115 ms 就绪，代理吞吐 585–868 MiB/s。这些数字各自说明什么、不说明什么，都写在
[docs/benchmarks.zh-CN.md](docs/benchmarks.zh-CN.md)。

`make mcp-test` 是另一套：它在真实传输上驱动 MCP 服务器，把回复当 JSON 逐条检查。

测试套件完全不需要虚拟机，随便哪台机器都能跑，不必先下载访客机镜像。访客机那一半靠
手工运行和发布镜像来覆盖，上面的演示就是其中一次。[docs/testing.zh-CN.md](docs/testing.zh-CN.md)
把这条界线划得很清楚。

![测试套件：36 项单元检查，48 项集成检查](docs/images/test-suite.png)

## 🩺 常见问题

| 现象 | 常见原因 | 处理 |
| --- | --- | --- |
| `buildx Docker CLI plugin not found: falling back to the classic builder` | Compose 找不到 buildx 插件 | 按上面的步骤安装并链接，再用 `docker buildx version` 确认 |
| `failed to parse platform : "" is an invalid OS component` | 退回 classic builder 后 `$BUILDPLATFORM` 为空 | 先修好 buildx，再重新构建 |
| `failed to solve: Canceled: context canceled` | 构建超出访客机内存，或者客户端被中断 | `capybara stop` 之后用更大的 `--memory`（如 8192 或更多）重启；再用 `.dockerignore` 排除 `node_modules`、`.git` |
| `docker compose` 连不上引擎 | context 不是 `capybara`，或者守护进程没起来 | 依次看 `docker context ls`、`capybara status`、`capybara start` |
| `docker` 命令等一会儿之后报 EOF | 访客机在 90 秒内没能把引擎拉起来 | 跑 `capybara doctor`，再看 `~/.capybara/capybara.log` 和 `~/.capybara/dockerd.log` |
| 发布端口在 `127.0.0.1` 上访问不到 | 端口绑在访客机内部，宿主机没有做转发 | 用日志里的访客机地址（`[guest] INFO :: guest network …`）访问 |
| `kubectl` 连不上集群 | capybara 只跑一个 Docker 守护进程，不是 Kubernetes 集群 | 不支持，原因见 [限制（英文）](docs/compose.md#limits) |

## 📚 文档

渲染版在 **[docs/zh/index.html](docs/zh/index.html)**：纯 HTML 加 CSS 和几行原生 JS，
不需要构建，用浏览器直接打开就行，就放在仓库里。

| | |
| --- | --- |
| [为什么](docs/why.zh-CN.md) | 问题是什么，守护进程到底该有多重 |
| [安装](docs/install.zh-CN.md) | Homebrew、发布包、源码编译、Gatekeeper、发布流程 |
| [平台](docs/platforms.zh-CN.md) | 只支持 macOS，以及移植到 Linux 或 Windows 的代价 |
| [与 Colima 对比（英文）](docs/comparison.md) | 逐项对比，包括还没做的部分 |
| [Dockerfile 与 compose（英文）](docs/compose.md) | 引擎等待、compose up、端口与排错 |
| [兼容性](docs/compatibility.zh-CN.md) | 跑过什么、预期可用什么、什么没测过 |
| [架构](docs/architecture.zh-CN.md) | 进程模型、状态机、环形缓冲区、事件标记 |
| [协议（英文）](docs/protocol.md) | 控制命令、数据套接字、访客机线上格式 |
| [MCP 服务器](docs/mcp.zh-CN.md) | stdio 服务器，以及它的工具、提示模板和资源 |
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

bug 和功能请求都有 issue 模板；安全漏洞请走私下报告，不要开公开 issue。

## 📄 许可证

MIT，见 [LICENSE](https://github.com/NezhaCyber/capybara/blob/main/LICENSE)。
