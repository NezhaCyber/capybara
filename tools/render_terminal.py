#!/usr/bin/env python3
"""Render a captured terminal session as a PNG.

Input is the plain text written by tools/capture.sh: lines beginning with
"$ " are commands, everything else is output. Output is a terminal window at
2x, so the text stays sharp on a retina display.

    tools/render_terminal.py docs/captures/quickstart.txt docs/images/quickstart.png

Colour is applied by shape, not by command: "ok" lines green, "FAIL" red,
anything starting with "capybara:" gets the dim treatment it has on a real
terminal, everything else is plain foreground.
"""

from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

SCALE = 2
FONT_PATH = "/System/Library/Fonts/Menlo.ttc"

BG = "#17191d"
BAR = "#23262b"
BORDER = "#0d0e10"
FG = "#d7dae0"
DIM = "#6b7280"
PROMPT_PATH = "#7aa2f7"
PROMPT_SIGN = "#9ece6a"
OK = "#9ece6a"
FAIL = "#f7768e"
ACCENT = "#e0af68"

TITLE = "capybara — zsh"
TITLE_H = 34
PAD_X = 26
PAD_Y = 22
LINE = 23
SIZE = 14
GUTTER = 18  # space between the prompt column and the command text


def load_font(size: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(FONT_PATH, size * SCALE, index=0)


def split_prompt(line: str) -> tuple[str, str] | None:
    if not line.startswith("$ "):
        return None
    return "", line[2:]


def classify(line: str) -> str:
    if line.startswith("ok "):
        return OK
    if line.startswith("FAIL"):
        return FAIL
    if line.startswith("\u2714"):          # the CLI's success rows
        return OK
    if line.startswith("\u2716"):          # and its failure rows
        return FAIL
    if line.startswith("capybara \u00b7"):
        return ACCENT                 # the command banner
    if line.startswith("capybara "):
        return DIM                    # daemon log lines
    if line.startswith("[guest]"):
        return DIM
    if line.startswith("\u00b7"):
        return DIM                    # dim notes ("guest booting ...")
    if line and set(line) <= set("\u2500-"):
        return DIM                    # the rule under a banner
    if line.startswith("capybara:"):
        return DIM
    if line.startswith("#"):
        return ACCENT
    return FG


def render(src: Path, dst: Path) -> None:
    lines = src.read_text().rstrip("\n").splitlines()

    font = load_font(SIZE)
    bold = ImageFont.truetype(FONT_PATH, SIZE * SCALE, index=1)

    probe = ImageDraw.Draw(Image.new("RGB", (1, 1)))
    char_w = probe.textlength("M" * 20, font=font) / 20

    prompt = "~/capybara"
    prompt_w = max(
        probe.textlength(f"{prompt} $ ", font=font),
        probe.textlength(f"{prompt} $ ", font=font),
    )
    widest = max(
        (probe.textlength(("$ " if l.startswith("$ ") else "") + l, font=font)
         for l in lines),
        default=0,
    )
    text_w = max(prompt_w + widest, 430 * SCALE)

    body_h = PAD_Y * 2 + LINE * SCALE * len(lines)
    width = int(PAD_X * 2 * SCALE + text_w)
    height = int(TITLE_H * SCALE + body_h)

    img = Image.new("RGB", (width, height), BG)
    d = ImageDraw.Draw(img)

    # window chrome
    d.rectangle([0, 0, width, TITLE_H * SCALE], fill=BAR)
    r = 5 * SCALE
    for i, colour in enumerate(("#ff5f57", "#febc2e", "#28c840")):
        cx = (18 + i * 18) * SCALE
        cy = TITLE_H * SCALE // 2
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=colour)
    tw = d.textlength(TITLE, font=font)
    d.text(((width - tw) / 2, (TITLE_H * SCALE - SIZE * SCALE) / 2 - 2),
           TITLE, font=font, fill=DIM)

    # body
    x0 = PAD_X * SCALE
    y = TITLE_H * SCALE + PAD_Y * SCALE
    for line in lines:
        if line.startswith("$ "):
            cmd = line[2:]
            d.text((x0, y), prompt, font=font, fill=PROMPT_PATH)
            pw = d.textlength(prompt, font=font)
            d.text((x0 + pw, y), " $ ", font=font, fill=PROMPT_SIGN)
            sw = d.textlength(" $ ", font=font)
            d.text((x0 + pw + sw, y), cmd, font=bold, fill=FG)
        elif line:
            d.text((x0, y), line, font=font, fill=classify(line))
        y += LINE * SCALE

    # hairline border so the image does not float on a white page
    d.rectangle([0, 0, width - 1, height - 1], outline=BORDER)

    dst.parent.mkdir(parents=True, exist_ok=True)
    img.save(dst, optimize=True)
    print(f"{dst}  {width}x{height}")


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__.strip().splitlines()[0], file=sys.stderr)
        print("usage: render_terminal.py <capture.txt> <out.png>", file=sys.stderr)
        return 2
    render(Path(argv[1]), Path(argv[2]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
