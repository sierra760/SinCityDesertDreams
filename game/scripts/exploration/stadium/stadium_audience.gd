# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Batched seated figures use the authored stadium's oval terraces, leaving
## its circulation ring, stairs and low entrance tunnels clear.
extends Node3D

const SECTIONS := 64
const OVAL_DEPTH := 0.88
const SHIRTS := ["526b87", "bd654e", "dab56f", "788a59", "ede2c8", "7b5576", "557f7a", "944f4a"]
const SKIN := ["e1b493", "a26f55", "cb9c72", "815943"]
static var _figures: Array[ArrayMesh] = []
static var _cheering_figures: Dictionary = {}
var _cheering_sections: Dictionary = {}
var _reaction: Tween


func build(stadium_pose: Transform3D, anchor: Vector2i) -> void:
	top_level = true
	global_transform = stadium_pose
	var rng := RandomNumberGenerator.new()
	rng.seed = (anchor.x + 1) * 16777619 + anchor.y
	var seats: Array[Array] = []
	for shirt in SHIRTS: seats.append([])
	for row in [0, 1, 2, 3, 5, 6, 7, 8]:
		var radius: float = 18.0 + row * 1.2 + 0.70
		var seat_top: float = 0.30 + (row + 1) * 0.90 + 0.22
		for section in SECTIONS:
			var tunnel := section % 16 in [0, 15]
			if (tunnel and row < 5) or (section % 8 == 0 and not tunnel): continue
			for slot in [0.27, 0.73]:
				if rng.randf() > 0.47: continue
				var angle: float = TAU * (section + slot) / SECTIONS
				var point := Vector3(radius * cos(angle), seat_top, -OVAL_DEPTH * radius * sin(angle))
				var facing := Basis.looking_at(Vector3(-point.x, 0, -point.z))
				facing = facing.rotated(Vector3.UP, rng.randf_range(-0.16, 0.16))
				seats[rng.randi_range(0, SHIRTS.size() - 1)].append(Transform3D(facing, point))
	if _figures.is_empty():
		var surface_material := StandardMaterial3D.new()
		surface_material.vertex_color_use_as_albedo = true
		surface_material.vertex_color_is_srgb = true
		surface_material.roughness = 0.95
		for index in SHIRTS.size():
			var shirt := Color(SHIRTS[index])
			var skin := Color(SKIN[index % SKIN.size()])
			_figures.append(_make_figure(shirt, skin, surface_material))
			if index in [1, 4]: _cheering_figures[index] = _make_figure(shirt, skin, surface_material, true)
	for index in seats.size():
		if seats[index].is_empty(): continue
		var instances := MultiMesh.new()
		instances.transform_format = MultiMesh.TRANSFORM_3D
		instances.mesh = _figures[index]
		instances.instance_count = seats[index].size()
		for seat in seats[index].size():
			instances.set_instance_transform(seat, seats[index][seat])
		var section := MultiMeshInstance3D.new()
		section.multimesh = instances
		section.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		section.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		add_child(section)
		if _cheering_figures.has(index): _cheering_sections[section] = index


func cheer() -> void:
	if is_instance_valid(_reaction): _reaction.kill()
	for section: MultiMeshInstance3D in _cheering_sections:
		section.multimesh.mesh = _cheering_figures[_cheering_sections[section]]
	_reaction = create_tween()
	_reaction.tween_interval(0.85)
	_reaction.tween_callback(_hands_down)


func _hands_down() -> void:
	for section: MultiMeshInstance3D in _cheering_sections:
		section.multimesh.mesh = _figures[_cheering_sections[section]]


static func _make_figure(shirt: Color, skin: Color, material: Material, cheering := false) -> ArrayMesh:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(material)
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var sphere := SphereMesh.new()
	sphere.radius = 0.5
	sphere.height = 1.0
	sphere.radial_segments = 8
	sphere.rings = 3
	var trousers := Color("#39414a").lerp(shirt.darkened(0.62), 0.3)
	_part(surface, sphere, Vector3(0, 0.35, -0.06), Vector3(0.44, 0.58, 0.30), shirt)
	_part(surface, sphere, Vector3(0, 0.70, -0.11), Vector3(0.23, 0.27, 0.22), skin)
	for side: float in [-1.0, 1.0]:
		_part(surface, box, Vector3(side * 0.105, 0.10, -0.19), Vector3(0.18, 0.20, 0.43), trousers)
		_part(surface, box, Vector3(side * 0.105, -0.11, -0.38), Vector3(0.16, 0.40, 0.17), trousers)
		_part(surface, box, Vector3(side * 0.105, -0.29, -0.44), Vector3(0.17, 0.11, 0.27), Color("#2e302d"))
		if cheering:
			_part(surface, box, Vector3(side * 0.24, 0.63, -0.10), Vector3(0.13, 0.37, 0.15), shirt)
			_part(surface, box, Vector3(side * 0.24, 0.86, -0.10), Vector3(0.10, 0.13, 0.11), skin)
		else:
			_part(surface, box, Vector3(side * 0.20, 0.23, -0.20), Vector3(0.12, 0.15, 0.26), shirt)
			_part(surface, box, Vector3(side * 0.15, 0.20, -0.34), Vector3(0.10, 0.10, 0.13), skin)
	surface.index()
	return surface.commit()


static func _part(surface: SurfaceTool, mesh: Mesh, origin: Vector3, extent: Vector3, color: Color) -> void:
	var arrays := mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	for index: int in arrays[Mesh.ARRAY_INDEX]:
		surface.set_color(color)
		surface.set_normal((normals[index] / extent).normalized())
		surface.add_vertex(vertices[index] * extent + origin)
