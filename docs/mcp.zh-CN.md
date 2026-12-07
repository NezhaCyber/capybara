# MCP 服务器

`capybara-mcp` 通过 stdin/stdout 实现 Model Context Protocol，供 MCP 客户端直接调用 `capybara` 命令、读取日志及获取内置参考文档。它是由 `src/mcp/` 编译得到的独立 AArch64 汇编二进制，仅链接 `CoreFoundation`（用于检测系统区域设置），不链接 `Virtualization.framework`，也不维护独立状态。

## 配置

通过 Homebrew（`brew install capybara`）或发布包安装时，`capybara-mcp` 会与 `capybara` 一同安装。如果从源码构建：

```sh
make mcp           # 编译 build/capybara-mcp
sudo make install  # 安装 /usr/local/bin/{capybara,capybara-mcp}
```

打印客户端所需的 JSON 配置片段：

```sh
$ capybara mcp --print-config
{"mcpServers":{"capybara":{"command":"/usr/local/bin/capybara-mcp"}}}
```

`capybara mcp` 会直接 `exec` 同目录下的 `capybara-mcp` 并原样传递后续参数。将上述 JSON 片段填入 MCP 客户端配置文件即可（例如 Claude Desktop 的 `~/Library/Application Support/Claude/claude_desktop_config.json`）。

## 提供的能力

### 工具（Tools）

每个工具直接执行对应的 `capybara` 子命令，并根据退出码设置 `isError`：

| 工具名 | 对应命令 / 操作 |
| --- | --- |
| `capybara_version` | `capybara version` |
| `capybara_doctor` | `capybara doctor` |
| `capybara_status` | `capybara status` |
| `capybara_start` | `capybara start`（支持可选参数 `cpus` 与 `memory`） |
| `capybara_stop` | `capybara stop` |
| `capybara_ps` | `capybara ps` |
| `capybara_stat` | `capybara stat` |
| `capybara_logs` | 读取 `~/.capybara/capybara.log` 尾部内容（支持可选参数 `lines`） |
| `capybara_selftest` | `capybara selftest` |
| `capybara_bench` | `capybara bench` |
| `capybara_help` | `capybara help` |

### 提示模板（Prompts）

- `setup`：安装、虚拟机资源配置与运行首个容器。
- `troubleshoot`：排查 Docker 套接字连接及启动异常。
- `size-the-guest`：为当前机器选择合适的 `--cpus` 与 `--memory`。

### 资源（Resources）

- `capybara://reference/commands`
- `capybara://reference/config`
- `capybara://reference/troubleshooting`
- `capybara://reference/mcp`

## `capybara` 二进制查找顺序

`capybara-mcp` 按以下顺序定位 `capybara` 可执行文件：

1. `$CAPYBARA_BIN`（若已设置且可执行）。
2. 与 `capybara-mcp` 同目录下的 `capybara`。
3. `PATH` 中的 `capybara`。

## 多语言支持

`capybara-mcp` 遵循与 CLI 相同的语言优先级：`LC_ALL`、`LC_MESSAGES`、`LANG`、macOS 系统区域设置，最后回退到英文。显式设置了非中文区域（如 `LC_ALL=C`）时，即使在中文系统上也会使用英文。

- **会本地化**：工具与参数描述、提示模板描述与正文、资源名称与正文、`instructions`、`--help` 以及协议报错文本。
- **固定为英文**：工具名、提示模板名、资源 URI，以及 CLI `status`/`ps`/`stat` 输出中的字段键名。

## 通信格式

双向均使用换行符分隔的 JSON-RPC 2.0（每行一个 JSON 对象，单行输入上限 64 KiB）：

- `initialize` 返回协议版本 `2024-11-05`，并声明 `tools`、`prompts` 与 `resources` 能力。
- 通知消息（`notifications/...`）不返回响应。
- `tools/call` 返回 `content[]`，`isError` 由子进程退出码决定。
- 错误码遵循规范：`-32600`（无效请求）、`-32601`（方法不存在）、`-32602`（无效参数）；仅对包含 `id` 的请求返回错误。

## 命令行参数

```text
capybara-mcp --print-config   输出包含当前二进制路径的 MCP 客户端配置片段
capybara-mcp --version        输出版本号
capybara-mcp --help           输出帮助信息
```

## 测试

```sh
make mcp-test
```

`tests/mcp.sh` 通过 stdin/stdout 向 `build/capybara-mcp` 发送脚本化 JSON-RPC 会话，覆盖握手、列表查询、成功与失败的工具调用、错误路径、字符串 ID 以及通知静默行为，并用 Python `json` 模块校验全部响应。
