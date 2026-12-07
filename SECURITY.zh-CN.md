# 安全策略

capybara 负责运行虚拟机并代理 Docker 套接字，安全漏洞请私下报告，切勿发布在公开 issue 或讨论区。

## 报告漏洞

请使用 GitHub 私密安全公告入口：
**[报告安全漏洞](https://github.com/NezhaCyber/capybara/security/advisories/new)**

提交时请尽量附带以下信息：

- 漏洞影响说明（例如越权文件访问、访客机逃逸、本地套接字滥用或守护进程崩溃）
- `capybara version` 的输出
- macOS 版本与芯片架构（`sw_vers -productVersion` 与 `uname -m`）
- 复现步骤或最小复现脚本
- 问题发生在 `--no-vm` 模式还是运行真实访客机时

## 响应预期

本项目为小规模开源项目，按尽力而为方式维护：

| 阶段 | 常见周期 |
| --- | --- |
| 确认收到 | 7 天内 |
| 评估 | 确认问题、评估严重程度与受影响版本 |
| 修复 | 按严重程度排期（访客机逃逸优先处理） |
| 致谢 | 在安全公告中署名（如需匿名请提前说明） |

若修复周期预计超过 30 天，会提前同步进展。

## 支持的版本

| 版本 | 是否支持 |
| --- | --- |
| `0.2.x`（最新发布系列） | 是 |
| `< 0.2.0` | 否 |

在 1.0 发布前，仅维护最新发布版本的安全修复。

## 范围说明

### 在范围内

- 宿主机守护进程与控制协议（`src/daemon`）
- 套接字代理、环形缓冲区与事件循环（`src/net`）
- 虚拟化配置与授权处理（`src/vmm`）
- MCP 服务器（`src/mcp`）
- 访客机 PID 1 init 与 vsock 中继（`guest/init.s`）
- 安装脚本、Homebrew formula 与发布产物

### 不在范围内

- macOS、`Virtualization.framework` 或 Linux 内核自身的安全漏洞
- `dockerd`、`containerd` 或 `runc` 内部的漏洞（应上报对应上游；若 capybara 造成额外暴露面，欢迎告知）
- 需要宿主机用户账号已被攻陷或已获取管理员密码的前提条件

## 安全模型

- **仅限本地开发（严禁用于生产环境）**：capybara 是按无状态原则设计的本地开发与测试工具，不是生产级容器平台，也不是 Docker、Podman 或 Colima 的替代品。请勿将其部署在生产环境或多租户服务器上。
- **本地套接字权限**：`control.sock` 与 `docker.sock` 位于权限为 `0700` 的 `$HOME/.capybara` 目录中，同用户下的任意进程均可访问。
- **无网络认证**：控制协议不提供认证与加密，仅面向本地 Unix 套接字设计。
- **代码签名**：预编译发布包采用 ad-hoc 签名并附加 `com.apple.security.virtualization` 授权，未经过 Apple 公证。
- **访客机隔离**：访客机不应访问导出共享目录（`$HOME` 与 `~/.capybara`）之外的宿主机文件，绕过该边界属于高优先级安全漏洞。
- **自定义镜像**：用户自行提供 `--kernel` 或 `--initrd` 时，镜像自身问题不在范围内；但若畸形输入触发 capybara 宿主机侧内存破坏或越权行为，则在范围内。

## English

[SECURITY.md](SECURITY.md)
