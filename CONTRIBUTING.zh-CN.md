# 贡献指南

capybara 把汇编、虚拟机监控器和套接字代理放在同一个仓库里。这里的要求不是“写得巧”，
而是“别人十分钟能看懂”。

## 动手之前

| | |
| --- | --- |
| Bug | 用 bug 模板开 issue |
| 安全漏洞 | 先看 [SECURITY.zh-CN.md](SECURITY.zh-CN.md)，绝不要开公开 issue |
| 新功能 | 先开 issue 讨论，答案可能是“不做” |
| 文档错字 | 直接发 pull request |

比错字更大的改动，请先开 issue 说明你打算怎么做。为一段话争论，比为一条分支争论便宜。

## 先让它跑起来

```sh
git clone https://github.com/NezhaCyber/capybara
cd capybara
make            # build/capybara，未签名
make sign       # 用虚拟化授权做临时签名
make test       # 36 项单元检查，然后 42 项集成检查
```

环境要求只有两样：Apple Silicon 上的 macOS，以及 Xcode 命令行工具。没有别的了 —— 不
需要包管理器，不需要 Swift，也不需要 Rust。

只跑 `make`，得到的二进制能构造出虚拟机配置，然后被框架拒绝，因为少了授权。
`make sign` 是开发循环的一部分，不是发版步骤。

其他目标：

```sh
make site        # 从 markdown 重新生成 docs/*.html
make site-check  # 提交的 HTML 过期时失败
make shots       # 重新生成 docs/images 里的终端图片
make dist        # 发布用的压缩包
make guest-obj   # 把 guest/init.s 汇编成 ELF arm64
```

## 代码在哪

```
src/cli/       命令分发、参数、控制客户端
src/daemon/    fork/setsid、pid 文件、信号、事件循环、控制协议
src/vmm/       objc 胶水、VZ 配置、block 字面量
src/net/       kqueue、环形缓冲区、连接表、数据泵
src/sys/       mem/str、日志、路径、可变参数 libc 封装
src/common/    结构体偏移、常量、后端接口
guest/init.s   Linux arm64 PID 1
tests/         unit.c 与 run.sh
tools/         站点生成器、录制、图片渲染
```

## 汇编约定

下面这些不是风格偏好，而是这棵树能跑起来的原因。

* **用了就保存。** `x19`–`x28`、`d8`–`d15` 跨调用有效，`x0`–`x18` 不保证。哪个函数把
  值放在 `x21` 里跨过 `bl`，它就得保存 `x21`，哪怕这个函数只有十几条指令。
* **每次 `bl` 时 `sp` 保持 16 字节对齐。**
* **文件内的局部标号要唯一。** `.Lfoo` 跨文件冲突时不会报错。
* **取地址用 `adrp`/`add` 配 `@PAGE`/`@PAGEOFF`。** 引用其他动态库里的**数据**要用
  `@GOTPAGE`，见 `src/vmm/objc.s`。
* **可变参数调用把多余参数放在栈上。** `fcntl`、`open` 之类都走 `src/sys/libc.s`。
  新增之前先看 [docs/abi-notes.md](docs/abi-notes.md)。

关于注释：

* 函数上方写一小段，说清它承诺什么，而不是它怎么实现
* 不要横幅注释、不要分隔线、不要 `// ----`
* 不要写只复述下一行指令的注释
* 看起来很可疑、其实是对的代码，才是最该写注释的地方

```asm
// int capy_fill(int idx /w0/, int dir /w1/)
// Read from the source fd into the ring until short, EAGAIN or ring full.
_capy_fill:
```

不要这样写：

```asm
// ==================== FILL ====================
// This function fills the ring buffer.
// r0 = index
// r1 = direction
_capy_fill:
```

## 测试

只改行为的话，至少要配一样测试：

* 纯函数：在 `tests/unit.c` 里加一项检查，链接真实目标文件，不要用 C 重写一遍
* 二进制行为：在 `tests/run.sh` 里加一项检查
* 代理数据路径：在 `capybara selftest` 里加一个用例

推之前先跑 `make test`。只加行为、不加测试的 pull request 会被要求补上。

## 文档

markdown 是源文件，`docs/` 下的 HTML 是生成的。

```sh
make site        # 改完任何 .md 之后
make site-check  # CI 跑的就是这个
```

每个页面都有英文和中文两版（中文在 `docs/zh/`）。改了面向用户的页面，请两版一起改；
如果你只改了英文，就在 pull request 里说明中文版需要跟进。

## 提交信息

一个提交只做一件事，信息要写清楚改了什么、为什么改：

```
net: disarm the read event when the ring is full

A full ring left the read side armed, so kevent returned the same event
forever and the loop spun. The read event is now dropped when the ring
cannot take more and re-armed after the flush drains it.
```

不要写 `fix bug`，也不要用文字把 diff 再描述一遍：diff 已经说清楚改了什么。

## Pull request

模板会问你跑了哪些命令。请填上实际输出，不要填形容词。评审可能会要求补测试、缩小
改动，或者删掉一条注释。

## 会被拒绝的改动

* 在没有虚拟机监控器后端的情况下做 Linux 或 Windows 构建，见
  [docs/platforms.zh-CN.md](docs/platforms.zh-CN.md)
* 让 `make` 依赖包管理器里的第三方依赖
* 手工修改生成的文件
* 只是把整棵树重新排版一遍的纯注释 pull request
* 让守护进程变大、却给不出实测理由的功能

## English

[CONTRIBUTING.md](CONTRIBUTING.md)
