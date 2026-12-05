# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""Low-poly floating belt shared by distant people and incident figures."""
from math import cos, sin, tau

MIDDLE_BELT_SEGMENTS = 8
FAR_BELT_SEGMENTS = 6
# The separated waist adds a 12-triangle closure between the trouser legs.
MIDDLE_WAIST_TRIANGLES = MIDDLE_BELT_SEGMENTS * 6 + 12


def floating_band(center, radii, height, depth, segments):
    """Return a closed elliptical band with a vertical outer face and a bevel inside."""
    x, y, z = center
    rx, ry = radii
    vertices = []
    # Start at the inside ridge. The two outer loops define the visible band.
    for inset, rise in ((depth, 0), (0, -height / 2), (0, height / 2)):
        for corner in range(segments):
            angle = corner * tau / segments
            vertices.append((x + (rx - inset) * cos(angle), y + (ry - inset) * sin(angle), z + rise))
    faces = []
    for row in range(3):
        next_row = (row + 1) % 3
        for j in range(segments):
            k = (j + 1) % segments
            faces.append((row * segments + j, row * segments + k, next_row * segments + k, next_row * segments + j))
    return vertices, faces
