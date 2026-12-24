# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Procedural 3D road, rail, power and landscape surfaces laid over the city terrain.
class_name CityNetworks3D
extends Node3D

const LoadBudget := preload("res://scripts/view/loading_frame_budget.gd")
const NativePhysics := preload("res://scripts/view/city_network_physics_native.gd")

## Tile units, shared with the Explore tunnel track and 16 m-scale carriages.
const RAIL_HALF_GAUGE := .065
const RAIL_HEAD_WIDTH := .011
const RAIL_SLEEPER_WIDTH := .235

var _regions: Dictionary = {}
var _region_inputs: Dictionary = {}
var _region_initialized := false
var _faces := PackedVector3Array()
var _colors := PackedColorArray()
var _cells: Array[Vector2i] = []
var _deck_profiles: Dictionary = {}
var _approach_profiles: Dictionary = {}
## One detached input set for completed global profiles; clear expires it.
var _profile_state: Array = []
const HighwayGrades := preload("res://scripts/view/city_highway_grades_3d.gd")
const BridgeApproaches := preload("res://scripts/view/city_bridge_approaches_3d.gd")
var _road_tunnels: Dictionary = {}
var _drawing_tunnel := false
var _tunnel_faces := PackedVector3Array()
var _tunnel_colors := PackedColorArray()
var _tunnel_cells: Array[Vector2i] = []
var _tunnel_shell_faces := PackedVector3Array()
var _tunnel_shell_colors := PackedColorArray()
var _tunnel_shell_cells: Array[Vector2i] = []
const TUNNEL_RENDER_LAYER := 128
const RoadTunnels := preload("res://scripts/view/city_road_tunnels_3d.gd")
const TunnelFinish := preload("res://shaders/city_road_tunnel_finish.gdshader")
var _highway_stencils: Dictionary = {}
var _box_meshes: Dictionary = {}
## Box sizes this layer emitted, and (on the owner) how many live region
## layers use each shared size, so replaced regions release unused meshes.
var _box_sizes_used: Dictionary = {}
var _box_mesh_users: Dictionary = {}
var _structure_materials: Dictionary = {}
## Vegetation zones resolved once per update; tree tiles read it per cell.
var _vegetation: Dictionary = {}
var _vegetation_levels := PackedByteArray()
enum PhysicalRole { DETAIL, VERGE, SHOULDER, FLOOR, OBSTACLE }
## Packed physical patch records in emission order: two cell integers, one
## group, one role, one depth and three triangle points per patch. Packed
## storage avoids one Dictionary per surface triangle; physical_patches_in()
## materializes ordered records on demand.
var _physical_cells := PackedInt32Array()
var _physical_groups := PackedInt32Array()
var _physical_roles := PackedInt32Array()
var _physical_depths := PackedFloat64Array()
var _physical_triangles := PackedVector3Array()
var _physical_boxes: Array[Dictionary] = []
var _physical_obstacles := PackedVector3Array()
var _physical_cache: Dictionary = {}
## Exact incremental resolution over region layers (root only); regions rebuilt
## since the last resolution are named in _physical_dirty. Tests may disable it
## to compare with a full resolution.
const PhysicsIncremental := preload("res://scripts/view/city_network_physics_incremental.gd")
static var incremental_physics := true
var _physics_incremental: RefCounted = null
var _physical_dirty: Dictionary = {}
const Grove := preload("res://scripts/view/city_grove_3d.gd")
## Trees of the region being emitted; one grove node holds them once finished.
var _planting: Grove.Planting = null
## Shared profile revision these decks/approaches were copied from.
var _deck_revision := -1
## Per-cell emission records of a region layer, in row-major visiting order:
## _span_index maps each visited cell to its record (-1: an empty cell that
## emits nothing); a record holds the size of every output array after the
## cell (SPAN_ARRAYS order plus the node spec list) and [entering group,
## entering depth, exit group, exit depth, highway blocks drawn]. A rebuilt region copies the spans of
## cells whose emission inputs cannot have changed and replays their node
## specs, which produces the same arrays and the same nodes as emitting them.
var _span_index := PackedInt32Array()
var _span_ends := PackedInt32Array()
var _span_states: Array = []
var _node_specs: Array = []
## Root: incremented whenever the deck, approach or tunnel profiles that
## region layers read change content; layers record their build generation.
var _profile_generation := 0
## How many on-ramp tiles are drawn in full detail. A detailed ramp is a dense
## curved grid with its slab, barriers and pier: about 8,700 triangles and two
## megabytes. The largest included city has 140 ramp tiles. Ramp tiles past
## this many, in row-major order, are drawn as a plain ribbon over the same
## surface, so the cost of a map filled with ramps stays bounded.
static var ramp_detail_budget := 384
## Row-major index of the first ramp tile drawn plain: -1 until known, the
## cell count while every ramp is detailed.
var _ramp_plain_from := -1
static var _onramp_table := PackedByteArray()
var _built_generation := -1
## Observational: cells copied and emitted by the last region rebuilds.
var reused_cells := 0
var emitted_cells := 0
## Tests may disable span reuse to compare with fresh emission.
static var cell_reuse := true
## A cell's emission reads inputs within REUSE_HALO cells (region inputs keep
## a three-cell halo; a highway block anchor reads its 2x2 block's halo).
const REUSE_HALO := 4
enum CellDependency { NONE, ROAD_JUNCTIONS, ALL }
const SPAN_ARRAYS := 16
var _physical_group := 0
var _physical_depth := 0.0
## Pure local clipping templates: city height and transforms are sampled anew.
var _curved_templates: Dictionary = {}
## Build-local terrain facets: shared dry corners and their diagonal choice per
## cell. Filled only inside one synchronous _build_region and cleared after it,
## matching the read-only ground sampling scope.
var _facets: Dictionary = {}
## Memoized network masks; the mask of a (code, family) pair is constant.
static var _network_masks := PackedInt32Array()
const PIVOTS := {3: Vector2(1, 0), 6: Vector2(1, 1), 12: Vector2(0, 1), 9: Vector2(0, 0)}
const ANGLES := {3: PI, 6: -PI / 2.0, 12: 0.0, 9: PI / 2.0}
const BEND_START := {3: Vector2.LEFT, 6: Vector2.UP, 12: Vector2.RIGHT, 9: Vector2.DOWN}
const BEND_END := {3: Vector2.DOWN, 6: Vector2.LEFT, 12: Vector2.UP, 9: Vector2.RIGHT}
const PortalProfile := preload("res://scripts/view/city_portal_3d.gd")
const HighwayHeight := preload("res://scripts/view/city_highway_height_3d.gd")
const HIGHWAY_LANE_DIVIDER := Color(0.94, 0.94, 0.90)
const ROAD_WIDTH := 0.60
## A ramp is one-way and carries a single lane: RAMP_LANE_WIDTH of travel lane
## centred in the road-width pavement, paved shoulders either side of it,
## each lane edge marked by a solid white line.
const RAMP_LANE_WIDTH := 0.40
const RAMP_EDGE_LINE := 0.016
const RAMP_SHOULDER := Color(0.47, 0.49, 0.50)
## Distribution poles at Explore scale (1 tile = 16 m): about 6.7 m to the
## wire over their own surface, a 0.38 m timber pole and a thin conductor.
const POWER_WIRE_HEIGHT := 0.42
const POWER_POLE_WIDTH := 0.024
const POWER_WIRE_WIDTH := 0.015
const POWER_WIRE_COLOR := Color(0.23, 0.22, 0.21)
## Lines cross highways beneath the elevated deck: 0.56 m under the soffit,
## still about 3.9 m over the ground. The last pole before the highway
## carries the wire down to that height.
const POWER_UNDERPASS_CLEARANCE := 0.035
## 6.08 metres at the Explore scale: clear tall traffic without cliff-like ramps.
const HIGHWAY_ELEVATION := 0.38
## Bridge drawing offsets are measured relative to the resolved span profile.
const BRIDGE_REFERENCE_ELEVATION := 0.65
## Elevated highway and ramp slabs: 1.5 m of concrete below the shoulder, the
## same depth their physical decks already have, so piers meet the soffit.
const DECK_DEPTH := 0.095
const DECK_SOFFIT := Color(0.52, 0.50, 0.46)
const DECK_FASCIA := Color(0.66, 0.64, 0.58)
## Concrete safety-shape barriers, about 0.9 m tall: edge barriers stand just
## inside each open deck edge and a wider median splits paired carriageways.
const BARRIER := Color(0.79, 0.77, 0.71)
const BARRIER_HEIGHT := 0.055
const BARRIER_WIDTH := 0.022
const MEDIAN_WIDTH := 0.034
const BARRIER_INSET := 0.002
## Collision rises vertically from each barrier's traffic face to above any
## road vehicle's roof: a car scrapes along it instead of climbing the slope.
const BARRIER_GUARD_HEIGHT := 0.14
## Cross-sections as (inward offset, height). Edge barriers rise from their
## outer face; medians are centred on their line. The open bottom edge sits
## slightly below the deck surface.
const EDGE_BARRIER := [Vector2(0, -0.004), Vector2(0, BARRIER_HEIGHT), Vector2(BARRIER_WIDTH * 0.55, BARRIER_HEIGHT),
	Vector2(BARRIER_WIDTH, BARRIER_HEIGHT * 0.3), Vector2(BARRIER_WIDTH, -0.004)]
const MEDIAN_BARRIER := [Vector2(-MEDIAN_WIDTH * 0.5, -0.004), Vector2(-MEDIAN_WIDTH * 0.5, BARRIER_HEIGHT * 0.3),
	Vector2(-MEDIAN_WIDTH * 0.2, BARRIER_HEIGHT), Vector2(MEDIAN_WIDTH * 0.2, BARRIER_HEIGHT),
	Vector2(MEDIAN_WIDTH * 0.5, BARRIER_HEIGHT * 0.3), Vector2(MEDIAN_WIDTH * 0.5, -0.004)]


## Connections encoded by one visible tile, including slopes and crossings.
static func network_mask(code: int, family: int) -> int:
	if _network_masks.is_empty():
		_network_masks.resize(Buildings.COUNT * 8)
		_network_masks.fill(-1)
	var key := (code << 3) | (family & 7)
	if code < 0 or code >= Buildings.COUNT or family < 0 or family > 7:
		return _network_mask_uncached(code, family)
	var cached := _network_masks[key]
	if cached >= 0: return cached
	var result := _network_mask_uncached(code, family)
	_network_masks[key] = result
	return result


static func _network_mask_uncached(code: int, family: int) -> int:
	if family == NetworkShapes.Family.HIGHWAY:
		match code:
			NetworkShapes.HIGHWAY_NS_ROAD_EW, NetworkShapes.HIGHWAY_NS_RAIL_EW, NetworkShapes.HIGHWAY_NS_POWER_EW, NetworkShapes.HIGHWAY_SLOPE_N, NetworkShapes.HIGHWAY_SLOPE_S:
				return NetworkShapes.NORTH | NetworkShapes.SOUTH
			NetworkShapes.HIGHWAY_EW_ROAD_NS, NetworkShapes.HIGHWAY_EW_RAIL_NS, NetworkShapes.HIGHWAY_EW_POWER_NS, NetworkShapes.HIGHWAY_SLOPE_W, NetworkShapes.HIGHWAY_SLOPE_E:
				return NetworkShapes.EAST | NetworkShapes.WEST
	var result := 0
	for mask: int in range(16):
		if NetworkShapes.shape_id(family, mask) == code:
			result = mask
	if result != 0:
		return result
	var axis := NetworkShapes.axis_for(code, family)
	if axis == NetworkShapes.AXIS_EW:
		return NetworkShapes.EAST | NetworkShapes.WEST
	if axis == NetworkShapes.AXIS_NS:
		return NetworkShapes.NORTH | NetworkShapes.SOUTH
	if family == NetworkShapes.Family.HIGHWAY:
		for mask: int in range(16):
			if NetworkShapes.highway_id(mask) == code:
				result = mask
	return result if result != 0 else NetworkShapes.NORTH | NetworkShapes.SOUTH


## Remove the last projection, leaving city data untouched.
func clear() -> void:
	_profile_state = []
	_ramp_plain_from = -1
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	_regions.clear()
	_region_inputs.clear()
	_region_initialized = false
	_faces.clear()
	_colors.clear()
	_cells.clear()
	_tunnel_shell_faces.clear()
	_tunnel_shell_colors.clear()
	_tunnel_shell_cells.clear()
	_tunnel_faces.clear()
	_tunnel_colors.clear()
	_tunnel_cells.clear()
	_road_tunnels.clear()
	_drawing_tunnel = false
	_deck_profiles.clear()
	_approach_profiles.clear()
	_highway_stencils.clear()
	_box_meshes.clear()
	_box_sizes_used.clear()
	_box_mesh_users.clear()
	_structure_materials.clear()
	clear_physical_patches()
	_physical_boxes.clear()
	_physical_obstacles.clear()
	_physical_cache.clear()
	_physical_dirty.clear()
	if _physics_incremental != null: _physics_incremental.reset()
	_deck_revision = -1
	_physical_group = 0
	_physical_depth = 0.0
	_curved_templates.clear()
	_facets.clear()


## Project every surface network; crossings draw both families.
func rebuild(city: City) -> void:
	clear()
	_vegetation = VegetationZones.resolve(city)
	_vegetation_levels = VegetationZones.level_table(_vegetation)
	_prepare_bridge_decks(city)
	_road_tunnels = RoadTunnels.profiles(city)
	_ramp_plain_from = _first_plain_ramp(city)
	_build_region(city, Rect2i(0, 0, City.WIDTH, City.HEIGHT))
	_update_tunnel_light()


func _build_region(city: City, region: Rect2i, previous: CityNetworks3D = null, changed_cells: Dictionary = {}) -> void:
	var build := _emit_region
	build.call(city, region, previous, changed_cells, null)


func _emit_region(city: City, region: Rect2i, previous: CityNetworks3D, changed_cells: Dictionary, budget: LoadBudget) -> void:
	var drawn_blocks: Dictionary = {}
	var reuse := previous != null and previous._span_index.size() == region.get_area()
	_span_index = PackedInt32Array()
	_span_ends = PackedInt32Array()
	_span_states = []
	_node_specs = []
	reused_cells = 0
	emitted_cells = 0
	var visit := 0
	var affected := _affected_cells(changed_cells) if reuse else {}
	var codes := city.building.data
	for y: int in range(region.position.y, region.end.y):
		if budget != null and budget.due(): await budget.next_frame()
		for x: int in range(region.position.x, region.end.x):
			var cell := Vector2i(x, y)
			# Empty ground and developed lots without a bore emit nothing and
			# leave the drawing state untouched.
			var code: int = codes[y * City.WIDTH + x]
			if (code == Buildings.NONE or code >= Buildings.RES_1X1_FIRST) and not _road_tunnels.has(cell):
				_span_index.append(-1)
				visit += 1
				continue
			var entering := [_physical_group, _physical_depth]
			var record: int = previous._span_index[visit] if reuse else -1
			var dependency: int = affected.get(cell, CellDependency.NONE)
			var rebuild_cell := dependency == CellDependency.ALL or (dependency == CellDependency.ROAD_JUNCTIONS \
				and NetworkShapes.is_plain_road(code) and network_mask(code, NetworkShapes.Family.ROAD) in [7, 11, 13, 14, 15])
			if record >= 0 and not rebuild_cell and previous._span_states[record][0] == _physical_group and previous._span_states[record][1] == _physical_depth:
				_copy_cell(city, previous, record)
				for block: Vector2i in previous._span_states[record][4]: drawn_blocks[block] = true
				_record_cell(entering, previous._span_states[record][4])
				reused_cells += 1
				visit += 1
				continue
			emitted_cells += 1
			if budget != null and budget.live and budget.due(): await budget.next_frame()
			var blocks_before := drawn_blocks.size()
			_emit_cell(city, region, cell, drawn_blocks)
			var drawn: Array = []
			if drawn_blocks.size() != blocks_before: drawn = drawn_blocks.keys().slice(blocks_before)
			_record_cell(entering, drawn)
			visit += 1
	if budget != null and budget.live and budget.due(): await budget.next_frame()
	_finish_region()


## Size of every recorded output array, in SPAN_ARRAYS order.
func _span_arrays() -> Array:
	return [_faces, _colors, _cells, _tunnel_faces, _tunnel_colors, _tunnel_cells, _tunnel_shell_faces, _tunnel_shell_colors, _tunnel_shell_cells,
		_physical_cells, _physical_groups, _physical_roles, _physical_depths, _physical_triangles, _physical_boxes, _physical_obstacles]


func _record_cell(entering: Array, blocks: Array) -> void:
	_span_index.append(_span_states.size())
	for array: Variant in _span_arrays(): _span_ends.append(array.size())
	_span_ends.append(_node_specs.size())
	_span_states.append([entering[0], entering[1], _physical_group, _physical_depth, blocks])


## Appends one previously emitted cell record: its array spans, then its nodes.
func _copy_cell(city: City, previous: CityNetworks3D, visit: int) -> void:
	var width := SPAN_ARRAYS + 1
	var arrays := _span_arrays()
	var sources := previous._span_arrays()
	for k: int in SPAN_ARRAYS:
		var begin: int = previous._span_ends[(visit-1)*width+k] if visit > 0 else 0
		var end: int = previous._span_ends[visit*width+k]
		if end > begin: arrays[k].append_array(sources[k].slice(begin, end))
	var first: int = previous._span_ends[(visit-1)*width+SPAN_ARRAYS] if visit > 0 else 0
	for i: int in range(first, previous._span_ends[visit*width+SPAN_ARRAYS]):
		var spec: Array = previous._node_specs[i]
		match spec[0]:
			&"box": _box(spec[1], spec[2], spec[3], false)
			&"beam":
				var group := _physical_group
				_physical_group = spec[5]
				_beam(spec[1], spec[2], spec[3], spec[4], false)
				_physical_group = group
			&"trees": _trees(city, spec[1], spec[2], spec[3])
			&"rubble": _rubble(city, spec[1], spec[2])
	_physical_group = previous._span_states[visit][2]
	_physical_depth = previous._span_states[visit][3]


static func _affected_cells(changed_cells: Dictionary) -> Dictionary:
	var result: Dictionary = {}
	for cell: Vector2i in changed_cells:
		result[cell] = CellDependency.ALL
		var dependency: int = changed_cells[cell]
		if dependency == CellDependency.NONE: continue
		var reach := 3 if dependency == CellDependency.ROAD_JUNCTIONS else REUSE_HALO
		for dy: int in range(-reach, reach + 1):
			for dx: int in range(-reach, reach + 1):
				var neighbor := cell + Vector2i(dx, dy)
				result[neighbor] = maxi(dependency, int(result.get(neighbor, CellDependency.NONE)))
	return result


## Cells whose region input record differs (codes, flags, corners, heights,
## terrain, floods, subway masks, or a touching terrain vertex). The value
## says whether neighboring network cells can read the changed inputs.
static func _changed_input_cells(region: Rect2i, old: Array, now: Array) -> Dictionary:
	var result: Dictionary = {}
	var bounds := region.grow(3).intersection(Rect2i(0,0,City.WIDTH,City.HEIGHT))
	var old_cells: PackedInt32Array = old[0]
	var cells: PackedInt32Array = now[0]
	if old_cells.size() != cells.size() or (old[1] as PackedByteArray).size() != (now[1] as PackedByteArray).size():
		for y: int in range(bounds.position.y, bounds.end.y):
			for x: int in range(bounds.position.x, bounds.end.x): result[Vector2i(x, y)] = CellDependency.ALL
		return result
	var row := bounds.size.x * 7
	for y: int in bounds.size.y:
		if old_cells.slice(y*row, (y+1)*row) == cells.slice(y*row, (y+1)*row): continue
		for x: int in bounds.size.x:
			var at := (y*bounds.size.x+x)*7
			if old_cells.slice(at, at+7) == cells.slice(at, at+7): continue
			var dependency := CellDependency.ALL
			if old_cells.slice(at+3, at+7) == cells.slice(at+3, at+7):
				var before := old_cells[at]
				var after := cells[at]
				var before_cover := before < Buildings.POWER_LINE_FIRST
				var after_cover := after < Buildings.POWER_LINE_FIRST
				if before_cover and after_cover:
					dependency = CellDependency.NONE
				elif (before_cover or NetworkShapes.is_plain_road(before)) and (after_cover or NetworkShapes.is_plain_road(after)):
					# Only the diagonal continuation rule can read a neighbor's
					# plain road shape. Elevated roads and rail have their own codes.
					dependency = CellDependency.ROAD_JUNCTIONS
			result[bounds.position + Vector2i(x, y)] = dependency
	var old_vertices: PackedByteArray = old[1]
	var vertices: PackedByteArray = now[1]
	if old_vertices != vertices:
		var columns := bounds.size.x + 1
		for v: int in vertices.size():
			if old_vertices[v] == vertices[v]: continue
			for dy: int in [-1, 0]:
				for dx: int in [-1, 0]: result[bounds.position + Vector2i(v % columns + dx, v / columns + dy)] = CellDependency.ALL
	return result


func _emit_cell(city: City, region: Rect2i, cell: Vector2i, drawn_blocks: Dictionary) -> void:
	var x := cell.x
	var y := cell.y
	if _road_tunnels.has(cell): _road_tunnel(city,cell,_road_tunnels[cell])
	var code := city.building.at(x, y)
	if code == Buildings.NONE or code >= Buildings.RES_1X1_FIRST:
		return
	if code < Buildings.POWER_LINE_FIRST:
		if code >= Buildings.TREES_1:
			if _vegetation_levels.is_empty(): _vegetation_levels = VegetationZones.level_table(VegetationZones.resolve(city))
			_trees(city, cell, code, _vegetation_levels[city.ground_height(x, y)])
		else:
			_rubble_ground(city, cell, code)
			_rubble(city, cell, code)
		return
	if NetworkShapes.is_onramp(code):
		_ramp(city, cell, code)
		return
	if NetworkShapes.is_tunnel(code) or NetworkShapes.is_subway_portal(code):
		if not _road_tunnels.has(cell): _portal(city, cell)
		return
	if code >= NetworkShapes.HIGHWAY_CORNER_NE and code <= NetworkShapes.HIGHWAY_JUNCTION:
		var block := highway_footprint(city, cell, code)
		if block.x >= 0:
			if region.has_point(block) and not drawn_blocks.has(block):
				_highway_block(city, block, code)
				drawn_blocks[block] = true
			return
	var bridge := _deck_profiles.has(cell)
	if bridge:
		_bridge_structure(city, cell, code)
	elif NetworkShapes.is_highway(code):
		var mask := network_mask(code,NetworkShapes.Family.HIGHWAY)
		var center := Vector2(.5,.5)
		if mask in [3,6,9,12]:
			center = PIVOTS[mask]+(BEND_START[mask]+BEND_END[mask])*.25
		_highway_supports(city, cell, code, center)
	for family: int in [NetworkShapes.Family.ROAD, NetworkShapes.Family.RAIL, NetworkShapes.Family.HIGHWAY, NetworkShapes.Family.POWER]:
		if not NetworkShapes.in_family(code, family):
			continue
		var mask := network_mask(code, family)
		if bridge:
			mask = NetworkShapes.EAST | NetworkShapes.WEST if _deck_profiles[cell].ew else NetworkShapes.NORTH | NetworkShapes.SOUTH
		var elevation := BRIDGE_REFERENCE_ELEVATION if bridge else HIGHWAY_ELEVATION if family == NetworkShapes.Family.HIGHWAY else 0.04
		if family == NetworkShapes.Family.RAIL:
			elevation += 0.015
		_draw_network(city, cell, family, mask, elevation)
	if not bridge and NetworkShapes.is_highway(code):
		_highway_deck(city, cell, code)


func _finish_region() -> void:
	_facets.clear()
	if not _faces.is_empty():
		var node := MeshInstance3D.new()
		node.mesh = CityGeometry3D.mesh_from_faces(_faces, _colors, 0.025, CityGeometry3D.SurfaceKind.NETWORK)
		add_child(node)
	if not _tunnel_faces.is_empty():
		var node := MeshInstance3D.new()
		node.name = "RoadTunnelSurface"
		node.layers = TUNNEL_RENDER_LAYER
		node.mesh = CityGeometry3D.mesh_from_faces(_tunnel_faces,_tunnel_colors,.025,CityGeometry3D.SurfaceKind.NETWORK)
		add_child(node)
		_faces.append_array(_tunnel_faces)
		_colors.append_array(_tunnel_colors)
		_cells.append_array(_tunnel_cells)

	if not _tunnel_shell_faces.is_empty():
		var node := MeshInstance3D.new()
		node.name = "RoadTunnelShell"
		node.layers = TUNNEL_RENDER_LAYER
		node.mesh = CityGeometry3D.mesh_from_faces(_tunnel_shell_faces,_tunnel_shell_colors)
		# Concrete uses world-aligned texture at the Explore scale. One shared
		# finish keeps grain continuous across cells and batching boundaries.
		var material := _structure_materials.get(&"road_tunnel_shell") as ShaderMaterial
		if material == null:
			material = ShaderMaterial.new()
			material.shader = TunnelFinish
			_structure_materials[&"road_tunnel_shell"] = material
		node.material_override = material
		add_child(node)
		_faces.append_array(_tunnel_shell_faces)
		_colors.append_array(_tunnel_shell_colors)
		_cells.append_array(_tunnel_shell_cells)
	if _planting != null:
		add_child(Grove.new(_planting))
		_planting = null


func _update_tunnel_light() -> void:
	var light := get_node_or_null("RoadTunnelFill") as DirectionalLight3D
	if _road_tunnels.is_empty():
		if light != null:
			remove_child(light)
			light.queue_free()
		return
	if light != null: return
	light = DirectionalLight3D.new()
	light.name = "RoadTunnelFill"
	light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	light.light_cull_mask = TUNNEL_RENDER_LAYER
	light.light_energy = .65
	light.shadow_enabled = false
	light.rotation_degrees = Vector3(-65,25,0)
	add_child(light)


## Compare whole-span profiles before region work: a distant bank can change
## every bridge deck/cable along that span, even across several chunks.
func update_regions(city: City, requested: Array[Rect2i], chunk_size: int = 16) -> Array[Rect2i]:
	# With no budget the shared implementation completes synchronously.
	var update := _update_regions
	return update.call(city, requested, chunk_size, null)


func update_regions_during_loading(city: City, requested: Array[Rect2i], chunk_size: int, budget: LoadBudget) -> Array[Rect2i]:
	return await _update_regions(city, requested, chunk_size, budget)


func _update_regions(city: City, requested: Array[Rect2i], chunk_size: int, budget: LoadBudget) -> Array[Rect2i]:
	var next_profile_state := _profile_inputs(city)
	_vegetation = VegetationZones.resolve(city)
	_vegetation_levels = VegetationZones.level_table(_vegetation)
	var profiles_changed := next_profile_state != _profile_state
	var old_profiles := _deck_profiles
	var old_approaches := _approach_profiles
	var old_tunnels := _road_tunnels
	if profiles_changed:
		# Own a copy: clear() empties this table while the view retains its state.
		if _profile_state.is_empty() or _tunnels_affected(_profile_state, next_profile_state):
			_road_tunnels = CityGeometry3D.road_tunnel_profiles(city).duplicate(true)
			if _road_tunnels != old_tunnels: _profile_generation += 1
		# Shared profiles reused exactly (same revision) keep this layer's
		# copies; a cleared or fresh layer, or one given another City
		# instance, always prepares its own.
		shared_bridge_profiles(city)
		if _profile_state.is_empty() or _deck_revision != _shared_profile_revision or _profile_state[0] != next_profile_state[0]:
			old_profiles = _deck_profiles.duplicate(true)
			_deck_profiles.clear()
			_prepare_bridge_decks(city)
			if _deck_profiles != old_profiles or _approach_profiles != old_approaches: _profile_generation += 1
		_profile_state = next_profile_state
	var dirty: Dictionary = {}
	var previous_inputs: Dictionary = {}
	# Ramp tiles that moved across the detail budget are drawn again, whole.
	var plain_from := _first_plain_ramp(city)
	if _region_initialized and plain_from != _ramp_plain_from and _ramp_plain_from >= 0:
		_profile_generation += 1
		var codes := city.building.data
		for at: int in range(mini(plain_from, _ramp_plain_from), mini(maxi(plain_from, _ramp_plain_from), codes.size())):
			if not NetworkShapes.is_onramp(codes[at]): continue
			var origin := Vector2i(at % City.WIDTH / chunk_size, at / City.WIDTH / chunk_size) * chunk_size
			dirty[origin] = Rect2i(origin, Vector2i.ONE * chunk_size)
	_ramp_plain_from = plain_from
	for region: Rect2i in requested:
		var inputs := _network_inputs(city, region, _vegetation_levels)
		if _region_inputs.get(region.position, []) == inputs: continue
		if _region_inputs.has(region.position): previous_inputs[region.position] = _region_inputs[region.position]
		_region_inputs[region.position] = inputs
		var old: CityNetworks3D = _regions.get(region.position)
		if old == null or not old._faces.is_empty() or old.get_child_count() > 0 or _contains_network(city, region):
			dirty[region.position] = region
	for cell: Vector2i in old_profiles:
		if old_profiles[cell] != _deck_profiles.get(cell, {}):
			var origin := Vector2i(cell.x / chunk_size, cell.y / chunk_size) * chunk_size
			dirty[origin] = Rect2i(origin, Vector2i.ONE * chunk_size)
	for cell: Vector2i in _deck_profiles:
		if _deck_profiles[cell] != old_profiles.get(cell, {}):
			var origin := Vector2i(cell.x / chunk_size, cell.y / chunk_size) * chunk_size
			dirty[origin] = Rect2i(origin, Vector2i.ONE * chunk_size)
	for collection: Dictionary in [old_approaches,_approach_profiles]:
		for cell: Vector2i in collection:
			if old_approaches.get(cell,{}) == _approach_profiles.get(cell,{}): continue
			var origin := Vector2i(cell.x/chunk_size,cell.y/chunk_size)*chunk_size
			dirty[origin] = Rect2i(origin,Vector2i.ONE*chunk_size)
	# A broken bore or a changed distant mouth invalidates every affected cell.
	for collection: Dictionary in [old_tunnels,_road_tunnels]:
		for cell: Vector2i in collection:
			if old_tunnels.get(cell,{}) == _road_tunnels.get(cell,{}): continue
			var origin := Vector2i(cell.x/chunk_size,cell.y/chunk_size)*chunk_size
			dirty[origin] = Rect2i(origin,Vector2i.ONE*chunk_size)
	if not _region_initialized:
		_faces.clear()
		_colors.clear()
		_cells.clear()
		for child: Node in get_children():
			remove_child(child)
			child.queue_free()
		_regions.clear()
		_box_mesh_users.clear()
		_box_meshes.clear()
		for y: int in range(0, City.HEIGHT, chunk_size):
			for x: int in range(0, City.WIDTH, chunk_size):
				var origin := Vector2i(x,y)
				dirty[origin] = Rect2i(origin, Vector2i.ONE * chunk_size)
		_region_initialized = true
	if dirty.is_empty(): return []
	for origin: Vector2i in dirty:
		var region_inputs := _network_inputs(city, dirty[origin], _vegetation_levels)
		if not previous_inputs.has(origin) and _region_inputs.has(origin): previous_inputs[origin] = _region_inputs[origin]
		_region_inputs[origin] = region_inputs
		var released: Dictionary = {}
		var previous: CityNetworks3D = null
		var old: CityNetworks3D = _regions.get(origin)
		if old != null:
			released = old._box_sizes_used
			if cell_reuse and old._built_generation == _profile_generation and previous_inputs.has(origin): previous = old
		var region_layer := CityNetworks3D.new()
		region_layer.set_meta("batch_region", dirty[origin])
		# A region layer is replaced whole when its inputs change; its meshes and
		# palm shells never move afterwards, so batching and ceilings scan it once.
		region_layer.set_meta("batch_immutable", true)
		region_layer._deck_profiles = _deck_profiles
		region_layer._approach_profiles = _approach_profiles
		region_layer._road_tunnels = _road_tunnels
		region_layer._ramp_plain_from = _ramp_plain_from
		# Mesh and material resources are shared across region chunks so
		# the 32-cell GPU batcher can merge equivalent neighboring structures.
		region_layer._box_meshes = _box_meshes
		region_layer._structure_materials = _structure_materials
		region_layer._vegetation = _vegetation
		region_layer._vegetation_levels = _vegetation_levels
		region_layer._built_generation = _profile_generation
		var changed_cells: Dictionary = {}
		if previous != null: changed_cells = _changed_input_cells(dirty[origin], previous_inputs[origin], region_inputs)
		if budget != null and (budget.live or previous == null):
			await region_layer._emit_region(city, dirty[origin], previous, changed_cells, budget)
		else:
			region_layer._build_region(city, dirty[origin], previous, changed_cells)
		# Publish the finished region as a unit. During a live refresh, the
		# previous roads and their sources still draw while the new ones yield.
		if old != null:
			remove_child(old)
			old.queue_free()
		add_child(region_layer)
		_regions[origin] = region_layer
		for size: Vector3 in region_layer._box_sizes_used:
			_box_mesh_users[size] = int(_box_mesh_users.get(size, 0)) + 1
		for size: Vector3 in released:
			var users := int(_box_mesh_users.get(size, 0)) - 1
			if users > 0:
				_box_mesh_users[size] = users
			else:
				_box_mesh_users.erase(size)
				_box_meshes.erase(size)
		if budget != null and budget.due(): await budget.next_frame()
	for origin: Vector2i in dirty: _physical_dirty[origin] = true
	# Resolve physical surfaces globally to cancel shared deck boundaries. Region
	# splitting must never introduce an invisible wall at a chunk boundary.
	var previous_patches: Array = [_physical_cells, _physical_groups, _physical_roles, _physical_depths, _physical_triangles, _physical_boxes, _physical_obstacles]
	var previous_cache := _physical_cache
	_physical_cells = PackedInt32Array()
	_physical_groups = PackedInt32Array()
	_physical_roles = PackedInt32Array()
	_physical_depths = PackedFloat64Array()
	_physical_triangles = PackedVector3Array()
	_physical_boxes = []
	_physical_obstacles = PackedVector3Array()
	_physical_cache = {}
	var origins: Array = _regions.keys()
	origins.sort_custom(func(a: Vector2i,b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
	for origin: Vector2i in origins:
		var part: CityNetworks3D = _regions[origin]
		_physical_cells.append_array(part._physical_cells)
		_physical_groups.append_array(part._physical_groups)
		_physical_roles.append_array(part._physical_roles)
		_physical_depths.append_array(part._physical_depths)
		_physical_triangles.append_array(part._physical_triangles)
		_physical_boxes.append_array(part._physical_boxes)
		_physical_obstacles.append_array(part._physical_obstacles)
	# A region rebuilt for visual-only changes (palms, colours) leaves every
	# physical input unchanged, so the resolved surfaces stay valid.
	if not previous_cache.is_empty() and [_physical_cells, _physical_groups, _physical_roles, _physical_depths, _physical_triangles, _physical_obstacles] == [previous_patches[0], previous_patches[1], previous_patches[2], previous_patches[3], previous_patches[4], previous_patches[6]]:
		_physical_cache = previous_cache
		# Boxes pass through the resolver unchanged; floors and obstacles depend
		# only on the identical patches and obstacle inputs.
		if _physical_boxes != previous_patches[5]:
			_physical_cache = previous_cache.duplicate()
			_physical_cache["physical_boxes"] = _physical_boxes.duplicate(true)
	var changed: Array[Rect2i] = []
	for region: Rect2i in dirty.values(): changed.append(region)
	_update_tunnel_light()
	return changed


## Detached inputs, normalized to what this projection reads. A developed
## building contributes no procedural surface, so its code/lot flags are zero.
## Include the three-cell dependency halo for odd highway footprints and cubic
## corners; nonlocal bridge dependencies are compared separately above.
static func _network_inputs(city: City, region: Rect2i, zone_levels := PackedByteArray()) -> Array:
	var bounds := region.grow(3).intersection(Rect2i(0,0,City.WIDTH,City.HEIGHT))
	if zone_levels.is_empty(): zone_levels = VegetationZones.level_table(VegetationZones.resolve(city))
	var cells := PackedInt32Array()
	cells.resize(bounds.size.x*bounds.size.y*7)
	var offset := 0
	for y: int in range(bounds.position.y, bounds.end.y):
		for x: int in range(bounds.position.x, bounds.end.x):
			var index := y*City.WIDTH+x
			var code: int = city.building.data[index]
			if code >= Buildings.RES_1X1_FIRST: code = Buildings.NONE
			cells[offset] = code
			cells[offset+1] = city.flags.data[index] & RotationMapper.AXIS_FLAG if code != Buildings.NONE else 0
			# Highway footprint corners, or a tree tile's vegetation zone.
			if code >= NetworkShapes.HIGHWAY_CORNER_NE and code <= NetworkShapes.HIGHWAY_JUNCTION:
				cells[offset+2] = Zones.corners(city.zone.data[index])
			elif code >= Buildings.TREES_1 and code <= Buildings.TREES_7:
				cells[offset+2] = 1 + zone_levels[city.altitude.data[index] & City.ALT_MASK]
			else:
				cells[offset+2] = 0
			cells[offset+3] = city.altitude.data[index]
			cells[offset+4] = city.terrain.data[index]
			cells[offset+5] = int(city.flood_overlay.has(Vector2i(x,y)))
			# Portal mouths consult neighboring subway approaches; pipe-only
			# changes have no effect on this visible/physical surface projection.
			cells[offset+6] = NetworkShapes.underground_mask(city.underground.data[index],NetworkShapes.Family.SUBWAY)
			offset += 7
	var vertices := PackedByteArray()
	if city.terrain_surface is TerrainSurface:
		for y: int in range(bounds.position.y, bounds.end.y+1):
			var start := y*TerrainSurface.VERTS_X+bounds.position.x
			vertices.append_array(city.terrain_surface.vertices.slice(start,start+bounds.size.x+1))
	return [cells,vertices]


static func _contains_network(city: City, region: Rect2i) -> bool:
	for y: int in range(region.position.y, region.end.y):
		for x: int in range(region.position.x, region.end.x):
			var code := city.building.at(x,y)
			if code > Buildings.NONE and code < Buildings.RES_1X1_FIRST: return true
	return false


func _draw_network(city: City, cell: Vector2i, family: int, mask: int, elevation: float) -> void:
	_physical_group = 100 if _drawing_tunnel else family
	_physical_depth = 0.095 if _deck_profiles.has(cell) or family == NetworkShapes.Family.HIGHWAY else 0.0
	var rail := family == NetworkShapes.Family.RAIL
	var power := family == NetworkShapes.Family.POWER
	if power:
		var code := city.building.atv(cell)
		var supports: Array[Vector2] = [Vector2(0.5, 0.5)]
		if mask in [3, 6, 9, 12]:
			# Bend wires follow a quarter circle, so its midpoint carries the
			# post instead of the tile center, which lies outside the wire.
			var angle: float = ANGLES[mask] - PI / 4.0
			supports[0] = PIVOTS[mask] + Vector2(cos(angle), sin(angle)) * 0.5
		var wire := elevation + POWER_WIRE_HEIGHT
		for transport: int in [NetworkShapes.Family.ROAD, NetworkShapes.Family.RAIL, NetworkShapes.Family.HIGHWAY]:
			if not NetworkShapes.in_family(code, transport):
				continue
			# Crossing wires stay connected through the center; only the poles
			# move onto the two verges, beyond the full width of the roadway.
			var margin := 0.02 if transport == NetworkShapes.Family.HIGHWAY else 0.10
			if mask == 10:
				supports.assign([Vector2(margin, 0.5), Vector2(1.0 - margin, 0.5)])
			else:
				supports.assign([Vector2(0.5, margin), Vector2(0.5, 1.0 - margin)])
			break
		var underpass := _power_underpass(city, cell)
		for offset: Vector2 in supports:
			var top := _point(city, cell, offset, wire)
			if underpass:
				top.y = _underpass_wire_y(city, cell, offset)
			var bottom := CityGeometry3D.point_on_ground(city, cell, offset).y
			_box(Vector3(top.x, (bottom + top.y) / 2.0, top.z),
				Vector3(POWER_POLE_WIDTH, maxf(0.01, top.y - bottom), POWER_POLE_WIDTH), Color(0.5, 0.43, 0.34))
		if underpass:
			# Strung under the deck from one edge of the carriageway to the other.
			var line: Array[Vector2] = []
			var heights := PackedFloat64Array()
			for i: int in 5:
				var point := Vector2(i / 4.0, 0.5) if mask == 10 else Vector2(0.5, i / 4.0)
				line.append(point)
				heights.append(_underpass_wire_y(city, cell, point))
			_wire_ribbon(cell, line, heights)
			return
		var lowered := 0 if _deck_profiles.has(cell) else _underpass_sides(city, cell, mask)
		if lowered == 0:
			_draw_path(city, cell, mask, POWER_WIRE_WIDTH, POWER_WIRE_COLOR, wire)
		else:
			_lowered_wire(city, cell, mask, lowered, supports, wire)
		return
	var bend := mask in [3, 6, 9, 12]
	if rail:
		_draw_path(city, cell, mask, 0.59, Color(0.51, 0.50, 0.45), elevation, PhysicalRole.FLOOR)
		_rail_berm(city, cell, mask, elevation)
		_rail_details(city, cell, mask, elevation + 0.008)
		return
	# Ground-level road cells carry a full-width sand verge.
	if family == NetworkShapes.Family.ROAD and elevation < 0.1 and not _drawing_tunnel:
		_rect(city, cell, Rect2(0, 0, 1, 1), Color(0.77, 0.63, 0.47), elevation - 0.016, PhysicalRole.VERGE)
	var diagonal := road_diagonal_mask(city,cell,mask) if family==NetworkShapes.Family.ROAD and not _deck_profiles.has(cell) and not _drawing_tunnel else 0
	var width := 0.92 if family == NetworkShapes.Family.HIGHWAY else ROAD_WIDTH
	if diagonal != 0:
		_road_junction_surface(city,cell,mask,diagonal,width+.075,Color(.74,.72,.65),elevation-.008,PhysicalRole.SHOULDER)
		_road_junction_surface(city,cell,mask,diagonal,width,Color(.34,.38,.40),elevation,PhysicalRole.FLOOR)
	else:
		_draw_path(city, cell, mask, width + 0.075, Color(0.74, 0.72, 0.65), elevation - 0.008, PhysicalRole.SHOULDER)
		_draw_path(city, cell, mask, width, Color(0.34, 0.38, 0.40), elevation, PhysicalRole.FLOOR)
	if family == NetworkShapes.Family.ROAD and not _deck_profiles.has(cell) and not _drawing_tunnel:
		# Close each raised layer down to the terrain without moving its travel
		# height; top-only sheets would expose daylight at street level. Upper
		# layers stop at the layer below: full-height skirts would share one
		# plane at an exposed tile end (beside a ramp mouth) and z-fight.
		_grounded_outline(city,cell,_rect_polygon(Rect2(0,0,1,1)),Color(.77,.63,.47),elevation-.016)
		if diagonal != 0:
			_grounded_outline(city,cell,road_junction_outline(mask,diagonal,width+.075),Color(.74,.72,.65),elevation-.008,elevation-.016)
			_grounded_outline(city,cell,road_junction_outline(mask,diagonal,width),Color(.34,.38,.40),elevation,elevation-.008)
		else:
			_grounded_path(city,cell,mask,width+.075,Color(.74,.72,.65),elevation-.008,elevation-.016)
			_grounded_path(city,cell,mask,width,Color(.34,.38,.40),elevation,elevation-.008)
	# A highway tile is one two-lane, one-way carriageway. White separates
	# those same-direction lanes; two-way local roads use yellow centers.
	var stripe := HIGHWAY_LANE_DIVIDER if family == NetworkShapes.Family.HIGHWAY else Color(0.86, 0.72, 0.36)
	if bend or diagonal != 0:
		for i: int in range(0, 12, 3):
			_surface_polygon(city, cell, diagonal_strip(diagonal if diagonal != 0 else mask, .022, float(i)/12.0, float(i+1)/12.0), stripe, elevation+.006)
	if mask == 5 or mask == 10:
		for i: int in 4:
			var start := 0.06 + i * 0.25
			var dash := Rect2(0.489, start, 0.022, 0.125) if mask == 5 else Rect2(start, 0.489, 0.125, 0.022)
			_rect(city, cell, dash, stripe, elevation + 0.006)
	elif not bend:
		# Side arms keep their short approach dashes; the diagonal continues.
		for direction: int in 4:
			if mask & (1 << direction) and not (diagonal & (1 << direction)):
				var dash: Rect2 = [Rect2(0.489, 0.045, 0.022, 0.13), Rect2(0.825, 0.489, 0.13, 0.022),
					Rect2(0.489, 0.825, 0.022, 0.13), Rect2(0.045, 0.489, 0.13, 0.022)][direction]
				_rect(city, cell, dash, stripe, elevation + 0.006)


## A junction inherits a diagonal only when authored bends confirm it in both
## directions. Walk at most three cells through consecutive junctions: this
## stays inside the region input halo and never guesses from an ordinary grid.
static func road_diagonal_mask(city: City, cell: Vector2i, mask: int) -> int:
	if mask not in [7,11,13,14,15] or not NetworkShapes.is_plain_road(city.building.atv(cell)): return 0
	var result := 0
	for bend: int in [3,6,12,9]:
		if (mask & bend) != bend: continue
		var confirmed := true
		for direction: int in 4:
			if bend & (1<<direction) and not _road_diagonal_continues(city,cell,bend,direction):
				confirmed = false
		if confirmed:
			if result != 0: return 0 # Ambiguous intersections keep their authored shape.
			result = bend
	return result


static func _road_diagonal_continues(city: City, cell: Vector2i, bend: int, direction: int) -> bool:
	for step: int in 3:
		cell += NetworkShapes.DIRECTIONS[direction]
		if not city.in_bounds(cell.x,cell.y): return false
		var code := city.building.atv(cell)
		if not NetworkShapes.is_plain_road(code): return false
		bend = 15 ^ bend
		var mask := network_mask(code,NetworkShapes.Family.ROAD)
		if mask == bend: return true
		if mask not in [7,11,13,14,15] or (mask & bend) != bend: return false
		var exit := bend & ~(1<<((direction+2)%4))
		direction = NetworkShapes.DIRECTION_BITS.find(exit)
	return false


static var _road_junction_outlines: Dictionary = {}
## Union the diagonal ribbon with every saved street arm. Using one outline
## for the top and its skirt leaves no internal wall in the newly paved lane.
static func road_junction_outline(mask: int, diagonal: int, width: float) -> Array[Vector2]:
	var key := Vector3i(mask,diagonal,roundi(width*1000000))
	if not _road_junction_outlines.has(key):
		var outline := _rail_berm_outline(mask,(1-width)*.5,(1+width)*.5)
		var merged := Geometry2D.merge_polygons(PackedVector2Array(outline),PackedVector2Array(diagonal_strip(diagonal,width)))
		var points: Array[Vector2] = []
		points.assign(merged[0])
		_road_junction_outlines[key] = points
	return _road_junction_outlines[key]


static var _road_junction_triangles: Dictionary = {}
func _road_junction_surface(city: City, cell: Vector2i, mask: int, diagonal: int, width: float, color: Color, elevation: float, role: int) -> void:
	var key := Vector3i(mask,diagonal,roundi(width*1000000))
	if not _road_junction_triangles.has(key):
		var outline := road_junction_outline(mask,diagonal,width)
		var indices := Geometry2D.triangulate_polygon(PackedVector2Array(outline))
		var triangles: Array[Array] = []
		for i: int in range(0,indices.size(),3):
			var triangle: Array[Vector2] = [outline[indices[i]],outline[indices[i+1]],outline[indices[i+2]]]
			triangles.append(triangle)
		_road_junction_triangles[key] = triangles
	# Each convex triangle is clipped to the terrain facets (or approach grid)
	# separately. A fan of the concave whole would pave over the other verges.
	for triangle: Array[Vector2] in _road_junction_triangles[key]:
		_surface_polygon(city,cell,triangle,color,elevation,role)


func _grounded_path(city: City, cell: Vector2i, mask: int, width: float, color: Color, elevation: float, floor_elevation: float = NAN) -> void:
	if mask not in [3,6,9,12]:
		_grounded_outline(city,cell,_rail_berm_outline(mask,(1-width)*.5,(1+width)*.5),color,elevation,floor_elevation)
		return
	_grounded_outline(city,cell,diagonal_strip(mask,width),color,elevation,floor_elevation)


## Vertical skirts from `elevation` down to the terrain, or down to the layer at
## `floor_elevation` (with a hairline overlap) when one is given.
func _grounded_outline(city: City, cell: Vector2i, outline: Array[Vector2], color: Color, elevation: float, floor_elevation: float = NAN) -> void:
	var facet := _facet(city, cell)
	var corners: PackedVector3Array = facet[0]
	var diagonal: bool = facet[1]
	for i: int in outline.size():
		var a := outline[i].clamp(Vector2.ZERO,Vector2.ONE)
		var b := outline[(i+1)%outline.size()].clamp(Vector2.ZERO,Vector2.ONE)
		if a.distance_squared_to(b)<.00000001: continue
		var stops: Array[float] = [0.0,1.0]
		var da := a.x-a.y if diagonal else a.x+a.y-1.0
		var db := b.x-b.y if diagonal else b.x+b.y-1.0
		if da*db<0: stops.append(da/(da-db))
		# Bridge approach sides share the curved pavement mesh grid.
		for axis: int in 2:
			if absf(b[axis]-a[axis])<.000001: continue
			var count := 16
			if _approach_profiles.has(cell):
				var profile: Dictionary = _approach_profiles[cell]
				count = BridgeApproaches.subdivisions(profile)[axis]
			for n: int in range(1,count) if _approach_profiles.has(cell) else []:
				var t := (n/float(count)-a[axis])/(b[axis]-a[axis])
				if t>0 and t<1: stops.append(t)
		stops.sort()
		for j: int in range(stops.size()-1):
			var p := a.lerp(b,stops[j]);var q := a.lerp(b,stops[j+1])
			if p.distance_squared_to(q)<.0000000001: continue
			var low_p: Vector3
			var low_q: Vector3
			if is_nan(floor_elevation):
				low_p = CityGeometry3D.point_over_facet(corners,diagonal,cell,p)-Vector3.UP*.002
				low_q = CityGeometry3D.point_over_facet(corners,diagonal,cell,q)-Vector3.UP*.002
			else:
				low_p = _point(city,cell,p,floor_elevation-.001)
				low_q = _point(city,cell,q,floor_elevation-.001)
			_world_quad(cell,_point(city,cell,p,elevation),_point(city,cell,q,elevation),low_p,low_q,color,PhysicalRole.OBSTACLE)


## Ground rail keeps its running height, with a solid sloping ballast shoulder
## down to the actual terrain facets. Bridge decks and wet spans stay open.
func _rail_berm(city: City, cell: Vector2i, mask: int, elevation: float) -> void:
	if _deck_profiles.has(cell) or city.is_water(cell.x,cell.y): return
	if mask in [3,6,9,12]:
		var upper := diagonal_strip(mask,.59)
		var lower := diagonal_strip(mask,.79)
		for i: int in upper.size():
			var next := (i+1)%upper.size()
			_rail_berm_band(city,cell,upper[i],upper[next],lower[i],lower[next],elevation)
		return
	var upper := _rail_berm_outline(mask,.205,.795)
	var lower := _rail_berm_outline(mask,.105,.895)
	for i: int in upper.size():
		var next := (i+1)%upper.size()
		_rail_berm_band(city,cell,upper[i],upper[next],lower[i],lower[next],elevation)


static func _rail_berm_outline(mask: int, low: float, high: float) -> Array[Vector2]:
	var points: Array[Vector2] = [Vector2(low,low)]
	if mask & NetworkShapes.NORTH: points.append_array([Vector2(low,0),Vector2(high,0)])
	points.append(Vector2(high,low))
	if mask & NetworkShapes.EAST: points.append_array([Vector2(1,low),Vector2(1,high)])
	points.append(Vector2(high,high))
	if mask & NetworkShapes.SOUTH: points.append_array([Vector2(high,1),Vector2(low,1)])
	points.append(Vector2(low,high))
	if mask & NetworkShapes.WEST: points.append_array([Vector2(0,high),Vector2(0,low)])
	return points


func _rail_berm_band(city: City, cell: Vector2i, a: Vector2, b: Vector2, c: Vector2, d: Vector2, elevation: float) -> void:
	# Snap arc endpoint round-off to tile borders, never across another lot.
	a = a.clamp(Vector2.ZERO,Vector2.ONE); b = b.clamp(Vector2.ZERO,Vector2.ONE)
	c = c.clamp(Vector2.ZERO,Vector2.ONE); d = d.clamp(Vector2.ZERO,Vector2.ONE)
	var earth := Color(.44,.40,.33)
	if absf((b-a).cross(c-a))<.00000001 and absf((d-b).cross(c-b))<.00000001:
		var direction := Vector2i.ZERO
		if absf(a.x)<.00001 and absf(b.x)<.00001: direction = Vector2i.LEFT
		elif absf(a.x-1)<.00001 and absf(b.x-1)<.00001: direction = Vector2i.RIGHT
		elif absf(a.y)<.00001 and absf(b.y)<.00001: direction = Vector2i.UP
		elif absf(a.y-1)<.00001 and absf(b.y-1)<.00001: direction = Vector2i.DOWN
		var neighbor := cell+direction
		if direction!=Vector2i.ZERO and city.in_bounds(neighbor.x,neighbor.y):
			var code := city.building.atv(neighbor)
			if NetworkShapes.in_family(code,NetworkShapes.Family.RAIL):
				var other := network_mask(code,NetworkShapes.Family.RAIL)
				if NetworkShapes.is_rail_bridge(code): other = 10 if city.flags.atv(neighbor)&RotationMapper.AXIS_FLAG else 5
				var incoming := [Vector2i.UP,Vector2i.RIGHT,Vector2i.DOWN,Vector2i.LEFT].find(-direction)
				if other & (1<<incoming): return
		_world_quad(cell,_point(city,cell,a,elevation),_point(city,cell,b,elevation),
			_point(city,cell,c,-.002),_point(city,cell,d,-.002),earth,PhysicalRole.OBSTACLE)
		return
	# Interpolate the berm's lift over each triangle, splitting at the same
	# terrain crease as the rail top so no hillside slit remains underneath.
	var diagonal: bool = _facet(city, cell)[1]
	for triangle: Array in [[a,b,c,elevation,elevation,-.002],[b,d,c,elevation,-.002,-.002]]:
		var p: Vector2 = triangle[0]; var q: Vector2 = triangle[1]; var r: Vector2 = triangle[2]
		var area := (q-p).cross(r-p)
		if absf(area)<.00000001: continue
		var polygon: Array[Vector2] = [p,q,r]
		for positive: bool in [false,true]:
			var clipped := _clip_facet(polygon,diagonal,positive)
			var points: Array[Vector3] = []
			for offset: Vector2 in clipped:
				var v := (offset-p).cross(r-p)/area; var w := (q-p).cross(offset-p)/area
				var lift: float = triangle[3]+(triangle[4]-triangle[3])*v+(triangle[5]-triangle[3])*w
				points.append(_point(city,cell,offset,lift))
			for i: int in range(1,points.size()-1):
				_world_quad(cell,points[0],points[i],points[i+1],points[i+1],earth,PhysicalRole.SHOULDER)


func _rail_details(city: City, cell: Vector2i, mask: int, elevation: float) -> void:
	var steel := Color(0.72, 0.75, 0.71)
	var timber := Color(0.40, 0.33, 0.26)
	if mask in [3, 6, 9, 12]:
		var first: Vector2 = PIVOTS[mask]+BEND_START[mask]*.5
		var last: Vector2 = PIVOTS[mask]+BEND_END[mask]*.5
		var tangent := (last-first).normalized()
		var normal := Vector2(-tangent.y,tangent.x)
		for i: int in 7:
			var center := first.lerp(last,(float(i)+.5)/7.0)
			var along := tangent*.013
			var across := normal*(RAIL_SLEEPER_WIDTH*.5)
			var sleeper: Array[Vector2] = [center-along-across,center-along+across,center+along+across,center+along-across]
			for axis: int in 2:
				sleeper = clip_axis(clip_axis(sleeper,axis,0,true),axis,1,false)
			_surface_polygon(city,cell,sleeper,timber,elevation)
		for offset: float in [-RAIL_HALF_GAUGE,RAIL_HALF_GAUGE]:
			_rail_band(city,cell,first,last,offset,steel,elevation+.006)
		return
	for direction: int in 4:
		if not mask & (1 << direction):
			continue
		var vertical := direction % 2 == 0
		var half := 0.0 if direction in [0, 3] else 0.5
		for i: int in 4:
			var at := half + 0.04 + i * 0.125
			var tie := Rect2(.5-RAIL_SLEEPER_WIDTH*.5,at,RAIL_SLEEPER_WIDTH,.026) if vertical else Rect2(at,.5-RAIL_SLEEPER_WIDTH*.5,.026,RAIL_SLEEPER_WIDTH)
			_rect(city, cell, tie, timber, elevation)
		var end: Vector2 = [Vector2(.5,0),Vector2(1,.5),Vector2(.5,1),Vector2(0,.5)][direction]
		for offset: float in [-RAIL_HALF_GAUGE,RAIL_HALF_GAUGE]:
			_rail_band(city,cell,Vector2(.5,.5),end,offset,steel,elevation+.006)


## Parallel rails keep their physical gauge on a diagonal. At a connected
## tile edge, intersect the two offset lines and clip both adjoining pieces
## to the tile; a 45-degree change then has neither a gauge jump nor a gap.
func _rail_band(city: City, cell: Vector2i, first: Vector2, last: Vector2, offset: float, steel: Color, elevation: float) -> void:
	var along := (last-first).normalized()
	var before := -_rail_outward(city,cell,first,-along)
	var after := _rail_outward(city,cell,last,along)
	var normal := Vector2(-along.y,along.x)
	var previous := Vector2(-before.y,before.x)
	var next := Vector2(-after.y,after.x)
	var start := (previous+normal)/maxf(.01,1.0+previous.dot(normal))
	var finish := (normal+next)/maxf(.01,1.0+normal.dot(next))
	var centers: Array[Vector2] = [first,last]
	var normals: Array[Vector2] = [start,finish]
	if not before.is_equal_approx(along):
		centers.push_front(first-before*.5)
		normals.push_front(previous)
	if not after.is_equal_approx(along):
		centers.append(last+after*.5)
		normals.append(next)
	for i: int in range(centers.size()-1):
		var inner := offset-RAIL_HEAD_WIDTH*.5
		var outer := offset+RAIL_HEAD_WIDTH*.5
		var polygon: Array[Vector2] = [centers[i]+normals[i]*inner,centers[i]+normals[i]*outer,
			centers[i+1]+normals[i+1]*outer,centers[i+1]+normals[i+1]*inner]
		for axis: int in 2: polygon = clip_axis(clip_axis(polygon,axis,0,true),axis,1,false)
		if polygon.size()>=3: _surface_polygon(city,cell,polygon,steel,elevation)


func _rail_outward(city: City, cell: Vector2i, edge: Vector2, fallback: Vector2) -> Vector2:
	var direction := Vector2i.UP if is_zero_approx(edge.y) else Vector2i.RIGHT if is_equal_approx(edge.x,1.0) else Vector2i.DOWN if is_equal_approx(edge.y,1.0) else Vector2i.LEFT if is_zero_approx(edge.x) else Vector2i.ZERO
	if direction == Vector2i.ZERO: return fallback
	var neighbor := cell+direction
	if not city.in_bounds(neighbor.x,neighbor.y): return fallback
	var mask := _rail_mask(city,neighbor)
	var incoming := [Vector2i.UP,Vector2i.RIGHT,Vector2i.DOWN,Vector2i.LEFT].find(-direction)
	if not mask & (1<<incoming): return fallback
	if mask not in [3,6,9,12]: return Vector2(direction)
	var first: Vector2 = PIVOTS[mask]+BEND_START[mask]*.5
	var last: Vector2 = PIVOTS[mask]+BEND_END[mask]*.5
	var entry := edge-Vector2(direction)
	return (last-first).normalized() if first.is_equal_approx(entry) else (first-last).normalized()


func _rail_mask(city: City, cell: Vector2i) -> int:
	var code := city.building.atv(cell)
	if NetworkShapes.is_rail_bridge(code): return 10 if city.flags.atv(cell)&RotationMapper.AXIS_FLAG else 5
	return network_mask(code,NetworkShapes.Family.RAIL) if NetworkShapes.in_family(code,NetworkShapes.Family.RAIL) else 0


func _arc(city: City, cell: Vector2i, mask: int, width: float, color: Color, elevation: float,
		start: float = 0.0, end: float = 1.0, radius: float = 0.5, role: int = PhysicalRole.DETAIL) -> void:
	var pivot: Vector2 = PIVOTS[mask]
	var angle: float = ANGLES[mask]
	var steps := maxi(1, ceili((end - start) * 16.0))
	for i: int in steps:
		var a0 := angle - (start + (end - start) * float(i) / steps) * PI / 2.0
		var a1 := angle - (start + (end - start) * float(i + 1) / steps) * PI / 2.0
		var d0 := Vector2(cos(a0), sin(a0))
		var d1 := Vector2(cos(a1), sin(a1))
		_surface_polygon(city, cell, [pivot + d0 * (radius - width / 2.0),
			pivot + d0 * (radius + width / 2.0), pivot + d1 * (radius + width / 2.0),
			pivot + d1 * (radius - width / 2.0)], color, elevation, role)


## A power line strung beneath an ordinary elevated highway carriageway.
func _power_underpass(city: City, cell: Vector2i) -> bool:
	if not city.in_bounds(cell.x, cell.y) or _deck_profiles.has(cell):
		return false
	var code := city.building.atv(cell)
	return NetworkShapes.in_family(code, NetworkShapes.Family.POWER) and NetworkShapes.in_family(code, NetworkShapes.Family.HIGHWAY)


## World height of the wire under highway cell `cell` at its local `offset`,
## measured from the same surface the deck soffit is drawn on.
func _underpass_wire_y(city: City, cell: Vector2i, offset: Vector2) -> float:
	var group := _physical_group
	_physical_group = NetworkShapes.Family.HIGHWAY
	var y := _point(city, cell, offset, HIGHWAY_ELEVATION - 0.008 - DECK_DEPTH - POWER_UNDERPASS_CLEARANCE).y
	_physical_group = group
	return y


## Arms of a power cell that lead into a line passing under a highway.
func _underpass_sides(city: City, cell: Vector2i, mask: int) -> int:
	var sides := 0
	for direction: int in 4:
		if not mask & (1 << direction):
			continue
		var neighbor := cell + NetworkShapes.DIRECTIONS[direction]
		if _power_underpass(city, neighbor) and network_mask(city.building.atv(neighbor), NetworkShapes.Family.POWER) & (1 << ((direction + 2) % 4)):
			sides |= 1 << direction
	return sides


## Underpass wire height where this cell's arm `direction` meets its edge.
func _side_underpass_y(city: City, cell: Vector2i, direction: int, point: Vector2) -> float:
	var step: Vector2i = NetworkShapes.DIRECTIONS[direction]
	return _underpass_wire_y(city, cell + step, point - Vector2(step))


## A power cell beside a highway: arms toward the highway leave the last pole
## at full height and ease down to meet the wire under the deck at the edge.
func _lowered_wire(city: City, cell: Vector2i, mask: int, lowered: int, supports: Array[Vector2], wire: float) -> void:
	if mask in [3, 6, 9, 12]:
		var pivot: Vector2 = PIVOTS[mask]
		var angle: float = ANGLES[mask]
		var first := pivot + Vector2(cos(angle), sin(angle)) * 0.5
		var last := pivot + Vector2(cos(angle - PI / 2.0), sin(angle - PI / 2.0)) * 0.5
		var first_side := _edge_direction(first)
		var last_side := _edge_direction(last)
		var line: Array[Vector2] = []
		var heights := PackedFloat64Array()
		for i: int in 17:
			var t := i / 16.0
			var a := angle - t * PI / 2.0
			var point := pivot + Vector2(cos(a), sin(a)) * 0.5
			var y := _point(city, cell, point, wire).y
			# The bend's post stands at the arc midpoint.
			if t < 0.5 and lowered & (1 << first_side):
				y = lerpf(_side_underpass_y(city, cell, first_side, first), y, smoothstep(0.0, 1.0, t / 0.5))
			elif t > 0.5 and lowered & (1 << last_side):
				y = lerpf(y, _side_underpass_y(city, cell, last_side, last), smoothstep(0.0, 1.0, (t - 0.5) / 0.5))
			line.append(point)
			heights.append(y)
		_wire_ribbon(cell, line, heights)
		return
	var center := Vector2(0.5, 0.5)
	var lo := (1.0 - POWER_WIRE_WIDTH) / 2.0
	_rect(city, cell, Rect2(lo, lo, POWER_WIRE_WIDTH, POWER_WIRE_WIDTH), POWER_WIRE_COLOR, wire)
	var edges: Array[Vector2] = [Vector2(0.5, 0), Vector2(1, 0.5), Vector2(0.5, 1), Vector2(0, 0.5)]
	for direction: int in 4:
		if not mask & (1 << direction):
			continue
		var edge := edges[direction]
		var arm := edge - center
		if not lowered & (1 << direction):
			_rect(city, cell, Rect2(center, Vector2.ZERO).expand(edge).grow(POWER_WIRE_WIDTH / 2.0).intersection(Rect2(0, 0, 1, 1)), POWER_WIRE_COLOR, wire)
			continue
		# Level out to the last pole on this arm (a crossing's verge pole).
		var level := 0.0
		for support: Vector2 in supports:
			level = maxf(level, clampf((support - center).dot(arm) / arm.length_squared(), 0.0, 1.0))
		var start := center + arm * level
		if level > 0.0:
			_rect(city, cell, Rect2(center, Vector2.ZERO).expand(start).grow(POWER_WIRE_WIDTH / 2.0), POWER_WIRE_COLOR, wire)
		var bottom := _side_underpass_y(city, cell, direction, edge)
		var line: Array[Vector2] = []
		var heights := PackedFloat64Array()
		for i: int in 9:
			var u := i / 8.0
			var point := start.lerp(edge, u)
			line.append(point)
			heights.append(lerpf(_point(city, cell, point, wire).y, bottom, smoothstep(0.0, 1.0, u)))
		_wire_ribbon(cell, line, heights)


static func _edge_direction(point: Vector2) -> int:
	if point.y < 0.01: return 0
	if point.x > 0.99: return 1
	if point.y > 0.99: return 2
	return 3


## A thin flat conductor through cell-local `points` at world `heights`.
func _wire_ribbon(cell: Vector2i, points: Array[Vector2], heights: PackedFloat64Array) -> void:
	var count := points.size()
	var left: Array[Vector3] = []
	var right: Array[Vector3] = []
	for i: int in count:
		var tangent := (points[mini(i + 1, count - 1)] - points[maxi(i - 1, 0)]).normalized()
		var side := Vector2(-tangent.y, tangent.x) * POWER_WIRE_WIDTH / 2.0
		left.append(Vector3(cell.x + points[i].x + side.x, heights[i], cell.y + points[i].y + side.y))
		right.append(Vector3(cell.x + points[i].x - side.x, heights[i], cell.y + points[i].y - side.y))
	for i: int in count - 1:
		_emit_triangle(cell, left[i], right[i], right[i + 1], POWER_WIRE_COLOR, PhysicalRole.DETAIL, false)
		_emit_triangle(cell, left[i], right[i + 1], left[i + 1], POWER_WIRE_COLOR, PhysicalRole.DETAIL, false)


func _point(city: City, cell: Vector2i, offset: Vector2, elevation: float) -> Vector3:
	if _drawing_tunnel:
		var profile: Dictionary = _road_tunnels[cell]
		var t: float = (offset-profile.outside).dot(profile.inward)
		return Vector3(cell.x+offset.x,lerpf(profile.floor_start,profile.floor_end,t)+elevation-.04,cell.y+offset.y)
	if _approach_profiles.has(cell) and _physical_group==int(_approach_profiles[cell].family):
		return Vector3(cell.x+offset.x,BridgeApproaches.height(_approach_profiles[cell],offset)+elevation-(HIGHWAY_ELEVATION if _physical_group==NetworkShapes.Family.HIGHWAY else .04),cell.y+offset.y)
	if _deck_profiles.has(cell):
		var profile: Dictionary = _deck_profiles[cell]
		var t: float = offset.x if profile.ew else offset.y
		return Vector3(cell.x+offset.x,bridge_height(profile,t)+elevation-BRIDGE_REFERENCE_ELEVATION,cell.y+offset.y)
	if _physical_group == NetworkShapes.Family.HIGHWAY:
		return Vector3(cell.x+offset.x,HighwayHeight.height(_highway_stencil(city,cell),offset)+elevation,cell.y+offset.y)
	var facet := _facet(city, cell)
	var result := CityGeometry3D.point_over_facet(facet[0], facet[1], cell, offset)
	result.y += elevation
	return result


## Shared dry corners and diagonal choice for one cell of the current build.
## Equal to CityGeometry3D.ground_corners/uses_nw_se_diagonal on the same
## read-only inputs; the cache lives only for the enclosing _build_region.
func _facet(city: City, cell: Vector2i) -> Array:
	var cached: Array = _facets.get(cell, [])
	if cached.is_empty():
		var corners := CityGeometry3D.ground_corners(city, cell)
		cached = [corners, CityGeometry3D.uses_nw_se_diagonal(corners)]
		_facets[cell] = cached
	return cached


func _rect(city: City, cell: Vector2i, rect: Rect2, color: Color, elevation: float, role: int = PhysicalRole.DETAIL) -> void:
	_surface_polygon(city, cell, [rect.position, Vector2(rect.end.x, rect.position.y),
		rect.end, Vector2(rect.position.x, rect.end.y)], color, elevation, role)


## Split every surface polygon at the terrain crease before triangulating it.
## Correct corner heights alone cannot keep a road flat on both terrain faces.
func _surface_polygon(city: City, cell: Vector2i, polygon: Array[Vector2], color: Color, elevation: float, role: int = PhysicalRole.DETAIL) -> void:
	if not _drawing_tunnel and ((_approach_profiles.has(cell) and _physical_group==int(_approach_profiles[cell].family)) or (_physical_group == NetworkShapes.Family.HIGHWAY and not _deck_profiles.has(cell) and HighwayHeight.curved(_highway_stencil(city,cell)))):
		_curved_polygon(city,cell,polygon,color,elevation,role)
		return
	var diagonal: bool = _facet(city, cell)[1]
	for positive: bool in [false, true]:
		var clipped := _clip_facet(polygon, diagonal, positive)
		if clipped.size() < 3:
			continue
		var a := _point(city, cell, clipped[0], elevation)
		for i: int in range(1, clipped.size() - 1):
			var b := _point(city, cell, clipped[i], elevation)
			var c := _point(city, cell, clipped[i + 1], elevation)
			_emit_triangle(cell, a, b, c, color, role, false)


func _highway_stencil(city: City, cell: Vector2i) -> PackedFloat64Array:
	if not _highway_stencils.has(cell): _highway_stencils[cell] = HighwayHeight.stencil(city,cell)
	return _highway_stencils[cell]


## A common grid keeps curved surfaces watertight across tile/chunk boundaries.
## Only curved highway cells need subdivision; level/planar decks stay compact.
func _curved_polygon(city: City, cell: Vector2i, polygon: Array[Vector2], color: Color, elevation: float, role: int) -> void:
	var steps := Vector2i(16,16)
	if _approach_profiles.has(cell):
		var profile: Dictionary = _approach_profiles[cell]
		steps = BridgeApproaches.subdivisions(profile)
	var key: Array = [polygon,steps]
	if not _curved_templates.has(key):
		var parts: Array[Array] = []
		var bounds := Rect2(polygon[0],Vector2.ZERO)
		for p: Vector2 in polygon: bounds = bounds.expand(p)
		for y: int in range(maxi(0,floori(bounds.position.y*steps.y)),mini(steps.y,ceili(bounds.end.y*steps.y))):
			for x: int in range(maxi(0,floori(bounds.position.x*steps.x)),mini(steps.x,ceili(bounds.end.x*steps.x))):
				var clipped := polygon
				for axis: int in 2:
					var index := x if axis==0 else y
					var count := steps.x if axis==0 else steps.y
					clipped = clip_axis(clipped,axis,index/float(count),true)
					clipped = clip_axis(clipped,axis,(index+1)/float(count),false)
				if clipped.size()>=3: parts.append(clipped)
		_curved_templates[key.duplicate(true)] = parts
	var points: Dictionary = {}
	for clipped: Array in _curved_templates[key]:
		for offset: Vector2 in clipped:
			if not points.has(offset): points[offset] = _point(city,cell,offset,elevation)
		var a: Vector3 = points[clipped[0]]
		for i: int in range(1,clipped.size()-1):
			_emit_triangle(cell, a, points[clipped[i]], points[clipped[i+1]], color, role, false)


static func _clip_facet(polygon: Array[Vector2], nw_se: bool, positive: bool) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if polygon.is_empty():
		return out
	var previous := polygon[-1]
	var before := previous.x - previous.y if nw_se else previous.x + previous.y - 1.0
	if not positive:
		before = -before
	for current: Vector2 in polygon:
		var distance := current.x - current.y if nw_se else current.x + current.y - 1.0
		if not positive:
			distance = -distance
		var was_inside := before >= 0.0
		var is_inside := distance >= 0.0
		if was_inside != is_inside:
			out.append(previous.lerp(current, before / (before - distance)))
		if is_inside:
			out.append(current)
		previous = current
		before = distance
	return out


func _box(at: Vector3, size: Vector3, color: Color, physical: bool = true) -> void:
	_node_specs.append([&"box", at, size, color])
	var node := MeshInstance3D.new()
	node.mesh = _box_mesh(size)
	node.material_override = _structure_material(color)
	node.position = at
	add_child(node)
	if physical:
		_physical_boxes.append({"transform": node.transform, "size": size})
		_physical_cache.clear()


func _box_mesh(size: Vector3) -> BoxMesh:
	_box_sizes_used[size] = true
	if not _box_meshes.has(size):
		var mesh := BoxMesh.new()
		mesh.size = size
		_box_meshes[size] = mesh
	return _box_meshes[size]


func _structure_material(color: Color) -> Material:
	if not _structure_materials.has(color):
		_structure_materials[color] = CityGeometry3D.material(color)
	return _structure_materials[color]




## Natural tree tiles: palm groves in the desert zone, piñon-juniper or pine
## groves above it (see VegetationZones).
func _trees(city: City, cell: Vector2i, code: int, zone: int) -> void:
	_node_specs.append([&"trees", cell, code, zone])
	if _planting == null: _planting = Grove.Planting.new()
	if zone != VegetationZones.Zone.PALM:
		preload("res://scripts/view/city_conifer_3d.gd").add_grove(_planting, city, cell, code, zone)
		return
	const Palm := preload("res://scripts/view/city_palm_3d.gd")
	var index := clampi(code - Buildings.TREES_1, 0, Palm.GROVE_TRUNKS.size() - 1)
	var count: int = Palm.GROVE_TRUNKS[index]
	for i: int in count:
		var offset: Vector2 = Palm.GROVE_ROOTS[i]
		var variant: int = Palm.GROVE_VARIANTS[i]
		var height: float = clampf(Palm.VARIANT_HEIGHTS[variant] * 0.075, 0.5, 0.75)
		_planting.plant(Palm.tree(height, 0.18, variant), Transform3D(Basis.IDENTITY, CityGeometry3D.point_on_ground(city, cell, offset)))


## Rubble and contaminated ground: the kit's low heaps and stains are laid on
## the terrain facets as visual surface; its rigid debris are child nodes.
func _rubble_ground(city: City, cell: Vector2i, code: int) -> void:
	const Rubble := preload("res://scripts/view/city_rubble_3d.gd")
	var facet := _facet(city, cell)
	var ground: Array = Rubble.drape_ground(code, cell)
	var offsets: PackedVector2Array = ground[0]
	var heights: PackedFloat32Array = ground[1]
	var colors: PackedColorArray = ground[2]
	var corners: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
	for t: int in colors.size():
		for k: int in 3:
			var point := CityGeometry3D.point_over_facet(facet[0], facet[1], cell, offsets[t * 3 + k])
			point.y += heights[t * 3 + k]
			corners[k] = point
		_emit_triangle(cell, corners[0], corners[1], corners[2], colors[t], PhysicalRole.DETAIL, false)


func _rubble(city: City, cell: Vector2i, code: int) -> void:
	_node_specs.append([&"rubble", cell, code])
	const Rubble := preload("res://scripts/view/city_rubble_3d.gd")
	Rubble.add_pieces(self, cell, code, _facet(city, cell))


func _draw_path(city: City, cell: Vector2i, mask: int, width: float, color: Color, elevation: float, role: int = PhysicalRole.DETAIL) -> void:
	if mask in [5,10] and ((_approach_profiles.has(cell) and _physical_group==int(_approach_profiles[cell].family)) or (_physical_group == NetworkShapes.Family.HIGHWAY and not _deck_profiles.has(cell) and HighwayHeight.curved(_highway_stencil(city,cell)))):
		var lo := (1-width)*.5
		_rect(city,cell,Rect2(lo,0,width,1) if mask==5 else Rect2(0,lo,1,width),color,elevation,role)
		return
	if mask in [3, 6, 9, 12]:
		if _physical_group == NetworkShapes.Family.POWER:
			_arc(city, cell, mask, width, color, elevation, 0.0, 1.0, 0.5, role)
		else:
			_surface_polygon(city,cell,diagonal_strip(mask,width),color,elevation,role)
		return
	var lo := (1.0 - width) / 2.0
	_rect(city, cell, Rect2(lo, lo, width, width), color, elevation, role)
	for direction: int in 4:
		if mask & (1 << direction):
			var rect: Rect2 = [Rect2(lo, 0, width, 0.5), Rect2(0.5, lo, 0.5, width),
				Rect2(lo, 0.5, width, 0.5), Rect2(0, lo, 0.5, width)][direction]
			_rect(city, cell, rect, color, elevation, role)


## Footprint flags can use any of four saved corner orientations. Validate a
## complete 2x2 pattern before the unflagged even-grid fallback; partial blocks
## are never joined and city data is never rewritten. Matching ignores the
## current camera rotation.
static func highway_footprint(city: City, cell: Vector2i, code: int) -> Vector2i:
	var corners := Zones.corners(city.zone.atv(cell))
	var layouts := [[Zones.CORNER_NW, Zones.CORNER_NE, Zones.CORNER_SW, Zones.CORNER_SE],
		[0x20, 0x40, 0x10, 0x80], [0x40, 0x80, 0x20, 0x10],
		[0x80, 0x10, 0x40, 0x20]]
	for layout: Array in layouts:
		var index := layout.find(corners)
		if index < 0:
			continue
		var candidate := cell - Vector2i(index % 2, index >> 1)
		var complete := true
		for dy: int in 2:
			for dx: int in 2:
				var p := candidate + Vector2i(dx, dy)
				if not city.in_bounds(p.x, p.y) or city.building.atv(p) != code \
						or Zones.corners(city.zone.atv(p)) != layout[dy * 2 + dx]:
					complete = false
		if complete:
			return candidate
	if corners not in [0, Zones.ALL_CORNERS]:
		return Vector2i(-1, -1)
	var anchor := NetworkShapes.block_anchor(cell)
	for dy: int in 2:
		for dx: int in 2:
			var p := anchor + Vector2i(dx, dy)
			if not city.in_bounds(p.x, p.y) or city.building.atv(p) != code:
				return Vector2i(-1, -1)
			var flags := Zones.corners(city.zone.atv(p))
			if flags not in [0, Zones.ALL_CORNERS]:
				return Vector2i(-1, -1)
	return anchor


func _highway_block(city: City, anchor: Vector2i, code: int) -> void:
	_physical_group = NetworkShapes.Family.HIGHWAY
	_physical_depth = 0.095
	var mask := network_mask(code, NetworkShapes.Family.HIGHWAY)
	if code == NetworkShapes.HIGHWAY_JUNCTION:
		for dy: int in 2:
			for dx: int in 2:
				_highway_supports(city,anchor+Vector2i(dx,dy),code)
	else:
		# Two piers on each straight carriageway; even the empty quadrant's
		# former pier now meets pavement rather than standing beside it.
		for radius: float in [.5,1.5]:
			for t: float in [1.0/3.0,2.0/3.0]:
				var offset: Vector2 = PIVOTS[mask]*2+(BEND_START[mask] as Vector2).lerp(BEND_END[mask],t)*radius
				var local := Vector2i(floori(offset.x),floori(offset.y))
				_highway_supports(city,anchor+local,code,offset-Vector2(local))
	if code == NetworkShapes.HIGHWAY_JUNCTION:
		# One clear crossing through the block, with two carriageways per axis.
		for across: float in [0.5, 1.5]:
			for vertical: bool in [false, true]:
				var rect := Rect2(across - 0.4975, 0, 0.995, 2) if vertical else Rect2(0, across - 0.4975, 2, 0.995)
				_block_polygon(city, anchor, _rect_polygon(rect), Color(0.74, 0.72, 0.65), HIGHWAY_ELEVATION - 0.008, PhysicalRole.SHOULDER)
		for across: float in [0.5, 1.5]:
			for vertical: bool in [false, true]:
				var rect := Rect2(across - 0.46, 0, 0.92, 2) if vertical else Rect2(0, across - 0.46, 2, 0.92)
				_block_polygon(city, anchor, _rect_polygon(rect), Color(0.34, 0.38, 0.40), HIGHWAY_ELEVATION, PhysicalRole.FLOOR)
		# One soffit for the whole crossing: per-carriageway slabs would overlap.
		_block_polygon(city, anchor, _rect_polygon(Rect2(0.0025, 0.0025, 1.995, 1.995)), DECK_SOFFIT, HIGHWAY_ELEVATION - 0.008 - DECK_DEPTH)
		return
	for radius: float in [.5,1.5]:
		for surface: int in 3:
			var width: float = [.995,.92,.022][surface]
			var color: Color = [Color(.74,.72,.65),Color(.34,.38,.40),HIGHWAY_LANE_DIVIDER][surface]
			var elevation: float = [HIGHWAY_ELEVATION-.008,HIGHWAY_ELEVATION,HIGHWAY_ELEVATION+.006][surface]
			if surface == 2:
				for i: int in range(0,8,2):
					_block_polygon(city,anchor,diagonal_strip(mask,width,i/8.0,(i+1)/8.0,radius,2),color,elevation)
			else:
				_block_polygon(city,anchor,diagonal_strip(mask,width,0,1,radius,2),color,elevation,PhysicalRole.SHOULDER if surface==0 else PhysicalRole.FLOOR)
	var top := HIGHWAY_ELEVATION - 0.008
	for radius: float in [.5, 1.5]:
		_block_polygon(city, anchor, diagonal_strip(mask, .995, 0, 1, radius, 2), DECK_SOFFIT, top - DECK_DEPTH)
	# The turn's outside edge gets a fascia and barrier; the inside edge of the
	# inner carriageway closes to the pivot corner, where the adjoining straight
	# carriageways' own barriers meet. A median divides the two carriageways.
	var pivot: Vector2 = PIVOTS[mask] * 2
	var first: Vector2 = BEND_START[mask]
	var last: Vector2 = BEND_END[mask]
	var toward_pivot := -(first + last).normalized()
	var inward := Vector3(toward_pivot.x, 0, toward_pivot.y)
	var outer := 1.9975
	var fascia := _block_line(city, anchor, pivot + first * outer, pivot + last * outer, 16, top)
	for i: int in 16:
		_deck_side(fascia[0][i], fascia[1][i], fascia[1][i + 1])
	var guard := _block_line(city, anchor, pivot + first * (outer - BARRIER_INSET), pivot + last * (outer - BARRIER_INSET), 16, top)
	_barrier(guard[0], guard[1], _repeat(inward, 17), false, false, false)
	var median := _block_line(city, anchor, pivot + first, pivot + last, 16, top)
	_barrier(median[0], median[1], _repeat(inward, 17), true, false, false)


## Samples a 2x2-block-local segment: each sample's owning cell and its point on
## that cell's highway surface at `elevation`.
func _block_line(city: City, anchor: Vector2i, from: Vector2, to: Vector2, count: int, elevation: float) -> Array:
	var cells: Array[Vector2i] = []
	var points: Array[Vector3] = []
	for i: int in count + 1:
		var p := from.lerp(to, i / float(count))
		var local := Vector2i(clampi(floori(p.x), 0, 1), clampi(floori(p.y), 0, 1))
		cells.append(anchor + local)
		points.append(_point(city, anchor + local, p - Vector2(local), elevation))
	return [cells, points]


static func _repeat(value: Vector3, count: int) -> Array[Vector3]:
	var out: Array[Vector3] = []
	out.resize(count)
	out.fill(value)
	return out


## One deck fascia quad hanging DECK_DEPTH below the shoulder edge `a`-`b`.
func _deck_side(cell: Vector2i, a: Vector3, b: Vector3) -> void:
	_emit_side(cell, a + Vector3.DOWN * DECK_DEPTH, b + Vector3.DOWN * DECK_DEPTH, a, b, DECK_FASCIA)


## A continuous concrete barrier along deck-surface `bases` with horizontal unit
## `inward` normals (toward the travel lanes); caps close piece ends. The shaped
## faces are visible only. Collision is a vertical two-sided wall on each traffic
## face (both faces of a median), BARRIER_GUARD_HEIGHT tall, closed at caps.
func _barrier(cells: Array[Vector2i], bases: Array[Vector3], inward: Array[Vector3], median: bool, cap_start: bool, cap_end: bool) -> void:
	var profile: Array = MEDIAN_BARRIER if median else EDGE_BARRIER
	var rings: Array[PackedVector3Array] = []
	for i: int in bases.size():
		var ring := PackedVector3Array()
		for p: Vector2 in profile:
			ring.append(bases[i] + inward[i] * p.x + Vector3.UP * p.y)
		rings.append(ring)
	for i: int in bases.size() - 1:
		for k: int in profile.size() - 1:
			_emit_triangle(cells[i], rings[i][k], rings[i][k + 1], rings[i + 1][k], BARRIER, PhysicalRole.DETAIL, false)
			_emit_triangle(cells[i], rings[i][k + 1], rings[i + 1][k + 1], rings[i + 1][k], BARRIER, PhysicalRole.DETAIL, false)
	var faces: Array[float] = [BARRIER_WIDTH]
	if median: faces.assign([-MEDIAN_WIDTH * 0.5, MEDIAN_WIDTH * 0.5])
	var low := Vector3.UP * -0.004
	var high := Vector3.UP * BARRIER_GUARD_HEIGHT
	for i: int in bases.size() - 1:
		for across: float in faces:
			var a := bases[i] + inward[i] * across
			var b := bases[i + 1] + inward[i + 1] * across
			_record_physical_points(cells[i], a + low, b + low, a + high, PhysicalRole.OBSTACLE)
			_record_physical_points(cells[i], b + low, b + high, a + high, PhysicalRole.OBSTACLE)
	for end: int in 2:
		if not (cap_start if end == 0 else cap_end): continue
		var ring: PackedVector3Array = rings[0] if end == 0 else rings[-1]
		var cell: Vector2i = cells[0] if end == 0 else cells[-1]
		for k: int in range(1, ring.size() - 1):
			_emit_triangle(cell, ring[0], ring[k], ring[k + 1], BARRIER, PhysicalRole.DETAIL, false)
		var base: Vector3 = bases[0] if end == 0 else bases[-1]
		var normal: Vector3 = inward[0] if end == 0 else inward[-1]
		var a := base + normal * faces[0] if median else base
		var b := base + normal * faces[-1]
		_record_physical_points(cell, a + low, b + low, a + high, PhysicalRole.OBSTACLE)
		_record_physical_points(cell, b + low, b + high, a + high, PhysicalRole.OBSTACLE)


## Soffit, fascias and barriers of one ordinary (non-bridge) highway cell.
## Paired parallel carriageways share one median; open sides get an edge
## barrier with a gap at each joining ramp mouth; dead ends are closed.
func _highway_deck(city: City, cell: Vector2i, code: int) -> void:
	_physical_group = NetworkShapes.Family.HIGHWAY
	_physical_depth = 0.095
	var mask := network_mask(code, NetworkShapes.Family.HIGHWAY)
	var top := HIGHWAY_ELEVATION - 0.008
	if mask != 5 and mask != 10:
		# Lone bends and junction pieces keep only their soffit.
		_draw_path(city, cell, mask, .995, DECK_SOFFIT, top - DECK_DEPTH)
		return
	var ns := mask == 5
	_rect(city, cell, Rect2(.0025, 0, .995, 1) if ns else Rect2(0, .0025, 1, .995), DECK_SOFFIT, top - DECK_DEPTH)
	var samples := 8 if _approach_profiles.has(cell) or HighwayHeight.curved(_highway_stencil(city, cell)) else 1
	var across_axis := Vector3(1, 0, 0) if ns else Vector3(0, 0, 1)
	var along_axis := Vector3(0, 0, 1) if ns else Vector3(1, 0, 0)
	for side: int in [-1, 1]:
		var neighbor := cell + (Vector2i(side, 0) if ns else Vector2i(0, side))
		var edge := 0.0025 if side < 0 else 0.9975
		if _parallel_carriageway(city, neighbor, mask):
			if side > 0:
				_barrier_run(city, cell, ns, 1.0, 0.0, 1.0, samples, -across_axis, true, false, false)
			continue
		var line: Array = _deck_line(city, cell, ns, edge, 0.0, 1.0, samples, top)
		for i: int in samples:
			_deck_side(cell, line[i], line[i + 1])
		var pieces: Array[Vector2] = [Vector2(0, 1)]
		var mouth := _ramp_mouth(city, cell, neighbor, ns)
		if mouth.y > mouth.x:
			pieces = [Vector2(0, mouth.x), Vector2(mouth.y, 1)]
			_ramp_joint(city, cell, ns, side, mouth)
		for piece: Vector2 in pieces:
			if piece.y - piece.x < 0.02: continue
			_barrier_run(city, cell, ns, edge - side * BARRIER_INSET, piece.x, piece.y, samples, across_axis * -side, false, piece.x > 0, piece.y < 1)
	for end: int in [-1, 1]:
		var next := cell + (Vector2i(0, end) if ns else Vector2i(end, 0))
		if not city.in_bounds(next.x, next.y) or NetworkShapes.is_highway(city.building.atv(next)): continue
		var at := 0.0 if end < 0 else 1.0
		var a := _point(city, cell, Vector2(.0025, at) if ns else Vector2(at, .0025), top)
		var b := _point(city, cell, Vector2(.9975, at) if ns else Vector2(at, .9975), top)
		_deck_side(cell, a, b)
		var cross_from := Vector2(.0025, at - end * BARRIER_INSET) if ns else Vector2(at - end * BARRIER_INSET, .0025)
		var cross_to := Vector2(.9975, at - end * BARRIER_INSET) if ns else Vector2(at - end * BARRIER_INSET, .9975)
		var cells: Array[Vector2i] = [cell, cell]
		var bases: Array[Vector3] = [_point(city, cell, cross_from, top), _point(city, cell, cross_to, top)]
		_barrier(cells, bases, _repeat(along_axis * -end, 2), false, true, true)


## Joins a ramp's high end to the carriageway: the highway pavement reaches the
## tile edge across the ramp's pavement, and its shoulder reaches the edge
## beside it. The ramp ends exactly on the edge at pavement height; without this
## a 13 cm shoulder dip and a slit 0.0025 tile wide crossed the mouth, both
## visibly and in the collision floor.
func _ramp_joint(city: City, cell: Vector2i, ns: bool, side: int, mouth: Vector2) -> void:
	var margin := (ROAD_WIDTH + 0.075 - ROAD_WIDTH) * 0.5
	var lanes := Vector2(mouth.x + margin, mouth.y - margin)
	var pavement_from := 0.96 if side > 0 else 0.0
	var shoulder_from := 0.9975 if side > 0 else 0.0
	var spans: Array = [[Vector2(lanes.x, lanes.y - lanes.x), pavement_from, 0.04, HIGHWAY_ELEVATION, Color(0.34, 0.38, 0.40), PhysicalRole.FLOOR],
		[Vector2(mouth.x, margin), shoulder_from, 0.0025, HIGHWAY_ELEVATION - 0.008, Color(0.74, 0.72, 0.65), PhysicalRole.SHOULDER],
		[Vector2(lanes.y, margin), shoulder_from, 0.0025, HIGHWAY_ELEVATION - 0.008, Color(0.74, 0.72, 0.65), PhysicalRole.SHOULDER]]
	for span: Array in spans:
		var along: Vector2 = span[0]
		var rect := Rect2(span[1], along.x, span[2], along.y) if ns else Rect2(along.x, span[1], along.y, span[2])
		_rect(city, cell, rect, span[4], span[3], span[5])


## Whether `neighbor` carries the other carriageway of a straight highway pair.
func _parallel_carriageway(city: City, neighbor: Vector2i, mask: int) -> bool:
	if not city.in_bounds(neighbor.x, neighbor.y) or _deck_profiles.has(neighbor): return false
	var code := city.building.atv(neighbor)
	return NetworkShapes.is_highway(code) and network_mask(code, NetworkShapes.Family.HIGHWAY) == mask


## Shoulder-edge points of a straight cell at `across`, from `start` to `end`.
func _deck_line(city: City, cell: Vector2i, ns: bool, across: float, start: float, end: float, samples: int, elevation: float) -> Array[Vector3]:
	var points: Array[Vector3] = []
	for i: int in samples + 1:
		var along := lerpf(start, end, i / float(samples))
		points.append(_point(city, cell, Vector2(across, along) if ns else Vector2(along, across), elevation))
	return points


func _barrier_run(city: City, cell: Vector2i, ns: bool, across: float, start: float, end: float, samples: int, inward: Vector3, median: bool, cap_start: bool, cap_end: bool) -> void:
	var cells: Array[Vector2i] = []
	cells.resize(samples + 1)
	cells.fill(cell)
	_barrier(cells, _deck_line(city, cell, ns, across, start, end, samples, HIGHWAY_ELEVATION - 0.008), _repeat(inward, samples + 1), median, cap_start, cap_end)


## The along-edge span (x..y) of an onramp mouth that joins `cell` from
## `neighbor`, or an empty span when no ramp climbs onto this side.
func _ramp_mouth(city: City, cell: Vector2i, neighbor: Vector2i, ns: bool) -> Vector2:
	if not city.in_bounds(neighbor.x, neighbor.y) or not NetworkShapes.is_onramp(city.building.atv(neighbor)): return Vector2.ZERO
	var ends := NetworkShapes.onramp_endpoints(city.building.atv(neighbor), bool(city.flags.atv(neighbor) & RotationMapper.AXIS_FLAG), 0)
	if neighbor + Vector2i(ends[1]) != cell: return Vector2.ZERO
	var road := Vector2(ends[0])
	var pivot := Vector2(neighbor - cell) + Vector2(0.5, 0.5) + (road + Vector2(ends[1])) * 0.5
	var half := (ROAD_WIDTH + 0.075) * 0.5
	var a := pivot - road * (0.5 - half)
	var b := pivot - road * (0.5 + half)
	var along_a := a.y if ns else a.x
	var along_b := b.y if ns else b.x
	return Vector2(clampf(minf(along_a, along_b), 0, 1), clampf(maxf(along_a, along_b), 0, 1))


## Straight diagonal with the same edge intercepts as the saved bend tile.
## Width is measured on the tile borders, so adjacent straight/diagonal pieces
## share endpoints. Larger highway footprints retain two parallel carriageways.
static func diagonal_strip(mask: int, width: float, start: float = 0.0, end: float = 1.0, radius: float = .5, extent: float = 1.0) -> Array[Vector2]:
	var pivot: Vector2 = PIVOTS[mask]*extent
	var first: Vector2 = BEND_START[mask]
	var last: Vector2 = BEND_END[mask]
	var a := first.lerp(last,start)
	var b := first.lerp(last,end)
	return [pivot+a*(radius-width*.5),pivot+a*(radius+width*.5),pivot+b*(radius+width*.5),pivot+b*(radius-width*.5)]


static func _rect_polygon(rect: Rect2) -> Array[Vector2]:
	return [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y)]


func _block_polygon(city: City, anchor: Vector2i, polygon: Array[Vector2], color: Color, elevation: float, role: int = PhysicalRole.DETAIL) -> void:
	for dy: int in 2:
		for dx: int in 2:
			var local: Array[Vector2] = []
			for p: Vector2 in polygon:
				local.append(p - Vector2(dx, dy))
			for axis: int in 2:
				local = clip_axis(local, axis, 0, true)
				local = clip_axis(local, axis, 1, false)
			if local.size() >= 3:
				_surface_polygon(city, anchor + Vector2i(dx, dy), local, color, elevation, role)


## Clip `polygon` to one side of `boundary` along `axis` (0 = x, 1 = y).
static func clip_axis(polygon: Array[Vector2], axis: int, boundary: float, above: bool) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if polygon.is_empty():
		return out
	var previous := polygon[-1]
	var before := (previous[axis] - boundary) * (1.0 if above else -1.0)
	for point: Vector2 in polygon:
		var distance := (point[axis] - boundary) * (1.0 if above else -1.0)
		if (before >= 0) != (distance >= 0):
			out.append(previous.lerp(point, before / (before - distance)))
		if distance >= 0:
			out.append(point)
		previous = point
		before = distance
	return out


func _highway_supports(city: City, cell: Vector2i, code: int, center: Vector2 = Vector2(0.5, 0.5)) -> void:
	var offsets: Array[Vector2] = [center]
	if code >= NetworkShapes.HIGHWAY_NS_ROAD_EW and code <= NetworkShapes.HIGHWAY_EW_POWER_NS:
		# Both lower transport axes stay clear through their full lane width.
		offsets = [Vector2(0.09, 0.09), Vector2(0.91, 0.09), Vector2(0.09, 0.91), Vector2(0.91, 0.91)]
	for offset: Vector2 in offsets:
		var ground := CityGeometry3D.point_on_ground(city, cell, offset)
		if _deck_profiles.has(cell):
			# Imported wet slope art can have a raw corner above its visible bed.
			ground.y = CityGeometry3D.visible_ground_height(city,cell,offset)
		var previous_group := _physical_group
		_physical_group = NetworkShapes.Family.HIGHWAY
		var lift := BRIDGE_REFERENCE_ELEVATION if _deck_profiles.has(cell) else HIGHWAY_ELEVATION
		var height := _point(city,cell,offset,lift).y-.05-ground.y
		_physical_group = previous_group
		_box(ground + Vector3(0, height / 2, 0), Vector3(0.10, height, 0.10), Color(0.57, 0.54, 0.49))


## Row-major index of the first on-ramp tile past the detail budget, or the
## cell count when the city's ramps fit within it.
static func _first_plain_ramp(city: City) -> int:
	if _onramp_table.is_empty():
		_onramp_table.resize(Buildings.COUNT)
		for code: int in Buildings.COUNT: _onramp_table[code] = 1 if NetworkShapes.is_onramp(code) else 0
	var codes := city.building.data
	var ramps: PackedInt32Array = preload("res://scripts/traffic/city_traffic_highways.gd").cells_with(codes, _onramp_table)
	return ramps[ramp_detail_budget] if ramps.size() > ramp_detail_budget and ramp_detail_budget >= 0 else codes.size()


## A ramp past the detail budget: one pavement ribbon, RAMP_PLAIN_STEPS long
## and two strips wide, over samples of the surface a detailed ramp follows.
## The ribbon is also the ramp's floor. It has no lane lines, slab, barriers
## or pier.
const RAMP_PLAIN_STEPS := 8
func _plain_ramp(city: City, cell: Vector2i, code: int) -> void:
	_physical_group = NetworkShapes.Family.HIGHWAY
	_physical_depth = 0.095
	var ends := NetworkShapes.onramp_endpoints(code, bool(city.flags.atv(cell) & RotationMapper.AXIS_FLAG), 0)
	var road := Vector2(ends[0])
	var high := Vector2(ends[1])
	var pivot := Vector2(0.5, 0.5) + (road + high) * 0.5
	var stencil := _highway_stencil(city, cell)
	var columns: Array[PackedVector3Array] = []
	for across: float in [-ROAD_WIDTH * 0.5, 0.0, ROAD_WIDTH * 0.5]:
		var profile := HighwayHeight.ramp_profile(city,cell,road,high,.5+across,stencil,HIGHWAY_ELEVATION,HighwayGrades.ramp_endpoint(_approach_profiles,_deck_profiles,cell,road,high,.5+across))
		var points := PackedVector3Array()
		for i: int in RAMP_PLAIN_STEPS + 1:
			var t := float(i) / RAMP_PLAIN_STEPS
			var offset := pivot + quarter_turn(-high, -road, t) * (0.5 + across)
			points.append(Vector3(cell.x + offset.x, HighwayHeight.ramp_profile_height(profile, t), cell.y + offset.y))
		columns.append(points)
	for i: int in RAMP_PLAIN_STEPS:
		for k: int in 2:
			_world_quad(cell, columns[k][i], columns[k + 1][i], columns[k][i + 1], columns[k + 1][i + 1], Color(0.34, 0.38, 0.40), PhysicalRole.FLOOR)


## The direction a share `t` of the way round the quarter turn from the axis
## `from` to the axis `to`. The sine and cosine are taken in double precision:
## Vector2.rotated() uses single precision, which rounds differently on
## Windows, so ramps there differed from other platforms in the last bit.
static func quarter_turn(from: Vector2, to: Vector2, t: float) -> Vector2:
	return from * cos(t * PI * 0.5) + to * sin(t * PI * 0.5)


func _ramp(city: City, cell: Vector2i, code: int) -> void:
	if _ramp_plain_from < 0: _ramp_plain_from = _first_plain_ramp(city)
	if cell.y * City.WIDTH + cell.x >= _ramp_plain_from:
		_plain_ramp(city, cell, code)
		return
	_physical_group = NetworkShapes.Family.HIGHWAY
	_physical_depth = 0.095
	var ends := NetworkShapes.onramp_endpoints(code, bool(city.flags.atv(cell) & RotationMapper.AXIS_FLAG), 0)
	var road := Vector2(ends[0])
	var high := Vector2(ends[1])
	# Every quad corner is a (step, lateral offset) sample of the same ramp
	# surface. The radial direction depends only on the step and the height
	# profile only on the lateral offset, so evaluate each once and share them
	# instead of calling _ramp_point per corner.
	var pivot := Vector2(0.5, 0.5) + (road + high) * 0.5
	var stencil := _highway_stencil(city, cell)
	var radials := PackedVector2Array()
	radials.resize(129)
	for i: int in 129:
		radials[i] = quarter_turn(-high, -road, i/128.0)
	var columns: Dictionary = {}
	for surface: int in 3:
		var color: Color = [Color(0.74, 0.72, 0.65), Color(0.34, 0.38, 0.40), HIGHWAY_LANE_DIVIDER][surface]
		var lift: float = [-0.008, 0.0, 0.006][surface]
		# The dense grid is visible only; _ramp_floor records collision.
		var role := PhysicalRole.DETAIL
		# Preserve the full adjoining road width through both mouths and turn.
		var width := ROAD_WIDTH + (0.075 if surface == 0 else 0.0)
		# Emit only the exposed shoulder strips: no dense overlapping layer
		# under the pavement for the physical resolver to partition.
		var bands := 24 if surface==1 else 2
		var lows: Array[Array] = []
		var highs: Array[Array] = []
		for band: int in bands:
			var lo := -width*.5+width*band/bands
			var hi := -width*.5+width*(band+1)/bands
			if surface==0:
				lo = -width*.5 if band==0 else ROAD_WIDTH*.5
				hi = -ROAD_WIDTH*.5 if band==0 else width*.5
			elif surface==2:
				# A solid white edge line along each side of the single lane.
				var edge := RAMP_LANE_WIDTH*.5*(-1.0 if band==0 else 1.0)
				lo = edge-RAMP_EDGE_LINE*.5
				hi = edge+RAMP_EDGE_LINE*.5
			lows.append(_ramp_column(columns, city, cell, road, high, pivot, radials, stencil, lo))
			highs.append(_ramp_column(columns, city, cell, road, high, pivot, radials, stencil, hi))
		for i: int in 128:
			for band: int in bands:
				# One travel lane between paved shoulders: the pavement bands
				# outside the lane take the shoulder's lighter asphalt.
				if surface == 1:
					var middle := -width*.5+width*(band+.5)/bands
					color = RAMP_SHOULDER if absf(middle) > RAMP_LANE_WIDTH*.5 else Color(0.34, 0.38, 0.40)
				var lo_offsets: PackedVector2Array = lows[band][0]
				var lo_heights: PackedFloat64Array = lows[band][1]
				var hi_offsets: PackedVector2Array = highs[band][0]
				var hi_heights: PackedFloat64Array = highs[band][1]
				_world_quad(cell,
					Vector3(cell.x+lo_offsets[i].x, lo_heights[i]+lift, cell.y+lo_offsets[i].y),
					Vector3(cell.x+hi_offsets[i].x, hi_heights[i]+lift, cell.y+hi_offsets[i].y),
					Vector3(cell.x+lo_offsets[i+1].x, lo_heights[i+1]+lift, cell.y+lo_offsets[i+1].y),
					Vector3(cell.x+hi_offsets[i+1].x, hi_heights[i+1]+lift, cell.y+hi_offsets[i+1].y),
					color, role)
	_ramp_floor(city, cell, road, high, pivot, radials, stencil, columns)
	_ramp_structure(city, cell, road, high, pivot, radials, stencil, columns)


## Collision floor of a ramp on every RAMP_FLOOR_STRIDE-th visible step and
## RAMP_FLOOR_BANDS pavement bands, sampling the same surface columns. Driving
## over the visible 128x24 grid made each car tick test hundreds of sliver
## triangles (5-15 ms per tick on a ramp versus 0.2 ms on a road).
const RAMP_FLOOR_STRIDE := 4
const RAMP_FLOOR_BANDS := 6
func _ramp_floor(city: City, cell: Vector2i, road: Vector2, high: Vector2, pivot: Vector2, radials: PackedVector2Array, stencil: PackedFloat64Array, columns: Dictionary) -> void:
	var shoulder := (ROAD_WIDTH + 0.075) * 0.5
	var edges: Array[float] = [-shoulder]
	for band: int in RAMP_FLOOR_BANDS + 1:
		edges.append(-ROAD_WIDTH * 0.5 + ROAD_WIDTH * band / RAMP_FLOOR_BANDS)
	edges.append(shoulder)
	var cols: Array = []
	for across: float in edges:
		cols.append(_ramp_column(columns, city, cell, road, high, pivot, radials, stencil, across))
	for i: int in range(0, 128, RAMP_FLOOR_STRIDE):
		var j := i + RAMP_FLOOR_STRIDE
		for k: int in edges.size() - 1:
			var shoulder_strip := k == 0 or k == edges.size() - 2
			var lift := -0.008 if shoulder_strip else 0.0
			var lo_offsets: PackedVector2Array = cols[k][0]
			var lo_heights: PackedFloat64Array = cols[k][1]
			var hi_offsets: PackedVector2Array = cols[k + 1][0]
			var hi_heights: PackedFloat64Array = cols[k + 1][1]
			var a := Vector3(cell.x+lo_offsets[i].x, lo_heights[i]+lift, cell.y+lo_offsets[i].y)
			var b := Vector3(cell.x+hi_offsets[i].x, hi_heights[i]+lift, cell.y+hi_offsets[i].y)
			var c := Vector3(cell.x+lo_offsets[j].x, lo_heights[j]+lift, cell.y+lo_offsets[j].y)
			var d := Vector3(cell.x+hi_offsets[j].x, hi_heights[j]+lift, cell.y+hi_offsets[j].y)
			var role := PhysicalRole.SHOULDER if shoulder_strip else PhysicalRole.FLOOR
			_record_downward(cell, a, b, c, role)
			_record_downward(cell, b, d, c, role)


## A physical record with the downward winding _emit_triangle gives a
## reversed (_world_quad) face, without a visible triangle.
func _record_downward(cell: Vector2i, a: Vector3, b: Vector3, c: Vector3, role: int) -> void:
	var normal := (b - a).cross(c - a)
	if normal.length_squared() < 0.000000000001: return
	if normal.y > 0: _record_physical_points(cell, c, b, a, role)
	else: _record_physical_points(cell, a, b, c, role)


## The ramp slab below its shoulders, a barrier along each edge and one pier
## under the raised half. The road mouth stays open: the adjoining road's own
## end skirt closes it, and a second face there would share its plane.
func _ramp_structure(city: City, cell: Vector2i, road: Vector2, high: Vector2, pivot: Vector2, radials: PackedVector2Array, stencil: PackedFloat64Array, columns: Dictionary) -> void:
	var half := (ROAD_WIDTH + 0.075) * 0.5
	var at := func(column: Array, i: int, lift: float) -> Vector3:
		var offsets: PackedVector2Array = column[0]
		var heights: PackedFloat64Array = column[1]
		return Vector3(cell.x + offsets[i].x, heights[i] + lift, cell.y + offsets[i].y)
	const BANDS := 6
	var edges: Array = []
	for band: int in BANDS + 1:
		edges.append(_ramp_column(columns, city, cell, road, high, pivot, radials, stencil, -half + 2.0 * half * band / BANDS))
	var soffit := -0.008 - DECK_DEPTH
	for i: int in range(0, 128, 2):
		for band: int in BANDS:
			_world_quad(cell, at.call(edges[band], i, soffit), at.call(edges[band + 1], i, soffit),
				at.call(edges[band], i + 2, soffit), at.call(edges[band + 1], i + 2, soffit), DECK_SOFFIT)
		for edge: Array in [edges[0], edges[BANDS]]:
			_deck_side(cell, at.call(edge, i, -0.008), at.call(edge, i + 2, -0.008))
	for side: float in [-1.0, 1.0]:
		var face := side * (half - BARRIER_INSET)
		var footing := _ramp_column(columns, city, cell, road, high, pivot, radials, stencil, side * (half - BARRIER_INSET - BARRIER_WIDTH * 0.5))
		var heights: PackedFloat64Array = footing[1]
		var cells: Array[Vector2i] = []
		var bases: Array[Vector3] = []
		var inward: Array[Vector3] = []
		for i: int in range(0, 129, 4):
			var p := pivot + radials[i] * (0.5 + face)
			cells.append(cell)
			bases.append(Vector3(cell.x + p.x, heights[i] - 0.008, cell.y + p.y))
			inward.append(Vector3(radials[i].x, 0, radials[i].y) * -side)
		_barrier(cells, bases, inward, false, true, true)
	var center := _ramp_column(columns, city, cell, road, high, pivot, radials, stencil, 0.0)
	var step := 92
	var top: Vector3 = at.call(center, step, -0.05)
	var offset := pivot + radials[step] * 0.5
	var ground := CityGeometry3D.point_on_ground(city, cell, offset)
	if top.y - ground.y > 0.12:
		_box(ground + Vector3(0, (top.y - ground.y) / 2, 0), Vector3(0.10, top.y - ground.y, 0.10), Color(0.57, 0.54, 0.49))


## All 129 step samples of one lateral ramp offset: local surface offsets and
## unlifted heights, computed as _ramp_point does for each step.
func _ramp_column(columns: Dictionary, city: City, cell: Vector2i, road: Vector2, high: Vector2, pivot: Vector2, radials: PackedVector2Array, stencil: PackedFloat64Array, across: float) -> Array:
	if columns.has(across): return columns[across]
	var profile := HighwayHeight.ramp_profile(city,cell,road,high,.5+across,stencil,HIGHWAY_ELEVATION,HighwayGrades.ramp_endpoint(_approach_profiles,_deck_profiles,cell,road,high,.5+across))
	var offsets := PackedVector2Array()
	offsets.resize(129)
	var heights := PackedFloat64Array()
	heights.resize(129)
	for i: int in 129:
		offsets[i] = pivot + radials[i] * (0.5 + across)
		heights[i] = HighwayHeight.ramp_profile_height(profile, i/128.0)
	var column := [offsets, heights]
	columns[across] = column
	return column


func _ramp_point(city: City, cell: Vector2i, road: Vector2, high: Vector2, t: float, across: float, lift: float) -> Vector3:
	var pivot := Vector2(0.5, 0.5) + (road + high) * 0.5
	var radial := quarter_turn(-high, -road, t)
	var offset := pivot + radial * (0.5 + across)
	return Vector3(cell.x+offset.x,HighwayHeight.ramp_height(city,cell,road,high,t,.5+across,_highway_stencil(city,cell),HIGHWAY_ELEVATION,HighwayGrades.ramp_endpoint(_approach_profiles,_deck_profiles,cell,road,high,.5+across))+lift,cell.y+offset.y)


## Independent structure faces do not inherit a seabed or hillside crease.
func _world_quad(cell: Vector2i, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color, role: int = PhysicalRole.DETAIL) -> void:
	_emit_triangle(cell, a, b, c, color, role, true)
	_emit_triangle(cell, b, d, c, color, role, true)


## Emits one visible triangle with downward winding plus its physical record,
## without temporary arrays; degenerate triangles are skipped. An upward-facing
## input is flipped to (a, c, b), or to the full reversal (c, b, a) when
## `reverse_all` is set, as _world_quad does.
func _emit_triangle(cell: Vector2i, a: Vector3, b: Vector3, c: Vector3, color: Color, role: int, reverse_all: bool) -> void:
	var normal := (b - a).cross(c - a)
	if normal.length_squared() < 0.000000000001:
		return
	if normal.y > 0:
		if reverse_all:
			var swap := a
			a = c
			c = swap
		else:
			var swap := b
			b = c
			c = swap
	_faces.push_back(a)
	_faces.push_back(b)
	_faces.push_back(c)
	_record_physical_points(cell, a, b, c, role)
	_colors.push_back(color)
	_colors.push_back(color)
	_colors.push_back(color)
	_cells.push_back(cell)


static var _bridge_families := PackedByteArray()
## The bridge family (`NetworkShapes.Family`) of building code `code`.
static func bridge_family(code: int) -> int:
	if code < 0 or code >= Buildings.COUNT: return _bridge_family_uncached(code)
	if _bridge_families.is_empty():
		_bridge_families.resize(Buildings.COUNT)
		for id: int in Buildings.COUNT: _bridge_families[id] = _bridge_family_uncached(id)
	return _bridge_families[code]


static func _bridge_family_uncached(code: int) -> int:
	if NetworkShapes.is_road_bridge(code):
		return NetworkShapes.Family.ROAD
	if NetworkShapes.is_rail_bridge(code):
		return NetworkShapes.Family.RAIL
	if NetworkShapes.is_power_bridge(code):
		return NetworkShapes.Family.POWER
	return NetworkShapes.Family.NONE


## Complete deck/approach/grade profiles for one city's current detached profile
## inputs, shared by the renderer parts, traffic graphs and naming topologies
## instead of each repeating the same whole-city scans. An input comparison
## guards reuse; callers duplicate before mutating.
##
## Changed inputs can still reuse the profiles exactly. The computation reads
## cell inputs only through whole-city family predicates (bridge, highway and
## ramp codes) and within PROFILE_BRIDGE_REACH cells of bridge and deck cells
## (span ends 1, approach walks 6 along, side branches 6 across, terrain
## stencils 3: at most 10) or
## PROFILE_HIGHWAY_REACH cells of highway and ramp cells, where only terrain
## is read (grade stencils, corner facets); the footprint, pairing and corridor
## code predicates of non-highway neighbours stay false. When every changed
## cell is outside the bridge reach, a terrain change is also outside the
## highway reach, and neither its old nor its new code is a bridge, highway or
## ramp, the computation reads identical values along an identical path, so
## the previous profiles are its result. A code, axis or corner change between
## two non-network codes (palms, rubble, parks, empty ground) is never read.
const PROFILE_BRIDGE_REACH := 12
const PROFILE_HIGHWAY_REACH := 4
## More changed cells than this simply recompute.
const PROFILE_REUSE_LIMIT := 64
static var _shared_profile_inputs: Array = []
static var _shared_deck_profiles: Dictionary = {}
static var _shared_approach_profiles: Dictionary = {}
## Identifies the current shared profiles: every recomputation issues a new
## revision, and profiles set aside and brought back keep the one they had.
static var _shared_profile_revision := 0
## Observational: recomputations and exact reuses after changed inputs.
static var shared_profile_recomputes := 0
static var shared_profile_reuses := 0
## Tests may disable reuse to compare with a fresh computation.
static var profile_reuse := true
## The profiles the current ones last replaced, as [inputs, decks, approaches,
## revision]. Two projections of one map alternate while it is flooded: the
## live city and the flood-free view that naming reads. A request the set-aside
## profiles answer exactly swaps the two instead of recomputing either.
static var _shared_profile_spare: Array = []
## The last revision issued; each computed set of profiles keeps its own.
static var _shared_profile_serial := 0
static func shared_bridge_profiles(city: City) -> Array:
	var inputs := _profile_inputs(city)
	if _shared_profile_inputs.is_empty() or not _same_profile_inputs(inputs, _shared_profile_inputs):
		if not _shared_profile_spare.is_empty() and _same_profile_inputs(inputs, _shared_profile_spare[0]):
			_swap_shared_profiles()
		elif not _shared_profile_inputs.is_empty() and profile_reuse and _same_profile_ground(inputs, _shared_profile_inputs) \
				and _profiles_reusable(_shared_profile_inputs, _as_profile_carrier(inputs, _shared_profile_inputs), _shared_deck_profiles):
			shared_profile_reuses += 1
		elif not _shared_profile_spare.is_empty() and profile_reuse and _same_profile_ground(inputs, _shared_profile_spare[0]) \
				and _profiles_reusable(_shared_profile_spare[0], _as_profile_carrier(inputs, _shared_profile_spare[0]), _shared_profile_spare[1]):
			_swap_shared_profiles()
			shared_profile_reuses += 1
		else:
			if not _shared_profile_inputs.is_empty():
				_shared_profile_spare = [_shared_profile_inputs, _shared_deck_profiles, _shared_approach_profiles, _shared_profile_revision]
			var decks: Dictionary = {}
			var approaches := _build_bridge_profiles(city, decks)
			_shared_deck_profiles = decks
			_shared_approach_profiles = approaches
			_shared_profile_serial += 1
			_shared_profile_revision = _shared_profile_serial
			shared_profile_recomputes += 1
		_shared_profile_inputs = inputs
	return [_shared_deck_profiles, _shared_approach_profiles]


## Whether two input snapshots hold the same layers. The profiles are a
## function of those layers alone, so the City instance carrying them (entry 0)
## does not matter: a detached copy of a city reads exactly as the city does.
static func _same_profile_inputs(a: Array, b: Array) -> bool:
	if a.size() != b.size(): return false
	for i: int in range(1, a.size()):
		if a[i] != b[i]: return false
	return true


## Whether `inputs` can be a later state of the map `old` describes: the same
## City instance, or another instance on identical ground (heights, terrain,
## lattice vertices and sea level), as a detached copy of that city is. Other
## cities are not compared cell by cell.
static func _same_profile_ground(inputs: Array, old: Array) -> bool:
	if inputs[0] == old[0]: return true
	return inputs[1] == old[1] and inputs[2] == old[2] and inputs[6] == old[6] and inputs[8] == old[8]


## `inputs` presented as a later state of the City instance `old` came from,
## so the two can be compared cell by cell whichever instance carries them.
static func _as_profile_carrier(inputs: Array, old: Array) -> Array:
	if inputs[0] == old[0]: return inputs
	var same := inputs.duplicate()
	same[0] = old[0]
	return same


static func _swap_shared_profiles() -> void:
	var spare := _shared_profile_spare
	_shared_profile_spare = [_shared_profile_inputs, _shared_deck_profiles, _shared_approach_profiles, _shared_profile_revision]
	_shared_profile_inputs = spare[0]
	_shared_deck_profiles = spare[1]
	_shared_approach_profiles = spare[2]
	_shared_profile_revision = spare[3]


## Changed cells between two _profile_inputs snapshots as index*4 + classes
## (1: network code/axis/corner bytes, 2: heights, terrain, vertices or flood),
## or [-1] when a global input (city, sea level) differs.
static func _profile_differences(old: Array, now: Array) -> PackedInt32Array:
	if old.is_empty() or old[0] != now[0] or old[8] != now[8]: return PackedInt32Array([-1])
	var cells: Dictionary = {}
	for layer: int in [1, 2, 3, 4, 5]:
		if old[layer] == now[layer]: continue
		var before: Variant = old[layer]
		var after: Variant = now[layer]
		for y: int in City.HEIGHT:
			var row := y * City.WIDTH
			if before.slice(row, row + City.WIDTH) == after.slice(row, row + City.WIDTH): continue
			for x: int in City.WIDTH:
				if before[row + x] != after[row + x]: cells[row + x] = int(cells.get(row + x, 0)) | (2 if layer <= 2 else 1)
	var old_vertices: PackedByteArray = old[6]
	var vertices: PackedByteArray = now[6]
	if old_vertices != vertices:
		if old_vertices.size() != vertices.size(): return PackedInt32Array([-1])
		var columns := City.WIDTH + 1
		for v: int in vertices.size():
			if old_vertices[v] == vertices[v]: continue
			for dy: int in [-1, 0]:
				for dx: int in [-1, 0]:
					var x := v % columns + dx
					var y := v / columns + dy
					if x >= 0 and y >= 0 and x < City.WIDTH and y < City.HEIGHT: cells[y * City.WIDTH + x] = int(cells.get(y * City.WIDTH + x, 0)) | 2
	var old_flood: Dictionary = old[7]
	var flood: Dictionary = now[7]
	if old_flood != flood:
		for collection: Dictionary in [old_flood, flood]:
			for cell: Vector2i in collection:
				if old_flood.has(cell) != flood.has(cell) or old_flood.get(cell) != flood.get(cell): cells[cell.y * City.WIDTH + cell.x] = int(cells.get(cell.y * City.WIDTH + cell.x, 0)) | 2
	var result := PackedInt32Array()
	for index: int in cells: result.append(index * 4 + int(cells[index]))
	return result


static func _profile_source(code: int) -> bool:
	return bridge_family(code) != NetworkShapes.Family.NONE or NetworkShapes.is_highway(code) or NetworkShapes.is_onramp(code)


## Road bores read tunnel codes, heights (tunnel bits) and terrain only: a
## change confined to non-tunnel codes, axes and corners keeps them exact.
static func _tunnels_affected(old: Array, now: Array) -> bool:
	var changed := _profile_differences(old, now)
	if not changed.is_empty() and changed[0] < 0: return true
	var codes: PackedInt32Array = old[3]
	var current: PackedInt32Array = now[3]
	for entry: int in changed:
		if entry & 2 or NetworkShapes.is_tunnel(codes[entry >> 2]) or NetworkShapes.is_tunnel(current[entry >> 2]): return true
	return false


## Whether any profile predicate can distinguish this code from empty ground:
## network families, bridges, ramps, bores and portals. Palms, rubble, parks
## and other non-network codes read exactly like an empty cell.
static func _profile_network_code(code: int) -> bool:
	return _profile_source(code) or NetworkShapes.is_tunnel(code) or NetworkShapes.is_subway_portal(code) 		or NetworkShapes.in_road_family(code) or NetworkShapes.in_rail_family(code) or NetworkShapes.in_power_family(code) 		or Buildings.category(code) == Buildings.Category.BRIDGE


## Whether profiles computed for `old` are exactly those of `now` (see above).
static func _profiles_reusable(old: Array, now: Array, decks: Dictionary) -> bool:
	var changed := _profile_differences(old, now)
	if changed.is_empty(): return true
	if changed[0] < 0 or changed.size() > PROFILE_REUSE_LIMIT: return false
	var codes: PackedInt32Array = old[3]
	var current: PackedInt32Array = now[3]
	for entry: int in changed:
		var index := entry >> 2
		# Codes, axes and corners of non-network cells are never read.
		if entry & 2 == 0 and not _profile_network_code(codes[index]) and not _profile_network_code(current[index]): continue
		if _profile_source(codes[index]) or _profile_source(current[index]): return false
		var cell := Vector2i(index % City.WIDTH, index / City.WIDTH)
		# Every bridge-family cell and highway deck holds a deck entry.
		for deck: Vector2i in decks:
			if absi(deck.x - cell.x) <= PROFILE_BRIDGE_REACH and absi(deck.y - cell.y) <= PROFILE_BRIDGE_REACH: return false
		# Highway profiles read nearby cells only through terrain; the code
		# predicates of non-highway neighbours are false before and after.
		if entry & 2 == 0: continue
		for y: int in range(maxi(cell.y - PROFILE_HIGHWAY_REACH, 0), mini(cell.y + PROFILE_HIGHWAY_REACH + 1, City.HEIGHT)):
			for x: int in range(maxi(cell.x - PROFILE_HIGHWAY_REACH, 0), mini(cell.x + PROFILE_HIGHWAY_REACH + 1, City.WIDTH)):
				if _profile_source(codes[y * City.WIDTH + x]): return false
	return true


## Adds every bridge deck missing from `decks` and returns the approach and
## highway grade profiles that depend on them.
static func _build_bridge_profiles(city: City, decks: Dictionary) -> Dictionary:
	_collect_bridge_decks(city, decks)
	decks.merge(preload("res://scripts/view/city_highway_bridges_3d.gd").profiles(city))
	var approaches := BridgeApproaches.profiles(city, decks)
	approaches.merge(HighwayGrades.profiles(city, decks), true)
	return approaches


func _prepare_bridge_decks(city: City) -> void:
	if _deck_profiles.is_empty():
		# A fresh projection can reuse the whole-city profiles; only partial
		# updates that keep earlier decks need their own collection pass.
		var shared := shared_bridge_profiles(city)
		_deck_profiles.merge(shared[0].duplicate(true))
		_approach_profiles = shared[1].duplicate(true)
		_deck_revision = _shared_profile_revision
		return
	_approach_profiles = _build_bridge_profiles(city, _deck_profiles)
	_deck_revision = -1


## Rigid level spans for every classic bridge cell not already in `decks`.
static func _collect_bridge_decks(city: City, decks: Dictionary) -> void:
	var codes := city.building.data
	for y: int in City.HEIGHT:
		var row := y * City.WIDTH
		for x: int in City.WIDTH:
			var family := bridge_family(codes[row + x])
			if family == NetworkShapes.Family.NONE:
				continue
			var cell := Vector2i(x, y)
			if decks.has(cell):
				continue
			var ew := bool(city.flags.atv(cell) & RotationMapper.AXIS_FLAG)
			var direction := Vector2i.RIGHT if ew else Vector2i.DOWN
			var start := cell
			while _same_bridge(city, start - direction, family, ew):
				start -= direction
			var span: Array[Vector2i] = []
			var p := start
			var water := -INF
			while _same_bridge(city, p, family, ew):
				span.append(p)
				water = maxf(water, city.water_height(p.x, p.y) * CityGeometry3D.HEIGHT + 0.12)
				p += direction
			# Bridge structure remains one rigid, level span. Resolve clearance
			# from both complete bank edges; curved grading belongs on dry roads.
			var deck := water
			for bank: Vector2i in [start-direction,p]:
				if not city.in_bounds(bank.x,bank.y) or city.is_water(bank.x,bank.y): continue
				var toward := direction if bank==start-direction else -direction
				for across: float in [0.0,.5,1.0]:
					var edge := Vector2(.5,.5)+Vector2(toward)*.5
					if ew: edge.y = across
					else: edge.x = across
					deck = maxf(deck,CityGeometry3D.point_on_ground(city,bank,edge).y+.04)
			var span_codes: Array[int] = []
			for at: Vector2i in span: span_codes.append(city.building.atv(at))
			var cable := suspension_cable(span_codes)
			for i: int in span.size():
				var raised := .65 if span_codes[i]==89 else .0
				decks[span[i]] = {"ew":ew,"start":deck+raised,"end":deck+raised,
					"index":i,"length":span.size(),"deck":deck+raised}
				if not cable.is_empty(): decks[span[i]]["cable"] = cable.duplicate()


## The renderer, collision mesh and ambient traffic all use this profile.
static func bridge_height(profile: Dictionary, t: float) -> float:
	return lerpf(profile.start,profile.end,t)


static func _same_bridge(city: City, cell: Vector2i, family: int, ew: bool) -> bool:
	return city.in_bounds(cell.x, cell.y) and bridge_family(city.building.atv(cell)) == family \
		and bool(city.flags.atv(cell) & RotationMapper.AXIS_FLAG) == ew


func _bridge_structure(city: City, cell: Vector2i, code: int) -> void:
	var profile: Dictionary = _deck_profiles[cell]
	var ew: bool = profile.ew
	if int(profile.get("family",0))==NetworkShapes.Family.HIGHWAY:
		# Full highway width, with guards outside both live lanes. Supports
		# reach the resolved deck instead of following the submerged ground.
		_highway_supports(city,cell,code)
		var center := _point(city,cell,Vector2(.5,.5),BRIDGE_REFERENCE_ELEVATION)
		_box(center-Vector3.UP*.05,Vector3(1,.095,1),Color(.57,.54,.49),false)
		for side: float in [-.49,.49]:
			var a := _point(city,cell,Vector2(0,.5+side) if ew else Vector2(.5+side,0),BRIDGE_REFERENCE_ELEVATION)
			var b := _point(city,cell,Vector2(1,.5+side) if ew else Vector2(.5+side,1),BRIDGE_REFERENCE_ELEVATION)
			_beam(a+Vector3.UP*.10,b+Vector3.UP*.10,.025,Color(.46,.52,.52))
			for step: int in 5 if int(profile.index)==int(profile.length)-1 else 4:
				var post := _point(city,cell,Vector2(step*.25,.5+side) if ew else Vector2(.5+side,step*.25),BRIDGE_REFERENCE_ELEVATION)
				_post_faces(cell,post,post+Vector3.UP*.10,.022,Color(.46,.52,.52))
		return
	var forward := Vector3.RIGHT if ew else Vector3.BACK
	var across := Vector3.BACK if ew else Vector3.RIGHT
	var center := _point(city, cell, Vector2(0.5, 0.5), 0.65)
	var concrete := Color(0.57, 0.54, 0.49)
	var steel := Color(0.46, 0.52, 0.52)
	if code == 92:
		# Elevated wires have pylons, without a road slab or bridge guardrail.
		return
	# A solid underside gives the deck depth; parapets leave the travel path open.
	for side: float in [-0.35, 0.35]:
		var steps := 1
		for step: int in steps:
			var t0 := step/float(steps)
			var t1 := (step+1)/float(steps)
			var a := _point(city,cell,Vector2(t0,.5+side) if ew else Vector2(.5+side,t0),.61)
			var b := _point(city,cell,Vector2(t1,.5+side) if ew else Vector2(.5+side,t1),.61)
			_beam(a,b,.095,concrete)
			_beam(a+Vector3.UP*.16,b+Vector3.UP*.16,.035,steel)
	# Guard rails stand on posts at a fixed pitch, continuous across cells.
	for side: float in [-0.35, 0.35]:
		for step: int in 5 if int(profile.index)==int(profile.length)-1 else 4:
			var post := _point(city,cell,Vector2(step*.25,.5+side) if ew else Vector2(.5+side,step*.25),BRIDGE_REFERENCE_ELEVATION)
			_post_faces(cell,post,post+Vector3.UP*.13,.026,steel)
	# Tower cells stand on their own legs, which reach the ground below.
	if code in [87, 90, 106] or (int(profile.index) % 3 == 0 and code == 83):
		for side: float in [-0.34, 0.34]:
			var top := _point(city,cell,Vector2(.5,.5+side) if ew else Vector2(.5+side,.5),.65)-Vector3.UP*.07
			var offset := Vector2(top.x - cell.x, top.z - cell.y)
			var ground := CityGeometry3D.point_on_ground(city, cell, offset)
			if top.y > ground.y:
				_beam(ground, top, 0.13, concrete)
	if code >= 81 and code <= 85:
		# Each suspension unit hangs its own main cable from its towers to the
		# deck anchorages at the unit ends; causeway cells carry no cable.
		var cable: Array = profile.get("cable", [])
		for side: float in [-0.39, 0.39]:
			for step: int in 4:
				var t0 := step / 4.0
				var t1 := (step + 1) / 4.0
				var h0 := cable_height(cable, profile.index + t0)
				var h1 := cable_height(cable, profile.index + t1)
				if h0 < 0 or h1 < 0:
					continue
				var p := _point(city,cell,Vector2(t0,.5+side) if ew else Vector2(.5+side,t0),BRIDGE_REFERENCE_ELEVATION)
				var q := _point(city,cell,Vector2(t1,.5+side) if ew else Vector2(.5+side,t1),BRIDGE_REFERENCE_ELEVATION)
				var a := p + Vector3.UP * h0
				var b := q + Vector3.UP * h1
				_beam(a, b, 0.035, steel, false)
				if h0 > CABLE_ANCHOR + 0.02:
					_beam(p, a, 0.018, steel, false)
		if code in [82, 84]:
			_bridge_tower(city,cell,ew, CABLE_TOP + 0.05, concrete)
	elif code == 86:
		_bridge_tower(city,cell,ew, 1.40, steel)
	if code in [86, 88, 89, 90, 91, 106, 107]:
		var girder_height := 0.46 if code in [90, 91] else 0.38
		var first := 0
		var last := 4
		if code == 86:
			# A lift tower carries the truss of its lift span up to its legs.
			var direction := Vector2i.RIGHT if ew else Vector2i.DOWN
			var before := city.building.atv(cell - direction) in [88, 89] and _deck_profiles.has(cell - direction)
			var after := city.building.atv(cell + direction) in [88, 89] and _deck_profiles.has(cell + direction)
			first = 0 if before else 2
			last = 4 if after else 2
		for side: float in [-0.38, 0.38]:
			for segment: int in range(first, last):
				var t0 := segment/4.0
				var t1 := (segment+1)/4.0
				var p := _point(city,cell,Vector2(t0,.5+side) if ew else Vector2(.5+side,t0),BRIDGE_REFERENCE_ELEVATION)
				var q := _point(city,cell,Vector2(t1,.5+side) if ew else Vector2(.5+side,t1),BRIDGE_REFERENCE_ELEVATION)
				_beam(p+Vector3.UP*girder_height,q+Vector3.UP*girder_height,.055,steel)
				_beam(p, q + Vector3.UP * girder_height, 0.033, steel)
				_beam(p + Vector3.UP * girder_height, q, 0.033, steel)


## Main cable height above the deck at a tower top and at a deck anchorage.
const CABLE_TOP := 1.30
const CABLE_ANCHOR := 0.14
## Lowest point of the cable between two towers, above the deck.
const CABLE_SAG := 0.30


## Cable stations for one rigid span's codes, as flattened [position, height]
## pairs along the span in cells: an anchorage at each outer edge of a
## suspension run and between two adjoining suspension units, and a tower top
## at the center of every tower tile (82/84). Empty when no unit has a tower.
static func suspension_cable(codes: Array[int]) -> Array:
	var stations: Array = []
	var towers := 0
	for i: int in codes.size():
		var hanging := codes[i] >= 81 and codes[i] <= 85
		var previous := i > 0 and codes[i-1] >= 81 and codes[i-1] <= 85
		if hanging and (not previous or (codes[i] in [81, 85] and codes[i-1] in [81, 85])):
			stations.append_array([float(i), CABLE_ANCHOR])
		elif previous and not hanging:
			stations.append_array([float(i), CABLE_ANCHOR])
		if codes[i] in [82, 84]:
			stations.append_array([i + .5, CABLE_TOP])
			towers += 1
	if not codes.is_empty() and codes[-1] >= 81 and codes[-1] <= 85:
		stations.append_array([float(codes.size()), CABLE_ANCHOR])
	return stations if towers > 0 else []


## Cable height above the deck at span position `s` (cells), or -1 where no
## cable hangs: outside every suspension run or between two anchorages.
## Between towers the cable sags to CABLE_SAG; toward an anchorage it eases
## down with its low point at the deck.
static func cable_height(stations: Array, s: float) -> float:
	for i: int in range(0, stations.size() - 2, 2):
		var s0: float = stations[i]
		var s1: float = stations[i + 2]
		if s < s0 - .00001 or s > s1 + .00001:
			continue
		var h0: float = stations[i + 1]
		var h1: float = stations[i + 3]
		var x := clampf((s - s0) / (s1 - s0), 0, 1)
		if h0 >= CABLE_TOP and h1 >= CABLE_TOP:
			return CABLE_SAG + (CABLE_TOP - CABLE_SAG) * (2*x - 1) * (2*x - 1)
		if h0 >= CABLE_TOP:
			return CABLE_ANCHOR + (CABLE_TOP - CABLE_ANCHOR) * (1 - x) * (1 - x)
		if h1 >= CABLE_TOP:
			return CABLE_ANCHOR + (CABLE_TOP - CABLE_ANCHOR) * x * x
		return -1.0
	return -1.0


## Tower legs rise from the ground beneath the deck to a crossbar at `height`
## above the deck, so the tower is also the cell's pier.
func _bridge_tower(city: City, cell: Vector2i, ew: bool, height: float, color: Color) -> void:
	for across: float in [.1, .9]:
		var offset := Vector2(.5, across) if ew else Vector2(across, .5)
		var deck := _point(city, cell, offset, BRIDGE_REFERENCE_ELEVATION)
		var ground := CityGeometry3D.point_on_ground(city, cell, offset)
		_beam(Vector3(deck.x, minf(ground.y, deck.y), deck.z), deck + Vector3.UP * height, .11, color)
	var left := _point(city,cell,Vector2(.5,.05) if ew else Vector2(.05,.5),BRIDGE_REFERENCE_ELEVATION)
	var right := _point(city,cell,Vector2(.5,.95) if ew else Vector2(.95,.5),BRIDGE_REFERENCE_ELEVATION)
	_beam(left+Vector3.UP*height,right+Vector3.UP*height,.10,color)


## A small square post emitted into the shared network surface: visible only,
## it adds no node and no physical record.
func _post_faces(cell: Vector2i, bottom: Vector3, top: Vector3, thickness: float, color: Color) -> void:
	var h := thickness * .5
	var corners: Array[Vector3] = [Vector3(-h,0,-h),Vector3(h,0,-h),Vector3(h,0,h),Vector3(-h,0,h)]
	for i: int in 4:
		var a := corners[i]
		var b := corners[(i+1)%4]
		_emit_side(cell, bottom+a, bottom+b, top+a, top+b, color)


## One outward-facing vertical quad (a,b at the bottom; c,d above them).
func _emit_side(cell: Vector2i, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	for triangle: Array in [[a, b, c], [b, d, c]]:
		_faces.push_back(triangle[0])
		_faces.push_back(triangle[1])
		_faces.push_back(triangle[2])
		_colors.push_back(color)
		_colors.push_back(color)
		_colors.push_back(color)
		_cells.push_back(cell)


func _beam(a: Vector3, b: Vector3, thickness: float, color: Color, physical: bool = true) -> void:
	var delta := b - a
	if delta.length_squared() < 0.000001:
		return
	_node_specs.append([&"beam", a, b, thickness, color, _physical_group])
	var node := MeshInstance3D.new()
	node.mesh = _box_mesh(Vector3(thickness, delta.length(), thickness))
	node.material_override = _structure_material(color)
	if _physical_group==100: node.layers=TUNNEL_RENDER_LAYER
	node.position = (a + b) / 2.0
	node.quaternion = Quaternion(Vector3.UP, delta.normalized())
	add_child(node)
	if physical:
		_physical_boxes.append({"transform": node.transform, "size": Vector3(thickness, delta.length(), thickness)})
		_physical_cache.clear()


func _road_tunnel(city: City, cell: Vector2i, profile: Dictionary) -> void:
	var previous_group := _physical_group
	var previous_depth := _physical_depth
	var first_face := _faces.size()
	var first_cell := _cells.size()
	_drawing_tunnel = true
	_draw_network(city,cell,NetworkShapes.Family.ROAD,5 if profile.inward.y!=0 else 10,.04)
	_drawing_tunnel = false
	var wall := Color(.62,.60,.54)
	var half := RoadTunnels.WIDTH*.5
	# Side walking strips share the road's shoulder height and color.
	for side: float in [-1.0,1.0]:
		_portal_strip(cell,profile,0,1,side*half,side*.3375,Color(.74,.72,.65),-.008,PhysicalRole.SHOULDER)
		var a := _portal_point(cell,profile,0,side*half)
		var b := _portal_point(cell,profile,1,side*half)
		_road_tunnel_shell_quad(cell,a,b,a+Vector3.UP*RoadTunnels.CLEAR_HEIGHT,b+Vector3.UP*RoadTunnels.CLEAR_HEIGHT,wall)
	var start := .78 if profile.entrance else 0.0
	var end := .22 if profile.exit else 1.0
	_road_tunnel_shell_quad(cell,_portal_point(cell,profile,start,-half,RoadTunnels.CLEAR_HEIGHT),
		_portal_point(cell,profile,start,half,RoadTunnels.CLEAR_HEIGHT),_portal_point(cell,profile,end,-half,RoadTunnels.CLEAR_HEIGHT),
		_portal_point(cell,profile,end,half,RoadTunnels.CLEAR_HEIGHT),Color(.38,.42,.45))
	if profile.entrance or profile.exit:
		var depth := .78 if profile.entrance else .22
		var mouth := _portal_point(cell,profile,depth,0)
		var across := Vector3(profile.across.x,0,profile.across.y)
		for side: float in [-half-.05,half+.05]:
			_beam(mouth+across*side,mouth+across*side+Vector3.UP*RoadTunnels.CLEAR_HEIGHT,.09,wall)
		_beam(mouth-across*(half+.095)+Vector3.UP*(RoadTunnels.CLEAR_HEIGHT+.05),mouth+across*(half+.095)+Vector3.UP*(RoadTunnels.CLEAR_HEIGHT+.05),.09,wall)
	_tunnel_faces.append_array(_faces.slice(first_face))
	_tunnel_colors.append_array(_colors.slice(first_face))
	_tunnel_cells.append_array(_cells.slice(first_cell))
	_faces.resize(first_face)
	_colors.resize(first_face)
	_cells.resize(first_cell)
	_physical_group = previous_group
	_physical_depth = previous_depth


func _road_tunnel_shell_quad(cell: Vector2i, a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	var first := _faces.size()
	var first_cell := _cells.size()
	_world_quad(cell,a,b,c,d,color,PhysicalRole.OBSTACLE)
	_tunnel_shell_faces.append_array(_faces.slice(first))
	_tunnel_shell_colors.append_array(_colors.slice(first))
	_tunnel_shell_cells.append_array(_cells.slice(first_cell))
	_faces.resize(first)
	_colors.resize(first)
	_cells.resize(first_cell)


func _portal(city: City, cell: Vector2i) -> void:
	_physical_group = NetworkShapes.Family.ROAD
	_physical_depth = 0.0
	var profile := PortalProfile.profile(city, cell, CityGeometry3D.HEIGHT)
	var depth: float = profile.depth
	var tunnel: bool = profile.tunnel
	_portal_strip(cell, profile, 0, depth + 0.03, -0.30, 0.30,
		Color(0.34, 0.38, 0.40) if tunnel else Color(0.51, 0.50, 0.45), 0.0, PhysicalRole.FLOOR)
	if not tunnel:
		for i: int in 8:
			_portal_strip(cell, profile, i * depth / 8.0, i * depth / 8.0 + 0.026,
				-RAIL_SLEEPER_WIDTH*.5,RAIL_SLEEPER_WIDTH*.5,Color(.40,.33,.26),.008)
		for side: float in [-RAIL_HALF_GAUGE,RAIL_HALF_GAUGE]:
			_portal_strip(cell,profile,0,depth+.03,side-RAIL_HEAD_WIDTH*.5,side+RAIL_HEAD_WIDTH*.5,Color(.72,.75,.71),.014)
	var concrete := Color(0.62, 0.60, 0.54)
	var mouth := _portal_point(cell, profile, depth, 0)
	var across := Vector3(profile.across.x, 0, profile.across.y)
	for side: float in [-0.39, 0.39]:
		_beam(mouth + across * side, mouth + across * side + Vector3.UP * 0.48, 0.11, concrete)
	_beam(mouth - across * 0.44 + Vector3.UP * 0.49, mouth + across * 0.44 + Vector3.UP * 0.49, 0.12, concrete)
	# Dark recess is behind the mouth, with open space above the travel surface.
	_world_quad(cell, _portal_point(cell, profile, depth + 0.025, -0.335),
		_portal_point(cell, profile, depth + 0.025, 0.335),
		_portal_point(cell, profile, depth + 0.025, -0.335) + Vector3.UP * 0.43,
		_portal_point(cell, profile, depth + 0.025, 0.335) + Vector3.UP * 0.43, Color(0.07, 0.09, 0.09), PhysicalRole.OBSTACLE)
	for side: float in [-0.34, 0.34]:
		var a := _portal_point(cell, profile, 0, side)
		var b := _portal_point(cell, profile, depth, side)
		var start_local: Vector2 = profile.outside + profile.across * side
		var end_local: Vector2 = start_local + profile.inward * depth
		var top_a := CityGeometry3D.point_on_ground(city, cell, start_local) + Vector3.UP * 0.06
		var top_b := CityGeometry3D.point_on_ground(city, cell, end_local) + Vector3.UP * 0.06
		_world_quad(cell, a, b, top_a, top_b, concrete, PhysicalRole.OBSTACLE)
		_beam(top_a, top_b, 0.065, concrete)


static func _portal_point(cell: Vector2i, profile: Dictionary, depth: float, across: float, lift: float = 0.0) -> Vector3:
	var offset: Vector2 = profile.outside + profile.inward * depth + profile.across * across
	var y := lerpf(profile.floor_start, profile.floor_end, clampf(depth / float(profile.depth), 0, 1))
	return Vector3(cell.x + offset.x, y + lift, cell.y + offset.y)


func _portal_strip(cell: Vector2i, profile: Dictionary, start: float, end: float, left: float, right: float, color: Color, lift: float = 0.0, role: int = PhysicalRole.DETAIL) -> void:
	_world_quad(cell, _portal_point(cell, profile, start, left, lift), _portal_point(cell, profile, start, right, lift),
		_portal_point(cell, profile, end, left, lift), _portal_point(cell, profile, end, right, lift), color, role)


## Extraction is independent of mesh nodes, visibility and render batching.
## Callers receive detached snapshots; mutating them does not affect this layer.
func physical_data() -> Dictionary:
	if _physical_cache.is_empty(): _resolve_physical()
	return _copy_physical_data()


func physical_data_during_loading(budget: LoadBudget) -> Dictionary:
	if _physical_cache.is_empty(): await _resolve_physical_during_loading(budget)
	return _copy_physical_data()


## Free the resolved Explore surfaces. The next request resolves them in full,
## with the same result.
func release_physical_data() -> void:
	_physical_cache = {}
	_physics_incremental = null


func _copy_physical_data() -> Dictionary:
	var result := _physical_cache.duplicate(true)
	result["road_tunnels"] = _road_tunnels.duplicate(true)
	return result


func _record_physical_points(cell: Vector2i, a: Vector3, b: Vector3, c: Vector3, role: int) -> void:
	if role == PhysicalRole.DETAIL: return
	_physical_cache.clear()
	if role == PhysicalRole.OBSTACLE:
		_physical_obstacles.push_back(a)
		_physical_obstacles.push_back(b)
		_physical_obstacles.push_back(c)
		# Portal recesses and retaining walls stop actors from either side.
		_physical_obstacles.push_back(c)
		_physical_obstacles.push_back(b)
		_physical_obstacles.push_back(a)
		return
	_physical_cells.push_back(cell.x)
	_physical_cells.push_back(cell.y)
	_physical_groups.push_back(_physical_group)
	_physical_roles.push_back(role)
	_physical_depths.push_back(_physical_depth)
	_physical_triangles.push_back(a)
	_physical_triangles.push_back(b)
	_physical_triangles.push_back(c)


func clear_physical_patches() -> void:
	_physical_cells.clear()
	_physical_groups.clear()
	_physical_roles.clear()
	_physical_depths.clear()
	_physical_triangles.clear()


## Detached copies of the records whose cell lies inside `region`.
func physical_patches_in(region: Rect2i) -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	for index: int in _physical_depths.size():
		if region.has_point(Vector2i(_physical_cells[index*2], _physical_cells[index*2+1])):
			records.append(_physical_patch_record(index))
	return records


func _physical_patch_record(index: int) -> Dictionary:
	return {"cell": Vector2i(_physical_cells[index*2], _physical_cells[index*2+1]), "group": _physical_groups[index],
		"role": _physical_roles[index], "triangle": _physical_triangles.slice(index*3, index*3+3), "depth": _physical_depths[index]}


## Partition each logical surface from the highest-priority material outward.
## Asphalt owns its footprint, shoulder owns only its exposed strips, and verge
## fills the remainder. This also removes the overlapping rectangles of junctions.
func _resolve_physical() -> void:
	_physical_cache = _physical_work().call()
	if not _regions.is_empty() and incremental_physics: _physical_dirty = {}


func _resolve_physical_during_loading(budget: LoadBudget) -> void:
	# Any extension registration belongs on the main thread.
	NativePhysics.available()
	_physical_cache = await budget.background(_physical_work())
	if not _regions.is_empty() and incremental_physics: _physical_dirty = {}


func _physical_work() -> Callable:
	if not _regions.is_empty() and incremental_physics:
		# Region layers re-resolve only what their changes can reach; the result
		# is byte-identical to the full resolution below.
		if _physics_incremental == null: _physics_incremental = PhysicsIncremental.new()
		var origins: Array[Vector2i] = []
		for origin: Vector2i in _regions: origins.append(origin)
		origins.sort_custom(func(a: Vector2i,b: Vector2i) -> bool: return a.y < b.y or (a.y == b.y and a.x < b.x))
		var parts: Array = []
		for origin: Vector2i in origins:
			var part: CityNetworks3D = _regions[origin]
			parts.append([part._physical_cells, part._physical_groups, part._physical_roles, part._physical_depths, part._physical_triangles, part._physical_obstacles])
		var resolver := _physics_incremental
		var aggregate := [_physical_cells, _physical_groups, _physical_roles, _physical_depths, _physical_triangles, _physical_obstacles]
		var dirty := _physical_dirty
		var boxes := _physical_boxes
		return func() -> Dictionary:
			var resolved: Array = resolver.resolve(origins, parts, aggregate, dirty)
			return {"physical_floor_faces": resolved[0], "physical_obstacle_faces": resolved[1], "physical_boxes": boxes.duplicate(true)}
	return NativePhysics.resolve_packed.bind(_physical_cells, _physical_groups, _physical_roles, _physical_depths, _physical_triangles, _physical_boxes, _physical_obstacles)


## Everything the bridge, approach, highway and tunnel profiles read: network
## codes, axes, highway corners, heights, terrain, terrain vertices and flood
## data. Developed lots (codes >= 112) never affect those profiles, so their
## codes and flags are blanked and building growth does not invalidate them.
## The masked layers are derived per row; rows whose raw building, flag and
## zone bytes equal the previous call's snapshot keep their masked values.
static var _profile_input_cache: Array = []
static func _profile_inputs(city: City) -> Array:
	var vertices: PackedByteArray = city.terrain_surface.vertices if city.terrain_surface is TerrainSurface else PackedByteArray()
	# Masking reads each raw byte alone, so the snapshot serves any City
	# instance holding the same bytes (a detached copy as well as its source).
	if not _profile_input_cache.is_empty():
		var raw: Array = _profile_input_cache[1]
		var masked: Array = _profile_input_cache[2]
		var layers := [city.building.data, city.flags.data, city.zone.data]
		if layers != raw:
			masked = [masked[0].duplicate(), masked[1].duplicate(), masked[2].duplicate()]
			for y: int in City.HEIGHT:
				var row := y * City.WIDTH
				var same := true
				for layer: int in 3:
					if layers[layer].slice(row, row + City.WIDTH) != raw[layer].slice(row, row + City.WIDTH): same = false; break
				if same: continue
				for i: int in range(row, row + City.WIDTH):
					var code: int = layers[0][i]
					var building := Buildings.NONE if code >= Buildings.RES_1X1_FIRST else code
					masked[0][i] = building
					masked[1][i] = layers[1][i] & RotationMapper.AXIS_FLAG if building != Buildings.NONE else 0
					masked[2][i] = Zones.corners(layers[2][i]) if code >= NetworkShapes.HIGHWAY_CORNER_NE and code <= NetworkShapes.HIGHWAY_JUNCTION else 0
			_profile_input_cache = [city.get_instance_id(), [layers[0].duplicate(), layers[1].duplicate(), layers[2].duplicate()], masked]
		return [city.get_instance_id(),city.altitude.data.duplicate(),city.terrain.data.duplicate(),masked[0],masked[1],masked[2],vertices.duplicate(),city.flood_overlay.duplicate(true),city.sea_level]
	var result := _profile_inputs_full(city)
	_profile_input_cache = [city.get_instance_id(), [city.building.data.duplicate(), city.flags.data.duplicate(), city.zone.data.duplicate()], [result[3], result[4], result[5]]]
	return result


## The complete per-cell masking that _profile_inputs maintains incrementally.
static func _profile_inputs_full(city: City) -> Array:
	var buildings := city.building.data.duplicate()
	var flags := city.flags.data.duplicate()
	var corners := city.zone.data.duplicate()
	for i: int in buildings.size():
		var code: int = buildings[i]
		if code >= Buildings.RES_1X1_FIRST: buildings[i] = Buildings.NONE
		flags[i] = flags[i] & RotationMapper.AXIS_FLAG if buildings[i] != Buildings.NONE else 0
		corners[i] = Zones.corners(corners[i]) if code >= NetworkShapes.HIGHWAY_CORNER_NE and code <= NetworkShapes.HIGHWAY_JUNCTION else 0
	var vertices: PackedByteArray = city.terrain_surface.vertices if city.terrain_surface is TerrainSurface else PackedByteArray()
	return [city.get_instance_id(),city.altitude.data.duplicate(),city.terrain.data.duplicate(),buildings,flags,corners,vertices.duplicate(),city.flood_overlay.duplicate(true),city.sea_level]
