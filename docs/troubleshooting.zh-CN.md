# 故障排查

遇到问题时，建议先运行 `capybara doctor`。它会从 Docker CLI 到访客机引擎逐项检查，并为缺失项给出对应命令：

```text
$ capybara doctor
capybara · doctor
──────────────────────────────
✔ docker CLI
✔ docker compose plugin
✔ guest image
✔ daemon
✔ docker endpoint (docker version over the capybara socket)
✔ docker context 'capybara'
```

## 常见问题

### `buildx Docker CLI plugin not found` 或 `$BUILDPLATFORM` 解析报错

如果 `docker compose build` 输出：

```text
buildx Docker CLI plugin not found: falling back to the classic builder
```

或报错：

```text
failed to parse platform : "" is an invalid OS component
```

安装 Buildx 插件并将其软链接到 Docker CLI 插件目录：

```sh
brew install docker-buildx
mkdir -p ~/.docker/cli-plugins
ln -sfn "$(brew --prefix)/opt/docker-buildx/bin/docker-buildx" \
        ~/.docker/cli-plugins/docker-buildx
docker buildx version
```

### 镜像构建时出现 `failed to solve: Canceled: context canceled`

通常是因为构建过程中访客机内存耗尽，或构建上下文体积过大。

1. 以更大的内存重启 capybara（注意 `--memory` 单位为 MiB）：
   ```sh
   capybara stop
   capybara start --memory 8192
   ```
2. 通过 `.dockerignore` 排除 `node_modules`、`.git` 等大目录，减小构建上下文。

### `docker` 或 `docker compose` 无法连接守护进程

确认当前 Docker 上下文已指向 `capybara` 且守护进程处于运行状态：

```sh
docker context ls
capybara status
```

若守护进程未运行，执行 `capybara start`；若上下文不对，执行 `docker context use capybara`。

### `docker` 命令等待约 90 秒后报 EOF

宿主机代理在等待 `~/.capybara/engine-ready` 期间最多保持客户端连接 90 秒。超时后返回 EOF，说明访客机内的 Docker 引擎未能按时就绪。

按以下顺序排查：

| 检查项 | 关注内容 |
| --- | --- |
| `capybara status` | 状态为 `failed` 说明 `Virtualization.framework` 拒绝启动虚拟机；为 `starting` 或 `running` 说明虚拟机已启动但 `dockerd` 未就绪 |
| `~/.capybara/capybara.log` | 查看最近一次启动时间戳之后是否出现 `engine ready`、`provisioning engine disk`、DHCP 地址或内核 panic |
| `~/.capybara/dockerd.log` | 访客机 `/var/log/dockerd.log` 的尾部日志，可查看 `dockerd` 启动失败原因 |
| `~/.capybara/engine-ready` | 访客机内 `docker version` 正常应答后才会生成该文件 |
| `~/.capybara/disk.img` | 挂载在 `/var/lib/docker` 的 32 GiB 稀疏 ext4 镜像；磁盘初始化失败时请检查宿主机剩余空间 |

`~/.capybara/capybara.log` 在多次重启间以追加方式写入，定位问题时请查看最近一次启动时间戳之后的第一条报错，不要只看文件末尾。

### 发布端口在 `127.0.0.1` 上无法访问

capybara 目前不包含宿主机侧端口转发器，容器端口绑定在访客机 IP 上。可在日志中找到该地址：

```text
[guest] INFO :: guest network 192.168.64.x/24
```

在 macOS 上直接使用该 IP 访问对应端口，而不是 `127.0.0.1`。

### 提示 `not entitled` 或缺少 `com.apple.security.virtualization` 授权

二进制未经签名，或在重新编译后签名被覆盖。执行重新签名并检查：

```sh
make sign
codesign --display --entitlements - build/capybara
```

### `no kernel image at ...` 或 `VZErrorDomain Code=1`

- 若 `capybara start` 拒绝了自定义的 `--kernel` 文件，请确认路径和文件格式是否为有效的 arm64 Linux 内核。
- 部分发行版提供的 EFI-stub PE 格式内核（文件头为 `MZ`，例如 Alpine netboot 的 `vmlinuz-virt`）虽然能通过魔数检查，但会被 `VZLinuxBootLoader` 以 `VZErrorDomain Code=1` 拒绝。请改用未封装的裸 arm64 `Image`。

### `status` 显示 `stopping`

前一次 `capybara stop` 正在等待访客机退出（最长 2 秒）。直接执行 `capybara start` 会等待旧 PID 文件清除（最长 3 秒）后再启动新的守护进程。

### `kubectl` 无法连接集群

capybara 仅运行单个 `dockerd` 实例，不提供 Kubernetes 集群。详见 [Docker 与 Compose 限制](compose.zh-CN.md#已知限制)。

## 收集诊断信息

提交 bug 报告时，建议附上以下命令的输出：

```sh
capybara version
capybara selftest
capybara stat
tail -50 ~/.capybara/capybara.log
```

`capybara selftest` 在不启动虚拟机的情况下测试宿主机代理环形缓冲区，有助于区分宿主机代理问题与访客机 / `dockerd` 问题。
