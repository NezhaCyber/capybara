# 测试

```sh
make unit        # 单独运行 tests/unit.c（9 组共 51 项 QA 检查 / 89,808 次子断言）
make test        # 先运行 tests/unit.c（51 项），再运行 tests/run.sh（48 项）
make mcp-test    # 针对 build/capybara-mcp 运行 tests/mcp.sh
```

`make test` 包含两层共 99 项自动化检查（其中单元测试执行 89,808 次细粒度子断言）。`tests/unit.c` 默认以 QA 详尽模式输出：包含用例编号、逐项技术证据、前后 64 字节越界哨兵校验、分套件耗时与汇总表，并支持 `--quiet`、`--list`、`--filter <子串>`、`--seed <u64>`、`--no-color` 参数。每项集成测试均在独立的临时目录 `/tmp/capy-test.*` 下以该目录作为 `$HOME` 运行，不会读写宿主机真实的 `~/.capybara/`；失败用例会保留临时目录以便排查。

![测试套件输出：单元测试与集成测试](images/test-suite.png)

## 覆盖范围

| 套件 / 分组 | 数量 | 覆盖内容 |
| --- | --- | --- |
| 单元测试（`tests/unit.c`） | 51 | 直接链接真实目标文件 `mem.o` 与 `ringbuf.o`，分 9 组执行 89,808 次子断言：编译期 `struct ring` ABI 偏移校验、`cb_memset` 0–260 长度与 64×16 非对齐矩阵/掩码/32 KiB 越界哨兵、`cb_memcpy` 0x00–0xFF 二进制安全与 16×16×13 双非对齐矩阵及源缓冲不可变性、`cb_strlen`/`cb_strcmp`/`cb_streq`/`cb_strncmp_n` 无符号字节序与 NUL 截断、`cb_strlcpy` cap=0..20 与 `CAPY_HOME_MAX` 截断、`cb_utoa`/`cb_atou` 10/2 的幂边界与严格 21 字节边界及 10,000 次往返双射、`cb_ring_*` cap=1..32768 全容量与双环隔离、4,160 状态穷举区间截断、256 KiB 零拷贝流、32 位单调计数器回绕（`0xFFFFFFFF` → `0`）以及 60,000 次确定性差分模糊测试 |
| CLI 界面（`tests/run.sh`） | 7 | `version`、`help`、未知/缺失子命令、帮助中的套接字路径 |
| 多语言 | 5 | `LANG=en` 与 `LANG=zh` 帮助输出、本地化错误信息、未设置时回退到系统语言 |
| 状态目录 | 2 | `$HOME/.capybara` 创建及 `0700` 权限校验 |
| 数据面 | 4 | `capybara selftest` 通过状态、双向转发及字节计数一致性 |
| 控制面（未启动） | 3 | 无守护进程时 `status`、`ps`、`stop` 返回退出码 `1` |
| 内核校验 | 2 | 拒绝非内核文件并在 stderr 中包含路径 |
| initrd 提示 | 1 | 缺少 initramfs 时输出警告提示 |
| 守护进程生命周期 | 22 | `start`、重复 `start` 幂等、套接字与 PID 文件创建、`status`、`ps`、`stat`、`--stat`、`stop`、文件清理与停止后状态 |
| 日志 | 2 | `capybara.log` 中包含启动记录与 `--no-vm` 标记 |

## 代理自检（`capybara selftest`）

`capybara selftest` 创建两个 socketpair 并接入真实连接表的 `0` 号槽位，直接调用 `capy_fill` 与 `capy_flush` 验证双向转发：

```text
对端(客户端) -> [槽位 0: A 环] -> 对端(访客机)     "ping!"
对端(访客机) -> [槽位 0: B 环] -> 对端(客户端)     "pong!"
```

同时校验 `bytes_a` 与 `bytes_b` 计数器是否与传输字节数一致。两个远端描述符均设为 `O_NONBLOCK`，防止数据泵故障时卡死在 `read()`。由于 6 字节负载远小于 32 KiB 环形缓冲区，自检不会触发 `kqueue` 背压逻辑。

## MCP 服务器测试（`make mcp-test`）

`tests/mcp.sh` 启动 `build/capybara-mcp` 并通过 stdin/stdout 发送脚本化 JSON-RPC 2.0 会话，使用 Python `json` 模块逐条校验返回结果，覆盖 `initialize`、`tools/list`、`prompts/list`、`resources/list`、成功与失败的 `tools/call`、错误码、字符串请求 ID 以及通知消息不产生回复的行为。

## 桌面客户端测试

V 客户端有独立的测试套件：

```sh
make gui-build
make gui-test
```

`v test gui/src` 会校验打包结构体尺寸与标签映射，并覆盖 mock 后端的容器与镜像
删除流程；`make gui-build` 编译二进制，`make gui-app` 组装应用包。这些测试在
CI 的 `build-gui` 任务中于 macOS 上运行，不需要启动访客机或 Docker 守护进程。

## 自动化套件未覆盖部分

| 领域 | 原因 | 手工验证方式 |
| --- | --- | --- |
| 访客机内核引导 | 依赖已下载的内核与 initramfs | `capybara start --foreground` 并查看 `capybara.log` |
| vsock 连接与引擎等待 | 依赖运行中的访客虚拟机 | `capybara start` 后执行 `docker version` |
| Docker Compose 工作流 | 依赖访客机内的 `dockerd` | 运行 `docker compose up -d`（参见[演示](video/demo.gif)） |
| 虚拟化授权签名 | 依赖 `make sign` | `codesign --display --entitlements - build/capybara` |
| 访客机 ELF 链接 | 依赖 `ld.lld` | `make guest-obj` 验证汇编语法 |

`make test` 完全在宿主机侧运行，无需下载访客机镜像或启动虚拟机。`guest/init.s` 在 CI 中通过 `make guest-obj` 验证汇编，并在构建与运行发布版访客机镜像时进行端到端验证。

## 新增集成测试

`tests/run.sh` 提供两个辅助函数：

```sh
check_status 1 "status without a daemon exits 1" "$BIN" status
check_grep '^pid *:' "status reports a pid" /tmp/capy-test-out
```

- `check_status <期望退出码> <描述> <命令...>`：校验命令退出状态。
- `check_grep <正则> <描述> <文件>`：校验文件内容，失败时打印文件前 8 行。

任何启动了守护进程的测试用例都必须在结束前将其停止，避免遗留后台进程影响后续用例。

## 重新生成终端截图

```sh
make shots
```

`tools/capture.sh` 固定 `LANG=en_US.UTF-8` 运行二进制，清除 ANSI 转义序列并将纯文本输出写入 `docs/captures/*.txt`，随后由 `tools/render_terminal.py` 渲染为 `docs/images/*.png`。文本捕获文件与 PNG 图片一并提交，以便在代码评审中直接对比 CLI 输出变更。
