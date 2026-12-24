# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Static-mesh instancing for city visuals, with spatially bounded culling.
## Physical bodies and query proxies stay in their own hierarchy. Shader-driven,
## animated and manually distance-faded visuals are left as they are.
extends Node3D

const LoadBudget := preload("res://scripts/view/loading_frame_budget.gd")

const DEFAULT_CHUNK_SIZE := 32
## Ordinary batches pick a level of detail as a lone model a quarter as far
## away would. A batch picks one level for all its rows from its bounds, which
## can be further away than its nearest row, and the buildings' window bands
## and trim are geometry: at the viewport's own pixel error distant facades
## lose them (measured in the overview: unchanged at a quarter of it). Models
## drawn at their authored size keep exactly the level they had. A headset's
## spatial batches are small and tuned by their own threshold.
const ORDINARY_DETAIL := 4.0
const RegionIndex := preload("res://scripts/view/city_region_index_2d.gd")
const Palm := preload("res://scripts/view/city_palm_3d.gd")
const Conifer := preload("res://scripts/view/city_conifer_3d.gd")
const Grove := preload("res://scripts/view/city_grove_3d.gd")
const COPY_PROPERTIES: Array[StringName] = [
	&"layers", &"cast_shadow", &"extra_cull_margin", &"gi_mode",
	&"gi_lightmap_scale", &"gi_lightmap_texel_scale", &"lod_bias",
	&"ignore_occlusion_culling", &"transparency",
]

## Emitted when the finished batches change: the nodes made or remade, the
## instance ids of the removed ones, and whether everything was cleared first.
## A derived layout (CityLocalBatches3D) follows the batches through it.
signal layout_changed(made: Array, removed: PackedInt64Array, reset: bool)
## The close-view layout can keep using its own frame budget for live edits.
var layout_update_is_paced := false

var statistics: Dictionary = {}
var _made: Array = []
var _removed := PackedInt64Array()
var _reset := false
## Chunks whose batches a derived layout draws in their place; their own
## batches stay built and current but hidden.
var _replaced_chunks: Dictionary = {}
## Batched instances whose uploaded rows were reused rather than recomputed
## since this batcher was created.
var reused_instances := 0
## Per-collection memo of whether a shared mesh resource's own surface materials
## are all supported; instance overrides are still examined per source.
var _mesh_material_support: Dictionary = {}
var _domain_visibility: Dictionary = {}
var _chunk_size := DEFAULT_CHUNK_SIZE
## The chunk size callers asked for; spatial mode replaces it while on.
var _requested_chunk_size := DEFAULT_CHUNK_SIZE
## Spatial mode (headsets): batches per smaller chunk so frustum, far-plane and
## distance culling can skip whole batches, every batch gets this visibility
## range, and single meshes are batched too so they share it. 0 is off.
var _spatial_chunk_size := 0
var _spatial_visibility_end := 0.0
## With a size factor, a batch of small models ends sooner: at its members'
## largest dimension times this factor (so models that would fill fewer than
## about 1/factor radians are dropped), never nearer than a chunk and a half
## and never beyond the visibility range.
var _spatial_size_factor := 0.0
## Source roots of the completed batching, in their given order.
var _roots: Array[Node3D] = []
## One weakly owned inventory per direct child of a root (a "branch"): its root
## index, ownership region, actual descendant mesh chunks/cells, mesh count and
## eligible member records in depth-first order.
var _branches: Dictionary = {}
## Group key -> {source id: member record} in join order. A group's batch is
## remade only when a member leaves or joins; untouched groups keep their
## uploaded instances.
var _groups: Dictionary = {}
## Group key -> attached batch node.
var _batches: Dictionary = {}
## Record id -> member record of every source a batch draws, and how many
## meshes those are. Every hidden source belongs to exactly one batch.
var _hidden: Dictionary = {}
var _hidden_rows := 0
## Group key -> the same key: members share one array instead of keeping their own.
var _shared_keys: Dictionary = {}
## Branches that are not declared immutable with an explicit region: every
## update re-examines them. A live immutable branch that has not left the tree
## since it was indexed needs nothing, so updates visit only these plus the
## branches the roots reported leaving, in the same inventory order.
var _dynamic: Dictionary = {}
## Branch id -> true for children the roots reported leaving the tree, and
## id -> WeakRef for children that entered, since the last completed update.
## They are complete only while `_tracked`: every root was inside the tree when
## the inventory was last made whole, so no child could leave or join unseen.
var _exited: Dictionary = {}
var _entered: Dictionary = {}
var _tracked := false
var _watched: Array[Node] = []
var _serial := 0
## Chunk -> {branch id: true} for every chunk a branch's meshes occupy, and
## chunk -> {group key: true}; statistics sum over the changed chunks only.
var _chunk_branches: Dictionary = {}
var _chunk_groups: Dictionary = {}


## Restore any still-live source meshes before removing their replacements.
func clear() -> void:
	_restore_sources()
	_branches.clear()
	_groups.clear()
	_batches.clear()
	_reset_indices()
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	statistics = {"source_meshes": 0, "eligible_meshes": 0, "batched_instances": 0, "batches": 0}
	_made.clear()
	_removed.clear()
	_reset = true
	_emit_layout()


## Report the batches made, remade or removed since the last report.
func _emit_layout(paced: bool = false) -> void:
	if _made.is_empty() and _removed.is_empty() and not _reset: return
	var made := _made
	var removed := _removed
	var reset := _reset
	_made = []
	_removed = PackedInt64Array()
	_reset = false
	layout_update_is_paced = paced
	layout_changed.emit(made, removed, reset)
	layout_update_is_paced = false


func _exit_tree() -> void:
	_restore_sources()
	_branches.clear()
	_groups.clear()
	_batches.clear()
	_reset_indices()


func _reset_indices() -> void:
	_dynamic.clear()
	_exited.clear()
	_entered.clear()
	_chunk_branches.clear()
	_chunk_groups.clear()
	_shared_keys.clear()
	_tracked = false


func _restore_sources() -> void:
	for record: Dictionary in _hidden.values(): _restore(record)
	_hidden.clear()
	_hidden_rows = 0


## Meshes one member record stands for: one node, or a run of a grove's rows.
static func _rows_of(record: Dictionary) -> int:
	return (record.rows as PackedInt32Array).size() if record.has("rows") else 1


static func _total_rows(records: Array) -> int:
	var total := 0
	for record: Dictionary in records: total += _rows_of(record)
	return total


## A source draws itself again.
func _restore(record: Dictionary) -> void:
	var source: Variant = record.ref.get_ref()
	if not is_instance_valid(source): return
	if record.has("rows"): (source as Grove).set_batched(record.part, false)
	else: source.visible = not source.get_meta("batch_suppressed",false)


func _hide(record: Dictionary) -> void:
	if not _hidden.has(record.id): _hidden_rows += _rows_of(record)
	_hidden[record.id] = record
	var source: Node3D = record.ref.get_ref()
	if record.has("rows"): (source as Grove).set_batched(record.part, true)
	else: source.visible = false


func _unhide(record: Dictionary, restore: bool) -> void:
	if not _hidden.has(record.id): return
	_hidden.erase(record.id)
	_hidden_rows -= _rows_of(record)
	if restore: _restore(record)


## Call after all lot/world transforms are final. These roots must be static
## city geometry; a later geometry rebuild clears and rebuilds the batches.
func rebuild(roots: Array[Node3D], chunk_size: int = DEFAULT_CHUNK_SIZE) -> Dictionary:
	# With no budget the shared implementation completes synchronously.
	var build := _rebuild
	return build.call(roots, chunk_size, null)


func rebuild_during_loading(roots: Array[Node3D], budget: LoadBudget, chunk_size: int = DEFAULT_CHUNK_SIZE) -> Dictionary:
	return await _rebuild(roots, chunk_size, budget)


func _rebuild(roots: Array[Node3D], chunk_size: int, budget: LoadBudget) -> Dictionary:
	clear()
	if not is_inside_tree() or chunk_size <= 0:
		return statistics.duplicate()
	_requested_chunk_size = chunk_size
	_chunk_size = _spatial_chunk_size if _spatial_chunk_size > 0 else chunk_size
	_roots = roots.duplicate()
	_watch_roots()
	_mesh_material_support.clear()
	var dirty: Dictionary = {}
	for root_index: int in _roots.size():
		var source_root: Node3D = _roots[root_index]
		if source_root == null: continue
		for branch: Node in source_root.get_children():
			var inventory := _index_branch(branch, root_index, {}, {})
			_set_branch(branch.get_instance_id(), inventory)
			_join_members(inventory, dirty)
			statistics.source_meshes += int(inventory.meshes)
			statistics.eligible_meshes += _total_rows(inventory.members)
			if budget != null and budget.due(): await budget.next_frame()
	_mesh_material_support.clear()
	if budget != null:
		await _build_groups(dirty, budget)
	else:
		_remake_groups(dirty)
	_finish_tracking()
	_emit_layout()
	return statistics.duplicate()


## Observe the roots' direct children leaving and entering the tree.
func _watch_roots() -> void:
	for watched: Node in _watched:
		if is_instance_valid(watched):
			if watched.child_exiting_tree.is_connected(_on_root_child_exiting): watched.child_exiting_tree.disconnect(_on_root_child_exiting)
			if watched.child_entered_tree.is_connected(_on_root_child_entered): watched.child_entered_tree.disconnect(_on_root_child_entered)
	_watched.clear()
	for source_root: Variant in _roots:
		if not is_instance_valid(source_root) or source_root.child_exiting_tree.is_connected(_on_root_child_exiting): continue
		source_root.child_exiting_tree.connect(_on_root_child_exiting)
		source_root.child_entered_tree.connect(_on_root_child_entered)
		_watched.append(source_root)


func _on_root_child_exiting(node: Node) -> void:
	_exited[node.get_instance_id()] = true


func _on_root_child_entered(node: Node) -> void:
	_entered[node.get_instance_id()] = weakref(node)


func _roots_in_tree() -> bool:
	for source_root: Variant in _roots:
		if source_root == null: continue
		if not is_instance_valid(source_root) or not source_root.is_inside_tree(): return false
	return true


## The inventory now describes every child of every root.
func _finish_tracking() -> void:
	_exited.clear()
	_entered.clear()
	_tracked = _roots_in_tree()


func _set_branch(id: int, inventory: Dictionary) -> void:
	if _branches.has(id):
		inventory.serial = _branches[id].serial
		_unlist_branch_chunks(id, _branches[id])
	else:
		_serial += 1
		inventory.serial = _serial
	_branches[id] = inventory
	for chunk: Vector2i in inventory.chunks:
		if not _chunk_branches.has(chunk): _chunk_branches[chunk] = {}
		_chunk_branches[chunk][id] = true
	var owner: Variant = inventory.owner.get_ref()
	if inventory.explicit and is_instance_valid(owner) and owner.get_meta("batch_immutable", false): _dynamic.erase(id)
	else: _dynamic[id] = true


func _erase_branch(id: int) -> void:
	_unlist_branch_chunks(id, _branches[id])
	_branches.erase(id)
	_dynamic.erase(id)


func _unlist_branch_chunks(id: int, inventory: Dictionary) -> void:
	for chunk: Vector2i in inventory.chunks:
		var listed: Dictionary = _chunk_branches.get(chunk, {})
		listed.erase(id)
		if listed.is_empty(): _chunk_branches.erase(chunk)


## Branch ids an update must examine, in inventory order. Untracked, all.
func _update_candidates(tracked: bool) -> Array:
	if not tracked: return _branches.keys()
	var by_serial: Dictionary = {}
	for collection: Dictionary in [_dynamic, _exited]:
		for id: int in collection:
			if _branches.has(id): by_serial[int(_branches[id].serial)] = id
	var serials := PackedInt64Array(by_serial.keys())
	serials.sort()
	var ids: Array = []
	for serial: int in serials: ids.append(by_serial[serial])
	return ids


## New direct children of the roots in root order, then child order.
func _new_branches(tracked: bool) -> Array:
	var found: Array = []
	if not tracked:
		for root_index: int in _roots.size():
			var source_root: Node3D = _roots[root_index]
			if source_root == null: continue
			for branch: Node in source_root.get_children():
				if not _branches.has(branch.get_instance_id()): found.append([root_index, branch])
		return found
	var keyed: Dictionary = {}
	for id: int in _entered:
		if _branches.has(id): continue
		var branch: Variant = _entered[id].get_ref()
		if not is_instance_valid(branch): continue
		var parent: Node = branch.get_parent()
		var root_index := _roots.find(parent) if parent != null else -1
		if root_index < 0: continue
		var child_index: int = branch.get_index()
		keyed[(root_index << 32) | child_index] = [root_index, branch]
	var order := PackedInt64Array(keyed.keys())
	order.sort()
	for key: int in order: found.append(keyed[key])
	return found


## Replace only the groups whose membership changed. Branches whose ownership
## region or actual mesh cells meet `regions` are visited again; freed branches
## leave their groups; new direct children of the roots join. Members of other
## branches keep their uploaded instances. The result matches a full rebuild.
func update_regions(roots: Array[Node3D], regions: Array[Rect2i]) -> Dictionary:
	var update := _update_regions
	return update.call(roots, regions, null)


func update_regions_during_loading(roots: Array[Node3D], regions: Array[Rect2i], budget: LoadBudget) -> Dictionary:
	return await _update_regions(roots, regions, budget)


func _update_regions(roots: Array[Node3D], regions: Array[Rect2i], budget: LoadBudget) -> Dictionary:
	if not is_inside_tree() or regions.is_empty(): return statistics.duplicate()
	if roots != _roots:
		if budget != null: return await _rebuild(roots, _requested_chunk_size, budget)
		return rebuild(roots, _requested_chunk_size)
	var index := RegionIndex.new(regions)
	# 1. Which branches are gone or touched, and which chunks their meshes occupy
	# now. A branch with a declared region admits every descendant chunk;
	# world-space sources without one admit only the chunks of their cells.
	var changed_chunks: Dictionary = {}
	var gone: Array = []
	var touched: Dictionary = {}
	var tracked := _tracked and _roots_in_tree()
	for id: int in _update_candidates(tracked):
		if budget != null and budget.due(): await budget.next_frame()
		var inventory: Dictionary = _branches[id]
		var owner: Variant = inventory.owner.get_ref()
		var alive: bool = is_instance_valid(owner) and owner.get_parent() == _roots[inventory.root]
		var intersects := false
		# Both the chunks its batched members occupied and the chunks its meshes
		# occupy now are affected.
		# A live branch declared immutable cannot have moved, added or removed a
		# mesh since it was indexed; its members stay as they are.
		if inventory.explicit:
			intersects = index.intersects(inventory.region)
			if intersects and (not alive or not owner.get_meta("batch_immutable", false)):
				for chunk: Vector2i in inventory.chunks: changed_chunks[chunk] = true
				if alive:
					var visited: Array = []
					_visit(owner, visited)
					for entry: Array in visited: changed_chunks[entry[1]] = true
					touched[id] = visited
		else:
			for cell: Vector2i in inventory.cells:
				if index.intersects(Rect2i(cell, Vector2i.ONE)):
					intersects = true
					changed_chunks[inventory.cells[cell]] = true
			if alive:
				var visited: Array = []
				_visit(owner, visited)
				for entry: Array in visited:
					for cell: Vector2i in _entry_cells(entry):
						if index.intersects(Rect2i(cell, Vector2i.ONE)):
							intersects = true
							changed_chunks[entry[1]] = true
				if intersects: touched[id] = visited
		if not alive: gone.append(id)
	# 2. Leave groups: every member of a gone branch; members of touched branches
	# inside the changed chunks (restored to their authored visibility first).
	var dirty: Dictionary = {}
	for id: int in gone:
		if budget != null and budget.due(): await budget.next_frame()
		for record: Dictionary in _branches[id].members: _leave_member(record, dirty, false)
		_erase_branch(id)
	_mesh_material_support.clear()
	for id: int in touched:
		if budget != null and budget.due(): await budget.next_frame()
		var inventory: Dictionary = _branches[id]
		var kept: Dictionary = {}
		for record: Dictionary in inventory.members:
			# A grove's rows are always indexed afresh with their branch.
			if changed_chunks.has(record.chunk) or record.has("rows"): _leave_member(record, dirty, true)
			else: kept[record.id] = record
		var replacement := _index_branch(inventory.owner.get_ref(), inventory.root, changed_chunks, kept, touched[id])
		_set_branch(id, replacement)
		_join_members(replacement, dirty)
	# 3. New direct children of the roots.
	var scanned := 0
	for entry: Array in _new_branches(tracked):
		if budget != null and budget.due(): await budget.next_frame()
		var root_index: int = entry[0]
		var branch: Node = entry[1]
		var id := branch.get_instance_id()
		if _branches.has(id): continue
		var inventory := _index_branch(branch, root_index, {}, {})
		_set_branch(id, inventory)
		_join_members(inventory, dirty)
		for chunk: Vector2i in inventory.chunks: changed_chunks[chunk] = true
		scanned += int(inventory.meshes)
	_mesh_material_support.clear()
	# 4. Remake only the groups whose membership changed.
	statistics = {"source_meshes": 0, "eligible_meshes": 0, "batched_instances": 0, "batches": 0}
	if budget != null: await _build_groups(dirty, budget)
	else: _remake_groups(dirty)
	# Statistics count the affected set: every mesh of a branch meeting a
	# changed chunk, plus those visited for new branches.
	var counted: Dictionary = {}
	for chunk: Vector2i in changed_chunks:
		for id: int in _chunk_branches.get(chunk, {}):
			if counted.has(id): continue
			counted[id] = true
			statistics.source_meshes += int(_branches[id].meshes)
	# Eligible sources are the still-hidden ones plus singletons left visible
	# in the changed chunks; batched members there are already hidden.
	var singles := 0
	for chunk: Vector2i in changed_chunks:
		for key: Array in _chunk_groups.get(chunk, {}):
			if not _batches.has(key): singles += _groups[key].size()
	for id: int in touched: scanned += _entry_rows(touched[id])
	statistics.scanned_meshes = scanned
	statistics.eligible_meshes = _hidden_rows + singles
	statistics.batched_instances = _hidden_rows
	statistics.batches = get_child_count()
	_finish_tracking()
	if budget != null and budget.due(): await budget.next_frame()
	_emit_layout(budget != null)
	return statistics.duplicate()


## Every MeshInstance3D below `node` with its current chunk and cell, depth
## first: [node, chunk, cell]. A grove gives one entry per part and chunk,
## [grove, chunk, first cell, part, rows, every row's cell].
func _visit(node: Node, visited: Array) -> void:
	if node is Grove:
		_visit_grove(node, visited)
		return
	if node is MeshInstance3D:
		var position := to_local((node as MeshInstance3D).global_position)
		visited.append([node, Vector2i(floori(position.x / _chunk_size), floori(position.z / _chunk_size)), Vector2i(floori(position.x), floori(position.z))])
	for child: Node in node.get_children(): _visit(child, visited)


func _visit_grove(grove: Grove, visited: Array) -> void:
	var at := global_transform.affine_inverse() * grove.global_transform
	var cells: Array[Vector2i] = []
	var chunks: Array[Vector2i] = []
	for place: Transform3D in grove.planting.places:
		var position := at * place.origin
		cells.append(Vector2i(floori(position.x), floori(position.z)))
		chunks.append(Vector2i(floori(position.x / _chunk_size), floori(position.z / _chunk_size)))
	for index: int in grove.planting.parts.size():
		var rows: PackedInt32Array = grove.planting.parts[index].rows
		var by_chunk: Dictionary = {}
		for row: int in rows:
			if not by_chunk.has(chunks[row]): by_chunk[chunks[row]] = PackedInt32Array()
			by_chunk[chunks[row]].append(row)
		# Rows that stay together share the planting's own list.
		for chunk: Vector2i in by_chunk:
			var here: PackedInt32Array = rows if by_chunk.size() == 1 else by_chunk[chunk]
			var row_cells: Array[Vector2i] = []
			for row: int in here: row_cells.append(cells[row])
			visited.append([grove, chunk, row_cells[0], index, here, row_cells])


static func _entry_cells(entry: Array) -> Array:
	return entry[5] if entry.size() > 3 else [entry[2]]


## Meshes a list of visited entries stands for.
static func _entry_rows(visited: Array) -> int:
	var total := 0
	for entry: Array in visited: total += entry[4].size() if entry.size() > 3 else 1
	return total


## Inventory one branch. Members in `inspect` (every chunk when empty) are
## evaluated for eligibility and grouping; other meshes keep their `kept` record.
func _index_branch(branch: Node, root_index: int, inspect: Dictionary, kept: Dictionary, visited: Array = []) -> Dictionary:
	if visited.is_empty(): _visit(branch, visited)
	var explicit := branch.has_meta("batch_region")
	var inventory := {"owner": weakref(branch), "root": root_index, "explicit": explicit,
		"region": branch.get_meta("batch_region") if explicit else Rect2i(), "chunks": {}, "cells": {},
		"meshes": _entry_rows(visited), "members": []}
	var domain: StringName = _roots[root_index].get_meta("batch_domain", &"")
	for entry: Array in visited:
		var chunk: Vector2i = entry[1]
		inventory.chunks[chunk] = true
		if not explicit:
			for cell: Vector2i in _entry_cells(entry): inventory.cells[cell] = chunk
		if entry.size() > 3:
			_index_rows(entry, branch, domain, inventory)
			continue
		var source := entry[0] as MeshInstance3D
		var id := source.get_instance_id()
		if inspect.is_empty() or inspect.has(chunk):
			if not _eligible(source): continue
			var key := _group_key(source, chunk)
			key.insert(1, domain)
			inventory.members.append({"ref": weakref(source), "id": id, "key": key, "chunk": chunk,
				"branch": branch.get_instance_id(), "ordinal": inventory.members.size(),
				"region": inventory.region if explicit else Rect2i(entry[2], Vector2i.ONE)})
		elif kept.has(id):
			var record: Dictionary = kept[id]
			record.ordinal = inventory.members.size()
			inventory.members.append(record)
	return inventory


## One member record for all rows of a grove's part in one chunk.
func _index_rows(entry: Array, branch: Node, domain: StringName, inventory: Dictionary) -> void:
	var grove: Grove = entry[0]
	var chunk: Vector2i = entry[1]
	var part: Dictionary = grove.planting.parts[entry[3]]
	if not grove.is_visible_in_tree() or not _material_supported(part.material) or not _mesh_supported(part.mesh):
		grove.draw_unbatched()
		return
	var region: Rect2i = inventory.region
	if not inventory.explicit:
		region = Rect2i(entry[2], Vector2i.ONE)
		for cell: Vector2i in entry[5]: region = region.merge(Rect2i(cell, Vector2i.ONE))
	inventory.members.append({"ref": weakref(grove),
		# Negative, so it never meets a node's id; the same for every batcher.
		"id": -((grove.serial << 22) | (int(entry[3]) << 14) | ((chunk.x & 127) << 7) | (chunk.y & 127)),
		"key": [chunk, domain, part.mesh.get_instance_id(), _resource_id(part.material), &"rows"], "chunk": chunk,
		"branch": branch.get_instance_id(), "ordinal": inventory.members.size(), "region": region,
		"part": entry[3], "rows": entry[4]})


func _join_members(inventory: Dictionary, dirty: Dictionary) -> void:
	for record: Dictionary in inventory.members:
		if _shared_keys.has(record.key): record.key = _shared_keys[record.key]
		else: _shared_keys[record.key] = record.key
		if not _groups.has(record.key):
			_groups[record.key] = {}
			var chunk: Vector2i = record.key[0]
			if not _chunk_groups.has(chunk): _chunk_groups[chunk] = {}
			_chunk_groups[chunk][record.key] = true
		_groups[record.key][record.id] = record
		dirty[record.key] = true


## A member leaves its group. Sources of touched branches regain their authored
## visibility before inspection; freed sources need nothing restored.
func _leave_member(record: Dictionary, dirty: Dictionary, restore: bool) -> void:
	var members: Dictionary = _groups.get(record.key, {})
	members.erase(record.id)
	if members.is_empty() and _groups.has(record.key):
		_groups.erase(record.key)
		_shared_keys.erase(record.key)
		var listed: Dictionary = _chunk_groups.get(record.key[0], {})
		listed.erase(record.key)
		if listed.is_empty(): _chunk_groups.erase(record.key[0])
	dirty[record.key] = true
	_unhide(record, restore)


## Members compare as the full depth-first collection orders them: root order,
## then the branch's current child index, then the member's ordinal.
static func _member_before(a: Dictionary, b: Dictionary) -> bool:
	if a.root != b.root: return a.root < b.root
	if a.branch_index != b.branch_index: return a.branch_index < b.branch_index
	return a.ordinal < b.ordinal


## The `_member_before` order. Root, child index and ordinal are distinct per
## member, so packing them into one integer and sorting natively gives the same
## total order; out-of-range values use the comparator.
static func _sort_members(live: Array) -> void:
	var keyed: Dictionary = {}
	for record: Dictionary in live:
		var root: int = record.root
		var branch_index: int = record.branch_index
		var ordinal: int = record.ordinal
		if root < 0 or root >= 1 << 20 or branch_index < 0 or branch_index >= 1 << 21 or ordinal < 0 or ordinal >= 1 << 21:
			live.sort_custom(_member_before)
			return
		keyed[(root << 42) | (branch_index << 21) | ordinal] = record
	if keyed.size() != live.size():
		live.sort_custom(_member_before)
		return
	var order := PackedInt64Array(keyed.keys())
	order.sort()
	for i: int in order.size(): live[i] = keyed[order[i]]


func _remake_groups(dirty: Dictionary) -> void:
	var build := _build_groups
	build.call(dirty, null)


func _build_groups(dirty: Dictionary, budget: LoadBudget) -> void:
	var branch_indices: Dictionary = {}
	for key: Array in dirty:
		if budget != null and budget.due(): await budget.next_frame()
		var previous: MultiMeshInstance3D = _batches.get(key)
		var members: Dictionary = _groups.get(key, {})
		var live: Array = []
		for record: Dictionary in members.values():
			var source: Variant = record.ref.get_ref()
			if not is_instance_valid(source) or not _branches.has(record.branch): continue
			live.append(record)
		# A lone mesh stays its own node; a grove has none, so its rows always batch.
		if live.size() < (1 if not live.is_empty() and live[0].has("rows") else _min_members()):
			if previous != null:
				_batches.erase(key)
				_removed.append(previous.get_instance_id())
				remove_child(previous)
				previous.queue_free()
			for record: Dictionary in live: _unhide(record, true)
			continue
		# Members usually join in collection order; an already strictly ascending
		# packed order is the sorted order, so the sort is skipped only then.
		var ascending := true
		var last := -1
		for record: Dictionary in live:
			# A branch's root and child index, looked up once per remake.
			var order: Variant = branch_indices.get(record.branch)
			if order == null:
				var inventory: Dictionary = _branches[record.branch]
				var owner: Variant = inventory.owner.get_ref()
				order = [inventory.root, owner.get_index() if is_instance_valid(owner) else -1]
				branch_indices[record.branch] = order
			var root: int = order[0]
			var branch_index: int = order[1]
			var ordinal: int = record.ordinal
			record.root = root
			record.branch_index = branch_index
			if ascending:
				if root < 0 or root >= 1 << 20 or branch_index < 0 or branch_index >= 1 << 21 or ordinal < 0 or ordinal >= 1 << 21:
					ascending = false
				else:
					var packed := (root << 42) | (branch_index << 21) | ordinal
					if packed <= last: ascending = false
					last = packed
		if not ascending: _sort_members(live)
		# The same key means the same mesh, materials and render state: the
		# batch node is reused and only its instances are replaced.
		_make_member_batch(live, key, previous)


func _eligible(source: MeshInstance3D) -> bool:
	if source.get_meta("mutable_station_name",false): return false
	var suppressed: bool = source.get_meta("batch_suppressed",false)
	var suppressed_visible: bool = suppressed and source.get_parent() is Node3D and source.get_parent().is_visible_in_tree()
	if source.mesh == null or (not source.is_visible_in_tree() and not suppressed_visible):
		return false
	if source.skin != null or not source.skeleton.is_empty() or source.get_blend_shape_count() > 0:
		return false
	# Hiding a mesh node also hides visual descendants. Keep such parent meshes
	# intact so unsupported/singleton child visuals cannot disappear with them.
	if _has_visual_descendant(source):
		return false
	# Negative determinants need per-object cull reversal, not a shared draw.
	if source.global_basis.determinant() <= 0.0 or source.custom_aabb != AABB():
		return false
	if not source.visibility_parent.is_empty() or source.visibility_range_begin != 0.0 or source.visibility_range_end != 0.0:
		return false
	if source.transparency != 0.0 or not _material_supported(source.material_overlay):
		return false
	# Active materials are the instance's override, else its surface override,
	# else the mesh's own surface material. Only the last is shared per mesh.
	if source.material_override != null:
		return _material_supported(source.material_override)
	var mesh := source.mesh
	var has_surface_override := false
	for surface: int in mesh.get_surface_count():
		var override := source.get_surface_override_material(surface)
		if override != null:
			has_surface_override = true
			if not _material_supported(override): return false
	if not has_surface_override: return _mesh_supported(mesh)
	for surface: int in mesh.get_surface_count():
		if source.get_surface_override_material(surface) == null and not _material_supported(mesh.surface_get_material(surface)):
			return false
	return true


func _mesh_supported(mesh: Mesh) -> bool:
	var mesh_id := mesh.get_instance_id()
	if not _mesh_material_support.has(mesh_id):
		var supported := true
		for surface: int in mesh.get_surface_count():
			if not _material_supported(mesh.surface_get_material(surface)):
				supported = false
				break
		_mesh_material_support[mesh_id] = supported
	return _mesh_material_support[mesh_id]


static func _has_visual_descendant(node: Node) -> bool:
	for child: Node in node.get_children():
		if child is VisualInstance3D or _has_visual_descendant(child):
			return true
	return false


static func _material_supported(material: Material) -> bool:
	if material == null:
		return true
	if material is ShaderMaterial:
		# Only unmodified static palm and upland tree crown materials qualify;
		# terrain and network shaders stay unbatched.
		return Palm.is_static_crown_material(material) or Conifer.is_static_crown_material(material)
	if not material is BaseMaterial3D:
		return false
	var base := material as BaseMaterial3D
	# Transparent sorting and billboards need their own draws.
	if base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED or base.billboard_mode != BaseMaterial3D.BILLBOARD_DISABLED:
		return false
	# Casino panels add light in UV space. Their additive pass needs neither
	# per-instance transforms nor transparent sorting when batching at night.
	var panel := base.next_pass as ShaderMaterial
	if panel != null and panel.shader == preload("res://shaders/casino_sign.gdshader"):
		return panel.next_pass == null
	return _material_supported(base.next_pass)


func _group_key(source: MeshInstance3D, chunk: Vector2i) -> Array:
	# Use resource identities and full property values, not a lossy hash or a
	# material color/filename approximation. UVs, normals, LODs and shadow meshes
	# still come from the source mesh resource.
	var key: Array = [chunk, source.mesh.get_instance_id(),
		_resource_id(source.material_override), _resource_id(source.material_overlay)]
	for surface: int in source.mesh.get_surface_count():
		key.append(_resource_id(source.get_surface_override_material(surface)))
	# The same values COPY_PROPERTIES names, read directly in that order.
	key.append(source.layers)
	key.append(source.cast_shadow)
	key.append(source.extra_cull_margin)
	key.append(source.gi_mode)
	key.append(source.gi_lightmap_scale)
	key.append(source.gi_lightmap_texel_scale)
	key.append(source.lod_bias)
	key.append(source.ignore_occlusion_culling)
	key.append(source.transparency)
	return key


static func _resource_id(resource: Resource) -> int:
	return resource.get_instance_id() if resource != null else 0


## Upload sorted live member records as one batch, then hide their sources.
func _make_member_batch(live: Array, key: Array, existing: MultiMeshInstance3D) -> void:
	var first: Node3D = live[0].ref.get_ref()
	var first_part: Dictionary = (first as Grove).planting.parts[live[0].part] if live[0].has("rows") else {}
	var mesh: Mesh = existing.multimesh.mesh if existing != null else first_part.mesh if not first_part.is_empty() else _effective_mesh(first)
	if mesh == null:
		return
	var count := _total_rows(live)
	var relative := global_transform.affine_inverse()
	# A member this batch already uploaded keeps its uploaded transforms: the
	# same record (not merely the same source) was uploaded under the same
	# batcher transform, sources are static once batched, and it is still hidden.
	var previous_transforms: Array[Transform3D] = []
	# Record id -> [record, its first row].
	var previous_index: Dictionary = {}
	if existing != null and existing.get_meta("relative", null) == relative:
		previous_transforms = existing.get_meta("uploaded_transforms", previous_transforms)
		var start := 0
		for record: Dictionary in existing.get_meta("source_records", []):
			previous_index[record.id] = [record, start]
			start += _rows_of(record)
		if start != previous_transforms.size(): previous_index.clear()
	var batch: MultiMesh
	if existing != null:
		batch = existing.multimesh
		batch.instance_count = count
	else:
		batch = MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = mesh
		batch.instance_count = count
	var bounds := AABB()
	var ids := PackedInt64Array()
	ids.resize(count)
	var uploaded_transforms: Array[Transform3D] = []
	uploaded_transforms.resize(count)
	var source_regions: Array[Rect2i] = []
	var seen_regions: Dictionary = {}
	var last_region := Rect2i(-1, -1, -1, -1)
	var source_refs: Array[WeakRef] = []
	source_refs.resize(count)
	var joined: Array = []
	var mesh_bounds := mesh.get_aabb()
	var largest := 0.0
	var member_scale := 0.0
	var i := 0
	for record: Dictionary in live:
		var reference: WeakRef = record.ref
		var source: Node3D = reference.get_ref()
		var in_grove := record.has("rows")
		var rows: PackedInt32Array = record.rows if in_grove else PackedInt32Array()
		var part: Dictionary = (source as Grove).planting.parts[record.part] if in_grove else {}
		var suppressed: bool = source.get_meta("batch_suppressed", false)
		var previous: Variant = previous_index.get(record.id)
		var from: int = previous[1] if previous != null and is_same(previous[0], record) else -1
		if from < 0: joined.append(record)
		# The rows' own scale, measured once per member record.
		var row_scale: float = record.get("scale", -1.0)
		var measure := row_scale < 0.0
		for row: int in (rows.size() if in_grove else 1):
			var transform: Transform3D
			if from >= 0: transform = previous_transforms[from + row]
			else: transform = relative * ((source as Grove).row_transform(part, rows[row]) if in_grove else source.global_transform)
			batch.set_instance_transform(i, _suppressed_transform() if suppressed else transform)
			uploaded_transforms[i] = transform
			var instance_bounds: AABB = transform * mesh_bounds
			bounds = instance_bounds if i == 0 else bounds.merge(instance_bounds)
			if _spatial_size_factor > 0.0: largest = maxf(largest, instance_bounds.get_longest_axis_size())
			if measure:
				var axes := transform.basis.get_scale().abs()
				row_scale = maxf(row_scale, maxf(axes.x, maxf(axes.y, axes.z)))
			ids[i] = record.id
			source_refs[i] = reference
			i += 1
		if measure: record.scale = row_scale
		member_scale = maxf(member_scale, row_scale)
		# Members of one lot are adjacent, so most share the previous region.
		var region: Rect2i = record.region
		if region != last_region:
			last_region = region
			if not seen_regions.has(region):
				seen_regions[region] = true
				source_regions.append(region)
	reused_instances += count - _total_rows(joined)
	batch.custom_aabb = bounds
	var replacement := existing if existing != null else MultiMeshInstance3D.new()
	if existing == null:
		var domain: StringName = key[1]
		replacement.name = "MeshBatch"
		replacement.multimesh = batch
		if not first_part.is_empty():
			replacement.material_override = first_part.material
		else:
			replacement.material_override = first.material_override
			replacement.material_overlay = first.material_overlay
			for property: StringName in COPY_PROPERTIES:
				replacement.set(property, first.get(property))
		replacement.set_meta("chunk", key[0])
		replacement.set_meta("domain", domain)
		replacement.visible = bool(_domain_visibility.get(domain, true)) and not _replaced_chunks.has(key[0])
		if _spatial_chunk_size > 0: replacement.visibility_range_end = _spatial_visibility_end
	# The engine picks a mesh LOD from the instance node's scale, not from the
	# rows' (lots are drawn at 1/16 scale): uncorrected, a batch counts as
	# sixteen times its size and stays at full detail at every distance and
	# zoom. Every batch carries its largest row scale in the LOD bias; the
	# ordinary batches are then held ORDINARY_DETAIL times finer, though never
	# finer than a model drawn at its authored size (palms, street props).
	if member_scale > 0.0:
		var detail := member_scale if _spatial_chunk_size > 0 else minf(1.0, member_scale * ORDINARY_DETAIL)
		replacement.lod_bias = maxf(0.001, (first.lod_bias if first_part.is_empty() else 1.0) * detail)
	if _spatial_chunk_size > 0 and _spatial_size_factor > 0.0 and largest > 0.0:
		# Ranges are measured to the batch's centre: never less than a chunk and a half.
		var reach := maxf(largest * _spatial_size_factor, _spatial_chunk_size * 1.5)
		replacement.visibility_range_end = minf(_spatial_visibility_end, reach) if _spatial_visibility_end > 0.0 else reach
	replacement.set_meta("source_ids", ids)
	replacement.set_meta("source_refs", source_refs)
	replacement.set_meta("source_regions", source_regions)
	replacement.set_meta("uploaded_transforms", uploaded_transforms)
	replacement.set_meta("source_records", live.duplicate())
	replacement.set_meta("relative", relative)
	if existing == null: add_child(replacement)
	_batches[key] = replacement
	_made.append(replacement)
	# Reused members are already hidden and listed under the same reference.
	for record: Dictionary in joined: _hide(record)
	statistics.batched_instances += count
	statistics.batches += 1

## A claimed static vehicle keeps its batch membership and original bounds.
## This is an interaction-time upload of one row, with no frame-time work.
func set_source_visible(source: MeshInstance3D, on: bool) -> void:
	source.set_meta("batch_suppressed",not on)
	var id := source.get_instance_id()
	for batch: MultiMeshInstance3D in _batches.values():
		var ids: PackedInt64Array = batch.get_meta("source_ids")
		var index := ids.find(id)
		if index < 0: continue
		var transforms: Array = batch.get_meta("uploaded_transforms")
		batch.multimesh.set_instance_transform(index,transforms[index] if on else _suppressed_transform())
		source.visible = false
		_made.append(batch)
		_emit_layout()
		return
	source.visible = on

static func _suppressed_transform() -> Transform3D:
	return Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO),Vector3.ZERO)


static func _effective_mesh(source: MeshInstance3D) -> Mesh:
	if source.material_override != null:
		return source.mesh
	var has_override := false
	for surface: int in source.mesh.get_surface_count():
		has_override = has_override or source.get_surface_override_material(surface) != null
	if not has_override:
		return source.mesh
	# Copy the mesh resource only for a surface override; shallow duplication
	# preserves vertex/UV/LOD/shadow data and leaves the source mesh untouched.
	var mesh := source.mesh.duplicate(false) as Mesh
	if mesh == null:
		return null
	for surface: int in mesh.get_surface_count():
		mesh.surface_set_material(surface, source.get_active_material(surface))
	return mesh


## Switch spatial mode on (chunk size in tiles, visibility range in world
## units, 0 for none, and an optional size factor for small models) or off
## (chunk size 0) and rebuild what is batched. Off, batching is exactly the
## ordinary path.
func set_spatial_mode(chunk_size: int, visibility_end: float = 0.0, size_factor: float = 0.0) -> void:
	var size := maxi(chunk_size, 0)
	var end := maxf(visibility_end, 0.0) if size > 0 else 0.0
	var factor := maxf(size_factor, 0.0) if size > 0 else 0.0
	if size == _spatial_chunk_size and end == _spatial_visibility_end and factor == _spatial_size_factor: return
	_spatial_chunk_size = size
	_spatial_visibility_end = end
	_spatial_size_factor = factor
	if not _roots.is_empty() and is_inside_tree(): rebuild(_roots, _requested_chunk_size)


func spatial_chunk_size() -> int:
	return _spatial_chunk_size


## Ordinary batching leaves a lone mesh as it is; spatial mode batches it so
## its visibility range applies.
func _min_members() -> int:
	return 1 if _spatial_chunk_size > 0 else 2


## Visibility changes keep all uploaded geometry and physics bodies.
func set_domain_visible(domain: StringName, on: bool) -> void:
	_domain_visibility[domain] = on
	for batch: Node in get_children():
		if batch.get_meta("domain", &"") == domain:
			batch.visible = on and not _replaced_chunks.has(batch.get_meta("chunk"))


## The chunk size of the finished batches, in tiles.
func chunk_size() -> int:
	return _chunk_size


## Hide a chunk's batches while another layout draws the same rows
## (CityLocalBatches3D), or show them again. They stay built and current.
func set_chunk_replaced(chunk: Vector2i, replaced: bool) -> void:
	if replaced == _replaced_chunks.has(chunk): return
	if replaced: _replaced_chunks[chunk] = true
	else: _replaced_chunks.erase(chunk)
	for key: Array in _chunk_groups.get(chunk, {}):
		var batch: MultiMeshInstance3D = _batches.get(key)
		if batch != null: batch.visible = not replaced and bool(_domain_visibility.get(batch.get_meta("domain", &""), true))
