#!/usr/bin/env python3
"""Draws the background of the Mac disk image's window, which shows people
how to install: drag Fortiva VPN to the Applications folder beside it.

    python3 macos/dmg_background.py     # needs Pillow

It writes macos/dmg/background.png at the window's size in points and
background@2x.png for Retina screens. macos/disk_image.sh puts both in the
disk image and places the two icons where this drawing expects them
(APP and APPLICATIONS below, the icons' centres), so change both together.

The window is dark, as the app is. Finder writes the icons' names in white
in dark mode and in black in light mode, whatever the picture, so each
name sits on a grey plate on which both read (contrast about 4.6 to 1). The words are English only, as the
release page is (CLAUDE.md, "Language").
"""

from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "macos/dmg"
FONTS = ROOT / "assets/fonts/Inter"

# The window's content, in points.
WIDTH, HEIGHT = 660, 380
# The icons' centres, in points from the top left, and their size. Kept in
# step with macos/disk_image.sh.
APP = (170, 196)
APPLICATIONS = (490, 196)
ICON = 128
# Where Finder writes an icon's name: its first line's centre, below the
# icon, at the text size disk_image.sh sets (13).
LABEL_Y = APP[1] + ICON // 2 + 18

# The app's colours (lib/core/design_system.dart).
CANVAS_TOP = (0x1B, 0x21, 0x27)  # surface
CANVAS_BOTTOM = (0x0A, 0x0E, 0x12)  # canvasDeep
TEXT = (0xED, 0xF0, 0xF3)  # textPrimary
TEXT_SOFT = (0xB7, 0xBF, 0xC6)  # textSecondary
BRAND = (0xF2, 0x6B, 0x4A)  # brandBright
# As far from white as from black: 4.6 to 1 against each.
PLATE = (0x6F, 0x76, 0x7D)

TITLE = "Drag Fortiva VPN to Applications"
SUBTITLE = "Then open it from your Applications folder."


def font(weight: str, size: float, scale: int) -> ImageFont.FreeTypeFont:
    return ImageFont.truetype(str(FONTS / f"Inter-{weight}.ttf"), round(size * scale))


def centred(draw: ImageDraw.ImageDraw, y: float, text: str, face: ImageFont.FreeTypeFont,
            fill: tuple[int, int, int], scale: int) -> None:
    """[text] with its middle at [y] points, across the middle of the window."""
    draw.text((WIDTH * scale / 2, y * scale), text, font=face, fill=fill, anchor="mm")


def background(scale: int) -> Image.Image:
    w, h = WIDTH * scale, HEIGHT * scale
    image = Image.new("RGB", (w, h))
    # A soft fall from the top, as the app's screens have.
    top, bottom = CANVAS_TOP, CANVAS_BOTTOM
    for y in range(h):
        t = y / (h - 1)
        image.paste(tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)), (0, y, w, y + 1))

    # A faint glow of the brand under the arrow.
    glow = Image.new("L", (w, h), 0)
    ImageDraw.Draw(glow).ellipse(
        [(WIDTH / 2 - 150) * scale, (APP[1] - 70) * scale,
         (WIDTH / 2 + 150) * scale, (APP[1] + 70) * scale], fill=40)
    glow = glow.filter(ImageFilter.GaussianBlur(50 * scale))
    image = Image.composite(Image.new("RGB", (w, h), BRAND), image, glow)

    draw = ImageDraw.Draw(image)
    centred(draw, 64, TITLE, font("SemiBold", 22, scale), TEXT, scale)
    centred(draw, 94, SUBTITLE, font("Regular", 13, scale), TEXT_SOFT, scale)

    # The arrow, from the app to the folder.
    gap = ICON / 2 + 26
    x0, x1, y = (APP[0] + gap) * scale, (APPLICATIONS[0] - gap) * scale, APP[1] * scale
    width = round(5 * scale)
    head = 16 * scale
    draw.line([(x0, y), (x1 - width, y)], fill=BRAND, width=width)
    draw.line([(x1 - head, y - head), (x1, y), (x1 - head, y + head)], fill=BRAND,
              width=width, joint="curve")
    for x, yy in [(x0, y), (x1 - head, y - head), (x1 - head, y + head), (x1, y)]:
        r = width / 2
        draw.ellipse([x - r, yy - r, x + r, yy + r], fill=BRAND)

    # The plate under each name. Finder writes a name no wider than about
    # the icon's width plus a little.
    for cx in (APP[0], APPLICATIONS[0]):
        draw.rounded_rectangle(
            [(cx - 60) * scale, (LABEL_Y - 11) * scale, (cx + 60) * scale, (LABEL_Y + 11) * scale],
            radius=11 * scale, fill=PLATE)
    return image


def main() -> None:
    OUT.mkdir(exist_ok=True)
    background(1).save(OUT / "background.png", optimize=True)
    background(2).save(OUT / "background@2x.png", optimize=True)
    print(f"wrote {OUT / 'background.png'} and background@2x.png")


if __name__ == "__main__":
    main()
