# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
"""Shared original player/crowd body, skinning and grounded eighteen-bone clips.

The accepted player construction is kept in this single authoring implementation.
Crowd alterations are explicit and never applied to the man/woman identities.
"""
import math
from types import SimpleNamespace
import bpy
import bmesh
from mathutils import Vector, Matrix

CROWD_SKIN = [(.83,.55,.36),(.50,.27,.14),(.27,.12,.075),(.95,.73,.55)]
CROWD_SHIRTS = [(.035,.32,.32),(.60,.22,.085),(.95,.56,.075),(.85,.76,.57),(.11,.24,.38),(.65,.06,.035),(.24,.30,.17),(.40,.20,.34)]
CROWD_TROUSERS = [(.11,.24,.38),(.85,.76,.57),(.035,.039,.037),(.60,.22,.085)]

def build_character(variant: str, detail: str, envelope: dict) -> dict:
    if detail != "detailed":
        return build_static(variant, detail, envelope)
    crowd_index = int(variant.removeprefix("pedestrian_")) if variant.startswith("pedestrian_") else None
    if crowd_index is not None and not 0 <= crowd_index < 16:
        raise ValueError("unknown crowd variant")
    if crowd_index is None and variant not in ("man", "woman"):
        raise ValueError("unknown player variant")
    WOMAN = variant == "woman" or (crowd_index is not None and crowd_index%2==0)
    args = SimpleNamespace(debug_colors=envelope.get("debug_colors",False))
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    for datablocks in (bpy.data.meshes, bpy.data.armatures, bpy.data.actions, bpy.data.materials):
        for datablock in list(datablocks):
            if datablock.users == 0:
                datablocks.remove(datablock)

    scene = bpy.context.scene
    # Crowd contacts are solved at 240 Hz; 24 Hz articulated interpolation can
    # bury a shoe between individually settled keys. Keep accepted player timing.
    sample_factor = 10 if crowd_index is not None else 1
    scene.render.fps = 24 * sample_factor
    scene.render.fps_base = 1.0
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0
    FPS = 24 * sample_factor


    def material(name, rgb, roughness=0.72, metallic=0.0):
        mat = bpy.data.materials.new(name)
        mat.diffuse_color = (*rgb, 1)
        mat.use_nodes = True
        node = mat.node_tree.nodes.get("Principled BSDF")
        node.inputs["Base Color"].default_value = (*rgb, 1)
        node.inputs["Roughness"].default_value = roughness
        node.inputs["Metallic"].default_value = metallic
        return mat


    # Shared desert palette; the two characters wear it in different combinations.
    M = {
        "teal": material("01 Desert teal cloth", (0.075, 0.34, 0.35), 0.78),
        "teal_dark": material("02 Deep teal trim", (0.025, 0.19, 0.22), 0.78),
        "copper": material("03 Oxide copper cloth", (0.53, 0.24, 0.14), 0.78),
        "skin": material("04 Warm sand skin", (0.76, 0.50, 0.33), 0.62),
        "hair": material("05 Dark umber hair", (0.085, 0.062, 0.052), 0.55),
        "shoes": material("06 Worn walnut leather", (0.19, 0.115, 0.08), 0.45),
        "brass": material("07 Brushed brass hardware", (0.72, 0.51, 0.22), 0.38, 0.55),
        "cream": material("08 Sunbleached canvas", (0.86, 0.78, 0.60), 0.80),
        "eye": material("09 Eye white", (0.93, 0.91, 0.87), 0.30),
        "lips": material("10 Terracotta lips", (0.62, 0.30, 0.24), 0.50),
    }

    # ---------------------------------------------------------------------------
    # Proportions. Everything below reads from P so the two bodies stay editable in
    # one place. Heights keep the finished figure below the 1.84 m actor ceiling.
    # ---------------------------------------------------------------------------
    P = proportions(WOMAN)

    if crowd_index is not None:
        # Stable roster palette and four stature/width families.
        shade = CROWD_SKIN[crowd_index % 4]
        shirt = CROWD_SHIRTS[crowd_index % 8]
        trouser = CROWD_TROUSERS[crowd_index // 4]
        colors = {"skin": shade, "cream" if WOMAN else "teal": shirt,
                  "teal" if WOMAN else "copper": trouser,
                  "shoes": (.035,.039,.037), "hair": (.60,.22,.085) if crowd_index%3==0 else (.035,.039,.037)}
        for key, color in colors.items():
            M[key].diffuse_color = (*color,1)
            M[key].node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value=(*color,1)
        # Modest girth differences retain the original joint layout and soft weights.
        girth = [.90,1.0,.95,1.08][crowd_index//4]
        for key in ["pelvis_r","waist_r","chest_r"]:
            P[key] = (P[key][0]*girth,P[key][1])

    # ---------------------------------------------------------------------------
    # Rig
    # ---------------------------------------------------------------------------
    arm_data = bpy.data.armatures.new("PedestrianSkeleton")
    rig = bpy.data.objects.new("Armature", arm_data)
    scene.collection.objects.link(rig)
    bpy.context.view_layer.objects.active = rig
    rig.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")


    def bone(name, head, tail, parent=None):
        b = arm_data.edit_bones.new(name)
        b.head = head
        b.tail = tail
        if parent:
            b.parent = arm_data.edit_bones[parent]
        return b


    bone("Root", (0, 0, 0), (0, 0, P["pelvis"]))
    bone("Hips", (0, 0, P["pelvis"]), (0, 0, P["waist"] + 0.03), "Root")
    bone("Spine", (0, 0, P["waist"] + 0.03), (0, 0, P["chest"] + 0.03), "Hips")
    bone("Chest", (0, 0, P["chest"] + 0.03), (0, 0, P["neck_base"]), "Spine")
    bone("Neck", (0, 0, P["neck_base"]), (0, 0, P["head_base"]), "Chest")
    bone("Head", (0, 0, P["head_base"]), (0, 0, P["head_center"] + P["head_rz"] * 0.8), "Neck")
    for side, sign in (("Left", -1), ("Right", 1)):
        sx, sz = P["shoulder_x"], P["shoulder_z"]
        ex, ez = P["elbow"]
        wx, wz = P["wrist"]
        hx, hz = P["hand"]
        bone(side + "UpperArm", (sign * sx, 0, sz), (sign * ex, 0, ez), "Chest")
        bone(side + "Forearm", (sign * ex, 0, ez), (sign * wx, 0, wz), side + "UpperArm")
        bone(side + "Hand", (sign * wx, 0, wz), (sign * hx, 0.01, hz), side + "Forearm")
        kx, kz = P["knee"]
        ax, az = P["ankle"]
        bone(side + "Thigh", (sign * P["hip_x"], 0, P["pelvis"] - 0.02), (sign * kx, 0, kz), "Hips")
        bone(side + "Shin", (sign * kx, 0, kz), (sign * ax, 0, az), side + "Thigh")
        bone(side + "Foot", (sign * ax, 0, az), (sign * ax, 0.11, 0.035), side + "Shin")
    bpy.ops.object.mode_set(mode="OBJECT")
    rig.select_set(False)
    rig.show_in_front = False

    BONE_SEGMENTS = {b.name: (Vector(b.head_local), Vector(b.tail_local)) for b in arm_data.bones}

    parts = []
    PART_BONES = {}


    def segment_distance(point, a, b):
        ab = b - a
        length2 = ab.length_squared
        t = 0.0 if length2 == 0 else max(0.0, min(1.0, (point - a).dot(ab) / length2))
        return (point - (a + ab * t)).length


    DEBUG_INDEX = [0]


    def register(obj, mat, bones):
        """Smooth shading, one material, skinning to the named bones with soft falloff."""
        if args.debug_colors:
            DEBUG_INDEX[0] += 1
            hue = (DEBUG_INDEX[0] * 0.381966) % 1.0
            import colorsys
            obj.data.materials.append(material("Debug %02d %s" % (DEBUG_INDEX[0], obj.name), colorsys.hsv_to_rgb(hue, 0.85, 0.95)))
            print("DEBUG_PART", DEBUG_INDEX[0], obj.name)
        else:
            obj.data.materials.append(M[mat])
        for poly in obj.data.polygons:
            poly.use_smooth = True
        PART_BONES[obj.name] = bones
        modifier = obj.modifiers.new("Skinned to PedestrianSkeleton", "ARMATURE")
        modifier.object = rig
        obj.parent = rig
        parts.append(obj)
        return obj


    # Influence radius per bone: larger values spread a bone's pull further.
    RADIUS = {
        "Hips": 0.20, "Spine": 0.24, "Chest": 0.24, "Neck": 0.07, "Head": 0.16,
        "LeftUpperArm": 0.075, "RightUpperArm": 0.075, "LeftForearm": 0.065, "RightForearm": 0.065,
        "LeftHand": 0.07, "RightHand": 0.07, "LeftThigh": 0.11, "RightThigh": 0.11,
        "LeftShin": 0.085, "RightShin": 0.085, "LeftFoot": 0.08, "RightFoot": 0.08,
    }


    def weigh(obj, bones):
        """Distance-weighted skinning, limited to four smooth influences per vertex."""
        groups = {name: obj.vertex_groups.new(name=name) for name in bones}
        matrix = obj.matrix_world
        for vertex in obj.data.vertices:
            point = matrix @ vertex.co
            scores = []
            for name in bones:
                a, b = BONE_SEGMENTS[name]
                d = segment_distance(point, a, b)
                scores.append((math.exp(-(d / RADIUS[name]) ** 2 * 2.2), name))
            scores.sort(reverse=True)
            chosen = [(w, n) for w, n in scores[:4] if w > scores[0][0] * 0.02]
            total = sum(w for w, _ in chosen)
            for w, name in chosen:
                groups[name].add([vertex.index], w / total, "REPLACE")


    # ---------------------------------------------------------------------------
    # Skin-graph shells: a vertex per joint with a cross-section radius, grown
    # into one closed quad surface and subdivided once for smooth silhouettes.
    # ---------------------------------------------------------------------------
    def cut_faces(obj, open_ends, closed_ends, covered):
        """Trim a shell and cap garment ends whose insides would be visible."""
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        for ends, close in ((open_ends, False), (closed_ends, True)):
            for origin, direction in ends:
                geom = bm.verts[:] + bm.edges[:] + bm.faces[:]
                cut = bmesh.ops.bisect_plane(bm, geom=geom, plane_co=Vector(origin),
                    plane_no=Vector(direction).normalized(), clear_outer=True, clear_inner=False)
                if close:
                    rim = [edge for edge in cut["geom_cut"] if isinstance(edge, bmesh.types.BMEdge) and edge.is_boundary]
                    bmesh.ops.holes_fill(bm, edges=rim, sides=0)
        if covered:
            doomed = [face for face in bm.faces if any(test(face.calc_center_median()) for test in covered)]
            bmesh.ops.delete(bm, geom=doomed, context="FACES")
        bm.to_mesh(obj.data)
        bm.free()


    def solidify(obj, thickness):
        """Give an open shell a visible fabric thickness, keeping its outer surface."""
        mod = obj.modifiers.new("Fabric", "SOLIDIFY")
        mod.thickness = thickness
        mod.offset = -1.0
        mod.use_rim = True
        mod.use_even_offset = True
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier=mod.name)


    def skin_shell(name, nodes, edges, root, mat, bones, subdivisions=1, open_ends=(), smoothing=0.0,
                   covered=(), thickness=0.0, closed_ends=()):
        mesh = bpy.data.meshes.new(name + "Mesh")
        names = list(nodes)
        mesh.from_pydata([nodes[n][0] for n in names], [(names.index(a), names.index(b)) for a, b in edges], [])
        mesh.update()
        obj = bpy.data.objects.new(name, mesh)
        scene.collection.objects.link(obj)
        skin = obj.modifiers.new("Skin", "SKIN")
        skin.use_smooth_shade = True
        skin.branch_smoothing = smoothing
        for index, n in enumerate(names):
            radius = nodes[n][1]
            if not isinstance(radius, tuple):
                radius = (radius, radius)
            obj.data.skin_vertices[0].data[index].radius = radius
            obj.data.skin_vertices[0].data[index].use_root = n == root
        subsurf = obj.modifiers.new("Smooth", "SUBSURF")
        subsurf.levels = subdivisions
        subsurf.render_levels = subdivisions
        bpy.context.view_layer.objects.active = obj
        obj.select_set(True)
        bpy.ops.object.modifier_apply(modifier="Skin")
        bpy.ops.object.modifier_apply(modifier="Smooth")
        obj.select_set(False)
        if open_ends or closed_ends or covered:
            cut_faces(obj, open_ends, closed_ends, covered)
        if thickness:
            solidify(obj, thickness)
        return register(obj, mat, bones)


    def sphere_cap(name, center, radii, planes, mat, bones, segments=32, rings=20, thickness=0.0):
        """An ellipsoid trimmed by planes with clean bisected edges; used for hair."""
        bpy.ops.mesh.primitive_uv_sphere_add(segments=min(segments,20) if crowd_index is not None else segments, ring_count=min(rings,12) if crowd_index is not None else rings, radius=1, location=center)
        obj = bpy.context.object
        obj.name = name
        obj.scale = radii
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        for point, normal in planes:
            local_point = Vector(point) - Vector(center)
            geom = bm.verts[:] + bm.edges[:] + bm.faces[:]
            bmesh.ops.bisect_plane(bm, geom=geom, plane_co=local_point, plane_no=Vector(normal).normalized(),
                clear_inner=True, clear_outer=False)
        bm.to_mesh(obj.data)
        bm.free()
        if thickness:
            solidify(obj, thickness)
        return register(obj, mat, bones)


    def ellipsoid(name, center, radii, mat, bones, segments=16, rings=10, rotation=(0, 0, 0)):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=min(segments,20) if crowd_index is not None else segments, ring_count=min(rings,12) if crowd_index is not None else rings, radius=1, location=center)
        obj = bpy.context.object
        obj.name = name
        obj.scale = radii
        obj.rotation_euler = rotation
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
        return register(obj, mat, bones)


    def rounded_box(name, center, size, mat, bones, bevel=0.01, segments=3, rotation=(0, 0, 0)):
        bpy.ops.mesh.primitive_cube_add(size=1, location=center)
        obj = bpy.context.object
        obj.name = name
        obj.dimensions = size
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        mod = obj.modifiers.new("Rounded", "BEVEL")
        mod.width = min(bevel, min(size) * 0.45)
        mod.segments = segments
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.modifier_apply(modifier=mod.name)
        obj.rotation_euler = rotation
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=False)
        return register(obj, mat, bones)


    def torus_ring(name, center, major, minor, mat, bones, scale=(1, 1, 1), rotation=(0, 0, 0)):
        bpy.ops.mesh.primitive_torus_add(location=center, major_radius=major, minor_radius=minor,
            major_segments=16 if crowd_index is not None else 24, minor_segments=6 if crowd_index is not None else 8)
        obj = bpy.context.object
        obj.name = name
        obj.scale = scale
        obj.rotation_euler = rotation
        bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
        return register(obj, mat, bones)


    S = P
    sx, sz = S["shoulder_x"], S["shoulder_z"]
    ex, ez = S["elbow"]
    wx, wz = S["wrist"]
    hx, hz = S["hand"]
    kx, kz = S["knee"]
    ax, az = S["ankle"]
    ALL = [n for n in RADIUS]
    TORSO = ["Hips", "Spine", "Chest", "Neck"]
    LEGS = ["Hips", "LeftThigh", "RightThigh", "LeftShin", "RightShin"]
    GAP = 0.013
    cuff_z = kz - 0.19 if WOMAN and crowd_index is None else az + 0.03
    shirt_hem = S["waist"] - 0.03 if WOMAN else S["waist"] - 0.07

    # --- Body: the skin surface that shows at the neck, arms, hands and ankles.
    # Faces hidden under clothing are removed so nothing pokes through the cloth.
    sleeve_end = 0.30 if WOMAN else 0.52
    sleeve_cuff_z = sz + (ez - sz) * sleeve_end


    def under_cloth(c):
        if c.z <= cuff_z + 0.035 or c.z >= S["neck_base"] - 0.006:
            return False
        if c.z < S["pelvis"] + 0.06:
            return abs(c.x) < S["hip_x"] + S["thigh_r"][0] + 0.03
        if c.z > S["neck_base"] - 0.035 and math.hypot(c.x, c.y - 0.004) < 0.066:
            return False  # keep the visible skin above the neckline
        if abs(c.x) > sx - 0.04 and c.z < sleeve_cuff_z + 0.02:
            return False  # the arm shows below the sleeve
        return abs(c.x) < sx + 0.05


    body_covered = [under_cloth]
    body_nodes = {
        "pelvis": ((0, 0, S["pelvis"]), S["pelvis_r"]),
        "waist": ((0, 0.005, S["waist"]), S["waist_r"]),
        "chest": ((0, 0, S["chest"]), S["chest_r"]),
        "collar": ((0, 0, S["shoulder_z"] - 0.01), (S["shoulder_x"] - 0.03, S["chest_r"][1] * 0.86)),
        "neck": ((0, 0.004, S["neck_base"] + 0.01), S["neck_r"]),
        "neck_top": ((0, 0.006, S["head_base"] + 0.04), S["neck_r"] * 0.96),
    }
    body_edges = [("pelvis", "waist"), ("waist", "chest"), ("chest", "collar"), ("collar", "neck"), ("neck", "neck_top")]
    for side, sign in (("L", -1), ("R", 1)):
        body_nodes.update({
            side + "shoulder": ((sign * sx, 0, sz), S["shoulder_r"][0] * 0.74),
            side + "upper_arm": ((sign * (sx + ex) / 2, 0, (sz + ez) / 2 + 0.01), S["upper_arm_r"]),
            side + "elbow": ((sign * ex, 0, ez), S["elbow_r"]),
            side + "forearm": ((sign * (ex + wx) / 2, 0, (ez + wz) / 2), S["forearm_r"]),
            side + "wrist": ((sign * wx, 0, wz), S["wrist_r"]),
            side + "palm": ((sign * (wx - 0.002), 0.004, wz - 0.045), (S["wrist_r"] * 1.22, S["wrist_r"] * 0.62)),
            side + "fingers": ((sign * (hx - 0.006), 0.006, hz - 0.035), (S["wrist_r"] * 0.95, S["wrist_r"] * 0.5)),
            side + "thumb": ((sign * (wx - 0.030), 0.03, wz - 0.052), S["wrist_r"] * 0.42),
            side + "hip": ((sign * S["hip_x"], 0, S["pelvis"] - 0.03), S["thigh_r"]),
            side + "thigh": ((sign * (S["hip_x"] + kx) / 2, 0.004, (S["pelvis"] + kz) / 2), (S["thigh_r"][0] * 0.92, S["thigh_r"][1] * 0.92)),
            side + "knee": ((sign * kx, 0.004, kz), S["knee_r"]),
            side + "shin": ((sign * (kx + ax) / 2, 0.0, (kz + az) / 2), S["shin_r"]),
            side + "ankle": ((sign * ax, 0, az), S["ankle_r"]),
            side + "ankle_end": ((sign * ax, 0.004, 0.055), S["ankle_r"] * 0.9),
        })
        body_edges += [("collar", side + "shoulder"), (side + "shoulder", side + "upper_arm"), (side + "upper_arm", side + "elbow"),
            (side + "elbow", side + "forearm"), (side + "forearm", side + "wrist"), (side + "wrist", side + "palm"),
            (side + "palm", side + "fingers"), (side + "palm", side + "thumb"),
            ("pelvis", side + "hip"), (side + "hip", side + "thigh"), (side + "thigh", side + "knee"),
            (side + "knee", side + "shin"), (side + "shin", side + "ankle"), (side + "ankle", side + "ankle_end")]
    skin_shell("Body skin", body_nodes, body_edges, "pelvis", "skin", ALL, subdivisions=1, smoothing=0.3, covered=body_covered)

    # --- Clothing shells sit a little outside the body.
    if WOMAN:
        # Cream blouse with cap sleeves over high-waist teal capris.
        shirt_nodes = {
            "hem": ((0, 0.004, shirt_hem - 0.02), (S["waist_r"][0] + GAP * 0.7, S["waist_r"][1] + GAP * 0.7)),
            "waist": ((0, 0.005, S["waist"] + 0.04), (S["waist_r"][0] + GAP, S["waist_r"][1] + GAP)),
            "chest": ((0, 0.004, S["chest"]), (S["chest_r"][0] + GAP, S["chest_r"][1] + GAP * 1.3)),
            "collar": ((0, 0, S["shoulder_z"] - 0.010), (S["shoulder_x"] - 0.03 + GAP * 1.6, S["chest_r"][1] * 0.86 + GAP * 1.8)),
            "neck": ((0, 0.004, S["neck_base"] + 0.008), S["neck_r"] + GAP * 1.4),
        }
        shirt_mat, trouser_mat = "cream", "teal"
    else:
        # Teal camp shirt with short sleeves, worn loose over copper trousers.
        shirt_nodes = {
            "hem": ((0, 0.004, shirt_hem - 0.02), (S["waist_r"][0] + GAP * 1.8, S["waist_r"][1] + GAP * 1.8)),
            "waist": ((0, 0.005, S["waist"] + 0.04), (S["waist_r"][0] + GAP * 1.6, S["waist_r"][1] + GAP * 1.5)),
            "chest": ((0, 0.004, S["chest"]), (S["chest_r"][0] + GAP, S["chest_r"][1] + GAP * 1.2)),
            "collar": ((0, 0, S["shoulder_z"] - 0.010), (S["shoulder_x"] - 0.03 + GAP * 1.6, S["chest_r"][1] * 0.86 + GAP * 1.8)),
            "neck": ((0, 0.004, S["neck_base"] + 0.008), S["neck_r"] + GAP * 1.4),
        }
        shirt_mat, trouser_mat = "teal", "copper"
    # Shoulder branches round the yoke; two subdivision levels soften the frames.
    shirt_edges = [("hem", "waist"), ("waist", "chest"), ("chest", "collar"), ("collar", "neck")]
    for side, sign in (("L", -1), ("R", 1)):
        shirt_nodes[side + "shoulder"] = ((sign * (sx - 0.012), 0, sz - 0.004), S["shoulder_r"][0] * 0.74 + GAP * 1.6)
        shirt_edges.append(("collar", side + "shoulder"))
    # The neck passes through the closed shirt top under the collar band or
    # scarf. The hem is also closed because it floats above the trousers.
    skin_shell("Shirt", shirt_nodes, shirt_edges, "chest", shirt_mat, TORSO + ["LeftUpperArm", "RightUpperArm"], subdivisions=2,
        closed_ends=[((0, 0, shirt_hem), (0, 0, -1)), ((0, 0, S["neck_base"] - .023), (0, 0, 1))],
        smoothing=0.3)
    for side, sign in (("Left", -1), ("Right", 1)):
        shoulder = Vector((sign * sx, 0, sz))
        elbow = Vector((sign * ex, 0, ez))
        direction = (elbow - shoulder).normalized()
        cuff = shoulder + (elbow - shoulder) * sleeve_end
        sleeve_nodes = {
            # The inner end tapers to a point inside the torso so no cap shows.
            "root": (tuple(shoulder - Vector((sign * 0.05, 0, 0.012))), 0.022),
            "shoulder": (tuple(shoulder + Vector((0, 0, 0.004))), S["shoulder_r"][0] * 0.74 + GAP * 1.5),
            "cuff": (tuple(cuff), S["upper_arm_r"] + GAP * 1.15),
            "end": (tuple(cuff + direction * 0.06), S["upper_arm_r"] + GAP * 1.2),
        }
        skin_shell(side + " sleeve", sleeve_nodes, [("root", "shoulder"), ("shoulder", "cuff"), ("cuff", "end")], "root",
            shirt_mat, ["Chest", side + "UpperArm"], subdivisions=1,
            open_ends=[(tuple(cuff + direction * 0.015), tuple(direction))], smoothing=0.2, thickness=0.006)

    # Cut the upper trouser tube below the shirt hem. Both garment edges
    # are authored, with air between them for the floating belt silhouette.
    waist_cut = shirt_hem - .038
    waist_radius = (S["waist_r"][0] + GAP*.50, S["waist_r"][1] + GAP*.50)
    trouser_nodes = {
        "waist_end": ((0, .004, waist_cut + .13), waist_radius),
        "waist": ((0, .004, shirt_hem), waist_radius),
        "pelvis": ((0, 0, S["pelvis"] - 0.01), (S["pelvis_r"][0] + GAP, S["pelvis_r"][1] + GAP)),
    }
    trouser_edges = [("waist_end", "waist"), ("waist", "pelvis")]
    for side, sign in (("L", -1), ("R", 1)):
        trouser_nodes.update({
            side + "hip": ((sign * S["hip_x"], 0, S["pelvis"] - 0.035), (S["thigh_r"][0] + GAP, S["thigh_r"][1] + GAP)),
            side + "thigh": ((sign * (S["hip_x"] + kx) / 2, 0.004, (S["pelvis"] + kz) / 2), (S["thigh_r"][0] * 0.92 + GAP, S["thigh_r"][1] * 0.92 + GAP)),
            side + "knee": ((sign * kx, 0.004, kz), S["knee_r"] + GAP),
            side + "cuff": ((sign * (kx if WOMAN else ax), 0.002, cuff_z + 0.03), (S["shin_r"] + GAP * 1.3 if WOMAN else S["ankle_r"] + GAP * 2.2)),
            side + "cuff_end": ((sign * (kx if WOMAN else ax), 0.002, cuff_z - 0.03), (S["shin_r"] + GAP * 1.3 if WOMAN else S["ankle_r"] + GAP * 2.2)),
        })
        trouser_edges += [("pelvis", side + "hip"), (side + "hip", side + "thigh"), (side + "thigh", side + "knee"),
            (side + "knee", side + "cuff"), (side + "cuff", side + "cuff_end")]
    skin_shell("Trousers", trouser_nodes, trouser_edges, "pelvis", trouser_mat,
        LEGS + ["Spine"], subdivisions=1, open_ends=[((0, 0, cuff_z), (0, 0, -1))],
        closed_ends=[((0, 0, waist_cut), (0, 0, 1))], smoothing=.25, thickness=.006 if WOMAN else 0.0)

    # The belt floats visibly around the clothes. Keeping it on Hips makes
    # the band and buckle move as a unit through both gait and seated poses.
    belt_z = shirt_hem - .018
    belt_x, belt_y = S["waist_r"][0] + .039, S["waist_r"][1] + .034
    torus_ring("Floating leather belt", (0, .004, belt_z), 1.0, .014,
        "teal_dark" if WOMAN else "shoes", ["Hips"], scale=(belt_x, belt_y, 1.0))
    rounded_box("Belt buckle", (0, .004 + belt_y + .003, belt_z),
        (.044, .016, .034), "brass", ["Hips"], bevel=.004)

    # --- Shirt details.
    collar_z = S["neck_base"] - 0.012
    band_r = 0.0875
    if not WOMAN:
        torus_ring("Collar band", (0, 0.004, collar_z), 1.0, 0.0175, "cream", ["Chest", "Neck"], scale=(band_r, band_r, 1.0))
    if not WOMAN:
        if crowd_index is None: rounded_box("Shirt placket", (0, S["chest_r"][1] + GAP * 1.2 + 0.002, S["chest"] - 0.02), (0.02, 0.012, 0.30), "cream", ["Spine", "Chest"], bevel=0.003)
        for z in ((S["chest"] - 0.10, S["chest"], S["chest"] + 0.10) if crowd_index is None else ()):
            ellipsoid("Brass button %.2f" % z, (0, S["chest_r"][1] + GAP * 1.2 + 0.009, z), (0.007, 0.004, 0.007), "brass", ["Spine", "Chest"], 10, 6)
        if crowd_index is None: rounded_box("Chest pocket", (-0.095, S["chest_r"][1] + GAP * 1.2 + 0.002, S["chest"] + 0.02), (0.085, 0.010, 0.09), "teal_dark", ["Chest"], bevel=0.004)
    else:
        if crowd_index is None: rounded_box("Blouse front seam", (0, S["chest_r"][1] + GAP * 1.3 + 0.001, S["chest"] - 0.04), (0.012, 0.010, 0.24), "teal_dark", ["Spine", "Chest"], bevel=0.003)
        torus_ring("Copper neck scarf", (0, 0.004, collar_z), 1.0, 0.019, "copper", ["Chest", "Neck"],
            scale=(band_r, band_r, 1.0))
        rounded_box("Scarf knot", (0.055, 0.045, S["neck_base"] - 0.045), (0.036, 0.03, 0.05), "copper", ["Chest"], bevel=0.009, rotation=(0.2, 0.3, 0.5))

    # --- Shoes: rounded leather forms with a low welt, planted on Z = 0.
    for side, sign in (("Left", -1), ("Right", 1)):
        toe_length = 0.245 if WOMAN else 0.265
        rounded_box(side + " shoe", (sign * ax, 0.055, 0.042), (0.118 if WOMAN else 0.128, toe_length, 0.078), "shoes", [side + "Foot"], bevel=0.03, segments=4)
        rounded_box(side + " shoe welt", (sign * ax, 0.055, 0.009), (0.124 if WOMAN else 0.134, toe_length + 0.006, 0.018), "teal_dark", [side + "Foot"], bevel=0.007, segments=3)
        if WOMAN:
            rounded_box(side + " ankle strap", (sign * ax, 0.02, 0.09), (0.11, 0.1, 0.012), "shoes", [side + "Foot"], bevel=0.005)

    # --- Head group, rigid to the Head bone.
    H = ["Head"]
    hc = Vector((0, 0.012, S["head_center"]))
    rx, ry, rz = S["head_rx"], S["head_ry"], S["head_rz"]
    ellipsoid("Head", tuple(hc), (rx, ry, rz), "skin", H, 32, 24)
    # A gentle chin: slightly narrower than the skull and tucked under its curve.
    ellipsoid("Nose", tuple(hc + Vector((0, ry - 0.003, -0.022))), (0.0135, 0.019, 0.020), "skin", H, 12, 8)
    for side, sign in (("Left", -1), ("Right", 1)):
        ellipsoid(side + " ear", tuple(hc + Vector((sign * (rx - 0.002), -0.004, -0.014))), (0.011, 0.024, 0.034), "skin", H, 12, 8)
        eye_center = hc + Vector((sign * 0.031, ry - 0.0075, 0.014))
        ellipsoid(side + " eye", tuple(eye_center), (0.0165, 0.013, 0.0165), "eye", H, 16, 12)
        ellipsoid(side + " iris", tuple(eye_center + Vector((sign * -0.001, 0.0095, -0.001))), (0.0085, 0.005, 0.0085), "hair", H, 12, 8)
        rounded_box(side + " eyebrow", tuple(hc + Vector((sign * 0.033, ry - 0.001, 0.046))), (0.042, 0.007, 0.011), "hair", H, bevel=0.0025,
            rotation=(0.15, 0.0, sign * 0.10))
    rounded_box("Mouth", tuple(hc + Vector((0, ry - 0.001, -0.062))), (0.036 if WOMAN else 0.040, 0.007, 0.011 if WOMAN else 0.008), "lips", H, bevel=0.0035)
    if WOMAN:
        # Chin-length bob: crown cap with a tilted hairline, side/back curtain cut
        # behind the face, a swept fringe and a copper headband.
        sphere_cap("Bob crown", tuple(hc), (rx + 0.020, ry + 0.012, rz + 0.012),
            [(tuple(hc + Vector((0, 0, 0.012))), (0, -0.55, 1))], "hair", H, thickness=0.012)
        sphere_cap("Bob curtain", tuple(hc + Vector((0, -0.012, -0.030))), (rx + 0.026, ry + 0.010, rz + 0.030),
            [(tuple(hc + Vector((0, 0, -0.086))), (0, 0.10, 1)), (tuple(hc + Vector((0, ry * 0.42, 0))), (0, -1, 0))], "hair", H, thickness=0.012)
        ellipsoid("Swept fringe", tuple(hc + Vector((-0.018, ry * 0.58, 0.082))), (0.090, 0.046, 0.032), "hair", H, 20, 10, rotation=(0.0, 0.0, 0.16))
        for side, sign in (("Left", -1), ("Right", 1)):
            ellipsoid(side + " brass earring", tuple(hc + Vector((sign * (rx + 0.010), -0.004, -0.058))), (0.008, 0.008, 0.013), "brass", H, 10, 6)
        # The band lies in a plane tilted back from vertical, so it crosses the
        # crown behind the fringe and passes above the ears to the nape.
        tilt = 0.55
        band_normal = Vector((0, -math.sin(tilt), math.cos(tilt)))
        torus_ring("Copper headband", tuple(hc + band_normal * 0.040), 1.0, 0.0095, "copper", H,
            scale=(0.112, 0.112, 1.0), rotation=(tilt, 0, 0))
    else:
        # Cropped hair: one cap with a tilted hairline and sideburns.
        sphere_cap("Hair crown", tuple(hc), (rx + 0.012, ry + 0.006, rz + 0.008),
            [(tuple(hc + Vector((0, 0, 0.010))), (0, -0.52, 1))], "hair", H, thickness=0.012)
        for side, sign in (("Left", -1), ("Right", 1)):
            rounded_box(side + " sideburn", tuple(hc + Vector((sign * (rx - 0.001), 0.010, 0.004))), (0.014, 0.036, 0.056), "hair", H, bevel=0.005)

    if crowd_index is not None:
        for side,sign in (("Left",-1),("Right",1)):
            ellipsoid(side+" wrist bridge", (sign*wx,0,wz-.01), (.032,.032,.058), "skin", [side+"Forearm",side+"Hand"],12,8)
        accessory = crowd_index % 4
        color = (.85,.76,.57) if accessory==0 else CROWD_SHIRTS[crowd_index%8] if accessory==1 else ((.95,.56,.075) if crowd_index%3 else (.035,.32,.32)) if accessory==2 else (.60,.22,.085)
        M["accessory"] = material("11 Crowd accessory",color)
        if accessory == 0:
            ellipsoid("Sunhat brim", (0,0,hc.z+rz*.55), (.215,.185,.018), "accessory", H, 16, 6)
            ellipsoid("Sunhat crown", (0,-.005,hc.z+rz*.80), (.125,.125,.060), "accessory", H, 16, 8)
        elif accessory == 1:
            ellipsoid("Cap crown", (0,0,hc.z+rz*.58), (rx+.015,ry+.015,.065), "accessory", H, 16, 8)
            rounded_box("Cap bill", (0,.11,hc.z+rz*.40), (.15,.17,.018), "accessory", H, bevel=.004)
        elif accessory == 2:
            rounded_box("Backpack", (0,-.14,S["chest"]-.10), (.21,.10,.29), "accessory", ["Spine","Chest"], bevel=.035, segments=2)
            for sign in [-1,1]:
                rounded_box("Backpack shoulder strap", (sign*.075,-.065,S["chest"]+.015), (.028,.20,.035), "teal_dark", ["Chest"], bevel=.007)
        else:
            rounded_box("Hip satchel", (.17,-.015,S["pelvis"]+.02), (.115,.16,.19), "accessory", ["Hips"], bevel=.015)
            rounded_box("Satchel belt loop", (.145,-.01,S["pelvis"]+.13), (.035,.12,.12), "accessory", ["Hips"], bevel=.006)

    if crowd_index is not None and crowd_index>=8:
        # Cover the complete eye, not just the upper half of its iris.
        rounded_box("Sunglasses", (0,ry+.024,hc.z+.014), (rx*1.85,.030,.046), "hair", H, bevel=.004)

    # ---------------------------------------------------------------------------
    # Weights, then join everything into one skinned mesh.
    # ---------------------------------------------------------------------------
    connections = validate_connections(parts) if crowd_index is not None else []
    for obj in parts:
        weigh(obj, PART_BONES[obj.name])
    for obj in bpy.context.selected_objects:
        obj.select_set(False)
    for obj in parts:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = parts[0]
    bpy.ops.object.join()
    skinned_mesh = parts[0]
    skinned_mesh.name = "PedestrianSkinnedMesh"
    parts = [skinned_mesh]
    # Keep a single armature modifier after the join.
    for modifier in list(skinned_mesh.modifiers)[1:]:
        skinned_mesh.modifiers.remove(modifier)


    def foot_height(side):
        """Lowest posed shoe vertex, in metres above the authored ground plane."""
        bpy.context.view_layer.update()
        group_index = skinned_mesh.vertex_groups[side + "Foot"].index
        evaluated = skinned_mesh.evaluated_get(bpy.context.evaluated_depsgraph_get())
        mesh = evaluated.to_mesh()
        low = min(
            (evaluated.matrix_world @ vertex.co).z
            for vertex in mesh.vertices
            if any(group.group == group_index and group.weight > 0.9 for group in vertex.groups)
        )
        evaluated.to_mesh_clear()
        return low


    # ---------------------------------------------------------------------------
    # Clips. Bone rotations are Euler XYZ in bone space: X bends forward/back,
    # Z swings sideways, Y twists. The Root never moves; walking and running keep
    # the lower shoe planted by solving the Hips height every frame.
    # ---------------------------------------------------------------------------
    CLIP_FRAMES = {"idle": 48, "walk": 24, "run": 14, "jump": 21, "wave": 36}


    def set_rot(bone_name, x=0, y=0, z=0):
        rig.pose.bones[bone_name].rotation_euler = (x, y, z)


    def smoothstep(t):
        t = max(0.0, min(1.0, t))
        return t * t * (3 - 2 * t)


    def idle(frame):
        t = (frame - 1) / CLIP_FRAMES["idle"]
        breath = math.sin(math.tau * t)
        shift = math.sin(math.tau * t * 0.5 - 0.6)
        set_rot("Hips", x=0.012 * breath, z=0.020 * shift)
        rig.pose.bones["Hips"].location.x = 0.014 * shift
        set_rot("Spine", x=0.020 * breath - 0.01, z=-0.018 * shift)
        set_rot("Chest", x=0.018 * breath)
        set_rot("Neck", x=-0.012 * breath, y=0.05 * math.sin(math.tau * t * 0.5 + 1.2))
        set_rot("Head", x=-0.02 - 0.010 * breath, y=0.06 * math.sin(math.tau * t * 0.5 + 1.2), z=0.012 * shift)
        for side, sign in (("Left", -1), ("Right", 1)):
            set_rot(side + "UpperArm", x=0.06 + 0.016 * math.sin(math.tau * t + sign * 0.8), z=sign * 0.07 + 0.012 * breath * sign)
            set_rot(side + "Forearm", x=0.18 + 0.02 * breath)
            set_rot(side + "Hand", x=0.06)
            set_rot(side + "Thigh", z=-sign * 0.02 * shift)
            set_rot(side + "Shin", x=-0.03)


    def gait(frame, frames, swing, knee, lean, arm, elbow, bob_scale):
        t = (frame - 1) / frames
        phase = math.tau * t
        set_rot("Hips", x=lean * 0.35, y=0.10 * math.sin(phase) * swing / 0.43, z=0.055 * math.sin(phase))
        rig.pose.bones["Hips"].location.x = 0.012 * math.sin(phase) * bob_scale
        set_rot("Spine", x=lean, y=-0.07 * math.sin(phase) * swing / 0.43, z=-0.035 * math.sin(phase))
        set_rot("Chest", x=lean * 0.4, y=-0.05 * math.sin(phase) * swing / 0.43)
        set_rot("Neck", x=-lean * 0.6)
        set_rot("Head", x=-lean * 0.7 - 0.02, y=0.03 * math.sin(phase), z=0.02 * math.sin(phase))
        for side, sign in (("Left", 1), ("Right", -1)):
            stride = math.sin(phase) * sign
            # Swing phase begins at the rear of the stride; the knee folds most mid-swing.
            swing_t = ((t * sign + (0.25 if sign > 0 else 0.75)) % 1.0)
            lift = math.sin(math.pi * swing_t) ** 2 if swing_t < 1.0 else 0.0
            in_swing = 1.0 if 0.0 <= swing_t < 0.5 else 0.0
            fold = lift * in_swing
            if crowd_index is not None:
                # Return smoothly to zero before the stance half-cycle. The
                # inherited player curve jumps by nearly a radian at this boundary.
                fold = math.sin(math.tau * swing_t) ** 2 * in_swing
            strike = smoothstep(1.0 - abs(stride - 1.0) * 3.0)
            set_rot(side + "Thigh", x=swing * stride, z=-sign * 0.02)
            set_rot(side + "Shin", x=-(0.12 + knee * fold + 0.12 * strike))
            toe_off = smoothstep((-stride - 0.3) * 2.0)
            if crowd_index is None:
                toe_off *= 1.0 - in_swing
            set_rot(side + "Foot", x=0.10 + 0.24 * toe_off - 0.18 * fold - 0.10 * strike)
            set_rot(side + "UpperArm", x=-arm * stride + 0.08, z=(-1 if side == "Left" else 1) * 0.10)
            set_rot(side + "Forearm", x=elbow + 0.18 * max(0.0, -stride))
            set_rot(side + "Hand", x=0.08)


    def walk(frame):
        gait(frame, CLIP_FRAMES["walk"], swing=0.43, knee=0.62, lean=0.045, arm=0.30, elbow=0.30, bob_scale=1.0)


    def run(frame):
        gait(frame, CLIP_FRAMES["run"], swing=0.70, knee=1.25, lean=0.17, arm=0.62, elbow=1.25, bob_scale=0.7)


    def jump(frame):
        # Anticipation crouch, launch, tuck, then land in a soft knee bend.
        keys = [
            (1, 0.10, 0.28, -0.42, 0.18, -0.30, -0.25, 0.00),
            (4, 0.26, 0.60, -0.90, 0.30, -0.70, -0.55, 0.00),
            (7, -0.12, -0.10, -0.08, -0.25, 0.95, -0.30, 0.02),
            (10, -0.02, 0.55, -1.20, 0.35, 0.70, -0.65, 0.01),
            (14, 0.04, 0.20, -0.40, 0.15, 0.25, -0.45, 0.00),
            (18, 0.22, 0.48, -0.75, 0.25, -0.35, -0.50, 0.00),
            (21, 0.06, 0.12, -0.22, 0.10, -0.10, -0.25, 0.00),
        ]
        prev = keys[0]
        for key in keys:
            if key[0] >= frame:
                nxt = key
                break
            prev = key
        else:
            nxt = keys[-1]
        span = max(1, nxt[0] - prev[0])
        u = smoothstep((frame - prev[0]) / span) if nxt[0] != prev[0] else 1.0
        torso, thigh, shin, foot, arm, elbow, hips_y = [prev[i] + (nxt[i] - prev[i]) * u for i in range(1, 8)]
        set_rot("Hips", x=torso * 0.3)
        set_rot("Spine", x=torso)
        set_rot("Chest", x=torso * 0.5)
        set_rot("Head", x=-torso * 0.6)
        rig.pose.bones["Hips"].location.y = hips_y
        for side, sign in (("Left", -1), ("Right", 1)):
            set_rot(side + "Thigh", x=thigh, z=-sign * 0.03)
            set_rot(side + "Shin", x=shin)
            set_rot(side + "Foot", x=foot)
            set_rot(side + "UpperArm", x=arm, z=sign * 0.22)
            set_rot(side + "Forearm", x=-elbow)


    def wave(frame):
        # A compact greeting beside the shoulder; feet keep their settled stance.
        t = (frame - 1) / (CLIP_FRAMES["wave"] - 1)
        ease = smoothstep(t / .25) * smoothstep((1 - t) / .25)
        idle(1)
        set_rot("RightUpperArm", x=.06 + .42 * ease, z=.07 + .08 * ease)
        set_rot("RightForearm", x=.18 + 2.15 * ease)
        set_rot("RightHand", x=.06, y=.30 * math.sin(t * math.tau * 3) * ease)


    def action(name, sampler, ground_feet=False):
        act = bpy.data.actions.new(name)
        rig.animation_data_create()
        rig.animation_data.action = act
        frames = range(sample_factor, CLIP_FRAMES[name] * sample_factor + 1)
        for frame in frames:
            scene.frame_set(frame)
            for pb in rig.pose.bones:
                pb.rotation_mode = "XYZ"
                pb.rotation_euler = (0, 0, 0)
                pb.location = (0, 0, 0)
            sampler(frame / sample_factor)
            for pb in rig.pose.bones:
                pb.keyframe_insert(data_path="rotation_euler", frame=frame, group=pb.name)
            rig.pose.bones["Hips"].keyframe_insert(data_path="location", frame=frame, group="Hips")
        rig.animation_data.action = None
        track = rig.animation_data.nla_tracks.new()
        track.name = name
        strip = track.strips.new(name, 1, act)
        strip.frame_start = sample_factor
        strip.action_frame_start = sample_factor
        strip.action_frame_end = CLIP_FRAMES[name] * sample_factor
        if crowd_index is not None:
            # Dense linear keys avoid Bezier height overshoot and preserve the
            # settled samples through glTF quaternion interpolation.
            for layer in act.layers:
                for key_strip in layer.strips:
                    for bag in key_strip.channelbags:
                        for curve in bag.fcurves:
                            for key in curve.keyframe_points: key.interpolation = 'LINEAR'
        return act, track


    clips = {
        "idle": action("idle", idle),
        "walk": action("walk", walk, ground_feet=True),
        "run": action("run", run, ground_feet=True),
        "jump": action("jump", jump),
        "wave": action("wave", wave),
    }
    for _, track in clips.values():
        track.mute = True

    # Settle the lower shoe onto the ground for every frame of each clip. Solving
    # against the finished action avoids stale evaluated poses. Airborne jump
    # frames keep the launch height so the tucked feet visibly leave the ground.
    AIRBORNE = range(8, 15)
    for clip_name in CLIP_FRAMES:
        rig.animation_data.action = clips[clip_name][0]
        for _ in range(3):
            launch_height = None
            for frame in range(sample_factor, CLIP_FRAMES[clip_name] * sample_factor + 1):
                scene.frame_set(frame)
                hips = rig.pose.bones["Hips"]
                if clip_name == "jump" and 7 < frame / sample_factor < 15:
                    hips.location.y = launch_height
                else:
                    gap = min(foot_height("Left"), foot_height("Right"))
                    hips.location.y -= gap
                    launch_height = hips.location.y
                hips.keyframe_insert(data_path="location", frame=frame, group="Hips")
    rig.animation_data.action = None


    def activate_pose(clip, frame):
        for _, track in clips.values():
            track.mute = True
        rig.animation_data.action = clips[clip][0]
        scene.frame_set(int(frame * sample_factor), subframe=(frame * sample_factor) % 1)
        bpy.context.view_layer.update()


    return locals()

def proportions(woman):
    if woman:
        P = dict(
            height=1.70, pelvis=0.905, waist=1.03, chest=1.26, shoulder_z=1.395, shoulder_x=0.175,
            neck_base=1.44, head_base=1.505, head_center=1.615, head_rx=0.098, head_ry=0.102, head_rz=0.115,
            elbow=(0.212, 1.145), wrist=(0.222, 0.925), hand=(0.224, 0.835),
            hip_x=0.098, knee=(0.100, 0.505), ankle=(0.102, 0.105),
            pelvis_r=(0.172, 0.112), waist_r=(0.128, 0.096), chest_r=(0.150, 0.118), shoulder_r=(0.082, 0.082),
            upper_arm_r=0.046, elbow_r=0.040, forearm_r=0.037, wrist_r=0.031,
            thigh_r=(0.082, 0.088), knee_r=0.062, shin_r=0.055, ankle_r=0.042,
            neck_r=0.046,
        )
    else:
        P = dict(
            height=1.80, pelvis=0.955, waist=1.08, chest=1.33, shoulder_z=1.475, shoulder_x=0.196,
            neck_base=1.525, head_base=1.585, head_center=1.695, head_rx=0.104, head_ry=0.106, head_rz=0.122,
            elbow=(0.230, 1.205), wrist=(0.238, 0.975), hand=(0.240, 0.880),
            hip_x=0.102, knee=(0.105, 0.530), ankle=(0.108, 0.110),
            pelvis_r=(0.162, 0.112), waist_r=(0.146, 0.104), chest_r=(0.176, 0.124), shoulder_r=(0.090, 0.088),
            upper_arm_r=0.052, elbow_r=0.045, forearm_r=0.042, wrist_r=0.034,
            thigh_r=(0.086, 0.092), knee_r=0.066, shin_r=0.058, ankle_r=0.045,
            neck_r=0.052,
        )

    return P

def build_static(variant, detail, envelope):
    """Authored joint-preserving coarse forms; no decimator or embedded rig."""
    from . import common
    from .waist_belts import FAR_BELT_SEGMENTS, MIDDLE_BELT_SEGMENTS, floating_band
    if detail not in ('middle','far'): raise ValueError('unknown tier')
    index=int(variant.removeprefix('pedestrian_'))
    if not 0<=index<16: raise ValueError('unknown variant')
    bpy.ops.object.select_all(action='SELECT');bpy.ops.object.delete(use_global=False)
    woman=index%2==0
    p=proportions(woman)
    girth=[.90,1.0,.95,1.08][index//4]
    root=common.pivot(variant)
    palette={'skin':CROWD_SKIN[index%4], 'shirt':CROWD_SHIRTS[index%8],
             'trousers':CROWD_TROUSERS[index//4], 'rubber':(.035,.039,.037),
             'accessory':(.85,.76,.57) if index%4==0 else CROWD_SHIRTS[index%8] if index%4==1 else ((.95,.56,.075) if index%3 else (.035,.32,.32)) if index%4==2 else (.60,.22,.085)}
    # Copper-haired identities keep their hair separate from dark footwear.
    hair='hair' if index%3==0 else 'rubber'
    if hair=='hair': palette['hair']=(.60,.22,.085)
    mats={}
    for key,color in palette.items():
        mat=bpy.data.materials.new('crowd_'+key);mat.diffuse_color=(*color,1);mat.use_nodes=True
        mat.node_tree.nodes['Principled BSDF'].inputs['Base Color'].default_value=(*color,1)
        mats[key]=mat
    def mesh(name,vertices,faces,material):
        data=bpy.data.meshes.new(name);data.from_pydata(vertices,[],faces);data.update()
        obj=bpy.data.objects.new(name,data);bpy.context.collection.objects.link(obj)
        obj.parent=root;data.materials.append(mats[material]);return obj
    def box(name,center,size,material):
        c=Vector(center);r=Vector(size)*.5
        vertices=[c+Vector((x*r.x,y*r.y,z*r.z)) for x,y,z in [(-1,-1,-1),(1,-1,-1),(1,1,-1),(-1,1,-1),(-1,-1,1),(1,-1,1),(1,1,1),(-1,1,1)]]
        return mesh(name,vertices,[(0,3,2,1),(4,5,6,7),(0,1,5,4),(1,2,6,5),(2,3,7,6),(3,0,4,7)],material)
    def limb(name,a,b,width,depth,material):
        a,b=Vector(a),Vector(b);obj=box(name,(a+b)*.5,(width,depth,(b-a).length),material)
        center=(a+b)*.5;rot=(b-a).to_track_quat('Z','Y').to_matrix()
        for v in obj.data.vertices:v.co=center+rot@(v.co-center)
        return obj
    # Shared player joints and lengths, with fewer cross-sections.
    pelvis,waist,chest=p['pelvis'],p['waist'],p['chest']
    for sign,side in [(-1,'Left'),(1,'Right')]:
        ax,az=p['ankle'];kx,kz=p['knee'];sx,sz=p['shoulder_x'],p['shoulder_z'];ex,ez=p['elbow'];wx,wz=p['wrist'];hx,hz=p['hand']
        box(side+' shoe',(sign*ax,.052,.039),(.124,.251,.078),'rubber')
        limb(side+' trouser leg',(sign*p['hip_x'],0,waist-.060),(sign*ax,0,.074),.145*girth,.175,'trousers')
        limb(side+' sleeve',(sign*(sx-.025),0,sz),(sign*ex,0,ez+.12),.108,.12,'shirt')
        limb(side+' forearm',(sign*ex,0,ez+.13),(sign*wx,0,wz),.07,.07,'skin')
        limb(side+' hand',(sign*wx,0,wz+.015),(sign*hx,.006,hz-.025),.064,.038,'skin')
    shirt = box('Shirt',(0,0,(pelvis+p['shoulder_z'])*.5),(.36*girth,.26,p['shoulder_z']-pelvis+.075),'shirt')
    # Tuck the lower half in so the carved silhouette still shows the air
    # around the belt when the crowd switches to its simplified meshes.
    for vertex in shirt.data.vertices[:4]:
        vertex.co.x *= .54
        vertex.co.y *= .54
        vertex.co.z = waist-.012
    trouser_top = waist-.055
    trouser_base = pelvis-.019
    box('Trouser waist',(0,0,(trouser_top+trouser_base)*.5),
        (.29*girth,.167,trouser_top-trouser_base),'trousers')
    sides = MIDDLE_BELT_SEGMENTS if detail == 'middle' else FAR_BELT_SEGMENTS
    points, faces = floating_band((0, .004, waist-.033),
        (.146*girth+.061, .147), .028, .010, sides)
    mesh('Floating leather belt',points,faces,'rubber')
    box('Neck',(0,0,p['neck_base']),(.085,.09,.15),'skin')
    # Octahedral bevel-like head in middle, box in far; both retain face projection.
    h=p['head_center'];rx,ry,rz=p['head_rx'],p['head_ry'],p['head_rz']
    if detail=='middle':
        vertices=[]
        for z,r in [(h-rz,.65),(h-rz*.35,1),(h+rz*.5,1),(h+rz,.6)]:
            for x,y in [(-1,-1),(1,-1),(1,1),(-1,1)]:vertices.append((x*rx*r,.012+y*ry*r,z))
        faces=[(3,2,1,0),(12,13,14,15)]+[(4*k+j,4*k+(j+1)%4,4*(k+1)+(j+1)%4,4*(k+1)+j) for k in range(3) for j in range(4)]
        mesh('Head',vertices,faces,'skin')
        box('Nose',(0,ry+.017,h-.018),(.035,.035,.045),'skin')
    else:box('Head',(0,.012,h),(rx*2,ry*2,rz*2),'skin')
    box('Hair',(0,-.008,h+rz*.62),(rx*2.06,ry*1.96,rz*.70),hair)
    # Inset the nape above the head's bottom plane; the two underside
    # polygons used to overlap at exactly the same height in both tiers.
    if woman:box('Bob back',(0,-ry*.75,h-rz*.05),(rx*2.14,.055,rz*1.7),hair)
    accessory=index%4
    if accessory==0:
        box('Sunhat brim',(0,0,h+rz*.55),(.43,.37,.032),'accessory')
        box('Sunhat crown',(0,-.005,h+rz*.80),(.21,.21,.085),'accessory')
    elif accessory==1:
        box('Cap crown',(0,0,h+rz*.6),(rx*2.2,ry*2.2,.10),'accessory')
        box('Cap bill',(0,.11,h+rz*.4),(.15,.17,.018),'accessory')
    elif accessory==2:
        box('Backpack',(0,-.14,chest-.1),(.21,.10,.29),'accessory')
        for sign in [-1,1]:box('Backpack strap',(sign*.075,-.065,chest+.015),(.028,.20,.035),'rubber')
    else:
        box('Hip satchel',(.17,-.015,pelvis+.02),(.115,.16,.19),'accessory')
        box('Satchel belt loop',(.145,-.01,pelvis+.13),(.035,.12,.12),'accessory')
    if index>=8 and detail=='middle':box('Sunglasses',(0,ry+.021,h+.025),(rx*1.85,.025,.03),'rubber')
    # Scale all tiers identically by character's authored stature, keeping feet at zero.
    factor=[.94,1,.99,.96][index%4]
    for obj in root.children:
        for v in obj.data.vertices:v.co*=factor
    connections=validate_connections(list(root.children))
    common.merge_static(root)
    return {'root':root,'parts':[o for o in root.children_recursive if o.type=='MESH'],'connections':connections}

def export_character(state, stem, detail, source, target):
    """Retain editable sources and measure the exact rigged/static export."""
    import json,struct
    from . import common
    root=state.get('rig',state.get('root'))
    if detail=='detailed':
        index=state['crowd_index']
        if index is not None: root.scale*= [.94,1,.99,.96][index%4]
        root.animation_data.action=None
        for _,track in state['clips'].values():track.mute=True
        for bone in root.pose.bones:
            bone.rotation_euler=(0,0,0);bone.location=(0,0,0)
        bpy.context.view_layer.update()
    data=common.measurements(root)
    data['source_triangles']=data['triangles']
    data['accessory_connections']=state['connections']
    data['motion']={'clips':['idle','walk','run','jump','wave'],'bones':18,'fps':state['FPS'],'wave_duration_s':36/24} if detail=='detailed' else {}
    data['identity']={'variant':stem,'skin_rgb':CROWD_SKIN[int(stem[-2:])%4], 'shirt_rgb':CROWD_SHIRTS[int(stem[-2:])%8], 'trousers_rgb':CROWD_TROUSERS[int(stem[-2:])//4]}
    data['pose_bounds_source_m']={}
    if detail=='detailed':
        obj=state['skinned_mesh']
        weights=[sum(g.weight for g in v.groups) for v in obj.data.vertices]
        data['weight_sum_error']=max(abs(w-1) for w in weights)
        assert data['weight_sum_error']<.00001
        for clip,frames in state['CLIP_FRAMES'].items():
            lows=[];highs=[];contacts=[]
            for frame in range(1,frames+1):
                state['activate_pose'](clip,frame)
                evaluated=obj.evaluated_get(bpy.context.evaluated_depsgraph_get());mesh=evaluated.to_mesh()
                points=[evaluated.matrix_world@v.co for v in mesh.vertices]
                lows.append([min(v[i] for v in points) for i in range(3)])
                highs.append([max(v[i] for v in points) for i in range(3)])
                if clip!='jump' or frame not in state['AIRBORNE']:
                    contacts.append(min(state['foot_height']('Left'),state['foot_height']('Right')))
                evaluated.to_mesh_clear()
            data['pose_bounds_source_m'][clip]={'min':[min(v[i] for v in lows) for i in range(3)],'max':[max(v[i] for v in highs) for i in range(3)],'stance_gap_m':max(abs(c) for c in contacts)}
            assert max(abs(c) for c in contacts)<.002,(stem,clip,contacts)
        root.animation_data.action=None
        for _,track in state['clips'].values():track.mute=False
    assert data['triangles']<= (13000 if detail=='detailed' else 3500 if detail=='middle' else 1500)
    assert data['materials']<= (12 if detail=='detailed' else 6)
    assert data['bounds_source_m'][0][2]>=-.002
    bpy.context.scene['provenance']='Original shared procedural character, GPL source; CC BY-NC-SA 4.0 art'
    bpy.context.scene['units']='meters; Blender +Y/+Z; glTF -Z/+Y; runtime /16 once'
    bpy.ops.wm.save_as_mainfile(filepath=str(source))
    if detail=='detailed':
        bpy.ops.object.select_all(action='DESELECT')
        for obj in [root]+list(root.children_recursive):obj.select_set(True)
        bpy.context.view_layer.objects.active=root
        bpy.ops.export_scene.gltf(filepath=str(target),export_format='GLB',use_selection=True,
            export_animations=True,export_animation_mode='NLA_TRACKS',export_merge_animation='NLA_TRACK',
            export_nla_strips=True,export_skins=True,export_yup=True,export_cameras=False,export_lights=False,export_apply=False)
        raw=target.read_bytes();size=struct.unpack_from('<I',raw,12)[0];doc=json.loads(raw[20:20+size])
        data['triangles']=sum(doc['accessors'][p['indices']]['count']//3 for m in doc['meshes'] for p in m['primitives'])
    else:data['triangles']=common.export(root,target)
    return data

def preserve_player_geometry(original_glb, generated_glb, original_master, generated_master):
    """Update the additive wave while retaining accepted player mesh/material bytes.

    Existing masters remain the authoritative player identities. The shared body
    builder still authors the clip, crowd bodies and fresh player construction.
    Repeated runs replace the existing wave buffers in place instead of growing
    an unused history. This also avoids Blender re-triangulating clipped hair.
    """
    import copy,json,struct,tempfile,shutil
    from pathlib import Path
    def read(path):
        raw=Path(path).read_bytes();size=struct.unpack_from('<I',raw,12)[0]
        return json.loads(raw[20:20+size]),bytearray(raw[28+size:])
    old,buf=read(original_glb);new,src=read(generated_glb)
    animation=copy.deepcopy(next(a for a in new['animations'] if a['name']=='wave'))
    prior=next((a for a in old['animations'] if a['name']=='wave'),None)
    mapped={}
    for si,sampler in enumerate(animation['samplers']):
        for key in ('input','output'):
            index=sampler[key]
            if index not in mapped:
                accessor=copy.deepcopy(new['accessors'][index])
                view=copy.deepcopy(new['bufferViews'][accessor['bufferView']])
                start=view.get('byteOffset',0);payload=src[start:start+view['byteLength']]
                if prior is not None:
                    old_index=prior['samplers'][si][key];oa=old['accessors'][old_index];ov=old['bufferViews'][oa['bufferView']]
                    if any(oa[k]!=accessor[k] for k in ('count','componentType','type')) or ov['byteLength']!=len(payload):
                        raise ValueError('wave topology changed; migrate its animation buffers explicitly')
                    offset=ov.get('byteOffset',0);buf[offset:offset+len(payload)]=payload
                    accessor['bufferView']=oa['bufferView'];old['accessors'][old_index]=accessor;mapped[index]=old_index
                else:
                    while len(buf)%4:buf.append(0)
                    view['byteOffset']=len(buf);view['buffer']=0;buf.extend(payload)
                    accessor['bufferView']=len(old['bufferViews']);old['bufferViews'].append(view)
                    mapped[index]=len(old['accessors']);old['accessors'].append(accessor)
            sampler[key]=mapped[index]
    for channel in animation['channels']:
        name=new['nodes'][channel['target']['node']]['name']
        matches=[i for i,n in enumerate(old['nodes']) if n.get('name')==name]
        if len(matches)!=1:raise ValueError('ambiguous animation node '+name)
        channel['target']['node']=matches[0]
    if prior is not None:old['animations'][old['animations'].index(prior)]=animation
    else:old['animations'].append(animation)
    old['buffers'][0]['byteLength']=len(buf)
    data=json.dumps(old,separators=(',',':')).encode();data+=b' '*((-len(data))%4);buf+=b'\0'*((-len(buf))%4)
    body=struct.pack('<II',len(data),0x4e4f534a)+data+struct.pack('<II',len(buf),0x004e4942)+buf
    Path(generated_glb).write_bytes(struct.pack('<III',0x46546c67,2,12+len(body))+body)
    with tempfile.TemporaryDirectory(prefix='scdd-player-wave-') as directory:
        candidate=Path(directory)/'generated.blend';shutil.copyfile(generated_master,candidate)
        bpy.ops.wm.open_mainfile(filepath=str(original_master))
        rig=next(o for o in bpy.context.scene.objects if o.type=='ARMATURE')
        for track in list(rig.animation_data.nla_tracks):
            if track.name=='wave':rig.animation_data.nla_tracks.remove(track)
        for action in list(bpy.data.actions):
            if action.name=='wave':bpy.data.actions.remove(action)
        with bpy.data.libraries.load(str(candidate),link=False) as (_,dest):dest.actions=['wave']
        action=dest.actions[0];track=rig.animation_data.nla_tracks.new();track.name='wave'
        strip=track.strips.new('wave',1,action);strip.action_frame_start=1;strip.action_frame_end=36;track.mute=True
        bpy.context.preferences.filepaths.save_version=0
        bpy.ops.wm.save_as_mainfile(filepath=str(generated_master))

def validate_connections(parts):
    """Named attachment graph measured before material batching loses part names."""
    from . import common
    pairs=[('Sunhat brim',('Bob crown','Hair crown','Hair')),
           ('Sunhat crown',('Sunhat brim',)),('Cap crown',('Bob crown','Hair crown','Hair')),
           ('Cap bill',('Cap crown',)),('Backpack',('Shirt',)),
           ('Backpack shoulder strap',('Backpack','Shirt')),('Backpack strap',('Backpack','Shirt')),
           ('Hip satchel',('Trousers','Waist cloth bridge','Right trouser leg')),
           ('Satchel belt loop',('Hip satchel','Trousers','Right trouser leg'))]
    result=[]
    for prefix,supports in pairs:
        for obj in parts:
            if not (obj.name==prefix or obj.name.startswith(prefix+'.')):continue
            low,high=common.bounds([obj]);candidates=[]
            for support in parts:
                if not any(support.name==name or support.name.startswith(name+'.') for name in supports):continue
                sl,sh=common.bounds([support])
                gap=math.sqrt(sum(max(0,low[i]-sh[i],sl[i]-high[i])**2 for i in range(3)))
                candidates.append((gap,support.name))
            if not candidates:raise ValueError('missing accessory support '+obj.name)
            gap,support=min(candidates)
            if gap>.005:raise ValueError('detached accessory '+obj.name+' '+str(gap))
            result.append({'part':obj.name,'support':support,'bounds_gap_m':gap,'part_bounds_source_m':[low,high]})
    return result
