# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
"""Supersampled painted enamel and matching night emission for static signs."""

import numpy as np
from PIL import Image, ImageDraw, ImageFont

INK = (25, 33, 40)
CREAM = (255, 238, 198)
GOLD = (250, 181, 86)
WARM_LIGHT = (200, 146, 79)
AMBER_LIGHT = (123, 74, 28)
SCALE = 3


class SignPaint:
    """Draw the color art and corresponding selective emission at the same scale."""

    def __init__(self, size, background, font):
        self.size = size
        self.color = Image.new('RGB', tuple(v*SCALE for v in size), background)
        self.light = Image.new('RGB', self.color.size)
        self.ink = ImageDraw.Draw(self.color)
        self.glow = ImageDraw.Draw(self.light)
        self.font = ImageFont.truetype(font, 128*SCALE)

    def polygon(self, points, color, light=None):
        points = [(round(x*SCALE), round(y*SCALE)) for x, y in points]
        self.ink.polygon(points, fill=color)
        if light is not None:
            self.glow.polygon(points, fill=light)

    def line(self, points, width, color, light=None):
        points = [(round(x*SCALE), round(y*SCALE)) for x, y in points]
        self.ink.line(points, fill=color, width=width*SCALE, joint='curve')
        if light is not None:
            self.glow.line(points, fill=light, width=width*SCALE, joint='curve')

    def ellipse(self, box, color, light=None):
        box = tuple(round(value*SCALE) for value in box)
        self.ink.ellipse(box, fill=color)
        if light is not None:
            self.glow.ellipse(box, fill=light)

    def oval_line(self, center, radius, angle, width, color, light, start=0, end=360):
        phase = np.deg2rad(np.linspace(start, end, 100))
        tilt = np.deg2rad(angle)
        x = radius[0]*np.cos(phase)
        y = radius[1]*np.sin(phase)
        points = zip(center[0] + x*np.cos(tilt) - y*np.sin(tilt),
                     center[1] + x*np.sin(tilt) + y*np.cos(tilt))
        self.line(points, width, color, light)

    def star(self, x, y, radius, color=GOLD, light=AMBER_LIGHT):
        self.polygon([(x,y-radius),(x+radius*.18,y-radius*.19),(x+radius*.75,y),
                      (x+radius*.18,y+radius*.19),(x,y+radius),(x-radius*.18,y+radius*.19),
                      (x-radius*.75,y),(x-radius*.18,y-radius*.19)], color, light)

    def border(self, inset, color=GOLD, light=None):
        width, height = self.size
        box = tuple(v*SCALE for v in (inset, inset, width-inset-1, height-inset-1))
        self.ink.rounded_rectangle(box, radius=13*SCALE, outline=color, width=2*SCALE)
        if light is not None:
            self.glow.rounded_rectangle(box, radius=13*SCALE, outline=light, width=2*SCALE)

    def label(self, text, center, box, color=CREAM, light=WARM_LIGHT, shadow=True):
        left, top, right, bottom = self.font.getbbox(text, stroke_width=SCALE)
        mask = Image.new('L', (right-left, bottom-top))
        ImageDraw.Draw(mask).text((-left, -top), text, font=self.font, fill=255, stroke_width=SCALE)
        ratio = min(box[0] * SCALE / mask.width, box[1] * SCALE / mask.height)
        mask = mask.resize((round(mask.width*ratio), round(mask.height*ratio)), Image.Resampling.LANCZOS)
        x, y = (round(c*SCALE - n/2) for c, n in zip(center, mask.size))
        if shadow:
            self.color.paste(INK, (x+3*SCALE, y+3*SCALE), mask)
        self.color.paste(color, (x, y), mask)
        self.light.paste(light, (x, y), mask)
        return mask, (x, y)

    def finish(self):
        return tuple(layer.resize(self.size, Image.Resampling.LANCZOS) for layer in (self.color, self.light))
