#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""Draw the four in-game slogans using the project's licensed Overpass font."""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "game/assets"
FONT = ASSETS / "fonts/overpass/Overpass-wght.ttf"
OUTPUT = ASSETS / "desert-dreams-disasters/placards"
SIZE = (640, 400)

SIGNS = (
    ("outrage", ("IT'S AN", "OUTRAGE"), "#f2e5c6", "#872920"),
    ("i-protest", ("I PROTEST",), "#e1e5c9", "#234e42"),
    ("shame-on-the-mayor", ("SHAME ON", "THE MAYOR"), "#f6e3b5", "#392522"),
    ("angry-with-a-sign", ("I'M ANGRY", "AND I HAVE", "A SIGN"), "#eee1cb", "#21384b"),
)


def draw_sign(stem, lines, paper, ink):
    image = Image.new("RGB", SIZE, paper)
    draw = ImageDraw.Draw(image)
    for font_size in range(145, 24, -1):
        font = ImageFont.truetype(FONT, font_size)
        font.set_variation_by_axes([900])
        boxes = [font.getbbox(line) for line in lines]
        leading = round(font_size * .16)
        height = sum(bottom - top for _, top, _, bottom in boxes) + leading * (len(lines) - 1)
        if max(right - left for left, _, right, _ in boxes) <= 550 and height <= 305:
            break
    y = (SIZE[1] - height) / 2
    for line, (left, top, right, bottom) in zip(lines, boxes):
        x = (SIZE[0] - (right - left)) / 2 - left
        draw.text((round(x), round(y - top)), line, font=font, fill=ink)
        y += bottom - top + leading
    draw.rectangle((17, 17, SIZE[0] - 18, SIZE[1] - 18), outline=ink, width=4)
    image.save(OUTPUT / f"{stem}.png", optimize=True)


def main():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for sign in SIGNS:
        draw_sign(*sign)


if __name__ == "__main__":
    main()
