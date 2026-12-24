# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Spatial batching (the headset mode) draws exactly the same instances as the
## ordinary batches, in small chunks with a visibility range, stays equal to a
## fresh rebuild through edits, and switching it off returns the ordinary
## batches exactly.
extends "res://tests/exploration/async_test_case.gd"

## The mesh a batch's rows stand for; trees are rows of a grove, not nodes.
static func _source_mesh(batch: MultiMeshInstance3D, index: int = 0) -> Mesh:
	var source: Node3D = batch.get_meta("source_refs")[index].get_ref()
	return source.mesh if source is MeshInstance3D else batch.multimesh.mesh


static func _source_bias(batch: MultiMeshInstance3D) -> float:
	var source: Node3D = batch.get_meta("source_refs")[0].get_ref()
	return source.lod_bias if source is MeshInstance3D else 1.0


func _signature(batcher: Node3D) -> Array:
	var result: Array = []
	for batch: MultiMeshInstance3D in batcher.get_children():
		result.append([str(batch.get_meta("chunk")), String(batch.get_meta("domain")), batch.get_meta("source_ids"),
			batch.get_meta("uploaded_transforms"), batch.get_meta("source_regions"),
			_source_mesh(batch).get_instance_id(), batch.multimesh.custom_aabb, batch.visibility_range_end,
			batch.cast_shadow, batch.layers, batch.visible, batch.multimesh.instance_count])
	result.sort_custom(func(a: Array, b: Array) -> bool: return str(a) < str(b))
	return result


func _hidden(view: CityView3D) -> Array:
	var ids: Array = []
	for source_root: Node3D in [view.buildings, view.agriculture, view.networks]:
		for mesh: MeshInstance3D in source_root.find_children("*", "MeshInstance3D", true, false):
			if not mesh.visible: ids.append(mesh.get_instance_id())
	ids.sort()
	return ids


## Every drawn instance counted by [source mesh resource, world transform],
## from visible sources and from batch rows (each row stands for one hidden source).
func _drawn(view: CityView3D) -> Dictionary:
	var drawn: Dictionary = {}
	for source_root: Node3D in [view.buildings, view.agriculture, view.networks]:
		for mesh: MeshInstance3D in source_root.find_children("*", "MeshInstance3D", true, false):
			if mesh.is_visible_in_tree() and mesh.mesh != null:
				var key := [mesh.mesh.get_instance_id(), mesh.global_transform]
				drawn[key] = int(drawn.get(key, 0)) + 1
	var batcher := view.mesh_batches
	for batch: MultiMeshInstance3D in batcher.get_children():
		var rows: Array = batch.get_meta("uploaded_transforms")
		check_eq(rows.size(), batch.multimesh.instance_count, "one uploaded row per instance")
		for i: int in batch.multimesh.instance_count:
			var key := [_source_mesh(batch, i).get_instance_id(), batcher.global_transform * (rows[i] as Transform3D)]
			drawn[key] = int(drawn.get(key, 0)) + 1
	return drawn


static func _total(drawn: Dictionary) -> int:
	var total := 0
	for count: int in drawn.values(): total += count
	return total


func test_spatial_mode_draws_the_same_instances_and_switches_back_exactly() -> void:
	var loaded := Sc2Import.load("res://assets/cities/La Presa.sc2")
	check(loaded.ok, "La Presa imports")
	var city: City = loaded.city
	var view := CityView3D.new()
	root.add_child(view)
	view.bind_city(city)
	view.set_active(true)
	var ordinary_drawn := _drawn(view)
	var ordinary_batches: int = view.mesh_batches.get_child_count()
	check(ordinary_batches > 50, "the city has many ordinary batches")
	view.mesh_batches.set_spatial_mode(8, 104.0)
	check_eq(view.mesh_batches.spatial_chunk_size(), 8)
	var spatial_drawn := _drawn(view)
	check_eq(_total(spatial_drawn), _total(ordinary_drawn), "the same number of drawn instances")
	check(spatial_drawn == ordinary_drawn, "spatial batches draw exactly the ordinary instances")
	check(view.mesh_batches.get_child_count() > ordinary_batches, "smaller chunks make more, smaller batches")
	var in_range := true
	var spans_one_chunk := true
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children():
		in_range = in_range and batch.visibility_range_end == 104.0
		var chunk: Vector2i = batch.get_meta("chunk")
		for row: Transform3D in batch.get_meta("uploaded_transforms"):
			spans_one_chunk = spans_one_chunk and Vector2i(floori(row.origin.x / 8.0), floori(row.origin.z / 8.0)) == chunk
	check(in_range, "every spatial batch has the visibility range")
	check(spans_one_chunk, "each spatial batch holds one small chunk")
	# Through edits the spatial batches stay equal to a fresh spatial rebuild.
	var lots: Array[Vector2i] = []
	for y: int in City.HEIGHT:
		for x: int in City.WIDTH:
			if Buildings.is_zone_building(city.building.at(x, y)) and city.anchor_of(x, y) == Vector2i(x, y): lots.append(Vector2i(x, y))
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for step: int in 8:
		var lot: Vector2i = lots[rng.randi_range(0, lots.size() - 1)]
		city.clear_footprint(lot.x, lot.y)
		view.refresh()
	var incremental := _signature(view.mesh_batches)
	var incremental_hidden := _hidden(view)
	view.mesh_batches.rebuild([view.buildings, view.agriculture, view.networks])
	check(_signature(view.mesh_batches) == incremental, "incremental spatial batches equal a fresh spatial rebuild")
	check(_hidden(view) == incremental_hidden, "the same sources are hidden")
	# Off again: a fresh ordinary rebuild of the edited city.
	view.mesh_batches.set_spatial_mode(0)
	var off := _signature(view.mesh_batches)
	view.mesh_batches.rebuild([view.buildings, view.agriculture, view.networks])
	check(_signature(view.mesh_batches) == off, "switching off gives the ordinary batches")
	var none_ranged := true
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children(): none_ranged = none_ranged and batch.visibility_range_end == 0.0
	check(none_ranged, "ordinary batches have no visibility range")
	view.queue_free()
	await process_frame


func test_small_models_end_sooner_and_lods_follow_the_row_scale() -> void:
	var loaded := Sc2Import.load("res://assets/cities/La Presa.sc2")
	var view := CityView3D.new()
	root.add_child(view)
	view.bind_city(loaded.city)
	view.set_active(true)
	var ordinary_drawn := _drawn(view)
	view.mesh_batches.set_spatial_mode(8, 104.0, 80.0)
	check(_drawn(view) == ordinary_drawn, "the size factor changes ranges, not what is batched")
	var shorter := 0
	var bounded := true
	var scaled := true
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children():
		bounded = bounded and batch.visibility_range_end >= 12.0 and batch.visibility_range_end <= 104.0
		if batch.visibility_range_end < 104.0: shorter += 1
		var largest_scale := 0.0
		for row: Transform3D in batch.get_meta("uploaded_transforms"):
			var axes := row.basis.get_scale().abs()
			largest_scale = maxf(largest_scale, maxf(axes.x, maxf(axes.y, axes.z)))
		scaled = scaled and is_equal_approx(batch.lod_bias, maxf(0.001, _source_bias(batch) * largest_scale))
	check(shorter > 0, "small models have shorter ranges")
	check(bounded, "ranges stay between a chunk and a half and the full range")
	check(scaled, "each batch's LOD bias carries its largest row scale")
	view.mesh_batches.set_spatial_mode(0)
	var ordinary_bias := true
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children():
		var largest_scale := 0.0
		for row: Transform3D in batch.get_meta("uploaded_transforms"):
			var axes := row.basis.get_scale().abs()
			largest_scale = maxf(largest_scale, maxf(axes.x, maxf(axes.y, axes.z)))
		ordinary_bias = ordinary_bias and is_equal_approx(batch.lod_bias, maxf(0.001, _source_bias(batch) * minf(1.0, largest_scale * 4.0)))
	check(ordinary_bias, "ordinary batches carry their largest row scale too, held four times finer")
	view.queue_free()
	await process_frame


func test_switching_spatial_mode_on_and_off_restores_the_ordinary_batches() -> void:
	var loaded := Sc2Import.load("res://assets/cities/La Presa.sc2")
	var view := CityView3D.new()
	root.add_child(view)
	view.bind_city(loaded.city)
	view.set_active(true)
	var ordinary := _signature(view.mesh_batches)
	var ordinary_hidden := _hidden(view)
	var statistics: Dictionary = view.mesh_batches.statistics.duplicate()
	view.mesh_batches.set_spatial_mode(8, 104.0)
	view.mesh_batches.set_spatial_mode(0)
	check(_signature(view.mesh_batches) == ordinary, "the ordinary batches return exactly")
	check(_hidden(view) == ordinary_hidden, "the same sources are hidden")
	check_eq(view.mesh_batches.statistics, statistics)
	view.queue_free()
	await process_frame


func test_street_lamps_draw_the_same_lamps_per_chunk() -> void:
	var lamps := CityStreetLamps3D.new()
	root.add_child(lamps)
	var records: Array[Dictionary] = []
	for i: int in 40:
		var kind := "street_lamp" if i % 5 != 0 else "street_lamp_double"
		var scale := Basis.IDENTITY.scaled(Vector3.ONE / 16.0)
		records.append({"kind": kind, "transform": Transform3D(scale, Vector3(3.5 + i * 2.25, 4.0, 10.5 + (i % 7) * 3.0))})
	lamps._publish(records)
	var ordinary: Array = []
	for record: Dictionary in records: ordinary.append([String(record.kind), record.transform])
	ordinary.sort_custom(func(a: Array, b: Array) -> bool: return str(a) < str(b))
	var counts := 0
	for kind: String in lamps._batches: counts += (lamps._batches[kind] as MultiMeshInstance3D).multimesh.instance_count
	check_eq(counts, 40, "every lamp is drawn by the city-wide batches")
	lamps.set_spatial_mode(8, 32.0)
	check_eq(_lamp_rows(lamps), ordinary, "per-chunk batches draw exactly the same lamps")
	var ranged := true
	var hidden := true
	for kind: String in lamps._batches: hidden = hidden and not (lamps._batches[kind] as MultiMeshInstance3D).visible
	for node: Node in lamps.get_node("LampChunks").get_children():
		ranged = ranged and (node as MultiMeshInstance3D).visibility_range_end == 32.0 and is_equal_approx((node as MultiMeshInstance3D).lod_bias, 1.0 / 16.0)
	check(hidden, "the city-wide batches are hidden meanwhile")
	check(ranged, "each chunk ends at the range and picks LODs at the lamps' scale")
	lamps._publish(records)
	check_eq(_lamp_rows(lamps), ordinary, "republishing keeps the chunks in step")
	lamps.set_spatial_mode(0)
	var shown := true
	for kind: String in lamps._batches: shown = shown and (lamps._batches[kind] as MultiMeshInstance3D).visible
	check(shown, "off, the city-wide batches draw them again")
	check(lamps.get_node_or_null("LampChunks") == null, "no chunks are left")
	lamps.free()


## [kind, transform] of every per-chunk lamp row, sorted.
func _lamp_rows(lamps: CityStreetLamps3D) -> Array:
	var rows: Array = []
	var chunks: Node = lamps.get_node_or_null("LampChunks")
	if chunks == null: return rows
	for node: Node in chunks.get_children():
		var instance := node as MultiMeshInstance3D
		var kind: String = instance.get_meta("kind")
		check_eq(instance.multimesh.instance_count, (instance.get_meta("rows") as Array).size())
		for row: Transform3D in instance.get_meta("rows"):
			check(Vector2i(floori(row.origin.x / 8.0), floori(row.origin.z / 8.0)) == instance.get_meta("chunk"), "lamp in its chunk")
			rows.append([kind, row])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return str(a) < str(b))
	return rows
