# 测试

```
make test
```

83 项检查，分三层。

![测试套件：单元测试与集成测试](images/test-suite.png)

## 覆盖了什么

| 层次 | 数量 | 覆盖内容 |
| --- | --- | --- |
| 单元测试 `tests/unit.c` | 36 | 基础函数，链接真实目标文件 |
| 集成测试 `tests/run.sh` | 47 | 二进制本身的行为 |
| CLI 表面 | 7 | version、help、未知命令、无命令 |
| 路径 | 2 | `$HOME/.capybara` 是否创建、权限是否 0700 |
| 数据面 | 4 | `capybara selftest`，双向传输与字节统计 |
| 控制面（未启动） | 3 | status / ps / stop 在没有守护进程时退出码为 1 |
| 内核校验 | 2 | 非内核文件被拒绝，并给出预期提示 |
| 守护进程生命周期 | 22 | 启动、重复启动、两个套接字、pid 文件、status 字段、ps、stat 字段、`--stat`、停止、清理、停止后再查 |
| 日志 | 2 | 启动行存在、`--no-vm` 被记录 |
| 多语言 | 5 | `LANG=en` 英文帮助、`LANG=zh` 中文帮助、错误信息本地化、未设置时按设备语言 |

## 单元测试测什么

`tests/unit.c` 链接的是真实的目标文件，不是用 C 重写一遍 —— 汇编写错了它就挂。

* `memcpy` 在 0 到 100 每一种长度上都精确，且不越界写
* `strlcpy` 在截断时仍然以 NUL 结尾，只留一个字节时也一样
* `utoa` 与 `snprintf` 对拍 11 个值，包含 `UINT64_MAX`
* `atou` 遇到换行停止
* 环形缓冲区：回绕后顺序不变、区间在缓冲区末尾被正确截断、满了不覆盖、reset 清空

## 集成测试测什么

`capybara selftest` 是唯一真正驱动代理代码、而不是驱动它外面那层 CLI 的检查。它
造两个 socketpair，把各自一端接到真实代理用的同一张表里的 0 号槽位，然后跑真实的
`capy_fill` / `capy_flush`：

```
对端(客户端) -> [槽位 0: a 环] -> 对端(访客机)     "ping!"
对端(访客机) -> [槽位 0: b 环] -> 对端(客户端)     "pong!"
```

跑完还会把字节计数器读回来，所以"搬了数据但没记账"也会失败。

整个过程不涉及 kqueue：六字节的传输不会产生背压，事件记账那部分跑不到。两个远端
设成 `O_NONBLOCK`，这样泵坏了是测试失败，而不是进程卡在 `read` 里。

## 没有覆盖什么

| 区域 | 原因 | 怎么手工验证 |
| --- | --- | --- |
| 访客机启动 | 需要内核镜像 | `--foreground`，看 `capybara.log` |
| vsock 连接 | 需要运行中的访客机 | `DOCKER_HOST=...` 之后 `docker info` |
| 访客机 init 执行 | 需要链接好的 init 和 initramfs | 串口输出 |
| 授权（entitlement） | 需要签名 | `codesign --display --entitlements -` |
| ELF 链接 | 没有装 `ld.lld` | `make guest-obj` 能证明可以汇编 |

最后一条是这套代码最诚实的缺口：`guest/init.s` 汇编通过了，但从没在这个仓库里
真正执行过。请把它当作"已审阅"，而不是"已测试"。

## 新增一项检查

`tests/run.sh` 顶部那两个函数就是全部 API：

```sh
check_status 1 "status without a daemon exits 1" "$BIN" status
check_grep '^pid=' "status reports a pid" /tmp/capy-test-out
```

`check_status` 接收期望退出码、描述和命令。`check_grep` 接收模式、描述和文件，
失败时会把文件前八行打出来 —— 通常够看清发生什么了。

任何启动守护进程的用例都必须把它停掉。套件不会留下进程：如果留下了，下一次运行的
`start` 就会连到上一次的守护进程，失败看起来像产品 bug 而不是测试 bug。写这些
检查的时候确实发生过一次。

## 重新生成图片

```
make shots
```

把二进制真实输出录进 `docs/captures/*.txt`，再用 `tools/render_terminal.py` 渲染成
`docs/images/*.png`。文本文件也提交，所以文档改动在 diff 里是可读的，而不是一团
二进制；图片也随时可以从它们重建。

`docs/images/help.png` 是例外：那是 `capybara help` 在终端里的真实截图，帮助文本
变了就手工换掉。其余都是生成的。
