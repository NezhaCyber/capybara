#!/usr/bin/env python3
"""Generate src/mcp/text.s and src/mcp/mcp_text.inc.

Two languages, one table. Every payload the server can say out loud exists
twice -- English and Chinese -- and is selected at runtime by the same locale
logic the CLI uses (src/sys/i18n.s). Payload *names* (tool, prompt, resource
identifiers) stay identical in both languages, because a model may have seen a
call recorded in the other one; only prose changes.

Run from the repo root:

    python3 tools/gen_mcp_text.py

The output is committed, so a checkout builds without python3 present.
"""

import json

WIDTH = 96


def d(o):
    return json.dumps(o, separators=(",", ":"), ensure_ascii=False)


empty_schema = {"type": "object", "properties": {}, "additionalProperties": False}

schemas = {
    "start": {"type": "object",
              "properties": {
                  "cpus": {"type": "integer", "minimum": 1, "maximum": 32},
                  "memory": {"type": "integer", "minimum": 512, "maximum": 262144}},
              "additionalProperties": False},
    "logs": {"type": "object",
             "properties": {
                 "lines": {"type": "integer", "minimum": 1, "maximum": 2000}},
             "additionalProperties": False},
}

# name, schema key, description in each language
TOOLS = [
    ("capybara_version", None,
     "Print the installed capybara version. Run this first to confirm the binary is on PATH.",
     "打印已安装的 capybara 版本。先跑它，确认二进制在 PATH 上。"),
    ("capybara_doctor", None,
     "Check the whole chain: docker CLI, compose plugin, buildx, guest image, daemon, the "
     "capybara socket and the docker context. Prints the fix next to anything missing. Start "
     "here when something does not work.",
     "逐项检查整条链路：docker CLI、compose 插件、buildx、访客机镜像、守护进程、capybara "
     "套接字和 docker context。缺什么就把修复命令印在旁边。出问题先跑它。"),
    ("capybara_status", None,
     "Report daemon state: whether the guest is running, its pid, vCPU count and memory.",
     "报告守护进程状态：访客机是否在运行、pid、vCPU 数和内存。"),
    ("capybara_start", "start",
     "Start the guest VM and the socket proxy. Returns in about 100 ms; the first docker command "
     "waits for the engine. cpus and memory size the guest and only take effect at start time.",
     "启动访客机和套接字代理，约 100 ms 就返回；第一条 docker 命令会等引擎就绪。cpus 和 "
     "memory 决定访客机尺寸，只在启动时生效。"),
    ("capybara_stop", None,
     "Ask the guest to stop. The docker context stays on capybara afterwards, so docker commands "
     "fail loudly instead of hitting another daemon.",
     "让访客机停机。之后 docker context 仍然停在 capybara，所以 docker 命令会明确报错，"
     "而不是连到别的守护进程上。"),
    ("capybara_ps", None,
     "List the containers the guest engine knows about, through the capybara socket.",
     "列出访客机引擎认识的容器，走的是 capybara 的套接字。"),
    ("capybara_stat", None,
     "One block of numbers: memory, uptime, connection count and the paths in use.",
     "一块数字：内存、运行时长、连接数，以及正在使用的路径。"),
    ("capybara_logs", "logs",
     "Tail the host log and the guest console, which share one file at ~/.capybara/capybara.log.",
     "读 ~/.capybara/capybara.log 的尾部；宿主机日志和访客机控制台就在这一个文件里。"),
    ("capybara_selftest", None,
     "Drive the socket proxy over a socketpair, without a VM. A failure here is a proxy bug, not "
     "an environment problem.",
     "用 socketpair 驱动套接字代理，不需要虚拟机。这里失败说明是代理的 bug，不是环境问题。"),
    ("capybara_bench", None,
     "Push 16 MiB through the proxy and report MiB/s. Measures the host-side data path only, not "
     "image pulls or container starts.",
     "往代理里推 16 MiB 并报告 MiB/s。只测宿主机侧的数据路径，不测拉镜像和启动容器。"),
    ("capybara_help", None,
     "Print the full command line help, including every option.",
     "打印完整的命令行帮助，包含所有选项。"),
]

ARG_DESC = {
    "cpus": ("vCPU count, default 4", "vCPU 数，默认 4"),
    "memory": ("guest memory in MiB, not GiB: 8 GiB is 8192, default 4096",
               "访客机内存，单位 MiB 不是 GiB：8 GiB 要写 8192，默认 4096"),
    "lines": ("trailing lines to return, default 80", "返回最后多少行，默认 80"),
}


def tools_json(lang):
    out = []
    for name, schema_key, en, zh in TOOLS:
        schema = empty_schema
        if schema_key:
            schema = json.loads(json.dumps(schemas[schema_key]))
            for arg in list(schema["properties"]):
                schema["properties"][arg]["description"] = ARG_DESC[arg][0 if lang == "en" else 1]
        out.append({"name": name, "description": en if lang == "en" else zh,
                    "inputSchema": schema})
    return {"tools": out}


PROMPTS = [
    ("setup", "Install capybara and get the first container running on this Mac",
     "在这台 Mac 上装好 capybara，并跑起第一个容器"),
    ("troubleshoot", "Work out why docker cannot reach the capybara socket",
     "查清楚 docker 为什么连不上 capybara 的套接字"),
    ("size-the-guest", "Pick --cpus and --memory for this machine",
     "给这台机器挑 --cpus 和 --memory"),
]

RESOURCES = [
    ("capybara://reference/commands", "Command reference", "命令参考",
     "Every capybara command, its options and what it changes",
     "capybara 的每条命令、每个选项，以及它改变了什么"),
    ("capybara://reference/config", "Configuration and paths", "配置与路径",
     "Where state lives, what can be configured, and what cannot",
     "状态放在哪、哪些能配置、哪些不能"),
    ("capybara://reference/troubleshooting", "Troubleshooting", "排错",
     "The known failure modes and the fix for each",
     "已知的失败形态，以及每一种的修法"),
    ("capybara://reference/mcp", "MCP wiring", "MCP 接线",
     "How to add this server to a client",
     "怎么把这个服务器接进客户端"),
]


def prompts_json(lang):
    return {"prompts": [{"name": n,
                         "description": en if lang == "en" else zh,
                         "arguments": []} for n, en, zh in PROMPTS]}


def resources_json(lang):
    out = []
    for uri, name_en, name_zh, desc_en, desc_zh in RESOURCES:
        out.append({"uri": uri,
                    "name": name_en if lang == "en" else name_zh,
                    "description": desc_en if lang == "en" else desc_zh,
                    "mimeType": "text/markdown"})
    return {"resources": out}


PROMPT_BODIES = {}

PROMPT_BODIES["setup"] = (
    """Help me get capybara running on this Mac.

Work in this order, and stop to report as soon as a step fails.

1. capybara_version. If it fails, capybara is not installed. Say so, and offer
   the Homebrew route: brew tap NezhaCyber/tap, brew trust NezhaCyber/tap,
   brew install capybara. The tap has to be trusted before the formula loads.
2. capybara_doctor. Each line is one link in the chain. For a missing item,
   quote the install command the tool prints, and nothing more.
3. capybara_start, with cpus and memory chosen for this machine. Ask for the
   RAM and core count if you cannot see them. The guest image downloads on
   first run, about 110 MiB, once.
4. Verify, do not assume: capybara_status, capybara_ps, and the guest console
   lines in capybara_logs.

Report only what the commands actually printed. Do not call a step done
because the documentation says it should work.""",
    """帮我把这台 Mac 上的 capybara 跑起来。

按这个顺序做，哪一步失败就停下来汇报，不要接着猜。

1. capybara_version。它失败说明没装，直接讲清楚，并给出 Homebrew 路线：
   brew tap NezhaCyber/tap、brew trust NezhaCyber/tap、brew install capybara。
   第三方 tap 必须先 trust，否则 formula 加载不了。
2. capybara_doctor。每一行都是链路上的一环；缺哪一项，就把它打印出来的安装命令
   原样给出，不要自己编。
3. capybara_start，cpus 和 memory 按这台机器来定。看不到内存和核数就先问用户。
   第一次运行会下载访客机镜像，约 110 MiB，只下一次。
4. 验证，不要假设：capybara_status、capybara_ps，以及 capybara_logs 里访客机
   控制台那几行。

只汇报命令真实打印出来的内容。文档说“应该能用”不算做完。""")

PROMPT_BODIES["troubleshoot"] = (
    """docker cannot reach capybara. Work out why, in this order.

1. capybara_status. Not running means start it. Running means the proxy is up
   and the fault is on the guest or engine side.
2. capybara_selftest. It drives the proxy over a socketpair with no VM. A
   failure here is a proxy bug; a pass narrows the problem to the guest.
3. capybara_logs with lines=200. Look for the engine-ready marker, EOF on a
   client connection, and the guest network line.
4. capybara_doctor. It checks the docker context and the CLI plugins, the two
   things people forget. A context that is not capybara explains the symptom
   on its own: docker is talking to another daemon or to nothing.
5. If everything passes, the answer is in what the failing docker command
   printed. Ask for it rather than guessing.

Name the command that produced the evidence for your conclusion.""",
    """docker 连不上 capybara，按这个顺序查。

1. capybara_status。没在跑就启动它；在跑说明代理是好的，问题在访客机或引擎那一侧。
2. capybara_selftest。它不需要虚拟机，直接用 socketpair 驱动代理。这里失败是代理的
   bug；通过了就把问题缩小到访客机那边。
3. capybara_logs，lines 给 200。看 engine-ready 标记、客户端连接上的 EOF，以及
   访客机网络地址那一行。
4. capybara_doctor。它检查 docker context 和 CLI 插件，这两样最容易被忘掉。context
   不是 capybara 的话，症状本身就能解释：docker 在跟另一个守护进程说话，或者根本没在
   说话。
5. 全都通过时，答案就在那条失败的 docker 命令的输出里。去要那段输出，不要猜。

说明你的结论是哪条命令给出的证据。""")

PROMPT_BODIES["size-the-guest"] = (
    """Choose cpus and memory for this capybara guest.

Defaults are 4 vCPU and 4096 MiB. memory is MiB, not GiB: 8 GiB is 8192.
Neither can be changed while the daemon runs; stop it first.

Rules of thumb:
- leave at least half of physical RAM to macOS, so on a 16 GiB machine the
  guest should not exceed 8192
- builds (compose build, npm install) need more than running containers do;
  6144 is a reasonable floor for builds
- vCPUs above half the physical core count rarely help
- disk is not a flag: the engine disk is fixed at 32 GiB, sparse, at
  ~/.capybara/disk.img

If you do not know the machine, ask for RAM and core count, then give exactly
one command line to run.""",
    """给这台 capybara 访客机挑 cpus 和 memory。

默认 4 vCPU、4096 MiB。memory 的单位是 MiB 不是 GiB：8 GiB 写 8192。守护进程在跑的
时候这两项改不了，得先停。

经验值：
- 至少给 macOS 留一半物理内存，所以 16 GiB 的机器上访客机不要超过 8192
- 要构建（compose build、npm install）就比只跑容器要得多；构建场景 6144 是底线
- vCPU 超过物理核数的一半，收益通常看不出来
- 磁盘不是参数：引擎盘固定 32 GiB，稀疏，位于 ~/.capybara/disk.img

不知道机器配置就问用户内存和核数，然后只给一条要执行的命令行。""")

RES_BODIES = {}

RES_BODIES["commands"] = (
    """# capybara commands

  capybara start [options]
  capybara stop
  capybara status
  capybara ps
  capybara stat
  capybara version
  capybara selftest
  capybara doctor
  capybara bench
  capybara help

## start

Boots the guest and the socket proxy. Returns in about 100 ms, before the
guest is up: the first docker command waits for the engine instead of failing
with EOF. Downloads the guest image on first run, about 110 MiB, once.

  --cpus N        vCPU count, 1-32, default 4
  --memory MB     guest memory in MiB, not GiB. Default 4096; 8 GiB is 8192
  --kernel PATH   arm64 kernel image, default <state>/vmlinuz
  --initrd PATH   initramfs, default <state>/initramfs.cpio.gz
  --no-vm         start the daemon and both sockets without booting the guest

Sizes are fixed at start time. To change them, stop first: while the daemon is
running, start only reports that it is already running.

## stop

Asks the guest to stop. The docker context stays on capybara, so later docker
commands fail with a missing socket rather than silently reaching a different
daemon. Switch back with: docker context use default

## status, ps, stat

status  the two things people ask first: is it running, and how big is it
ps      containers the guest engine knows about
stat    memory, uptime, connection count and paths, one block

Field names stay English in every locale: they are a scripting interface.

## version, help

version prints one line: capybara <version>.
help prints the full option list.

## selftest, bench

selftest  drives the proxy over a socketpair with no VM. A failure is a proxy
          bug, not an environment problem
bench     pushes 16 MiB through the proxy and reports MiB/s; host-side data
          path only

## doctor

Checks the whole chain and prints the fix next to anything missing: docker
CLI, compose plugin, buildx, guest image, daemon, the capybara socket, and the
docker context. Exit code is non-zero when something is missing.""",
    """# capybara 命令

  capybara start [选项]
  capybara stop
  capybara status
  capybara ps
  capybara stat
  capybara version
  capybara selftest
  capybara doctor
  capybara bench
  capybara help

## start

启动访客机和套接字代理。大约 100 ms 就返回，那时访客机还没起来：第一条 docker 命令
会等引擎就绪，而不是直接报 EOF。第一次运行会下载访客机镜像，约 110 MiB，只下一次。

  --cpus N        vCPU 数，1-32，默认 4
  --memory MB     访客机内存，单位 MiB 不是 GiB。默认 4096；8 GiB 写 8192
  --kernel PATH   arm64 内核镜像，默认 <状态目录>/vmlinuz
  --initrd PATH   initramfs，默认 <状态目录>/initramfs.cpio.gz
  --no-vm         只起守护进程和两个套接字，不启动访客机

尺寸在启动时定死。要改就先停：守护进程在跑的时候，start 只会告诉你它已经在运行。

## stop

让访客机停机。docker context 仍然停在 capybara，所以之后的 docker 命令会因为找不到
套接字而报错，而不是悄悄连到别的守护进程。要切回去：docker context use default

## status、ps、stat

status  大家最先问的两件事：在不在跑，有多大
ps      访客机引擎认识的容器
stat    内存、运行时长、连接数和路径，一块给你

字段名在任何语言环境下都用英文：那是给脚本解析的接口。

## version、help

version 打印一行：capybara <版本号>。
help 打印完整的选项列表。

## selftest、bench

selftest  不需要虚拟机，用 socketpair 驱动代理。失败是代理的 bug，不是环境问题
bench     往代理里推 16 MiB，报告 MiB/s；只测宿主机侧的数据路径

## doctor

把整条链路查一遍，缺什么就把修法印在旁边：docker CLI、compose 插件、buildx、访客机
镜像、守护进程、capybara 套接字和 docker context。有缺项时退出码非零。""")

RES_BODIES["config"] = (
    """# Paths and configuration

Everything lives under ~/.capybara:

  docker.sock    DOCKER_HOST=unix://$HOME/.capybara/docker.sock
  control.sock   line protocol: STATUS, PS, STAT, STOP, READY
  capybara.log   host log and guest console in one file
  dockerd.log    engine log, written inside the guest
  disk.img       engine disk: 32 GiB, sparse, ext4, created on first start
  pid            daemon pid, removed when the daemon stops cleanly
  engine-ready   written by the guest once docker version answers
  context-ok     cache: the docker context has already been switched

## Docker context

capybara start switches the docker context to capybara and stop leaves it
there on purpose. Switch back with: docker context use default

## Language

The CLI reads LC_ALL, LC_MESSAGES, LANG, then the macOS locale, then English.
A non-Chinese locale stays English even on a Chinese machine: the explicit
setting wins. status, ps and stat keys are always English.

## What cannot be configured

There is no config file. Sizes are flags, paths are fixed under the state
directory, and the engine disk has no size option. That is deliberate: a
config file would be a second source of truth for values the daemon already
reports.""",
    """# 路径与配置

所有东西都在 ~/.capybara 下：

  docker.sock    DOCKER_HOST=unix://$HOME/.capybara/docker.sock
  control.sock   行协议：STATUS、PS、STAT、STOP、READY
  capybara.log   宿主日志和访客机控制台，同一个文件
  dockerd.log    引擎日志，写在访客机里
  disk.img       引擎盘：32 GiB，稀疏，ext4，首次启动时创建
  pid            守护进程 pid，干净停机后删除
  engine-ready   访客机在 docker version 有应答之后写入
  context-ok     缓存：docker context 已经切换过了

## Docker context

capybara start 会把 docker context 切到 capybara，stop 之后故意留在那里。要切回去：
docker context use default

## 语言

命令行依次读 LC_ALL、LC_MESSAGES、LANG，再取 macOS 的区域设置，最后才用英文。非中文
的区域设置即使在中文本机上也是英文：显式设定优先。status、ps 和 stat 的键名永远是
英文。

## 哪些东西不能配

没有配置文件。尺寸是参数，路径固定在状态目录下，引擎盘没有大小选项。这是故意的：
配置文件会成为第二个事实来源，而守护进程本来就会报告这些值。""")

RES_BODIES["troubleshooting"] = (
    """# Troubleshooting

## buildx plugin not found, falling back to the classic builder

Compose cannot find the buildx plugin. Install it and link it where the docker
CLI looks:

  brew install docker-buildx
  mkdir -p ~/.docker/cli-plugins
  ln -sfn "$(brew --prefix)/opt/docker-buildx/bin/docker-buildx" \\
          ~/.docker/cli-plugins/docker-buildx
  docker buildx version

## failed to parse platform : "" is an invalid OS component

The classic builder leaves $BUILDPLATFORM empty. Fix buildx first.

## failed to solve: Canceled: context canceled

The build ran out of guest memory, or the client was interrupted. Stop,
restart with a larger --memory (8192 or more), and exclude node_modules and
.git with .dockerignore.

## docker compose cannot reach the engine

Either the context is not capybara or the daemon is not running. Check in that
order: docker context ls, capybara status, capybara start.

## docker commands fail with EOF after a wait

The guest did not bring the engine up within 90 seconds. Run capybara doctor,
then read ~/.capybara/capybara.log and ~/.capybara/dockerd.log.

## Published ports are not reachable on 127.0.0.1

Ports are bound inside the guest; the host does not forward them yet. Use the
guest address from the log line: [guest] INFO :: guest network <addr>

## kubectl cannot reach a cluster

capybara runs one Docker daemon, not a Kubernetes cluster. Unsupported.

## Everything fails and the binary is new

Run capybara selftest. It needs no VM. If it fails, the problem is in the
proxy, not in your setup.""",
    """# 排错

## 报 buildx plugin not found，退回 classic builder

Compose 找不到 buildx 插件。把它装好，链到 docker CLI 会去找的位置：

  brew install docker-buildx
  mkdir -p ~/.docker/cli-plugins
  ln -sfn "$(brew --prefix)/opt/docker-buildx/bin/docker-buildx" \\
          ~/.docker/cli-plugins/docker-buildx
  docker buildx version

## 报 failed to parse platform : "" is an invalid OS component

classic builder 下 $BUILDPLATFORM 是空的。先修好 buildx。

## 报 failed to solve: Canceled: context canceled

构建把访客机内存用光了，或者客户端被中断。停掉，用更大的 --memory（8192 或更多）
重启，并用 .dockerignore 排除 node_modules 和 .git。

## docker compose 连不上引擎

要么 context 不是 capybara，要么守护进程没在跑。按这个顺序看：docker context ls、
capybara status、capybara start。

## docker 命令等一会儿之后报 EOF

访客机没能在 90 秒内把引擎拉起来。跑 capybara doctor，然后看
~/.capybara/capybara.log 和 ~/.capybara/dockerd.log。

## 发布端口在 127.0.0.1 上访问不到

端口绑在访客机内部，宿主机还没有做转发。用日志里那行访客机地址：
[guest] INFO :: guest network <addr>

## kubectl 连不上集群

capybara 只跑一个 Docker 守护进程，不是 Kubernetes 集群。不支持。

## 什么试都不行，而且这个二进制刚装

跑 capybara selftest。它不需要虚拟机。它失败说明问题在代理，不在你的配置。""")

RES_BODIES["mcp"] = (
    """# MCP wiring

The server is a separate binary: capybara-mcp, built by make mcp and installed
next to capybara. It speaks JSON-RPC 2.0 over stdin and stdout, one object per
line. No network, no config file, no daemon of its own.

## Claude Desktop

Add this to ~/Library/Application Support/Claude/claude_desktop_config.json:

  {"mcpServers":{"capybara":{"command":"/usr/local/bin/capybara-mcp"}}}

capybara-mcp --print-config prints exactly that, with the real absolute path.

## What the model gets

  tools       one per capybara command, plus a log tail
  prompts     setup, troubleshoot, size-the-guest
  resources   capybara://reference/commands, /config, /troubleshooting, /mcp

## Finding the capybara binary

In this order: $CAPYBARA_BIN, the directory this executable sits in, then
PATH. Install both binaries side by side and there is nothing to configure.

## Why a separate binary

The MCP server never loads Virtualization.framework and never touches the VM.
It runs capybara as a child process like any other client, so a bug here
cannot take the daemon down with it.""",
    """# MCP 接线

服务器是单独的二进制：capybara-mcp，由 make mcp 构建，和 capybara 装在一起。它在
stdin 和 stdout 上说 JSON-RPC 2.0，一个对象一行。不联网、没有配置文件、没有自己的
守护进程。

## Claude Desktop

把下面这段加进 ~/Library/Application Support/Claude/claude_desktop_config.json：

  {"mcpServers":{"capybara":{"command":"/usr/local/bin/capybara-mcp"}}}

capybara-mcp --print-config 打印的就是这段，路径是本二进制的真实路径。

## 模型拿到什么

  tools       一个命令一个工具，外带一个日志尾部
  prompts     setup、troubleshoot、size-the-guest
  resources   capybara://reference/commands、/config、/troubleshooting、/mcp

## 怎么找到 capybara 二进制

按这个顺序：$CAPYBARA_BIN、本二进制所在目录、PATH。两个二进制装在一起就什么都不用
配。

## 为什么是单独的二进制

MCP 服务器从不加载 Virtualization.framework，也从不碰虚拟机。它像别的客户端一样把
capybara 当子进程跑，所以这边出 bug 带不倒守护进程。""")

INSTRUCTIONS = (
    "capybara runs Docker containers in a lightweight arm64 VM. Call capybara_doctor first "
    "when anything looks broken: it checks every link in the chain. Guest memory is in MiB, "
    "and sizes only take effect at start time.",
    "capybara 在轻量 arm64 虚拟机里跑 Docker 容器。哪里看着不对，先调 capybara_doctor，"
    "它会把整条链路查一遍。访客机内存的单位是 MiB，尺寸只在启动时生效。")

HELP = (
    """capybara-mcp -- MCP server for capybara, on stdio

usage: capybara-mcp [--print-config] [--help] [--version]

  --print-config   print the JSON snippet a client needs, with this binary's
                   absolute path
  --help           this text
  --version        print the version and exit

Speaks JSON-RPC 2.0, one object per line, on stdin and stdout. The model gets
one tool per capybara command, three prompts and four reference resources.

The capybara binary is looked up as $CAPYBARA_BIN, then next to this
executable, then on PATH.
""",
    """capybara-mcp -- capybara 的 MCP 服务器，跑在 stdio 上

用法：capybara-mcp [--print-config] [--help] [--version]

  --print-config   打印客户端需要的那段 JSON，用的是本二进制的绝对路径
  --help           这段文字
  --version        打印版本号后退出

在 stdin 和 stdout 上说 JSON-RPC 2.0，一个对象一行。模型因此拿到一个命令一个工具、
三个提示模板和四个参考资源。

capybara 二进制的查找顺序：$CAPYBARA_BIN，然后是本二进制所在目录，最后是 PATH。
""")

MESSAGES = {
    "msg_nomethod": ("method not found", "找不到这个方法"),
    "msg_badreq": ("invalid request: no method", "请求非法：没有 method 字段"),
    "msg_badparams": ("missing params", "缺少 params"),
    "msg_notool": ("unknown tool", "没有这个工具"),
    "msg_noprompt": ("unknown prompt", "没有这个提示模板"),
    "msg_nores": ("unknown resource", "没有这个资源"),
    "msg_nobin": ("could not run capybara: check that it is installed and on PATH, or set CAPYBARA_BIN",
                  "无法运行 capybara：确认它已安装并在 PATH 上，或者设置 CAPYBARA_BIN"),
    "msg_nolog": ("no log yet: start capybara once so it writes ~/.capybara/capybara.log",
                  "还没有日志：先运行一次 capybara，让它写出 ~/.capybara/capybara.log"),
    "msg_none": ("(no output)", "（无输出）"),
}


def build():
    """Ordered (symbol, en, zh) triplets. Order is the TXT_* index order."""
    items = []
    items.append(("tools", d(tools_json("en")), d(tools_json("zh"))))
    items.append(("prompts", d(prompts_json("en")), d(prompts_json("zh"))))
    items.append(("resources", d(resources_json("en")), d(resources_json("zh"))))
    prompt_key = {"setup": "prompt_setup", "troubleshoot": "prompt_trouble",
                  "size-the-guest": "prompt_size"}
    res_key = {"commands": "res_commands", "config": "res_config",
               "troubleshooting": "res_trouble", "mcp": "res_mcp"}
    for name, _, _ in PROMPTS:
        items.append((prompt_key[name], PROMPT_BODIES[name][0], PROMPT_BODIES[name][1]))
    for uri, _, _, _, _ in RESOURCES:
        name = uri.rsplit("/", 1)[1]
        items.append((res_key[name], RES_BODIES[name][0], RES_BODIES[name][1]))
    items.append(("instructions", INSTRUCTIONS[0], INSTRUCTIONS[1]))
    items.append(("help", HELP[0], HELP[1]))
    items.append(("desc_setup", PROMPTS[0][1], PROMPTS[0][2]))
    items.append(("desc_trouble", PROMPTS[1][1], PROMPTS[1][2]))
    items.append(("desc_size", PROMPTS[2][1], PROMPTS[2][2]))
    for key, (en, zh) in MESSAGES.items():
        items.append((key, en, zh))
    return items


def asm_text(label, text):
    out = [f".globl {label}", f"{label}:"]
    lines = text.split("\n")
    for i, line in enumerate(lines):
        esc = line.replace("\\", "\\\\").replace('"', '\\"')
        tail = "\\n" if i < len(lines) - 1 else ""
        out.append(f'    .ascii "{esc}{tail}"')
    out.append("    .byte 0")
    return "\n".join(out)


def asm_json(label, value):
    out = [f".globl {label}", f"{label}:"]
    for i in range(0, len(value), WIDTH):
        chunk = value[i:i + WIDTH].replace("\\", "\\\\").replace('"', '\\"')
        out.append(f'    .ascii "{chunk}"')
    out.append("    .byte 0")
    return "\n".join(out)


HEADER = """// text.s -- every byte the server can say, in both languages.
//
// One entry per payload, twice: _mcp_txt_<name>_en and _mcp_txt_<name>_zh. The
// table at the end maps the TXT_* index (src/mcp/mcp_text.inc) and the language
// selected at startup onto one of them, so a handler never branches on locale.
//
// The payload *names* -- tool names, prompt names, resource URIs -- are the same
// in both languages. A model that saw a call recorded in English must be able to
// repeat it on a Chinese machine, so identifiers do not move; only prose does.
//
// Generated by tools/gen_mcp_text.py; edit that and re-run, do not hand-edit.

.section __TEXT,__const
"""


def main():
    items = build()
    parts = [HEADER]

    for name, en, zh in items:
        if name in ("tools", "prompts", "resources"):
            parts.append(asm_json(f"_mcp_txt_{name}_en", en))
            parts.append(asm_json(f"_mcp_txt_{name}_zh", zh))
        else:
            parts.append(asm_text(f"_mcp_txt_{name}_en", en))
            parts.append(asm_text(f"_mcp_txt_{name}_zh", zh))

    parts.append(".section __DATA,__const\n.p2align 3\n"
                 ".globl _mcp_txt_table\n_mcp_txt_table:")
    for name, _, _ in items:
        parts.append(f"    .quad _mcp_txt_{name}_en, _mcp_txt_{name}_zh")

    with open("src/mcp/text.s", "w", encoding="utf-8") as f:
        f.write("\n\n".join(parts) + "\n")

    inc = ["// mcp_text.inc -- payload indices, generated by tools/gen_mcp_text.py.",
           "//",
           "// One .equ per payload, in the order the table in text.s holds them.",
           ""]
    for i, (name, _, _) in enumerate(items):
        inc.append(f".equ TXT_{name.upper()}, {i}")
    inc.append("")
    inc.append(f".equ TXT_COUNT, {len(items)}")
    with open("src/mcp/mcp_text.inc", "w", encoding="utf-8") as f:
        f.write("\n".join(inc) + "\n")

    c_hdr = [
        "/* mcp_text.h -- generated by tools/gen_mcp_text.py; do not hand-edit. */",
        "#ifndef CAPY_MCP_TEXT_H",
        "#define CAPY_MCP_TEXT_H",
        "",
        "enum {",
    ]
    for i, (name, _, _) in enumerate(items):
        c_hdr.append(f"    TXT_{name.upper()} = {i},")
    c_hdr.extend([
        f"    TXT_COUNT = {len(items)}",
        "};",
        "",
        "const char *mcp_txt(int id);",
        "",
        "#endif /* CAPY_MCP_TEXT_H */",
        "",
    ])
    with open("src/portable/mcp_text.h", "w", encoding="utf-8") as f:
        f.write("\n".join(c_hdr))

    def c_str(s):
        b = s.encode("utf-8")
        parts_c = []
        chunk = []
        for byte in b:
            if byte == ord("\\"):
                chunk.append("\\\\")
            elif byte == ord('"'):
                chunk.append('\\"')
            elif byte == ord("\n"):
                chunk.append("\\n")
            elif byte == ord("\r"):
                chunk.append("\\r")
            elif byte == ord("\t"):
                chunk.append("\\t")
            elif 32 <= byte < 127:
                chunk.append(chr(byte))
            else:
                chunk.append(f"\\{byte:03o}")
            if len(chunk) >= 64:
                parts_c.append('"' + "".join(chunk) + '"')
                chunk = []
        if chunk or not parts_c:
            parts_c.append('"' + "".join(chunk) + '"')
        return "\n    ".join(parts_c)

    c_src = [
        "/* mcp_text.c -- generated by tools/gen_mcp_text.py; do not hand-edit. */",
        '#include "capy.h"',
        '#include "mcp_text.h"',
        "",
    ]
    for name, en, zh in items:
        c_src.append(f"static const char mcp_txt_{name}_en[] =\n    {c_str(en)};\n")
        c_src.append(f"static const char mcp_txt_{name}_zh[] =\n    {c_str(zh)};\n")

    c_src.append("static const char *const mcp_txt_table[TXT_COUNT][2] = {")
    for name, _, _ in items:
        c_src.append(f"    {{ mcp_txt_{name}_en, mcp_txt_{name}_zh }},")
    c_src.extend([
        "};",
        "",
        "const char *mcp_txt(int id)",
        "{",
        "    if (id < 0 || id >= TXT_COUNT)",
        '        return "";',
        "    return mcp_txt_table[id][capy_lang == LANG_ZH ? 1 : 0];",
        "}",
        "",
    ])
    with open("src/portable/mcp_text.c", "w", encoding="utf-8") as f:
        f.write("\n".join(c_src))

    print("wrote src/mcp/text.s, src/mcp/mcp_text.inc, src/portable/mcp_text.c, and src/portable/mcp_text.h (%d payloads each)" % len(items))


if __name__ == "__main__":
    main()
