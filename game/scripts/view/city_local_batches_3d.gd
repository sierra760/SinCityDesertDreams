# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A second, finer layout of the city's static mesh batches for close views.
##
## The ordinary batches cover 32-tile regions: few draw calls when most of the
## city is in view, but a close view draws every instance of each region it
## touches (five million triangles to show a dozen tiles), and nothing smaller
## than a region can be skipped by frustum or occlusion culling. This node
## draws exactly the same rows, split into 16-tile chunks. Each region is drawn
## by one layout or the other: this one for every region at close aerial zooms
## and for the regions around the explorer in Explore, the ordinary one for
## the rest (a distant region in more pieces is only more draw calls).
##
## The layout is derived from the batcher's finished batches and never touches
## their rows or sources. It is built a little each frame while it is wanted,
## follows the batcher's changes within the same call, and replaces a region's
## batches only while every part of that region is current.
class_name CityLocalBatches3D
extends Node3D

const Batcher := preload("res://scripts/view/city_mesh_batcher_3d.gd")
const CHUNK := 16
## Build time per frame while the layout is being prepared in the background.
const FRAME_BUDGET_USEC := 1500
## A change touching at most this many batches is followed at once, so a
## shown region never lags the city by a frame.
const IMMEDIATE := 96

enum Focus { NONE, ALL, NEAR }

var statistics: Dictionary = {"parts": 0, "nodes": 0, "shared": 0}
var _batcher: Batcher
var _focus := Focus.NONE
var _focus_point := Vector2.ZERO
var _focus_in := 0.0
var _focus_out := 0.0
## Batch instance id -> {"region", "nodes"}: this layout's nodes drawing that
## batch's rows.
var _parts: Dictionary = {}
## Batch instance id -> [WeakRef, region] of a batch whose part is missing or stale.
var _pending: Dictionary = {}
## Region (the batcher's chunk index) -> number of its batches pending.
var _pending_regions: Dictionary = {}
## Region -> true while this layout is asked to draw it, and while it does.
var _wanted: Dictionary = {}
var _shown: Dictionary = {}
## [domain, region] -> Node3D parent of that region's parts.
var _parents: Dictionary = {}
var _domain_visibility: Dictionary = {}


func bind(batcher: Batcher) -> void:
	if _batcher == batcher: return
	if is_instance_valid(_batcher) and _batcher.layout_changed.is_connected(_on_layout_changed):
		_batcher.layout_changed.disconnect(_on_layout_changed)
	_clear()
	_batcher = batcher
	if not is_instance_valid(_batcher): return
	_batcher.layout_changed.connect(_on_layout_changed)
	for batch: Node in _batcher.get_children():
		if batch is MultiMeshInstance3D: _add_pending(batch)
	_update_wanted()


func _exit_tree() -> void:
	_release_regions()


## Draw no region from this layout (a wide aerial view).
func show_none() -> void:
	if _focus == Focus.NONE: return
	_focus = Focus.NONE
	_update_wanted()


## Draw every region from this layout (a close aerial view).
func show_all() -> void:
	if _focus == Focus.ALL: return
	_focus = Focus.ALL
	_update_wanted()


## Draw the regions around `point` (tiles, x and z) from this layout: a region
## joins within `radius_in` of it and leaves beyond `radius_out`.
func show_near(point: Vector2, radius_in: float, radius_out: float) -> void:
	_focus = Focus.NEAR
	_focus_point = point
	_focus_in = radius_in
	_focus_out = maxf(radius_in, radius_out)
	_update_wanted()


## True while any region is asked for.
func is_wanted() -> bool:
	return not _wanted.is_empty()


## True while this layout, not the batcher's, draws `region`.
func is_region_shown(region: Vector2i) -> bool:
	return _shown.has(region)


## True while this layout draws every region it is asked for (and at least one).
func is_shown() -> bool:
	return not _wanted.is_empty() and _shown.size() == _wanted.size()


## Whether every wanted region has current parts.
func is_complete() -> bool:
	for region: Vector2i in _wanted:
		if _pending_regions.has(region): return false
	return true


## Free the parts of regions not asked for; they are built again when they are.
func release_unwanted() -> void:
	for id: int in _parts.keys():
		if _wanted.has(_parts[id].region): continue
		_free_part(id)
		var batch: Object = instance_from_id(id)
		if batch != null and not (batch as Node).is_queued_for_deletion(): _add_pending(batch)


## Complete the wanted regions now (entering Explore, tests).
func ensure_built() -> void:
	if not _usable(): return
	_work(-1)
	_apply()


## Mirror of the batcher's domain visibility (overlays hide the surface).
func set_domain_visible(domain: StringName, on: bool) -> void:
	_domain_visibility[domain] = on
	for key: Array in _parents:
		if key[0] == domain: (_parents[key] as Node3D).visible = on and _shown.has(key[1])


## The spatial (headset) batches are already small; this layout stands aside.
func _usable() -> bool:
	return is_instance_valid(_batcher) and _batcher.spatial_chunk_size() == 0


func _process(_delta: float) -> void:
	if _wanted.is_empty() or _pending.is_empty() or not _usable() or is_complete(): return
	_work(FRAME_BUDGET_USEC)
	_apply()


func _on_layout_changed(made: Array, removed: PackedInt64Array, reset: bool) -> void:
	if reset: _clear()
	for id: int in removed:
		_free_part(id)
		_drop_pending(id)
	for batch: Variant in made:
		if is_instance_valid(batch): _add_pending(batch)
	if not _usable():
		_clear()
	else:
		_update_wanted(false)
		var urgent := 0
		for id: int in _pending:
			if _wanted.has(_pending[id][1]): urgent += 1
		if urgent > 0 and urgent <= IMMEDIATE and not _batcher.layout_update_is_paced: _work(-1)
	_apply()


func _add_pending(batch: Node) -> void:
	var id := batch.get_instance_id()
	if _pending.has(id): return
	var region: Vector2i = batch.get_meta("chunk", Vector2i.ZERO)
	_pending[id] = [weakref(batch), region]
	_pending_regions[region] = int(_pending_regions.get(region, 0)) + 1


func _drop_pending(id: int) -> void:
	if not _pending.has(id): return
	var region: Vector2i = _pending[id][1]
	_pending.erase(id)
	var left := int(_pending_regions.get(region, 0)) - 1
	if left > 0: _pending_regions[region] = left
	else: _pending_regions.erase(region)


## Every region the batcher has batches in.
func _regions() -> Dictionary:
	var regions: Dictionary = {}
	for part: Dictionary in _parts.values(): regions[part.region] = true
	for region: Vector2i in _pending_regions: regions[region] = true
	return regions


## The regions this layout is asked to draw, from the focus.
func _update_wanted(apply: bool = true) -> void:
	var wanted: Dictionary = {}
	if _usable() and _focus != Focus.NONE:
		var size := float(_batcher.chunk_size())
		for region: Vector2i in _regions():
			if _focus == Focus.ALL:
				wanted[region] = true
				continue
			var low := Vector2(region) * size
			var nearest := _focus_point.clamp(low, low + Vector2(size, size))
			var distance := nearest.distance_to(_focus_point)
			if distance <= _focus_in or (_wanted.has(region) and distance <= _focus_out): wanted[region] = true
	_wanted = wanted
	if apply: _apply()


## A region is drawn from here only while it is wanted and all its parts are
## current; otherwise by the batcher. A stale part is never drawn.
func _apply() -> void:
	if not is_instance_valid(_batcher): return
	var shown: Dictionary = {}
	if _usable():
		for region: Vector2i in _wanted:
			if not _pending_regions.has(region): shown[region] = true
	for region: Vector2i in _shown:
		if not shown.has(region): _show_region(region, false)
	for region: Vector2i in shown:
		if not _shown.has(region): _show_region(region, true)
	_shown = shown


func _show_region(region: Vector2i, on: bool) -> void:
	for key: Array in _parents:
		if key[1] == region: (_parents[key] as Node3D).visible = on and bool(_domain_visibility.get(key[0], true))
	if is_instance_valid(_batcher): _batcher.set_chunk_replaced(region, on)


func _release_regions() -> void:
	if is_instance_valid(_batcher):
		for region: Vector2i in _shown: _batcher.set_chunk_replaced(region, false)
	_shown.clear()


func _clear() -> void:
	_release_regions()
	for id: int in _parts.keys(): _free_part(id)
	_parts.clear()
	_pending.clear()
	_pending_regions.clear()
	_wanted.clear()
	for parent: Node in _parents.values():
		remove_child(parent)
		parent.queue_free()
	_parents.clear()
	statistics = {"parts": 0, "nodes": 0, "shared": 0}


func _free_part(id: int) -> void:
	if not _parts.has(id): return
	var nodes: Array = _parts[id].nodes
	for node: MultiMeshInstance3D in nodes:
		if node.has_meta("shared"): statistics.shared -= 1
		node.get_parent().remove_child(node)
		node.queue_free()
	statistics.nodes -= nodes.size()
	statistics.parts -= 1
	_parts.erase(id)


## Build pending parts of the wanted regions until the budget (microseconds;
## negative for no limit) is spent.
func _work(budget_usec: int) -> void:
	var started := Time.get_ticks_usec()
	for id: int in _pending.keys():
		var entry: Array = _pending[id]
		if not _wanted.has(entry[1]): continue
		var batch: Variant = (entry[0] as WeakRef).get_ref()
		_drop_pending(id)
		_free_part(id)
		if is_instance_valid(batch) and (batch as Node).get_parent() == _batcher: _build_part(batch, entry[1])
		if budget_usec >= 0 and Time.get_ticks_usec() - started >= budget_usec: break


func _parent(domain: StringName, region: Vector2i) -> Node3D:
	var key := [domain, region]
	var parent: Node3D = _parents.get(key)
	if parent == null:
		parent = Node3D.new()
		parent.name = "Region_%s_%d_%d" % [String(domain), region.x, region.y]
		parent.visible = _shown.has(region) and bool(_domain_visibility.get(domain, true))
		add_child(parent)
		_parents[key] = parent
	return parent


func _build_part(batch: MultiMeshInstance3D, region: Vector2i) -> void:
	var multimesh := batch.multimesh
	if multimesh == null or multimesh.mesh == null or multimesh.instance_count <= 0: return
	var count := multimesh.instance_count
	var rows: Array = batch.get_meta("uploaded_transforms", [])
	var nodes: Array = []
	var domain: StringName = batch.get_meta("domain", &"")
	var parent := _parent(domain, region)
	var groups: Dictionary = {}
	if rows.size() == count:
		for i: int in count:
			var origin: Vector3 = (rows[i] as Transform3D).origin
			var chunk := Vector2i(floori(origin.x / CHUNK), floori(origin.z / CHUNK))
			var members: Variant = groups.get(chunk)
			if members == null:
				members = []
				groups[chunk] = members
			(members as Array).append(i)
	if groups.size() <= 1:
		# One chunk (or rows this layout cannot place): draw the batch's own
		# rows from here. The shared rows follow every later change by themselves.
		var whole := _node(batch, multimesh, domain, parent)
		whole.set_meta("shared", true)
		whole.set_meta("chunk", groups.keys()[0] if groups.size() == 1 else batch.get_meta("chunk", Vector2i.ZERO))
		nodes.append(whole)
		statistics.shared += 1
	else:
		var references: Array = batch.get_meta("source_refs", [])
		var mesh_bounds := multimesh.mesh.get_aabb()
		for chunk: Vector2i in groups:
			var members := PackedInt32Array(groups[chunk] as Array)
			var part := MultiMesh.new()
			part.transform_format = MultiMesh.TRANSFORM_3D
			part.mesh = multimesh.mesh
			part.instance_count = members.size()
			var bounds := AABB()
			var hidden := PackedInt32Array()
			for j: int in members.size():
				var i := members[j]
				var row: Transform3D = rows[i]
				# A claimed parked vehicle keeps its row, drawn at zero size.
				var source: Variant = (references[i] as WeakRef).get_ref() if i < references.size() else null
				if is_instance_valid(source) and bool((source as Node).get_meta("batch_suppressed", false)):
					part.set_instance_transform(j, Batcher._suppressed_transform())
					hidden.append(j)
				else:
					part.set_instance_transform(j, row)
				var instance_bounds: AABB = row * mesh_bounds
				bounds = instance_bounds if j == 0 else bounds.merge(instance_bounds)
			part.custom_aabb = bounds
			var node := _node(batch, part, domain, parent)
			node.set_meta("chunk", chunk)
			node.set_meta("rows", members)
			node.set_meta("hidden_rows", hidden)
			nodes.append(node)
	_parts[batch.get_instance_id()] = {"region": region, "nodes": nodes}
	statistics.parts += 1
	statistics.nodes += nodes.size()


## One drawn node with the batch's own materials and render state.
func _node(batch: MultiMeshInstance3D, multimesh: MultiMesh, domain: StringName, parent: Node3D) -> MultiMeshInstance3D:
	var node := MultiMeshInstance3D.new()
	node.name = "LocalBatch"
	node.multimesh = multimesh
	node.material_override = batch.material_override
	node.material_overlay = batch.material_overlay
	for property: StringName in Batcher.COPY_PROPERTIES:
		node.set(property, batch.get(property))
	node.set_meta("domain", domain)
	node.set_meta("source_batch", batch.get_instance_id())
	parent.add_child(node)
	return node
