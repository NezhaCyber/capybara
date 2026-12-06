# 兼容性

哪些跑过、哪些应该能跑、哪些根本没试过。重点在第三列：一个只列成功项的矩阵，不能算
矩阵。

## 宿主机

| | 状态 | 说明 |
| --- | --- | --- |
| macOS 26 arm64 | **已测** | 开发用的就是这台（26.7.2，M2） |
| macOS 14、15 arm64 | 预期可用 | 只用到 macOS 13 起就有的 API |
| macOS 13 arm64 | 预期可用 | 下限：`VZVirtioConsoleDeviceSerialPortConfiguration` 从 macOS 13 开始才有 |
| macOS 11、12 | 不支持 | 那时还没有控制台设备 |
| Intel Mac | 不支持 | Virtualization.framework 需要 Apple Silicon |
| 虚拟机里的 macOS | 未测 | 没有嵌套虚拟化 |

下限是框架定的，不是我们挑的：`socketDevices` 和 `initWithConfiguration:queue:` 是
macOS 11，目录共享是 macOS 12，串口控制台设备则要到 macOS 13。

## 工具链

| | 已测 | 说明 |
| --- | --- | --- |
| Xcode 命令行工具 17 | **已测** | 只要 clang，不需要完整的 Xcode |
| Homebrew 的 `clang` | 不需要 | 系统自带的工具链够用 |
| `ld.lld` | 未安装 | 只影响 `make guest`，`make guest-obj` 不需要它 |
| Python 3 | 已测 | 只给 `make site` 和 `make shots` 用 |

## 容器侧

| | 状态 | 说明 |
| --- | --- | --- |
| 通过 `docker.sock` 的 Docker CLI | **已测** | Docker 29.10 客户端、API 1.57：`version`、`ps`、`pull`、`run -p`、`rm`、`compose up -d` |
| 访客机里的 dockerd | **已测** | 29.10.0，未做修改，由启动脚本拉起 |
| containerd | **已测**（版本未记录） | dockerd 跑在它上面；访客机镜像里两个都有 |
| Podman | 大概率不行 | 它期望的是另一套套接字布局，不在目标范围内 |
| Docker Compose | **已测** | 演示录制的就是真实项目的 `docker compose up -d` |
| `docker build` | 预期可用 | 构建在访客机里由 dockerd 完成，层落在引擎磁盘上 |

代理不解析 Docker 协议，所以换一个 CLI 版本理论上无所谓。但“理论上”不等于“测过”，
上面这一列写的就是实际测过什么。

## 访客机

| | 状态 | 说明 |
| --- | --- | --- |
| 裸 arm64 `Image` | **已测** | 发布页的 `vmlinuz` 经串口控制台启动，并进入用户态 |
| EFI-stub 内核（`MZ`） | **失败** | `VZErrorDomain Code=1`、“the virtual machine failed to start”；引导器不接受 PE 镜像 |
| gzip 压缩内核 | 未测 | 启动前检查会放行，但这里从没真正启动过 |
| 带 `/init` 的 initramfs | **已测** | 发布页的镜像；访客机 init 是 PID 1，挂载 `/proc`、`/sys`、`/dev` 之后 chroot 进 Alpine |
| 内核里的 AF_VSOCK | **已测** | 中继在 2375 上监听，Docker 流量走这条通道 |
| 访客机网络 | **已测** | `VZNATNetworkDeviceAttachment` + DHCP；拉镜像成功 |
| 引擎磁盘 | **已测** | 32 GiB 稀疏 virtio-blk，首次启动格式化成 ext4，挂到 `/var/lib/docker` |
| 宿主机 home 共享 | **已测** | `$HOME` 以相同的绝对路径共享，另外 `~/.capybara` 以 `capyfs` 标签共享 |
| 引擎就绪信号 | **已测** | 访客机里 `docker version` 有应答后，写入 `~/.capybara/engine-ready` |

有一个踩出来的细节：发行版提供的 **EFI-stub PE** 内核（例如 Alpine netboot 的
`vmlinuz-virt`）能通过启动前检查，然后被引导器用一句语焉不详的 `VZErrorDomain Code=1`
拒绝掉，而裸 `Image` 可以正常启动。见[测试](testing.zh-CN.md)。

访客机用户态是真实的、能跑容器，但也刻意做得很薄：没有 `ssh`、没有端口转发、没有多
实例。这些缺项和其余缺项一起列在[与 Colima 对比](comparison.md#where-the-distance-is)
里。

## 报告你的配置

如果你在没列出的环境里跑过，用模板开一个 issue，说明哪些能用。有人报过之后，“预期
可用”和“未测”才会变成“已测”：一次真实运行，比一句猜测有价值得多。

## 相关

* [平台支持](platforms.zh-CN.md)：Linux、Windows、Termux 以及它们的代价
* [构建](building.md)：工具链与内核要求的细节
* [测试](testing.zh-CN.md)：测试套件证明了什么、没证明什么
