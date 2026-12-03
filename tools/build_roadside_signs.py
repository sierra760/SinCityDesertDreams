#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
"""Paint the five companion businesses in the Atomic Vegas roadside sign set.

Pass a directory containing the five pre-texture GLBs. The painted faces
replace old logo geometry on exactly those models. Cabinets, supports,
architectural trim, pump hardware and the drive-in screen are retained.
"""
from __future__ import annotations

import argparse
from io import BytesIO
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np
from PIL import Image

from casino_sign_models import collision_hash
from fix_mirrored_textures import ROOT, load_json, read_glb, save_json, sha, write_glb
from model_art.roadside_sign_faces import add_face, cabinet_front, embed_atlases
from model_art.sign_paint import AMBER_LIGHT, CREAM, GOLD, INK, WARM_LIGHT, SignPaint
from model_occluders import model_boxes
from split_model_palms import parts_of, strip, triangle_count

SOURCES = {
    125: '60483abc1dbb627e99a5bb491ebf9dca395e9e62b516ae91f16ddbfa156d12b3',
    127: '1596a84d00a328571df3ff776820c4370edf55093452b89975d5aa501d71916d',
    131: '9e96e73de9b6f2139f15863b77d35d78eccde1d21c573ada241954dfdf253e74',
    148: '0fb9e15e9d417c9fee3115931da6c1f5cc92798e377d7524d6bf80d516405f30',
    182: '6c5f6994daeaae4dfee6562f039aa93fd0509d4b0f2c2fd1510c3cf3295421ca',
}
ATLAS = {125: (1024, 512), 127: (1024, 512), 131: (1024, 256), 148: (1024, 512), 182: (1024, 512)}
# x, y, width, height. Each rectangle matches its measured cabinet aspect.
FACES = {
    125: {'lodge': (12, 12, 1000, 179), 'rooms': (12, 207, 370, 110)},
    127: {'pylon': (12, 12, 848, 364), 'pump': (12, 392, 152, 110)},
    131: {'toys': (12, 12, 1000, 176)},
    148: {'plaza': (12, 12, 1000, 486)},
    182: {'marquee': (12, 12, 992, 400), 'tickets': (12, 426, 350, 70)},
}
FONT_DIR = ROOT / 'game/assets/fonts'
WESTERN = FONT_DIR / 'biorhyme/BioRhyme-Medium.ttf'
ATOMIC = FONT_DIR / 'atomic-age/AtomicAge-Regular.ttf'
SWANKY = FONT_DIR / 'fontdiner-swanky/FontdinerSwanky-Regular.ttf'

JADE = (129, 223, 186)
CORAL = (241, 112, 77)
JADE_LIGHT = (58, 157, 126)
RED_LIGHT = (126, 38, 16)


def lodge(p):
    # A brass horseshoe stamped into a two-tone enamel roundel.
    p.ellipse((36, 16, 181, 161), INK)
    p.ellipse((41, 18, 177, 154), GOLD, AMBER_LIGHT)
    p.ellipse((47, 24, 171, 148), (23, 101, 88), (12, 26, 16))
    p.oval_line((109,80), (40,43), 0, 18, INK, None, -28, 208)
    p.oval_line((109,78), (40,43), 0, 13, GOLD, WARM_LIGHT, -28, 208)
    for angle in np.deg2rad([8, 43, 77, 105, 139, 174]):
        x, y = 109 + 40*np.cos(angle), 78 + 43*np.sin(angle)
        p.ellipse((x-2.2, y-2.2, x+2.2, y+2.2), (112,65,42), (5,2,1))
    p.star(109, 70, 19)
    p.label('LOST WAGES', (590, 65), (740, 77))
    p.label('LODGE', (590, 133), (290, 38), GOLD, AMBER_LIGHT)
    for x in (365, 815):
        p.line([(x-54,133),(x+54,133)], 2, GOLD)
        p.star(x, 133, 8)


def rooms(p):
    p.border(10, GOLD, (53,26,8))
    p.label('ROOMS', (185, 53), (255, 47), GOLD, WARM_LIGHT)


def jackpot(p):
    p.polygon([(0,321),(848,286),(848,364),(0,364)], (157,55,45))
    p.label('JACKPOT', (425, 107), (610, 81))
    for x, icon in [(304, 'cherries'), (424, 'seven'), (544, 'star')]:
        y = 196
        p.polygon([(x,y-48),(x+49,y),(x,y+48),(x-49,y)], INK)
        p.polygon([(x,y-44),(x+43,y),(x,y+42),(x-43,y)], GOLD, AMBER_LIGHT)
        p.polygon([(x,y-36),(x+35,y),(x,y+34),(x-35,y)], (19,92,87), (2,14,10))
        if icon == 'cherries':
            p.line([(x-9,y+3),(x+5,y-17),(x+12,y+5)], 3, JADE, JADE_LIGHT)
            p.ellipse((x-17,y-1,x-2,y+14), CORAL, RED_LIGHT)
            p.ellipse((x+5,y+1,x+20,y+16), CORAL, RED_LIGHT)
        elif icon == 'seven':
            p.label('7', (x,y), (29,38), CREAM, WARM_LIGHT, False)
        else:
            p.star(x,y,22,CREAM,WARM_LIGHT)
    p.label('FUEL', (424, 274), (280, 49), GOLD, AMBER_LIGHT)
    for x in (294,554):
        p.line([(x-38,274),(x+38,274)], 2, GOLD)
        p.star(x,274,9)


def pump(p):
    p.polygon([(0,71),(152,71),(152,110),(0,110)], (19,92,87))
    p.label('FUEL', (76, 90), (100, 23), CREAM, (83,57,23), False)
    for x in (17, 135):
        p.star(x,90,9)


def toys(p):
    # The tin rocket and porthole sit in front of the back half of the orbit.
    p.oval_line((130,88), (91,43), -19, 5, GOLD, AMBER_LIGHT, 0, 180)
    p.polygon([(105,113),(123,113),(116,150),(104,133),(91,141)], CORAL, RED_LIGHT)
    p.polygon([(110,112),(118,112),(110,138),(103,125)], GOLD, AMBER_LIGHT)
    p.polygon([(142,92),(143,122),(121,111),(93,111),(73,124),(82,98)], (22,110,109), JADE_LIGHT)
    p.polygon([(98,105),(101,72),(119,40),(147,23),(154,56),(145,89),(124,115)], INK)
    p.polygon([(103,102),(106,72),(123,43),(146,25),(150,55),(141,88),(123,110)], CREAM, (136,95,44))
    p.polygon([(144,30),(146,54),(135,83),(119,104),(123,110),(141,88),(150,55),(146,25)],
              (211,157,99), (78,41,16))
    p.polygon([(122,43),(146,25),(150,55)], CORAL, RED_LIGHT)
    p.ellipse((117,62,140,85), INK, (5,4,2))
    p.ellipse((120,64,137,81), (46,150,137), JADE_LIGHT)
    p.ellipse((122,66,129,71), JADE, WARM_LIGHT)
    p.oval_line((130,88), (91,43), -19, 5, GOLD, AMBER_LIGHT, 180, 360)
    p.star(214,69,15)
    p.star(65,53,11,CREAM,WARM_LIGHT)
    p.label('ATOMIC', (601, 63), (678, 82))
    p.label('TOY CO.', (601, 134), (360, 40), GOLD, AMBER_LIGHT)
    p.star(363,134,11)
    p.star(839,134,11)


def cactus_badge(p, x, y, flipped):
    p.ellipse((x-86,y-86,x+86,y+86), INK)
    p.ellipse((x-81,y-81,x+81,y+81), GOLD, AMBER_LIGHT)
    p.ellipse((x-75,y-75,x+75,y+75), (112,49,53), (13,4,3))
    sun = x - flipped*22
    p.ellipse((sun-29,y-54,sun+29,y+4), (250,157,102), (91,38,18))
    p.polygon([(x-69,y+28),(x-32,y+14),(x+1,y+28),(x+30,y+19),(x+68,y+31),
               (x+51,y+53),(x+26,y+67),(x-30,y+67),(x-55,y+50)], (172,76,56))
    p.line([(x,y+53),(x,y-41)], 20, (31,131,109), JADE_LIGHT)
    p.line([(x,y+18),(x+flipped*31,y+18),(x+flipped*31,y-22)], 13, (31,131,109), JADE_LIGHT)
    p.line([(x,y-3),(x-flipped*27,y-3),(x-flipped*27,y-31)], 13, (31,131,109), JADE_LIGHT)
    for bx, by, r in [(x,y-41,10),(x+flipped*31,y-22,6),(x-flipped*27,y-31,6)]:
        p.ellipse((bx-r,by-r,bx+r,by+r), (31,131,109), JADE_LIGHT)
    p.line([(x+3,y+45),(x+3,y-37)], 3, JADE, (56,117,83))


def plaza(p):
    cactus_badge(p, 156, 244, -1)
    cactus_badge(p, 844, 244, 1)
    p.label('CACTUS', (504, 143), (493, 104))
    p.label('CACTUS', (504, 265), (493, 103), JADE, JADE_LIGHT)
    p.label('SHOPS', (504, 383), (278, 48), GOLD, AMBER_LIGHT)
    for x in (310, 696):
        p.line([(x-35,383),(x+35,383)], 3, GOLD)
        p.star(x,383,12)


def marquee(p):
    p.polygon([(0,328),(992,244),(992,400),(0,400)], (15,78,90))
    p.line([(120,296),(322,321),(696,286),(887,235)], 4, (80,156,155), (17,35,31))
    p.label('STARBUST', (524, 165), (790, 103))
    p.label('DRIVE-IN', (505, 260), (510, 52), GOLD, AMBER_LIGHT)
    for x, y, r in [(168,244,27),(809,237,29),(845,213,13)]:
        p.star(x,y,r,JADE,JADE_LIGHT)


def tickets(p):
    p.border(5, GOLD, (44,23,5))
    p.label('TICKETS', (175,34), (227,34))
    for x in (38,312):
        p.star(x,34,12)


PAINT = {
    'lodge': (lodge, (24, 98, 89), WESTERN), 'rooms': (rooms, (27, 56, 58), WESTERN),
    'pylon': (jackpot, (183, 66, 49), ATOMIC), 'pump': (pump, (243, 222, 176), ATOMIC),
    'toys': (toys, (169, 59, 49), ATOMIC), 'plaza': (plaza, (139, 54, 57), SWANKY),
    'marquee': (marquee, (16, 94, 100), ATOMIC), 'tickets': (tickets, (15, 76, 83), ATOMIC),
}


def atlases(code: int) -> dict[str, bytes]:
    layers = tuple(Image.new('RGB', ATLAS[code]) for _ in range(2))
    for name, (x, y, width, height) in FACES[code].items():
        paint, background, font = PAINT[name]
        panel = SignPaint((width, height), background, font)
        paint(panel)
        for layer, face in zip(layers, panel.finish()):
            pad = np.pad(np.asarray(face), ((4, 4), (4, 4), (0, 0)), mode='edge')
            layer.paste(Image.fromarray(pad), (x-4, y-4))
    result = {}
    for channel, layer in zip(('color', 'light'), layers):
        encoded = BytesIO()
        layer.save(encoded, format='PNG', optimize=True)
        result[f'{code}-sign-{channel}'] = encoded.getvalue()
    return result


def old_logo(code: int, part: dict) -> bool:
    material = part['material']
    front = part['lo'][2]
    triangles = len(part['tris'])
    if code == 125:
        return material in ('sign_ivory', 'sign_neon_amber')
    if code == 127:
        return ((material == 'sign_ink' and triangles > 20)
                or (material == 'sign_ivory' and front > 7)
                or (material == 'sign_neon_ivory' and front > 7)
                or material == 'sign_teal')
    if code == 131:
        return material in ('sign_neon_amber', 'sign_teal') or (material == 'sign_ivory' and front > 4.93)
    if code == 148:
        return material in ('sign_ivory', 'sign_neon_teal')
    return material == 'sign_ivory' or (material == 'sign_neon_ivory' and triangles > 20)


def compose(code: int, base: bytes, images: dict[str, bytes]) -> bytes:
    if sha(base) != SOURCES[code]:
        raise ValueError(f'{code}: expected the original model before textured signs')
    doc, binary = read_glb(base)
    parts = [part for part in parts_of(doc, binary) if not part['collision']]
    drop = [part for part in parts if old_logo(code, part)]
    expected_letters = {125: 3588, 127: 3124, 131: 2528, 148: 3728, 182: 3632}
    removed = sum(len(part['tris']) for part in drop)
    if removed != expected_letters[code]:
        raise ValueError(f'{code}: expected {expected_letters[code]} obsolete triangles, found {removed}')
    panels = []

    def panel(name, part, triangles, axis=2):
        old, positions, indices = cabinet_front(doc, binary, part, axis, triangles)
        drop.append(old)
        panels.append((name, positions, indices, (1,0,0) if axis == 0 else (0,0,1)))

    if code == 125:
        panel('lodge', next(p for p in parts if p['material'] == 'sign_teal'), 6)
        panel('rooms', next(p for p in parts if p['material'] == 'sign_ink'), 6)
    elif code == 127:
        panel('pylon', next(p for p in parts if p['material'] == 'sign_coral' and p['lo'][1] > 3), 2)
        pumps = [p for p in parts if p['material'] == 'sign_ivory' and np.isclose(p['lo'][1],1.15)]
        if len(pumps) != 2:
            raise ValueError('expected two original pump faces')
        for pump_part in pumps:
            panel('pump', pump_part, 2, axis=0)
    elif code in (131, 148):
        panel(next(iter(FACES[code])), next(p for p in parts if p['material'] == 'sign_coral'), 6 if code == 131 else 3)
    else:
        panel('marquee', next(p for p in parts if p['material'] == 'sign_teal'), 4)
        # Mount on the teal wall above the booth door, clear of its door trim.
        positions = np.array([[-9.85,3.49,17.757],[-7.15,3.49,17.757],
                              [-7.15,4.03,17.757],[-9.85,4.03,17.757]])
        panels.append(('tickets', positions, np.array([0,1,2,0,2,3]), (0,0,1)))

    doc, binary, _ = strip(doc, binary, [{'parts': drop}])
    textures = embed_atlases(doc, binary, images)
    for number, (name, positions, indices, normal) in enumerate(panels):
        add_face(doc, binary, f'Roadside {code} {name} {number}', number, positions, indices, normal,
                 textures, FACES[code][name], ATLAS[code])
    while len(binary) % 4:
        binary.append(0)
    doc['buffers'] = [{'byteLength': len(binary)}]
    result = write_glb(doc, binary)
    if collision_hash(result) != collision_hash(base):
        raise ValueError(f'{code}: collision changed')
    return result


def build(bases: Path, project: Path) -> None:
    assets = project / 'game/assets/desert-dreams-3d'
    catalog = load_json(assets / 'catalog.json')
    landscaping = load_json(assets / 'landscaping.json')
    occluders = load_json(assets / 'occluders.json')
    record = project / 'docs/art/building-materials.json'
    materials = load_json(record)
    candidates = {}
    with TemporaryDirectory(prefix='roadside-sign-faces-') as tmp:
        for code in SOURCES:
            name = f'{code}-blender.glb'
            entry = next(row for row in catalog['entries'] if row['code'] == code)
            if sha((assets / name).read_bytes()) != entry['glb_sha256']:
                raise ValueError(f'{code}: current model does not match its catalog hash')
            images = atlases(code)
            output = compose(code, (bases / name).read_bytes(), images)
            candidate = Path(tmp) / name
            candidate.write_bytes(output)
            candidates[code] = name, images, output, model_boxes(candidate)
    for code, (name, images, output, boxes) in candidates.items():
        doc, binary = read_glb(output)
        triangles = triangle_count(doc, binary)
        digest = sha(output)
        entry = next(row for row in catalog['entries'] if row['code'] == code)
        entry.update(triangles=triangles, glb_sha256=digest)
        for row in landscaping['entries']:
            if row['code'] == code:
                row['glb_sha256'] = digest
        if boxes:
            occluders['models'][str(code)] = {'boxes': boxes, 'glb_sha256': digest}
        else:
            occluders['models'].pop(str(code), None)
        material = next(row for row in materials['models'] if row['code'] == code)
        material.update(runtime_glb_sha256=digest, runtime_bytes=len(output), textured_materials=sum(
            'baseColorTexture' in m.get('pbrMetallicRoughness', {}) for m in doc['materials']))
        (assets / name).write_bytes(output)
        for image, png in images.items():
            (assets / f'{Path(name).stem}_{image}.png').write_bytes(png)
        print(f'{code}: {triangles} triangles, {len(FACES[code])} painted layouts')
    save_json(assets / 'catalog.json', catalog)
    save_json(assets / 'landscaping.json', landscaping)
    save_json(assets / 'occluders.json', occluders)
    save_json(record, materials)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bases', type=Path)
    parser.add_argument('--project', type=Path, default=ROOT)
    args = parser.parse_args()
    build(args.bases, args.project)
