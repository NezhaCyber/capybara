# Docker 与 Compose

capybara 通过 `~/.capybara/docker.sock` 提供标准的 Docker 守护进程接口，底层由 Linux arm64 访客机中的 `dockerd` 执行。启动后可直接使用常规的 `docker` 与 `docker compose` 工作流。

## 常规工作流

```sh
capybara start --cpus 4 --memory 8192
cd ~/projects/my-service
docker compose up -d --build
docker compose logs -f
```

`capybara start` 在宿主机控制套接字就绪后即返回（约 100 ms），同时切换到 `capybara` Docker 上下文，虚拟机则在后台继续完成启动。

如果在 `start` 后立即运行 `docker` 命令，代理会先接受连接并等待访客机引擎就绪，而不会直接报 EOF。代理会检查 `~/.capybara/engine-ready`，每 300 ms 重试一次 vsock 连接，最长等待 90 秒（300 次）。磁盘已初始化后，访客机引擎通常在 15–20 秒内就绪。

完整的启动与 `docker compose up -d` 过程可参见[演示动图](video/demo.gif)或[完整 MP4 视频](video/demo.mp4)。

## 首次运行初始化

在未指定自定义 `--kernel` / `--initrd` 的情况下，首次执行 `capybara start` 会自动完成以下步骤：

1. 从对应版本的 Release 下载 `vmlinuz` 和 `initramfs.cpio.gz`（合计约 110 MiB）到 `~/.capybara/`。
2. 创建 32 GiB 稀疏磁盘镜像 `~/.capybara/disk.img`。
3. 启动虚拟机。访客机 PID 1（`guest/init.s`）从 `/mods` 加载 `vsock`、`virtio-net` 和 `failover` 模块，挂载 `/proc`、`/sys`、`/dev` 以及 `capyfs` 共享目录，随后 chroot 进入 Alpine 根文件系统并执行 `/etc/capybara-boot.sh`。
4. `/etc/capybara-boot.sh` 通过 `VZNATNetworkDeviceAttachment` 获取 DHCP 地址，在首次启动时将 `~/.capybara/disk.img` 格式化为 ext4 并挂载至 `/var/lib/docker`，然后启动 `dockerd`。
5. 待访客机内 `docker version` 正常响应后，启动脚本创建 `~/.capybara/engine-ready` 标记文件。

后续启动会复用已下载的访客机镜像和格式化好的磁盘。

## 请求路径与网络

```text
docker CLI -> ~/.capybara/docker.sock -> kqueue 代理 -> vsock:2375 -> 访客机中继 -> /var/run/docker.sock
```

每个接入的 Docker 客户端连接都会对应一条独立的 `AF_VSOCK`（端口 `2375`）连接，端到端保留 Docker 流复用。代理通过两个 32 KiB 环形缓冲区搬运原始字节流，不解析 HTTP 协议。

访客机通过 `VZNATNetworkDeviceAttachment` 与 DHCP 获得出站网络连接，因此 `docker pull` 以及构建过程中的包管理器（如 `apk`、`apt`）可以正常访问外部镜像源。

## 端口访问

容器发布的端口绑定在访客机网络接口上。capybara 目前不包含宿主机侧端口转发器，因此 `-p 8080:80` 需要通过访客机 IP 访问，而不是 `127.0.0.1:8080`。

可在 `~/.capybara/capybara.log` 中查找访客机 IP：

```text
[guest] INFO :: guest network 192.168.64.131/24
```

在 macOS 宿主机上直接访问该地址：

```sh
docker run -d -p 18080:80 nginx:alpine
curl -s -o /dev/null -w '%{http_code}\n' http://192.168.64.131:18080/
```

## 目录共享（Bind Mount）

虚拟机默认挂载两个 VirtioFS 共享目录：

| 标签 | 宿主机路径 | 访客机挂载点 | 用途 |
| --- | --- | --- | --- |
| `home` | `$HOME` | `$HOME`（相同绝对路径） | 使 Compose 文件中基于用户目录的路径在宿主机与访客机两侧保持一致 |
| `capyfs` | `~/.capybara` | `/mnt/host` | 存放 `engine-ready`、`dockerd.log` 及宿主机与访客机的协调文件 |

目前不支持挂载 `$HOME` 之外的宿主机目录。

## 已知限制

- **仅限本地开发（严禁用于生产环境）**：capybara 不是 Docker、Podman 或 Colima 的替代品，仅面向 Apple Silicon Mac 上的本地开发、QA 测试和 AI 工程场景，不可用于生产部署。
- **刻意设计的无状态运行时**：宿主机守护进程与基于 `tmpfs` 的易失访客系统不会跨重启追踪或保留运行状态；停止 capybara 或重启机器会清空运行中的工作负载、运行时套接字并释放虚拟机内存，避免残留状态拖慢电脑（`~/.capybara/disk.img` 仅作为本地 `/var/lib/docker` 镜像缓存，而非生产级持久存储）。
- **单实例**：同一时间只有一个守护进程、一台虚拟机、一个 `dockerd` 和一块共享的 32 GiB 引擎磁盘。
- **无宿主机端口转发**：发布端口需通过访客机 IP 访问。
- **仅支持 ARM64**：访客机内不提供 Rosetta 或 x86_64 模拟。
- **固定挂载目录**：仅共享 `$HOME` 与 `~/.capybara`，暂不支持自定义挂载列表。
- **仅提供 Docker 引擎**：不包含 Kubernetes（`kubectl`）、`nerdctl`、`incus` 或 `capybara ssh`。

## 相关文档

- [使用与命令行](usage.zh-CN.md)
- [故障排查](troubleshooting.zh-CN.md)
- [兼容性](compatibility.zh-CN.md)
- [与 Colima 对比](comparison.zh-CN.md)
