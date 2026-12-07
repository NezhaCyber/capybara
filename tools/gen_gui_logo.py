#!/usr/bin/env python3
"""Draw the GUI app icon: an orange tile with a white capybara head.

The same geometry is repeated in gui/src/ui/logo.v with gg primitives, so the
header mark and the Dock icon are one design, not two. Run from the repo root:

    python3 tools/gen_gui_logo.py
"""

from PIL import Image, ImageDraw

SIZE = 1024
SS = 4  # supersample, then downscale: cheap anti-aliasing
W = SIZE * SS

ORANGE = (249, 115, 22, 255)
ORANGE_DARK = (234, 88, 12, 255)
WHITE = (255, 255, 255, 255)


def s(v):
    return int(round(v * SS))


def main():
    img = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)

    d.rounded_rectangle([s(0), s(0), s(SIZE - 1), s(SIZE - 1)], radius=s(232), fill=ORANGE)

    # ears first: small and set wide, only the top edge clears the head
    d.ellipse([s(238), s(292), s(342), s(396)], fill=WHITE)
    d.ellipse([s(682), s(292), s(786), s(396)], fill=WHITE)

    # head: a wide, low block -- capybara, not bear
    d.rounded_rectangle([s(180), s(330), s(844), s(800)], radius=s(150), fill=WHITE)

    # muzzle: the wide snout, a shade warmer than the head
    d.rounded_rectangle([s(320), s(560), s(704), s(800)], radius=s(96), fill=(255, 247, 237, 255))

    # eyes sit high and wide
    d.ellipse([s(348), s(440), s(392), s(484)], fill=ORANGE)
    d.ellipse([s(632), s(440), s(676), s(484)], fill=ORANGE)

    # two nostrils and a wide mouth line
    d.rounded_rectangle([s(418), s(636), s(462), s(668)], radius=s(14), fill=ORANGE)
    d.rounded_rectangle([s(562), s(636), s(606), s(668)], radius=s(14), fill=ORANGE)
    d.rounded_rectangle([s(470), s(720), s(554), s(734)], radius=s(7), fill=ORANGE)

    img = img.resize((SIZE, SIZE), Image.LANCZOS)
    img.save("gui/assets/logo.png")
    print("wrote gui/assets/logo.png")


if __name__ == "__main__":
    main()
