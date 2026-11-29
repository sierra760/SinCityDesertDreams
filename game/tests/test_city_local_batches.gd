# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The finer batch layout draws exactly the rows the ordinary batches draw, in
## 16-tile chunks with the same meshes, materials and render state. Each
## region is drawn by one layout or the other, never both and never neither;
## the finer one only while every part of the region is current, and it
## follows every change to the batches within the same call.
extends "res://tests/exploration/async_test_case.gd"

static func _state(batch: MultiMeshInstance3D) -> Array:
	return [batch.multimesh.mesh.get_instance_id(), batch.material_override, batch.material_overlay, batch.cast_shadow,
		batch.layers, batch.lod_bias, batch.ignore_occlusion_culling, batch.extra_cull_margin, String(batch.get_meta("domain", &""))]


## Every row of the ordinary batches as [render state, transform, hidden],
## counted: all of them, or only those of batches now on screen.
func _ordinary_rows(view: CityView3D, only_visible: bool) -> Dictionary:
	var drawn: Dictionary = {}
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children():
		if only_visible and not batch.is_visible_in_tree(): continue
		var rows: Array = batch.get_meta("uploaded_transforms")
		var references: Array = batch.get_meta("source_refs")
		check_eq(rows.size(), batch.multimesh.instance_count, "one uploaded row per instance")
		for i: int in rows.size():
			var hidden := bool((references[i].get_ref() as Node).get_meta("batch_suppressed", false))
			var key := [_state(batch), rows[i], hidden]
			drawn[key] = int(drawn.get(key, 0)) + 1
	return drawn


## The rows the finer layout's parts on screen draw: each part names its batch
## and the rows of that batch it draws; a shared part draws them all.
func _local_rows(view: CityView3D, into: Dictionary) -> int:
	var parts := 0
	for node: Node in view.local_batches.find_children("*", "MultiMeshInstance3D", true, false):
		var part := node as MultiMeshInstance3D
		var batch := instance_from_id(int(part.get_meta("source_batch"))) as MultiMeshInstance3D
		check(is_instance_valid(batch) and batch.get_parent() == view.mesh_batches, "every part draws a live batch")
		if not is_instance_valid(batch) or not part.is_visible_in_tree(): continue
		parts += 1
		var rows: Array = batch.get_meta("uploaded_transforms")
		var references: Array = batch.get_meta("source_refs")
		var members: PackedInt32Array
		var shared := part.has_meta("shared")
		if shared:
			check(part.multimesh == batch.multimesh, "a shared part draws the batch's own rows")
			for i: int in rows.size(): members.append(i)
		else:
			members = part.get_meta("rows")
			check_eq(part.multimesh.instance_count, members.size(), "one row per member")
			check(part.multimesh.mesh == batch.multimesh.mesh, "the batch's mesh")
			var bounds := part.multimesh.custom_aabb
			var mesh_bounds := part.multimesh.mesh.get_aabb()
			var chunk: Vector2i = part.get_meta("chunk")
			for i: int in members:
				var row: Transform3D = rows[i]
				check(bounds.grow(0.001).encloses(row * mesh_bounds), "a part's bounds hold its rows")
				check_eq(Vector2i(floori(row.origin.x / CityLocalBatches3D.CHUNK), floori(row.origin.z / CityLocalBatches3D.CHUNK)), chunk, "a part holds one 16-tile chunk")
		check(not batch.is_visible_in_tree(), "a batch and its parts are never both on screen")
		check(view.local_batches.is_region_shown(batch.get_meta("chunk")), "a visible part belongs to a region drawn here")
		var hidden_rows: PackedInt32Array = part.get_meta("hidden_rows", PackedInt32Array())
		for j: int in members.size():
			var i := members[j]
			var hidden := bool((references[i].get_ref() as Node).get_meta("batch_suppressed", false))
			if not shared: check_eq(hidden_rows.has(j), hidden, "a hidden row is uploaded at zero size")
			var key := [_state(part), rows[i], hidden]
			into[key] = int(into.get(key, 0)) + 1
	return parts


## Every batched row is drawn exactly once, by a batch or by a part.
## Returns the number of parts on screen.
func _check_drawn(view: CityView3D, label: String) -> int:
	var all := _ordinary_rows(view, false)
	check(not all.is_empty(), label + ": the city has batched rows")
	var drawn := _ordinary_rows(view, true)
	var parts := _local_rows(view, drawn)
	check(drawn == all, label + ": every batched row is drawn exactly once")
	return parts


func _view() -> CityView3D:
	var loaded := Sc2Import.load("res://assets/cities/La Presa.sc2")
	check(loaded.ok, "La Presa imports")
	var view := CityView3D.new()
	root.add_child(view)
	view.bind_city(loaded.city)
	view.set_active(true)
	view.viewport.size = Vector2i(1600, 1000)
	return view


func _lots(city: City) -> Array[Vector2i]:
	var lots: Array[Vector2i] = []
	for y: int in City.HEIGHT:
		for x: int in City.WIDTH:
			if Buildings.is_zone_building(city.building.at(x, y)) and city.anchor_of(x, y) == Vector2i(x, y): lots.append(Vector2i(x, y))
	return lots


func test_a_close_view_draws_the_same_rows_and_follows_edits() -> void:
	var view := _view()
	var city := view.city
	var local := view.local_batches
	view.set_camera_state(Vector3(64, 0, 64), 0, 200.0)
	check(not local.is_wanted(), "an overview keeps the ordinary batches")
	check_eq(_check_drawn(view, "overview"), 0, "no part is on screen")
	view.set_camera_state(Vector3(64, 0, 64), 0, 12.0)
	check(local.is_wanted(), "a close view asks for the finer layout")
	check_eq(_check_drawn(view, "not yet built"), 0, "an unbuilt region is drawn by its batches")
	local.ensure_built()
	check(local.is_shown(), "the complete layout draws every region")
	var parts := _check_drawn(view, "built")
	check(parts > view.mesh_batches.get_child_count(), "in more, smaller parts")
	var ordinary_on_screen := 0
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children(): ordinary_on_screen += int(batch.is_visible_in_tree())
	check_eq(ordinary_on_screen, 0, "and no ordinary batch")
	# Edits: the layout is current as soon as the refresh returns.
	var lots := _lots(city)
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for step: int in 6:
		var lot: Vector2i = lots[rng.randi_range(0, lots.size() - 1)]
		city.clear_footprint(lot.x, lot.y)
		view.refresh()
		check(local.is_shown(), "a small edit keeps every region in the finer layout")
		check(_check_drawn(view, "edit %d" % step) > 0)
	# A batch that loses all but one member is removed; so is its part.
	var removed := 0
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children():
		if removed >= 3: break
		if batch.get_meta("domain", &"") != &"buildings" or batch.multimesh.instance_count != 2: continue
		var source: MeshInstance3D = batch.get_meta("source_refs")[0].get_ref()
		var lot: Node = source
		while lot != null and not lot.has_meta("cell"): lot = lot.get_parent()
		if lot == null: continue
		var cell: Vector2i = lot.get_meta("cell")
		var id := batch.get_instance_id()
		city.clear_footprint(cell.x, cell.y)
		view.refresh()
		if is_instance_valid(instance_from_id(id)) and (instance_from_id(id) as Node).get_parent() == view.mesh_batches: continue
		removed += 1
		var orphaned := false
		for node: Node in local.find_children("*", "MultiMeshInstance3D", true, false): orphaned = orphaned or int(node.get_meta("source_batch")) == id
		check(not orphaned, "a removed batch's part is removed with it")
		_check_drawn(view, "batch removed %d" % removed)
	check(removed > 0, "the city has two-member batches to remove")
	# New batches in a region already drawn by the finer layout: pairs of
	# one-tile models the city did not hold at all join it at once.
	var before_batches := view.mesh_batches.get_child_count()
	var present: Dictionary = {}
	for code: int in city.building.data: present[code] = true
	var fresh: Array[int] = []
	for code: int in view.catalog.entries:
		if fresh.size() >= 2: break
		if present.has(code) or Buildings.size(code) != Vector2i.ONE or Buildings.is_agricultural(code) or Buildings.is_network(code): continue
		fresh.append(code)
	check_eq(fresh.size(), 2, "two one-tile models the city does not hold")
	var free_cells: Array[Vector2i] = []
	for y: int in range(36, 62):
		for x: int in range(36, 62):
			if city.building.at(x, y) == Buildings.NONE and not city.is_water(x, y): free_cells.append(Vector2i(x, y))
	check(free_cells.size() >= 4, "the district has room for new lots")
	for i: int in mini(4, free_cells.size()): city.stamp_building(free_cells[i].x, free_cells[i].y, fresh[i / 2])
	view.refresh()
	check(view.mesh_batches.get_child_count() > before_batches, "the new pairs made new batches")
	check(local.is_shown(), "and the finer layout still draws every region")
	check(_check_drawn(view, "new lots") > 0)
	# A full rebuild is followed over the next frames; each region is drawn by
	# its batches until its parts are complete again.
	view.refresh(true)
	check(not local.is_shown(), "a rebuilt city shows the ordinary batches first")
	check_eq(_check_drawn(view, "just rebuilt"), 0)
	for i: int in 900:
		if local.is_shown(): break
		_check_drawn(view, "rebuilding")
		await process_frame
	check(local.is_shown(), "the finer layout returns once it is complete")
	check(_check_drawn(view, "after a full rebuild") > 0)
	# A wide view returns the ordinary batches at once; changes made meanwhile
	# are picked up when the close view returns, and never shown stale.
	view.set_camera_state(Vector3(64, 0, 64), 0, 200.0)
	check(not local.is_wanted())
	check_eq(_check_drawn(view, "wide again"), 0)
	city.clear_footprint(lots[0].x, lots[0].y)
	city.clear_footprint(lots[lots.size() / 2].x, lots[lots.size() / 2].y)
	view.refresh()
	view.set_camera_state(Vector3(64, 0, 64), 0, 12.0)
	check(not local.is_shown(), "regions changed meanwhile wait for their parts")
	_check_drawn(view, "close again, stale regions on their batches")
	local.ensure_built()
	check(local.is_shown())
	check(_check_drawn(view, "close again, current") > 0)
	view.queue_free()
	await process_frame


func test_domains_hidden_rows_and_the_headset_layout() -> void:
	var view := _view()
	var local := view.local_batches
	# Built for the first time while the underground view hides the surface.
	view.set_underground(true)
	view.set_camera_state(Vector3(64, 0, 64), 0, 12.0)
	local.ensure_built()
	var nodes := local.find_children("*", "MultiMeshInstance3D", true, false)
	check(nodes.size() > 50, "the layout is built while the surface is hidden")
	var hidden := true
	for node: Node in nodes: hidden = hidden and not (node as MultiMeshInstance3D).is_visible_in_tree()
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children(): hidden = hidden and not batch.is_visible_in_tree()
	check(hidden, "and neither layout shows the surface")
	view.set_underground(false)
	check(_check_drawn(view, "surface shown") > 0, "the surface returns in the finer layout")
	view.set_underground(true)
	view.set_camera_state(Vector3(64, 0, 64), 0, 200.0)
	view.set_underground(false)
	check_eq(_check_drawn(view, "surface shown in a wide view"), 0, "and in the ordinary batches when the view is wide")
	view.set_camera_state(Vector3(64, 0, 64), 0, 12.0)
	local.ensure_built()
	# A row hidden through the batcher (a claimed parked vehicle) is hidden here.
	var batch: MultiMeshInstance3D = null
	for candidate: MultiMeshInstance3D in view.mesh_batches.get_children():
		if candidate.multimesh.instance_count < 6: continue
		for node: Node in local.find_children("*", "MultiMeshInstance3D", true, false):
			if int(node.get_meta("source_batch")) == candidate.get_instance_id() and not node.has_meta("shared"): batch = candidate
		if batch != null: break
	check(batch != null, "a batch split into parts")
	var source: MeshInstance3D = batch.get_meta("source_refs")[2].get_ref()
	view.mesh_batches.set_source_visible(source, false)
	check(_check_drawn(view, "hidden row") > 0)
	view.mesh_batches.set_source_visible(source, true)
	check(_check_drawn(view, "shown row") > 0)
	# The headset's small spatial batches need no second layout.
	view.mesh_batches.set_spatial_mode(4, 67.0, 10.0)
	check(not local.is_shown() and not local.is_wanted(), "spatial batches are drawn by themselves")
	check_eq(local.find_children("*", "MultiMeshInstance3D", true, false).size(), 0, "and no finer layout is kept")
	var all_on := true
	for spatial: MultiMeshInstance3D in view.mesh_batches.get_children(): all_on = all_on and spatial.visible
	check(all_on, "every spatial batch is on screen")
	view.mesh_batches.set_spatial_mode(0)
	local.ensure_built()
	check(local.is_shown(), "the finer layout returns with the ordinary batches")
	check(_check_drawn(view, "after the headset layout") > 0)
	view.queue_free()
	await process_frame


func test_the_view_chooses_the_layout_by_zoom() -> void:
	var view := _view()
	var local := view.local_batches
	view.set_camera_state(Vector3(64, 0, 64), 0, 12.0)
	check(local.is_wanted(), "a close view asks for the finer layout")
	for i: int in 900:
		if local.is_shown(): break
		await process_frame
	check(local.is_shown(), "and shows it once it is built in the background")
	view.set_camera_state(Vector3(64, 0, 64), 0, 30.0)
	check(local.is_shown(), "between the thresholds the current layout stays")
	view.set_camera_state(Vector3(64, 0, 64), 0, 120.0)
	check(not local.is_wanted(), "an overview returns to the ordinary batches")
	check_eq(_check_drawn(view, "overview"), 0)
	view.set_camera_state(Vector3(64, 0, 64), 0, 30.0)
	check(not local.is_wanted(), "and stays there between the thresholds")
	view.queue_free()
	await process_frame


func test_explore_draws_the_regions_around_the_explorer() -> void:
	var view := _view()
	var local := view.local_batches
	# From the overview, where the layout was never built.
	view.set_camera_state(Vector3(64, 0, 64), 0, 200.0)
	check(not local.is_wanted())
	var camera := Camera3D.new()
	view.world.add_child(camera)
	camera.global_position = Vector3(8.0, 1.0, 8.0)
	view.set_exploration_camera(camera)
	check(local.is_shown(), "Explore builds the regions around the explorer before its first frame")
	check(local.is_region_shown(Vector2i(0, 0)), "the explorer's own region is in the finer layout")
	check(not local.is_region_shown(Vector2i(3, 3)), "a region across the map keeps its ordinary batches")
	check(not local.is_region_shown(Vector2i(1, 0)), "a region 24 tiles away has not joined: regions join within 16")
	check(local.statistics.parts < view.mesh_batches.get_child_count() / 2, "only the explorer's surroundings are built")
	check(_check_drawn(view, "Explore in a corner") > 0)
	var far_batches := 0
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children():
		if batch.get_meta("chunk") == Vector2i(3, 3): far_batches += int(batch.is_visible_in_tree())
	check(far_batches > 0, "which are on screen")
	# Walking: regions join within 16 tiles and leave beyond 24.
	camera.global_position = Vector3(40.0, 1.0, 8.0)
	await process_frame
	check(local.is_region_shown(Vector2i(0, 0)), "the region just left stays for a while")
	for i: int in 300:
		_check_drawn(view, "walking, the next region being built")
		if local.is_shown(): break
		await process_frame
	check(local.is_region_shown(Vector2i(1, 0)), "the region walked into joins once its parts are built")
	_check_drawn(view, "walking")
	camera.global_position = Vector3(62.0, 1.0, 8.0)
	await process_frame
	for i: int in 300:
		_check_drawn(view, "walking on")
		if local.is_shown(): break
		await process_frame
	check(not local.is_region_shown(Vector2i(0, 0)), "a region left well behind returns to its ordinary batches")
	check(local.is_region_shown(Vector2i(1, 0)) and local.is_region_shown(Vector2i(2, 0)))
	check(_check_drawn(view, "further on") > 0)
	# Leaving Explore: the aerial view decides again.
	view.clear_exploration_camera()
	check(not local.is_wanted(), "leaving Explore at a wide zoom returns every region to the ordinary batches")
	check_eq(_check_drawn(view, "back in Build"), 0)
	camera.free()
	view.queue_free()
	await process_frame


## The batcher and the finer layout on their own, without a view: a batch made
## in a region the finer layout draws must be hidden from the start, and its
## part on screen, before anything else reapplies visibility.
func test_a_batch_made_in_a_replaced_region_is_born_hidden() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var lots := Node3D.new()
	world.add_child(lots)
	var batcher: Node3D = preload("res://scripts/view/city_mesh_batcher_3d.gd").new()
	world.add_child(batcher)
	var local := CityLocalBatches3D.new()
	world.add_child(local)
	local.bind(batcher)
	var box := BoxMesh.new()
	for i: int in 2:
		var source := MeshInstance3D.new()
		source.mesh = box
		source.position = Vector3(4 + i, 1, 4)
		lots.add_child(source)
	var roots: Array[Node3D] = [lots]
	batcher.rebuild(roots)
	check_eq(batcher.get_child_count(), 1)
	local.show_all()
	local.ensure_built()
	check(local.is_region_shown(Vector2i(0, 0)), "the region is drawn by the finer layout")
	check(not (batcher.get_child(0) as Node3D).visible, "and its batch is hidden")
	var sphere := SphereMesh.new()
	for i: int in 2:
		var source := MeshInstance3D.new()
		source.mesh = sphere
		source.position = Vector3(20 + i, 1, 20)
		lots.add_child(source)
	var changed: Array[Rect2i] = [Rect2i(20, 20, 2, 1)]
	batcher.update_regions(roots, changed)
	check_eq(batcher.get_child_count(), 2, "the new pair made a batch")
	var hidden := true
	for batch: Node3D in batcher.get_children(): hidden = hidden and not batch.visible
	check(hidden, "a batch made in a region drawn by the finer layout is hidden from the start")
	var parts := 0
	for node: Node in local.find_children("*", "MultiMeshInstance3D", true, false): parts += int((node as Node3D).is_visible_in_tree())
	check_eq(parts, 2, "and both batches' parts are on screen")
	local.show_none()
	var shown := true
	for batch: Node3D in batcher.get_children(): shown = shown and batch.visible
	check(shown, "the ordinary batches return when the finer layout lets go")
	world.queue_free()
	await process_frame
