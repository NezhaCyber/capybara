# capybara 文档

capybara 是面向 macOS、Linux、Termux（Android）与 Windows 的轻量本地容器运行时宿主。在 Apple Silicon macOS 上采用 AArch64 汇编直接调用 `Virtualization.framework` 与 `kqueue`；在 Linux、Termux 与 Windows 上采用零依赖 C11 实现完全一致的静态环形缓冲区代理（`epoll` / `WSAPoll`），通过 `~/.capybara/docker.sock` 对接 QEMU/KVM、QEMU/TCG、QEMU/WHPX、WSL2 或原生 Docker 套接字后端。

> **仅用于本地开发与测试——请勿用于生产环境。** capybara **不是** Docker、Podman 或 Colima 的替代品。它专为软件工程师、QA 测试工程师和 AI 工程师打造，用于在同时运行浏览器、IDE、各类桌面应用和本地大模型（LLM）的 MacBook 上，以极低宿主机内存运行高负载容器，避免电脑卡顿或死机。其虚拟化运行时按刻意设计的无状态原则工作，停止即清理运行状态。完整定位与原因见[设计动机](why.zh-CN.md)。

![capybara help 输出](images/help.png)

## 开始使用

- [安装](install.zh-CN.md)：系统要求、Homebrew、发布包、源码编译、签名说明与卸载方式。
- [使用与命令行](usage.zh-CN.md)：子命令参考、启动选项、虚拟机资源配置、Docker 上下文、日志、多语言规则与 SSH 远程访问。
- [Docker 与 Compose](compose.zh-CN.md)：首次运行初始化、引擎就绪等待、端口访问、目录共享与已知限制。
- [故障排查](troubleshooting.zh-CN.md)：`capybara doctor`、Buildx 插件配置、构建内存不足、连接超时与日志定位。
- [桌面客户端](gui.zh-CN.md)：原生 V 窗口、容器与镜像、详情抽屉、删除操作、主题与语言。

## 背景与对比

- [设计动机](why.zh-CN.md)：仅限本地开发的定位、为何严禁用于生产、无状态设计与宿主机/访客机开销分析。
- [平台支持与远程访问](platforms.zh-CN.md)：macOS、Linux、Termux 与 Windows 宿主机后端说明、模块边界及 SSH 远程操作。
- [兼容性](compatibility.zh-CN.md)：已测试的 macOS、Linux、Termux、Windows 版本、工具链、Docker 组件与访客内核格式。
- [与 Colima 对比](comparison.zh-CN.md)：定位差异、功能对照与宿主机资源占用对比。

## 技术参考

- [架构](architecture.zh-CN.md)：进程模型、线程与调度队列、启动顺序、连接状态机、环形缓冲区与事件标记。
- [协议](protocol.zh-CN.md)：控制套接字文本协议、数据套接字转发、访客机启动参数与退出码。
- [MCP 服务器](mcp.zh-CN.md)：`capybara-mcp` 配置方法、工具、提示模板、资源、多语言行为与 JSON-RPC 协议。
- [构建与发布](building.zh-CN.md)：构建目标、链接符号、临时签名与授权、访客 initramfs 打包、CI 与发版步骤。
- [测试](testing.zh-CN.md)：单元测试、集成测试、代理自检、MCP 测试与终端截图重新生成。
- [性能数据](benchmarks.zh-CN.md)：`make qa` 实测结果、内存组成与吞吐测试范围。
- [ARM64 ABI 笔记](abi-notes.zh-CN.md)：Darwin AArch64 调用约定、GOT 寻址、静态 Objective-C block 与 Linux 访客机系统调用细节。

## 项目

- [贡献指南](../CONTRIBUTING.zh-CN.md)
- [支持](../SUPPORT.zh-CN.md)
- [安全策略](../SECURITY.zh-CN.md)
- [行为准则](../CODE_OF_CONDUCT.zh-CN.md)
