# 架构

capybara 是一个宿主进程加一个访客机进程。下面讲的是这两者怎么接起来的。

## 进程模型

```
capybara start
   |
   +-- fork() ------------------------------+
   |                                        |
   v (父进程)                                v (子进程)
 1 ms 轮询控制套接字（上限 1 秒），        setsid()，stdin 接 /dev/null，
 打印 pid、选择 docker 上下文，            stdout/stderr 接 capybara.log，
 退出 0                                   exec 自己成 __daemon、写 pid、
                                          进入循环
```

`start` 在**控制套接字**能应答时就返回（约 100 ms），不是等访客机就绪。之后的
启动、引擎、磁盘都归守护进程；这期间来的 docker 客户端会等它（见下面的状态机）。

"exec 自己"不是装饰：fork 出来的子进程会继承一个 mach task 和一套 Foundation
运行时，Virtualization.framework 拒绝在那种进程里启动虚拟机，报一个光秃秃的
`VZErrorDomain Code=1`。只有从没 fork 过的进程才能拥有虚拟机。

配置通过 argv 传给 exec 出来的进程（`--kernel`、`--initrd`、`--cpus`、
`--memory`、`--no-vm`），所以守护进程用的是和用户命令完全同一条解析路径。

守护进程里我们只有一个线程，kqueue 循环占着它。Virtualization.framework 有自己
的串行调度队列（`dispatch_queue_create("dev.capybara.vm", NULL)`），完成回调跑在
libdispatch 的工作线程上。capybara 自己不创建任何 pthread。

值得直接说清楚的结论是：**连接表只在 kqueue 线程上被修改。** 虚拟机的完成回调
除了写入一个文件描述符和一个状态字、再敲一下门铃之外，从不碰它。

```
VZ 调度队列                    kqueue 线程
-------------                 ------------
连接完成      ---------->      ident 1 上的 EVFILT_USER
写 fd、状态   敲门铃           扫描槽位，CONNECTING -> ACTIVE，
                              给访客机 fd 挂上 EVFILT_READ
```

门铃是一个 kqueue 用户事件，由 `capy_kq_arm_user` 注册一次。带 `EVFILT_USER` /
`NOTE_TRIGGER` 的 `kevent` 可以从任何线程调用，也是数据路径里唯一的跨线程操作。

命令行这一侧还有一行值得记：docker 上下文的选择缓存在
`~/.capybara/context-ok`，只有 `~/.docker/config.json` 更新过才会重跑
`docker context use`，所以热启动不用付两次 docker CLI 的启动钱。

## 启动顺序

顺序很重要，而且不是最直觉的那种：

1. `signals_install` —— 忽略 SIGPIPE，SIGTERM 和 SIGHUP 置上 `_capy_stop`
2. `listen_unix(control.sock)` —— 控制面必须先能应答，因为命令行正在等它
3. `listen_unix(docker.sock)` —— 代理也要在访客机存在之前就开始接受连接
4. `kqueue` + `proxy_init` —— 注册两个监听和用户事件
5. `vz_start` —— 构造配置并启动访客机；立即返回，结果稍后从虚拟机队列回来

命令行在 spawn 守护进程**之前**会删掉上一次启动留下的 `engine-ready`，这样没有
客户端会被一个过期的标记服务。

启动过程中连上来的 Docker 客户端会被接受，它的第一个请求先缓冲进 a 环，等访客机
通道一出现就立刻服务。不会因为虚拟机没就绪就拒绝。

但有一件事决定这套能不能成立：代理**不会**在访客机说引擎就绪之前去拨 vsock 端口。
中继在启动第一秒就开始监听 2375，那时 dockerd 还不存在；连过去会成功，然后立刻被
挂断 —— Docker 客户端看到的就是 EOF。所以槽位保持 `CONNECTING`，每 300 ms 排一次
重试，直到 `<目录>/engine-ready` 出现；那个文件由访客机在 `docker version` 有应答
之后才写。一直等不到的客户端在 90 秒后收到 EOF，而不是永远挂着。

## 连接状态机

槽位结构 48 字节，共 16 个：

| 偏移 | 字段 | 含义 |
| --- | --- | --- |
| 0 | `client_fd` | 接受的宿主套接字，未使用时为 -1 |
| 4 | `vsock_fd` | 访客机通道，连上之前为 -1 |
| 8 | `state` | FREE / CONNECTING / ACTIVE / DEAD |
| 12 | `flags` | EOF、背压和"连接在途"标志 |
| 16 | `bytes_a` | 客户端到访客机，供 `status` 使用 |
| 24 | `bytes_b` | 访客机到客户端 |
| 32 | `gen` | 代数，槽位复用时递增 |
| 40 | `retries` | 引擎启动期间的 vsock 拨号次数，上限 300 |

```
        accept                  vsock 连接成功
FREE ----------> CONNECTING -------------------> ACTIVE
                     |  \                          |
        引擎未就绪：  |   \ 引擎就绪后连接失败        | 双向 EOF 且两个环都空
        重试(300ms)  |    \                        v
                     |     v                     FREE
                     |    DEAD
                     +---> 回到 CONNECTING，最多 300 次（90 秒）
```

`CONNECTING` 不是干等的候车室：客户端的读事件已经挂上了，数据正在往 a 环里填。
这就是启动期间发出的请求能活下来的原因。拨号失败只有在引擎就绪之后才意味着槽位
结束；访客机还在启动时，它只是预期内的答案，槽位会重试。

## 数据路径

每条连接两个环形缓冲区，各 32 KiB，启动时从一块静态的 1 MiB `.bss` 里切出来。
环的结构是 `{buf, cap, mask, head, tail}`，索引是 32 位单调递增的，容量取 2 的
幂，可读量就是 `tail - head`，回绕自动成立。

数据泵从不往临时缓冲区里拷：

```
read(fd, ring_tail_span)      -> 一次系统调用直接读进环
write(dst, ring_head_span)    -> 一次系统调用直接从环写出
advance_tail / advance_head
```

`read` 和 `write` 直接作用在环的连续区间上，所以一段数据两次系统调用，常见情况下
没有 `memcpy`。

**读事件是电平触发。** 环满了就把读侧摘掉，而不是让它一直挂着。这就是"卡住的
传输"和"空转的循环"之间的区别：一个电平触发的读事件如果推进不了，每次
`kevent` 都会把它再报一次。

**写事件是边沿触发**（`EV_ADD | EV_CLEAR`），只在写真的返回 `EAGAIN` 之后挂上，
环一空就摘掉。

## 事件标记

每个 kevent 的 `udata` 是这么排的：

```
 63      32 31      16 15        0
+----------+-----------+-----------+
|   种类   |    代数    |   槽位    |
+----------+-----------+-----------+
```

种类有 `CONTROL`、`DOCKER`、`USER`、`C_RX`、`V_RX`、`C_TX`、`V_TX`。光有槽位号
不够：连接还活着时排队的事件，可能在那条连接释放之后才被投递，所以派发时会比对
代数，过期的直接丢掉。这是每个做连接复用的代理都必须回答的 ABA 问题，这里的答案
是 16 个比特。

## 内存

启动之后不再分配。进程的常驻集就是 Mach-O 镜像加上：

* 1 MiB 环形池
* 1 KiB 连接表
* 4 KiB 事件批次，4 KiB 控制回复与临时缓冲

从不调用 `malloc`；进程里唯一的堆属于 Foundation 和 libobjc，它们在构造虚拟机配置
时分配一次，之后再也不分配。

## 关闭

控制套接字上的 `STOP`、SIGTERM、SIGHUP 都会置上 `_capy_stop`。循环跑完当前这一批
事件，然后：

1. 先删掉两个套接字文件 —— 访客机退出等待期间连上来的 `status` 必须立刻拿到
   "没在运行"，而不是连到一个没人服务的套接字；
2. `vz_stop` —— 如果机器还在 `starting`，先等它落定（否则 VZ 会抛
   "Invalid virtual machine state transition"），把 `failed` 当成已经停下，然后
   请求停机，按 5 ms 步进最多等两秒；
3. 删掉 pid 文件 —— 后面的 `start` 就是等它消失。

套接字和 pid 文件由守护进程自己清理，而不是命令行，所以只有 `kill -9` 之后再
启动这一种情况会留下残留文件，而 `listen_unix` 在 bind 之前会先 unlink，正好处理
这种情况。
