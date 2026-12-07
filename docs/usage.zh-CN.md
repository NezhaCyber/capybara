# 使用与命令行

本页说明 `capybara` 的全部子命令、启动参数、虚拟机资源配置、状态目录、多语言规则以及通过 SSH 远程访问的方法。

## 子命令一览

```text
usage: capybara <command> [options]
```

| 子命令 | 说明 |
| --- | --- |
| `start` | 启动守护进程与 Linux 访客虚拟机，并切换到 `capybara` Docker 上下文 |
| `stop` | 请求访客机关机、清理运行状态与虚拟机内存并停止守护进程 |
| `status` | 查看守护进程状态、PID、CPU、内存、活跃连接数及收发字节统计 |
| `ps` | 列出当前虚拟机信息（`name`、`state`、`cpus`、`mem`） |
| `stat` / `--stat` | 输出详细统计：状态、PID、运行时长、CPU/内存、当前与峰值 RSS、槽位数、活跃连接、收发字节、内核与 initrd 路径 |
| `doctor` | 逐项检查 Docker CLI、Compose 插件、访客机镜像、守护进程、Docker 端点与上下文 |
| `selftest` | 不启动虚拟机，直接通过 socketpair 测试代理环形缓冲区与字节统计 |
| `bench` | 通过 socketpair 向代理环形路径推送 16 MiB 数据并输出吞吐量（MiB/s） |
| `mcp` | 启动同目录下的 `capybara-mcp` stdio MCP 服务器（原样透传后续参数） |
| `version` | 打印 `capybara` 版本号 |
| `help` | 打印命令用法 |

## `start` 启动参数

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `--cpus N` | `4` | 分配给访客机的 vCPU 数量（有效范围 `1`–`32`，超出范围将被忽略） |
| `--memory MB` | `4096` | 分配给访客机的内存大小，单位为 **MiB**（例如 8 GiB 应写 `8192`；过小的无效值如 `8` 会被忽略） |
| `--kernel PATH` | `~/.capybara/vmlinuz` | 指定 arm64 Linux 内核镜像路径 |
| `--initrd PATH` | `~/.capybara/initramfs.cpio.gz` | 指定访客机 initramfs 镜像路径 |
| `--foreground` | 关闭 | 在前台运行守护进程，日志输出到 stderr |
| `--no-vm` | 关闭 | 仅启动守护进程与套接字，不启动虚拟机（用于控制面测试） |

### 配置虚拟机资源

CPU 核数和内存大小在守护进程启动时生效：

```sh
capybara start --cpus 6 --memory 8192
```

如果守护进程已经在运行，再次执行 `capybara start` 只会提示进程已在运行，不会应用新参数。修改配置需先停止再重启：

```sh
capybara stop
capybara start --cpus 6 --memory 8192
```

目前没有调整磁盘大小的参数。引擎磁盘 `~/.capybara/disk.img` 固定为 32 GiB 稀疏镜像，在首次启动时自动创建。

### 无虚拟机模式

如需在不下载访客机镜像的情况下测试控制面与套接字：

```sh
capybara start --no-vm
capybara status
capybara ps
capybara stop
```

## Docker 上下文行为

`capybara start` 会创建名为 `capybara` 的 Docker 上下文（指向 `unix://$HOME/.capybara/docker.sock`）并将其设为当前上下文。为避免每次启动都调用一次 `docker` CLI，上下文状态会缓存在 `~/.capybara/context-ok`；当 `~/.docker/config.json` 发生更新时会自动重新同步。

`capybara stop` 不会改回默认上下文，以确保停止后执行 `docker` 命令时因套接字不存在而直接报错，不会误连其他 Docker 守护进程。如需切回默认上下文：

```sh
docker context use default
```

也可以在不切换上下文的情况下通过环境变量临时指定套接字：

```sh
DOCKER_HOST=unix://$HOME/.capybara/docker.sock docker ps
```

## 日志与状态文件

capybara 面向本地开发（非生产环境），按**无状态原则**设计：访客机根文件系统运行在易失内存（`tmpfs`）中，执行 `capybara stop` 或重启机器后会销毁虚拟机、清空运行中的工作负载、移除 `control.sock`、`docker.sock` 和 `capybara.pid` 并释放宿主机内存，避免残留运行状态在后台堆积导致 Mac 卡顿。

运行时套接字、日志、已下载的访客机镜像与本地 Docker 镜像缓存存放在 `~/.capybara/` 目录下（目录权限 `0700`）：

| 路径 | 说明 |
| --- | --- |
| `~/.capybara/capybara.log` | 宿主机守护进程与访客机串口控制台的合并日志（追加写入） |
| `~/.capybara/dockerd.log` | 访客机内 `/var/log/dockerd.log` 的尾部日志（经 `capyfs` 共享目录写出） |
| `~/.capybara/control.sock` | 控制面本地 Unix 套接字（供 `status`、`stop`、`ps`、`stat` 使用） |
| `~/.capybara/docker.sock` | Docker 数据面本地 Unix 套接字，转发到访客机 `/var/run/docker.sock` |
| `~/.capybara/capybara.pid` | 守护进程 PID 文件 |
| `~/.capybara/vmlinuz` | 自动下载的 arm64 Linux 内核镜像 |
| `~/.capybara/initramfs.cpio.gz` | 自动下载的访客机 initramfs（包含 `/init`、内核模块与 Alpine 根文件系统） |
| `~/.capybara/disk.img` | 32 GiB 稀疏 ext4 磁盘镜像，挂载在访客机 `/var/lib/docker` |
| `~/.capybara/engine-ready` | 访客机内 `docker version` 响应后创建的就绪标记文件，每次 `start` 前会先清除 |
| `~/.capybara/context-ok` | Docker 上下文选择的时间戳缓存文件 |

实时查看宿主机与访客机日志：

```sh
tail -f ~/.capybara/capybara.log
```

## 语言与区域设置

命令行界面按以下优先级选择英文或简体中文：

1. `LC_ALL`
2. `LC_MESSAGES`
3. `LANG`
4. macOS 系统区域设置（`CFLocaleCopyCurrent`）
5. 英文（默认回退）

区域标识符以 `zh` 开头（不区分大小写）时使用简体中文；若显式设置了其他非中文区域（例如 `LANG=C` 或 `LANG=en_US.UTF-8`），即使系统语言为中文也会输出英文：

```sh
LANG=zh_CN.UTF-8 capybara help   # 未设置 LC_ALL / LC_MESSAGES 时生效
LANG=en_US.UTF-8 capybara help
```

`status`、`ps` 与 `stat` 输出中的字段键名（如 `state`、`pid`、`cpus`、`mem`、`rss_kb`）在所有语言下均保持英文，便于脚本稳定解析。

## 通过 SSH 远程访问

虚拟机与守护进程必须运行在 Mac 上，但任何支持 SSH 的机器（Linux、WSL、Termux 或另一台 Mac）都可以远程控制 capybara 并转发其 Docker 套接字。

控制面协议是经由 `control.sock` 发送的单行文本，可直接通过 SSH 调用：

```sh
ssh mac.local 'printf "STATUS\n" | nc -U ~/.capybara/control.sock'
```

仓库中的 `packaging/capybara-remote` 对该方式做了封装：

```sh
capybara-remote mac.local status
capybara-remote mac.local stop
```

如需在远程机器上直接使用 Mac 上的 Docker 引擎，可通过 OpenSSH（6.7 及以上版本）转发 Unix 套接字：

```sh
ssh -N -L /tmp/capybara-docker.sock:$HOME/.capybara/docker.sock mac.local &
export DOCKER_HOST=unix:///tmp/capybara-docker.sock
docker ps
```
