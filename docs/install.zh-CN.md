# 安装

capybara 仅支持运行 macOS 13 及以上版本的 Apple Silicon Mac。可以通过 Homebrew、发布包安装脚本或源码编译进行安装。

以上方式均只安装宿主机程序，不包含 Linux 访客机镜像。首次执行 `capybara start` 时，程序会自动从对应版本的 GitHub Release 下载 `vmlinuz` 和 `initramfs.cpio.gz`（合计约 110 MiB）到 `~/.capybara/`。如需使用自定义内核或 initramfs，可通过 `--kernel` 与 `--initrd` 指定（参见[构建与发布](building.zh-CN.md#内核镜像校验)）。

## 环境要求

| 项目 | 要求 |
| --- | --- |
| 宿主机 | Apple Silicon（`arm64`），macOS 13 或更新版本 |
| Docker CLI | `docker`、Compose v2 插件（`docker compose version`）与 Buildx（`docker buildx version`） |
| Homebrew 或源码编译 | Xcode 命令行工具（`xcode-select --install`） |
| 发布包安装 | `curl`、`tar`、`shasum` |
| 首次启动 | 可访问网络，用于下载约 110 MiB 访客机镜像 |

不支持 Intel Mac（`x86_64`）：宿主机二进制为 arm64 架构，且所使用的 `Virtualization.framework` 特性需要 Apple Silicon。可执行 `uname -m` 确认，输出应为 `arm64`。

## Homebrew

formula 位于 `NezhaCyber/homebrew-tap`，不在 `homebrew-core` 中。安装前需要先添加并信任该 tap：

```sh
brew tap NezhaCyber/tap
brew trust NezhaCyber/tap
brew install capybara
```

也可以在信任 tap 后通过完整名称直接安装：

```sh
brew trust NezhaCyber/tap
brew install NezhaCyber/tap/capybara
```

未添加 tap 直接执行 `brew install capybara` 会提示 `No available formula with the name "capybara"`；未执行 `brew trust` 时，Homebrew 会拒绝加载来自未受信任第三方 tap 的 formula。

Homebrew formula 会在本机从源码编译 `capybara` 和 `capybara-mcp`，并在本地为 `capybara` 附加虚拟化授权签名。由于二进制是在本机编译生成的，不会触发 macOS 的 Gatekeeper 隔离检查。

## 发布包安装

### 使用安装脚本

```sh
curl -fsSL https://raw.githubusercontent.com/NezhaCyber/capybara/main/packaging/install.sh | sh
```

脚本会查询最新 Release、下载压缩包与 `SHA256SUMS`、校验 SHA-256，随后将 `capybara` 和 `capybara-mcp` 安装到 `/usr/local/bin`（可通过 `CAPYBARA_PREFIX` 修改），并清除 `com.apple.quarantine` 扩展属性。

`install.sh` 支持的环境变量：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `CAPYBARA_VERSION` | 最新版本 | 安装指定版本（例如 `0.2.3`） |
| `CAPYBARA_PREFIX` | `/usr/local` | 安装前缀（二进制放入 `$PREFIX/bin`） |
| `CAPYBARA_REPO` | `NezhaCyber/capybara` | GitHub 仓库（`owner/name`） |
| `CAPYBARA_BASE` | GitHub Release 地址 | 自定义下载基址（需同时指定 `CAPYBARA_VERSION`） |

### 手动安装

```sh
version=0.2.3
base="https://github.com/NezhaCyber/capybara/releases/download/v$version"

curl -LO "$base/capybara-$version-arm64.tar.gz"
curl -LO "$base/SHA256SUMS"
shasum -a 256 -c SHA256SUMS

tar -xzf "capybara-$version-arm64.tar.gz"
sudo install -d /usr/local/bin
sudo install -m 0755 "capybara-$version-arm64/bin/capybara" /usr/local/bin/capybara
sudo install -m 0755 "capybara-$version-arm64/bin/capybara-mcp" /usr/local/bin/capybara-mcp
sudo xattr -d com.apple.quarantine /usr/local/bin/capybara /usr/local/bin/capybara-mcp
```

## 源码编译

```sh
git clone https://github.com/NezhaCyber/capybara.git
cd capybara
make
make sign
sudo make install
```

`make` 会构建 `build/capybara` 和 `build/capybara-mcp`；`make sign` 会对 `build/capybara` 执行 ad-hoc 签名并附加 `com.apple.security.virtualization` 授权。缺少签名时，`Virtualization.framework` 会拒绝启动虚拟机。每次重新编译都会覆盖原签名，需再次执行 `make sign`。

## 验证安装

```sh
capybara version
codesign --display --entitlements - "$(command -v capybara)"
```

第二条命令的输出应包含 `com.apple.security.virtualization`。若提示未签名，请重新执行 `make sign` 并安装。

随后可运行 `capybara doctor` 检查 Docker CLI、Compose 插件、访客机镜像、守护进程与 Docker 上下文状态。

## Gatekeeper 与签名

预编译的发布包使用 ad-hoc 签名（`codesign -s -`）附加 `capybara.entitlements`，未经 Apple Developer ID 公证。通过浏览器或 `curl` 下载的二进制会被 macOS 标记 `com.apple.quarantine`，从而被 Gatekeeper 拦截。清除隔离属性：

```sh
sudo xattr -d com.apple.quarantine /usr/local/bin/capybara
```

`install.sh` 已自动执行这一步；通过 Homebrew 本地编译安装时不会产生隔离属性。

## 不支持的包管理器

| 包管理器 | 状态 | 说明 |
| --- | --- | --- |
| `apt`、`dnf`、`pacman` | 不支持 | Linux 宿主机没有 `Virtualization.framework`，详见[平台支持与远程访问](platforms.zh-CN.md) |
| Chocolatey、winget、scoop | 不支持 | Windows 宿主机没有 `Virtualization.framework`，详见[平台支持与远程访问](platforms.zh-CN.md) |
| Termux（Android） | 不支持 | Android/Termux 无法运行 macOS 虚拟化监控器，可通过 SSH 远程访问 Mac 宿主机 |
| MacPorts、Nix | 暂未提供 | 理论上可与 Homebrew 一样从源码构建，目前尚无维护中的包 |

## 升级

Homebrew 用户：

```sh
brew upgrade capybara
```

发布包用户重新运行 `install.sh` 即可覆盖安装最新版本。升级不会改动 `~/.capybara/` 目录，已下载的访客机镜像与磁盘数据均会保留。

## 卸载

如果守护进程正在运行，先停止，再删除二进制与状态目录：

```sh
capybara stop
brew uninstall capybara        # 或：sudo rm -f /usr/local/bin/capybara /usr/local/bin/capybara-mcp
rm -rf ~/.capybara             # pid 文件、套接字、日志、内核、initramfs 与 disk.img
```

如需将 Docker 上下文切回默认并移除 `capybara` 上下文：

```sh
docker context use default
docker context rm capybara
```
