# MCP 服务器

`capybara-mcp` 在 stdin 和 stdout 上跑 Model Context Protocol，让 LLM 客户端能够直接
运行 capybara、读回输出，并一步一步带用户完成配置，而不必自己编命令。它是第二个
二进制，源码在 `src/mcp/`，和仓库其余部分一样用汇编写成。它不链接任何虚拟化框架，只链接了
CoreFoundation，因为和命令行共用的语言判断要向系统询问区域设置；自己也不保存状态。

## 安装

两条命令，其中一条就是编译：

```sh
make mcp          # build/capybara-mcp
sudo make install # /usr/local/bin/{capybara,capybara-mcp}
```

然后把二进制自己打印出来的那段配置粘过去：

```sh
$ capybara mcp --print-config
{"mcpServers":{"capybara":{"command":"/usr/local/bin/capybara-mcp"}}}
```

`capybara mcp` 就是同一个服务器：这个动词只是 exec 同目录下的二进制，所以 `capybara
help` 里列得出来，客户端指向哪个名字都行。`mcp` 之后的参数会原样传下去。

Claude Desktop 把这对象写进
`~/Library/Application Support/Claude/claude_desktop_config.json`。其他 MCP 客户端
需要的也是同一个 `command`，所以这段配置就是全部配置。

除此之外没有别的设置：服务器会在自己旁边找 capybara，而安装时两个二进制本来就在
同一个目录。

## 模型拿到什么

11 个工具，一个命令一个：

| 工具 | 实际执行 |
| --- | --- |
| `capybara_version` | `capybara version` |
| `capybara_doctor` | `capybara doctor` |
| `capybara_status` | `capybara status` |
| `capybara_start` | `capybara start`，可带 `cpus` 和 `memory` |
| `capybara_stop` | `capybara stop` |
| `capybara_ps` | `capybara ps` |
| `capybara_stat` | `capybara stat` |
| `capybara_logs` | `~/.capybara/capybara.log` 的尾部，可带 `lines` |
| `capybara_selftest` | `capybara selftest` |
| `capybara_bench` | `capybara bench` |
| `capybara_help` | `capybara help` |

3 个提示模板，也就是人们真正会先问的三个问题：

* `setup`：装好、给访客机定好尺寸、跑起第一个容器
* `troubleshoot`：查清楚 docker 为什么连不上套接字
* `size-the-guest`：给这台机器挑 `--cpus` 和 `--memory`

4 个资源，不开终端也能读全：

* `capybara://reference/commands`
* `capybara://reference/config`
* `capybara://reference/troubleshooting`
* `capybara://reference/mcp`

## 多语言

服务器的语言和命令行一致：先读 `LC_ALL`，再读 `LC_MESSAGES`、`LANG`，然后是系统区域
设置，最后才是英文。显式设成非中文的区域设置优先，所以中文本机上的 `LC_ALL=C` 仍然是
英文。

会翻译的部分：工具描述和参数说明、提示模板的描述和正文、资源的名字和正文、
`instructions` 字段、`--help`，以及协议层的错误信息。

不翻译的部分：工具名、提示模板名、资源 URI，以及命令行自己输出里的 `status`、`ps`、
`stat` 键名。标识符在两种语言下是同一个：模型在英文环境里见过的那次调用，到中文机器
上必须还能照着重放。

## 它不是什么

它不替代命令行。这里没有会不同步的状态，没有缓存，也没有自己的守护进程：每次工具
调用都是 fork 出真正的 `capybara`，把它的输出原样返回，`isError` 取自子进程的退出码。
所以模型没有办法被误导成“命令成功了”，只要它其实没有成功。

它同样从不加载 Virtualization.framework，这里出问题也带不倒守护进程。

## 怎么找到 capybara

按这个顺序：

1. `$CAPYBARA_BIN`，前提是它指向一个可执行文件
2. 本二进制所在目录下的 `capybara`
3. `PATH` 里的 `capybara`

第 2 条就是默认安装不需要任何配置的原因，第 3 条是二进制装在别处时的退路。

## 协议

换行分隔的 JSON-RPC 2.0，两个方向都是一个对象一行。

* `initialize` 回 `2024-11-05`，并声明 `tools`、`prompts`、`resources` 三项能力。
* 通知（`notifications/…`）永远不回。
* `tools/call` 返回 `content[]`，`isError` 取自子进程的退出码。
* 错误用规范里的码：`-32600` 请求非法，`-32601` 方法不存在，`-32602` 参数不对。
  只有请求带了 id 才回错误，这是规范要求的。

输入一行上限 64 KiB，没有客户端会发这么长。

## 怎么验证

```sh
make mcp-test
```

它会在真实传输上跑一段脚本化的会话：握手、两个列表、一个能跑通的工具、一个跑不通的
工具、两条错误路径，以及一个字符串 id，然后用 `python3` 把回复当 JSON 逐条检查。

## 参数

```
capybara-mcp --print-config   给出这段 JSON 配置，路径是本二进制的真实路径
capybara-mcp --version        一行版本号
capybara-mcp --help           用法
```
