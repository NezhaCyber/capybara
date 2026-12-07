# 协议

capybara 在宿主机上暴露两个本地 Unix 套接字（`control.sock` 和 `docker.sock`），并通过 `AF_VSOCK` 与 VirtioFS 与访客机通信。

## 控制套接字

路径：`$HOME/.capybara/control.sock`（`AF_UNIX`、`SOCK_STREAM`，位于权限为 `0700` 的 `~/.capybara` 目录中，具体权限遵循 `umask`）。

每次连接只处理一条命令：客户端发送一行以换行符结尾的大写动词，随后一直读取到 EOF；守护进程回复后主动关闭连接。

命令最大长度为 63 字节，超出部分会被截断并按未知命令拒绝（不做前缀匹配）。

| 命令 | 回复 |
| --- | --- |
| `PING` | `pong` |
| `STATUS` | `state=`、`pid=`、`cpus=`、`mem=`、`active=`、`rx=`、`tx=` |
| `PS` | `name=`、`state=`、`cpus=`、`mem=` |
| `STAT` | 包含 `STATUS` 全部字段，另加 `uptime_s=`、`rss_kb=`、`rss_peak_kb=`、`slots=`、`kernel=`、`initrd=` |
| `READY` | `ok`（运行中）、`starting`（启动中）或 `failed`（失败） |
| `STOP` | `ok`，随后守护进程关闭 |
| 其他输入 | `error unknown command` |

### 协议交互示例

```text
$ printf 'STATUS\n' | nc -U "$HOME/.capybara/control.sock"
state=running
pid=40231
cpus=4
mem=4096
active=1
rx=118420
tx=942113
```

`state` 可选值：`idle`（`--no-vm` 模式）、`starting`、`running`、`stopping`、`stopped`、`failed`。

`rx` 与 `tx` 为守护进程启动以来全部代理连接的累计字节数（`tx` 为宿主机到访客机，`rx` 为访客机到宿主机）。

`STAT` 在守护进程内部通过 `task_info(TASK_BASIC_INFO_64)` 读取 `rss_kb`，通过 `getrusage` 读取 `rss_peak_kb`。在线上为逐行 `key=value` 文本，`capybara stat` 将其格式化为对齐表格：

```text
$ capybara stat
capybara · stat
──────────────────────────────
state         : running
pid           : 40231
uptime_s      : 5307
cpus          : 4
mem           : 4096
rss_kb        : 10000
rss_peak_kb   : 16144
slots         : 16
active        : 2
rx            : 118420
tx            : 942113
kernel        : /Users/you/.capybara/vmlinuz
initrd        : /Users/you/.capybara/initramfs.cpio.gz
```

控制套接字仅报告宿主机守护进程状态，容器列表需通过 `docker.sock` 执行 `docker ps` 获取。

### 客户端与守护进程超时

- **CLI 客户端**：无法连接套接字时直接视为守护进程未运行。执行 `capybara start` 时，父进程每 1 ms 轮询 `control.sock`（最长 1 秒）直到守护进程应答。如果发现已有存活 PID 且 `STATUS` 返回 `stopping`，`start` 会等待最多 3 秒直到旧 PID 文件消失再启动新进程。
- **守护进程**：接受控制连接后设为非阻塞模式，最多进行 50 轮、每轮 1 ms 的读取预算（上限 50 ms），防止半开或静默连接阻塞事件循环。

## 数据套接字

路径：`$HOME/.capybara/docker.sock`（`DOCKER_HOST=unix://$HOME/.capybara/docker.sock`）。

数据套接字是原始字节流代理，不解析 HTTP 也不添加额外帧格式。每个客户端连接对应一条通向访客机 `AF_VSOCK` 端口 `2375` 的独立流：

```text
docker CLI -> docker.sock -> 代理槽位 -> vsock:2375 -> 访客机中继 -> /var/run/docker.sock
```

连接生命周期规则：

- 在 `~/.capybara/engine-ready` 尚未出现时，已接受的槽位保持 `CONNECTING` 状态，将客户端请求数据缓冲到 A 环中，并每 300 ms 重试一次，最多 300 次（90 秒）。
- `engine-ready` 出现前的连接断开会触发重试；`engine-ready` 出现后的连接断开或拨号失败会向客户端返回 EOF 并关闭槽位。
- 遇到 `ECONNRESET` 或 `EPIPE` 时关闭槽位；正常关闭需等待双方向均收到 EOF 且两个 32 KiB 环形缓冲区完全排空后才释放槽位。

## 访客机侧接口

在虚拟机内部，`guest/init.s` 在 `VMADDR_CID_ANY` 上绑定 `AF_VSOCK` 端口 `2375`。每接受一条 vsock 连接，便 fork 一个中继子进程连接 `/var/run/docker.sock` 并双向转发字节流。

`src/vmm/vz_vm.s` 传入的内核命令行参数：

```text
console=hvc0 rootfstype=virtiofs root=capyfs rw init=/init quiet capyhome=/Users/you
```

挂载的两个 VirtioFS 共享目录：

| 标签 | 宿主机路径 | 访客机用途 |
| --- | --- | --- |
| `capyfs` | `$HOME/.capybara` | 存放 `engine-ready`、`dockerd.log` 及宿主机与访客机协调文件 |
| `home` | `$HOME` | 挂载至 `capyhome=` 指定的相同绝对路径，使宿主机与访客机挂载路径一致 |

initramfs 中必须包含 `/init`（由 `guest/init.s` 链接得到）以及预先建好的 `/proc`、`/sys`、`/dev`、`/mnt/host`（和存放内核模块的 `/mods`）目录。

## 多语言约定

面向用户的提示、帮助和错误信息遵循 `LC_ALL`、`LC_MESSAGES`、`LANG`、macOS 系统区域与英文回退顺序。控制协议键名（`state`、`pid`、`rss_kb` 等）与协议返回值始终保持英文。

## 退出码

| 退出码 | 含义 |
| --- | --- |
| `0` | 成功 |
| `1` | 运行失败（守护进程未运行、内核无效、虚拟机启动被拒等） |
| `2` | 用法或参数错误 |

守护进程未运行时，`capybara status` 返回退出码 `1`。

## 异常表现

| 异常情况 | 表现位置 |
| --- | --- |
| 虚拟机配置无效 | `status` 返回 `failed`，详细原因记录在 `capybara.log` |
| 访客机无法引导 | 完成回调将 `NSError` 写入日志，状态变为 `failed` |
| 访客机 `dockerd` 始终未就绪 | Docker 客户端等待 90 秒后收到 EOF；`status` 仍为 `running`；日志中无 `engine ready` |
| `engine-ready` 之后 vsock 连接被拒 | Docker 客户端收到 EOF，错误原因记录在 `capybara.log` |
| 内核文件缺失或格式无效 | `capybara start` 在 fork 前退出（状态码 `1`）并向 stderr 报错 |
