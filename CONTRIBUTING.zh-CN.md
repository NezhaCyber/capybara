# 贡献指南

欢迎参与贡献。请保持改动聚焦、清晰，并附带相应测试。

## 动手之前

| 类型 | 入口 |
| --- | --- |
| Bug 报告 | 使用 bug 模板提交 issue |
| 安全漏洞 | 请通过 [SECURITY.zh-CN.md](SECURITY.zh-CN.md) 私下报告，不要开公开 issue |
| 功能建议 | 编码前先开 issue 讨论范围 |
| 文档勘误 | 直接提交 pull request |

## 本地开发构建

环境要求：Apple Silicon Mac（macOS 13 及以上）与 Xcode 命令行工具。

```sh
git clone https://github.com/NezhaCyber/capybara.git
cd capybara
make            # 构建 build/capybara 与 build/capybara-mcp
make sign       # 为 build/capybara 附加虚拟化授权 ad-hoc 签名
make test       # 运行 36 项单元测试与 48 项集成测试
make mcp-test   # 运行 capybara-mcp 的 JSON-RPC 测试
```

由于 `Virtualization.framework` 需要 `com.apple.security.virtualization` 授权，每次重新编译后都需要重新执行 `make sign`。

其他常用目标：

```sh
make site        # 从 Markdown 重新生成 docs/*.html 与 docs/zh/*.html
make site-check  # 校验已提交 HTML 与 Markdown 是否同步
make shots       # 重新生成 docs/ 下的终端文本捕获与图片
make dist        # 构建发布压缩包与 SHA256SUMS
make guest-obj   # 将 guest/init.s 汇编为 ELF arm64 目标文件
```

## 目录结构

```text
src/cli/       命令分发、参数解析、控制客户端、doctor、镜像下载
src/daemon/    fork/exec 守护进程化、pid 文件、信号、事件循环、控制协议
src/vmm/       Objective-C 运行时封装、VZ 配置、静态 block
src/net/       kqueue 封装、环形缓冲区、连接表、代理、自检与压测
src/sys/       内存/字符串基础函数、日志、路径、可变参数 libc 封装、多语言
src/common/    结构体偏移、常量与后端接口
src/mcp/       capybara-mcp stdio 服务器
guest/init.s   Linux arm64 PID 1
tests/         unit.c、run.sh、mcp.sh
tools/         站点生成器、录制脚本、终端图片渲染、mkinitramfs
```

## 汇编约定

- **寄存器保存**：`x19`–`x28` 与 `d8`–`d15` 为被调用者保存寄存器，`x0`–`x18` 为调用者保存寄存器；跨 `bl` 使用的寄存器必须先保存再恢复。
- **栈对齐**：每次调用 `bl` 时 `sp` 必须保持 16 字节对齐。
- **局部标号**：文件内局部标号保持唯一，避免冲突。
- **地址加载**：本镜像内符号使用 `adrp`/`add` 配合 `@PAGE`/`@PAGEOFF`；引用外部动态库的数据符号使用 `@GOTPAGE`/`@GOTPAGEOFF`（参见 `src/vmm/objc.s`）。
- **可变参数调用**：Darwin arm64 上可变参数通过栈传递，`fcntl`、`open` 等调用统一经过 `src/sys/libc.s`，新增前请查阅 [docs/abi-notes.zh-CN.md](docs/abi-notes.zh-CN.md)。
- **注释规范**：在函数上方简述签名与行为约定，避免装饰性分隔线和复述指令的注释，重点说明不直观的 ABI 约束或不变量。

```asm
// int capy_fill(int idx /w0/, int dir /w1/)
// Read from the source fd into the ring until short, EAGAIN or ring full.
_capy_fill:
```

## 测试要求

行为改动需附带对应测试：

- 纯汇编基础函数：在 `tests/unit.c` 中新增检查，直接链接真实目标文件。
- CLI 与守护进程行为：在 `tests/run.sh` 中新增检查。
- 代理数据路径：视情况补充 `capybara selftest` 用例。
- MCP 服务器改动：在 `tests/mcp.sh` 中补充用例。

提交 pull request 前请运行 `make test`（涉及 `src/mcp/` 时同时运行 `make mcp-test`）。

## 文档维护

修改文档时请编辑 Markdown 源文件，不要手改 `docs/` 下生成的 HTML，完成后运行：

```sh
make site
make site-check
```

文档同时维护英文与简体中文两套版本。修改页面时尽量同步更新两版；如只改了其中一版，请在 PR 说明中标注。

## 提交与 Pull Request

- 单个 commit 聚焦一个逻辑改动，标题采用 `模块: 简述` 格式，必要时在正文说明原因。
- 按 PR 模板填写实际运行过的测试命令与输出。

## 通常不会合并的改动

- 缺少实际虚拟化后端支持的 Linux 或 Windows 构建修改（参见 [docs/platforms.zh-CN.md](docs/platforms.zh-CN.md)）。
- 引入外部包管理器依赖的构建改动。
- 手工修改 `docs/` 下生成的 HTML 文件。
- 仅调整排版或注释格式的 PR。

## English

[CONTRIBUTING.md](CONTRIBUTING.md)
