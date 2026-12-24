# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Aerial orthographic presentation of the live city; construction stays in Builder.
class_name CityView3D
extends CanvasLayer

const LoadBudget := preload("res://scripts/view/loading_frame_budget.gd")

signal view_changed
## The player moved the camera themselves (drag, keys, scroll or a pan gesture).
signal camera_moved_by_player
signal geometry_rebuilt(revision: int)

const TERRAIN_LAYER := 1
const BUILDING_LAYER := 2
const CHUNK_SIZE := 16
const ZOOM_NAMES: Array[String] = ["far", "medium", "near", "close", "closest"]
const ZOOM_COUNT := 5
const ZOOM_HALF_WIDTHS: Array[float] = [4.0, 8.0, 16.0, 32.0, 64.0]
const INVALID_CELL := Vector2i(-1, -1)
## Logical pixels per unit of trackpad pan-gesture delta (Godot scales the
## platform's scroll points by about 1/32), so the map tracks the fingers.
const PAN_GESTURE_PIXELS := 32.0
const RenderQuality := preload("res://scripts/view/city_render_quality.gd")
const WaterStyle := preload("res://scripts/view/city_water_style_3d.gd")
const MeshBatcher := preload("res://scripts/view/city_mesh_batcher_3d.gd")
const Landscaping := preload("res://scripts/view/city_lot_landscaping_3d.gd")
const EXPLORE_SKY := preload("res://assets/environment/desert_day_sky.tres")

var water_style := WaterStyle.new()
var tile_grid_visible := true
var render_quality := "high"
var render_scale := 100
var city: City
var container: TextureRect
var viewport: SubViewport
var world: Node3D
var camera: Camera3D
var chunks: Node3D
## Terrain chunks and unbatched network meshes skip occlusion culling while
## this is on (a headset turns it on with culling). They are sixteen tiles
## across and have no distance limit, so toward the edges of a wide view they
## reach past the camera's far distance; Godot's culling counts anything past
## that distance as hidden, and distant hillsides and roads blinked out as the
## head turned. They are rarely hidden whole behind buildings anyway. Batched
## buildings and roads end by distance and keep being culled.
var ground_ignores_occlusion := false:
	set(value):
		ground_ignores_occlusion = value
		# On: only what is drawn unbatched. Off: every source, hidden or not.
		_apply_ground_occlusion(not value)


## Set the flag on the terrain and the network meshes drawn unbatched (`all`
## also clears it from the hidden batch sources when turning it off).
func _apply_ground_occlusion(all: bool = false) -> void:
	if chunks == null or networks == null: return
	if not ground_ignores_occlusion and not all: return
	for child: Node in chunks.get_children():
		if child is GeometryInstance3D: (child as GeometryInstance3D).ignore_occlusion_culling = ground_ignores_occlusion
	for node: Node in networks.find_children("*", "GeometryInstance3D", true, false):
		var geometry := node as GeometryInstance3D
		if all or geometry.visible: geometry.ignore_occlusion_culling = ground_ignores_occlusion
## Explore on a screen hides what stands wholly behind buildings (their
## occluder boxes), except while the explorer is inside one.
var _explore_occlusion := false
var _explore_indoors := false


## Turn Explore's occlusion culling on or off (RenderQuality.apply_explore_tier).
## Lots keep their boxes afterwards; without culling they do nothing.
func set_explore_occlusion(on: bool) -> void:
	if on:
		if buildings != null: buildings.set_occluders(true, catalog)
		if not ground_ignores_occlusion: ground_ignores_occlusion = true
	var was := _explore_occlusion
	_explore_occlusion = on
	if on or was: _apply_explore_occlusion()


## Inside a building's interior or a station, its own box must not hide the room.
func set_explore_indoors(indoors: bool) -> void:
	var changed := indoors != _explore_indoors
	_explore_indoors = indoors
	# Checked every time: a mod's environment can replace the camera's.
	apply_explore_reflections()
	if not changed: return
	if _explore_occlusion: _apply_explore_occlusion()


## The Explore sky shows in window glass (CityModelFinish keeps every other
## model surface matte). Off indoors, on Performance and in a headset.
func apply_explore_reflections() -> void:
	if not is_instance_valid(_exploration_camera) or _exploration_camera.environment == null: return
	var wanted := not _explore_indoors and render_quality != "performance" \
		and not VrRenderProfile.is_active(self) and not has_meta(VrRenderProfile.PREPARED)
	var source := Environment.REFLECTION_SOURCE_SKY if wanted else Environment.REFLECTION_SOURCE_DISABLED
	var environment := _exploration_camera.environment
	if environment.reflected_light_source != source: environment.reflected_light_source = source


func _apply_explore_occlusion() -> void:
	if viewport == null: return
	var wanted := _explore_occlusion and not _explore_indoors
	if viewport.use_occlusion_culling != wanted: viewport.use_occlusion_culling = wanted


## Night mode retints the haze that ends a Balanced or Performance Explore view.
func update_explore_haze() -> void:
	if is_instance_valid(_exploration_camera): RenderQuality.apply_explore_haze(self, _exploration_camera.environment)
var buildings: CityBuildings3D
var agriculture: CityAgriculture3D
var networks: CityNetworks3D
var mesh_batches: MeshBatcher
## The same batches in 16-tile chunks, drawn instead of them at close aerial
## zooms and around the explorer in Explore (CityLocalBatches3D).
var local_batches: CityLocalBatches3D
## Tiles of ground in view below which the finer layout is asked for, and
## above which the ordinary one returns. Between them the current one stays.
const LOCAL_LAYOUT_AREA_IN := 2400.0
const LOCAL_LAYOUT_AREA_OUT := 3200.0
## True while the aerial view shows that little ground. The finer batch layout
## and the short depth range (RenderQuality.apply_shadow_focus) follow it.
var close_view := false
var cursor: Node3D
var query_feedback: CityQueryFeedback3D
## Candidate on-ramp tiles while the player is asked whether to add one.
var ramp_highlight: CityRampHighlight3D
var feedback: CityFeedback3D
var livestock: CityLivestock3D
var zoo: CityZoo3D
var traffic: CityTraffic3D
## Night mode lighting and street lamps; presentation only.
var night: CityNightMode
var street_lamps: CityStreetLamps3D
var active := false
var center := Vector3(64, 0, 64)
## How quickly a followed disaster pulls the camera along (per second).
const FOLLOW_RATE := 3.0
var _earthquake_shake := Vector2.ZERO
var quarter_turn := 0
var camera_size := 64.0
var input_blocked: Callable
var controls := ControlBindings.new()
var touch_input_blocked: Callable
var catalog: CityModelCatalog
var notice: Label
var street_signage: StreetSignage3D
var labels_visible := true
var _labels: Control
## Sign labels keyed by sign cell; repositioned on camera moves, rebuilt on edits.
var _label_nodes: Dictionary = {}
var _has_rendered := false
var _refresh_queued := false
var _live_refresh_setup := Callable()
var _live_refresh_budget: LoadBudget
signal live_refreshing(active: bool)
var _loading_refresh := false
var _loading_cover := false
var _cursor_signature := 0
var _cursor_cells: Array = []
var _cursor_valid := true
## One shared unit box and two shared materials draw every preview outline edge.
static var _cursor_box: BoxMesh
static var _cursor_materials: Array[Material] = []
var _panning := false
var display_layout: DisplayLayout
var overlay: CityOverlay3D
var underground: CityUnderground3D
var underground_legend: Label
var overlay_legend: OverlayLegend
var _overlay_kind: StringName = &""
var _underground := false
var aerial_controls_enabled := true
## Pick bodies let the aerial tools find the tile under the pointer. A view
## that is only explored (the headset companion) never picks, so it can leave
## them out and save their memory. Applies to terrain and lots built afterward.
var pick_bodies := true:
	set(value):
		pick_bodies = value
		if buildings != null: buildings.query_bodies = value
		if agriculture != null: agriculture.query_bodies = value
var _exploration_camera: Camera3D
var _environment: Environment
var _traversal_chunks: Array[Dictionary] = []
var _road_tunnel_state: Dictionary = {}
## The altitude, terrain, building, vertex and flood layers `_road_tunnel_state`
## was resolved from. Bores read only those layers, and buildings only through
## tunnel codes, so equal inputs resolve the same profiles.
var _road_tunnel_inputs: Array = []
var _traversal_networks: Dictionary = {}
var _traversal_networks_ready := false
var _geometry_revision := 0
var _geometry_state: Array = []
## The input layers from the previous scan, used to keep unchanged lots.
var _previous_geometry_state: Array = []
var _changed_lot_cells: Dictionary = {}
var _lot_regions: Array[Rect2i] = []
var _terrain_unchanged_growth := false
var _terrain_dirty_chunks: Dictionary = {}
var _water_plane_state := PackedFloat64Array()
## Vegetation zones the drawn tree groves follow (VegetationZones.resolve).
var _vegetation_state: Dictionary = {}
var _terrain_rebuild_regions: Array[Rect2i] = []
## Chunk origin -> changed cells whose ground only needs its tint refreshed.
var _terrain_recolor_cells: Dictionary = {}
var _terrain_nodes: Dictionary = {}
var _sign_state: Dictionary = {}
## Counts describe completed work and can be sampled without timing the renderer.
var refresh_statistics: Dictionary = {}


func _ready() -> void:
	layer = -1
	set_tile_grid_visible(tile_grid_visible)
	container = TextureRect.new()
	container.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	container.stretch_mode = TextureRect.STRETCH_SCALE
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(container)
	container.size = get_viewport().get_visible_rect().size
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.handle_input_locally = false
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	container.texture = viewport.get_texture()
	_update_display_metrics({})
	catalog = CityModelCatalog.new()
	catalog.load_manifest(CityModelCatalog.ROOT + "catalog.json")
	world = Node3D.new()
	viewport.add_child(world)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.far = 2048.0
	camera.current = true
	world.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -35, 0)
	sun.light_color = Color.WHITE
	sun.light_energy = 0.325
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 400.0
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	# Explore's resort halls (render layer 21) have their own interior lights.
	sun.light_cull_mask = 0xFFFFFFFF & ~(1 << 20)
	# The backend-specific scene energy is deliberately low. Give the
	# visible sun its own brightness without adding direct or ambient lighting.
	# Parenting keeps its direction aligned when the scene sun is rotated.
	var sky_sun := DirectionalLight3D.new()
	sky_sun.name = "ExploreSkySun"
	sky_sun.sky_mode = DirectionalLight3D.SKY_MODE_SKY_ONLY
	sky_sun.light_color = Color(1.0, 0.96, 0.88)
	sky_sun.light_energy = 1.0
	sun.add_child(sky_sun)
	world.add_child(sun)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	_environment = environment.environment
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0.16, 0.22, 0.27)
	environment.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.environment.ambient_light_color = Color.WHITE
	environment.environment.ambient_light_energy = 0.195
	world.add_child(environment)
	chunks = Node3D.new()
	chunks.name = "Terrain"
	world.add_child(chunks)
	buildings = CityBuildings3D.new()
	buildings.name = "Buildings"
	buildings.query_bodies = pick_bodies
	buildings.set_meta("batch_domain", &"buildings")
	world.add_child(buildings)
	agriculture = CityAgriculture3D.new()
	agriculture.name = "Agriculture"
	agriculture.query_bodies = pick_bodies
	agriculture.set_meta("batch_domain", &"buildings")
	world.add_child(agriculture)
	networks = CityNetworks3D.new()
	networks.name = "Networks"
	networks.set_meta("batch_domain", &"networks")
	world.add_child(networks)
	mesh_batches = MeshBatcher.new()
	mesh_batches.name = "StaticMeshBatches"
	world.add_child(mesh_batches)
	local_batches = CityLocalBatches3D.new()
	local_batches.name = "LocalMeshBatches"
	world.add_child(local_batches)
	local_batches.bind(mesh_batches)
	agriculture.changed_regions.connect(_agriculture_changed)
	agriculture.bind_city(city,catalog)
	cursor = Node3D.new()
	world.add_child(cursor)
	query_feedback = CityQueryFeedback3D.new()
	query_feedback.name = "QueryTileFeedback"
	world.add_child(query_feedback)
	ramp_highlight = CityRampHighlight3D.new()
	world.add_child(ramp_highlight)
	feedback = CityFeedback3D.new()
	feedback.catalog = catalog
	feedback.buildings = buildings
	geometry_rebuilt.connect(func(revision: int) -> void: feedback.lot_revision = revision)
	world.add_child(feedback)
	feedback.bind_city(city)
	livestock = CityLivestock3D.new()
	livestock.name = "CityLivestock"
	livestock.buildings = buildings
	livestock.agriculture = agriculture
	world.add_child(livestock)
	livestock.bind_city(city)
	geometry_rebuilt.connect(func(_revision: int) -> void: livestock.invalidate_source())
	zoo = CityZoo3D.new()
	zoo.name = "CityZoo"
	zoo.buildings = buildings
	world.add_child(zoo)
	traffic = CityTraffic3D.new()
	traffic.name = "CityTraffic"
	world.add_child(traffic)
	traffic.bind_city(city)
	geometry_rebuilt.connect(func(_revision: int) -> void: traffic.invalidate())
	street_lamps = CityStreetLamps3D.new()
	street_lamps.name = "StreetLamps"
	world.add_child(street_lamps)
	night = CityNightMode.new()
	night.name = "NightMode"
	night.bind(self)
	add_child(night)
	_labels = Control.new()
	_labels.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_labels)
	underground_legend = Label.new()
	underground_legend.name = "UndergroundLegend"
	underground_legend.theme = UITheme.control_theme()
	underground_legend.mouse_filter = Control.MOUSE_FILTER_IGNORE
	underground_legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	underground_legend.custom_minimum_size = Vector2(340,0)
	underground_legend.size = Vector2(340,1)
	underground_legend.add_theme_font_size_override("font_size",UITheme.FONT_SMALL)
	underground_legend.add_theme_color_override("font_color",Color("f5edd8"))
	underground_legend.add_theme_stylebox_override("normal",OverlayLegend.panel_style())
	underground_legend.text = "Water: blue has water · orange dry\nShaded lots carry water.\n◇ Pump · ○ Tower · ■ Treatment · △ Desalination\nInspect for facility and supply details."
	underground_legend.visible = _underground
	add_child(underground_legend)
	overlay_legend = OverlayLegend.new()
	add_child(overlay_legend)
	overlay_legend.follow(underground_legend)
	notice = Label.new()
	notice.position = Vector2(235, 34)
	notice.add_theme_color_override("font_color", Color(1, 0.86, 0.58))
	notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(notice)
	notice.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
	container.resized.connect(_update_camera)
	get_viewport().size_changed.connect(_root_resized)
	RenderQuality.apply(self, render_quality)
	set_active(active)


## Attach street-name signage; the city itself is only read.
func bind_street_names(topology: StreetTopology, names: StreetNamingService) -> void:
	if street_signage == null:
		street_signage = StreetSignage3D.new()
		street_signage.name = "StreetSignage"
		world.add_child(street_signage)
	street_signage.bind(self,topology,names)
	street_signage.set_labels_visible(labels_visible)
	street_signage.set_explore_active(not aerial_controls_enabled)


func bind_city(value: City) -> void:
	if city == value:
		return
	finish_live_refresh()
	_stop_earthquake_shake()
	var reuse := value != null and _has_rendered and _geometry_inputs(value) == _geometry_state
	city = value
	if query_feedback != null: query_feedback.clear()
	if ramp_highlight != null: ramp_highlight.clear()
	# Explore's kept collision world belongs to the city object it was built from.
	var kept_world := world.get_node_or_null("TraversalWorld") if world != null and not is_instance_valid(_exploration_camera) else null
	if kept_world != null: kept_world.free()
	if not reuse:
		if street_signage != null: street_signage.clear()
		if not has_meta(VrRenderProfile.PREPARED) and buildings != null: buildings.set_occluders(false, catalog)
		_release_unused_models = true
		_traversal_chunks = []
		_traversal_networks = {}
		_traversal_networks_ready = false
		_has_rendered = false
	else:
		if water_style != null: water_style.update_city(value)
		if buildings != null: buildings.rebind_station_names(value)
	if street_signage != null: street_signage.refresh()
	clear_cursor()
	if agriculture != null: agriculture.bind_city(value,catalog)
	if livestock != null:
		livestock.bind_city(value)
	if traffic != null:
		traffic.bind_city(value)
	if feedback != null:
		feedback.bind_city(value)
	if overlay != null:
		overlay.bind_city(value)
	if underground != null:
		underground.bind_city(value)
	if city != null:
		set_center_cell(Vector2i(City.WIDTH / 2, City.HEIGHT / 2))
	if active:
		refresh()


## Enable or suspend rendering while keeping the camera state.
func set_active(value: bool) -> void:
	if not value: finish_live_refresh()
	active = value
	visible = value
	_panning = false
	if viewport == null:
		return
	_sync_viewport_updates()
	if active:
		refresh()
		_update_camera()
	else:
		_stop_earthquake_shake()
		clear_cursor()
		if query_feedback != null: query_feedback.clear()
		if ramp_highlight != null: ramp_highlight.clear()


## Merge repeated edit notifications into one deferred refresh. A running
## simulation can leave one draw between its batch and the geometry rebuild.
func queue_refresh(after_next_frame: bool = false) -> void:
	if not active or _refresh_queued:
		return
	_refresh_queued = true
	if after_next_frame and is_inside_tree():
		await get_tree().process_frame
	call_deferred("_deferred_refresh")


func _deferred_refresh() -> void:
	_refresh_queued = false
	if not active or _loading_refresh or _live_refresh_budget != null: return
	if not _live_refresh_setup.is_valid():
		refresh()
		return
	var setup := _take_live_refresh_setup()
	_live_refresh_budget = LoadBudget.new(get_tree(), Callable(), 4000, true)
	await setup.call(_live_refresh_budget)
	await _refresh_geometry(false, _live_refresh_budget)
	# Ambient traffic picks up the new geometry on its own frame.
	await _live_refresh_budget.next_frame()
	_live_refresh_budget = null
	if _live_refresh_setup.is_valid():
		queue_refresh(true)
	else:
		live_refreshing.emit(false)


## Automatic damage can publish the next geometry revision over several draws.
func queue_live_refresh(setup: Callable) -> void:
	if not active or not setup.is_valid(): return
	var was_pending := has_live_refresh()
	_live_refresh_setup = setup
	# Hold city writes during the frame before the projection starts, too.
	if not was_pending: live_refreshing.emit(true)
	queue_refresh(true)


func has_live_refresh() -> bool:
	return _live_refresh_budget != null or _live_refresh_setup.is_valid()


func _take_live_refresh_setup() -> Callable:
	var setup := _live_refresh_setup
	_live_refresh_setup = Callable()
	return setup


## Mutations and traversal creation need the latest complete projection.
func finish_live_refresh() -> void:
	if _live_refresh_budget != null: _live_refresh_budget.finish_now()
	if _live_refresh_setup.is_valid(): refresh()


## Rebuild only when visible city geometry or signage changes.
func refresh(force_full: bool = false) -> void:
	if _loading_refresh: return
	if _live_refresh_budget != null: _live_refresh_budget.finish_now()
	var pending := _live_refresh_setup.is_valid()
	if pending: _take_live_refresh_setup().call(null)
	var rebuild := _refresh_geometry
	rebuild.call(force_full, null)
	if pending and not has_live_refresh(): live_refreshing.emit(false)


## Combine initial city binding and activation into one refresh behind the cover.
func defer_refresh_for_loading() -> void:
	_loading_refresh = true


## Keep the covered 3D scene from competing with the loading interface.
func set_loading_cover(covered: bool) -> void:
	_loading_cover = covered
	_sync_viewport_updates()


## Publish the new geometry before the cover closes.
func finish_loading_refresh(show_phase: Callable) -> void:
	if not _loading_refresh: return
	if active:
		var budget := LoadBudget.new(get_tree(), show_phase)
		await budget.next_frame()
		await _refresh_geometry(false, budget)
	_loading_refresh = false


func _sync_viewport_updates() -> void:
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if active and not _loading_cover else SubViewport.UPDATE_DISABLED


func _refresh_geometry(force_full: bool, budget: LoadBudget) -> void:
	if city == null or world == null:
		return
	# Utility markers read live service flags independently of geometry.
	if budget != null and budget.live:
		await feedback.sync_power_during_refresh(budget)
	else:
		feedback.sync_power()
	refresh_analytics()
	var work_clock := Time.get_ticks_usec if budget == null else budget.work_clock_usec
	var started: int = work_clock.call()
	# Park the ground cache during pauses so another scene owner can sample.
	var ground_sampling: Dictionary = {}
	if budget != null:
		await budget.stage("Shaping terrain")
		budget.begin_ground(city)
	else:
		ground_sampling = CityGeometry3D.begin_ground_sampling(city)
	var full := force_full or not _has_rendered
	var regions := _changed_regions(full)
	if _sign_state != city.signs:
		_sign_state = city.signs.duplicate(true)
		_update_labels()
	if regions.is_empty() and _lot_regions.is_empty():
		if budget != null: budget.end_ground()
		else: CityGeometry3D.end_ground_sampling(ground_sampling)
		refresh_statistics = {"terrain_chunks": 0, "network_chunks": 0, "lots": 0,
			"microseconds": int(work_clock.call())-started}
		return
	_has_rendered = true
	water_style.update_city(city)
	if full:
		mesh_batches.clear()
		_traversal_chunks = []
		_terrain_nodes.clear()
		for child: Node in chunks.get_children():
			chunks.remove_child(child)
			child.queue_free()
		buildings.clear()
		networks.clear()
		_traversal_chunks.resize((City.WIDTH / CHUNK_SIZE) * (City.HEIGHT / CHUNK_SIZE))
	# Replacing the array leaves snapshots already handed out unchanged.
	_traversal_chunks = _traversal_chunks.duplicate()
	var terrain_started: int = work_clock.call()
	for region: Rect2i in _terrain_rebuild_regions:
		if budget != null and budget.due(): await budget.next_frame()
		_replace_terrain_chunk(region)
	var recolored := 0
	for origin: Vector2i in _terrain_recolor_cells:
		if full or _terrain_dirty_chunks.has(origin): continue
		if budget != null and budget.due(): await budget.next_frame()
		recolored += 1
		_recolor_terrain_chunk(origin, _terrain_recolor_cells[origin].keys())
	var terrain_us := int(work_clock.call())-terrain_started
	var lots_started: int = work_clock.call()
	var previous := [] if full else _previous_geometry_state
	var lot_regions: Array[Rect2i]
	if budget != null:
		await budget.stage("Placing buildings and landmarks")
		lot_regions = await buildings.update_regions_during_loading(city, catalog, _lot_regions, previous, _geometry_state, budget)
	else:
		lot_regions = buildings.update_regions(city, catalog, _lot_regions, previous, _geometry_state)
	# Farm changes flushed here join this refresh's single batch pass and
	# geometry signal instead of re-entering the deferred change handler.
	_refresh_agriculture_regions.clear()
	_refreshing_agriculture = true
	agriculture.update_regions(_lot_regions)
	_refreshing_agriculture = false
	var lots_us := int(work_clock.call())-lots_started
	var networks_started: int = work_clock.call()
	var network_regions: Array[Rect2i]
	if budget != null:
		await budget.stage("Building streets and utilities")
		network_regions = await networks.update_regions_during_loading(city, regions, CHUNK_SIZE, budget)
	else:
		network_regions = networks.update_regions(city, regions, CHUNK_SIZE)
	var networks_us := int(work_clock.call())-networks_started
	# End the read-only scope before visibility/camera/public signal callbacks.
	if budget != null: budget.end_ground()
	else: CityGeometry3D.end_ground_sampling(ground_sampling)
	if full or not network_regions.is_empty():
		_traversal_networks = {}
		_traversal_networks_ready = false
	# Batching skips hidden meshes: show every surface root until it is done,
	# even while an overlay or the underground view hides the surface.
	buildings.visible = true
	agriculture.visible = true
	networks.visible = true
	var batch_regions: Array[Rect2i] = network_regions.duplicate()
	batch_regions.append_array(lot_regions)
	batch_regions.append_array(_refresh_agriculture_regions)
	_refresh_agriculture_regions.clear()
	var batches_started: int = work_clock.call()
	if budget != null: await budget.stage("Preparing the 3D view")
	if full and budget != null:
		await mesh_batches.rebuild_during_loading([buildings, agriculture, networks], budget)
	elif full:
		mesh_batches.rebuild([buildings, agriculture, networks])
	elif budget != null and budget.live:
		await mesh_batches.update_regions_during_loading([buildings, agriculture, networks], batch_regions, budget)
	else:
		mesh_batches.update_regions([buildings, agriculture, networks], batch_regions)
	var batches_us := int(work_clock.call())-batches_started
	_apply_ground_occlusion()
	_apply_analytics_visibility()
	_update_notice()
	_update_camera()
	refresh_statistics = {"terrain_chunks": regions.size(), "network_chunks": network_regions.size(),
		"terrain_rebuilt_chunks": _terrain_rebuild_regions.size(), "terrain_recolored_chunks": recolored,
		"lots": buildings.last_updated_lots, "retained_lots": buildings.last_retained_lots, "microseconds": int(work_clock.call())-started,
		"terrain_us": terrain_us, "lots_us": lots_us, "networks_us": networks_us, "batches_us": batches_us}
	_geometry_revision += 1
	if _release_unused_models:
		_release_unused_models = false
		release_unused_models()
	# An unchanged preview re-reads the rebuilt ground heights.
	if _cursor_signature != 0:
		show_cells(_cursor_cells, _cursor_valid)
	geometry_rebuilt.emit(_geometry_revision)


## Copy-on-write packed snapshots detect direct simulation/import array writes.
## Scan only changed layers; POWERED/WATERED are feedback, not static geometry.
func _geometry_inputs(value: City) -> Array:
	var flags := _masked_flags(value.flags.data)
	var vertices: PackedByteArray = value.terrain_surface.vertices if value.terrain_surface is TerrainSurface else PackedByteArray()
	return [value.altitude.data.duplicate(), value.terrain.data.duplicate(), value.building.data.duplicate(), value.zone.data.duplicate(), flags, vertices.duplicate(), value.flood_overlay.duplicate(true), value.underground.data.duplicate()]


## Service bits are feedback, not geometry. Masking every byte each refresh is
## avoided by keeping the last raw/masked pair and re-masking only changed rows.
var _masked_flags_raw := PackedByteArray()
var _masked_flags_value := PackedByteArray()

func _masked_flags(raw: PackedByteArray) -> PackedByteArray:
	if raw == _masked_flags_raw and not raw.is_empty(): return _masked_flags_value.duplicate()
	var masked := raw.duplicate()
	var mask := ~(TileFlags.POWERED | TileFlags.WATERED)
	if raw.size() == _masked_flags_raw.size() and raw.size() % City.WIDTH == 0:
		masked = _masked_flags_value.duplicate()
		for i: int in _changed_indices(_masked_flags_raw, raw, City.WIDTH): masked[i] = raw[i] & mask
	else:
		for i: int in masked.size(): masked[i] &= mask
	_masked_flags_raw = raw.duplicate()
	_masked_flags_value = masked.duplicate()
	return masked


## Indices whose bytes differ, comparing whole rows before individual entries.
static func _changed_indices(before: Variant, after: Variant, width: int) -> PackedInt32Array:
	var indices := PackedInt32Array()
	if before == after: return indices
	var size := mini(before.size(), after.size())
	var start := 0
	while start < size:
		var end := mini(size, start + width)
		if before.slice(start, end) != after.slice(start, end):
			for i: int in range(start, end):
				if before[i] != after[i]: indices.append(i)
		start = end
	return indices


func _changed_regions(full: bool) -> Array[Rect2i]:
	_changed_lot_cells.clear()
	_terrain_dirty_chunks.clear()
	_terrain_rebuild_regions.clear()
	_terrain_recolor_cells.clear()
	var state := _geometry_inputs(city)
	var dirty: Dictionary = {}
	if _geometry_state.size()!=state.size(): full = true
	var changes: Array[PackedInt32Array] = []
	if not full:
		for layer: int in 6:
			var indices := PackedInt32Array()
			if state[layer] != _geometry_state[layer]:
				if state[layer].size() != _geometry_state[layer].size():
					full = true
					break
				indices = _changed_indices(_geometry_state[layer], state[layer], TerrainSurface.VERTS_X if layer == 5 else City.WIDTH)
			changes.append(indices)
	_terrain_unchanged_growth = not full and _ordinary_growth_only_indexed(_geometry_state,state,changes)
	if not full:
		for layer: int in 6:
			for i: int in changes[layer]:
				var width: int = TerrainSurface.VERTS_X if layer == 5 else City.WIDTH
				var ordinary := layer in [2,3,4] and (_terrain_unchanged_growth or _ordinary_ground_cell(_geometry_state,state,i))
				var cell := Vector2i(i % width, i / width)
				if not ordinary and layer == 4 and not _flags_affect_terrain(_geometry_state[2][i], state[2][i]):
					_mark_dirty(dirty, cell, false)
				elif not ordinary and _recolors_terrain_only(layer, _geometry_state[layer][i], state[layer][i]):
					_mark_dirty(dirty, cell, false)
					_mark_recolor(cell)
				else:
					_mark_dirty(dirty, cell, not ordinary)
		if state[6] != _geometry_state[6]:
			for cell: Vector2i in state[6]:
				if not _geometry_state[6].has(cell) or state[6][cell] != _geometry_state[6][cell]: _mark_dirty(dirty, cell)
			for cell: Vector2i in _geometry_state[6]:
				if not state[6].has(cell): _mark_dirty(dirty, cell)
		# Subway topology changes rotate station entrances and invalidate local
		# passenger routes even when no above-ground tile changes. Compare masks
		# only for edited bytes; ordinary pipe edits retain surface geometry.
		if state[7] != _geometry_state[7]:
			if state[7].size()!=_geometry_state[7].size():
				full = true
			else:
				for i: int in _changed_indices(_geometry_state[7], state[7], City.WIDTH):
					if NetworkShapes.underground_mask(state[7][i],NetworkShapes.Family.SUBWAY) != NetworkShapes.underground_mask(_geometry_state[7][i],NetworkShapes.Family.SUBWAY):
						_mark_dirty(dirty,Vector2i(i % City.WIDTH,i / City.WIDTH))
	# Standing-water height depends on the complete patch's lowest bank.
	# Compare planes only when terrain/water changes; growth and service flags
	# keep their existing local refresh path.
	if full or state[0] != _geometry_state[0] or state[1] != _geometry_state[1] \
			or state[5] != _geometry_state[5] or state[6] != _geometry_state[6]:
		var planes := CityGeometry3D.standing_water_planes(city)
		if not full and planes.size() == _water_plane_state.size():
			for i: int in _changed_indices(_water_plane_state, planes, City.WIDTH):
				_mark_dirty(dirty, Vector2i(i % City.WIDTH, i / City.WIDTH))
		_water_plane_state = planes
	if (full or state[0]!=_geometry_state[0] or state[1]!=_geometry_state[1] or state[2]!=_geometry_state[2] or state[5]!=_geometry_state[5]) \
			and (full or not _road_tunnel_inputs_match(state)):
		var tunnels := CityGeometry3D.road_tunnel_profiles(city)
		for collection: Dictionary in [_road_tunnel_state,tunnels]:
			for cell: Vector2i in collection:
				if _road_tunnel_state.get(cell,{})!=tunnels.get(cell,{}): _mark_dirty(dirty,cell)
		_road_tunnel_state = tunnels
		_road_tunnel_inputs = [state[0], state[1], state[2], state[5], state[6]]
	# Vegetation zones are a presentation choice, not map data: when they move,
	# only the chunks holding a tree tile whose zone changed are redrawn, and
	# only the planted lots standing on those levels are re-planted.
	var vegetation := VegetationZones.resolve(city)
	if not full and not _vegetation_state.is_empty() and vegetation != _vegetation_state:
		var now := VegetationZones.level_table(vegetation)
		var before := VegetationZones.level_table(_vegetation_state)
		var moved := PackedByteArray()
		moved.resize(VegetationZones.LEVELS)
		for level: int in VegetationZones.LEVELS: moved[level] = int(now[level] != before[level])
		var codes := city.building.data
		var altitude := city.altitude.data
		for i: int in codes.size():
			var code: int = codes[i]
			if moved[altitude[i] & City.ALT_MASK] == 0: continue
			if code >= Buildings.TREES_1 and code <= Buildings.TREES_7:
				dirty[Vector2i(i % City.WIDTH / CHUNK_SIZE, i / City.WIDTH / CHUNK_SIZE) * CHUNK_SIZE] = true
			elif Landscaping.has_trees(code):
				_changed_lot_cells[Vector2i(i % City.WIDTH, i / City.WIDTH)] = true
	_vegetation_state = vegetation
	_previous_geometry_state = _geometry_state
	_geometry_state = state
	var result: Array[Rect2i] = []
	for y: int in range(0, City.HEIGHT, CHUNK_SIZE):
		for x: int in range(0, City.WIDTH, CHUNK_SIZE):
			var origin := Vector2i(x,y)
			if full or dirty.has(origin): result.append(Rect2i(origin, Vector2i.ONE*CHUNK_SIZE))
			if full or _terrain_dirty_chunks.has(origin): _terrain_rebuild_regions.append(Rect2i(origin,Vector2i.ONE*CHUNK_SIZE))
	# Lot updates follow the changed cells plus their dependency reach.
	# Coalesce large edits into exact rectangles; admitting whole dirty terrain
	# chunks would recreate unrelated models throughout a city during scattered
	# growth.
	_lot_regions = []
	if full:
		_lot_regions.append(Rect2i(0,0,City.WIDTH,City.HEIGHT))
	elif _changed_lot_cells.size() > 64:
		_lot_regions = _coalesced_lot_cells(_changed_lot_cells)
	else:
		for cell: Vector2i in _changed_lot_cells:
			_lot_regions.append(Rect2i(cell,Vector2i.ONE))
	return result


## Whether every input of the retained road bore profiles is unchanged: the
## altitude (heights and tunnel bits), terrain, vertex and flood layers, and the
## building layer at every cell that is or was a tunnel mouth.
func _road_tunnel_inputs_match(state: Array) -> bool:
	if _road_tunnel_inputs.size() != 5: return false
	if state[0] != _road_tunnel_inputs[0] or state[1] != _road_tunnel_inputs[1] \
			or state[5] != _road_tunnel_inputs[3] or state[6] != _road_tunnel_inputs[4]:
		return false
	var before: PackedInt32Array = _road_tunnel_inputs[2]
	var after: PackedInt32Array = state[2]
	if before.size() != after.size(): return false
	for i: int in _changed_indices(before, after, City.WIDTH):
		if NetworkShapes.is_tunnel(before[i]) or NetworkShapes.is_tunnel(after[i]): return false
	return true


## Occupied residential/commercial/industrial upgrades cannot change terrain
## faces, zone tint, water or portal cutouts. Every input is compared; only this
## narrow case keeps the ground, while lots and networks still update fully.
## Uses the already computed per-layer change indices instead of rescanning.
static func _ordinary_growth_only_indexed(before: Array, after: Array, changes: Array[PackedInt32Array]) -> bool:
	if before.size()!=8 or after.size()!=8 or changes.size()!=6: return false
	for layer: int in [0,1,5]:
		if not changes[layer].is_empty(): return false
	for layer: int in [6,7]:
		if before[layer]!=after[layer]: return false
	for layer: int in [2,3,4]:
		for i: int in changes[layer]:
			if not _ordinary_ground_cell(before,after,i): return false
	return true


static func _ordinary_growth_only(before: Array, after: Array) -> bool:
	if before.size()!=8 or after.size()!=8: return false
	for layer: int in [0,1,5,6,7]:
		if before[layer]!=after[layer]: return false
	for layer: int in [2,3,4]:
		if before[layer]==after[layer]: continue
		if before[layer].size()!=after[layer].size(): return false
		for i: int in after[layer].size():
			if before[layer][i]==after[layer][i]: continue
			if not _ordinary_ground_cell(before,after,i): return false
	return true


static func _ordinary_ground_cell(before: Array, after: Array, index: int) -> bool:
	return Buildings.is_zone_building(before[2][index]) and Buildings.is_zone_building(after[2][index])


## Horizontal runs merge vertically only when their x extents are identical.
## Keep vertex-border coordinates (128) intact: their neighboring lots still
## depend on them even though those vertices are outside the 128-cell grid.
static func _coalesced_lot_cells(cells: Dictionary) -> Array[Rect2i]:
	var sorted: Array = cells.keys()
	sorted.sort_custom(func(a: Vector2i,b: Vector2i) -> bool: return a.y<b.y or (a.y==b.y and a.x<b.x))
	var result: Array[Rect2i] = []
	var previous: Dictionary = {}
	var i := 0
	while i < sorted.size():
		var start: Vector2i = sorted[i]
		var end := start.x+1
		i += 1
		while i < sorted.size() and sorted[i].y==start.y and sorted[i].x==end:
			end += 1
			i += 1
		var key := Vector2i(start.x,end-start.x)
		var slot := int(previous.get(key,-1))
		if slot>=0 and result[slot].end.y==start.y:
			result[slot].size.y += 1
		else:
			slot = result.size()
			result.append(Rect2i(start,Vector2i(end-start.x,1)))
		previous[key] = slot
	return result


## Building and zone bytes only tint the ground; tunnel mouths and subway portals
## are the codes that cut terrain. Heights, water, vertices, floods, flags and
## underground masks keep their full chunk rebuild.
static func _recolors_terrain_only(layer: int, before: int, after: int) -> bool:
	if layer == 3: return true
	if layer != 2: return false
	for code: int in [before, after]:
		if NetworkShapes.is_tunnel(code) or NetworkShapes.is_subway_portal(code): return false
	return true


## Terrain reads no service or orientation flag, except through a neighbouring
## rail bridge whose axis flag orients a subway portal mouth.
static func _flags_affect_terrain(before: int, after: int) -> bool:
	return NetworkShapes.in_rail_family(before) or NetworkShapes.in_rail_family(after)


func _mark_recolor(cell: Vector2i) -> void:
	var origin := Vector2i(cell.x / CHUNK_SIZE, cell.y / CHUNK_SIZE) * CHUNK_SIZE
	if not _terrain_recolor_cells.has(origin): _terrain_recolor_cells[origin] = {}
	_terrain_recolor_cells[origin][cell] = true


func _mark_dirty(dirty: Dictionary, cell: Vector2i, affects_terrain: bool = true) -> void:
	_changed_lot_cells[cell] = true
	# Cubic highway heights plus an odd 2x2 footprint can reach three cells.
	# Lots are additionally intersected by their own dependency rules.
	var bounds := Rect2i(cell-Vector2i(3,3), Vector2i(7,7)).intersection(Rect2i(0,0,City.WIDTH,City.HEIGHT))
	# The halo's chunks are a small range; visit each chunk once, not each cell.
	for cy: int in range(bounds.position.y / CHUNK_SIZE, (bounds.end.y - 1) / CHUNK_SIZE + 1):
		for cx: int in range(bounds.position.x / CHUNK_SIZE, (bounds.end.x - 1) / CHUNK_SIZE + 1):
			var origin := Vector2i(cx, cy) * CHUNK_SIZE
			dirty[origin] = true
			if affects_terrain: _terrain_dirty_chunks[origin] = true


func _replace_terrain_chunk(region: Rect2i) -> void:
	var origin := region.position
	var index := (origin.y / CHUNK_SIZE) * (City.WIDTH / CHUNK_SIZE) + origin.x / CHUNK_SIZE
	var order := chunks.get_child_count()
	if _terrain_nodes.has(origin):
		order = _terrain_nodes[origin][0].get_index()
		for child: Node in _terrain_nodes[origin]:
			chunks.remove_child(child)
			child.queue_free()
	var data := CityGeometry3D.build_chunk(city, region)
	_traversal_chunks[index] = data
	var mesh := MeshInstance3D.new()
	mesh.mesh = data.mesh
	if mesh.mesh.get_surface_count() > 0:
		mesh.mesh.surface_set_material(0,water_style.material)
	mesh.ignore_occlusion_culling = ground_ignores_occlusion
	chunks.add_child(mesh)
	chunks.move_child(mesh, order)
	if not pick_bodies:
		_terrain_nodes[origin] = [mesh]
		return
	var body := StaticBody3D.new()
	body.name = "TerrainQuery"
	body.collision_layer = TERRAIN_LAYER
	body.collision_mask = 0
	body.set_meta("face_cells", data.face_cells)
	var shape := CollisionShape3D.new()
	var collision := ConcavePolygonShape3D.new()
	collision.set_faces(data.faces)
	collision.backface_collision = true
	shape.shape = collision
	body.add_child(shape)
	chunks.add_child(body)
	chunks.move_child(body, order+1)
	_terrain_nodes[origin] = [mesh, body]


## Refresh only the ground tint of `cells` in a retained chunk. Picking bodies,
## traversal faces and water regions are unchanged; a chunk without tint
## records is rebuilt instead.
func _recolor_terrain_chunk(origin: Vector2i, cells: Array) -> void:
	var index := (origin.y / CHUNK_SIZE) * (City.WIDTH / CHUNK_SIZE) + origin.x / CHUNK_SIZE
	var region := Rect2i(origin, Vector2i.ONE * CHUNK_SIZE)
	if not _terrain_nodes.has(origin) or index >= _traversal_chunks.size() or _traversal_chunks[index].is_empty():
		_replace_terrain_chunk(region)
		return
	var data: Dictionary = _traversal_chunks[index]
	var updated := CityGeometry3D.recolor_chunk(city, data, cells)
	if updated.is_empty():
		_replace_terrain_chunk(region)
		return
	if updated.mesh == data.mesh: return
	_traversal_chunks[index] = updated
	var mesh: MeshInstance3D = _terrain_nodes[origin][0]
	mesh.mesh = updated.mesh
	if mesh.mesh.get_surface_count() > 0:
		mesh.mesh.surface_set_material(0,water_style.material)


## Tagged outputs belong to the completed visible geometry revision.
func traversal_snapshot() -> Dictionary:
	finish_live_refresh()
	# Aerial rendering never needs this expensive extraction. Physical inputs
	# belong to the completed projection and do not read later live city writes.
	# Exploration requests the complete snapshot before it reconciles movement.
	if not _traversal_networks_ready and networks != null and _has_rendered:
		_traversal_networks = networks.physical_data()
		_traversal_networks_ready = true
	return {"city": city, "chunks": _traversal_chunks, "networks": _traversal_networks, "revision": _geometry_revision}


## Resolve detached network geometry before creating the Explore bodies.
func traversal_snapshot_during_loading(budget: LoadBudget) -> Dictionary:
	finish_live_refresh()
	if not _traversal_networks_ready and networks != null and _has_rendered:
		_traversal_networks = await networks.physical_data_during_loading(budget)
		_traversal_networks_ready = true
	return traversal_snapshot()


## True when the rendered geometry matches the bound city's current data.
func is_geometry_current() -> bool:
	return city != null and _has_rendered and _geometry_state == _geometry_inputs(city)

## Increments each time the visible city geometry is rebuilt.
func geometry_revision() -> int:
	return _geometry_revision


## The visible terrain mesh of each built chunk, keyed by chunk origin.
func terrain_meshes() -> Dictionary:
	var meshes := {}
	for origin: Vector2i in _terrain_nodes:
		meshes[origin] = _terrain_nodes[origin][0]
	return meshes


## Phones give up what only Explore needs when it ends and build it again on
## the next entry. Elsewhere it is kept, so going back in is quick.
var release_explore_caches := MobilePlatform.is_mobile()
var _release_unused_models := false


## Whether Explore's leftovers wait here for the next entry. A headset's view is
## prepared for Explore once and keeps them.
func keeps_explore_caches() -> bool:
	return not release_explore_caches or has_meta(VrRenderProfile.PREPARED)


## Free the street signs, close-up batches and occluders Explore left behind.
func release_explore_memory() -> void:
	if is_instance_valid(_exploration_camera) or has_meta(VrRenderProfile.PREPARED): return
	if street_signage != null: street_signage.release()
	if local_batches != null: local_batches.release_unwanted()
	if buildings != null: buildings.set_occluders(false, catalog)
	if networks != null: networks.release_physical_data()
	_traversal_networks = {}
	_traversal_networks_ready = false


## The device is short of memory: free everything that can be built again
## without changing what is on screen.
func release_memory() -> void:
	finish_live_refresh()
	if is_instance_valid(_exploration_camera):
		if street_signage != null: street_signage.release_visited()
		if local_batches != null: local_batches.release_unwanted()
	else:
		release_explore_memory()
	release_unused_models()


## Models of buildings this city does not have (an earlier city's, or ones
## since demolished).
func release_unused_models() -> void:
	if buildings == null or catalog == null: return
	var used: Dictionary = {}
	for lot: Node in buildings.get_children(): used[int(lot.get_meta("code", -1))] = true
	catalog.release_unused(used)


## The perspective camera Explore mode renders through, or null in Build.
func exploration_camera() -> Camera3D:
	return _exploration_camera


## The data overlay currently drawn over the city, or &"" for none.
func overlay_kind() -> StringName:
	return _overlay_kind


func set_exploration_camera(value: Camera3D) -> void:
	if not is_instance_valid(value):
		return
	if street_signage != null:
		street_signage.focus_explore_spawn(value.global_position)
		street_signage.set_explore_active(true)
	_set_exploration_camera(value, true)


## Prepare the street signs and the close-up regions before the first frame.
func set_exploration_camera_during_loading(value: Camera3D, budget: LoadBudget) -> void:
	if not is_instance_valid(value): return
	if street_signage != null:
		await budget.stage("Installing street signs")
		street_signage.focus_explore_spawn(value.global_position)
		await street_signage.prepare_for_explore(budget)
	_set_exploration_camera(value, false)
	await budget.stage("Preparing the street-level view")
	while local_batches != null and not local_batches.is_complete():
		await budget.next_frame()


func _set_exploration_camera(value: Camera3D, finish_batches: bool) -> void:
	# The perspective camera owns its background. Keep the aerial environment
	# and the established material/interior lighting independent of the sky.
	value.environment = _environment.duplicate() as Environment
	value.environment.background_mode = Environment.BG_SKY
	value.environment.sky = EXPLORE_SKY
	value.environment.ambient_light_sky_contribution = 0.0
	value.environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	_stop_earthquake_shake()
	_exploration_camera = value
	# Explore draws the regions around the explorer in the finer batch layout
	# from its first frame.
	if local_batches != null:
		_update_explore_layout()
		if finish_batches: local_batches.ensure_built()
	aerial_controls_enabled = false
	_panning = false
	clear_cursor()
	_labels.hide()
	camera.current = false
	value.current = true
	RenderQuality.apply(self, render_quality)
	if night != null and is_instance_valid(night.spheroid): night.spheroid.sync_exploration()


func clear_exploration_camera() -> void:
	if street_signage != null: street_signage.set_explore_active(false)
	if is_instance_valid(_exploration_camera):
		_exploration_camera.current = false
		_exploration_camera.environment = null
	_exploration_camera = null
	aerial_controls_enabled = true
	camera.current = true
	RenderQuality.apply(self, render_quality)
	if night != null and is_instance_valid(night.spheroid): night.spheroid.sync_exploration()
	_labels.show()
	camera.size = camera_size
	_update_local_layout(true)
	_update_camera()
	if not keeps_explore_caches(): release_explore_memory()


func _update_notice() -> void:
	var count := buildings.missing.size()
	notice.visible = count > 0 or not catalog.errors.is_empty()
	notice.text = "Missing 3D models: %d · amber roofs mark substitutes" % count if count > 0 else "Some 3D models are unavailable"


## Apply a complete camera handoff in one update.
func set_camera_state(target: Vector3, rotation: int, size: float) -> void:
	if not target.is_finite() or not is_finite(size):
		return
	center = target
	center.x = clampf(center.x, 0.0, City.WIDTH)
	center.z = clampf(center.z, 0.0, City.HEIGHT)
	quarter_turn = posmod(rotation, 4)
	camera_size = clampf(size, 0.5, 2048.0)
	_update_camera()


func _update_camera() -> void:
	if camera == null or is_instance_valid(_exploration_camera):
		return
	camera.size = camera_size
	if _earthquake_shake != Vector2.ZERO:
		_apply_earthquake_shake()
	var angle := PI / 4.0 + quarter_turn * PI / 2.0
	# A 30-degree elevation draws each tile as a 2:1 diamond.
	var distance := 160.0
	camera.position = center + Vector3(cos(angle) * distance, tan(PI / 6.0) * distance, sin(angle) * distance)
	camera.look_at(center)
	_update_local_layout()
	RenderQuality.apply_shadow_focus(self)
	_update_labels()
	view_changed.emit()


## Use the same elapsed time that drives the damage pulses.
func set_earthquake_shake(severity: int, elapsed: float) -> void:
	if not active or not aerial_controls_enabled:
		return
	var progress := elapsed / DisasterParams.earthquake_duration(severity)
	var rise := smoothstep(0.0, 0.16, progress)
	var fade := 1.0 - smoothstep(0.35, 1.0, progress)
	var strength := rise * fade * (0.55 + 0.25 * severity)
	_earthquake_shake = strength * Vector2(0.018 * sin(TAU * 5.8 * elapsed), 0.009 * sin(TAU * 8.3 * elapsed))
	_apply_earthquake_shake()
	_update_labels()


func _apply_earthquake_shake() -> void:
	# Scale the offsets by the visible height to keep the shake readable at every zoom.
	camera.h_offset = camera.size * _earthquake_shake.x
	camera.v_offset = camera.size * _earthquake_shake.y


func _stop_earthquake_shake() -> void:
	if _earthquake_shake == Vector2.ZERO:
		return
	_earthquake_shake = Vector2.ZERO
	_apply_earthquake_shake()
	_update_labels()


## The finer batch layout draws every region when little of the city is in
## view. At 30 degrees a view `size` tall shows ground twice that deep. Between
## the two thresholds the current choice stays; `fresh` (returning from
## Explore) decides by their midpoint instead. In Explore it draws the regions
## around the explorer (_update_explore_layout).
func _update_local_layout(fresh: bool = false) -> void:
	if local_batches == null or camera == null: return
	if is_instance_valid(_exploration_camera): return
	var screen := Vector2(viewport.size)
	var aspect := screen.x / maxf(screen.y, 1.0)
	var height: float = camera.size / aspect if camera.keep_aspect == Camera3D.KEEP_WIDTH else camera.size
	var area := 2.0 * height * height * aspect
	if fresh: close_view = area < (LOCAL_LAYOUT_AREA_IN + LOCAL_LAYOUT_AREA_OUT) * 0.5
	elif area <= LOCAL_LAYOUT_AREA_IN: close_view = true
	elif area >= LOCAL_LAYOUT_AREA_OUT: close_view = false
	if close_view: local_batches.show_all()
	else: local_batches.show_none()


## Regions within EXPLORE_LOCAL_IN tiles of the explorer are drawn in the
## finer layout (and leave it beyond EXPLORE_LOCAL_OUT); farther regions keep
## their ordinary batches, where more pieces would only be more draw calls.
const EXPLORE_LOCAL_IN := 16.0
const EXPLORE_LOCAL_OUT := 24.0

func _update_explore_layout() -> void:
	if local_batches == null or not is_instance_valid(_exploration_camera) or not _exploration_camera.is_inside_tree(): return
	var eye := _exploration_camera.global_position
	local_batches.show_near(Vector2(eye.x, eye.z), EXPLORE_LOCAL_IN, EXPLORE_LOCAL_OUT)


## Resolve visible text before ray-picking the ground behind it. Labels are
## transparent to ordinary construction and demolition input.
func sign_cell_at_screen(point: Vector2) -> Vector2i:
	if not aerial_controls_enabled or not active or city == null or not labels_visible or _labels == null or not _labels.is_visible_in_tree():
		return INVALID_CELL
	if not Rect2(container.position, container.size).has_point(point):
		return INVALID_CELL
	# Last drawn text wins when labels overlap, matching their visual order.
	var cells := _label_nodes.keys()
	cells.reverse()
	for cell: Vector2i in cells:
		var label: Label = _label_nodes[cell]
		if city.signs.has(cell) and label.is_visible_in_tree() and label.get_global_rect().has_point(point):
			return cell
	return INVALID_CELL


## Terrain-only placement uses layer 1; query tools also consider layer 2.
func pick_cell(point: Vector2, purpose: int = 0) -> Vector2i:
	if not aerial_controls_enabled or not active or city == null or camera == null or container.size.x <= 0 or container.size.y <= 0:
		return INVALID_CELL
	var local := point - container.position
	if not Rect2(Vector2.ZERO, container.size).has_point(local):
		return INVALID_CELL
	local = local * Vector2(viewport.size) / container.size
	var origin := camera.project_ray_origin(local)
	var mask := TERRAIN_LAYER | BUILDING_LAYER if purpose == 1 and not _underground and _overlay_kind == &"" else TERRAIN_LAYER
	var query := PhysicsRayQueryParameters3D.create(origin, origin + camera.project_ray_normal(local) * camera.far, mask)
	query.hit_back_faces = true
	var hit := viewport.find_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return INVALID_CELL
	var body: Node = hit.collider
	if body.has_meta("cell"):
		return body.get_meta("cell")
	var cells: Array = body.get_meta("face_cells", [])
	var face: int = hit.get("face_index", -1)
	return cells[face] if face >= 0 and face < cells.size() else INVALID_CELL


## Project a tile center into the application's screen coordinates.
func project_cell(cell: Vector2i) -> Vector2:
	if city == null or camera == null or viewport.size.x <= 0 or viewport.size.y <= 0:
		return Vector2(-1, -1)
	var position := Vector3(cell.x + 0.5, CityGeometry3D.surface_height(city, cell), cell.y + 0.5)
	var pixels := camera.unproject_position(position)
	var local := pixels * container.size / Vector2(viewport.size)
	return container.position + local


## Project an arbitrary surface point into root logical coordinates at any render scale.
func project_world(point: Vector3) -> Vector2:
	if camera == null or viewport.size.x <= 0: return Vector2(-1,-1)
	return container.position+camera.unproject_position(point)*container.size/Vector2(viewport.size)


## Set one of the five ordered zoom levels.
func set_zoom_level(level: int) -> void:
	camera_size = _zoom_size(clampi(level, 0, ZOOM_HALF_WIDTHS.size() - 1))
	_update_camera()


func _zoom_size(level: int) -> float:
	var height := maxf(container.size.y if container != null else get_viewport().get_visible_rect().size.y, 1.0)
	return clampf(height / (sqrt(2.0) * ZOOM_HALF_WIDTHS[level]), 0.5, 2048.0)


## Nearest named zoom, including camera sizes received during view handoff.
func zoom_level() -> int:
	var closest := 0
	for i: int in range(1, ZOOM_HALF_WIDTHS.size()):
		if absf(camera_size - _zoom_size(i)) < absf(camera_size - _zoom_size(closest)):
			closest = i
	return closest


func zoom_in() -> void:
	camera_size = _clamped_zoom(camera_size / 1.25)
	_update_camera()


func zoom_out() -> void:
	camera_size = _clamped_zoom(camera_size * 1.25)
	_update_camera()


## Free zoom (wheel, pinch, menu steps) stays near the named levels: from three
## quarters of the closest to one and a half times the farthest. A camera that
## arrived outside that range by handoff may step back in but never further out.
func _clamped_zoom(size: float) -> float:
	var low := _zoom_size(ZOOM_HALF_WIDTHS.size() - 1) * 0.75
	var high := _zoom_size(0) * 1.5
	return clampf(clampf(size, minf(low, camera_size), maxf(high, camera_size)), 0.5, 2048.0)


## Zoom that keeps the ground under the pointer, or between two fingers, in place.
func _zoom_at(point: Vector2, factor: float) -> void:
	var before: Variant = _ground_point(point)
	camera_size = _clamped_zoom(camera_size * factor)
	_update_camera()
	if before == null:
		return
	var after: Variant = _ground_point(point)
	if after == null:
		return
	var shift: Vector3 = before - after
	shift.y = 0.0
	if shift.is_finite() and shift.length_squared() > 0.0:
		_pan(shift, false)


## Where a screen point's view ray meets the horizontal plane through the
## camera target; null when the point is off the map image.
func _ground_point(point: Vector2) -> Variant:
	if camera == null or container == null or viewport == null or container.size.x <= 0 or container.size.y <= 0 or viewport.size.x <= 0:
		return null
	var local := point - container.position
	if not Rect2(Vector2.ZERO, container.size).has_point(local):
		return null
	local = local * Vector2(viewport.size) / container.size
	var origin := camera.project_ray_origin(local)
	var normal := camera.project_ray_normal(local)
	if absf(normal.y) < 0.0001:
		return null
	var hit := origin + normal * ((center.y - origin.y) / normal.y)
	return hit if hit.is_finite() else null


## Cancel a drag immediately when a dialog or another mode takes input.
func cancel_pan() -> void:
	_panning = false

## Touch coordinates and deltas already use root logical units. The render
## viewport can be doubled by display density without changing pan distance.
func pan_screen(delta: Vector2) -> void:
	if _touch_blocked():
		return
	_pan_screen_delta(delta)

func _pan_screen_delta(delta: Vector2) -> void:
	if camera == null or container == null or not delta.is_finite():
		return
	var forward := camera.global_basis.z
	forward.y = 0
	_pan((-camera.global_basis.x * delta.x - forward.normalized() * delta.y * 2.0) * camera_size / maxf(container.size.y, 1.0))

## Use consecutive contact distances, with a bound for noisy/replaced touches.
## `at` is the point between the fingers.
func pinch_zoom(distance_ratio: float, at: Vector2) -> void:
	if _touch_blocked():
		return
	_magnify(distance_ratio, at)


## Zoom by a spread ratio (greater than 1 zooms in), bounded per delivery.
func _magnify(ratio: float, at: Vector2) -> void:
	if not is_finite(ratio) or ratio <= 0.0:
		return
	_zoom_at(at, 1.0 / clampf(ratio, 0.5, 2.0))


func cycle_rotation() -> void:
	quarter_turn = posmod(quarter_turn + 1, 4)
	_update_camera()


## Focus a map or minimap selection at its ground height.
func set_center_cell(cell: Vector2i) -> void:
	if city == null:
		return
	var selected := Vector2i(clampi(cell.x, 0, City.WIDTH - 1), clampi(cell.y, 0, City.HEIGHT - 1))
	center = Vector3(selected.x + 0.5, CityGeometry3D.surface_height(city, selected), selected.y + 0.5)
	_update_camera()


func recenter() -> void:
	set_center_cell(Vector2i(City.WIDTH / 2, City.HEIGHT / 2))


func _blocked() -> bool:
	return not aerial_controls_enabled or not active or city == null or (input_blocked.is_valid() and bool(input_blocked.call()))

## Focused toolbar controls reserve keyboard shortcuts, but ordinary focus is
## not a touch modal. Falls back to input_blocked until Main binds a touch check.
func _touch_blocked() -> bool:
	var checker := touch_input_blocked if touch_input_blocked.is_valid() else input_blocked
	return not aerial_controls_enabled or not active or city == null or (checker.is_valid() and bool(checker.call()))


func _unhandled_input(event: InputEvent) -> void:
	if (event is InputEventMouseButton or event is InputEventMouseMotion) and event.device == InputEvent.DEVICE_ID_EMULATION:
		return
	# A control with keyboard focus owns typing, not the pointer over the map.
	if _touch_blocked():
		_panning = false
		return
	if event is InputEventKey and _blocked():
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			_panning = event.pressed
			get_viewport().set_input_as_handled()
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
			# One wheel notch has factor 1; precision touchpads and free-spinning
			# wheels send many fractional steps, so each zooms (or pans) only by
			# its share instead of a whole notch.
			var factor := (event as InputEventMouseButton).factor
			var steps := clampf(factor, 0.0, 4.0) if is_finite(factor) and factor > 0.0 else 1.0
			match event.button_index:
				MOUSE_BUTTON_WHEEL_UP: _zoom_at(event.position, pow(1.0 / 1.25, steps))
				MOUSE_BUTTON_WHEEL_DOWN: _zoom_at(event.position, pow(1.25, steps))
				# Sideways scroll (a touchpad's horizontal swipe, a tilt wheel) pans.
				MOUSE_BUTTON_WHEEL_LEFT: _pan_screen_delta(Vector2(steps * PAN_GESTURE_PIXELS, 0.0))
				MOUSE_BUTTON_WHEEL_RIGHT: _pan_screen_delta(Vector2(-steps * PAN_GESTURE_PIXELS, 0.0))
			get_viewport().set_input_as_handled()
	elif event is InputEventMagnifyGesture:
		# Trackpad pinch: the same bounded zoom as a touch pinch.
		_magnify((event as InputEventMagnifyGesture).factor, (event as InputEventMagnifyGesture).position)
		get_viewport().set_input_as_handled()
	elif event is InputEventPanGesture:
		# Two-finger trackpad/Magic Mouse scroll moves the map with the fingers.
		_pan_screen_delta(-(event as InputEventPanGesture).delta * PAN_GESTURE_PIXELS)
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _panning:
		_pan_screen_delta(event.relative)
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and not (display_layout != null and display_layout.blocks_city_keyboard()) and event.pressed and not event.echo and not event.ctrl_pressed and not event.meta_pressed and not event.alt_pressed:
		if controls.matches(event,&"rotate"):
			cycle_rotation()
			get_viewport().set_input_as_handled()
		else:
			for level: int in 5:
				if controls.matches(event,StringName("zoom_%d" % (level+1))):
					set_zoom_level(level)
					get_viewport().set_input_as_handled()
					break


func _process(delta: float) -> void:
	if _loading_cover: return
	if is_instance_valid(_exploration_camera): _update_explore_layout()
	if active:
		water_style.advance(delta)
		if street_lamps != null and traffic != null: street_lamps.sync(traffic.graph)
	if not Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE):
		_panning = false
	if _blocked() or (display_layout != null and display_layout.blocks_city_keyboard()) or Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_META) or Input.is_key_pressed(KEY_ALT):
		return
	var axis := Vector2(float(controls.pressed(&"pan_right")) - float(controls.pressed(&"pan_left")),
		float(controls.pressed(&"pan_back")) - float(controls.pressed(&"pan_forward")))
	if axis != Vector2.ZERO: pan_with_axis(axis, delta)


func pan_with_axis(axis: Vector2, delta: float) -> void:
	var forward := camera.global_basis.z
	forward.y = 0
	_pan((camera.global_basis.x * axis.x + forward.normalized() * axis.y) * delta * camera_size * 0.6)


func _pan(offset: Vector3, by_player := true) -> void:
	center += offset
	center.x = clampf(center.x, 0.0, City.WIDTH)
	center.z = clampf(center.z, 0.0, City.HEIGHT)
	_rest_on_ground()
	_update_camera()
	if by_player:
		camera_moved_by_player.emit()


## Move the camera target onto the ground along the view direction. The
## orthographic picture depends only on that line, so the view does not move:
## panning over hills slides as evenly as over flat ground, while rotation and
## zoom still pivot on the ground in the middle of the view. (Setting the
## height from the tile under the target made the picture hop at tile edges.)
func _rest_on_ground() -> void:
	if city == null:
		return
	var angle := PI / 4.0 + quarter_turn * PI / 2.0
	var along := -Vector3(cos(angle), tan(PI / 6.0), sin(angle)).normalized()
	var start := center
	var gap := func(t: float) -> float:
		var point: Vector3 = start + along * t
		return point.y - _surface_height_at(point.x, point.z)
	# Step a quarter tile at a time toward the ground to bracket the crossing,
	# then close in by false position (exact within one terrain facet).
	var step := 0.25 / Vector2(along.x, along.z).length() * (1.0 if float(gap.call(0.0)) > 0.0 else -1.0)
	var a := 0.0
	var ga: float = gap.call(a)
	if absf(ga) > 0.00001:
		var b := a
		var gb := ga
		var limit := (City.ALT_MASK + 2) * CityGeometry3D.HEIGHT / absf(along.y) / absf(step) + 2.0
		var steps := 0
		while signf(gb) == signf(ga) and steps < int(limit):
			a = b
			ga = gb
			b += step
			gb = gap.call(b)
			steps += 1
		if signf(gb) != signf(ga):
			var side := 0
			var t := b
			for i: int in 30:
				t = (a * gb - b * ga) / (gb - ga)
				var gt: float = gap.call(t)
				if absf(gt) < 0.00001:
					break
				if signf(gt) == signf(gb):
					b = t
					gb = gt
					if side == -1: ga *= 0.5
					side = -1
				else:
					a = t
					ga = gt
					if side == 1: gb *= 0.5
					side = 1
			center = start + along * t
	# At the map edge the target stays inside the map, on its ground.
	if center.x < 0.0 or center.x > City.WIDTH or center.z < 0.0 or center.z > City.HEIGHT:
		center.x = clampf(center.x, 0.0, City.WIDTH)
		center.z = clampf(center.z, 0.0, City.HEIGHT)
		center.y = _surface_height_at(center.x, center.z)


## Ground (or water) height at a map point, continuous across tile edges.
func _surface_height_at(x: float, z: float) -> float:
	var cell := Vector2i(clampi(floori(x), 0, City.WIDTH - 1), clampi(floori(z), 0, City.HEIGHT - 1))
	var offset := Vector2(clampf(x - cell.x, 0.0, 1.0), clampf(z - cell.y, 0.0, 1.0))
	return CityGeometry3D.point_over_corners(CityGeometry3D.surface_corners(city, cell), cell, offset).y


## Ease the camera toward `point`, such as a moving disaster, keeping the
## player's zoom and rotation. Called each frame while following.
func follow_point(point: Vector3, delta: float) -> void:
	if camera == null or not point.is_finite() or not is_finite(delta) or delta < 0.0:
		return
	var target := Vector3(clampf(point.x, 0.0, City.WIDTH), point.y, clampf(point.z, 0.0, City.HEIGHT))
	if center.distance_to(target) < 0.001:
		return
	center = center.lerp(target, 1.0 - exp(-delta * FOLLOW_RATE))
	_update_camera()


## Show the exact tile list returned by construction preview.
## Every tile edge is one instance of a shared unit beam in a single MultiMesh,
## so large drag rectangles stay one node regardless of their tile count.
func show_cells(cells: Array, valid: bool) -> void:
	var signature := hash([cells, valid, _geometry_revision])
	if signature == _cursor_signature:
		return
	clear_cursor()
	_cursor_signature = signature
	_cursor_cells = cells.duplicate()
	_cursor_valid = valid
	if not active or city == null:
		return
	var corners: Dictionary = {}
	# Neighboring tiles share corner vertices; one read-only scope samples each once.
	var ground_sampling := CityGeometry3D.begin_ground_sampling(city)
	for cell: Vector2i in cells:
		if city.in_bounds(cell.x, cell.y) and not corners.has(cell):
			corners[cell] = CityGeometry3D.surface_corners(city, cell)
	CityGeometry3D.end_ground_sampling(ground_sampling)
	if corners.is_empty():
		return
	var buffer := PackedFloat32Array()
	buffer.resize(corners.size() * 4 * 12)
	var count := 0
	for cell: Vector2i in corners:
		var p: PackedVector3Array = corners[cell]
		for edge: Array in CityGeometry3D.CHUNK_EDGES:
			var a: Vector3 = p[edge[0]]
			var b: Vector3 = p[edge[1]]
			# A neighbor's identical edge draws the same beam; west/north
			# edges defer to it so shared edges are emitted once.
			var step: Vector2i = edge[2]
			if step.x + step.y < 0 and corners.has(cell + step):
				var other: PackedVector3Array = corners[cell + step]
				if other[edge[3]] == a and other[edge[4]] == b:
					continue
			a += Vector3.UP * 0.06
			b += Vector3.UP * 0.06
			var basis := Basis.looking_at(b - (a + b) / 2.0, Vector3.UP)
			basis = Basis(basis.x * 0.045, basis.y * 0.035, basis.z * a.distance_to(b))
			var origin := (a + b) / 2.0
			var offset := count * 12
			buffer[offset] = basis.x.x
			buffer[offset + 1] = basis.y.x
			buffer[offset + 2] = basis.z.x
			buffer[offset + 3] = origin.x
			buffer[offset + 4] = basis.x.y
			buffer[offset + 5] = basis.y.y
			buffer[offset + 6] = basis.z.y
			buffer[offset + 7] = origin.y
			buffer[offset + 8] = basis.x.z
			buffer[offset + 9] = basis.y.z
			buffer[offset + 10] = basis.z.z
			buffer[offset + 11] = origin.z
			count += 1
	buffer.resize(count * 12)
	if _cursor_box == null:
		_cursor_box = BoxMesh.new()
		_cursor_materials = [CityGeometry3D.material(Color(1, 0.22, 0.18)), CityGeometry3D.material(Color(0.15, 0.95, 0.6))]
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.mesh = _cursor_box
	batch.instance_count = count
	batch.buffer = buffer
	var outline := MultiMeshInstance3D.new()
	outline.name = "PreviewOutline"
	outline.multimesh = batch
	outline.material_override = _cursor_materials[1 if valid else 0]
	outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cursor.add_child(outline)


func clear_cursor() -> void:
	_cursor_signature = 0
	_cursor_cells = []
	if cursor == null:
		return
	for child: Node in cursor.get_children():
		cursor.remove_child(child)
		child.queue_free()


## Sign visibility follows the display preference.
func set_labels_visible(value: bool) -> void:
	labels_visible = value
	if street_signage != null: street_signage.set_labels_visible(value)
	_update_labels()


## Keep one label per sign: create/free only for added/removed signs and
## reposition the retained labels for the current camera.
func _update_labels() -> void:
	if _labels == null:
		return
	var shown := aerial_controls_enabled and labels_visible and city != null
	for cell: Vector2i in _label_nodes.keys():
		if not shown or not city.signs.has(cell):
			var stale: Label = _label_nodes[cell]
			_label_nodes.erase(cell)
			_labels.remove_child(stale)
			stale.queue_free()
	if not shown:
		return
	for cell: Vector2i in city.signs:
		var label: Label = _label_nodes.get(cell)
		if label == null:
			label = Label.new()
			label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			label.add_theme_font_size_override("font_size", UITheme.FONT_SMALL)
			label.add_theme_color_override("font_shadow_color", Color.BLACK)
			label.add_theme_constant_override("shadow_offset_x", 1)
			label.add_theme_constant_override("shadow_offset_y", 1)
			_labels.add_child(label)
			_label_nodes[cell] = label
		label.text = String(city.signs[cell])
		label.size = label.get_minimum_size()
		label.position = project_cell(cell) + Vector2(0, -24)


## Visible ground bounds in the minimap's current orientation.
func minimap_rect(rotation: int, scale_factor: float) -> Rect2:
	if not aerial_controls_enabled or city == null or camera == null:
		return Rect2()
	var plane := Plane(Vector3.UP, center.y)
	var points: Array[Vector2] = []
	for point: Vector2 in [Vector2.ZERO, Vector2(viewport.size.x, 0), Vector2(0, viewport.size.y), Vector2(viewport.size)]:
		var hit: Variant = plane.intersects_ray(camera.project_ray_origin(point), camera.project_ray_normal(point))
		if hit is Vector3:
			points.append(RotationMapper.data_to_screen(Vector2(hit.x - 0.5, hit.z - 0.5), rotation) * scale_factor)
	if points.is_empty():
		return Rect2()
	var bounds := Rect2(points[0], Vector2.ZERO)
	for point: Vector2 in points:
		bounds = bounds.expand(point)
	return bounds


## Render resolution is independent of logical UI scaling and physical picking.
func set_render_options(quality: String, percent: int) -> void:
	finish_live_refresh()
	water_style.set_quality(quality)
	render_quality = quality if quality in ["high", "balanced", "performance"] else "high"
	render_scale = percent if percent in [50, 75, 100] else 100
	if world != null: RenderQuality.apply(self, render_quality)
	_update_display_metrics({})


## The display layout converts root logical UI coordinates to native output.
func bind_display_layout(layout: DisplayLayout) -> void:
	if display_layout != null and display_layout.metrics_changed.is_connected(_update_display_metrics):
		display_layout.metrics_changed.disconnect(_update_display_metrics)
	display_layout = layout
	if display_layout != null:
		display_layout.metrics_changed.connect(_update_display_metrics)
	_update_display_metrics({})

func _root_resized() -> void:
	if display_layout == null:
		_update_display_metrics({})

func _update_display_metrics(_metrics: Dictionary) -> void:
	if container == null or viewport == null:
		return
	# Safe areas and keyboard occlusion constrain controls, not the city image.
	# Fill the drawable behind the home indicator instead of exposing clear gray.
	var bounds: Rect2 = display_layout.metrics.get("full_logical_rect",display_layout.logical_rect()) if display_layout != null else get_viewport().get_visible_rect()
	container.position = bounds.position
	container.size = bounds.size
	var native_size := display_layout.drawable_size() if display_layout != null else Vector2i(bounds.size)
	viewport.set_meta(&"native_drawable_size", native_size)
	viewport.size = RenderQuality.scaled_size(native_size, render_scale)
	# The interface's default texture filter is nearest, for its pixel art. A
	# 3D image rendered below native size is enlarged smoothly instead: nearest
	# sampling repeats every third or second pixel and stair-steps every edge.
	container.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if viewport.size == native_size else CanvasItem.TEXTURE_FILTER_LINEAR
	if world != null: RenderQuality.apply_mesh_detail(self, render_quality)
	_update_camera()

## Attach the overlay and underground helpers once; no surface geometry is rebuilt.
func bind_analytics(surface: CityOverlay3D, utilities: CityUnderground3D) -> void:
	overlay = surface
	underground = utilities
	for helper: Node3D in [overlay, underground]:
		if helper != null:
			if helper.get_parent() == null:
				world.add_child(helper)
	if overlay != null:
		overlay.bind_city(city)
	if underground != null:
		underground.bind_city(city)
	set_overlay(_overlay_kind)
	set_underground(_underground)

func set_overlay(kind: StringName) -> void:
	finish_live_refresh()
	if kind == &"none":
		kind = &""
	if kind != &"" and not CityOverlaySampler.LAYERS.has(kind):
		return
	_overlay_kind = kind
	if overlay != null:
		overlay.set_layer(kind)
	_apply_analytics_visibility()

func set_underground(on: bool) -> void:
	finish_live_refresh()
	_underground = on
	_apply_analytics_visibility()
	refresh_analytics()

func refresh_analytics() -> void:
	if night != null and is_instance_valid(night.spheroid):
		night.spheroid.queue_calendar_sync()
	if overlay != null:
		overlay.refresh()
	if underground != null and _underground:
		underground.refresh()

func _apply_analytics_visibility() -> void:
	var surface_visible := not _underground and _overlay_kind == &""
	if buildings != null:
		buildings.visible = surface_visible
	if agriculture != null:
		agriculture.visible = surface_visible
	if networks != null:
		networks.visible = surface_visible
	if mesh_batches != null:
		mesh_batches.set_domain_visible(&"buildings", surface_visible)
		mesh_batches.set_domain_visible(&"networks", surface_visible)
	if local_batches != null:
		local_batches.set_domain_visible(&"buildings", surface_visible)
		local_batches.set_domain_visible(&"networks", surface_visible)
	if livestock != null:
		livestock.visible = surface_visible
	if zoo != null:
		zoo.visible = surface_visible
	if traffic != null:
		traffic.visible = surface_visible
	if street_lamps != null:
		street_lamps.visible = surface_visible
	if feedback != null:
		feedback.visible = surface_visible
	if overlay != null:
		overlay.visible = _overlay_kind != &""
	if underground != null:
		underground.visible = _underground
	if underground_legend != null:
		underground_legend.visible = _underground and aerial_controls_enabled
	if overlay_legend != null:
		overlay_legend.show_kind(_overlay_kind)
		overlay_legend.visible = _overlay_kind != &"" and aerial_controls_enabled

## Pause only the visual clock; resuming continues the same ripple phase.
func set_water_animation(on: bool) -> void:
	water_style.enabled = on


## A shared surface tint leaves terrain meshes, queries and collision intact.
## Night mode: moonlight, lit windows and neon, street lamps. `instant`
## skips the dusk/dawn fade (loading a city, restoring preferences).
func set_night_mode(on: bool, instant: bool = false) -> void:
	if night != null: night.set_enabled(on,instant)


func is_night_mode() -> bool:
	return night != null and night.enabled


func set_tile_grid_visible(on: bool) -> void:
	tile_grid_visible = on
	water_style.material.set_shader_parameter("tile_grid_enabled", on)


var _refreshing_agriculture := false
var _refresh_agriculture_regions: Array[Rect2i] = []

## Store revisions can change composition without changing any tile code.
func _agriculture_changed(regions: Array[Rect2i]) -> void:
	if mesh_batches == null: return
	if _refreshing_agriculture:
		_refresh_agriculture_regions.append_array(regions)
		return
	# As in refresh(): meshes hidden by an overlay would be left unbatched.
	buildings.visible = true
	agriculture.visible = true
	networks.visible = true
	mesh_batches.update_regions([buildings,agriculture,networks],regions)
	_apply_analytics_visibility()
	_geometry_revision += 1
	geometry_rebuilt.emit(_geometry_revision)
