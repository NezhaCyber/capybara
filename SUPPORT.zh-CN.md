# 支持

## 反馈渠道

| 需求 | 入口 |
| --- | --- |
| 一般使用咨询 | [GitHub Discussions](https://github.com/NezhaCyber/capybara/discussions) |
| 可复现的 Bug | [提交 Bug Issue](https://github.com/NezhaCyber/capybara/issues/new?template=bug_report.yml) |
| 功能建议 | [提交功能请求 Issue](https://github.com/NezhaCyber/capybara/issues/new?template=feature_request.yml) |
| 安全漏洞 | [私密安全报告](SECURITY.zh-CN.md) |
| 代码贡献 | [CONTRIBUTING.zh-CN.md](CONTRIBUTING.zh-CN.md) |

如果仓库未开启 Discussions，可直接提交 issue。

## 提问前建议检查

先查阅[故障排查](docs/troubleshooting.zh-CN.md)，并运行以下命令收集信息：

```sh
capybara version
capybara doctor
capybara selftest
tail -40 ~/.capybara/capybara.log
```

`capybara selftest` 在不启动虚拟机的情况下测试宿主机代理，有助于区分宿主机代理问题和虚拟机 / `dockerd` 问题。

## 提交时建议附带

- `capybara version` 输出
- `sw_vers -productVersion` 与 `uname -m`
- 安装方式（Homebrew、发布包或源码编译）
- 实际执行的完整命令与输出
- `~/.capybara/capybara.log` 相关片段（若涉及引擎启动失败，一并附上 `~/.capybara/dockerd.log`）

## 支持范围

本项目由社区维护，不提供商业 SLA，issue 通常在一周内尽力处理。

仅对最新发布版本提供修复与支持；提交问题前请先在最新版本上确认是否仍可复现。

### 不在处理范围内

- 生产环境或服务器部署（capybara 仅用于本地开发与测试，采用无状态设计，并非 Docker、Podman 或 Colima 的替代品）
- Docker（`dockerd`）、`containerd` 或 `runc` 自身的 bug（应反馈给对应上游）
- 通过 `--kernel` / `--initrd` 自行提供的自定义内核或 initramfs
- macOS、`Virtualization.framework` 或第三方工具本身的问题
- 将 Linux、Windows 或 Termux 用作宿主机（详见[平台支持与远程访问](docs/platforms.zh-CN.md)）

## English

[SUPPORT.md](SUPPORT.md)
