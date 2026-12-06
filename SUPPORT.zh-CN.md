# 支持

去哪儿问、该带什么，都写在这一页。开口之前先看一眼。

## 找对门

| 你想要 | 去哪儿 |
| --- | --- |
| 先确认是不是出问题了 | [讨论区](https://github.com/NezhaCyber/capybara/discussions) |
| 报告可复现的 bug | [开 issue](../issues/new?template=bug_report.yml) |
| 提一个改动建议 | [开 issue](../issues/new?template=feature_request.yml) |
| 报告安全漏洞 | [私密报告](SECURITY.zh-CN.md)，绝不要开公开 issue |
| 贡献代码 | [CONTRIBUTING.zh-CN.md](CONTRIBUTING.zh-CN.md) |

讨论区需要先在仓库设置里开启，否则链接打不开。真打不开就开 issue，会有人帮你转过去。

## 提问之前

三条命令能回答大部分问题：

```sh
capybara version
capybara selftest
tail -40 ~/.capybara/capybara.log
```

`selftest` 不需要访客机就能跑通代理，所以“它失败”和“启动虚拟机之后才失败”是两种
不同的 bug。请说明你遇到的是哪一种。

## 要带什么

* `capybara version` 的输出
* `sw_vers -productVersion` 和 `uname -m`
* 你是怎么装的：Homebrew、发布包，还是源码编译
* 你敲的确切命令和它的输出，直接粘贴就好
* 如果涉及守护进程，附上 `~/.capybara/capybara.log`

## 支持力度

这是一个小项目，没有支持合同。现实情况是这样：

| | |
| --- | --- |
| issue 分诊 | 有人有空的时候处理，通常一周内 |
| 提问 | 尽力而为，也可能别的用户先回答 |
| 安全 | 时间线见 [SECURITY.zh-CN.md](SECURITY.zh-CN.md) |
| 商业支持 | 没有 |

如果没人回复，通常是因为：给的信息不够复现、文档里已经有答案，或者话题不在范围内
（Linux、Windows、Termux，见[平台支持](docs/platforms.zh-CN.md)）。

## 支持的版本

只有最新的发布版本会拿到修复和回答。如果你还在旧版本上，请先在当前版本复现再提。

## 这里不处理什么

* Docker 或 containerd 自身的 bug。这些属于上游；但如果 capybara 让它们变得可以被
  触达，请告诉我们
* 你自己提供的 Linux 内核或 initramfs
* macOS 本身、Virtualization.framework，以及第三方工具
* 把 Linux、Windows、Termux 当作宿主机。[平台支持](docs/platforms.zh-CN.md) 写了
  原因和代价

## English

[SUPPORT.md](SUPPORT.md)
