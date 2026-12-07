# 桌面客户端

capybara 自带一个原生 macOS 桌面客户端，位于 `gui/`，使用
[V](https://github.com/vlang/v) 与 `gg` 绘制。它不依赖 Electron，也没有 web
view：窗口连接与命令行相同的套接字——通过控制套接字
`~/.capybara/control.sock` 读取引擎状态，通过 Docker 套接字
`~/.capybara/docker.sock` 读取容器与镜像。

![已打开详情抽屉的 capybara 桌面客户端](images/gui-light.png)

## 功能

- **容器**：列出、选中、启动、停止、结束与删除；实时显示 CPU、内存、网络与
  运行时长。
- **镜像**：列出仓库、镜像 ID、大小与创建时间；可删除镜像。若仍有容器使用该
  镜像，守护进程会拒绝删除，错误会直接显示在窗口中。
- **详情抽屉**：点击一行即可打开。`概览` 显示 CPU、内存、接收/发送卡片，以及
  编号、镜像、运行时长和端口；`日志` 与 `终端` 是次要标签页，等待守护进程
  提供对应通道。
- **删除确认**：删除容器或镜像前会弹出确认对话框，确认后才通过
  `~/.capybara/docker.sock` 发送 `DELETE /containers/{name}?force=1` 或
  `DELETE /images/{id}?force=1`。
- **外观与语言**：跟随 macOS 外观，或固定浅色/深色；原生标题栏会跟随主题。
  中文与英文可在侧边栏实时切换。
- **离线生成数据**：没有守护进程时，窗口使用生成的示例数据，并标记为
  `生成数据`，无需启动虚拟机即可体验界面。

## 构建与运行

```sh
make gui            # 构建并打开窗口
make gui-app        # 构建可双击的 build/Capybara.app
make gui-open       # 构建应用包并打开
make gui-mock       # 构建 -d mock 二进制
make gui-test       # ABI、标签与 mock 删除测试
```

`make gui` 需要 V 0.5.x 与 clang。控制套接字上没有守护进程时，窗口会以生成
数据打开；需要实时数据时先运行 `capybara start`。CI 的 `build-gui` 任务会在
macOS 上构建二进制与应用包，并运行客户端测试。

## 详情抽屉

选中一行后，右侧会打开详情抽屉。点击 `X` 或按 `Escape` 关闭；页头的
`详情` 按钮可以为当前选中项重新打开。抽屉不是模态的，打开时表格仍然可以
操作。启动、停止、结束和删除位于抽屉底部，会根据容器状态自动启用或禁用。
抽屉关闭时，表格使用整个窗口宽度。

镜像使用同一个抽屉：显示大小与创建时间卡片、ID 与标签行，以及删除按钮。

## 外观

客户端采用 shadcn/ui 的 zinc 设计令牌：14 px 的 Inter 基础字号、24 px 页面
标题、12 px 辅助信息；浅色画布上放置白色卡片；页头带实时统计，表头带底色，
卡片底部显示当前汇总与更新时间。Inter Regular 与 SemiBold 内嵌在
`gui/assets/fonts/`（SIL OFL 许可，见 `Inter-LICENSE.txt`）；数字使用
SF Mono，中文回退到系统 CJK 字体（fontstash 没有字体回退链）。

![capybara 桌面客户端深色主题](images/gui-dark.png)

镜像页复用同一套表格、统计与抽屉：

![capybara 桌面客户端镜像页](images/gui-images.png)

## 限制

守护进程目前仍未提供固定的二进制 `get_stats` 端点（见[构建与发布](building.zh-CN.md)）；
窗口通过控制套接字的 `STAT` 文本回复读取引擎状态，通过 Docker Engine API 读取
容器与镜像。日志与终端仍是占位功能，侧边栏中的卷与运行时也是占位。
构建目录与线协议的细节见
[客户端 README](https://github.com/NezhaCyber/capybara/blob/main/gui/README.zh-CN.md)。
