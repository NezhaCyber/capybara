# 性能数据

本页所有数据均由 `make qa`（`tools/qa.sh`）实测生成。

## 实测记录

测试环境：Apple M2，macOS 26.7.2（arm64），2026-12-08 使用 `make qa` 实测：

| 指标 | 实测结果 |
| --- | --- |
| 已签名二进制（`build/capybara`） | 160 KiB |
| 未签名二进制 | 142 KiB（ad-hoc 签名约占 18 KiB） |
| 静态内存预留（`.bss`） | 1,082 KiB |
| 守护进程空闲 RSS（`--no-vm`） | 约 8 MiB |
| `capybara start` 至控制套接字就绪 | 58 ms |
| `capybara status` 往返耗时（含进程启动） | 9.3 ms |
| 代理环形路径吞吐（`capybara bench`） | 约 846 MiB/s |

## 吞吐测试说明

`capybara bench` 向本地 socketpair 写入 16 MiB 数据，经由真实代理的 `capy_fill` 与 `capy_flush` 穿过 32 KiB 环形缓冲区，并在另一端读回：

```text
write() -> A 环 -> write()
```

受笔记本 CPU 调度波动影响，单次实测结果通常在 585–868 MiB/s 之间浮动。

该指标仅反映宿主机代理环形缓冲路径本身，不包含：

- `dockerd` 解压镜像层的速度
- VirtioFS 文件传输速度
- 访客机内核或 `dockerd` 启动时间
- Docker HTTP 协议处理开销

## 内存组成说明

- **`.bss`（1,082 KiB）**：包含静态环形缓冲池（`2 * 16 * 32 KiB = 1 MiB`）、1 KiB 连接表、`kevent` 批次缓冲及控制/临时缓冲区。加载时预留虚拟地址空间，按需缺页分配物理页。
- **空闲 RSS（`--no-vm` 下约 8 MiB）**：主要来自进程加载时映射的系统框架（`Foundation`、`Virtualization.framework`、`libobjc`）。实际运行虚拟机时，总内存还会加上通过 `--memory` 分配给访客机的内存。
- **磁盘体积（160 KiB）**：142 KiB Mach-O 代码与数据，加上约 18 KiB 的 ad-hoc 签名代码目录与分页哈希。

## 未纳入压测的访客机指标

访客机启动至 `engine-ready`（已初始化磁盘上通常约 15–20 秒，首次格式化 `disk.img` 时更长）、镜像拉取、容器启动与 Compose 构建强烈依赖网络、磁盘与镜像本身，因此未包含在 `make qa` 中。

## 本地复现

```sh
git clone https://github.com/NezhaCyber/capybara.git
cd capybara
make && make sign
make qa
```

`make qa` 会在隔离的 `/tmp/capy-qa.*` 目录下以 `--no-vm` 启动临时守护进程、执行测量并在结束后自动停止，不会修改 `$HOME/.capybara`。
