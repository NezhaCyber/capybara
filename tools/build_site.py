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

import html
import os
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
CSS_SRC = ROOT / "tools" / "site.css"

TAGLINE_EN = "the Docker daemon, but in assembly"
TAGLINE_ZH = "Docker 守护进程，但用汇编写成"
REPO = "https://github.com/NezhaCyber/capybara"

# One entry per page, with the source and output for each language. A missing
# `zh` entry means the page is English-only and the Chinese nav links across.
PAGE_SET = [
    {
        "key": "index",
        "group": "Start",
        "en": ("README.md", "index.html", "Overview"),
        "zh": ("README.zh-CN.md", "zh/index.html", "概览"),
    },
    {
        "key": "why",
        "group": "Start",
        "en": ("docs/why.md", "why.html", "Why"),
        "zh": ("docs/why.zh-CN.md", "zh/why.html", "为什么"),
    },
    {
        "key": "install",
        "group": "Start",
        "en": ("docs/install.md", "install.html", "Install"),
        "zh": ("docs/install.zh-CN.md", "zh/install.html", "安装"),
    },
    {
        "key": "platforms",
        "group": "Start",
        "en": ("docs/platforms.md", "platforms.html", "Platforms"),
        "zh": ("docs/platforms.zh-CN.md", "zh/platforms.html", "平台"),
    },
    {
        "key": "compose",
        "group": "Start",
        "en": ("docs/compose.md", "compose.html", "Dockerfile & compose"),
        "zh": None,
    },
    {
        "key": "comparison",
        "group": "Start",
        "en": ("docs/comparison.md", "comparison.html", "Compared to Colima"),
        "zh": None,
    },
    {
        "key": "compatibility",
        "group": "Start",
        "en": ("docs/compatibility.md", "compatibility.html", "Compatibility"),
        "zh": ("docs/compatibility.zh-CN.md", "zh/compatibility.html", "兼容性"),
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
        "zh": None,
    },
    {
        "key": "building",
        "group": "Reference",
        "en": ("docs/building.md", "building.html", "Building"),
        "zh": None,
    },
    {
        "key": "benchmarks",
        "group": "Reference",
        "en": ("docs/benchmarks.md", "benchmarks.html", "Measurements"),
        "zh": ("docs/benchmarks.zh-CN.md", "zh/benchmarks.html", "实测数据"),
    },
    {
        "key": "testing",
        "group": "Reference",
        "en": ("docs/testing.md", "testing.html", "Testing"),
        "zh": ("docs/testing.zh-CN.md", "zh/testing.html", "测试"),
    },
    {
        "key": "abi-notes",
        "group": "Reference",
        "en": ("docs/abi-notes.md", "abi-notes.html", "ABI notes"),
        "zh": None,
    },
    {
        "key": "contributing",
        "group": "Project",
        "en": ("CONTRIBUTING.md", "contributing.html", "Contributing"),
        "zh": ("CONTRIBUTING.zh-CN.md", "zh/contributing.html", "贡献"),
    },
    {
        "key": "code-of-conduct",
        "group": "Project",
        "en": ("CODE_OF_CONDUCT.md", "code-of-conduct.html", "Code of conduct"),
        "zh": ("CODE_OF_CONDUCT.zh-CN.md", "zh/code-of-conduct.html", "行为准则"),
    },
    {
        "key": "security",
        "group": "Project",
        "en": ("SECURITY.md", "security.html", "Security"),
        "zh": ("SECURITY.zh-CN.md", "zh/security.html", "安全"),
    },
    {
        "key": "support",
        "group": "Project",
        "en": ("SUPPORT.md", "support.html", "Support"),
        "zh": ("SUPPORT.zh-CN.md", "zh/support.html", "支持"),
    },
]


# ---------------------------------------------------------------------------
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


# ---------------------------------------------------------------------------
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
    return "<table><thead>" + rows[0] + "</thead><tbody>" + "".join(rows[1:]) + "</tbody></table>", j


def render_list(lines: list[str], i: int) -> tuple[str, int]:
    items: list[tuple[int, bool, str]] = []
    while i < len(lines):
        m = BULLET.match(lines[i])
        if not m:
            break
        items.append((len(m.group(1)), m.group(2)[0].isdigit(), m.group(3)))
        i += 1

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


# ---------------------------------------------------------------------------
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


# ---------------------------------------------------------------------------
# page shell


def rel(from_out: str, to_out: str) -> str:
    return os.path.relpath(to_out, os.path.dirname(from_out) or ".")


NAV_GROUP = {"en": {"Start": "Start", "Reference": "Reference", "Project": "Project"},
             "zh": {"Start": "开始", "Reference": "参考", "Project": "项目"}}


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
        marker = ' <span class="en">EN</span>' if untranslated else ""
        active = ' class="active"' if out == current_out else ""
        out_html.append(f'<a href="{rel(current_out, out)}"{active}>{label}{marker}</a>')

    if current_group is not None:
        out_html.append("</div>")
    return "\n        ".join(out_html)


def lang_switch(entry: dict, current_out: str, lang: str) -> str:
    other = "en" if lang == "zh" else "zh"
    target = entry.get(other) or entry["en"]
    label = "English" if other == "en" else "简体中文"
    return (
        f'<a href="{rel(current_out, target[1])}" data-lang="{other}" '
        f'hreflang="{"en" if other == "en" else "zh-CN"}">{label}</a>'
    )


SCRIPT = """<script>
/* Pick the language the browser asks for, once, unless the reader has already
   chosen. The switch stores that choice so a redirect never fights the user. */
(function () {
  var KEY = "capybara-lang", saved = null;
  try { saved = localStorage.getItem(KEY); } catch (e) {}
  var want = String(saved || navigator.language || "en").toLowerCase();
  var other = document.querySelector("[data-lang]");
  if (!other) return;
  var hereZh = document.documentElement.lang === "zh-CN";
  var otherZh = other.getAttribute("data-lang") === "zh";
  if ((want.indexOf("zh") === 0) !== hereZh && otherZh === (want.indexOf("zh") === 0)) {
    location.replace(other.getAttribute("href"));
    return;
  }
  other.addEventListener("click", function () {
    try { localStorage.setItem(KEY, other.getAttribute("data-lang")); } catch (e) {}
  });
})();
</script>
"""

TEMPLATE = """<!doctype html>
<html lang="{html_lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<meta name="description" content="capybara — {tagline}">
<link rel="stylesheet" href="{css}">
{alternates}
</head>
<body>
<div class="shell">
  <aside class="sidebar">
    <a class="brand" href="{home}">
      <span class="mark">cb</span>
      <span class="brand-text">
        <span class="name">capybara</span>
        <span class="tag">{tagline}</span>
      </span>
    </a>
    <div class="lang-switch">{langswitch}</div>
    <nav>
        {nav}
    </nav>
    <div class="side-foot">
      <a href="{repo}">GitHub</a>
      <a href="{repo}/releases">Releases</a>
    </div>
  </aside>
  <main>
    <article>
{body}
    </article>
    <footer>
      <span>capybara</span>
      <span>{credit}</span>
    </footer>
  </main>
</div>
</body>
</html>
"""

CREDIT = {
    "en": "built from the markdown in this repository",
    "zh": "由仓库中的 markdown 生成",
}


def title_of(markdown: str, fallback: str) -> str:
    m = re.search(r"^#\s+(.+)$", markdown, re.M)
    if m:
        name = re.sub(r"`", "", m.group(1)).strip()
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

    if entry["key"] == "index":
        # the sidebar already carries the name; the first thing a reader should
        # see is the tagline, not the same word again
        body = re.sub(r"^<h1[^>]*>.*?</h1>\s*", "", body, count=1)
        # and it carries the language switch too, so drop the copy in the hero
        body = re.sub(r"<p>\s*<a [^>]*>English</a>.*?</p>\s*", "", body, count=1, flags=re.S)

    alternates = "\n".join(
        f'<link rel="alternate" hreflang="{"en" if code == "en" else "zh-CN"}" '
        f'href="{rel(out, entry[code][1])}">'
        for code in ("en", "zh")
        if entry.get(code)
    )

    return TEMPLATE.format(
        html_lang="zh-CN" if lang == "zh" else "en",
        title=title_of(text, label),
        tagline=TAGLINE_ZH if lang == "zh" else TAGLINE_EN,
        css=rel(out, "assets/style.css"),
        home=rel(out, "index.html"),
        nav=nav(out, lang),
        langswitch=lang_switch(entry, out, lang),
        repo=REPO,
        credit=CREDIT[lang],
        alternates=alternates,
        body=body,
    ).replace("</body>", SCRIPT + "</body>")


# ---------------------------------------------------------------------------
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
            if target.startswith(("http://", "https://", "#", "mailto:")):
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
