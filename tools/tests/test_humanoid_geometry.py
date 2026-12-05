# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""Check the actual shipped GLBs, not the builder's measurements."""
from pathlib import Path
import sys

import numpy as np
import pytest

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))
from fix_mirrored_textures import read_glb  # noqa: E402
from split_model_palms import accessor_array, world_transforms  # noqa: E402

ASSETS = TOOLS.parent / "game/assets"
TRAFFIC = ASSETS / "desert-dreams-traffic"
PLAYERS = ASSETS / "desert-dreams-exploration"


def triangles(path):
    doc, binary = read_glb(path.read_bytes())
    poses = world_transforms(doc)
    for idx, node in enumerate(doc["nodes"]):
        if "mesh" not in node or idx not in poses:
            continue
        matrix = poses[idx]
        for primitive in doc["meshes"][node["mesh"]]["primitives"]:
            points = accessor_array(doc, binary, primitive["attributes"]["POSITION"]).astype(float)
            points = points @ matrix[:3, :3].T + matrix[:3, 3]
            indices = accessor_array(doc, binary, primitive["indices"]).reshape(-1, 3)
            yield points[indices]


def projected_contains(faces, samples):
    """Find coverage along rays perpendicular to the projected triangles."""
    start = faces[:, 0]
    a, b = (faces[:, 1] - start), (faces[:, 2] - start)
    x, y = (samples[:, None] - start).transpose(2, 0, 1)
    det = a[:, 0] * b[:, 1] - a[:, 1] * b[:, 0]
    valid = abs(det) > 1e-10
    u = x[:, valid] * b[valid, 1] - y[:, valid] * b[valid, 0]
    v = y[:, valid] * a[valid, 0] - x[:, valid] * a[valid, 1]
    u /= det[valid]
    v /= det[valid]
    return (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1.000001)


def same_facing_overlaps(faces):
    """Positive-area overlaps, excluding adjacent faces and back-to-back caps."""
    from collections import defaultdict
    from itertools import combinations

    edges = np.roll(faces, -1, axis=1) - faces
    cross = np.cross(edges[:, 0], edges[:, 1])
    area2 = np.linalg.norm(cross, axis=1)
    planes = defaultdict(list)
    for index in np.flatnonzero(area2 > 1e-10):
        normal = cross[index] / area2[index]
        offset = normal @ faces[index, 0]
        planes[(*np.round(normal, 5), round(float(offset), 5))].append(index)

    def overlaps(left, right):
        pair = np.array([left, right])
        edges = (np.roll(pair, -1, axis=1) - pair).reshape(-1, 2)
        axes = edges[:, [1, 0]] * [1, -1]
        a, b = left @ axes.T, right @ axes.T
        depth = np.minimum(a.max(0), b.max(0)) - np.maximum(a.min(0), b.min(0))
        return np.all(depth > 1e-6 * np.linalg.norm(axes, axis=1))

    for plane, indices in planes.items():
        axis = int(np.argmax(abs(np.array(plane[:3]))))
        projected = np.delete(faces[indices], axis, axis=2)
        for i, j in combinations(range(len(indices)), 2):
            if overlaps(projected[i], projected[j]):
                yield faces[indices[i]].mean(0), faces[indices[j]].mean(0)


@pytest.mark.parametrize("index", range(16))
@pytest.mark.parametrize("suffix", ["", "_far"])
def test_crowd_distance_tiers_do_not_share_facing_planes(index, suffix):
    path = TRAFFIC / f"pedestrian_{index:02d}{suffix}.glb"
    faces = np.concatenate(list(triangles(path)))
    matches = list(same_facing_overlaps(faces))
    assert not matches, f"{len(matches)} overlapping coplanar triangles, first {matches[:3]}"


def test_marcher_sleeves_and_trousers_deform_across_the_joints():
    doc, binary = read_glb((ASSETS / "desert-dreams-disasters/riot.glb").read_bytes())
    wanted = {frozenset(f"citizen{citizen}.{bone}{side}" for bone in pair)
              for citizen in range(7) for side in ("L", "R")
              for pair in (("thigh", "shin"), ("arm", "forearm"))}
    wanted |= {frozenset((f"citizen{citizen}.spine", f"citizen{citizen}.arm{side}"))
               for citizen in range(7) for side in ("L", "R")}
    seen = set()
    for node in doc["nodes"]:
        if "mesh" not in node or "skin" not in node:
            continue
        names = [doc["nodes"][i]["name"] for i in doc["skins"][node["skin"]]["joints"]]
        for primitive in doc["meshes"][node["mesh"]]["primitives"]:
            attrs = primitive["attributes"]
            joints = accessor_array(doc, binary, attrs["JOINTS_0"])
            weights = accessor_array(doc, binary, attrs["WEIGHTS_0"])
            for row in np.flatnonzero(np.sum(weights > .2, axis=1) >= 2):
                seen.add(frozenset(names[j] for j, w in zip(joints[row], weights[row]) if w > .2))
    assert wanted <= seen, f"rigid pieces meet at {len(wanted - seen)} shoulders/elbows/knees instead of bending"


def test_giants_basket_rims_do_not_overlap_their_own_seams():
    faces = np.concatenate(list(triangles(ASSETS / "desert-dreams-disasters/monster.glb")))
    matches = list(same_facing_overlaps(faces))
    assert not matches, f"{len(matches)} overlapping coplanar triangles, first {matches[:3]}"


def _waist_rings(path, height, width, depth):
    from split_model_palms import components

    doc, binary = read_glb(path.read_bytes())
    transforms = world_transforms(doc)
    faces = []
    rings = []
    for i, node in enumerate(doc["nodes"]):
        if "mesh" not in node or i not in transforms:
            continue
        transform = transforms[i]
        for primitive in doc["meshes"][node["mesh"]]["primitives"]:
            vertices = accessor_array(doc, binary, primitive["attributes"]["POSITION"]).astype(float)
            vertices = vertices @ transform[:3, :3].T + transform[:3, 3]
            indices = accessor_array(doc, binary, primitive["indices"]).reshape(-1, 3)
            part_faces = vertices[indices]
            for part in components(vertices, indices):
                points = part_faces[part].reshape(-1, 3)
                lo, hi = points.min(0), points.max(0)
                span = hi - lo
                if height[0] <= lo[1] and hi[1] <= height[1] and 0 < span[1] < height[2] and width[0] < span[0] < width[1] and depth[0] < span[2] < depth[1]:
                    rings.append(part_faces[part])
                    part_faces[part] = np.nan
            faces.extend(part_faces[np.isfinite(part_faces[:, 0, 0])])
    return rings, np.asarray(faces)


def _back_depth(faces, sample):
    # Find where a front-to-back ray crosses each triangle.
    start = faces[:, 0]
    a, b = faces[:, 1] - start, faces[:, 2] - start
    det = a[:, 0] * b[:, 1] - a[:, 1] * b[:, 0]
    valid = np.abs(det) > 1e-10
    a, b, start = a[valid], b[valid], start[valid]
    dx, dy = (sample - start[:, :2]).T
    u = (dx * b[:, 1] - dy * b[:, 0]) / det[valid]
    v = (dy * a[:, 0] - dx * a[:, 1]) / det[valid]
    hit = (u >= -1e-6) & (v >= -1e-6) & (u + v <= 1.000001)
    return start[hit, 2] + u[hit] * a[hit, 2] + v[hit] * b[hit, 2]


@pytest.mark.parametrize("path", sorted(PLAYERS.glob("pedestrian*.glb")) + sorted(TRAFFIC.glob("pedestrian_*.glb")),
                         ids=lambda path: path.parent.name + "/" + path.stem)
def test_pedestrians_have_a_waist_gap_and_floating_belt(path):
    rings, clothing = _waist_rings(path, (.83, 1.13, .046), (.25, .50), (.19, .43))
    assert len(rings) == 1, f"expected one narrow waist ring, found {len(rings)}"
    ring = rings[0]
    low, high = ring.min((0, 1)), ring.max((0, 1))
    center = (low + high) * .5
    for x in (center[0] - .032, center[0] + .032):
        assert _back_depth(ring, (x, center[1])).size, "the belt crosses the visible opening"
        assert not _back_depth(clothing, (x, center[1])).size, "leave air between shirt and trousers"
        for y in (center[1] - .048, center[1] + .048):
            assert _back_depth(clothing, (x, y)).size, "keep clothing on both sides of the gap"


@pytest.mark.parametrize("path", sorted(PLAYERS.glob("pedestrian*.glb")) + sorted(TRAFFIC.glob("pedestrian_*_detail.glb")),
                         ids=lambda path: path.parent.name + "/" + path.stem)
def test_detailed_pedestrian_garment_ends_are_closed(path):
    rings, clothing = _waist_rings(path, (.83, 1.13, .046), (.25, .50), (.19, .43))
    assert len(rings) == 1
    center = (rings[0].min((0, 1)) + rings[0].max((0, 1))) * .5
    woman = "woman" in path.stem or (path.parent == TRAFFIC and int(path.stem.split("_")[1]) % 2 == 0)
    scale = center[1] / (.982 if woman else .992)
    angles = np.arange(8) * np.pi / 4
    ring = np.column_stack((np.cos(angles), np.sin(angles)))

    # Downward views around the neck and onto the trousers, and an upward
    # view into the shirt hem. Winding matters with back-face culling.
    heights = clothing[:, :, 1]
    normals_y = np.cross(clothing[:, 1] - clothing[:, 0], clothing[:, 2] - clothing[:, 0])[:, 1]
    for edge, height, radius, facing in (
        ("collar", (1.44 if woman else 1.525) - .023, .055, 1),
        ("shirt hem", 1.00 if woman else 1.01, .035, -1),
        ("trouser waist", .962 if woman else .972, .065, 1),
    ):
        faces = clothing[(np.abs(heights - scale * height) < .004).all(1) & (facing * normals_y > 0.0)]
        samples = center[[0, 2]] + radius * scale * ring
        assert projected_contains(faces[:, :, [0, 2]], samples).any(1).all(), f"open {edge}"


@pytest.mark.parametrize(("name", "count", "height", "width", "depth"), [
    ("riot", 7, (.82, 1.16, .060), (.41, .70), (.28, .53)),
    ("monster", 0, (23.5, 28.0, 1.6), (22.0, 28.0), (14.0, 21.0)),
])
def test_animated_incident_figures_have_floating_belts(name, count, height, width, depth):
    rings, _ = _waist_rings(ASSETS / f"desert-dreams-disasters/{name}.glb", height, width, depth)
    assert len(rings) == count
