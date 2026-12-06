# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Read-only transient feedback; never advances simulation or consumes random state.
class_name CityFeedback3D
extends Node3D

const CrashPlane := preload("res://scripts/view/crash_plane_3d.gd")

signal plane_impacted

var city: City
var catalog: CityModelCatalog
var buildings: CityBuildings3D
var lot_revision := 0
var markers: Node3D
var power_markers: Node3D
var traffic: MultiMeshInstance3D
var disaster_visuals: Node3D
var _crash_plane: CrashPlane
var _disaster_nodes: Dictionary = {}
var _building_fire_material: ShaderMaterial
var _building_fire_seconds := 0.0
var _has_building_fires := false
## Per-visual glide between the simulation's daily positions:
## key -> {from, to, t, h_from, h_to, yaw}.
var _disaster_motion: Dictionary = {}
## Real seconds one simulated day takes at the current speed. Moving incidents
## walk, spin or fly from one day's tile to the next over this time instead of
## jumping a whole day's distance at once.
var day_seconds := 0.8
## Incidents that travel across the city, which the camera can follow.
const MOVING_INCIDENTS: Array[StringName] = [&"tornado", &"monster", &"beam", &"plane"]
## Turning to a new heading takes about this share of a day.
const TURN_DAYS := 0.35
## Moves longer than this (a load, or a crowd record changing places) cut
## rather than glide; the longest daily move, a landing plane, is shorter.
const GLIDE_LIMIT := 12.0
var _signature := 0
var _power_signature: Variant = null
var _power_texture: Texture2D
var _power_geometry_signature: Variant = null
var _traffic_batch: MultiMesh
var _traffic_buffer := PackedFloat32Array()
var _catalog_key: Array = []
var _catalog_hash := 0
## While exploring at street level the overview's unpowered bolts (drawn
## through walls at a fixed pixel size) are hidden.
var _exploring := false


func _ready() -> void:
	markers = Node3D.new()
	markers.name = "IncidentMarkers"
	add_child(markers)
	power_markers = Node3D.new()
	power_markers.name = "PowerWarnings"
	power_markers.visible = not _exploring
	add_child(power_markers)
	traffic = MultiMeshInstance3D.new()
	add_child(traffic)
	disaster_visuals = Node3D.new()
	disaster_visuals.name = "Disasters"
	add_child(disaster_visuals)
	sync_power()


## Hide the overview-only power warnings while an Explore camera is in use;
## they reappear unchanged on returning to Build.
func set_exploring(on: bool) -> void:
	_exploring = on
	if power_markers != null: power_markers.visible = not on


func is_exploring() -> bool:
	return _exploring


## Attach the same city used by the other view layers.
func bind_city(value: City) -> void:
	city = value
	_signature = 0
	clear()
	sync_power()


## Remove all transient models immediately from this view.
func clear() -> void:
	_signature = 0
	_building_fire_seconds = 0.0
	_has_building_fires = false
	if _building_fire_material != null:
		_building_fire_material.set_shader_parameter(&"playback_seconds", 0.0)
	_power_signature = null
	_power_geometry_signature = null
	if markers != null:
		for child: Node in markers.get_children():
			markers.remove_child(child)
			child.queue_free()
	if power_markers != null:
		for child: Node in power_markers.get_children():
			power_markers.remove_child(child)
			child.queue_free()
	if traffic != null:
		traffic.multimesh = null
	_clear_crash_plane()
	_sync_disasters([])


## Number of visible incident and response-crew markers.
func marker_count() -> int:
	return markers.get_child_count() if markers != null else 0


## Power warnings remain independent of vehicles, fire and response crews.
func power_warning_count() -> int:
	return power_markers.get_child_count() if power_markers != null else 0


## Project the power flags once per building footprint; the city is only read.
func sync_power(layers: Dictionary = {}) -> void:
	if city == null or power_markers == null:
		return
	if layers.is_empty(): layers = _layer_hashes()
	# Raw packed writes are public, so compare content rather than notifications.
	# Geometry and catalog data cannot create a warning: only inspect them when
	# a warning exists. Keep existing nodes when unrelated flags/terrain change.
	# Each layer is hashed once per call and shared with sync_runtime.
	var signature := hash([layers.flags, layers.building, layers.zone])
	if _power_signature == null or signature != _power_signature:
		_power_signature = signature
		var existing: Dictionary = {}
		for child: Node in power_markers.get_children():
			existing[child.get_meta("cell")] = child
		var seen: Dictionary = {}
		var buildings := city.building.data
		var flags := city.flags.data
		for i: int in buildings.size():
			var code := buildings[i]
			# Zoning makes natural tree tiles conductive, but trees need no power.
			if code == Buildings.NONE or Buildings.is_tree(code) or (flags[i] & (TileFlags.CONDUCTS_POWER | TileFlags.POWERED)) != TileFlags.CONDUCTS_POWER:
				continue
			# Bridges carry electricity but do not need an outage warning.
			if Buildings.category(code) == Buildings.Category.BRIDGE:
				continue
			# Conductive farm plots with no electrical load cannot have an outage.
			if Buildings.is_agricultural(code) and UtilityParams.power_load(code) == 0:
				continue
			var anchor := city.anchor_of(i % City.WIDTH, i / City.WIDTH)
			if seen.has(anchor):
				continue
			seen[anchor] = true
			var warning: Sprite3D = existing.get(anchor)
			if warning == null:
				_power_marker(anchor, code)
			else:
				existing.erase(anchor)
				if int(warning.get_meta("code")) != code:
					_power_marker(anchor, code, warning)
		for child: Node in existing.values():
			power_markers.remove_child(child)
			child.queue_free()
	if power_markers.get_child_count() == 0:
		_power_geometry_signature = null
		return
	var geometry_signature := hash([layers.altitude, layers.terrain, layers.flood,
		layers.vertices, _catalog_signature()])
	if _power_geometry_signature != null and geometry_signature == _power_geometry_signature:
		return
	_power_geometry_signature = geometry_signature
	for warning: Sprite3D in power_markers.get_children():
		_power_marker(warning.get_meta("cell"), int(warning.get_meta("code")), warning)


## One content hash per city layer read by the feedback signatures.
func _layer_hashes() -> Dictionary:
	var vertices: PackedByteArray = city.terrain_surface.vertices if city.terrain_surface is TerrainSurface else PackedByteArray()
	return {"flags": hash(city.flags.data), "building": hash(city.building.data), "zone": hash(city.zone.data),
		"altitude": hash(city.altitude.data), "terrain": hash(city.terrain.data), "flood": hash(city.flood_overlay),
		"vertices": hash(vertices)}


## Entry roof heights place warnings. The catalog's entries change only through
## load_manifest, so rehash them only for a new catalog or revision.
func _catalog_signature() -> int:
	if catalog == null: return hash({})
	var key := [catalog.get_instance_id(), catalog.revision, catalog.entries.size()]
	if key != _catalog_key:
		_catalog_key = key
		_catalog_hash = hash(catalog.entries)
	return _catalog_hash


func _power_marker(anchor: Vector2i, code: int, warning: Sprite3D = null) -> void:
	if _power_texture == null:
		_power_texture = _bolt_texture()
	var height := 0.75
	if catalog != null and catalog.entries.has(code):
		height = float(catalog.entries[code].height)
	elif code >= Buildings.RES_1X1_FIRST:
		height = 4.0 if Buildings.category(code) == Buildings.Category.ARCOLOGY else 0.35 + float((code - Buildings.RES_1X1_FIRST) % 16) * 0.12
	var size := Buildings.size(code)
	var roof := CityGeometry3D.surface_height(city, anchor) + height
	var is_new := warning == null
	if is_new:
		warning = Sprite3D.new()
	warning.name = "PowerWarning"
	warning.texture = _power_texture
	warning.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	warning.shaded = false
	warning.no_depth_test = true
	warning.pixel_size = 0.016
	warning.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	warning.position = Vector3(anchor.x + size.x * 0.5, roof + 0.5, anchor.y + size.y * 0.5)
	warning.set_meta("cell", anchor)
	warning.set_meta("code", code)
	warning.set_meta("roof_height", roof)
	if is_new:
		power_markers.add_child(warning)


## A yellow lightning bolt with a dark outline stays readable at every camera
## direction and shares no geometry with the incident markers.
static func _bolt_texture() -> Texture2D:
	var image := Image.create(32, 48, false, Image.FORMAT_RGBA8)
	var polygon := PackedVector2Array([Vector2(18, 3), Vector2(5, 26), Vector2(15, 26),
		Vector2(11, 45), Vector2(28, 18), Vector2(19, 18), Vector2(24, 3)])
	for y: int in 48:
		for x: int in 32:
			var point := Vector2(x + 0.5, y + 0.5)
			if Geometry2D.is_point_in_polygon(point, polygon):
				image.set_pixel(x, y, Color(1.0, 0.82, 0.12))
				continue
			for offset: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
				if Geometry2D.is_point_in_polygon(point + offset * 1.5, polygon):
					image.set_pixel(x, y, Color(0.16, 0.11, 0.04))
					break
	return ImageTexture.create_from_image(image)


## Accept the public entity helper's normalized records, including incidents.
func sync_records(records: Array) -> void:
	var vehicles: Array = []
	var incidents: Array[Dictionary] = []
	var fires: Array[Vector2i] = []
	var crews: Dictionary = {}
	var has_crash_plane := false
	for raw: Variant in records:
		var record := CityEntityRecords.normalize(raw, &"car")
		if record.is_empty() or record.kind == &"hurricane":
			continue
		var position: Vector2 = record.pos
		if not position.is_finite() or city == null or not city.in_bounds(int(position.x), int(position.y)):
			continue
		var is_crash: bool = record.kind == &"plane" and record.get("source", &"") == &"disasters"
		var crash_site: Vector2i = record.get("crash_site", Vector2i(-1, -1))
		if is_crash and city.in_bounds(crash_site.x, crash_site.y):
			if _crash_plane == null or _crash_plane.crash_site != crash_site:
				begin_crash_plane(position, crash_site)
			if _crash_plane != null: _crash_plane.follow_record(position)
			has_crash_plane = true
		elif CityDisasterVisual3D.KINDS.has(record.kind) or is_crash:
			incidents.append(record)
		elif record.kind == &"fire":
			fires.append(Vector2i(position))
		elif String(record.kind).ends_with("_crew"):
			crews[Vector2i(position)] = true
		else:
			vehicles.append(record)
	if not has_crash_plane and _crash_plane != null: _crash_plane.finish_approach()
	_sync_disasters(incidents)
	sync_runtime(vehicles, {"fires": fires}, crews)


## Start from the incident notice as well as from saved snapshots. An unpaced
## simulation frame can otherwise start and finish a nearby crash in one batch.
func begin_crash_plane(entry: Vector2, crash_site: Vector2i) -> void:
	if disaster_visuals == null or city == null or not city.in_bounds(crash_site.x, crash_site.y): return
	_clear_crash_plane()
	_crash_plane = CrashPlane.new()
	_crash_plane.name = "CrashPlane"
	_crash_plane.impacted.connect(func() -> void: plane_impacted.emit())
	disaster_visuals.add_child(_crash_plane)
	_crash_plane.begin(city, entry, crash_site)


func _clear_crash_plane() -> void:
	if _crash_plane == null: return
	disaster_visuals.remove_child(_crash_plane)
	_crash_plane.queue_free()
	_crash_plane = null


func _sync_disasters(records: Array) -> void:
	if disaster_visuals == null: return
	var seen: Dictionary = {}
	var counts: Dictionary = {}
	for record: Dictionary in records:
		var kind: StringName = record.kind
		var index := int(counts.get(kind, 0))
		counts[kind] = index + 1
		var key := "%s:%d" % [kind, index]
		seen[key] = true
		var pos: Vector2 = record.pos
		var yaw := -float(record.heading) * PI / 4.0
		var visual: CityDisasterVisual3D = _disaster_nodes.get(key)
		if visual == null:
			visual = CityDisasterVisual3D.new()
			visual.build(kind, hash(Vector3i(int(pos.x), int(pos.y), index)))
			disaster_visuals.add_child(visual)
			visual.set_process(false)
			visual.set_animation_phase(float(posmod(int(pos.x) * 73 + int(pos.y) * 157, 997)) / 997.0)
			_disaster_nodes[key] = visual
			var h := _incident_height(pos)
			_disaster_motion[key] = {"from": pos, "to": pos, "t": 1.0, "h_from": h, "h_to": h, "yaw": yaw}
			visual.rotation.y = yaw
			_place_incident(visual, _disaster_motion[key])
			continue
		var motion: Dictionary = _disaster_motion[key]
		motion.yaw = yaw
		if pos == motion.to:
			continue
		var shown: Vector2 = (motion.from as Vector2).lerp(motion.to, motion.t)
		var limit := 1.5 if kind == &"riot" else GLIDE_LIMIT
		if shown.distance_to(pos) > limit:
			# Not a walk: show the new place at once.
			var h := _incident_height(pos)
			motion.merge({"from": pos, "to": pos, "t": 1.0, "h_from": h, "h_to": h}, true)
			visual.rotation.y = yaw
		else:
			motion.h_from = lerpf(motion.h_from, motion.h_to, motion.t)
			motion.merge({"from": shown, "to": pos, "t": 0.0, "h_to": _incident_height(pos)}, true)
		_place_incident(visual, motion)
	for key: String in _disaster_nodes.keys():
		if seen.has(key): continue
		var visual: CityDisasterVisual3D = _disaster_nodes[key]
		disaster_visuals.remove_child(visual)
		visual.queue_free()
		_disaster_nodes.erase(key)
		_disaster_motion.erase(key)


## Move each incident along its glide and turn it toward its heading. Called
## once a frame with the frame time; pass 0 while the city is paused, which
## holds every incident (and Tsawhawbitts' stride) where it stands.
func advance_disasters(delta: float) -> void:
	if not is_finite(delta) or delta < 0.0:
		return
	var span := maxf(day_seconds, 0.01)
	if _crash_plane != null and not _crash_plane.advance(delta, span):
		_clear_crash_plane()
	if delta == 0.0: return
	var playback := delta * GameClock.SECONDS_PER_DAY[GameClock.Speed.SLOW] / span
	if _has_building_fires:
		_building_fire_seconds += playback
		_building_fire_material.set_shader_parameter(&"playback_seconds", _building_fire_seconds)
	if markers != null:
		for marker: Node in markers.get_children():
			if marker is CityDisasterVisual3D:
				marker.advance_playback(playback)
	for key: String in _disaster_nodes:
		var visual: CityDisasterVisual3D = _disaster_nodes[key]
		visual.advance_playback(playback)
		var motion: Dictionary = _disaster_motion[key]
		var before: Vector2 = (motion.from as Vector2).lerp(motion.to, motion.t)
		motion.t = minf(1.0, float(motion.t) + delta / span)
		var now := _place_incident(visual, motion)
		var turn := angle_difference(visual.rotation.y, motion.yaw)
		if absf(turn) < 0.001:
			visual.rotation.y = motion.yaw
		else:
			visual.rotation.y += turn * (1.0 - exp(-delta / (span * TURN_DAYS)))
		if visual.kind == &"monster":
			# Lock the stride to the ground covered so the feet stay planted.
			var speed := before.distance_to(now) / delta if delta > 0.0 else 0.0
			visual.walk(speed, delta)


## Where the first moving incident (the tornado, Tsawhawbitts, a falling plane
## or a stray beam) is drawn now, or INF when there is none.
func moving_incident_point() -> Vector3:
	if _crash_plane != null: return _crash_plane.position
	for key: String in _disaster_nodes:
		var visual: CityDisasterVisual3D = _disaster_nodes[key]
		if visual.kind in MOVING_INCIDENTS:
			return visual.position
	return Vector3.INF


func _place_incident(visual: Node3D, motion: Dictionary) -> Vector2:
	var t := float(motion.t)
	var pos: Vector2 = (motion.from as Vector2).lerp(motion.to, t)
	visual.position = Vector3(pos.x + 0.5, lerpf(motion.h_from, motion.h_to, t), pos.y + 0.5)
	return pos


func _incident_height(pos: Vector2) -> float:
	var cell := Vector2i(clampi(int(pos.x), 0, City.WIDTH - 1), clampi(int(pos.y), 0, City.HEIGHT - 1))
	return CityGeometry3D.surface_height(city, cell)


## Synchronize external snapshots without retaining mutable simulation records.
func sync_runtime(vehicles: Array, events: Dictionary, utility_cells: Dictionary) -> void:
	if city == null or markers == null:
		return
	var layers := _layer_hashes()
	sync_power(layers)
	var fires: Array = events.get("fires", [])
	var signature := hash([events, utility_cells, layers.altitude, layers.terrain,
		layers.building, layers.zone, layers.vertices, layers.flood,
		_catalog_signature() if not fires.is_empty() else 0, lot_revision if not fires.is_empty() else 0])
	if signature != _signature:
		_signature = signature
		_has_building_fires = false
		var remaining_fires: Dictionary = {}
		for child: Node in markers.get_children():
			if child is CityDisasterVisual3D and child.has_meta("fire_key"):
				remaining_fires[child.get_meta("fire_key")] = child
				continue
			markers.remove_child(child)
			child.queue_free()
		var seen_fires: Dictionary = {}
		for cell: Vector2i in fires:
			if not city.in_bounds(cell.x, cell.y): continue
			var code := city.building_at(cell.x, cell.y)
			var is_lot := code >= Buildings.RES_1X1_FIRST and not Buildings.is_agricultural(code) and not Buildings.is_agricultural_cell(code)
			var anchor := city.anchor_of(cell.x, cell.y) if is_lot else cell
			var key := Vector3i(anchor.x, anchor.y, code if is_lot else 0)
			if seen_fires.has(key): continue
			seen_fires[key] = true
			_fire_marker(key, remaining_fires.get(key))
			remaining_fires.erase(key)
		for child: Node in remaining_fires.values():
			markers.remove_child(child)
			child.queue_free()
		for cell: Vector2i in utility_cells:
			_marker(cell, Color(1, 0.84, 0.15), 0.3)
	var valid: Array[Dictionary] = []
	for raw: Variant in vehicles:
		var record := CityEntityRecords.normalize(raw, &"car")
		if record.is_empty():
			continue
		var pos: Vector2 = record.pos
		if pos.is_finite() and pos.x >= 0 and pos.y >= 0 and pos.x < City.WIDTH and pos.y < City.HEIGHT:
			valid.append(record)
	if valid.is_empty():
		traffic.multimesh = null
		return
	if _traffic_batch == null:
		var mesh := BoxMesh.new()
		mesh.size = Vector3(0.14, 0.12, 0.3)
		mesh.material = CityGeometry3D.material(Color(0.95, 0.8, 0.55))
		_traffic_batch = MultiMesh.new()
		_traffic_batch.transform_format = MultiMesh.TRANSFORM_3D
		_traffic_batch.mesh = mesh
	var batch := _traffic_batch
	if valid.size() > batch.instance_count:
		batch.instance_count = maxi(valid.size(), maxi(16, batch.instance_count * 2))
		_traffic_buffer.resize(batch.instance_count * 12)
	batch.visible_instance_count = valid.size()
	for i: int in valid.size():
		var record: Dictionary = valid[i]
		var pos: Vector2 = record.pos
		var altitude := float(record.altitude) if is_finite(float(record.altitude)) else 0.0
		var ground := CityGeometry3D.ground_height(city, Vector2i(pos))
		var pose := Transform3D(Basis(Vector3.UP, float(record.heading) * PI / 4.0),
			Vector3(pos.x + 0.5, ground + 0.13 + altitude * CityGeometry3D.HEIGHT, pos.y + 0.5))
		var offset := i * 12
		_traffic_buffer[offset] = pose.basis.x.x
		_traffic_buffer[offset + 1] = pose.basis.y.x
		_traffic_buffer[offset + 2] = pose.basis.z.x
		_traffic_buffer[offset + 3] = pose.origin.x
		_traffic_buffer[offset + 4] = pose.basis.x.y
		_traffic_buffer[offset + 5] = pose.basis.y.y
		_traffic_buffer[offset + 6] = pose.basis.z.y
		_traffic_buffer[offset + 7] = pose.origin.y
		_traffic_buffer[offset + 8] = pose.basis.x.z
		_traffic_buffer[offset + 9] = pose.basis.y.z
		_traffic_buffer[offset + 10] = pose.basis.z.z
		_traffic_buffer[offset + 11] = pose.origin.z
	batch.buffer = _traffic_buffer
	traffic.multimesh = batch


func _fire_marker(key: Vector3i, node: CityDisasterVisual3D) -> void:
	var anchor := Vector2i(key.x, key.y)
	var code := key.z
	var seed_value := posmod(anchor.x * 73 + anchor.y * 157, 997)
	var is_new := node == null
	if is_new:
		node = CityDisasterVisual3D.new()
		node.set_meta("fire_key", key)
	if code == 0:
		if is_new: node.build(&"fire")
		node.position = Vector3(anchor.x + 0.5, CityGeometry3D.surface_height(city, anchor), anchor.y + 0.5)
	else:
		var span := Buildings.size(code)
		var has_model := catalog != null and catalog.entries.has(code)
		var height := float(catalog.entries[code].height) if has_model else CityBuildings3D.placeholder_height(code)
		var lot := buildings.projected_lot_at(anchor, code) if buildings != null else null
		if lot != null:
			node.transform = lot.transform
		else:
			var floor := CityBuildings3D.base_height(city, Rect2i(anchor, span), code)
			node.position = Vector3(anchor.x + span.x * 0.5, floor, anchor.y + span.y * 0.5)
		var sites := catalog.fire_sites(code, height, lot) if catalog != null else CityModelCatalog.BuildingFireSites.sample(null, span, height)
		if _building_fire_material == null:
			_building_fire_material = ShaderMaterial.new()
			_building_fire_material.shader = load("res://shaders/building_fire.gdshader") as Shader
		_has_building_fires = true
		node.set_fire_sites(sites, span, height, seed_value, _building_fire_material)
	if is_new:
		markers.add_child(node)
		node.set_process(false)
		if code == 0: node.set_animation_phase(float(seed_value) / 997.0)


func _marker(cell: Vector2i, color: Color, height: float) -> void:
	if not city.in_bounds(cell.x, cell.y):
		return
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0
	mesh.bottom_radius = 0.18
	mesh.height = height
	mesh.radial_segments = 5
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = CityGeometry3D.material(color)
	node.position = Vector3(cell.x + 0.5, CityGeometry3D.ground_height(city, cell) + height / 2.0 + 0.3, cell.y + 0.5)
	markers.add_child(node)
