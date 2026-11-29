# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Measures the ordinary city view as a screen draws it: actual Main, a bundled
## city, Build at the five named zooms and Explore on foot at several busy
## street spots looking four ways. Run in a native window, never headless:
##   godot --path game -s res://tools/measure_city_view.gd -- "Valle del Mar" balanced 75 out.json
## Arguments: city, quality (high/balanced/performance), resolution percent,
## output path. MEASURE_WINDOW=1280x800 sets the logical window size,
## MEASURE_NIGHT=1 measures at night, MEASURE_CAPTURE=<folder> keeps one image
## per view, MEASURE_ONLY=build or explore measures one mode, and
## MEASURE_LOD_SWEEP=0.25,1,4 renders the wide zooms at each mesh detail
## threshold instead. Explore is held suspended (as behind a menu) and viewed
## from eye height at each spot, so ambient traffic stands still.
##
## Engine counters undercount: a MultiMesh counts one row per batch. Triangles
## are therefore also estimated here, choosing each surface's level of detail
## the way the Mobile renderer does.
extends SceneTree

const SPOTS := 4
const HEADINGS := [0.0, PI * 0.5, PI, PI * 1.5]
const SETTLE_FRAMES := 40
const MEASURE_FRAMES := 90
const WARMUP_SECONDS := 12.0

var _host: GameHost
var _view: CityView3D
var _capture := ""
var _city_name := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	_city_name = args[0] if args.size() > 0 else "Valle del Mar"
	var quality: String = args[1] if args.size() > 1 else "high"
	var percent := int(args[2]) if args.size() > 2 else 100
	var output: String = args[3] if args.size() > 3 else ""
	if DisplayServer.get_name() == "headless":
		push_error("Measure in a rendered window")
		quit(1)
		return
	var window := OS.get_environment("MEASURE_WINDOW")
	root.size = Vector2i(int(window.get_slice("x", 0)), int(window.get_slice("x", 1))) if window.contains("x") else Vector2i(1280, 800)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	_capture = OS.get_environment("MEASURE_CAPTURE")
	if not _capture.is_empty(): DirAccess.make_dir_recursive_absolute(_capture)
	_host = load("res://scenes/main.tscn").instantiate()
	_host.preferences_path = "user://measure-preferences.cfg"
	root.add_child(_host)
	await process_frame
	_host.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	var load_started := Time.get_ticks_msec()
	if not _host.load_city("res://assets/cities/%s.sc2d" % _city_name):
		push_error("Could not load " + _city_name)
		quit(1)
		return
	for i: int in 30: await process_frame
	var load_ms := Time.get_ticks_msec() - load_started
	_view = _host.city_view_3d
	_view.set_render_options(quality, percent)
	if OS.get_environment("MEASURE_NIGHT") == "1": _view.set_night_mode(true, true)
	RenderingServer.viewport_set_measure_render_time(_view.viewport.get_viewport_rid(), true)
	var only := OS.get_environment("MEASURE_ONLY")
	var result := {"city": _city_name, "quality": quality, "render_scale": percent, "night": _view.is_night_mode(),
		"renderer": RenderingServer.get_current_rendering_method(), "adapter": RenderingServer.get_video_adapter_name(),
		"window": [root.size.x, root.size.y], "load_ms": load_ms}
	var warm_until := Time.get_ticks_msec() + int(WARMUP_SECONDS * 1000.0)
	while Time.get_ticks_msec() < warm_until: await RenderingServer.frame_post_draw
	result.viewport = [_view.viewport.size.x, _view.viewport.size.y]
	result.inventory = _inventory()
	# MEASURE_LOD_SWEEP="0.0625,0.125,0.25,0.5,1": the overview and medium zooms
	# at each mesh detail threshold, with a capture and a triangle estimate.
	var sweep := OS.get_environment("MEASURE_LOD_SWEEP")
	if not sweep.is_empty():
		var rows: Array = []
		for level: int in [0, 1, 2]:
			_view.set_center_cell(Vector2i(City.WIDTH / 2, City.HEIGHT / 2))
			_view.set_zoom_level(level)
			for value: String in sweep.split(","):
				_view.viewport.mesh_lod_threshold = float(value)
				for i: int in 20: await RenderingServer.frame_post_draw
				var estimate := _estimated_triangles()
				estimate.zoom = CityView3D.ZOOM_NAMES[level]
				estimate.lod = float(value)
				_keep("sweep-%s-%s" % [estimate.zoom, value])
				rows.append(estimate)
				print("VIEW_MEASURE_SWEEP ", JSON.stringify(estimate))
		result.sweep = rows
		only = "none"
	if only != "explore" and only != "none":
		var build: Array = []
		var spots := _street_spots(_view.city)
		for level: int in CityView3D.ZOOM_COUNT:
			for target: Vector2i in [Vector2i(City.WIDTH / 2, City.HEIGHT / 2), spots[0]]:
				_host.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
				_view.set_center_cell(target)
				_view.set_zoom_level(level)
				for i: int in SETTLE_FRAMES: await RenderingServer.frame_post_draw
				# The finer batch layout is prepared over a few frames.
				var local: Node = _view.get("local_batches")
				for i: int in 900:
					if local == null or not local.is_wanted() or local.is_shown(): break
					await RenderingServer.frame_post_draw
				var row := await _measure()
				row.layout = "local" if local != null and local.is_shown() else "ordinary"
				row.zoom = CityView3D.ZOOM_NAMES[level]
				row.cell = [target.x, target.y]
				_keep("build-%s-%d-%d" % [row.zoom, target.x, target.y])
				build.append(row)
				print("VIEW_MEASURE_BUILD ", JSON.stringify(row))
		result.build = build
		result.build_summary = _summary(build)
	if only != "build" and only != "none":
		var entered := Time.get_ticks_msec()
		var spots := _street_spots(_view.city)
		_host.explore_switch._start(false, false)
		var walker: Node3D = null
		for i: int in 3000:
			await process_frame
			if _host.exploration != null and is_instance_valid(_host.exploration.pedestrian) and _host.exploration.mode == 0:
				walker = _host.exploration.pedestrian
				break
		if walker == null:
			push_error("Explore did not start")
			quit(1)
			return
		result.explore_entry_ms = Time.get_ticks_msec() - entered
		warm_until = Time.get_ticks_msec() + int(WARMUP_SECONDS * 1000.0)
		_place(walker, spots[0], 0.0)
		while Time.get_ticks_msec() < warm_until:
			_aim(0.0)
			await RenderingServer.frame_post_draw
		var explore: Array = []
		for spot: int in spots.size():
			for heading: float in HEADINGS:
				_host.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
				_place(walker, spots[spot], heading)
				for i: int in SETTLE_FRAMES:
					_aim(heading)
					await RenderingServer.frame_post_draw
				var row := await _measure(heading)
				row.spot = spot
				row.cell = [spots[spot].x, spots[spot].y]
				row.heading_degrees = rad_to_deg(heading)
				_keep("explore-spot%d-%03d" % [spot, int(row.heading_degrees)])
				explore.append(row)
				print("VIEW_MEASURE_EXPLORE ", JSON.stringify(row))
		result.explore = explore
		result.explore_summary = _summary(explore)
		result.explore_inventory = _inventory()
	result.memory = {"video_mb": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
		"texture_mb": Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
		"buffer_mb": Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0,
		"static_mb": Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0}
	print("VIEW_MEASURE_SUMMARY ", JSON.stringify({"city": _city_name, "quality": quality, "render_scale": percent,
		"build": result.get("build_summary", {}), "explore": result.get("explore_summary", {}), "memory": result.memory}))
	if not output.is_empty():
		var file := FileAccess.open(output, FileAccess.WRITE)
		if file != null:
			file.store_string(JSON.stringify(result, "  ") + "\n")
			file.close()
	_host.queue_free()
	await process_frame
	await process_frame
	quit(0)


func _keep(name: String) -> void:
	if _capture.is_empty(): return
	_view.viewport.get_texture().get_image().save_png(_capture.path_join("%s-%s.png" % [_city_name, name]))


func _place(walker: Node3D, cell: Vector2i, heading: float) -> void:
	var height := CityGeometry3D.surface_height(_view.city, cell)
	walker.global_position = Vector3(cell.x + 0.5, height + 0.02, cell.y + 0.5)
	walker.rotation.y = heading
	_eye = walker.global_position + Vector3(0.0, 1.7 / 16.0, 0.0)
	_aim(heading)


## Explore is held suspended (as it is behind a menu) so the follow camera
## stands still; the view is aimed here from eye height at the spot.
var _eye := Vector3.ZERO

func _aim(heading: float) -> void:
	if _host.exploration == null: return
	if not _host.exploration.is_suspended(): _host.exploration.suspend()
	if is_instance_valid(_host.exploration.pedestrian): _host.exploration.pedestrian.visible = false
	var camera := _view.exploration_camera()
	if is_instance_valid(camera): camera.global_transform = Transform3D(Basis(Vector3.UP, heading), _eye)


## What the scene holds, independent of the camera.
func _inventory() -> Dictionary:
	var batches := 0
	var rows := 0
	var batch_surfaces := 0
	for batch: Node in _view.mesh_batches.get_children():
		var instance := batch as MultiMeshInstance3D
		if instance == null: continue
		batches += 1
		rows += instance.multimesh.instance_count
		batch_surfaces += instance.multimesh.mesh.get_surface_count()
	var loose := 0
	var loose_surfaces := 0
	var materials := {}
	for node: Node in _view.world.find_children("*", "GeometryInstance3D", true, false):
		var geometry := node as GeometryInstance3D
		if not geometry.is_visible_in_tree(): continue
		var mesh: Mesh = null
		if geometry is MeshInstance3D: mesh = (geometry as MeshInstance3D).mesh
		elif geometry is MultiMeshInstance3D and (geometry as MultiMeshInstance3D).multimesh != null: mesh = (geometry as MultiMeshInstance3D).multimesh.mesh
		if mesh == null: continue
		if geometry is MeshInstance3D:
			loose += 1
			loose_surfaces += mesh.get_surface_count()
		for surface: int in mesh.get_surface_count():
			var material: Material = geometry.material_override
			if material == null and geometry is MeshInstance3D: material = (geometry as MeshInstance3D).get_active_material(surface)
			elif material == null: material = mesh.surface_get_material(surface)
			if material != null: materials[material.get_rid().get_id()] = true
	return {"batches": batches, "batched_rows": rows, "batch_surfaces": batch_surfaces, "loose_meshes": loose,
		"loose_surfaces": loose_surfaces, "materials": materials.size(), "lights": _view.world.find_children("*", "Light3D", true, false).size()}


func _measure(heading: float = NAN) -> Dictionary:
	var frames: Array[float] = []
	var cpu: Array[float] = []
	var estimate := _estimated_triangles()
	for i: int in 10:
		if not is_nan(heading): _aim(heading)
		await RenderingServer.frame_post_draw
	var rid := _view.viewport.get_viewport_rid()
	var last := Time.get_ticks_usec()
	for i: int in MEASURE_FRAMES:
		if not is_nan(heading): _aim(heading)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		frames.append((now - last) / 1000.0)
		last = now
		cpu.append(RenderingServer.get_frame_setup_time_cpu() + RenderingServer.viewport_get_measured_render_time_cpu(rid))
	var row := {"frame_ms_p50": _percentile(frames, .5), "frame_ms_p95": _percentile(frames, .95),
		"render_cpu_ms_p50": _percentile(cpu, .5),
		"objects": RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME),
		"draw_calls": RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
		"shadow_objects": RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME),
		"shadow_draw_calls": RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)}
	row.merge(estimate)
	return row


## Triangles the main pass draws, counting every MultiMesh row and choosing
## each surface's level of detail as the Mobile renderer does (the distance to
## the bounds corner nearest along the view axis; 1 for an orthographic view;
## full detail from inside the bounds). Shadow-only geometry is left out.
func _estimated_triangles() -> Dictionary:
	var camera: Camera3D = _view.viewport.get_camera_3d()
	if camera == null: return {}
	var planes := camera.get_frustum()
	var origin := camera.global_position
	var backward := camera.global_basis.z
	var orthogonal := camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var multiplier := camera.get_camera_projection().get_lod_multiplier() / maxf(_view.viewport.scaling_3d_scale, 0.01)
	var threshold := _view.viewport.mesh_lod_threshold / float(maxi(1, _view.viewport.size.x))
	var total := 0
	var full := 0
	var instances := 0
	var surfaces := 0
	for node: Node in _view.world.find_children("*", "GeometryInstance3D", true, false):
		var instance := node as GeometryInstance3D
		if instance.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY: continue
		if (instance.layers & camera.cull_mask) == 0 or not instance.is_visible_in_tree(): continue
		var mesh: Mesh = null
		var rows := 1
		if instance is MeshInstance3D: mesh = (instance as MeshInstance3D).mesh
		elif instance is MultiMeshInstance3D and (instance as MultiMeshInstance3D).multimesh != null:
			var multimesh := (instance as MultiMeshInstance3D).multimesh
			mesh = multimesh.mesh
			rows = multimesh.visible_instance_count if multimesh.visible_instance_count >= 0 else multimesh.instance_count
		if mesh == null or rows <= 0: continue
		var bounds: AABB = instance.global_transform * instance.get_aabb()
		if instance.visibility_range_end > 0.0 and origin.distance_to(bounds.get_center()) > instance.visibility_range_end: continue
		var inside := true
		for plane: Plane in planes:
			if _outside(plane, bounds):
				inside = false
				break
		if not inside: continue
		var distance := 0.0
		if not bounds.has_point(origin): distance = origin.distance_to(bounds.get_support(backward))
		if orthogonal: distance = 1.0
		var axes := instance.global_basis.get_scale().abs()
		var scale := maxf(axes.x, maxf(axes.y, axes.z)) * instance.lod_bias
		instances += rows
		for surface: Array in _surface_lods(mesh):
			var count: int = surface[0]
			full += count / 3 * rows
			surfaces += 1
			if threshold > 0.0 and distance > 0.0:
				for lod: Array in surface[1]:
					if lod[0] * scale / (distance * multiplier) > threshold: break
					count = lod[1]
			total += count / 3 * rows
	return {"triangles": total, "triangles_full_detail": full, "instances": instances, "surfaces": surfaces}


var _lod_cache: Dictionary = {}

## [index count, [[edge length, index count], ...]] per surface, cached per mesh.
func _surface_lods(mesh: Mesh) -> Array:
	var id := mesh.get_rid().get_id()
	if _lod_cache.has(id): return _lod_cache[id]
	var surfaces: Array = []
	for i: int in mesh.get_surface_count():
		var data := RenderingServer.mesh_get_surface(mesh.get_rid(), i)
		var wide := int(data.get("vertex_count", 0)) > 65535
		var levels: Array = []
		for lod: Dictionary in data.get("lods", []):
			levels.append([float(lod.edge_length), (lod.index_data as PackedByteArray).size() / (4 if wide else 2)])
		var count := int(data.get("index_count", 0))
		if count == 0: count = int(data.get("vertex_count", 0))
		surfaces.append([count, levels])
	_lod_cache[id] = surfaces
	return surfaces


static func _outside(plane: Plane, bounds: AABB) -> bool:
	var corner := bounds.position
	if plane.normal.x < 0.0: corner.x += bounds.size.x
	if plane.normal.y < 0.0: corner.y += bounds.size.y
	if plane.normal.z < 0.0: corner.z += bounds.size.z
	return plane.distance_to(corner) > 0.0


func _summary(samples: Array) -> Dictionary:
	var summary := {}
	for key: String in ["frame_ms_p50", "frame_ms_p95", "render_cpu_ms_p50", "objects", "draw_calls", "shadow_objects",
			"shadow_draw_calls", "triangles", "triangles_full_detail", "instances", "surfaces"]:
		var values: Array[float] = []
		for row: Dictionary in samples: values.append(float(row.get(key, 0.0)))
		summary[key] = {"median": _percentile(values, .5), "max": values.max() if not values.is_empty() else 0.0}
	return summary


static func _percentile(values: Array[float], share: float) -> float:
	if values.is_empty(): return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	return sorted[mini(sorted.size() - 1, int(sorted.size() * share))]


## Busy street spots: road tiles with the most buildings around them, at
## least 24 tiles apart, starting with the busiest.
static func _street_spots(city: City) -> Array[Vector2i]:
	var scored: Array = []
	for y: int in range(8, City.HEIGHT - 8, 2):
		for x: int in range(8, City.WIDTH - 8, 2):
			var code := city.building.at(x, y)
			if not (code >= Buildings.ROAD_FIRST and code <= Buildings.ROAD_LAST): continue
			var score := 0
			for dy: int in range(-6, 7):
				for dx: int in range(-6, 7):
					var near := city.building.at(x + dx, y + dy)
					if near != Buildings.NONE and not Buildings.is_network(near): score += 1
			scored.append([score, x, y])
	scored.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0] if a[0] != b[0] else (a[2] * City.WIDTH + a[1]) < (b[2] * City.WIDTH + b[1]))
	var chosen: Array[Vector2i] = []
	for entry: Array in scored:
		var cell := Vector2i(entry[1], entry[2])
		var apart := true
		for other: Vector2i in chosen: apart = apart and cell.distance_to(other) >= 24.0
		if apart: chosen.append(cell)
		if chosen.size() >= SPOTS: break
	if chosen.is_empty(): chosen.append(Vector2i(City.WIDTH / 2, City.HEIGHT / 2))
	return chosen
