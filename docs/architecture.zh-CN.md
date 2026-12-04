# 架构

capybara 是一个宿主进程加一个访客机进程。下面讲的是这两者怎么接起来的。

## 进程模型

```
capybara start
   |
   +-- fork() ------------------------------+
   |                                        |
   v (父进程)                                v (子进程)
 最多等 2 秒，等控制套接字               setsid()，stdin 接 /dev/null，
 起来，打印 pid，退出 0                  stdout/stderr 接 capybara.log，
                                        写 pid 文件，进入循环
```

`capybara start` 不会重新 exec 自己。fork 发生在任何 Objective-C 对象存在之前、
任何调度队列创建之前，所以子进程是从一张白纸开始，自己把虚拟机搭起来。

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

## 启动顺序

顺序很重要，而且不是最直觉的那种：

1. `signals_install` —— 忽略 SIGPIPE，SIGTERM 和 SIGHUP 置上 `_capy_stop`
2. `listen_unix(control.sock)` —— 控制面必须先能应答，因为命令行正在等它
3. `listen_unix(docker.sock)` —— 代理也要在访客机存在之前就开始接受连接
4. `kqueue` + `proxy_init` —— 注册两个监听和用户事件
5. `vz_start` —— 构造配置并启动访客机；立即返回，结果稍后从虚拟机队列回来

启动过程中连上来的 Docker 客户端会被接受，它的第一个请求先缓冲进 a 环，等访客机
通道一出现就立刻服务。不会因为虚拟机没就绪就拒绝。

## 连接状态机

槽位结构 48 字节，共 16 个：

| 偏移 | 字段 | 含义 |
| --- | --- | --- |
| 0 | `client_fd` | 接受的宿主套接字，未使用时为 -1 |
| 4 | `vsock_fd` | 访客机通道，连上之前为 -1 |
| 8 | `state` | FREE / CONNECTING / ACTIVE / DEAD |
| 12 | `flags` | EOF 与背压标志 |
| 16 | `bytes_a` | 客户端到访客机，供 `status` 使用 |
| 24 | `bytes_b` | 访客机到客户端 |
| 32 | `gen` | 代数，槽位复用时递增 |

```
        accept                  vsock 连接成功
FREE ----------> CONNECTING -------------------> ACTIVE
                     |                             |
                     | 连接失败                     | 双向 EOF 且两个环都空
                     v                             v
                   DEAD ----------------------> FREE
```

`CONNECTING` 不是干等的候车室：客户端的读事件已经挂上了，数据正在往 a 环里填。
这就是启动期间发出的请求能活下来的原因。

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
* 4 KiB 事件批次、1 KiB 事件缓冲

从不调用 `malloc`；进程里唯一的堆属于 Foundation 和 libobjc，它们在构造虚拟机配置
时分配一次，之后再也不分配。

## 关闭

控制套接字上的 `STOP`、SIGTERM、SIGHUP 都会置上 `_capy_stop`。循环跑完当前这一批
事件，然后：

1. `vz_stop` —— 请虚拟机停下，最多等两秒，等不到也继续
2. 删掉两个套接字文件
3. 删掉 pid 文件

套接字和 pid 文件由守护进程自己清理，而不是命令行，所以只有 `kill -9` 之后再
启动这一种情况会留下残留文件，而 `listen_unix` 在 bind 之前会先 unlink，正好处理
这种情况。
