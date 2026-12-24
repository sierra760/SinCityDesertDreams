# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A batch is drawn from one node at scale 1 while its rows carry the models'
## own scale (lots are authored in metres and drawn at 1/16). The engine picks
## a mesh's level of detail from the node's scale, so an uncorrected batch is
## treated as sixteen times larger than it is and stays at full detail at every
## distance and zoom. Each batch therefore carries its largest row scale in its
## LOD bias; ordinary batches are then held ORDINARY_DETAIL times finer than a
## lone model of that size, because their trim is what textures the overview.
extends "res://tests/exploration/async_test_case.gd"

const Batcher := preload("res://scripts/view/city_mesh_batcher_3d.gd")

static func _largest(basis: Basis) -> float:
	var axes := basis.get_scale().abs()
	return maxf(axes.x, maxf(axes.y, axes.z))


func test_ordinary_batches_pick_detail_like_a_lone_model() -> void:
	var loaded := Sc2Import.load("res://assets/cities/La Presa.sc2")
	check(loaded.ok, "La Presa imports")
	var view := CityView3D.new()
	root.add_child(view)
	view.bind_city(loaded.city)
	view.set_active(true)
	check_eq(view.mesh_batches.spatial_chunk_size(), 0, "the ordinary layout")
	var batches := 0
	var scaled := 0
	var matching := true
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children():
		batches += 1
		var largest := 0.0
		var source_bias := 1.0
		for index: int in batch.multimesh.instance_count:
			var source: Node3D = batch.get_meta("source_refs")[index].get_ref()
			# Trees are rows of a grove rather than nodes of their own.
			largest = maxf(largest, _largest(source.global_basis if source is MeshInstance3D else batch.get_meta("uploaded_transforms")[index].basis))
			source_bias = source.lod_bias if source is MeshInstance3D else 1.0
		if largest < 0.99: scaled += 1
		# What the engine multiplies a surface's detail error by.
		var batch_factor := _largest(batch.global_basis) * batch.lod_bias
		matching = matching and is_equal_approx(batch_factor, maxf(0.001, source_bias * minf(1.0, largest * Batcher.ORDINARY_DETAIL)))
	check(batches > 50, "the city has many batches")
	check(scaled > 20, "most batches hold models drawn below their authored size")
	check(batches - scaled > 5, "and some hold models at their authored size, which keep their level")
	check(matching, "every batch's detail scale follows its largest member")
	# Through edits and a fresh rebuild the bias follows the members.
	var city: City = loaded.city
	for y: int in City.HEIGHT:
		for x: int in City.WIDTH:
			if Buildings.is_zone_building(city.building.at(x, y)) and city.anchor_of(x, y) == Vector2i(x, y) and (x + y) % 11 == 0:
				city.clear_footprint(x, y)
	view.refresh()
	var after_edit := true
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children():
		var largest := 0.0
		var source_bias := 1.0
		for index: int in batch.multimesh.instance_count:
			var source: Node3D = batch.get_meta("source_refs")[index].get_ref()
			# Trees are rows of a grove rather than nodes of their own.
			largest = maxf(largest, _largest(source.global_basis if source is MeshInstance3D else batch.get_meta("uploaded_transforms")[index].basis))
			source_bias = source.lod_bias if source is MeshInstance3D else 1.0
		after_edit = after_edit and is_equal_approx(batch.lod_bias, maxf(0.001, source_bias * minf(1.0, largest * Batcher.ORDINARY_DETAIL)))
	check(after_edit, "edited batches keep the correct detail scale")
	view.queue_free()
	await process_frame
