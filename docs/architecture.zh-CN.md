# 架构

capybara 由运行在 macOS 上的宿主机守护进程（`capybara`）以及运行在 Linux arm64 虚拟机内的 PID 1 进程（`guest/init.s`）组成。

## 代码布局

```text
src/cli/        子命令分发、参数解析、控制套接字客户端、doctor、镜像下载
src/daemon/     fork/exec 守护进程化、pid 文件、信号处理、事件循环、控制协议
src/vmm/        Objective-C 运行时封装、VZVirtualMachineConfiguration、静态 block
src/net/        kqueue 封装、环形缓冲区、连接表、数据代理、自检与压测
src/sys/        内存/字符串基础函数、日志、路径、可变参数 libc 封装、多语言
src/common/     结构体偏移、常量与平台后端接口
src/mcp/        独立的 capybara-mcp JSON-RPC stdio 服务器
guest/init.s    Linux arm64 PID 1（模块加载、挂载、chroot、vsock 中继）
```

## 进程模型

```text
capybara start
   |
   +-- fork() ------------------------------+
   |                                        |
   v (父进程)                                v (子进程)
 每 1 ms 轮询 control.sock（上限 1 秒），   setsid()，stdin -> /dev/null，
 打印 pid、设置 docker 上下文，             stdout/stderr -> capybara.log，
 退出 0                                     以 __daemon 参数 exec 自身、
                                            写入 pid 文件、进入事件循环
```

`capybara start` 在控制套接字响应后即返回（约 100 ms）；访客机引导、磁盘初始化与 `dockerd` 启动在守护进程后台异步完成。

子进程在 `fork()` 后使用内部命令 `__daemon` 重新 `exec` 自身，而不直接在子进程中启动虚拟机。原因在于 `Virtualization.framework` 拒绝在 `fork()` 继承了 Mach task 与 Foundation 运行时状态的进程里启动 VM（会返回 `VZErrorDomain Code=1`）。启动参数（`--kernel`、`--initrd`、`--cpus`、`--memory`、`--no-vm`）通过 `argv` 传递，复用同一套参数解析逻辑。

在 CLI 侧，`start` 会将 Docker 上下文切换结果缓存在 `~/.capybara/context-ok`，仅当 `~/.docker/config.json` 更新时才重新调用 `docker context use`。

## 线程与同步

守护进程自身只运行一个主线程用于 `kqueue` 事件循环，不创建任何 pthread。`Virtualization.framework` 使用独立的串行调度队列（`dispatch_queue_create("dev.capybara.vm", NULL)`），其完成回调运行在 libdispatch 工作线程上。

连接表只在 `kqueue` 线程上修改。当 `connectToPort:` 完成回调在虚拟机队列上触发时，回调仅写入对应槽位的文件描述符和状态字，然后通过 `kevent` 触发 ident 为 `1` 的 `EVFILT_USER`（`NOTE_TRIGGER`）事件（初始化时由 `capy_kq_arm_user` 注册）。

```text
VZ 调度队列                    kqueue 线程
-----------------              -------------
vsock 连接完成  ----------->   EVFILT_USER (ident 1)
写入 fd 与状态      唤醒       扫描槽位，将 CONNECTING 推进为 ACTIVE，
                               在访客机 fd 上注册 EVFILT_READ
```

`EVFILT_USER` / `NOTE_TRIGGER` 可在任意线程安全调用，因此代理数据路径无需互斥锁。

## 启动顺序

拉起守护进程之前，CLI 会先删除旧的 `~/.capybara/engine-ready` 标记文件，防止后续请求误判引擎已就绪。

`__daemon` 内部按以下顺序初始化：

1. `signals_install`：忽略 `SIGPIPE`；收到 `SIGTERM` 或 `SIGHUP` 时置位 `_capy_stop`。
2. `listen_unix(control.sock)`：最先绑定控制套接字，使父进程轮询尽快返回。
3. `listen_unix(docker.sock)`：在启动虚拟机前先绑定 Docker 数据套接字。
4. `kqueue` + `proxy_init`：注册两个监听套接字以及 `EVFILT_USER` 唤醒事件。
5. `vz_start`：构造 `VZVirtualMachineConfiguration` 并异步启动虚拟机，启动结果通过虚拟机队列回调。

由于 `docker.sock` 在访客机启动完成前就已接受连接，早期到达的 `docker` 请求会先缓存在 A 环中，槽位保持 `CONNECTING` 状态。代理在检测到 `~/.capybara/engine-ready` 存在前不会拨号 `vsock:2375`（该文件由访客机在 `docker version` 正常响应后写入），期间每 300 ms 重试一次，最多重试 300 次（90 秒），避免在 `dockerd` 尚未监听前连上中继而被立即关闭导致 EOF。

## 连接状态机

连接表包含 16 个固定槽位，每个槽位占 48 字节：

| 偏移 | 字段 | 说明 |
| --- | --- | --- |
| 0 | `client_fd` | 宿主机侧接受的客户端套接字描述符（空闲时为 `-1`） |
| 4 | `vsock_fd` | 访客机 vsock 描述符（未连接时为 `-1`） |
| 8 | `state` | `FREE`、`CONNECTING`、`ACTIVE` 或 `DEAD` |
| 12 | `flags` | EOF、背压与连接在途标志位 |
| 16 | `bytes_a` | 客户端到访客机方向的累计字节数 |
| 24 | `bytes_b` | 访客机到客户端方向的累计字节数 |
| 32 | `gen` | 16 位代际计数，每次槽位复用时递增 |
| 40 | `retries` | 引擎等待期间的 vsock 重试次数（上限 300） |

```text
        accept                  vsock 连接成功
FREE ----------> CONNECTING -------------------> ACTIVE
                     |  \                          |
        引擎未就绪：  |   \ 引擎就绪后连接失败        | 双向 EOF 且两环皆空
        每 300ms 重试 |    \                        v
                     |     v                     FREE
                     |    DEAD
                     +---> 最多重试 300 次（90 秒）
```

在 `CONNECTING` 状态期间，客户端读事件已注册，请求数据会预先读入 A 环。只有在 `engine-ready` 已存在后连接失败，槽位才会进入 `DEAD`；在此之前则继续按间隔重试。

## 数据路径与环形缓冲区

每个连接槽位拥有两个 32 KiB 环形缓冲区（A 环：客户端到访客机；B 环：访客机到客户端），启动时从 `.bss` 中的 1 MiB 静态池切分（`2 * 16 * 32 KiB`）。环形缓冲区结构为 `{buf, cap, mask, head, tail}`，使用单调递增的 32 位索引与 2 的幂次掩码，可读字节数直接等于 `tail - head`。

数据泵直接在缓冲区的连续区间上调用 `read` 和 `write`，不经过额外的临时缓冲区拷贝：

```text
read(src, ring_tail_span)     -> 推进 tail
write(dst, ring_head_span)    -> 推进 head
```

- **读事件（电平触发）**：当环形缓冲区写满时，摘除源描述符的 `EVFILT_READ`，待空间腾出后再重新挂载，避免 `kevent` 空转唤醒。
- **写事件（边沿触发）**：仅当 `write()` 返回 `EAGAIN` 时注册 `EVFILT_WRITE`（`EV_ADD | EV_CLEAR`），缓冲区排空后立即摘除。

## 事件标记

每个 `kevent` 通过 64 位 `udata` 字段携带路由信息：

```text
 63      32 31      16 15        0
+----------+-----------+-----------+
|   kind   |    gen    |   slot    |
+----------+-----------+-----------+
```

`kind` 取值为 `CONTROL`、`DOCKER`、`USER`、`C_RX`、`V_RX`、`C_TX` 或 `V_TX`。事件派发时会将 16 位 `gen` 与对应槽位当前代际号比对，若不匹配则直接丢弃，防止槽位复用后处理到旧连接的延迟事件。

## 静态内存布局

启动之后，capybara 自身不再调用 `malloc`。守护进程在 `.bss` 中预留的静态缓冲区包括：

- 1 MiB 环形缓冲池
- 1 KiB 连接表
- 4 KiB `kevent` 事件批次缓冲、4 KiB 控制回复缓冲与临时工作区

Foundation 与 `libobjc` 仅在构造虚拟机配置阶段进行一次堆分配。

## 关闭流程

收到控制套接字的 `STOP` 命令、`SIGTERM` 或 `SIGHUP` 时，`_capy_stop` 被置位。事件循环处理完当前批次后依次执行：

1. 删除 `control.sock` 与 `docker.sock`，使并发执行的 `capybara status` 立即返回未运行状态。
2. 调用 `vz_stop`：若虚拟机仍处于 `starting` 状态，先等待其状态稳定（避免 `VZErrorDomain` 非法状态转换异常）；若已为 `failed` 则直接视为已停止；否则请求关机并以 5 ms 步长最多等待 2 秒。
3. 删除 `capybara.pid`。

套接字与 PID 文件均由守护进程自行清理，只有在进程被 `SIGKILL` 强制终止时才会遗留文件；`listen_unix` 会在 `bind()` 前先 `unlink()` 清理残留套接字。
