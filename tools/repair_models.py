#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""Small, declared geometry repairs to runtime building models.

Each repair names the parts of a model to remove or move by material, size and
position (model metres, GLB axes: x, height, depth), so it is exact and
reviewable. `apply` keeps the model's bytes before repair in
assets/model-repair-originals/ (local, not packaged), rewrites the GLB with
other parts unchanged, keeps the catalog, landscaping and
material-provenance hashes in step, and records the result in
docs/art/model-repairs.json; `revert` restores the kept bytes.

Usage (from the repository root):
  python3 tools/repair_models.py status
  python3 tools/repair_models.py apply all|CODE [CODE ...]
  python3 tools/repair_models.py revert all|CODE [CODE ...]
"""
from __future__ import annotations

import json
import sys
from functools import partial
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
from fix_mirrored_textures import CATALOG, ROOT, load_json, read_glb, save_json, set_hashes, sha, write_glb  # noqa: E402
from split_model_palms import (WIDTHS, catalog_entries, model_path, parts_of,  # noqa: E402
                               accessor_array, strip, triangle_count, world_transforms)

BACKUP = ROOT / 'assets/model-repair-originals'
RECORD = ROOT / 'docs/art/model-repairs.json'
# Palm splitting ran before these repairs; its record names the model bytes it
# produced, so it follows the repaired bytes (and back again on revert).
PALM_RECORD = ROOT / 'docs/art/palm-split.json'
NEAR = 0.02


def near(value: float, targets: list[float], tolerance: float = NEAR) -> bool:
    return any(abs(value - t) <= tolerance for t in targets)


def comstock_tier_window(part: dict) -> bool:
    """A punched window (glass, reveal, sill or mullion) on the two middle setback
    tiers, where each floor's windows sit inside the tier's ribbon of glass."""
    size = part['hi'] - part['lo']
    across = sorted([float(size[0]), float(size[2])])
    height = float(size[1])
    middle = float(part['lo'][1] + part['hi'][1]) * .5
    floors = [32.0, 36.0, 41.0, 45.0]
    material = part['material'].split(' • ')[0]
    if material == 'glass':
        return near(height, [2.05]) and near(across[1], [1.15]) and near(middle, floors)
    if material == 'frame':
        return near(height, [2.25]) and near(across[1], [1.37]) and near(middle, floors)
    if material == 'copper':
        return near(height, [2.05]) and across[1] < .1 and near(middle, floors)
    if material == 'cream':
        return near(height, [.13]) and near(across[1], [1.45]) and near(across[0], [.26]) \
            and near(middle, [f - 1.085 for f in floors])
    return False


def comstock_canopy_rim(part: dict) -> bool:
    """The copper rim along the entrance canopy's front, set 2 cm inside the slab."""
    return part['material'] == 'copper' and np.allclose(part['lo'], [.25, 3.28, 26.88], atol=.01) \
        and np.allclose(part['hi'], [7.75, 3.6, 26.98], atol=.01)


def comstock_canopy_letters(part: dict) -> bool:
    """HOTEL / CASINO on that rim, hidden behind the slab's front face."""
    return part['material'] == 'sign_ivory' and part['lo'][1] > 3.3 and part['hi'][1] < 3.58 \
        and part['lo'][2] > 26.98 and part['hi'][2] < 27.0 and 2.4 < part['lo'][0] and part['hi'][0] < 5.6


def police_display_car(part: dict) -> bool:
    """Two complete decorative patrol cars, including their solid collision."""
    return any(np.all(part['lo'] >= [x - 2.05, .21, 11.4])
               and np.all(part['hi'] <= [x + 2.05, 4.1, 19.0]) for x in [-9, 10])


def material(part: dict, name: str) -> bool:
    return part['material'].split(' • ')[0] == name


def inset_edges(points: np.ndarray, axis: int, boundary: float, inset: float) -> np.ndarray:
    """Recess the two authored edge planes while retaining the adjoining faces."""
    edge = np.isclose(np.abs(points[:, axis]), boundary, atol=.0001)
    points[edge, axis] -= np.sign(points[edge, axis]) * inset
    return points


def set_plane(points: np.ndarray, axis: int, old: float, new: float) -> np.ndarray:
    points[np.isclose(points[:, axis], old, atol=.0001), axis] = new
    return points


def garage_decks(points: np.ndarray) -> np.ndarray:
    upper = points[:, 1] > 1.0
    decks = inset_edges(points[upper], 0, 17.5, .045)
    points[upper] = inset_edges(decks, 2, 17.0, .045)
    return points


def balcony_slab(points: np.ndarray) -> np.ndarray:
    # Give the glass an inset ledge on the front and both return sides.
    center = (points[:, 0].min() + points[:, 0].max()) / 2
    points[:, 0] += np.sign(points[:, 0] - center) * .025
    return set_plane(points, 2, 12.24, 12.265)


def pump_coupling(points: np.ndarray) -> np.ndarray:
    # The flange wraps around the pipe, with a lip proud of its outer facets.
    center = (points[:, :2].min(0) + points[:, :2].max(0)) / 2
    points[:, :2] = center + 1.045 * (points[:, :2] - center)
    return points


def hangar_verge(points: np.ndarray) -> np.ndarray:
    points[:, 0] *= 1.005
    points[:, 1] = 5.4 + 1.009 * (points[:, 1] - 5.4)
    return points


def roof_tiles(points: np.ndarray) -> np.ndarray:
    """Trim each overlapping course along its slope, leaving the eave whole."""
    uphill = np.abs(points[:, 0])
    for outer in (1.08, 2.038333, 2.996667, 3.955, 4.913333):
        at_edge = np.isclose(uphill, outer, atol=.0001)
        points[at_edge, 0] -= np.sign(points[at_edge, 0]) * .125
        points[at_edge, 1] += .125 * (2.45 / 5.75)
    # The front tile caps sit just beyond the dark roof fascia.
    return set_plane(points, 2, 3.7, 3.715)


def raised_sill(part: dict, height: float) -> bool:
    return material(part, 'cream') and near(part['hi'][1], [height], .001)


def inset_hydro_floor(part: dict) -> bool:
    return material(part, 'concrete_dark') and near(part['lo'][1], [8.7, 11.5], .001)


def hydro_floor(points: np.ndarray) -> np.ndarray:
    # Keep the cap above the base while recessing the exposed side faces.
    points = inset_edges(points, 0, 2.2, .025)
    points = set_plane(points, 2, -6.0, -5.975)
    return set_plane(points, 2, -2.2, -2.225)


def fix_belt_course(part: dict) -> bool:
    size = part['hi'] - part['lo']
    return material(part, 'wood') and np.allclose(size, [25, .52, .22], atol=.001)


def mayor_pilaster(part: dict) -> bool:
    return material(part, 'mayor_cream_trim') and np.allclose(
        part['hi'] - part['lo'], [.32, 8.5, .24], atol=.001)


REPAIRS = {
    147: {
        'name': 'Split-height balcony condos',
        'why': 'Separate balcony railing panels from the slab edge.',
        'reshape': [('balcony slabs', lambda p: material(p, 'apartment_trim') and
                     near(p['hi'][2], [12.24], .001) and near(p['hi'][1] - p['lo'][1], [.2], .001),
                     8, balcony_slab)],
    },
    154: {
        'name': 'Horizontal teal band office',
        'why': 'Raise the entrance sill above the overlapping teal threshold.',
        'reshape': [('entrance sill', partial(raised_sill, height=1.1), 1,
                     partial(set_plane, axis=1, old=1.1, new=1.125))],
    },
    155: {
        'name': 'Split-height arcade offices',
        'why': 'Raise the entrance sills above the matching aprons.',
        'reshape': [('entrance sills', partial(raised_sill, height=.32), 3,
                     partial(set_plane, axis=1, old=.32, new=.345))],
    },
    178: {
        'name': 'Three-level sandstone office park',
        'why': 'Separate the entrance sills from the flush slate thresholds.',
        'reshape': [('entrance sills', partial(raised_sill, height=1.2), 2,
                     partial(set_plane, axis=1, old=1.2, new=1.225))],
    },
    179: {
        'name': 'Vertical ribbon office tower',
        'why': 'Separate the rear sill from its flush slate threshold.',
        'reshape': [('rear sill', partial(raised_sill, height=1.2), 1,
                     partial(set_plane, axis=1, old=1.2, new=1.225))],
    },
    185: {
        'name': 'Four-deck parking garage',
        'why': 'Recess upper deck edges behind the limestone fascia to stop the asphalt flicker.',
        'reshape': [('asphalt deck edges', lambda p: material(p, 'asphalt.001') and p['hi'][1] > 10,
                     1, garage_decks)],
    },
    198: {
        'name': 'Open-crown hydro plant',
        'why': 'Recess the dark floor edges into the crown walls.',
        'reshape': [('crown floor', inset_hydro_floor, 1, hydro_floor)],
    },
    199: {
        'name': 'Limestone hydro plant',
        'why': 'Recess the dark floor edges into the crown walls.',
        'reshape': [('crown floor', inset_hydro_floor, 1, hydro_floor)],
    },
    205: {
        'name': 'Microwave receiver plant',
        'why': 'Separate the transformer fins from the steel casing end.',
        'reshape': [('transformer fins', lambda p: material(p, 'equipment') and near(p['lo'][2], [14.3], .001),
                     48, partial(set_plane, axis=2, old=14.3, new=14.265))],
    },
    210: {
        'name': 'Police Station',
        'why': 'Replace the two baked decorative patrol cars with shared, claimable service vehicles.',
        'drop': [('decorative patrol cars', police_display_car, 64)],
        'drop_collision': [('decorative patrol car collision', police_display_car, 12)],
    },
    217: {
        'name': 'Sandstone college',
        'why': 'Separate the front sill from the landing beneath it.',
        'reshape': [('front sill', partial(raised_sill, height=.7), 1,
                     partial(set_plane, axis=1, old=.7, new=.725))],
    },
    220: {
        'name': 'Sandstone water pump',
        'why': 'Make the dark coupling flanges stand proud of the pipes they join.',
        'reshape': [('pipe couplings', lambda p: material(p, 'teal_dark') and near(p['hi'][1], [5.45], .001),
                     3, pump_coupling)],
    },
    229: {
        'name': 'Twin-door clay-roof building',
        'why': 'Trim overlapping clay tile courses and separate the end caps from the fascia.',
        'reshape': [('clay and replacement tiles', lambda p: any(material(p, name) for name in
                     ('tile_orange', 'tile_red', 'tile_repair')), 116, roof_tiles)],
    },
    232: {
        'name': 'Ribbed metal hangar',
        'why': 'Separate the rear barrel-roof verge from the roof skin.',
        'reshape': [('rear roof verge', lambda p: material(p, 'hangar') and near(p['hi'][1], [8.75], .001),
                     1, hangar_verge)],
    },
    237: {
        'name': 'Desert Transit rail hall',
        'why': 'Give the brass entry fascia a raised top edge clear of the teal backing.',
        'reshape': [('entry fascia', lambda p: material(p, 'brass_trim') and near(p['hi'][1], [4.94], .001),
                     1, partial(set_plane, axis=1, old=4.94, new=4.965))],
    },
    243: {
        'name': "Mayor's House",
        'why': 'Project the limestone pilasters beyond the stucco sidewalls.',
        'reshape': [('limestone pilasters', mayor_pilaster, 4,
                     partial(inset_edges, axis=0, boundary=8.5, inset=-.04))],
    },
    251: {
        'name': 'Comstock Grand',
        'why': 'Punched windows overlapped the ribbon glass on the middle tiers; the entrance '
               'canopy hid its copper rim and the HOTEL / CASINO lettering behind its own slab.',
        'drop': [('tier windows inside the ribbon glass', comstock_tier_window, 448)],
        'move': [('canopy rim to the slab front', comstock_canopy_rim, 1, [0.0, 0.0, 0.12]),
                 ('lettering onto the rim face', comstock_canopy_letters, 12, [0.0, 0.0, 0.125])],
    },
    256: {
        'name': 'The Fix',
        'why': 'End the granite belt courses inside the curtain wall edge.',
        'reshape': [('granite belt courses', fix_belt_course, 32,
                     partial(inset_edges, axis=0, boundary=12.5, inset=.05))],
    },
    265: {
        'name': 'Fremont Palace',
        'why': 'Keep the burgundy inset face below the raised stone cap.',
        'reshape': [('burgundy inset', lambda p: material(p, 'resort_carpet'), 1,
                     partial(set_plane, axis=1, old=9.275, new=9.245))],
    },
}


def reshape_binary(doc: dict, binary: bytes, changes: list[tuple]) -> bytearray:
    """Apply scoped changes to visible parts in model space and update accessor bounds."""
    out = bytearray(binary)
    world = world_transforms(doc)
    nodes_by_mesh = {node['mesh']: i for i, node in enumerate(doc['nodes']) if 'mesh' in node}
    changed = set()
    for part, reshape in changes:
        transform = world[nodes_by_mesh[part['mesh']]]
        basis, origin = transform[:3, :3], transform[:3, 3]
        primitive = doc['meshes'][part['mesh']]['primitives'][part['prim']]
        indices = accessor_array(doc, out, primitive['indices']).reshape(-1, 3)
        vertices = np.unique(indices[part['tris']])
        index = primitive['attributes']['POSITION']
        accessor = doc['accessors'][index]
        assert accessor['componentType'] == 5126 and WIDTHS[accessor['type']] == 3
        view = doc['bufferViews'][accessor['bufferView']]
        start = view.get('byteOffset', 0) + accessor.get('byteOffset', 0)
        values = np.ndarray((accessor['count'], 3), dtype='<f4', buffer=out,
                            offset=start, strides=(view.get('byteStride', 12), 4))
        points = values[vertices] @ basis.T + origin
        values[vertices] = (reshape(points) - origin) @ np.linalg.inv(basis).T
        changed.add(index)
    for index in changed:
        values = accessor_array(doc, out, index)
        doc['accessors'][index].update(min=values.min(0).tolist(), max=values.max(0).tolist())
    return out


def record() -> dict:
    return load_json(RECORD) if RECORD.exists() else {
        'title': 'Declared geometry repairs to runtime building models',
        'tool': 'tools/repair_models.py', 'models': {}}


def repair(code: int, data: bytes) -> tuple[bytes, dict]:
    spec = REPAIRS[code]
    doc, binary = read_glb(data)
    all_parts = parts_of(doc, bytes(binary))
    parts = [p for p in all_parts if not p['collision']]
    summary = {'drop': {}, 'move': {}}
    edits = []
    moves = []
    for label, test, expected, offset in spec.get('move', []):
        chosen = [p for p in parts if test(p)]
        assert len(chosen) == expected, f'{code}: {label}: found {len(chosen)} parts, expected {expected}'
        moves.extend((p, np.array(offset, float)) for p in chosen)
        summary['move'][label] = {'parts': len(chosen), 'offset': offset}
    if spec.get('reshape'):
        summary['reshape'] = {}
        for label, test, expected, reshape in spec['reshape']:
            chosen = [p for p in parts if test(p)]
            assert len(chosen) == expected, f'{code}: {label}: found {len(chosen)} parts, expected {expected}'
            edits.extend((p, reshape) for p in chosen)
            summary['reshape'][label] = {'parts': len(chosen)}
    dropped = []
    for label, test, expected in spec.get('drop', []):
        chosen = [p for p in parts if test(p)]
        assert len(chosen) == expected, f'{code}: {label}: found {len(chosen)} parts, expected {expected}'
        dropped.extend(chosen)
        summary['drop'][label] = {'parts': len(chosen), 'triangles': int(sum(len(p['tris']) for p in chosen))}
    for label, test, expected in spec.get('drop_collision', []):
        chosen = [p for p in all_parts if p['collision'] and test(p)]
        assert len(chosen) == expected, f'{code}: {label}: found {len(chosen)} parts, expected {expected}'
        dropped.extend(chosen)
        summary['drop'][label] = {'parts': len(chosen), 'triangles': int(sum(len(p['tris']) for p in chosen))}
    for part, offset in moves:
        edits.append((part, partial(np.add, offset)))
    shifted = reshape_binary(doc, bytes(binary), edits)
    repaired, repaired_binary, removed = strip(doc, shifted, [{'parts': dropped}]) if dropped else (doc, shifted, 0)
    summary['removed_triangles'] = removed
    summary['triangles'] = triangle_count(repaired, bytes(repaired_binary))
    return write_glb(repaired, repaired_binary), summary


def follow_palm_split(code: int, old: str, new: str, size: int) -> None:
    if not PALM_RECORD.exists():
        return
    palms = load_json(PALM_RECORD)
    row = palms['models'].get(str(code))
    if row and row.get('state') == 'split' and row.get('split_sha256') == old:
        row['split_sha256'] = new
        row['split_bytes'] = size
        save_json(PALM_RECORD, palms)


def sync_repair_records(code: int, path: Path, previous: bytes, current: bytes) -> None:
    """Keep the current artifact hashes and derived occluders with a repaired model."""
    before, after = sha(previous), sha(current)
    set_hashes(code, current)
    follow_palm_split(code, before, after, len(current))
    for filename, key in (('texture-wrap-fix.json', 'repaired_sha256'),
                          ('casino-logo-signs.json', 'output_sha256')):
        manifest = ROOT / 'docs/art' / filename
        if not manifest.exists():
            continue
        data = load_json(manifest)
        row = data['models'].get(str(code), {})
        if row.get(key) == before:
            row[key] = after
            if filename == 'texture-wrap-fix.json':
                row['repaired_bytes'] = len(current)
            save_json(manifest, data)

    if code == 243:
        manifest = ROOT / 'docs/art/mayors-house.json'
        data = load_json(manifest)
        if data['runtime_sha256'] == before:
            data['runtime_sha256'] = after
            save_json(manifest, data)

    from model_occluders import model_boxes
    manifest = path.parent / 'occluders.json'
    if manifest.exists():
        data = load_json(manifest)
        identity = str(code)
        boxes = model_boxes(path)
        if boxes:
            data['models'][identity] = {'glb_sha256': after, 'boxes': boxes}
        else:
            data['models'].pop(identity, None)
        manifest.write_text(json.dumps(data, indent=2, sort_keys=True) + '\n')


def codes(arguments: list[str]) -> list[int]:
    return sorted(REPAIRS) if arguments == ['all'] else [int(a) for a in arguments]


def apply(selected: list[int]) -> None:
    rec = record()
    entries = catalog_entries()
    BACKUP.mkdir(parents=True, exist_ok=True)
    for code in selected:
        path = model_path(entries[code])
        data = path.read_bytes()
        row = rec['models'].get(str(code))
        if row and row['state'] == 'repaired' and sha(data) == row['repaired_sha256']:
            print(f'{code}: already repaired')
            continue
        backup = BACKUP / path.name
        if not backup.exists():
            backup.write_bytes(data)
        assert sha(backup.read_bytes()) == sha(data), f'{code}: kept original differs from the current model'
        fixed, summary = repair(code, data)
        path.write_bytes(fixed)
        sync_repair_records(code, path, data, fixed)
        catalog = load_json(CATALOG)
        for item in catalog['entries']:
            if item['code'] == code:
                original_triangles = item['triangles']
                item['triangles'] = summary['triangles']
        save_json(CATALOG, catalog)
        rec['models'][str(code)] = {'state': 'repaired', 'name': REPAIRS[code]['name'], 'why': REPAIRS[code]['why'],
                                    'original_sha256': sha(data), 'original_bytes': len(data),
                                    'original_triangles': original_triangles,
                                    'repaired_sha256': sha(fixed), 'repaired_bytes': len(fixed), **summary}
        print(f'{code}: removed {summary["removed_triangles"]} triangles, moved '
              f'{sum(m["parts"] for key in ("move", "reshape") for m in summary.get(key, {}).values())} parts')
    save_json(RECORD, rec)


def revert(selected: list[int]) -> None:
    rec = record()
    entries = catalog_entries()
    for code in selected:
        row = rec['models'].get(str(code))
        if not row or row['state'] != 'repaired':
            continue
        path = model_path(entries[code])
        original = (BACKUP / path.name).read_bytes()
        assert sha(original) == row['original_sha256'], f'{code}: kept original does not match the record'
        current = path.read_bytes()
        assert sha(current) == row['repaired_sha256'], f'{code}: current model has other revisions'
        path.write_bytes(original)
        sync_repair_records(code, path, current, original)
        catalog = load_json(CATALOG)
        for item in catalog['entries']:
            if item['code'] == code:
                item['triangles'] = row['original_triangles']
        save_json(CATALOG, catalog)
        row['state'] = 'original'
        print(f'{code}: restored')
    save_json(RECORD, rec)


def status() -> None:
    rec = record()
    entries = catalog_entries()
    for code in sorted(REPAIRS):
        current = sha(model_path(entries[code]).read_bytes())
        row = rec['models'].get(str(code))
        if row and row['state'] == 'repaired':
            state = 'repaired' if current == row['repaired_sha256'] else 'changed since repair'
        else:
            state = 'not repaired'
        print(f'{code} {REPAIRS[code]["name"]}: {state}')


def main(argv: list[str]) -> int:
    if not argv or argv[0] not in ('status', 'apply', 'revert'):
        print(__doc__)
        return 2
    if argv[0] == 'status':
        status()
    elif argv[0] == 'apply':
        apply(codes(argv[1:] or ['all']))
    else:
        revert(codes(argv[1:] or ['all']))
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
