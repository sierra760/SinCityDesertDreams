# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Building models carry occluder boxes that lie inside the model, placed with
## the model's own transform beside it (so its meshes stay batchable); a model
## whose file changed since the boxes were made gets none.
extends "res://tests/test_case.gd"

const CATALOG := "res://assets/desert-dreams-3d/catalog.json"
const LIST := "res://assets/desert-dreams-3d/occluders.json"


func _catalog() -> CityModelCatalog:
	var catalog := CityModelCatalog.new()
	catalog.compiled_cache_enabled = false
	check_eq(catalog.load_manifest(CATALOG), OK)
	return catalog


## The drawn bounds of a lot in its own space.
func _mesh_bounds(lot: Node3D) -> AABB:
	var bounds := AABB()
	var first := true
	for node: Node in lot.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh.mesh == null: continue
		var box := lot.global_transform.affine_inverse() * mesh.global_transform * mesh.get_aabb()
		bounds = box if first else bounds.merge(box)
		first = false
	return bounds


func _corners(box: AABB) -> Array[Vector3]:
	var result: Array[Vector3] = []
	for i: int in 8: result.append(box.get_endpoint(i))
	return result


func test_boxes_sit_inside_their_models_and_follow_the_model_transform() -> void:
	var catalog := _catalog()
	check_gt(catalog.occluder_boxes.size(), 100, "most building models have boxes")
	var checked := 0
	for code: int in catalog.occluder_boxes:
		var lot := catalog.instantiate_model(code)
		if lot == null: continue
		root.add_child(lot)
		var bounds := _mesh_bounds(lot).grow(0.001)
		var added := catalog.add_occluders(code, lot)
		check_eq(added, (catalog.occluder_boxes[code] as Array).size(), "model %d" % code)
		for occluder: OccluderInstance3D in lot.find_children("*", "OccluderInstance3D", false, false):
			check(occluder.get_parent() == lot, "boxes sit beside the model, not inside its meshes")
			var shape := occluder.occluder as BoxOccluder3D
			var local := occluder.transform * AABB(-shape.size * 0.5, shape.size)
			for corner: Vector3 in _corners(local):
				check(bounds.has_point(corner), "model %d box corner %s inside %s" % [code, corner, bounds])
		checked += 1
		lot.free()
	check_gt(checked, 100)


func test_a_changed_model_has_no_boxes() -> void:
	var catalog := _catalog()
	var code: int = catalog.occluder_boxes.keys()[0]
	catalog.entries[code]["glb_sha256"] = "0".repeat(64)
	catalog.occluder_boxes.clear()
	catalog._load_occluders(LIST)
	check(not catalog.occluder_boxes.has(code), "a stale entry is not used")
	check_gt(catalog.occluder_boxes.size(), 100, "the other models keep theirs")
	var lot := catalog.instantiate_model(code)
	check_eq(catalog.add_occluders(code, lot), 0)
	lot.free()


func test_lots_follow_the_setting() -> void:
	var catalog := _catalog()
	var city := flat_city()
	var code: int = Buildings.RES_1X1_FIRST
	for candidate: int in range(Buildings.RES_1X1_FIRST, Buildings.RES_1X1_FIRST + 8):
		if catalog.occluder_boxes.has(candidate):
			code = candidate
			break
	check(catalog.occluder_boxes.has(code), "a house model has boxes")
	city.stamp_building(20, 20, code)
	var buildings := CityBuildings3D.new()
	root.add_child(buildings)
	buildings.rebuild(city, catalog)
	check_eq(buildings.find_children("*", "OccluderInstance3D", true, false).size(), 0, "off by default")
	check_gt(buildings.set_occluders(true, catalog), 0)
	var count := buildings.find_children("*", "OccluderInstance3D", true, false).size()
	check_gt(count, 0, "existing lots get their boxes")
	city.stamp_building(30, 20, code)
	buildings.rebuild(city, catalog)
	check_gt(buildings.find_children("*", "OccluderInstance3D", true, false).size(), count, "a new lot gets its boxes too")
	buildings.set_occluders(false, null)
	check_eq(buildings.find_children("*", "OccluderInstance3D", true, false).size(), 0, "off takes them all away")
	buildings.free()


func test_every_export_carries_the_list() -> void:
	var presets := ConfigFile.new()
	check_eq(presets.load("res://export_presets.cfg"), OK)
	var count := 0
	for section: String in presets.get_sections():
		if not section.ends_with(".options") and presets.has_section_key(section, "include_filter"):
			count += 1
			check(String(presets.get_value(section, "include_filter")).contains("assets/desert-dreams-3d/occluders.json"), section)
	check_gt(count, 0)
