# capybara-gui

[English](README.md) · [简体中文](README.zh-CN.md)

capybara 的原生 macOS 客户端，使用 [V](https://github.com/vlang/v) 编写。
守护进程保持无界面并运行在汇编层；本客户端是一个独立的小进程，通过 Unix
套接字读取固定大小的结构体，并用 `gg` 绘制。它不依赖 Electron，也没有
web view。

![已打开详情抽屉的 capybara-gui](../docs/images/gui-light.png)

图标位于 `gui/assets/logo.png`（橙底白色水豚），由
`tools/gen_gui_logo.py` 生成，并由 `platform/macos/make_icns.sh` 打包为
`Capybara.icns`。截图、行为与删除流程见[桌面客户端文档](../docs/gui.zh-CN.md)。

## 构建

需要 V 编译器（0.5.x）与 clang。本目录没有 Makefile：构建目标位于仓库根目录，
与汇编和 C 目标放在一起，这样 `make` 只有一套帮助界面和一套目标名。

```
make gui        # build/capybara-gui
make gui-mock   # build/capybara-gui-mock，-d mock
make gui-run    # 构建并打开窗口
make gui-test   # ABI、标签与 mock 删除测试
make gui-fmt    # v fmt -w gui/src
make gui-vet    # v vet gui/src
```

源码位于 `gui/src/`；根 Makefile 将编译器指向这里，产物落在与汇编、C 目标
相同的 `build/` 目录。

## 运行

```
make gui                       # 构建并打开窗口
make gui-app                   # build/Capybara.app，可双击
make gui-open                  # 构建应用包并打开

build/capybara-gui         # 连接 control.sock 与 docker.sock 的实时窗口
build/capybara-gui --mock  # 使用生成数据的窗口
build/capybara-gui --headless --once   # 一次性文本报告
```

`~/.capybara/control.sock` 上没有守护进程时，窗口仍会打开，使用生成的示例
数据，并在汇总行标记 `生成数据`。守护进程运行时，引擎信息来自控制套接字的
`STAT` 回复，容器列表来自 `~/.capybara/docker.sock` 上的 Docker Engine API。

窗口遵循 shadcn/ui 的 zinc 设计令牌：Inter 基础字号 14 px、页面标题 24 px、
辅助信息 12 px；浅色画布上放置白色卡片；细边框、圆角状态徽章与分段标签。
白色页头带显示标题、描述与实时统计（容器/运行中，或镜像/磁盘）；表格卡片
带浅色表头与底部汇总（当前数量与更新时间）。侧边栏（Workspace / Resources /
System，以及外观与语言）位于表格左侧。容器表显示名称、镜像、状态、CPU、内存
与端口；镜像表显示仓库、镜像 ID、大小与时间。

详情位于默认关闭的右侧抽屉中。点击一行即可选中并打开抽屉；`X` 按钮或
`Escape` 关闭，页头的 `详情` 按钮可为当前选中项重新打开。抽屉默认打开
`概览`（CPU、内存、接收/发送卡片，以及编号、镜像、运行时长与端口），
`日志` 与 `终端` 是次要标签。启动 / 停止 / 结束 / 删除位于抽屉底部，因此
抽屉关闭时表格可以使用整个窗口宽度。镜像抽屉显示大小/创建时间以及删除按钮。
`删除` 会先弹出确认对话框，然后通过
`~/.capybara/docker.sock` 调用
`DELETE /containers/{name}?force=1` 或 `DELETE /images/{id}?force=1`。
方向键切换选中项，滚轮滚动，原生标题栏跟随所选主题。

Inter Regular 与 SemiBold 内嵌自 `gui/assets/fonts/`（SIL OFL 许可，见
`Inter-LICENSE.txt`），因此界面使用真实字重而不是合成粗体。中文回退到系统
CJK 字体（fontstash 没有字体回退链），等宽数字使用 SF Mono。

## 语言与主题

中文与英文，优先级与命令行一致：`LC_ALL`、`LC_MESSAGES`、`LANG`、系统语言，
最后是英文。显式设置为非中文的区域设置优先级更高，因此在中文 Mac 上使用
`LANG=C` 时仍保持英文。侧边栏的 `ZH` / `EN` 控件可实时切换；`--lang en|zh`
可固定语言。

三种主题：`auto` 跟随系统外观（通过 `NSUserDefaults` 在进程内读取
`AppleInterfaceStyle`，每隔几秒检查一次，因此在系统设置中切换无需重启，
也不会启动额外进程），`light` 与 `dark` 固定主题。侧边栏的
`主题` 控件在 auto → light → dark 之间循环；`--theme auto|light|dark` 可指定
初始值。macOS 窗口外观会同步到所选主题，因此深色模式下标题栏也是深色的。

```
build/capybara-gui --mock --lang zh --theme light
build/capybara-gui --mock --theme dark
```

`日志` 与 `终端` 仍是诚实的占位功能：`stream_logs` 在二进制协议中还没有
回复，attach 需要统计套接字不携带的 TTY 通道。镜像页通过 Docker Engine API
请求 `/images/json`；容器与镜像删除在发出 DELETE 前都会经过确认对话框。

环境变量：`CAPYBARA_CONTROL`、`CAPYBARA_DOCKER`、`CAPYBARA_POLL_MS`、
`CAPYBARA_MOCK=1`。

## 线协议

`src/ipc/protocol.v` 是权威定义。所有结构体都标注 `@[packed]`，多字节字段为
小端序，因此 AArch64 侧可以直接写内存。

```
command      36 B   op u8, pad 3, name 32
stats header 32 B   magic u32, version u16, count u16, engine u8,
                    pad 3, cpu_permil u16, pad 2, mem_kib u64, uptime_sec u64
container   135 B   id 16, name 32, image 48, state u8, cpu_permil u16,
                    mem_kib, net_rx_kb, net_tx_kb, uptime_sec（各 u64）,
                    host_port, guest_port（各 u16）
reply         8 B   code u8, pad 7
```

`get_stats` 返回头部与 `count` 个容器。`start_app`、`stop_app`、
`kill_app` 携带容器名，并返回一个 reply。尺寸在
`src/ipc/protocol_test.v` 中断言；修改这些尺寸属于协议破坏，不是普通重构。

## 状态

守护进程仍未提供上文中固定的二进制 `get_stats` 端点；它在
`~/.capybara/control.sock` 上使用文本行协议。因此实时窗口通过 `STAT` 读取
引擎信息，通过 `~/.capybara/docker.sock` 上的 Docker Engine API 读取容器与
镜像；`src/ipc/client.v` 中的固定结构体客户端保留到该端点落地为止，其删除/
列表方法目前会返回明确的错误。没有守护进程时使用 `--mock`：生成器会模拟
容器与镜像删除，因此离线也能走通这些流程。
