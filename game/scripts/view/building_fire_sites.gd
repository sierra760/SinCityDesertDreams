# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends RefCounted

## Probe the same authored exterior shells used by Explore. One profile per
## model is enough, and a courtyard or setback never inherits the tallest roof.
static func sample(model: Node3D, span: Vector2i, height: float) -> PackedVector3Array:
	var shells: Array[Dictionary] = []
	if model != null and model.get_child_count() > 0:
		# The first child is the imported model, before supports and other props.
		for collider: CollisionShape3D in model.get_child(0).find_children("*", "CollisionShape3D", true, false):
			if not collider.shape is ConcavePolygonShape3D: continue
			var faces := (collider.shape as ConcavePolygonShape3D).get_faces()
			if faces.is_empty(): continue
			var pose := collider.transform
			var parent := collider.get_parent_node_3d()
			while parent != model:
				pose = parent.transform * pose
				parent = parent.get_parent_node_3d()
			var bounds := AABB(pose * faces[0], Vector3.ZERO)
			for i: int in faces.size():
				faces[i] = pose * faces[i]
				bounds = bounds.expand(faces[i])
			shells.append({"faces": faces, "bounds": bounds.grow(0.001)})
	if shells.is_empty(): return _box_sites(span, height)

	var sites := PackedVector3Array()
	var reach := float(maxi(span.x, span.y)) + 1.0
	for row: int in 2:
		for column: int in 2:
			var x := ((column + 0.55) * 0.5 - 0.5) * span.x * 0.78
			var z := ((row + 0.42) * 0.5 - 0.5) * span.y * 0.78
			_add_site(sites, _hit(shells, Vector3(x, height + 1.0, z), Vector3(x, 0.04, z)))
	# Also sample the middle of a tall, narrow tower above its wider podium.
	if height > 2.0 or sites.is_empty():
		_add_site(sites, _hit(shells, Vector3.UP * (height + 1.0), Vector3.UP * 0.04))
	var bands := clampi(ceili(height / 2.2), 1, 3)
	for band: int in bands:
		for side: int in 4:
			var angle := side * PI / 2.0
			var outward := Vector3(roundf(cos(angle)), 0.0, roundf(sin(angle)))
			var along := outward.cross(Vector3.UP)
			var offset := (0.11 if (side + band) % 2 == 0 else -0.16) * reach / (band + 1)
			var y := height * (band + 0.45 + 0.08 * side) / (bands + 0.3)
			var across := Vector3.UP * y
			var target := across + along * offset
			var point := _hit(shells, target + outward * reach, target - outward * reach)
			if not point.is_finite():
				point = _hit(shells, across + outward * reach, across - outward * reach)
			_add_site(sites, point + outward * 0.018)
			# Wide, low lots need more than one place to burn on each side.
			# Probe staggered spots around the rim of stadiums and similar lots.
			if bands == 1 and mini(span.x, span.y) >= 3:
				var rim := across - along * offset * 1.75 + Vector3.UP * height * 0.12
				_add_site(sites, _hit(shells, rim + outward * reach, rim - outward * reach) + outward * 0.018)
	return _box_sites(span, height) if sites.is_empty() else sites


static func _hit(shells: Array[Dictionary], from: Vector3, to: Vector3) -> Vector3:
	var nearest := Vector3.INF
	var distance := from.distance_squared_to(to)
	for shell: Dictionary in shells:
		if (shell.bounds as AABB).intersects_segment(from, to) == null: continue
		var faces: PackedVector3Array = shell.faces
		for i: int in range(0, faces.size(), 3):
			var hit: Variant = Geometry3D.segment_intersects_triangle(from, to, faces[i], faces[i + 1], faces[i + 2])
			if hit == null: continue
			var point: Vector3 = hit
			var next_distance := from.distance_squared_to(point)
			if next_distance >= distance: continue
			nearest = point
			distance = next_distance
	return nearest


static func _add_site(sites: PackedVector3Array, point: Vector3) -> void:
	if not point.is_finite(): return
	for other: Vector3 in sites:
		if other.distance_squared_to(point) < 0.12 * 0.12: return
	sites.append(point)


## A box is also the city renderer's proxy for a missing building model.
static func _box_sites(span: Vector2i, height: float) -> PackedVector3Array:
	var x := span.x * 0.41
	var z := span.y * 0.41
	var sites := PackedVector3Array([Vector3(0, height, 0),
		Vector3(x, height * 0.42, z * 0.31), Vector3(-x, height * 0.55, -z * 0.42),
		Vector3(-x * 0.33, height * 0.36, z), Vector3(x * 0.51, height * 0.47, -z)])
	if height > 2.0:
		sites.append_array(PackedVector3Array([Vector3(-x, height * 0.21, z * 0.4), Vector3(x, height * 0.78, -z * 0.44),
			Vector3(x * 0.52, height * 0.18, z), Vector3(-x * 0.45, height * 0.75, -z)]))
	return sites
