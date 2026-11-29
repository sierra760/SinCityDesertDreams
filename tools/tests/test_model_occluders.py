# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""Occluder boxes always lie inside a model's closed, outward, opaque pieces."""
from __future__ import annotations

import json
import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import model_occluders  # noqa: E402

CUBE_FACES = [(0, 2, 1), (0, 3, 2), (4, 5, 6), (4, 6, 7), (0, 1, 5), (0, 5, 4),
              (2, 3, 7), (2, 7, 6), (1, 2, 6), (1, 6, 5), (0, 4, 7), (0, 7, 3)]


def _cube(x0: float, y0: float, z0: float, x1: float, y1: float, z1: float) -> list:
    return [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
            (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]


def _glb(path: Path, primitives: list, materials: list[dict], nodes: list[dict] | None = None) -> None:
    binary = bytearray()
    accessors, views, meshes = [], [], []
    for points, faces, material in primitives:
        start = len(binary)
        for point in points: binary += struct.pack("<3f", *point)
        views.append({"buffer": 0, "byteOffset": start, "byteLength": len(binary) - start})
        accessors.append({"bufferView": len(views) - 1, "componentType": 5126, "count": len(points), "type": "VEC3"})
        start = len(binary)
        for face in faces: binary += struct.pack("<3H", *face)
        while len(binary) % 4: binary += b"\0"
        views.append({"buffer": 0, "byteOffset": start, "byteLength": len(faces) * 6})
        accessors.append({"bufferView": len(views) - 1, "componentType": 5123, "count": len(faces) * 3, "type": "SCALAR"})
        meshes.append({"primitives": [{"attributes": {"POSITION": len(accessors) - 2}, "indices": len(accessors) - 1, "material": material}]})
    nodes = nodes if nodes is not None else [{"mesh": i} for i in range(len(meshes))]
    document = {"asset": {"version": "2.0"}, "buffers": [{"byteLength": len(binary)}], "bufferViews": views,
                "accessors": accessors, "meshes": meshes, "materials": materials, "nodes": nodes,
                "scenes": [{"nodes": list(range(len(nodes)))}], "scene": 0}
    text = json.dumps(document).encode()
    while len(text) % 4: text += b" "
    body = struct.pack("<II", len(text), 0x4E4F534A) + text + struct.pack("<II", len(binary), 0x004E4942) + bytes(binary)
    path.write_bytes(struct.pack("<III", 0x46546C67, 2, 12 + len(body)) + body)


def _inside(box: list[float], solid: tuple) -> bool:
    cx, cy, cz, sx, sy, sz = box
    x0, y0, z0, x1, y1, z1 = solid
    return x0 <= cx - sx / 2 and cx + sx / 2 <= x1 and y0 <= cy - sy / 2 and cy + sy / 2 <= y1 \
        and z0 <= cz - sz / 2 and cz + sz / 2 <= z1


def _inside_union(box: list[float], solids: list[tuple]) -> bool:
    """Every point of a 5x5x5 lattice over the box lies in one of the solids."""
    cx, cy, cz, sx, sy, sz = box
    steps = [i / 4 for i in range(5)]
    for fx in steps:
        for fy in steps:
            for fz in steps:
                x, y, z = cx + (fx - .5) * sx, cy + (fy - .5) * sy, cz + (fz - .5) * sz
                if not any(a <= x <= d and b <= y <= e and c <= z <= f for a, b, c, d, e, f in solids):
                    return False
    return True


class ModelOccluders(unittest.TestCase):
    def boxes(self, primitives: list, materials: list[dict] | None = None, nodes: list[dict] | None = None) -> list:
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "model.glb"
            _glb(path, primitives, materials or [{"name": "wall"}], nodes)
            return model_occluders.model_boxes(path)

    def test_a_closed_block_gets_one_box_inside_it(self) -> None:
        boxes = self.boxes([(_cube(0, 0, 0, 10, 6, 8), CUBE_FACES, 0)])
        self.assertEqual(len(boxes), 1)
        self.assertTrue(_inside(boxes[0], (0, 0, 0, 10, 6, 8)))
        # It fills most of the block: a useful stand-in, not a token one.
        self.assertGreater(boxes[0][3] * boxes[0][4] * boxes[0][5], 0.6 * 10 * 6 * 8)

    def test_a_tower_on_a_podium_gets_a_box_in_each(self) -> None:
        boxes = self.boxes([(_cube(0, 0, 0, 20, 4, 20), CUBE_FACES, 0), (_cube(6, 4, 6, 14, 30, 14), CUBE_FACES, 0)])
        self.assertGreaterEqual(len(boxes), 2)
        for box in boxes:
            self.assertTrue(_inside_union(box, [(0, 0, 0, 20, 4, 20), (6, 4, 6, 14, 30, 14)]), box)
        # Most of the podium is covered too, not only the tower.
        at_podium = sum(b[3] * b[5] for b in boxes if b[1] - b[4] / 2 <= 2 <= b[1] + b[4] / 2)
        self.assertGreater(at_podium, 0.6 * 20 * 20, boxes)

    def test_node_transforms_are_applied(self) -> None:
        nodes = [{"mesh": 0, "translation": [100.0, 0.0, 0.0]}]
        boxes = self.boxes([(_cube(0, 0, 0, 10, 6, 8), CUBE_FACES, 0)], nodes=nodes)
        self.assertTrue(_inside(boxes[0], (100, 0, 0, 110, 6, 8)))

    def test_open_or_inside_out_or_transparent_pieces_get_none(self) -> None:
        self.assertEqual(self.boxes([(_cube(0, 0, 0, 10, 6, 8), CUBE_FACES[2:], 0)]), [])
        flipped = [(a, c, b) for a, b, c in CUBE_FACES]
        self.assertEqual(self.boxes([(_cube(0, 0, 0, 10, 6, 8), flipped, 0)]), [])
        self.assertEqual(self.boxes([(_cube(0, 0, 0, 10, 6, 8), CUBE_FACES, 0)], [{"name": "glass", "alphaMode": "BLEND"}]), [])

    def test_a_hollow_shell_keeps_its_boxes_out_of_the_room(self) -> None:
        # Outer walls face out, the room inside faces in: only the wall
        # thickness is solid, which is too thin to hold a box.
        flipped = [(a, c, b) for a, b, c in CUBE_FACES]
        boxes = self.boxes([(_cube(0, 0, 0, 20, 10, 20), CUBE_FACES, 0), (_cube(0.5, 0.5, 0.5, 19.5, 9.5, 19.5), flipped, 0)])
        for box in boxes:
            self.assertFalse(_inside(box, (0.5, 0.5, 0.5, 19.5, 9.5, 19.5)) or
                             (abs(box[0] - 10) < 9 and abs(box[1] - 5) < 4 and abs(box[2] - 10) < 9), box)

    def test_the_committed_list_matches_the_models(self) -> None:
        self.assertEqual(model_occluders.main(["model_occluders.py", "check"]), 0)


if __name__ == "__main__":
    unittest.main()
