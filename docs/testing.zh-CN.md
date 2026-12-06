# 测试

```
make test        # 先 tests/unit.c，再 sh tests/run.sh
```

一共 84 项检查：36 项单元检查、48 项集成检查。每个集成用例都在自己的
`/tmp/capy-test.*` 目录下、以该目录作为 `$HOME` 运行，所以测试套件永远不会读写真实的
`~/.capybara`；失败的用例会故意把目录留在原地，方便事后翻查。

![测试套件：单元测试与集成测试](images/test-suite.png)

## 覆盖了什么

| 层次 | 数量 | 覆盖内容 |
| --- | --- | --- |
| 单元测试 `tests/unit.c` | 36 | 基础函数，链接真实目标文件：`memcpy` 从 0 到 100 的每种长度、`strlcpy` 截断、`utoa` 与 `snprintf` 对拍、环形缓冲区的回绕与区间截断 |
| CLI 表面 | 7 | version、help、未知命令、无命令，以及用法里是否写清套接字路径 |
| 多语言 | 5 | `LANG=en` 显示英文帮助、`LANG=zh` 显示中文帮助、错误信息本地化、未设置时按设备语言 |
| 路径 | 2 | `$HOME/.capybara` 是否创建、权限是否为 0700 |
| 数据面 | 4 | `capybara selftest` 通过、双向传输、字节统计一致 |
| 控制面（未启动） | 3 | 没有守护进程时，status、ps、stop 的退出码为 1 |
| 内核校验 | 2 | 非内核文件被拒绝，并给出预期提示 |
| 访客机就绪 | 1 | 没有 initramfs 时，`start` 会说清楚访客机为什么会 panic |
| 守护进程生命周期 | 22 | 启动、重复启动、两个套接字、pid 文件、status 字段、ps、stat 字段、`--stat`、停止、清理、停止之后再查 |
| 日志 | 2 | 启动行存在、`--no-vm` 被记录 |

## 单元测试测什么

`tests/unit.c` 链接的是真实的目标文件，而不是用 C 把同样的事重写一遍：汇编写错了，
它就会挂。

* `memcpy` 在 0 到 100 的每一种长度上都精确，且不会越界写
* `strlcpy` 在截断时仍然以 NUL 结尾，只留一个字节时也一样
* `utoa` 与 `snprintf` 对拍 11 个值，其中包含 `UINT64_MAX`
* `atou` 遇到换行就停
* 环形缓冲区：回绕后顺序不变、区间在缓冲区末尾被正确截断、满了不覆盖、reset 能清空

## 集成测试测什么

`capybara selftest` 是唯一真正驱动代理代码的检查，而不是驱动包在外面的那层 CLI。它会
造出两个 socketpair，把各自一端接到真实代理所用的同一张表的 0 号槽位上，然后跑真实的
`capy_fill` / `capy_flush`：

```
对端(客户端) -> [槽位 0: a 环] -> 对端(访客机)     "ping!"
对端(访客机) -> [槽位 0: b 环] -> 对端(客户端)     "pong!"
```

跑完之后它还会把字节计数器读回来，所以“搬了数据却没记账”同样会失败。

整个过程不涉及 kqueue：六字节的传输不可能产生背压，事件记账那部分根本跑不到。两个远端
都设成 `O_NONBLOCK`，这样泵坏掉时是测试失败，而不是进程卡在 `read` 里。

## 没有覆盖什么

| 区域 | 原因 | 怎么手工验证 |
| --- | --- | --- |
| 访客机启动 | 需要发布页的内核和 initramfs | `--foreground`，看 `capybara.log` |
| vsock 连接与引擎等待 | 需要运行中的访客机 | 启动虚拟机后跑 `docker version` |
| 带 compose 的真实项目 | 需要访客机里的引擎 | [演示](video/demo.gif) 就是一次真实运行 |
| 授权（entitlement） | 需要签名 | `codesign --display --entitlements -` |
| ELF 链接 | 没有装 `ld.lld` | `make guest-obj` 能证明可以汇编 |

测试套件只跑宿主机这一侧是有意为之：不需要下载访客机镜像就能跑，而且一旦失败，问题
一定出在这棵树的代码里，而不是出在环境里。访客机那一半由发布镜像和手工运行覆盖，
演示录制的就是其中一次真实运行，不是摆拍。

最后一个诚实的缺口：`guest/init.s` 能汇编，但 `make test` 不会执行它；演示里启动的
镜像，是发布流程用同一份源码打出来的。所以访客机这一半请当成“已审阅 + 已演示”，
而不是“有单元测试”。

## MCP 服务器

`make mcp-test` 是第三套检查，也是唯一一套不链接 C 目标文件的：它把
`build/capybara-mcp` 跑起来，在 stdin 上喂一段脚本化的会话，再用 `python3` 把回复当
JSON 逐条对。

消息的每种形态各占一条：握手、两个列表、一个真的跑通 CLI 的工具、一个跑不通的工具、
两条错误路径、一个字符串 id，再加上“通知必须不产生回复”这一条。

它没有并进 `make test`：这套要第二个二进制和可用的 `python3`，而两套 C 检查都不关心
这两样。

## 新增一项检查

`tests/run.sh` 顶部那两个函数就是全部 API：

```sh
check_status 1 "status without a daemon exits 1" "$BIN" status
check_grep '^pid *:' "status reports a pid" /tmp/capy-test-out
```

`check_status` 接收期望退出码、描述和命令；`check_grep` 接收模式、描述和文件，失败时
会把文件的前八行打出来，通常够看清发生了什么。

任何会启动守护进程的用例都必须把它停掉。测试套件不能留下进程：一旦留下，下一次运行的
`start` 就会连到上一次的守护进程，失败看起来像产品 bug，而不是测试 bug。写这些检查的
时候确实发生过一次。

## 重新生成图片

```
make shots
```

它会把二进制的真实输出录进 `docs/captures/*.txt`，再用 `tools/render_terminal.py`
渲染成 `docs/images/*.png`。文本文件也一并提交，所以文档改动在 diff 里是可读的，而不是
一团二进制；图片也随时可以从这些文本重新生成。`tools/capture.sh` 会固定
`LANG=en_US.UTF-8`，这样截图不会因为跑它的机器语言不同而变样。

所有图片都由捕获文件生成，`help.png` 也不例外，这样一来就不会有手工截图被忘掉：帮助
文本一改，`docs/captures/help.txt` 的 diff 会先出现，图片紧随其后。捕获过程会固定
`LANG=en_US.UTF-8`，并剥掉命令行的 ANSI 转义，所以提交的文本是干净可读的。
