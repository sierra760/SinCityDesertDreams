# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A view that is only explored can leave out the aerial pick bodies; the
## ordinary view keeps them, and the drawn city is the same either way.
extends "res://tests/exploration/async_test_case.gd"


func _city() -> City:
	var city := City.new()
	city.altitude.data.fill(4)
	city.stamp_building(64, 64, Buildings.RES_2X2_FIRST)
	city.stamp_building(70, 64, Buildings.COM_1X1_FIRST)
	return city


func _query_bodies(view: CityView3D) -> int:
	var count := 0
	for node: Node in view.world.find_children("*", "StaticBody3D", true, false):
		var body := node as StaticBody3D
		if body.collision_layer == CityView3D.TERRAIN_LAYER or body.collision_layer == CityBuildings3D.QUERY_LAYER:
			count += 1
	return count


func _meshes(view: CityView3D) -> int:
	return view.chunks.find_children("*", "MeshInstance3D", true, false).size() \
		+ view.buildings.find_children("*", "MeshInstance3D", true, false).size()


func test_pick_bodies_can_be_left_out() -> void:
	root.size = Vector2i(640, 400)
	var ordinary := CityView3D.new()
	root.add_child(ordinary)
	ordinary.bind_city(_city())
	ordinary.set_active(true)
	await process_frame
	await physics_frame
	check_gt(_query_bodies(ordinary), 0, "the ordinary view builds pick bodies")
	check_eq(ordinary.buildings.get_child(0).get_node_or_null("BuildingQuery") != null, true, "lots carry their query box")
	var drawn := _meshes(ordinary)
	ordinary.queue_free()
	await process_frame

	var explored := CityView3D.new()
	explored.pick_bodies = false
	root.add_child(explored)
	explored.bind_city(_city())
	explored.set_active(true)
	explored.set_center_cell(Vector2i(64, 64))
	await process_frame
	await physics_frame
	check_eq(_query_bodies(explored), 0, "no terrain or lot pick bodies")
	check_eq(_meshes(explored), drawn, "the same terrain and lot meshes are drawn")
	check_eq(explored.pick_cell(explored.project_cell(Vector2i(64, 64)), 1), CityView3D.INVALID_CELL, "picking finds nothing")
	explored.queue_free()
	await process_frame
