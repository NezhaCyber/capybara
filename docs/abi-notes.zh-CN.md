# ARM64 ABI 笔记

本页记录本仓库汇编代码所依赖的 Darwin AArch64（`arm64-apple-darwin`）与 Linux AArch64（`aarch64-unknown-linux-gnu`）ABI 细节。

## 可变参数必须通过栈传递（Darwin）

Apple arm64 ABI 规定所有可变参数均放在栈上，不通过通用寄存器传递。macOS 上的 `fcntl` 与 `open` 均属于可变参数函数。

将第三个参数放在 `x2` 中是错误的：

```asm
    mov     x2, #O_NONBLOCK     // 错误：fcntl 从 [sp] 读取第三个参数
    bl      _fcntl
```

`fcntl` 会读取 `[sp]` 处的随机值，甚至可能返回成功但描述符仍保持阻塞模式。应按照 clang 的调用序列建立完整栈帧记录：

```asm
    sub     sp, sp, #32
    stp     x29, x30, [sp, #16]
    add     x29, sp, #16
    mov     x8, x2
    str     x8, [sp]            // 可变参数槽位在 [sp]
    bl      _fcntl
    ldp     x29, x30, [sp, #16]
    add     sp, sp, #32
    ret
```

缺少 `x29`/`x30` 栈帧记录可能在动态延迟绑定路径触发 `SIGILL`。所有可变参数封装均位于 `src/sys/libc.s`。

## `___error` 返回的是指针

在 Darwin 上，`errno` 通过以下函数获取：

```c
int *___error(void);
```

必须解引用返回的指针，而不能直接将 `x0` 当作错误码返回：

```asm
_cb_errno:
    stp     x29, x30, [sp, #-16]!
    bl      ___error
    ldr     w0, [x0]
    ldp     x29, x30, [sp], #16
    ret
```

## 外部导入的数据符号必须经由 GOT 加载

`adrp`/`add` 只能寻址当前镜像内部定义的符号。引用外部动态库中的数据符号必须通过 GOT 加载：

```asm
    adrp    x21, __NSConcreteGlobalBlock@GOTPAGE
    ldr     x21, [x21, __NSConcreteGlobalBlock@GOTPAGEOFF]
```

注意双下划线前缀：C 符号 `_NSConcreteGlobalBlock` 在 Mach-O 中的符号名为 `__NSConcreteGlobalBlock`。

## 指针表必须放在 `__DATA,__const`

将包含地址的表放在 `__TEXT,__const` 中会在链接阶段报错 `Found illegal text-relocations`，因为 dyld 无法对只读代码页执行重定位：

```asm
.section __DATA,__const
L_state_tab:
    .quad L_s_idle
    .quad L_s_running
```

字符串字面量本身可以继续保留在 `__TEXT,__const`。

## 不要使用 `.equ` 定义字符串常量

写成 `.equ CAPY_DIR, ".capybara"` 会导致 Apple 集成汇编器在每个目标文件中生成绝对符号，触发 `ld: warning: '...o' has malformed LC_DYSYMTAB`。`.equ` 只用于数值常量，字符串常量应放在 `.s` 文件的标号下。

## 手工构造静态 Objective-C 全局 Block

Objective-C block 的 ABI 布局：

```text
struct Block_layout        isa @0, flags @8, reserved @12, invoke @16,
                           descriptor @24                       (32 字节)
struct Block_descriptor    reserved @0, size @8, copy @16, dispose @24
```

将 `flags` 设为 `BLOCK_IS_GLOBAL`（`0x10000000`）后，`_Block_copy` 会原样返回 block 指针而不复制，从而允许在 `.bss` 中静态存放 block，无需堆分配及 copy/dispose 辅助函数。

对于 `connectToPort:` 完成回调，capybara 在连续数组 `_capy_blocks` 中为每个代理槽位分配一个 32 字节的 block，并在回调中通过 block 自身地址（`x0`）反推出槽位编号：

```asm
    adrp    x9, _capy_blocks@PAGE
    add     x9, x9, _capy_blocks@PAGEOFF
    sub     x10, x0, x9
    lsr     x19, x10, #5        // 槽位索引 = (block_ptr - base) / 32
```

## 类方法接收者必须经过 `objc_getClass`

`objc_msgSend` 会将接收者（`x0`）的第一个字作为 `isa` 指针解引用。直接把 `"VZVirtualMachine"` 这样的 C 字符串传给 `objc_msgSend` 会在 `objc_msgSend` 内崩溃。调用类方法前必须先通过 `objc_getClass` 获取类对象（封装在 `src/vmm/objc.s` 的 `capy_cls_msg0` 中）。

## Darwin 与 Linux 结构体及系统调用差异

| 项目 | Darwin（arm64） | Linux（aarch64） |
| --- | --- | --- |
| `sockaddr_un` | `sun_len` @0、`sun_family` @1、`sun_path` @2 | `sun_family` @0、`sun_path` @2 |
| `bind` 地址长度 | `2 + strlen(path) + 1` | `2 + strlen(path) + 1` |
| `struct kevent` | 64 字节（`ext[4]` 位于偏移 32） | 不适用 |
| 系统调用约定 | `svc #0x80`（经 `libSystem` 调用） | `svc #0`，系统调用号放 `x8` |
| 创建目录 | `mkdir` | `mkdirat`（系统调用号 34，无 `mkdir`） |

在 Darwin 上，`sun_len` 表示整个套接字地址结构的字节长度。

## 被调用者保存寄存器与栈对齐

- `x19`–`x28` 与 `d8`–`d15` 为被调用者保存寄存器，`x0`–`x18` 为调用者保存寄存器。任何跨 `bl` 使用 `x19`–`x28` 的函数都必须先保存再恢复。
- 每次执行 `bl` 时，`sp` 必须保持 16 字节对齐。

## Linux ARM64 访客机细节（`guest/init.s`）

- 使用通用的 `asm-generic/unistd.h` 系统调用号（`read` 63、`write` 64、`mount` 40、`socket` 198、`clone` 220）。
- 仅带 `SIGCHLD` 且不带 `CLONE_VM` 的 `clone` 等价于 `fork()`；父子进程通过返回值区分（子进程为 `0`）。
- `struct sockaddr_vm`：`family`（`u16` @0）、`reserved1`（`u16` @2）、`port`（`u32` @4）、`cid`（`u32` @8）；端口字段按网络字节序存储（写入前执行 `rev`）。
- 中继子进程退出时必须调用 `exit`（93）而非 `exit_group`（94），避免结束中继时连带终止 PID 1。
