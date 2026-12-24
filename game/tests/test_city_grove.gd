# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Trees are rows of one grove node per region or lot: a wooded map stays
## small in memory, every tree is still drawn exactly once, and walkers and
## cars still meet every trunk, near the start of Explore and far from it.
extends "res://tests/exploration/vehicle_selection_case.gd"

const Z := VegetationZones.Zone
const NEAR := Vector2i(26, 23)
const FAR := Vector2i(104, 97)
const LATER := Vector2i(30, 26)


static func _wooded(zone: int, density: int = 0) -> City:
	var city := flat_city()
	for x: int in range(18, 34): city.building.put(x, 20, NetworkShapes.shape_id(NetworkShapes.Family.ROAD, 10))
	for cell: Vector2i in [NEAR, FAR]: city.building.putv(cell, Buildings.TREES_1 + density)
	city.vegetation = VegetationZones.make([zone == Z.PALM, zone == Z.PINYON_JUNIPER, zone == Z.PINE], [8, 16])
	return city


## World position, radius and height of every layer-4 cylinder over `cell`.
static func _trunks(node: Node, cell: Vector2i, out: Array = []) -> Array:
	if node is StaticBody3D and node.collision_layer == CityModelCatalog.SHELL_LAYER:
		for owner_id: int in node.get_shape_owners():
			var shape := node.shape_owner_get_shape(owner_id, 0) as CylinderShape3D
			if shape == null: continue
			var at: Vector3 = (node.global_transform * node.shape_owner_get_transform(owner_id)).origin
			if Vector2i(floori(at.x), floori(at.z)) == cell: out.append([at, shape.radius, shape.height])
	for child: Node in node.get_children(): _trunks(child, cell, out)
	return out


static func _nodes(node: Node) -> int:
	var total := 1
	for child: Node in node.get_children(): total += _nodes(child)
	return total


## Steps an actor along +X at a trunk; the closest its centre came to the
## trunk's axis, and where it ended.
class Approach extends Node:
	signal completed
	var actor: CharacterBody3D
	var trunk: Vector3
	var closest := INF
	var ticks := 0
	func _physics_process(delta: float) -> void:
		var frame := ExploreInputFrame.idle()
		frame.move.y = -1.0
		actor.step(frame, -PI * 0.5, delta)
		closest = minf(closest, Vector2(actor.global_position.x - trunk.x, actor.global_position.z - trunk.z).length())
		ticks += 1
		if ticks >= 90:
			set_physics_process(false)
			completed.emit()


func test_walkers_and_cars_meet_every_trunk() -> void:
	for zone: int in [Z.PALM, Z.PINYON_JUNIPER, Z.PINE]:
		var city := _wooded(zone)
		if not await _setup(city): return
		view.sample_chunks = []
		for y: int in range(0, City.HEIGHT, 16):
			for x: int in range(0, City.WIDTH, 16): view.sample_chunks.append(CityGeometry3D.build_chunk(city, Rect2i(x, y, 16, 16)))
		# Trees planted while Explore runs count too.
		city.building.putv(LATER, Buildings.TREES_1)
		view._geometry_revision += 1
		view.networks.rebuild(city)
		view.sample_networks = view.networks.physical_data()
		session.traversal.rebuild(city, view.sample_chunks, view.sample_networks, view._geometry_revision)
		await physics_frame
		var car := session.car as ExploreCar
		for cell: Vector2i in [NEAR, FAR, LATER]:
			var trunks := _trunks(view.networks, cell)
			check_gt(trunks.size(), 0, "zone %d has trunks at %s" % [zone, cell])
			var at: Vector3 = trunks[0][0]
			var radius: float = trunks[0][1]
			check(await _blocked(session.pedestrian, at, radius, 0.3), "zone %d: a walker cannot pass through the trunk at %s" % [zone, at])
			check(await _blocked(car, at, radius, 0.6), "zone %d: nor can a car, at %s" % [zone, at])
		await after_each()


## The actor reached the trunk and its centre never came inside it.
func _blocked(actor: CharacterBody3D, at: Vector3, radius: float, behind: float) -> bool:
	var ground := CityGeometry3D.surface_height(view.city, Vector2i(floori(at.x), floori(at.z)))
	var pose := Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(at.x - behind, ground + 0.003, at.z))
	if actor is ExplorePedestrian: actor.place(pose)
	else: actor.apply_safe_pose(pose)
	await physics_frame
	var run := Approach.new()
	run.actor = actor
	run.trunk = at
	root.add_child(run)
	await run.completed
	var closest := run.closest
	run.queue_free()
	return closest >= radius and closest < behind * 0.75


func test_flight_ceiling_clears_the_tallest_tree() -> void:
	if not await _setup(_wooded(Z.PINE, 6)): return
	var top := 0.0
	for entry: Array in _trunks(view.networks, FAR): top = maxf(top, entry[0].y + entry[2] * 0.5)
	check_gt(top, 0.0)
	check(session.traversal.max_flight_y() >= top + 8.0 - 0.001, "aircraft can rise over the trees")


## A map thick with trees used to hold five nodes and a body for each.
func test_a_wooded_map_stays_small() -> void:
	var city := flat_city()
	city.vegetation = VegetationZones.make([true, false, false], [8, 16])
	for y: int in 48:
		for x: int in 48: city.building.put(x, y, Buildings.TREES_1 + 6)
	city.stamp_building(60, 60, 150)
	var memory := OS.get_static_memory_usage()
	view = SnapshotView.new()
	root.add_child(view)
	view.bind_city(city)
	view.set_active(true)
	await process_frame
	var trees := 48 * 48 * 9
	check(_nodes(view.networks) < trees / 20, "%d nodes hold %d trees" % [_nodes(view.networks), trees])
	check((OS.get_static_memory_usage() - memory) / trees < 4000, "each tree costs a few hundred bytes, not many thousands")
	check(view.mesh_batches.statistics.batched_instances >= trees * 2, "every trunk and crown is batched")
	check_eq(_trunks(view.networks, Vector2i(40, 41)).size(), 9, "each tree keeps its own trunk")
	await process_frame
	check_eq(_own(view.networks) + _own(view.buildings), 0, "nothing is drawn twice")
	view.mesh_batches.clear()
	await process_frame
	check_eq(_own(view.networks), trees * 2, "without batches the groves draw every tree themselves")
	view.refresh(true)
	await process_frame
	check_eq(_own(view.networks) + _own(view.buildings), 0, "and stop once batched again")


static func _own(node: Node) -> int:
	var total := 0
	if node is MultiMeshInstance3D and not node.is_queued_for_deletion(): total += node.multimesh.instance_count
	for child: Node in node.get_children(): total += _own(child)
	return total
