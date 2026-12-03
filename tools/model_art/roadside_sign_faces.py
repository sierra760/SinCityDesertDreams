# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
"""Package painted sign textures onto static building surfaces."""
from __future__ import annotations

import numpy as np

from split_model_palms import accessor_array


def cabinet_front(doc: dict, binary: bytes, part: dict, axis: int = 2,
                  triangles_expected: int = 6) -> tuple[dict, np.ndarray, np.ndarray]:
    """Reuse the exact cab face triangles, leaving its sides and back in place."""
    prim = doc['meshes'][part['mesh']]['primitives'][part['prim']]
    positions = accessor_array(doc, binary, prim['attributes']['POSITION'])
    triangles = accessor_array(doc, binary, prim['indices']).reshape(-1, 3)
    front = np.isclose(positions[triangles[part['tris']], axis], part['hi'][axis]).all(axis=1)
    front_ids = part['tris'][front]
    if len(front_ids) != triangles_expected:
        raise ValueError(f'expected {triangles_expected} triangles on the sign cabinet face')
    used, indices = np.unique(triangles[front_ids], return_inverse=True)
    return dict(part, tris=front_ids), positions[used], indices.reshape(-1)


def add_accessor(doc: dict, binary: bytearray, values: np.ndarray, kind: str, component: int) -> int:
    while len(binary) % 4:
        binary.append(0)
    target = 34963 if kind == 'SCALAR' else 34962
    raw = values.tobytes()
    view = len(doc['bufferViews'])
    doc['bufferViews'].append({'buffer': 0, 'byteOffset': len(binary), 'byteLength': len(raw), 'target': target})
    binary.extend(raw)
    accessor = {'bufferView': view, 'componentType': component, 'count': len(values), 'type': kind}
    accessor['min'] = np.atleast_1d(values.min(axis=0)).tolist()
    accessor['max'] = np.atleast_1d(values.max(axis=0)).tolist()
    doc['accessors'].append(accessor)
    return len(doc['accessors']) - 1


def add_face(doc: dict, binary: bytearray, node_name: str, number: int, positions: np.ndarray,
             indices: np.ndarray, normal: tuple[int, int, int], textures: tuple[int, int],
             rectangle: tuple[int, int, int, int], atlas_size: tuple[int, int]) -> None:
    x, y, width, height = rectangle
    right = -positions[:, 2] if normal[0] else positions[:, 0]
    up = positions[:, 1]
    uv = np.column_stack(((x + .5 + (right-right.min()) / np.ptp(right) * (width-1)) / atlas_size[0],
                          (y + .5 + (up.max()-up) / np.ptp(up) * (height-1)) / atlas_size[1]))
    # Keep a material per face so the neon extractor bounds each cabinet on its own.
    material = 'sign_logo_letters' if number == 0 else f'sign_logo_letters.{number:03d}'
    doc['materials'].append({
        'name': material,
        'pbrMetallicRoughness': {'baseColorTexture': {'index': textures[0]}, 'metallicFactor': 0.0,
                                 'roughnessFactor': .72},
        'emissiveTexture': {'index': textures[1]},
        'emissiveFactor': [1, 1, 1],
        'extensions': {'KHR_materials_emissive_strength': {'emissiveStrength': .035}},
    })
    attributes = {
        'POSITION': add_accessor(doc, binary, positions.astype('<f4'), 'VEC3', 5126),
        'NORMAL': add_accessor(doc, binary, np.tile(normal, (len(positions), 1)).astype('<f4'), 'VEC3', 5126),
        'TEXCOORD_0': add_accessor(doc, binary, uv.astype('<f4'), 'VEC2', 5126),
    }
    primitive = {'attributes': attributes, 'indices': add_accessor(doc, binary, indices.astype('<u2'), 'SCALAR', 5123),
                 'material': len(doc['materials'])-1}
    doc['meshes'].append({'name': node_name, 'primitives': [primitive]})
    doc['nodes'].append({'name': node_name, 'mesh': len(doc['meshes'])-1})
    doc['scenes'][doc.get('scene', 0)]['nodes'].append(len(doc['nodes'])-1)


def embed_atlases(doc: dict, binary: bytearray, images: dict[str, bytes]) -> tuple[int, int]:
    """Register the color and emission atlases in that order."""
    sampler = len(doc['samplers'])
    doc['samplers'].append({'wrapS': 33071, 'wrapT': 33071, 'minFilter': 9987, 'magFilter': 9729})
    textures = (len(doc['textures']), len(doc['textures']) + 1)
    for name, png in images.items():
        while len(binary) % 4:
            binary.append(0)
        doc['bufferViews'].append({'buffer': 0, 'byteOffset': len(binary), 'byteLength': len(png)})
        binary.extend(png)
        doc['images'].append({'name': name, 'bufferView': len(doc['bufferViews'])-1, 'mimeType': 'image/png'})
        doc['textures'].append({'sampler': sampler, 'source': len(doc['images'])-1})
    extension = 'KHR_materials_emissive_strength'
    doc['extensionsUsed'] = sorted(set(doc.get('extensionsUsed', [])) | {extension})
    return textures
