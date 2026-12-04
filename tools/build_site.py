#!/usr/bin/env python3
"""Build the static documentation site under docs/.

The markdown files are the source of truth; this turns them into HTML with one
shared stylesheet, so a page edit stays a readable diff and the site never
drifts from what the repository says.

    tools/build_site.py            # regenerate docs/*.html and docs/assets/style.css

Only the markdown this repository actually uses is supported: ATX headings,
paragraphs, fenced code, pipe tables, lists (one level of nesting), blockquotes
and inline code/bold/italic/links/images. There is no dependency on a markdown
package, which is the point: `make site` works on a stock macOS python3.
"""

from __future__ import annotations

import html
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"

# (source markdown, output html, nav label)
PAGES = [
    ("README.md", "index.html", "Overview"),
    ("docs/install.md", "install.html", "Install"),
    ("docs/architecture.md", "architecture.html", "Architecture"),
    ("docs/protocol.md", "protocol.html", "Protocol"),
    ("docs/building.md", "building.html", "Building"),
    ("docs/testing.md", "testing.html", "Testing"),
    ("docs/abi-notes.md", "abi-notes.html", "ABI notes"),
]

TAGLINE = "the Docker daemon, but in assembly"
REPO = "https://github.com/NezhaCyber/capybara"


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


def is_block_start(lines: list[str], i: int) -> bool:
    line = lines[i]
    if CODE_OPEN.match(line) or HEADING.match(line) or BULLET.match(line):
        return True
    if line.startswith(">"):
        return True
    if "|" in line and i + 1 < len(lines) and RULE.match(lines[i + 1]):
        return True
    return False


def render_code(body: str, info: str) -> str:
    lang = f' class="language-{html.escape(info)}"' if info else ""
    return f"<pre><code{lang}>{html.escape(body, quote=False)}</code></pre>"


def render_heading(level: int, text: str) -> str:
    anchor = slug(text)
    return f'<h{level} id="{anchor}">{inline(text)}</h{level}>'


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
        style = f' style="text-align:{aligns[col]}"' if aligns[col] else ""
        return f"<{tag}{style}>{inline(text)}</{tag}>"

    rows = [
        "<tr>"
        + "".join(cell_html("th", c, n) for n, c in enumerate(header))
        + "</tr>"
    ]
    j = i + 2
    while j < len(lines) and lines[j].strip().startswith("|"):
        cells = [c.strip() for c in lines[j].strip().strip("|").split("|")]
        rows.append(
            "<tr>"
            + "".join(
                cell_html("td", c, n if n < len(aligns) else 0)
                for n, c in enumerate(cells)
            )
            + "</tr>"
        )
        j += 1
    return "<table>" + "<thead>" + rows[0] + "</thead><tbody>" + "".join(rows[1:]) + "</tbody></table>", j


def render_list(lines: list[str], i: int) -> tuple[str, int]:
    items: list[tuple[int, bool, str]] = []
    while i < len(lines):
        m = BULLET.match(lines[i])
        if not m:
            break
        items.append((len(m.group(1)), m.group(2)[0].isdigit(), m.group(3)))
        i += 1

    def build(pos: int, indent: int) -> tuple[str, int]:
        ordered = items[pos][1]
        tag = "ol" if ordered else "ul"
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

    html_out, _ = build(0, items[0][0])
    return html_out, i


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
# links between the markdown files and the generated pages


def rewrite_target(target: str, from_readme: bool) -> str:
    if target.startswith(("http://", "https://", "#", "mailto:")):
        return target
    if from_readme and target.startswith("docs/"):
        target = target[len("docs/"):]
    if target.endswith(".md"):
        target = target[: -len(".md")] + ".html"
    if target in ("README.html", "../README.html"):
        target = "index.html"
    return target


def rewrite_links(fragment: str, from_readme: bool) -> str:
    def sub(m: re.Match[str]) -> str:
        attr, value = m.group(1), m.group(2)
        return f'{attr}="{rewrite_target(value, from_readme)}"'

    return re.sub(r'(href|src)="([^"]+)"', sub, fragment)


# ---------------------------------------------------------------------------
# page shell


def nav(current: str) -> str:
    links = []
    for _, out, label in PAGES:
        active = ' class="active"' if out == current else ""
        links.append(f'<a href="{out}"{active}>{label}</a>')
    return "\n        ".join(links)


TEMPLATE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<meta name="description" content="capybara — {tagline}">
<link rel="stylesheet" href="assets/style.css">
</head>
<body>
<div class="shell">
  <aside class="sidebar">
    <a class="brand" href="index.html">
      <span class="mark">cb</span>
      <span class="brand-text">
        <span class="name">capybara</span>
        <span class="tag">{tagline}</span>
      </span>
    </a>
    <nav>
        {nav}
    </nav>
    <div class="side-foot">
      <a href="{repo}">GitHub</a>
      <a href="index.html#limitations">Limitations</a>
    </div>
  </aside>
  <main>
    <article>
{body}
    </article>
    <footer>
      <span>capybara</span>
      <span>built from the markdown in this repository</span>
    </footer>
  </main>
</div>
</body>
</html>
"""


def title_of(markdown: str, fallback: str) -> str:
    m = re.search(r"^#\s+(.+)$", markdown, re.M)
    if not m:
        return fallback
    name = re.sub(r"`", "", m.group(1)).strip()
    return "capybara" if name.lower() == "capybara" else f"{name} — capybara"


def build_page(src: Path, out_name: str, label: str) -> str:
    text = src.read_text()
    from_readme = src.name == "README.md"
    body = rewrite_links(convert(text), from_readme)
    if out_name == "index.html":
        # the sidebar already says "capybara"; the first thing a reader should
        # see is the tagline, not the same word again
        body = re.sub(r"^<h1[^>]*>.*?</h1>\s*", "", body, count=1)
    return TEMPLATE.format(
        title=title_of(text, label),
        tagline=TAGLINE,
        nav=nav(out_name),
        repo=REPO,
        body=body,
    )


LINK = re.compile(r'(?:href|src)="([^"]+)"')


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
            path = target.split("#", 1)[0]
            if not path:
                continue
            if not (page.parent / path).exists():
                broken.append(f"{name}: {target}")
    return broken


def main(argv: list[str]) -> int:
    check_only = "--check" in argv
    written: list[str] = []
    stale: list[str] = []
    for src_rel, out_name, label in PAGES:
        src = ROOT / src_rel
        if not src.exists():
            print(f"missing {src_rel}", file=sys.stderr)
            return 1
        page = build_page(src, out_name, label)
        if check_only:
            current = (DOCS / out_name).read_text() if (DOCS / out_name).exists() else ""
            if current != page:
                stale.append(f"docs/{out_name}")
        else:
            (DOCS / out_name).write_text(page)
        written.append(out_name)

    if check_only:
        css = DOCS / "assets" / "style.css"
        if not css.exists() or css.read_text() != STYLESHEET:
            stale.append("docs/assets/style.css")
        if stale:
            print("generated pages are out of date, run `make site`:", file=sys.stderr)
            for item in stale:
                print(f"  {item}", file=sys.stderr)
            return 1
        print(f"  {len(written)} pages up to date")
        return 0

    (DOCS / "assets").mkdir(exist_ok=True)
    (DOCS / "assets" / "style.css").write_text(STYLESHEET)
    (DOCS / ".nojekyll").write_text("")

    for name in written:
        size = (DOCS / name).stat().st_size
        print(f"  docs/{name}  {size} bytes")
    print(f"  docs/assets/style.css  {len(STYLESHEET)} bytes")

    broken = check_links(written)
    if broken:
        print("\nbroken links:", file=sys.stderr)
        for item in broken:
            print(f"  {item}", file=sys.stderr)
        return 1
    return 0


STYLESHEET = """\
:root {
  --bg: #ffffff;
  --bg-soft: #f6f8fa;
  --fg: #1f2328;
  --fg-muted: #59636e;
  --border: #d1d9e0;
  --accent: #0969da;
  --code-bg: #f6f8fa;
  --sidebar: #fbfcfd;
  --shadow: 0 1px 2px rgba(31, 35, 40, .06), 0 8px 24px rgba(31, 35, 40, .06);
}

@media (prefers-color-scheme: dark) {
  :root {
    --bg: #0d1117;
    --bg-soft: #161b22;
    --fg: #e6edf3;
    --fg-muted: #9198a1;
    --border: #30363d;
    --accent: #4493f8;
    --code-bg: #161b22;
    --sidebar: #0b0f14;
    --shadow: 0 1px 2px rgba(1, 4, 9, .6), 0 8px 24px rgba(1, 4, 9, .4);
  }
}

* { box-sizing: border-box; }

html { -webkit-text-size-adjust: 100%; }

body {
  margin: 0;
  background: var(--bg);
  color: var(--fg);
  font: 16px/1.65 -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif;
}

.shell {
  display: grid;
  grid-template-columns: 268px minmax(0, 1fr);
  min-height: 100vh;
}

/* sidebar ---------------------------------------------------------------- */

.sidebar {
  position: sticky;
  top: 0;
  align-self: start;
  height: 100vh;
  padding: 26px 20px;
  background: var(--sidebar);
  border-right: 1px solid var(--border);
  display: flex;
  flex-direction: column;
  gap: 26px;
  overflow-y: auto;
}

.brand {
  display: flex;
  align-items: center;
  gap: 12px;
  text-decoration: none;
  color: inherit;
}

.mark {
  width: 34px;
  height: 34px;
  flex: none;
  display: grid;
  place-items: center;
  border-radius: 9px;
  background: var(--accent);
  color: #fff;
  font: 600 13px/1 ui-monospace, SFMono-Regular, Menlo, monospace;
  letter-spacing: .02em;
}

.brand-text { display: flex; flex-direction: column; gap: 2px; }
.brand .name { font-weight: 650; letter-spacing: -.01em; }
.brand .tag { font-size: 12px; color: var(--fg-muted); line-height: 1.35; }

.sidebar nav { display: flex; flex-direction: column; gap: 2px; }

.sidebar nav a {
  padding: 7px 11px;
  border-radius: 7px;
  color: var(--fg-muted);
  text-decoration: none;
  font-size: 14.5px;
}

.sidebar nav a:hover { background: var(--bg-soft); color: var(--fg); }

.sidebar nav a.active {
  background: rgba(9, 105, 218, .1);
  background: color-mix(in srgb, var(--accent) 13%, transparent);
  color: var(--accent);
  font-weight: 600;
}

.side-foot {
  margin-top: auto;
  display: flex;
  flex-direction: column;
  gap: 6px;
  font-size: 13px;
}

.side-foot a { color: var(--fg-muted); text-decoration: none; }
.side-foot a:hover { color: var(--accent); }

/* content ---------------------------------------------------------------- */

main {
  min-width: 0;
  padding: 52px 56px 72px;
}

article { max-width: 830px; }

h1, h2, h3, h4 {
  line-height: 1.25;
  letter-spacing: -.015em;
  margin: 2em 0 .6em;
  scroll-margin-top: 24px;
}

h1 { font-size: 2.05em; margin-top: 0; letter-spacing: -.025em; }
h2 { font-size: 1.42em; padding-bottom: .3em; border-bottom: 1px solid var(--border); }
h3 { font-size: 1.13em; }
h4 { font-size: 1em; }

p { margin: 0 0 1.05em; }

article > p:first-of-type {
  font-size: 1.2em;
  line-height: 1.55;
  color: var(--fg);
  margin-bottom: 1.3em;
}

a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; text-underline-offset: 2px; }

strong { font-weight: 650; }

ul, ol { padding-left: 1.4em; margin: 0 0 1.1em; }
li { margin: .3em 0; }
li > ul, li > ol { margin: .3em 0; }

blockquote {
  margin: 1.2em 0;
  padding: .1em 1em;
  border-left: 3px solid var(--border);
  color: var(--fg-muted);
}

/* code ------------------------------------------------------------------- */

code, pre, kbd {
  font-family: ui-monospace, SFMono-Regular, "SF Mono", Menlo, Consolas, monospace;
  font-size: .875em;
}

:not(pre) > code {
  background: var(--code-bg);
  border: 1px solid var(--border);
  border-radius: 5px;
  padding: .12em .38em;
  white-space: nowrap;
}

pre {
  background: var(--code-bg);
  border: 1px solid var(--border);
  border-radius: 9px;
  padding: 15px 17px;
  overflow-x: auto;
  line-height: 1.55;
  margin: 0 0 1.3em;
}

pre code { border: 0; padding: 0; background: none; font-size: .85em; }

/* tables ----------------------------------------------------------------- */

table {
  width: 100%;
  border-collapse: collapse;
  margin: 0 0 1.4em;
  font-size: .94em;
}

th, td {
  text-align: left;
  padding: 9px 13px;
  border: 1px solid var(--border);
  vertical-align: top;
}

th { background: var(--bg-soft); font-weight: 620; }

tbody tr:nth-child(2n) { background: color-mix(in srgb, var(--bg-soft) 55%, transparent); }

/* images ----------------------------------------------------------------- */

img {
  max-width: 100%;
  height: auto;
  display: block;
  margin: 0 0 1.6em;
  border: 1px solid var(--border);
  border-radius: 11px;
  box-shadow: var(--shadow);
}

/* footer ----------------------------------------------------------------- */

footer {
  max-width: 830px;
  margin-top: 64px;
  padding-top: 18px;
  border-top: 1px solid var(--border);
  display: flex;
  justify-content: space-between;
  gap: 16px;
  font-size: 13px;
  color: var(--fg-muted);
}

/* narrow ----------------------------------------------------------------- */

@media (max-width: 900px) {
  .shell { grid-template-columns: 1fr; }
  .sidebar {
    position: static;
    height: auto;
    border-right: 0;
    border-bottom: 1px solid var(--border);
    padding: 18px 20px;
    gap: 16px;
  }
  .sidebar nav { flex-direction: row; flex-wrap: wrap; }
  .side-foot { flex-direction: row; gap: 16px; margin-top: 0; }
  main { padding: 32px 20px 56px; }
  article > p:first-of-type { font-size: 1.05em; }
}
"""


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
