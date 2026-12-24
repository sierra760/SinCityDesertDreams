# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Many standing trees as one node: a network region's groves or one lot's
## planting. A wooded map has tens of thousands of trees; a node per trunk,
## crown and body costs about eighteen kilobytes each, a row here well under one.
##
## The static batcher (city_mesh_batcher_3d.gd) reads the rows and draws them.
## Under a root no batcher looks after, and for rows a batcher leaves alone,
## the grove draws its own rows. Every trunk is a shape on one static body, so
## walkers and vehicles meet each tree wherever they are.
extends Node3D

const TRUNK_BODY := "TreeTrunks"


## What stands where. Lots of one model share a planting.
class Planting extends RefCounted:
	## Tree placements in planting order, local to the grove.
	var places: Array[Transform3D] = []
	## The tree at each place (see Palm.tree and Conifer.tree).
	var trees: Array[Dictionary] = []
	## Each distinct mesh and material drawn, with the places it stands at:
	## {mesh, material, offset, rows: PackedInt32Array}.
	var parts: Array[Dictionary] = []
	var _part_index: Dictionary = {}

	func plant(tree: Dictionary, at: Transform3D) -> void:
		var row := places.size()
		places.append(at)
		trees.append(tree)
		for drawn: Dictionary in tree.parts:
			var key := [drawn.mesh, drawn.material, drawn.offset]
			if not _part_index.has(key):
				_part_index[key] = parts.size()
				parts.append({"mesh": drawn.mesh, "material": drawn.material, "offset": drawn.offset, "rows": PackedInt32Array()})
			parts[_part_index[key]].rows.append(row)

	## How many trees of `kind` (&"palm" or &"upland") stand here.
	func count(kind: StringName) -> int:
		var total := 0
		for tree: Dictionary in trees: total += int(tree.kind == kind)
		return total


static var _serials := 0
## Distinguishes the rows of different groves in the batcher's records.
var serial := 0
var planting: Planting
## Parts a batch draws -> true, and this grove's own node per part it draws.
var _batched: Dictionary = {}
var _own: Dictionary = {}
var _queued := false


func _init(value: Planting = null) -> void:
	_serials += 1
	serial = _serials
	planting = value if value != null else Planting.new()
	if planting.trees.is_empty(): return
	var body := StaticBody3D.new()
	body.name = TRUNK_BODY
	body.collision_layer = CityModelCatalog.SHELL_LAYER
	body.collision_mask = 0
	for row: int in planting.trees.size():
		var tree := planting.trees[row]
		var owner_id := body.create_shape_owner(body)
		body.shape_owner_set_transform(owner_id, planting.places[row] * (tree.trunk_at as Transform3D))
		body.shape_owner_add_shape(owner_id, tree.trunk)
	add_child(body)


func _enter_tree() -> void:
	var node := get_parent()
	while node != null:
		if node.has_meta("batch_domain"): return
		node = node.get_parent()
	draw_unbatched()


## Where one row of a part stands in the world.
func row_transform(part: Dictionary, row: int) -> Transform3D:
	return global_transform * planting.places[row] * (part.offset as Transform3D)


## Grow a box by every mesh standing here, with this grove placed at `at`.
func merge_bounds(box: AABB, at: Transform3D) -> AABB:
	for row: int in planting.trees.size():
		for part: Dictionary in planting.trees[row].parts:
			box = box.merge(at * planting.places[row] * (part.offset as Transform3D) * (part.mesh as Mesh).get_aabb())
	return box


## The batcher took over a part's rows, or handed them back.
func set_batched(part: int, on: bool) -> void:
	if on:
		_batched[part] = true
		if _own.has(part):
			_own[part].queue_free()
			_own.erase(part)
	else:
		_batched.erase(part)
		draw_unbatched()


## Draw the rows no batch draws. Deferred: a rebuild hands rows back and takes
## them again within one call.
func draw_unbatched() -> void:
	if _queued: return
	_queued = true
	_draw_own.call_deferred()


func _draw_own() -> void:
	_queued = false
	if not is_inside_tree(): return
	for index: int in planting.parts.size():
		if _batched.has(index) or _own.has(index): continue
		var part := planting.parts[index]
		var rows: PackedInt32Array = part.rows
		var drawn := MultiMesh.new()
		drawn.transform_format = MultiMesh.TRANSFORM_3D
		drawn.mesh = part.mesh
		drawn.instance_count = rows.size()
		for i: int in rows.size(): drawn.set_instance_transform(i, planting.places[rows[i]] * (part.offset as Transform3D))
		var node := MultiMeshInstance3D.new()
		node.name = "Rows"
		node.multimesh = drawn
		node.material_override = part.material
		add_child(node)
		_own[index] = node
