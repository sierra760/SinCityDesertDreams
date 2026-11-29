#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""Find boxes that sit inside each building's solid walls.

The headset hides whatever lies wholly behind nearby buildings (occlusion
culling). It needs simple stand-in shapes for the buildings, and a stand-in
must never be larger than the building, or it would hide things that are in
plain view. This tool finds up to four boxes per model that lie inside the
model's closed, outward, opaque pieces:

  * the model is sampled on a grid of vertical rays; along each ray the
    closed pieces give the spans that are inside solid geometry (an
    inward-facing piece, such as a hollow interior, carves its space out);
  * a cell counts as solid only if the ray through it and the rays through
    all of its neighbours are solid there too, so every box keeps at least
    one grid step away from any wall it was found inside;
  * boxes are taken greedily, largest first, from the solid cells.

Thin parts (fronds, awnings, signs), transparent materials and anything not
closed never count as solid. The result is keyed by catalog code and GLB
hash; the game ignores an entry whose model has changed since.

Usage (from the repository root):
  python3 tools/model_occluders.py write
  python3 tools/model_occluders.py check
"""
from __future__ import annotations

import hashlib
import json
import math
import struct
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "game" / "assets" / "desert-dreams-3d"
CATALOG = ASSETS / "catalog.json"
OUTPUT = ASSETS / "occluders.json"

GRID = 96            # sample rays across the longer side of a model
MAX_BOXES = 4
MIN_SHARE = 0.12     # a later box must hold this share of the first box's volume
MIN_CELLS = 3        # every box is at least this many cells along each side

_COMPONENT = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
_COUNT = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def _read_glb(path: Path) -> tuple[dict, bytes]:
    data = path.read_bytes()
    length = struct.unpack_from("<I", data, 12)[0]
    document = json.loads(data[20:20 + length])
    binary = data[20 + length + 8:] if len(data) > 20 + length else b""
    return document, binary


def _accessor(document: dict, binary: bytes, index: int) -> np.ndarray:
    accessor = document["accessors"][index]
    view = document["bufferViews"][accessor["bufferView"]]
    width = _COUNT[accessor["type"]]
    kind = np.dtype(_COMPONENT[accessor["componentType"]])
    stride = view.get("byteStride", 0) or kind.itemsize * width
    start = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
    count = accessor["count"]
    raw = np.frombuffer(binary, dtype=np.uint8, count=stride * (count - 1) + kind.itemsize * width, offset=start)
    rows = np.lib.stride_tricks.as_strided(raw, shape=(count, kind.itemsize * width), strides=(stride, 1))
    values = np.ascontiguousarray(rows).view(kind).reshape(count, width)
    return values[:, 0] if width == 1 else values


def _node_matrix(node: dict) -> np.ndarray:
    if "matrix" in node:
        return np.array(node["matrix"], dtype=float).reshape(4, 4).T
    x, y, z, w = node.get("rotation", [0.0, 0.0, 0.0, 1.0])
    rotation = np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
    matrix = np.eye(4)
    matrix[:3, :3] = rotation * np.array(node.get("scale", [1.0, 1.0, 1.0]))
    matrix[:3, 3] = node.get("translation", [0.0, 0.0, 0.0])
    return matrix


def _scene_meshes(document: dict):
    """(mesh index, scene-space matrix) for every mesh node of the scene."""
    nodes = document.get("nodes", [])
    scene = document.get("scenes", [{}])[document.get("scene", 0)]
    stack = [(index, np.eye(4)) for index in scene.get("nodes", [])]
    while stack:
        index, parent = stack.pop()
        node = nodes[index]
        matrix = parent @ _node_matrix(node)
        if "mesh" in node:
            yield node["mesh"], matrix
        stack.extend((child, matrix) for child in node.get("children", []))


def solid_triangles(path: Path) -> np.ndarray:
    """Scene-space triangles (n, 3, 3) of every closed, outward-or-carving,
    opaque piece of one model."""
    document, binary = _read_glb(path)
    materials = document.get("materials", [])
    out = []
    for mesh_index, matrix in _scene_meshes(document):
        mesh = document["meshes"][mesh_index]
        points: list[np.ndarray] = []
        faces: list[np.ndarray] = []
        clear: list[np.ndarray] = []
        offset = 0
        for primitive in mesh.get("primitives", []):
            positions = _accessor(document, binary, primitive["attributes"]["POSITION"]).astype(float)
            if primitive.get("mode", 4) != 4:
                continue
            indices = _accessor(document, binary, primitive["indices"]).astype(np.int64) if "indices" in primitive else np.arange(len(positions))
            tris = indices[: len(indices) // 3 * 3].reshape(-1, 3) + offset
            material = primitive.get("material", -1)
            opaque = material < 0 or materials[material].get("alphaMode", "OPAQUE") != "BLEND"
            points.append(positions)
            faces.append(tris)
            clear.append(np.full(len(tris), not opaque))
            offset += len(positions)
        if not faces:
            continue
        positions = np.concatenate(points)
        positions = positions @ matrix[:3, :3].T + matrix[:3, 3]
        triangles = np.concatenate(faces)
        transparent = np.concatenate(clear)
        # Weld coincident corners so pieces split across primitives join.
        keys = np.round(positions, 5)
        _, welded = np.unique(keys, axis=0, return_inverse=True)
        welded = welded.reshape(-1)
        tri = welded[triangles]
        good = (tri[:, 0] != tri[:, 1]) & (tri[:, 1] != tri[:, 2]) & (tri[:, 2] != tri[:, 0])
        tri, transparent, corners = tri[good], transparent[good], triangles[good]
        if len(tri) == 0:
            continue
        parent = np.arange(welded.max() + 1)

        def find(x: int) -> int:
            root = x
            while parent[root] != root:
                root = parent[root]
            while parent[x] != root:
                parent[x], x = root, parent[x]
            return root

        for a, b, c in tri:
            ra, rb, rc = find(a), find(b), find(c)
            parent[rb] = ra
            parent[rc] = ra
        piece = np.array([find(a) for a in tri[:, 0]])
        for label in np.unique(piece):
            members = np.nonzero(piece == label)[0]
            if transparent[members].any():
                continue
            t = tri[members]
            edges = np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]])
            directed, counts = np.unique(edges, axis=0, return_counts=True)
            if (counts != 1).any():
                continue
            reverse = np.unique(edges[:, ::-1], axis=0)
            if len(reverse) != len(directed) or (reverse != directed).any():
                continue
            out.append(positions[corners[members]])
    return np.concatenate(out) if out else np.zeros((0, 3, 3))


def _inside_grid(triangles: np.ndarray, lower: np.ndarray, step: float, shape: tuple[int, int, int]) -> np.ndarray:
    """Boolean (nx, ny, nz): the cell centre is inside solid geometry.

    Along the vertical ray through each cell centre, a face crossed from
    below whose normal points down enters a piece and one whose normal points
    up leaves it. The count at a height is 1 inside an outward piece and -1
    inside an inward one, so overlapping solids join, a hollow interior
    carves its space out, and a lone inward piece is never solid."""
    nx, ny, nz = shape
    xs = lower[0] + (np.arange(nx) + 0.5) * step + step * 1e-3 * math.pi
    zs = lower[2] + (np.arange(nz) + 0.5) * step + step * 1e-3 * math.e
    ys = lower[1] + (np.arange(ny) + 0.5) * step
    inside = np.zeros(shape, dtype=bool)
    a, b, c = triangles[:, 0], triangles[:, 1], triangles[:, 2]
    # 2D barycentric set-up in the x/z plane.
    d = (b[:, 2] - c[:, 2]) * (a[:, 0] - c[:, 0]) + (c[:, 0] - b[:, 0]) * (a[:, 2] - c[:, 2])
    usable = np.abs(d) > 1e-12
    a, b, c, d = a[usable], b[usable], c[usable], d[usable]
    u, v = b - a, c - a
    up = (u[:, 2] * v[:, 0] - u[:, 0] * v[:, 2]) > 0.0
    tx0, tx1 = np.minimum(np.minimum(a[:, 0], b[:, 0]), c[:, 0]), np.maximum(np.maximum(a[:, 0], b[:, 0]), c[:, 0])
    tz0, tz1 = np.minimum(np.minimum(a[:, 2], b[:, 2]), c[:, 2]), np.maximum(np.maximum(a[:, 2], b[:, 2]), c[:, 2])
    for i, x in enumerate(xs):
        column = (tx0 <= x) & (tx1 >= x)
        if not column.any():
            continue
        ca, cb, cc, cd, cz0, cz1, cup = a[column], b[column], c[column], d[column], tz0[column], tz1[column], up[column]
        for k, z in enumerate(zs):
            near = (cz0 <= z) & (cz1 >= z)
            if not near.any():
                continue
            pa, pb, pc, pd, pup = ca[near], cb[near], cc[near], cd[near], cup[near]
            l1 = ((pb[:, 2] - pc[:, 2]) * (x - pc[:, 0]) + (pc[:, 0] - pb[:, 0]) * (z - pc[:, 2])) / pd
            l2 = ((pc[:, 2] - pa[:, 2]) * (x - pc[:, 0]) + (pa[:, 0] - pc[:, 0]) * (z - pc[:, 2])) / pd
            l3 = 1.0 - l1 - l2
            hit = (l1 >= 0) & (l2 >= 0) & (l3 >= 0)
            if not hit.any():
                continue
            heights = l1[hit] * pa[hit, 1] + l2[hit] * pb[hit, 1] + l3[hit] * pc[hit, 1]
            order = np.argsort(heights)
            steps = np.where(pup[hit][order], -1, 1)
            winding = np.concatenate([[0], np.cumsum(steps)])
            below = np.searchsorted(heights[order], ys, side="right")
            inside[i, :, k] = winding[below] > 0
    return inside


def _erode(grid: np.ndarray) -> np.ndarray:
    """Keep a cell only if it and all 26 neighbours are solid."""
    padded = np.pad(grid, 1, constant_values=False)
    out = np.ones_like(grid)
    nx, ny, nz = grid.shape
    for dx in (0, 1, 2):
        for dy in (0, 1, 2):
            for dz in (0, 1, 2):
                out &= padded[dx:dx + nx, dy:dy + ny, dz:dz + nz]
    return out


def _largest_rectangle(mask: np.ndarray) -> tuple[int, tuple[int, int, int, int]]:
    """Largest all-true rectangle of a 2D mask: (area, (x0, z0, x1, z1))."""
    best = (0, (0, 0, 0, 0))
    heights = np.zeros(mask.shape[1], dtype=int)
    for x in range(mask.shape[0]):
        heights = np.where(mask[x], heights + 1, 0)
        stack: list[int] = []
        for z in range(len(heights) + 1):
            h = heights[z] if z < len(heights) else 0
            start = z
            while stack and heights[stack[-1]] >= h:
                top = stack.pop()
                width = z - (stack[-1] + 1 if stack else 0)
                area = heights[top] * width
                if area > best[0]:
                    z0 = stack[-1] + 1 if stack else 0
                    best = (area, (x - heights[top] + 1, z0, x + 1, z))
                start = top
            stack.append(z)
    return best


def _largest_box(solid: np.ndarray) -> tuple[int, tuple[int, int, int, int, int, int]]:
    """Largest all-true box, searched over runs of identical layers."""
    best = (0, (0, 0, 0, 0, 0, 0))
    ny = solid.shape[1]
    starts = [0] + [y for y in range(1, ny) if (solid[:, y] != solid[:, y - 1]).any()]
    for y0 in starts:
        if not solid[:, y0].any():
            continue
        mask = solid[:, y0].copy()
        y1 = y0
        while y1 < ny and mask.any():
            run_end = y1 + 1
            while run_end < ny and (solid[:, run_end] == solid[:, y1]).all():
                run_end += 1
            mask &= solid[:, y1]
            if not mask.any():
                break
            area, (x0, z0, x1, z1) = _largest_rectangle(mask)
            volume = area * (run_end - y0)
            if volume > best[0] and min(x1 - x0, z1 - z0, run_end - y0) >= MIN_CELLS:
                best = (volume, (x0, y0, z0, x1, run_end, z1))
            y1 = run_end
    return best


def model_boxes(path: Path) -> list[list[float]]:
    """Up to MAX_BOXES boxes [cx, cy, cz, sx, sy, sz] inside one model."""
    triangles = solid_triangles(path)
    if len(triangles) == 0:
        return []
    lower = triangles.reshape(-1, 3).min(axis=0)
    upper = triangles.reshape(-1, 3).max(axis=0)
    size = upper - lower
    step = max(size[0], size[2]) / GRID
    if step <= 0:
        return []
    shape = tuple(max(1, int(math.ceil(s / step))) for s in size)
    solid = _erode(_inside_grid(triangles, lower, step, shape))
    boxes = []
    first = 0
    for _ in range(MAX_BOXES):
        volume, (x0, y0, z0, x1, y1, z1) = _largest_box(solid)
        if volume == 0 or (first and volume < first * MIN_SHARE):
            break
        first = first or volume
        solid[x0:x1, y0:y1, z0:z1] = False
        # Cell centres were tested; the box spans from the first centre to
        # the last, which keeps one grid step inside the eroded solid.
        low = lower + (np.array([x0, y0, z0]) + 0.5) * step
        high = lower + (np.array([x1, y1, z1]) - 0.5) * step
        centre = (low + high) / 2.0
        extent = high - low
        if (extent <= 0).any():
            continue
        boxes.append([round(float(v), 4) for v in (*centre, *extent)])
    return boxes


def build() -> dict:
    catalog = json.loads(CATALOG.read_text())
    models: dict[str, dict] = {}
    for entry in sorted(catalog["entries"], key=lambda e: int(e["code"])):
        path = ROOT / "game" / str(entry["path"]).removeprefix("res://")
        boxes = model_boxes(path)
        if boxes:
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            models[str(int(entry["code"]))] = {"glb_sha256": digest, "boxes": boxes}
    return {"version": 1, "models": models}


def _text(document: dict) -> str:
    return json.dumps(document, indent=2, sort_keys=True) + "\n"


def main(argv: list[str]) -> int:
    if len(argv) != 2 or argv[1] not in ("write", "check"):
        print(__doc__)
        return 2
    document = build()
    if argv[1] == "write":
        OUTPUT.write_text(_text(document))
        count = sum(len(model["boxes"]) for model in document["models"].values())
        print(f"{OUTPUT.relative_to(ROOT)}: {count} boxes in {len(document['models'])} models")
        return 0
    current = OUTPUT.read_text() if OUTPUT.exists() else ""
    if current != _text(document):
        print(f"{OUTPUT.relative_to(ROOT)} is out of date; run: python3 tools/model_occluders.py write")
        return 1
    print(f"{OUTPUT.relative_to(ROOT)} matches the models")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
