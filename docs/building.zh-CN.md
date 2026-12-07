# 构建与发布

## 构建依赖

- Apple Silicon Mac，macOS 13 或更新版本
- Xcode 命令行工具（`clang`、`as`、`ld`、`codesign`）
- 可选：`ld.lld`（仅 `make guest` 链接访客机 ELF 二进制时需要）
- 可选：Python 3（用于 `make site`、`make site-check`、`make mcp-test`、`tools/mkinitramfs.py`）与 Pillow（用于 `make shots`）
- 可选：V 编译器 0.5.x 与 clang，用于桌面客户端（`make gui-build`、`make gui-app`、`make gui-test`、`make gui`）

整个构建系统仅使用 `make`，不依赖第三方包管理器，包含 23 个宿主机汇编文件（`src/*/*.s`，不含 `src/mcp/`）、3 个 MCP 服务器汇编文件（`src/mcp/*.s`）以及 1 个访客机 init 文件（`guest/init.s`）。在 Linux、Termux（Android）与 Windows 上，便携 C11 宿主机通过 `make PLAT=linux|termux|windows` 构建；本页其余内容介绍 macOS arm64 汇编构建。

## Make 目标

```text
make            # 打印全部目标
make all        # 构建 build/capybara 与 build/capybara-mcp
make host       # 仅构建 build/capybara
make mcp        # 仅构建 build/capybara-mcp
make sign       # 为 build/capybara 附加虚拟化授权 ad-hoc 签名
make test       # 运行单元测试（36 项）与集成测试（48 项）
make mcp-test   # 运行 capybara-mcp 的脚本化 JSON-RPC 测试
make qa         # 运行测试并输出体积、内存、启动与吞吐报告
make guest-obj  # 将 guest/init.s 汇编为 ELF arm64 目标文件（build/guest/init.o）
make guest      # 静态链接访客机 ELF init（需要 PATH 中存在 ld.lld）
make site       # 生成 docs/*.html、docs/zh/*.html 与 docs/assets/style.css
make site-check # 校验已提交的 HTML 与 Markdown 同步且无失效链接
make shots      # 重新生成 docs/captures/*.txt 与 docs/images/*.png
make dist       # 打包 build/dist/capybara-<version>-arm64.tar.gz 与 SHA256SUMS
make install    # 安装 capybara 与 capybara-mcp 至 $(DESTDIR)/usr/local/bin
make gui-build  # 构建 V 桌面客户端至 build/capybara-gui
make gui-app    # 由客户端二进制与图标组装 build/Capybara.app
make gui-test   # 运行客户端的 ABI、标签与 mock 删除测试
```

## 链接的框架与符号

| 符号 | 所在库 / 框架 | 用途 |
| --- | --- | --- |
| `_objc_msgSend`、`_sel_registerName` | `libobjc` | 调用 `Virtualization.framework` 与 Foundation 方法 |
| `_NSSetUncaughtExceptionHandler` | `Foundation` | 记录未捕获的 Objective-C 异常 |
| `_dispatch_queue_create` | `libSystem`（`libdispatch`） | 虚拟机串行调度队列 |
| `__NSConcreteGlobalBlock` | `libsystem_blocks` | 静态全局 Objective-C block 的 `isa` 指针 |
| `VZ*` 类 | `Virtualization.framework` | 虚拟机配置与生命周期管理 |

`__NSConcreteGlobalBlock` 属于外部动态库导入的数据符号，必须通过 `@GOTPAGE` / `@GOTPAGEOFF` 加载，不能直接使用 `adrp`/`add`（详见 [ARM64 ABI 笔记](abi-notes.zh-CN.md#外部导入的数据符号必须经由-got-加载)）。

`capybara-mcp` 仅链接 `CoreFoundation`（供 `src/sys/i18n.s` 读取系统区域设置），不链接 `Virtualization.framework`。

## 签名与虚拟化授权

无论是否启用沙箱，`Virtualization.framework` 都要求启动虚拟机的进程拥有 `com.apple.security.virtualization` 授权。`make sign` 会通过 ad-hoc 签名应用 `capybara.entitlements`：

```sh
codesign --force --sign - --entitlements capybara.entitlements build/capybara
```

缺少授权时，虚拟机配置仍可通过 `validateWithError:`，但启动阶段会报错：

```text
The process doesn't have the "com.apple.security.virtualization" entitlement.
```

每次重新编译都会覆盖原二进制并清除签名，因此重新构建后必须再次运行 `make sign`。未签名二进制为 142 KiB，ad-hoc 签名额外增加约 18 KiB（磁盘上共 160 KiB）。

## 内核镜像校验

`capybara start` 默认加载 `~/.capybara/vmlinuz`（或 `--kernel` 指定路径）。首次运行且未指定 `--kernel` 时会自动下载发布版内核与 initramfs。

在 fork 守护进程前，`capybara start` 会检查内核文件的前 64 字节：

| 魔数字节 | 格式 |
| --- | --- |
| `1f 8b` | gzip 压缩内核 |
| `MZ` | EFI-stub 内核 |
| 偏移 `0x38` 处为 `41 52 4d 64` | 裸 arm64 `Image` 头 |

不符合上述特征的文件会在调用 `VZLinuxBootLoader` 前被拒绝（否则框架会抛出 Objective-C 异常）。需要注意，EFI-stub PE 内核（`MZ`）虽能通过魔数检查，但会被 `VZLinuxBootLoader` 以 `VZErrorDomain Code=1` 拒绝，应使用裸 arm64 `Image`。

## 构建访客机 Initramfs

`guest/init.s` 的编译目标为 `aarch64-unknown-linux-gnu`：

```sh
make guest-obj   # 生成 build/guest/init.o（ELF 64-bit LSB relocatable, aarch64）
make guest       # 以 -static -nostdlib -e _start 链接 build/guest/init（需要 ld.lld）
```

`tools/mkinitramfs.py` 可直接在 macOS 上生成 gzip 压缩的 `newc` cpio 归档，无需容器环境：

```sh
tools/mkinitramfs.py -o build/guest/initramfs.cpio.gz \
    --dirs /proc /sys /dev /mnt/host mods \
    --file build/guest/init:/init \
    --tree <distro-rootfs>:/rootfs \
    --tree <modules>:/mods
```

initramfs 目录结构：

```text
/init            静态链接的 guest/init.s 二进制（PID 1）
/mods            与目标内核 vermagic 完全匹配的模块（vsock、virtio-net、failover）
/proc /sys /dev  空挂载点目录
/mnt/host        capyfs VirtioFS 挂载点
/rootfs          包含 /etc/capybara-boot.sh 的 Alpine 根文件系统
```

打包注意事项：

- `/mods` 中的内核模块必须与所引导内核的 `vermagic` 完全一致，否则 `finit_module` 会拒绝加载 `vsock` 和 `virtio-net`，导致中继无法监听。
- 必须在 `--dirs` 中显式包含 `mods` 目录项，确保 cpio 中先创建父目录再解包 `mods/*.ko`。

## 文档站点

`docs/` 与 `docs/zh/` 下的 HTML 页面由 `tools/build_site.py` 根据 Markdown 源文件生成并提交至仓库，GitHub Pages 可直接发布 `/docs` 目录（`docs/.nojekyll` 用于禁用 Jekyll 处理）。

修改文档时请只编辑 Markdown 源文件，然后重新生成并校验：

```sh
make site
make site-check
```

`build_site.py` 会检查所有相对路径 `href` 和 `src` 在磁盘上是否存在；若已提交的 HTML 落后于 Markdown，`make site-check` 会返回非零退出码。

## 持续集成（CI）

`.github/workflows/ci.yml` 给每个目标一个任务：

| 任务 | 运行环境 | 说明 |
| --- | --- | --- |
| `changes` | `ubuntu-latest` | 判断是否改动了非文档文件，纯文档提交跳过构建任务 |
| `docs` | `ubuntu-latest` | 运行 `make site-check`，并检查所有工作流文件（含 `.gitlab-ci.yml`）的 YAML 语法 |
| `build-macos` | `${{ vars.CAPYBARA_MACOS_RUNNER \|\| 'macos-15' }}` | 构建 `capybara` 与 `capybara-mcp`、签名、汇编 `guest/init.s`、运行 `make test` 与 `make mcp-test`、执行 `make dist` 打包 |
| `build-gui` | `${{ vars.CAPYBARA_MACOS_RUNNER \|\| 'macos-15' }}` | 安装 V 编译器，构建 `build/capybara-gui` 与 `build/Capybara.app`，运行 `make gui-test`，并上传 `capybara-gui-macos-arm64.tar.gz` |
| `build-linux` | `ubuntu-latest`、`ubuntu-24.04-arm` | 在两种架构上构建并测试可移植 C 宿主机，并打包 |
| `build-termux` | `ubuntu-latest` | 用宿主编译器构建并测试 Termux 目标 |
| `build-windows` | `windows-latest` | 用 `gcc` 构建并测试 Win32 目标，打包 zip |

`.gitlab-ci.yml` 是给 GitLab 镜像用的同一套流水线：Linux 的构建、测试与文档任务跑在共享 runner 上，打包只在打标签时运行；V 客户端是手动的 `gui:macos` 任务，需要打了 `macos` 标签的自托管 runner（允许失败，所以没有该 runner 的镜像流水线仍然是绿的）。

如需将构建切换到自托管的 Apple Silicon runner，在仓库设置中注册 runner 并配置仓库变量：

```sh
gh variable set CAPYBARA_MACOS_RUNNER --body self-hosted
```

## 发版流程

1. 更新 `src/cli/main.s` 中的 `L_version`（例如 `capybara 0.2.3\n`）。
2. 本地执行 `make test`、`make mcp-test` 与 `make site-check`。
3. 打标签并推送：
   ```sh
   git tag -a v0.2.3 -m v0.2.3
   git push origin v0.2.3
   ```
4. 发布工作流（`.github/workflows/release.yml`）会在 arm64 macOS 上构建、签名、校验标签与 `L_version` 一致、运行测试、发布 `capybara-<version>-arm64.tar.gz` 与 `SHA256SUMS` 至 GitHub Release，并在任务摘要中打印源码归档 SHA-256。
5. 将新的 `url` 与 `sha256` 更新至 `packaging/homebrew/capybara.rb`，并同步到 `NezhaCyber/homebrew-tap` 仓库的 `Formula/capybara.rb`。
