#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
"""Paint Despicable's exterior sign faces and fit them to the existing model.

Pass the pre-sign 126-blender.glb from Git or a local backup. The original
cabinets, neon rims, pole and collision are retained.
"""
from __future__ import annotations

import argparse
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
from PIL import Image, ImageDraw, ImageFont

from casino_sign_models import collision_hash
from fix_mirrored_textures import (
    ASSETS, CATALOG, MATERIALS, ROOT, load_json, read_glb, save_json, set_hashes, sha, write_glb,
)
from model_occluders import OUTPUT as OCCLUDERS, model_boxes
from model_art.roadside_sign_faces import add_face, cabinet_front, embed_atlases
from split_model_palms import parts_of, strip, triangle_count

CODE = 126
BASE_SHA = 'f234fdfc958f56236c7e2ccd6683f9413bf5987285e70f5786c3a34863fab98b'
FONT = ROOT / 'game/assets/fonts/biorhyme/BioRhyme-Medium.ttf'
ATLAS_SIZE = (1024, 512)
# x, y, width, height in atlas pixels. Leave gutters for texture filtering.
PANELS = {'fascia': (12, 8, 1000, 142), 'pole': (12, 162, 304, 342), 'side': (332, 162, 590, 86)}
INK = (31, 33, 34)
CREAM = (255, 237, 192)
GOLD = (241, 173, 86)
CORAL = (189, 69, 51)
TEAL = (29, 110, 106)
LETTER_GLOW = (205, 151, 84)
ACCENT_GLOW = (114, 70, 27)
TITLE = "DESPICABLE'S"


def mascot(size: int) -> tuple[Image.Image, Image.Image]:
    """Original sign-painter portrait of the store's mustachioed black-hat mascot."""
    color = Image.new('RGBA', (600, 600))
    light = Image.new('RGBA', color.size)
    art = ImageDraw.Draw(color)
    glow = ImageDraw.Draw(light)

    def coords(points):
        return [(round(x * 3), round(y * 3)) for x, y in points]

    def oval(bounds, fill, emission=None):
        box = tuple(int(value * 3) for value in bounds)
        art.ellipse(box, fill=fill)
        if emission is not None:
            glow.ellipse(box, fill=emission)

    def shape(first, segments, fill, emission=None):
        # Sample cubic curves for round cheeks, curls and a swept hat brim.
        points = [first]
        for a, b, end in segments:
            start = points[-1]
            for t in np.linspace(0, 1, 17)[1:]:
                s = 1 - t
                points.append(tuple(s**3 * start[i] + 3*s*s*t*a[i] + 3*s*t*t*b[i] + t**3*end[i]
                                    for i in range(2)))
        art.polygon(coords(points), fill=fill)
        if emission is not None:
            glow.polygon(coords(points), fill=emission)

    oval((12, 15, 188, 191), INK)
    oval((17, 17, 183, 183), GOLD, ACCENT_GLOW)
    oval((23, 23, 177, 177), (118, 45, 42), (4, 1, 1))
    oval((29, 29, 171, 171), (238, 195, 128), (89, 47, 15))
    # Collar, then the face and black hat.
    art.polygon(coords([(49, 151), (78, 139), (121, 139), (152, 151), (132, 167),
                        (101, 175), (68, 168)]), fill=INK)
    shape((51, 83), [((70, 66), (133, 64), (150, 84)), ((153, 103), (145, 132), (126, 144)),
                     ((111, 157), (87, 155), (73, 144)), ((54, 132), (46, 102), (51, 83))],
          CREAM, (137, 85, 37))
    shape((65, 75), [((64, 63), (65, 26), (74, 19)), ((78, 16), (87, 31), (103, 30)),
                     ((119, 29), (130, 12), (138, 19)), ((146, 29), (145, 54), (147, 61)),
                     ((128, 74), (91, 79), (65, 75))], INK, (3, 2, 1))
    shape((65, 63), [((86, 66), (128, 56), (145, 50)), ((146, 53), (146, 58), (147, 62)),
                     ((127, 73), (86, 79), (65, 74))], CORAL, (108, 29, 10))
    shape((38, 77), [((53, 72), (93, 72), (121, 64)), ((155, 55), (171, 48), (173, 56)),
                     ((174, 68), (143, 80), (111, 86)), ((79, 91), (43, 98), (34, 89)),
                     ((31, 84), (33, 80), (38, 77))], INK, (3, 2, 1))
    # Slanted brows, eyes, curling moustache and crooked grin.
    for points in [[(65, 96), (69, 91), (88, 98), (87, 103)],
                   [(111, 96), (130, 87), (136, 90), (117, 101)]]:
        art.polygon(coords(points), fill=INK)
    oval((77, 101, 85, 108), INK, (5, 3, 1))
    oval((118, 99, 126, 106), INK, (5, 3, 1))
    shape((100, 113), [((84, 117), (85, 128), (74, 120)), ((68, 116), (69, 109), (73, 108)),
                       ((60, 106), (63, 126), (74, 130)), ((84, 134), (95, 127), (100, 123)),
                       ((108, 128), (119, 130), (128, 124)), ((143, 115), (137, 102), (128, 106)),
                       ((135, 111), (127, 119), (120, 117)), ((113, 114), (108, 108), (100, 113))],
          INK, (5, 3, 1))
    shape((86, 132), [((99, 137), (112, 134), (122, 127)), ((120, 143), (96, 149), (86, 132))],
          INK, (5, 3, 1))
    shape((94, 135), [((104, 135), (113, 132), (118, 131)), ((114, 138), (103, 141), (94, 135))],
          CREAM, LETTER_GLOW)
    bow = [(78, 151), (99, 157), (122, 150), (122, 166), (100, 162), (79, 167)]
    art.polygon(coords(bow), fill=CORAL)
    glow.polygon(coords(bow), fill=(91, 24, 9))
    return tuple(layer.resize((size, size), Image.Resampling.LANCZOS) for layer in (color, light))


def paint(panel: str) -> tuple[Image.Image, Image.Image]:
    """Draw the two channels from the same masks so the night print registers."""
    _, _, width, height = PANELS[panel]
    scale = 3
    size = (width * scale, height * scale)
    color = Image.new('RGB', size, CORAL if panel == 'fascia' else TEAL)
    light = Image.new('RGB', size)
    face = ImageDraw.Draw(color)
    lamp = ImageDraw.Draw(light)

    def rule(x, y, half, radius=3):
        face.line([(x*scale-half*scale, y*scale), (x*scale+half*scale, y*scale)],
                  fill=GOLD, width=scale)
        star = [(x-radius*2, y), (x, y-radius), (x+radius*2, y), (x, y+radius)]
        polygon = [(u*scale, v*scale) for u, v in star]
        face.polygon(polygon, fill=CREAM)
        lamp.polygon(polygon, fill=ACCENT_GLOW)

    def label(text, x, y, max_width, cap_height, ink=CREAM, emission=LETTER_GLOW):
        font = ImageFont.truetype(FONT, 120 * scale)
        left, top, right, bottom = font.getbbox(text, stroke_width=scale)
        mask = Image.new('L', (right-left, bottom-top))
        ImageDraw.Draw(mask).text((-left, -top), text, font=font, fill=255, stroke_width=scale)
        factor = min(max_width * scale / mask.width, cap_height * scale / mask.height)
        mask = mask.resize((round(mask.width * factor), round(mask.height * factor)), Image.Resampling.LANCZOS)
        at = (round(x * scale - mask.width / 2), round(y * scale - mask.height / 2))
        if ink != GOLD:
            color.paste(INK, (at[0]+2*scale, at[1]+2*scale), mask)
        color.paste(ink, at, mask)
        light.paste(emission, at, mask)

    def badge(x, y, diameter):
        for canvas, layer in zip((color, light), mascot(diameter * scale)):
            canvas.paste(layer, (x*scale-layer.width//2, y*scale-layer.height//2), layer)

    if panel == 'fascia':
        badge(105, 70, 123)
        label(TITLE, 581, 50, 752, 62)
        label('LOW-DOWN PRICES', 581, 109, 420, 23, GOLD, ACCENT_GLOW)
        rule(315, 110, 48)
        rule(847, 110, 48)
    elif panel == 'pole':
        badge(152, 108, 174)
        label(TITLE, 152, 218, 268, 44)
        rule(152, 252, 105)
        label('MART', 152, 284, 168, 33, GOLD, ACCENT_GLOW)
    else:
        edge = tuple(v * scale for v in (5, 5, width-6, height-6))
        face.rounded_rectangle(edge, radius=8*scale, outline=GOLD, width=2*scale)
        badge(54, 43, 66)
        label(TITLE, 326, 43, 466, 49)
    return tuple(layer.resize((width, height), Image.Resampling.LANCZOS) for layer in (color, light))


def paint_atlases() -> tuple[Image.Image, Image.Image]:
    atlases = tuple(Image.new('RGB', ATLAS_SIZE) for _ in range(2))
    for name, (x, y, _, _) in PANELS.items():
        for atlas, face in zip(atlases, paint(name)):
            # Extend the edge colors into the gutters to avoid dark mip seams.
            pixels = np.pad(np.asarray(face), ((4, 4), (4, 4), (0, 0)), mode='edge')
            atlas.paste(Image.fromarray(pixels), (x-4, y-4))
    return atlases


def compose(base: bytes, images: dict[str, bytes]) -> bytes:
    if sha(base) != BASE_SHA:
        raise ValueError('expected the stock 126-blender.glb from before the textured signs')
    doc, binary = read_glb(base)
    parts = parts_of(doc, binary)
    lettering = [p for p in parts if p['material'] in ('sign_ink', 'sign_ivory')
                 or (p['material'] == 'sign_coral' and len(p['tris']) == 8)
                 or (p['material'] == 'sign_neon_ivory' and p['lo'][2] > 3.5)]
    if sum(len(part['tris']) for part in lettering) != 6912:
        raise ValueError('the model no longer has the expected lettering and mascots')
    fascia = next(p for p in parts if p['material'] == 'sign_coral' and len(p['tris']) == 28)
    pole = next(p for p in parts if p['material'] == 'sign_teal')
    fascia_drop, fascia_positions, fascia_indices = cabinet_front(doc, binary, fascia)
    pole_drop, pole_positions, pole_indices = cabinet_front(doc, binary, pole)
    doc, binary, _ = strip(doc, binary, [{'parts': lettering + [fascia_drop, pole_drop]}])
    textures = embed_atlases(doc, binary, images)
    add_face(doc, binary, 'Despicables fascia sign face', 0, fascia_positions, fascia_indices, (0, 0, 1),
             textures, PANELS['fascia'], ATLAS_SIZE)
    add_face(doc, binary, 'Despicables pole sign face', 1, pole_positions, pole_indices, (0, 0, 1),
             textures, PANELS['pole'], ATLAS_SIZE)
    # The painted side panel sits on the +X face of the existing teal canopy.
    side = np.array([[6.256, 3.39, .12], [6.256, 3.39, -3.48],
                     [6.256, 3.915, -3.48], [6.256, 3.915, .12]])
    add_face(doc, binary, 'Despicables side sign face', 2, side, np.array([0, 1, 2, 0, 2, 3]), (1, 0, 0),
             textures, PANELS['side'], ATLAS_SIZE)
    while len(binary) % 4:
        binary.append(0)
    doc['buffers'] = [{'byteLength': len(binary)}]
    result = write_glb(doc, binary)
    if collision_hash(base) != collision_hash(result):
        raise ValueError('sign composition changed store collision')
    return result


def build(base_path: Path) -> None:
    model = ASSETS / '126-blender.glb'
    current = sha(model.read_bytes())
    catalog = load_json(CATALOG)
    entry = next(row for row in catalog['entries'] if row['code'] == CODE)
    if current != entry['glb_sha256']:
        raise ValueError('current store model has unrecorded changes')
    base = base_path.read_bytes()
    images = {}
    for channel, atlas in zip(('color', 'light'), paint_atlases()):
        encoded = BytesIO()
        atlas.save(encoded, format='PNG', optimize=True)
        images[f'126-sign-{channel}'] = encoded.getvalue()
    output = compose(base, images)
    doc, binary = read_glb(output)
    triangles = triangle_count(doc, binary)
    with TemporaryDirectory(prefix='despicables-signs-') as temporary:
        candidate = Path(temporary) / model.name
        candidate.write_bytes(output)
        boxes = model_boxes(candidate)
    for name, png in images.items():
        (ASSETS / f'{model.stem}_{name}.png').write_bytes(png)
    model.write_bytes(output)
    set_hashes(CODE, output)
    catalog = load_json(CATALOG)
    entry = next(row for row in catalog['entries'] if row['code'] == CODE)
    entry['triangles'] = triangles
    save_json(CATALOG, catalog)
    materials = load_json(MATERIALS)
    row = next(row for row in materials['models'] if row['code'] == CODE)
    row['textured_materials'] = sum(
        'baseColorTexture' in material.get('pbrMetallicRoughness', {}) for material in doc['materials']
    )
    save_json(MATERIALS, materials)
    occluders = load_json(OCCLUDERS)
    occluders['models'][str(CODE)] = {'boxes': boxes, 'glb_sha256': sha(output)}
    save_json(OCCLUDERS, occluders)
    print(f'Despicable’s exterior: {triangles} triangles, two {ATLAS_SIZE[0]}x{ATLAS_SIZE[1]} atlases')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('base', type=Path)
    build(parser.parse_args().base)
