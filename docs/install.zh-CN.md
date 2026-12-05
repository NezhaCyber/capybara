# 安装

capybara 是一个 macOS 宿主守护进程。只有一个受支持的目标 —— Apple Silicon、
macOS 13 以上 —— 而把它装到那台机器上有三种方式：Homebrew、发布包、自己编译。

三种方式都不装访客机：第一次 `capybara start` 会从同一个发布页下载内核和
initramfs（约 110 MiB，只下一次）。没有单独的"装访客机"步骤。想把内核换回自己
的，仍然可以用 `--kernel PATH` 和 `--initrd PATH`；见[构建](building.md#kernel-image)。

## 环境要求

| | |
| --- | --- |
| 宿主机 | Apple Silicon（arm64），macOS 13 以上 |
| Homebrew / 源码 | Xcode 命令行工具（`xcode-select --install`） |
| 发布包 | 只要有 `curl` 和 `tar` |
| 第一次启动 | 能联网，用来下载约 110 MiB 的访客机镜像 |

不支持 Intel Mac：Virtualization.framework 需要 Apple Silicon。用 `uname -m`
确认，输出必须是 `arm64`。

## Homebrew

```
brew tap NezhaCyber/tap
brew trust NezhaCyber/tap
brew install capybara
```

`brew trust` 不是可选项：第三方 tap 没被信任之前，Homebrew 会拒绝加载 formula，报的是

```
Error: Refusing to load formula nezhacyber/tap/capybara from untrusted tap
```

一行完成 tap 与安装也一样，信任这一步同样绕不过去：

```
brew trust NezhaCyber/tap
brew install NezhaCyber/tap/capybara
```

**只敲 `brew install capybara` 是不行的。** formula 放在
`NezhaCyber/homebrew-tap`，不在 homebrew-core 里，所以没 tap 之前 Homebrew 根本
不知道这个名字存在，只会回一句 `No available formula with the name "capybara"`
并建议你装 `payara` —— 那是完全不同的东西。

formula 会在你的机器上从源码编译并本地签名。这不是偷懒 —— 这是唯一完全绕开
Gatekeeper 的路径，因为本地编译出来的二进制从来没有被下载过，也就从来没有被
打上隔离属性。

## 发布包

```
curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
```

脚本会找到最新版本、下载、用发布页上的 `SHA256SUMS` 校验，全部通过之后才安装。
装完会清掉隔离属性 —— 临时签名的二进制必须这一步，脚本也不会把这步藏起来。

想自己一步一步做：

```
version=0.1.6
base="https://github.com/NezhaCyber/capybara/releases/download/v$version"

curl -LO "$base/capybara-$version-arm64.tar.gz"
curl -LO "$base/SHA256SUMS"
shasum -a 256 -c SHA256SUMS

tar -xzf "capybara-$version-arm64.tar.gz"
sudo install -d /usr/local/bin
sudo install -m 0755 "capybara-$version-arm64/bin/capybara" /usr/local/bin/capybara
sudo xattr -d com.apple.quarantine /usr/local/bin/capybara
```

## 源码编译

```
git clone https://github.com/NezhaCyber/capybara
cd capybara
make
make sign
sudo make install
```

只跑 `make`，得到的是一个没有签名的二进制：它能构造出虚拟机配置，然后被框架
拒绝。`make sign` 才是把 `com.apple.security.virtualization` 打进去的那一步。
重新编译会让签名失效，所以每次改完都要重新签。

## 验证

```
capybara version
codesign --display --entitlements - "$(command -v capybara)"
```

第二条命令应该打印出一个包含 `com.apple.security.virtualization` 的字典。如果
它说 `code object is not signed at all`，就把那个二进制重新 `make sign` 一次。

## Gatekeeper

二进制是临时签名（`codesign -s -`），没有经过公证。macOS 会给任何下载来的文件
打上隔离属性，而临时签名过不了 Gatekeeper 的公证检查，所以下载来的副本需要手动
清掉：

```
xattr -d com.apple.quarantine /usr/local/bin/capybara
```

`install.sh` 会帮你做这一步。Homebrew 不需要，因为它是从源码编译的。

真正的公证需要 Developer ID 证书和 Apple 账号。如果哪天这个项目要发给"不该读
这一节"的人，那就是要改的地方 —— 发布流程里签名那一步已经是独立的，替换掉就行。

## 我们不发布的包

| 包管理器 | 为什么不行 |
| --- | --- |
| `apt`、`dnf`、`pacman` | Linux 宿主机上没有 Virtualization.framework。这个项目里的 Linux 部分是访客机，不是安装目标 —— 完整论证见[平台支持](platforms.zh-CN.md) |
| Chocolatey、winget、scoop | 同理，Windows 上没有 |
| MacPorts、Nix | 可行，都会像 Homebrew formula 一样从源码编译；目前还没有 |

访客机也不是拿来装的东西。`guest/init.s` 编译成启动虚拟机用的 initramfs，它
从来不在宿主机上运行。

### Termux 与 Android

Termux 是 Linux arm64 用户态，capybara 的访客机那一半也是 Linux arm64，所以
误会很好理解 —— 但宿主这一半驱动的是 Virtualization.framework，而它只存在于
macOS。Android 上没有这个项目能驱动的 VMM，所以那边没有守护进程可装，安装脚本
也会主动拒绝，而不是留一个跑不起来的二进制。

真要支持 Termux，需要的是：把 CLI 拆成一个可移植的客户端，通过 TCP 或 SSH 连到
仍然跑在 Mac 上的守护进程。控制协议每条连接只有一行文本，客户端可以做得很小
—— 但今天没有远程传输层，加一层属于设计变更，不是打包变更。在 Mac 这边做完
之前，它不在计划里。

## 升级

```
brew upgrade capybara
```

或者重跑安装脚本，它总是取最新版本。状态目录 `~/.capybara` 不会被动，所以正在
用的配置能活过升级。

## 卸载

```
brew uninstall capybara        # 或者：sudo rm /usr/local/bin/capybara
rm -rf ~/.capybara             # pid 文件、套接字、日志、内核、initramfs、磁盘镜像
```

## 发版（维护者）

确认 `src/cli/main.s` 里的版本号就是你要发的版本之后：

```
make test
git tag -a v0.1.6 -m v0.1.6
git push origin v0.1.6
```

发布流程会：

1. 在 arm64 运行器上编译并签名
2. 标签和二进制里的版本号对不上就拒绝继续
3. 跑测试套件
4. 打包 `capybara-<version>-arm64.tar.gz` 并生成 `SHA256SUMS`
5. 建 GitHub Release 并把两个文件挂上去
6. 在任务摘要里打印源码包的 `sha256`，给 Homebrew formula 用

把那个哈希填进 `packaging/homebrew/capybara.rb`，推进 tap，`brew` 用户就能拿到
新版本了。
