#!/usr/bin/env python3
"""Build the static documentation site under docs/.

The markdown files are the source of truth; this turns them into HTML with one
shared stylesheet, so a page edit stays a readable diff and the site never
drifts from what the repository says.

    tools/build_site.py            # regenerate docs/*.html and docs/assets/style.css
    tools/build_site.py --check    # fail when the committed HTML is stale

English pages land at docs/<name>.html, Chinese pages at docs/zh/<name>.html.
Pages that only exist in English are linked from the Chinese navigation with an
"EN" marker rather than silently missing.

Only the markdown this repository uses is supported: ATX headings, paragraphs,
fenced code, pipe tables, lists, blockquotes, inline code/bold/italic/links and
raw HTML blocks (the readme hero). No markdown package, which is the point:
`make site` works on a stock macOS python3.
"""

from __future__ import annotations

import base64
import html
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
CSS_SRC = ROOT / "tools" / "site.css"

TAGLINE_EN = "Lightweight container runtime host for macOS, Linux, Termux, and Windows"
TAGLINE_ZH = "面向 macOS、Linux、Termux 与 Windows 的轻量本地容器运行时宿主"
REPO = "https://github.com/NezhaCyber/capybara"

# One entry per page, with the source and output for each language. A missing
# `zh` entry means the page is English-only and the Chinese nav links across.
PAGE_SET = [
    {
        "key": "index",
        "group": "Start",
        "en": ("docs/index.md", "index.html", "Overview"),
        "zh": ("docs/index.zh-CN.md", "zh/index.html", "概览"),
    },
    {
        "key": "install",
        "group": "Start",
        "en": ("docs/install.md", "install.html", "Installation"),
        "zh": ("docs/install.zh-CN.md", "zh/install.html", "安装"),
    },
    {
        "key": "usage",
        "group": "Start",
        "en": ("docs/usage.md", "usage.html", "Usage & CLI"),
        "zh": ("docs/usage.zh-CN.md", "zh/usage.html", "使用与命令行"),
    },
    {
        "key": "compose",
        "group": "Start",
        "en": ("docs/compose.md", "compose.html", "Docker & Compose"),
        "zh": ("docs/compose.zh-CN.md", "zh/compose.html", "Docker 与 Compose"),
    },
    {
        "key": "troubleshooting",
        "group": "Start",
        "en": ("docs/troubleshooting.md", "troubleshooting.html", "Troubleshooting"),
        "zh": ("docs/troubleshooting.zh-CN.md", "zh/troubleshooting.html", "故障排查"),
    },
    {
        "key": "gui",
        "group": "Start",
        "en": ("docs/gui.md", "gui.html", "Desktop Client"),
        "zh": ("docs/gui.zh-CN.md", "zh/gui.html", "桌面客户端"),
    },
    {
        "key": "why",
        "group": "Background",
        "en": ("docs/why.md", "why.html", "Motivation"),
        "zh": ("docs/why.zh-CN.md", "zh/why.html", "设计动机"),
    },
    {
        "key": "platforms",
        "group": "Background",
        "en": ("docs/platforms.md", "platforms.html", "Platforms & Remote"),
        "zh": ("docs/platforms.zh-CN.md", "zh/platforms.html", "平台支持与远程访问"),
    },
    {
        "key": "compatibility",
        "group": "Background",
        "en": ("docs/compatibility.md", "compatibility.html", "Compatibility"),
        "zh": ("docs/compatibility.zh-CN.md", "zh/compatibility.html", "兼容性"),
    },
    {
        "key": "comparison",
        "group": "Background",
        "en": ("docs/comparison.md", "comparison.html", "Comparison with Colima"),
        "zh": ("docs/comparison.zh-CN.md", "zh/comparison.html", "与 Colima 对比"),
    },
    {
        "key": "architecture",
        "group": "Reference",
        "en": ("docs/architecture.md", "architecture.html", "Architecture"),
        "zh": ("docs/architecture.zh-CN.md", "zh/architecture.html", "架构"),
    },
    {
        "key": "protocol",
        "group": "Reference",
        "en": ("docs/protocol.md", "protocol.html", "Protocol"),
        "zh": ("docs/protocol.zh-CN.md", "zh/protocol.html", "协议"),
    },
    {
        "key": "mcp",
        "group": "Reference",
        "en": ("docs/mcp.md", "mcp.html", "MCP Server"),
        "zh": ("docs/mcp.zh-CN.md", "zh/mcp.html", "MCP 服务器"),
    },
    {
        "key": "building",
        "group": "Reference",
        "en": ("docs/building.md", "building.html", "Building & Releasing"),
        "zh": ("docs/building.zh-CN.md", "zh/building.html", "构建与发布"),
    },
    {
        "key": "testing",
        "group": "Reference",
        "en": ("docs/testing.md", "testing.html", "Testing"),
        "zh": ("docs/testing.zh-CN.md", "zh/testing.html", "测试"),
    },
    {
        "key": "benchmarks",
        "group": "Reference",
        "en": ("docs/benchmarks.md", "benchmarks.html", "Benchmarks"),
        "zh": ("docs/benchmarks.zh-CN.md", "zh/benchmarks.html", "性能数据"),
    },
    {
        "key": "abi-notes",
        "group": "Reference",
        "en": ("docs/abi-notes.md", "abi-notes.html", "ARM64 ABI Notes"),
        "zh": ("docs/abi-notes.zh-CN.md", "zh/abi-notes.html", "ARM64 ABI 笔记"),
    },
    {
        "key": "contributing",
        "group": "Project",
        "en": ("CONTRIBUTING.md", "contributing.html", "Contributing"),
        "zh": ("CONTRIBUTING.zh-CN.md", "zh/contributing.html", "贡献指南"),
    },
    {
        "key": "support",
        "group": "Project",
        "en": ("SUPPORT.md", "support.html", "Support"),
        "zh": ("SUPPORT.zh-CN.md", "zh/support.html", "支持"),
    },
    {
        "key": "security",
        "group": "Project",
        "en": ("SECURITY.md", "security.html", "Security Policy"),
        "zh": ("SECURITY.zh-CN.md", "zh/security.html", "安全策略"),
    },
    {
        "key": "code-of-conduct",
        "group": "Project",
        "en": ("CODE_OF_CONDUCT.md", "code-of-conduct.html", "Code of Conduct"),
        "zh": ("CODE_OF_CONDUCT.zh-CN.md", "zh/code-of-conduct.html", "行为准则"),
    },
]


# inline


def inline(text: str) -> str:
    """Render inline markdown. Code spans are pulled out first so that markup
    characters inside them are never interpreted."""
    spans: list[str] = []

    def stash(m: re.Match[str]) -> str:
        spans.append(m.group(1))
        return f"\x00{len(spans) - 1}\x00"

    text = re.sub(r"`([^`]+)`", stash, text)
    text = html.escape(text, quote=False)

    text = re.sub(
        r"!\[([^\]]*)\]\(([^)]+)\)",
        lambda m: f'<img src="{m.group(2)}" alt="{m.group(1)}">',
        text,
    )
    text = re.sub(
        r"\[([^\]]+)\]\(([^)]+)\)",
        lambda m: f'<a href="{m.group(2)}">{m.group(1)}</a>',
        text,
    )
    text = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<!\*)\*([^*]+)\*(?!\*)", r"<em>\1</em>", text)

    def restore(m: re.Match[str]) -> str:
        return f"<code>{html.escape(spans[int(m.group(1))], quote=False)}</code>"

    return re.sub(r"\x00(\d+)\x00", restore, text)


def slug(text: str) -> str:
    s = re.sub(r"`", "", text)
    s = re.sub(r"[^\w\s-]", "", s).strip().lower()
    return re.sub(r"[\s_]+", "-", s)


# block

CODE_OPEN = re.compile(r"^\s*```(.*)$")
HEADING = re.compile(r"^(#{1,6})\s+(.*)$")
BULLET = re.compile(r"^(\s*)([-*]|\d+\.)\s+(.*)$")
RULE = re.compile(r"^\s*\|?\s*:?-{3,}")
HTML_LINE = re.compile(r"^\s*</?[a-zA-Z][^>]*>")


def is_block_start(lines: list[str], i: int) -> bool:
    line = lines[i]
    if CODE_OPEN.match(line) or HEADING.match(line) or BULLET.match(line):
        return True
    if line.startswith(">"):
        return True
    if HTML_LINE.match(line):
        return True
    if "|" in line and i + 1 < len(lines) and RULE.match(lines[i + 1]):
        return True
    return False


def render_code(body: str, info: str) -> str:
    lang = f' class="language-{html.escape(info)}"' if info else ""
    return f"<pre><code{lang}>{html.escape(body, quote=False)}</code></pre>"


def render_heading(level: int, text: str) -> str:
    return f'<h{level} id="{slug(text)}">{inline(text)}</h{level}>'


def render_table(lines: list[str], i: int) -> tuple[str, int]:
    header = [c.strip() for c in lines[i].strip().strip("|").split("|")]
    aligns = []
    for cell in lines[i + 1].strip().strip("|").split("|"):
        cell = cell.strip()
        if cell.startswith(":") and cell.endswith(":"):
            aligns.append("center")
        elif cell.endswith(":"):
            aligns.append("right")
        elif cell.startswith(":"):
            aligns.append("left")
        else:
            aligns.append("")

    def cell_html(tag: str, text: str, col: int) -> str:
        style = f' style="text-align:{aligns[col]}"' if col < len(aligns) and aligns[col] else ""
        return f"<{tag}{style}>{inline(text)}</{tag}>"

    rows = ["<tr>" + "".join(cell_html("th", c, n) for n, c in enumerate(header)) + "</tr>"]
    j = i + 2
    while j < len(lines) and lines[j].strip().startswith("|"):
        cells = [c.strip() for c in lines[j].strip().strip("|").split("|")]
        rows.append("<tr>" + "".join(cell_html("td", c, n) for n, c in enumerate(cells)) + "</tr>")
        j += 1
    table = "<table><thead>" + rows[0] + "</thead><tbody>" + "".join(rows[1:]) + "</tbody></table>"
    return f'<div class="table-wrap">{table}</div>', j


def render_list(lines: list[str], i: int) -> tuple[str, int]:
    items: list[tuple[int, bool, str]] = []
    while i < len(lines):
        m = BULLET.match(lines[i])
        if not m:
            break
        # a soft-wrapped bullet continues on the following lines until the next
        # bullet, a block start or a blank line; without this the tail of every
        # long bullet became its own paragraph
        text = [m.group(3).strip()]
        i += 1
        while i < len(lines) and lines[i].strip():
            if BULLET.match(lines[i]) or is_block_start(lines, i):
                break
            text.append(lines[i].strip())
            i += 1
        items.append((len(m.group(1)), m.group(2)[0].isdigit(), " ".join(text)))

    def build(pos: int, indent: int) -> tuple[str, int]:
        tag = "ol" if items[pos][1] else "ul"
        parts = [f"<{tag}>"]
        while pos < len(items) and items[pos][0] >= indent:
            this_indent, _, text = items[pos]
            if this_indent > indent:
                nested, pos = build(pos, this_indent)
                parts.append(nested)
                continue
            parts.append(f"<li>{inline(text)}")
            pos += 1
            if pos < len(items) and items[pos][0] > this_indent:
                nested, pos = build(pos, items[pos][0])
                parts.append(nested)
            parts.append("</li>")
        parts.append(f"</{tag}>")
        return "".join(parts), pos

    rendered, _ = build(0, items[0][0])
    return rendered, i


def convert(md: str) -> str:
    lines = md.splitlines()
    out: list[str] = []
    i = 0

    while i < len(lines):
        line = lines[i]

        m = CODE_OPEN.match(line)
        if m:
            info = m.group(1).strip()
            j = i + 1
            body = []
            while j < len(lines) and not lines[j].strip().startswith("```"):
                body.append(lines[j])
                j += 1
            out.append(render_code("\n".join(body), info))
            i = j + 1
            continue

        # Raw HTML is passed through untouched. The readme opens with a hero
        # built from div/p/img tags, and escaping it would be worse than
        # useless. A block runs to the next blank line, which is exactly how
        # those blocks are laid out.
        if HTML_LINE.match(line):
            block = []
            while i < len(lines) and lines[i].strip():
                block.append(lines[i])
                i += 1
            out.append("\n".join(block))
            continue

        m = HEADING.match(line)
        if m:
            out.append(render_heading(len(m.group(1)), m.group(2)))
            i += 1
            continue

        if "|" in line and i + 1 < len(lines) and RULE.match(lines[i + 1]):
            table, i = render_table(lines, i)
            out.append(table)
            continue

        if BULLET.match(line):
            lst, i = render_list(lines, i)
            out.append(lst)
            continue

        if line.startswith(">"):
            quote = []
            while i < len(lines) and lines[i].startswith(">"):
                quote.append(lines[i].lstrip(">").strip())
                i += 1
            out.append(f"<blockquote><p>{inline(' '.join(quote))}</p></blockquote>")
            continue

        if not line.strip():
            i += 1
            continue

        para = []
        while i < len(lines) and lines[i].strip() and not is_block_start(lines, i):
            para.append(lines[i].strip())
            i += 1
        out.append(f"<p>{inline(' '.join(para))}</p>")

    return "\n".join(out)


# links: every target is normalised to a path relative to docs/, then made
# relative to the page that contains it

SRC_TO_OUT: dict[str, str] = {}
for _entry in PAGE_SET:
    for _lang in ("en", "zh"):
        _page = _entry.get(_lang)
        if _page:
            SRC_TO_OUT[_page[0]] = _page[1]


def normalise(target: str) -> str | None:
    """Map a markdown link target onto its generated page, relative to docs/.
    Returns None for targets that must be left alone."""
    if target.startswith(("http://", "https://", "#", "mailto:")):
        return None

    frag = ""
    if "#" in target:
        target, frag = target.split("#", 1)
        frag = "#" + frag

    if target in SRC_TO_OUT:
        return SRC_TO_OUT[target] + frag
    if target.startswith("../") and target[3:] in SRC_TO_OUT:
        return SRC_TO_OUT[target[3:]] + frag
    if "docs/" + target in SRC_TO_OUT:
        return SRC_TO_OUT["docs/" + target] + frag
    if target.startswith("docs/"):
        return target[len("docs/"):] + frag
    return target + frag


def rewrite_links(fragment: str, page_out: str) -> str:
    base = os.path.dirname(page_out)

    def sub(m: re.Match[str]) -> str:
        attr, value = m.group(1), m.group(2)
        mapped = normalise(value)
        if mapped is None:
            return f'{attr}="{value}"'
        path = mapped.split("#", 1)[0]
        frag = mapped[len(path):]
        if not path:
            return f'{attr}="{value}"'
        return f'{attr}="{os.path.relpath(path, base or ".")}{frag}"'

    return re.sub(r'(href|src)="([^"]+)"', sub, fragment)


# page shell
#
# One static page per markdown file, with a shadcn/ui-shaped shell: neutral
# tokens, a sticky header, a grouped sidebar, an "on this page" rail, a theme
# toggle and a language switch that keeps the reader on the same page. No
# framework, no build step -- the whole stylesheet is tools/site.css and the
# only JavaScript is the few dozen lines below.

NAV_GROUP = {
    "en": {
        "Start": "Getting Started",
        "Background": "Background",
        "Reference": "Technical Reference",
        "Project": "Project",
    },
    "zh": {
        "Start": "开始使用",
        "Background": "背景与对比",
        "Reference": "技术参考",
        "Project": "项目",
    },
}

LANG_LABEL = {"en": "EN", "zh": "中文"}

# nav/pager labels for pages that have no Chinese source yet
ZH_LABEL = {
    "compose": "Dockerfile 与 compose",
    "comparison": "与 Colima 对比",
    "protocol": "协议",
    "building": "构建",
    "abi-notes": "ABI 备注",
}

UI = {
    "en": {
        "skip": "Skip to content",
        "menu": "Menu",
        "theme": "Toggle theme",
        "language": "Language",
        "nav": "Documentation",
        "toc": "On this page",
        "pages": "Pages",
        "prev": "Previous",
        "next": "Next",
        "copy": "Copy",
        "copied": "Copied",
        "zh_missing": "This page has no Chinese version yet; opening the Chinese index",
        "en_missing": "No English version; opening the English index",
    },
    "zh": {
        "skip": "跳到正文",
        "menu": "菜单",
        "theme": "切换主题",
        "language": "语言",
        "nav": "文档",
        "toc": "本页目录",
        "pages": "翻页",
        "prev": "上一页",
        "next": "下一页",
        "copy": "复制",
        "copied": "已复制",
        "zh_missing": "这一页还没有中文版，先看中文首页",
        "en_missing": "没有英文版，先看英文首页",
    },
}

CREDIT = {
    "en": "built from the markdown in this repository",
    "zh": "由仓库中的 markdown 生成",
}

TOC_HEADING = re.compile(r'<h([23]) id="([^"]+)">(.*?)</h\1>', re.S)


def rel(from_out: str, to_out: str) -> str:
    return os.path.relpath(to_out, os.path.dirname(from_out) or ".")


def read_version() -> str:
    try:
        src = (ROOT / "src" / "cli" / "main.s").read_text()
    except OSError:
        return ""
    m = re.search(r'L_version:\s*\.asciz\s*"capybara ([0-9.]+)', src)
    return m.group(1) if m else ""


VERSION = read_version()

FAVICON_SVG = (
    "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 32 32'>"
    "<rect width='32' height='32' rx='7' fill='#09090b'/>"
    "<text x='16' y='21.5' font-family='ui-monospace,monospace' font-size='13' "
    "font-weight='600' fill='#fafafa' text-anchor='middle'>cb</text></svg>"
)
FAVICON = "data:image/svg+xml;base64," + base64.b64encode(FAVICON_SVG.encode()).decode()


def index_out(code: str) -> str:
    for entry in PAGE_SET:
        if entry["key"] == "index":
            page = entry.get(code) or entry["en"]
            return page[1]
    return "index.html"


def nav(current_out: str, lang: str) -> str:
    """Links grouped by what the reader is trying to do, not alphabetically."""
    out_html: list[str] = []
    current_group = None
    for entry in PAGE_SET:
        group = entry["group"]
        if group != current_group:
            if current_group is not None:
                out_html.append("</div>")
            out_html.append('<div class="nav-group">')
            out_html.append(f'<span class="nav-title">{NAV_GROUP[lang][group]}</span>')
            current_group = group

        page = entry.get(lang) or entry["en"]
        _, out, label = page
        untranslated = lang != "en" and entry.get(lang) is None
        if untranslated:
            label = ZH_LABEL.get(entry["key"], label)
        marker = '<span class="en" aria-hidden="true">EN</span>' if untranslated else ""
        label = html.escape(label)
        if out == current_out:
            out_html.append(
                f'<a href="{rel(current_out, out)}" class="active" aria-current="page">{label}{marker}</a>'
            )
        else:
            out_html.append(f'<a href="{rel(current_out, out)}">{label}{marker}</a>')

    if current_group is not None:
        out_html.append("</div>")
    return "\n        ".join(out_html)


def lang_switch(entry: dict, current_out: str, lang: str) -> str:
    """A two-item segmented control. The other language links to the same page
    when it exists, and to that language's index when it does not, with a title
    that says which happened."""
    parts: list[str] = []
    for code in ("en", "zh"):
        label = LANG_LABEL[code]
        hreflang = "en" if code == "en" else "zh-CN"
        if code == lang:
            parts.append(f'<span class="lang active" aria-current="true">{label}</span>')
        elif entry.get(code):
            parts.append(
                f'<a class="lang" href="{rel(current_out, entry[code][1])}" '
                f'hreflang="{hreflang}">{label}</a>'
            )
        else:
            title = UI[lang]["zh_missing"] if code == "zh" else UI[lang]["en_missing"]
            parts.append(
                f'<a class="lang missing" href="{rel(current_out, index_out(code))}" '
                f'hreflang="{hreflang}" title="{html.escape(title)}" '
                f'aria-label="{html.escape(title)}">{label}</a>'
            )
    return "".join(parts)


def toc(body: str, lang: str) -> str:
    """The "on this page" rail, from the h2/h3 ids the converter already made."""
    items = []
    for level, hid, inner in TOC_HEADING.findall(body):
        text = html.unescape(re.sub(r"<[^>]+>", "", inner)).strip()
        if text:
            items.append((int(level), hid, text))
    if len(items) < 2:
        return ""
    rows = "".join(
        f'<li class="toc-l{level}"><a href="#{hid}">{text}</a></li>'
        for level, hid, text in items
    )
    title = UI[lang]["toc"]
    return (
        f'<nav class="toc" aria-label="{title}">'
        f'<div class="toc-title">{title}</div><ul>{rows}</ul></nav>'
    )


def pager(entry: dict, current_out: str, lang: str) -> str:
    """Previous/next in the sidebar order, so a reader can keep going."""
    seq: list[tuple[str, str]] = []
    for item in PAGE_SET:
        page = item.get(lang) or item["en"]
        label = page[2]
        if lang == "zh" and item.get(lang) is None:
            label = ZH_LABEL.get(item["key"], label)
        seq.append((page[1], label))
    idx = None
    for i, (out, _) in enumerate(seq):
        if out == current_out:
            idx = i
            break
    if idx is None:
        return ""
    ui = UI[lang]
    parts = []
    if idx > 0:
        out, label = seq[idx - 1]
        parts.append(
            f'<a class="pager-link prev" href="{rel(current_out, out)}">'
            f'<span>{ui["prev"]}</span><strong>{html.escape(label)}</strong></a>'
        )
    if idx + 1 < len(seq):
        out, label = seq[idx + 1]
        parts.append(
            f'<a class="pager-link next" href="{rel(current_out, out)}">'
            f'<span>{ui["next"]}</span><strong>{html.escape(label)}</strong></a>'
        )
    if not parts:
        return ""
    return f'<nav class="pager" aria-label="{ui["pages"]}">' + "".join(parts) + "</nav>"


def translation_notice(entry: dict) -> str:
    """A page with no Chinese source is readable, but say so instead of letting
    the language switch look broken."""
    if entry.get("zh"):
        return ""
    return '<p class="notice"><span class="chip">EN</span>English only · 中文版尚未提供</p>'


BOOT_SCRIPT = """<script>
(function () {
  try {
    var t = localStorage.getItem("capybara-theme");
    if (t === "dark" || t === "light") document.documentElement.setAttribute("data-theme", t);
  } catch (e) {}
})();
</script>"""

SCRIPT = """<script>
(function () {
  var root = document.documentElement;
  var btn = document.querySelector(".theme-toggle");
  var mq = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)");
  function resolved() {
    var set = root.getAttribute("data-theme");
    if (set === "dark" || set === "light") return set;
    return mq && mq.matches ? "dark" : "light";
  }
  if (btn) {
    btn.addEventListener("click", function () {
      root.setAttribute("data-theme", resolved() === "dark" ? "light" : "dark");
      try { localStorage.setItem("capybara-theme", root.getAttribute("data-theme")); } catch (e) {}
    });
  }

  var copyLabel = "__COPY__", copiedLabel = "__COPIED__";
  if (navigator.clipboard && navigator.clipboard.writeText) {
    Array.prototype.forEach.call(document.querySelectorAll(".prose pre"), function (pre) {
      var wrap = document.createElement("div");
      wrap.className = "code";
      pre.parentNode.insertBefore(wrap, pre);
      wrap.appendChild(pre);
      var b = document.createElement("button");
      b.type = "button";
      b.className = "copy";
      b.textContent = copyLabel;
      b.addEventListener("click", function () {
        navigator.clipboard.writeText(pre.innerText).then(function () {
          b.textContent = copiedLabel;
          b.classList.add("done");
          setTimeout(function () { b.textContent = copyLabel; b.classList.remove("done"); }, 1400);
        });
      });
      wrap.appendChild(b);
    });
  }

  Array.prototype.forEach.call(document.querySelectorAll(".prose h2[id], .prose h3[id]"), function (h) {
    var a = document.createElement("a");
    a.className = "anchor";
    a.href = "#" + h.id;
    a.setAttribute("aria-hidden", "true");
    a.textContent = "#";
    h.appendChild(a);
  });

  var toggle = document.querySelector(".nav-toggle");
  var side = document.getElementById("sidebar");
  if (toggle && side) {
    function close() {
      document.body.classList.remove("nav-open");
      toggle.setAttribute("aria-expanded", "false");
    }
    toggle.addEventListener("click", function () {
      var open = document.body.classList.toggle("nav-open");
      toggle.setAttribute("aria-expanded", open ? "true" : "false");
    });
    Array.prototype.forEach.call(side.querySelectorAll("a"), function (a) {
      a.addEventListener("click", close);
    });
    document.addEventListener("keydown", function (e) { if (e.key === "Escape") close(); });
  }

  var links = Array.prototype.slice.call(document.querySelectorAll(".toc a"));
  if (links.length) {
    var heads = links.map(function (a) {
      return document.getElementById(a.getAttribute("href").slice(1));
    }).filter(function (h) { return h; });
    function spy() {
      var active = null;
      for (var i = 0; i < heads.length; i++) {
        if (heads[i].getBoundingClientRect().top <= 104) active = heads[i].id;
      }
      links.forEach(function (a) {
        a.classList.toggle("active", a.getAttribute("href") === "#" + active);
      });
    }
    window.addEventListener("scroll", spy, { passive: true });
    spy();
  }
})();
</script>"""

TEMPLATE = """<!doctype html>
<html lang="{html_lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="theme-color" content="#ffffff" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#09090b" media="(prefers-color-scheme: dark)">
<title>{title}</title>
<meta name="description" content="{description}">
<link rel="icon" href="{favicon}">
<link rel="stylesheet" href="{css}">
{alternates}
<!--BOOT-->
<noscript><style>
  .nav-toggle, .theme-toggle, .code .copy {{ display: none !important; }}
  @media (max-width: 900px) {{
    .sidebar {{ position: static; width: auto; height: auto; transform: none;
      box-shadow: none; border-right: 0; border-bottom: 1px solid var(--border); }}
    body.nav-open::before {{ display: none; }}
  }}
</style></noscript>
</head>
<body>
<a class="skip" href="#content">{skip}</a>
<header class="topbar">
  <div class="topbar-inner">
    <button class="nav-toggle" type="button" aria-expanded="false" aria-controls="sidebar" aria-label="{menu}">
      <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="M4 6h16M4 12h16M4 18h16"/></svg>
      <span>{menu}</span>
    </button>
    <a class="brand" href="{home}">
      <span class="brand-mark" aria-hidden="true">cb</span>
      <span class="brand-name">capybara</span>
      <span class="brand-version">{version}</span>
    </a>
    <div class="topbar-actions">
      <div class="lang-switch" role="group" aria-label="{language}">{langswitch}</div>
      <button class="icon-btn theme-toggle" type="button" aria-label="{theme}" title="{theme}">
        <svg class="i-sun" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M6.34 17.66l-1.41 1.41M19.07 4.93l-1.41 1.41"/></svg>
        <svg class="i-moon" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/></svg>
      </button>
      <a class="icon-btn" href="{repo}" aria-label="GitHub" title="GitHub">
        <svg width="16" height="16" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8z"/></svg>
      </a>
    </div>
  </div>
</header>
<div class="layout">
  <aside class="sidebar" id="sidebar">
    <nav aria-label="{nav_label}">
        {nav}
    </nav>
    <div class="side-foot">
      <a href="{repo}">GitHub</a>
      <a href="{repo}/releases">Releases</a>
      <a href="{repo}/blob/main/LICENSE">MIT</a>
    </div>
  </aside>
  <main id="content">
    <div class="content-grid">
      <article class="prose">
{notice}
{body}
{pager}
      </article>
      {toc}
    </div>
    <footer>
      <span>capybara {version} · MIT</span>
      <span>{credit}</span>
    </footer>
  </main>
</div>
<!--SCRIPT-->
</body>
</html>
"""


def title_of(markdown: str, fallback: str) -> str:
    in_code = False
    heading = None
    for line in markdown.splitlines():
        if line.strip().startswith("```"):
            in_code = not in_code
            continue
        if in_code:
            continue
        m = re.match(r"^#\s+(.+)$", line)
        if m:
            heading = m.group(1)
            break
    if heading:
        name = re.sub(r"`", "", heading).strip()
        return "capybara" if name.lower() == "capybara" else f"{name} — capybara"
    m = re.search(r"<h1[^>]*>(.+?)</h1>", markdown, re.S)
    if m:
        name = re.sub(r"<[^>]+>", "", m.group(1)).strip()
        return "capybara" if name.lower() == "capybara" else f"{name} — capybara"
    return fallback


def build_page(entry: dict, lang: str) -> str:
    src_rel, out, label = entry[lang]
    text = (ROOT / src_rel).read_text()
    body = rewrite_links(convert(text), out)

    ui = UI[lang]
    tagline = TAGLINE_ZH if lang == "zh" else TAGLINE_EN
    title = f"capybara — {tagline}" if entry["key"] == "index" else title_of(text, label)
    alternates = "\n".join(
        f'<link rel="alternate" hreflang="{"en" if code == "en" else "zh-CN"}" '
        f'href="{rel(out, entry[code][1])}">'
        for code in ("en", "zh")
        if entry.get(code)
    )

    page = TEMPLATE.format(
        html_lang="zh-CN" if lang == "zh" else "en",
        title=title,
        description=f"{label} · {tagline}",
        favicon=FAVICON,
        css=rel(out, "assets/style.css"),
        home=rel(out, index_out(lang)),
        version=f"v{VERSION}" if VERSION else "",
        skip=ui["skip"],
        menu=ui["menu"],
        theme=ui["theme"],
        language=ui["language"],
        nav_label=ui["nav"],
        nav=nav(out, lang),
        langswitch=lang_switch(entry, out, lang),
        notice=translation_notice(entry),
        toc=toc(body, lang),
        pager=pager(entry, out, lang),
        body=body,
        repo=REPO,
        credit=CREDIT[lang],
        alternates=alternates,
    )
    page = page.replace("<!--BOOT-->", BOOT_SCRIPT)
    script = SCRIPT.replace("__COPY__", ui["copy"]).replace("__COPIED__", ui["copied"])
    return page.replace("<!--SCRIPT-->", script)


# link checking


LINK = re.compile(r'(?:href|src)="([^"]+)"')


GITHUB_ROUTE = re.compile(r"^\.\./(issues|discussions|blob|releases|security|pulls)/")


def check_links(written: list[str]) -> list[str]:
    """Every relative link in a generated page has to resolve on disk.

    A docs site that 404s is worse than no docs site, and markdown link targets
    are exactly the thing that rots silently when a file is renamed.
    """
    broken = []
    for name in written:
        page = DOCS / name
        for target in LINK.findall(page.read_text()):
            if target.startswith(("http://", "https://", "#", "mailto:", "data:")):
                continue
            if "?" in target or GITHUB_ROUTE.match(target):
                # routes into the repository on github.com, not files
                continue
            path = target.split("#", 1)[0]
            if not path:
                continue
            if not (page.parent / path).exists():
                broken.append(f"{name}: {target}")
    return broken


def main(argv: list[str]) -> int:
    check_only = "--check" in argv
    css = CSS_SRC.read_text()
    written: list[str] = []
    stale: list[str] = []

    for entry in PAGE_SET:
        for lang in ("en", "zh"):
            if not entry.get(lang):
                continue
            src_rel, out, _ = entry[lang]
            if not (ROOT / src_rel).exists():
                print(f"missing {src_rel}", file=sys.stderr)
                return 1
            page = build_page(entry, lang)
            if check_only:
                current = (DOCS / out).read_text() if (DOCS / out).exists() else ""
                if current != page:
                    stale.append(f"docs/{out}")
            else:
                target = DOCS / out
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text(page)
            written.append(out)

    if check_only:
        css_out = DOCS / "assets" / "style.css"
        if not css_out.exists() or css_out.read_text() != css:
            stale.append("docs/assets/style.css")
        if stale:
            print("generated pages are out of date, run `make site`:", file=sys.stderr)
            for item in stale:
                print(f"  {item}", file=sys.stderr)
            return 1
        broken = check_links(written)
        if broken:
            print("\nbroken links:", file=sys.stderr)
            for item in broken:
                print(f"  {item}", file=sys.stderr)
            return 1
        print(f"  {len(written)} pages up to date, no broken links")
        return 0

    (DOCS / "assets").mkdir(exist_ok=True)
    (DOCS / "assets" / "style.css").write_text(css)
    (DOCS / ".nojekyll").write_text("")

    for name in written:
        print(f"  docs/{name}  {(DOCS / name).stat().st_size} bytes")
    print(f"  docs/assets/style.css  {len(css)} bytes")

    broken = check_links(written)
    if broken:
        print("\nbroken links:", file=sys.stderr)
        for item in broken:
            print(f"  {item}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
