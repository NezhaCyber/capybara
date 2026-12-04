# 兼容性

哪些跑过、哪些应该能跑、哪些根本没试过。第三列才是重点 —— 只列成功项的矩阵不算矩阵。

## 宿主机

| | 状态 | 说明 |
| --- | --- | --- |
| macOS 26 arm64 | **已测** | 开发用的就是这台 |
| macOS 14、15 arm64 | 预期可用 | 只用到 macOS 13 起就有的 API |
| macOS 13 arm64 | 预期可用 | 下限：`VZVirtioConsoleDeviceSerialPortConfiguration` 从 macOS 13 开始 |
| macOS 11、12 | 不支持 | 那时还没有控制台设备 |
| Intel Mac | 不支持 | Virtualization.framework 需要 Apple Silicon |
| 虚拟机里的 macOS | 未测 | 没有嵌套虚拟化 |

下限是框架定的，不是我们挑的：`socketDevices` 和 `initWithConfiguration:queue:`
是 macOS 11，目录共享是 macOS 12，串口控制台设备是 macOS 13。

## 工具链

| | 已测 | 说明 |
| --- | --- | --- |
| Xcode 命令行工具 17 | **已测** | 只要 clang，不需要完整 Xcode |
| Homebrew 的 `clang` | 不需要 | 系统自带工具链够用 |
| `ld.lld` | 未安装 | 只影响 `make guest`；`make guest-obj` 不需要它 |
| Python 3 | 已测 | 只给 `make site` 和 `make shots` 用 |

## 容器侧

| | 状态 | 说明 |
| --- | --- | --- |
| 通过 `docker.sock` 的 Docker CLI | 端到端未测 | 代理只是字节流，对协议没有意见 |
| dockerd 24、25、26 | 未测 | 跑在访客机里，不做修改 |
| containerd 1.7、2.x | 未测 | 同上 |
| Podman | 大概率不行 | 它期望不同的套接字布局，不是目标 |
| Docker Compose | 预期可用 | 走同一个套接字、同一套 API |

代理不解析 Docker 协议，所以 CLI 版本理论上无所谓。"理论上"不等于"测过" —— 这一行
写的就是未测。

## 访客机

| | 状态 | 说明 |
| --- | --- | --- |
| 裸 arm64 `Image` | **已测** | Debian 6.12 arm64 能启动并进入用户态 |
| EFI-stub 内核（`MZ`） | **失败** | `VZErrorDomain Code=1`、"the virtual machine failed to start"；引导器不接受 PE 镜像 |
| gzip 压缩内核 | 未测 | 内核检查会放行，但这里从没启动过 |
| 带 `/init` 的 initramfs | 未测 | 因为没有，内核停在 `Requested init /init failed` |

访客机这一列是如实的空白：这个仓库构建并测试的是宿主侧，从它启动过的访客机数量为零。
见[测试](testing.zh-CN.md)。

## 报告你的配置

如果你在没列出的环境里跑过，用模板开一个 issue，说明哪些能用。有人报过之后，
"预期可用"和"未测"才会变成"已测"—— 一次真实运行比一句猜测值钱。

## 相关

* [平台支持](platforms.zh-CN.md) —— Linux、Windows、Termux 以及它们的代价
* [构建](building.md) —— 工具链与内核要求的细节
* [测试](testing.zh-CN.md) —— 测试套件证明了什么、没证明什么
