# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Measures Explore as a headset draws it: actual Main, a bundled city, the
## walker at several busy street spots looking four ways, two eyes per frame.
##
## Desktop (stereo-equivalent: two offscreen eye viewports at the headset's
## per-eye resolution, sharing the city's world; the ordinary city image is
## not drawn). Run in a native window, never headless:
##   godot --path game -s res://tools/measure_vr_explore.gd -- "Valle del Mar" vr out.json
##   godot --path game -s res://tools/measure_vr_explore.gd -- "Valle del Mar" baseline out.json
## "baseline" draws the eyes with the ordinary Explore settings, "vr" applies
## VrRenderProfile. Optional fourth argument: per-eye size, e.g. 2064x2208.
## VR_NIGHT=1 measures at night; VR_TUNING (JSON) overrides tier values.
##
## Headset (OpenXR running): the headset's own viewport is measured instead of
## the two eye viewports; results go to the log (adb logcat -s godot). This
## file is not exported; a measurement build adds it to the Quest preset's
## include filter (tools/measure_vr_explore.gd) and removes tools/* from its
## exclude filter, then:
##   adb shell am start -n org.sincitydesertdreams.vr/com.godot.game.GodotApp \
##     --esa command_line_params "-s,res://tools/measure_vr_explore.gd,--,Valle del Mar,vr"
##
## Engine counters undercount: primitives of a MultiMesh are counted at the
## LOD the whole batch uses, and visibility-range or far-plane culled batches
## are not counted at all. Visible batched instances are counted separately.
extends SceneTree

const QUEST3_EYE := Vector2i(2064, 2208)
## Quest 3 per-eye field of view is about 110° horizontal and 96° vertical.
const EYE_FOV := 96.0
const EYE_HEIGHT := 1.6 / 16.0
const IPD := 0.064 / 16.0
const SPOTS := 4
const HEADINGS := [0.0, PI * 0.5, PI, PI * 1.5]
const SETTLE_FRAMES := 45
const MEASURE_FRAMES := 90
const WARMUP_SECONDS := 15.0

var _host: GameHost
var _view: CityView3D
var _eyes: Array[SubViewport] = []
var _xr := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var city_name: String = args[0] if args.size() > 0 else "Valle del Mar"
	var mode: String = args[1] if args.size() > 1 else "vr"
	var output: String = args[2] if args.size() > 2 else ""
	var eye_size := QUEST3_EYE
	if args.size() > 3 and args[3].contains("x"):
		eye_size = Vector2i(int(args[3].get_slice("x", 0)), int(args[3].get_slice("x", 1)))
	_xr = XRServer.primary_interface != null and XRServer.primary_interface.is_initialized()
	if DisplayServer.get_name() == "headless":
		push_error("Measure in a rendered window")
		quit(1)
		return
	if not _xr:
		root.size = Vector2i(1280, 800)
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	_host = load("res://scenes/main.tscn").instantiate()
	_host.preferences_path = "user://vr-measure-preferences.cfg"
	root.add_child(_host)
	await process_frame
	_host.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	var loaded_at := Time.get_ticks_msec()
	if not _host.load_city("res://assets/cities/%s.sc2d" % city_name):
		push_error("Could not load " + city_name)
		quit(1)
		return
	for i: int in 30: await process_frame
	_view = _host.city_view_3d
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
	var entered_ms := Time.get_ticks_msec() - loaded_at
	# VR_NIGHT=1 measures night mode (neon, lit windows, lamp pools).
	var night := OS.get_environment("VR_NIGHT") == "1"
	if night: _view.set_night_mode(true, true)
	var explore_camera := _view.exploration_camera()
	if _xr: _make_headset_rig()
	else: _make_eyes(eye_size, explore_camera)
	# The headset viewport draws the city; the ordinary city image is not drawn.
	if not _xr: _view.viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var applied_ms := 0.0
	# Tuning trials: VR_TUNING='{"view_distance": 64, "mesh_lod_threshold": 4}'.
	var tuning: Variant = JSON.parse_string(OS.get_environment("VR_TUNING")) if not OS.get_environment("VR_TUNING").is_empty() else null
	if tuning is Dictionary: VrRenderProfile.tuning = tuning
	if mode == "vr":
		var started := Time.get_ticks_usec()
		for viewport: Viewport in _measured_viewports(): VrRenderProfile.apply(viewport, _view)
		applied_ms = (Time.get_ticks_usec() - started) / 1000.0
	for viewport: Viewport in _measured_viewports():
		RenderingServer.viewport_set_measure_render_time(viewport.get_viewport_rid(), true)
	var samples: Array = []
	var warm_until := Time.get_ticks_msec() + int(WARMUP_SECONDS * 1000.0)
	_place(walker, spots[0], 0.0)
	while Time.get_ticks_msec() < warm_until:
		_follow(walker, 0.0)
		await RenderingServer.frame_post_draw
	for spot: int in spots.size():
		for heading: float in HEADINGS:
			_host.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
			_place(walker, spots[spot], heading)
			for i: int in SETTLE_FRAMES:
				_follow(walker, heading)
				await RenderingServer.frame_post_draw
			var row := await _measure(walker, heading)
			# VR_CAPTURE=<folder> keeps the left eye's view of each spot looking north.
			var capture := OS.get_environment("VR_CAPTURE")
			if not capture.is_empty() and heading == 0.0 and not _xr:
				DirAccess.make_dir_recursive_absolute(capture)
				_eyes[0].get_texture().get_image().save_png(capture.path_join("%s-%s-spot%d.png" % [city_name, mode, spot]))
			row.spot = spot
			row.cell = [spots[spot].x, spots[spot].y]
			row.heading_degrees = rad_to_deg(heading)
			samples.append(row)
			print("VR_MEASURE_SAMPLE ", JSON.stringify(row))
	var summary := _summary(samples)
	var result := {"city": city_name, "mode": mode, "night": night, "tuning": VrRenderProfile.tuning, "renderer": RenderingServer.get_current_rendering_method(),
		"adapter": RenderingServer.get_video_adapter_name(), "xr": _xr, "eye_size": [eye_size.x, eye_size.y],
		"eyes": 1 if _xr else 2, "explore_entry_ms": entered_ms, "profile_apply_ms": applied_ms,
		"batches": _view.mesh_batches.get_child_count(), "summary": summary, "samples": samples,
		"memory": {"video_mb": Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0,
			"texture_mb": Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0,
			"buffer_mb": Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0,
			"static_mb": Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0}}
	print("VR_MEASURE_SUMMARY ", JSON.stringify({"city": city_name, "mode": mode, "summary": summary, "memory": result.memory}))
	if not output.is_empty():
		var file := FileAccess.open(output, FileAccess.WRITE)
		if file != null:
			file.store_string(JSON.stringify(result, "  ") + "\n")
			file.close()
	if mode == "vr":
		for viewport: Viewport in _measured_viewports(): VrRenderProfile.restore(viewport, _view)
	for eye: SubViewport in _eyes: eye.queue_free()
	_host.queue_free()
	await process_frame
	await process_frame
	quit(0)


func _measured_viewports() -> Array[Viewport]:
	var viewports: Array[Viewport] = []
	if _xr: viewports.append(root)
	else: for eye: SubViewport in _eyes: viewports.append(eye)
	return viewports


## Two offscreen eyes sharing the city's world, with the Explore camera's
## environment and the settings the Explore view itself uses.
func _make_eyes(size: Vector2i, explore_camera: Camera3D) -> void:
	for side: int in 2:
		var eye := SubViewport.new()
		eye.name = "Eye%d" % side
		eye.size = size
		eye.world_3d = _view.viewport.find_world_3d()
		eye.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		eye.msaa_3d = _view.viewport.msaa_3d
		eye.screen_space_aa = _view.viewport.screen_space_aa
		eye.use_taa = _view.viewport.use_taa
		eye.mesh_lod_threshold = _view.viewport.mesh_lod_threshold
		var camera := Camera3D.new()
		camera.fov = EYE_FOV
		camera.near = explore_camera.near
		camera.far = explore_camera.far
		camera.cull_mask = explore_camera.cull_mask
		camera.environment = explore_camera.environment
		eye.add_child(camera)
		camera.current = true
		root.add_child(eye)
		_eyes.append(eye)


## On a headset: the root viewport draws the city through the OpenXR camera.
func _make_headset_rig() -> void:
	root.world_3d = _view.viewport.find_world_3d()
	root.use_xr = true
	var origin := XROrigin3D.new()
	origin.name = "MeasureOrigin"
	origin.world_scale = 1.0 / 16.0
	var camera := XRCamera3D.new()
	camera.environment = _view.exploration_camera().environment
	origin.add_child(camera)
	_view.world.add_child(origin)
	camera.current = true


func _place(walker: Node3D, cell: Vector2i, heading: float) -> void:
	var height := CityGeometry3D.surface_height(_view.city, cell)
	walker.global_position = Vector3(cell.x + 0.5, height + 0.02, cell.y + 0.5)
	walker.rotation.y = heading
	_follow(walker, heading)


func _follow(walker: Node3D, heading: float) -> void:
	# First person: the eyes sit inside the walker's head, so its body is not drawn.
	walker.visible = false
	var head := walker.global_position + Vector3(0.0, EYE_HEIGHT, 0.0)
	var basis := Basis(Vector3.UP, heading)
	if _xr:
		var origin: XROrigin3D = _view.world.get_node_or_null("MeasureOrigin")
		if origin != null: origin.global_transform = Transform3D(basis, walker.global_position)
		return
	for side: int in _eyes.size():
		var camera := _eyes[side].get_camera_3d()
		var offset := basis.x * IPD * (-0.5 if side == 0 else 0.5)
		camera.global_transform = Transform3D(basis, head + offset)


func _measure(walker: Node3D, heading: float) -> Dictionary:
	var frames: Array[float] = []
	var process: Array[float] = []
	var cpu: Array[float] = []
	var gpu: Array[float] = []
	# The estimate walks the whole scene; let its frame pass before timing.
	var triangles := 0
	for viewport: Viewport in _measured_viewports(): triangles += _estimated_triangles(viewport)
	for i: int in 15:
		_follow(walker, heading)
		await RenderingServer.frame_post_draw
	var last := Time.get_ticks_usec()
	for i: int in MEASURE_FRAMES:
		_follow(walker, heading)
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		frames.append((now - last) / 1000.0)
		last = now
		process.append(Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0)
		var frame_cpu := RenderingServer.get_frame_setup_time_cpu()
		var frame_gpu := 0.0
		for viewport: Viewport in _measured_viewports():
			frame_cpu += RenderingServer.viewport_get_measured_render_time_cpu(viewport.get_viewport_rid())
			frame_gpu += RenderingServer.viewport_get_measured_render_time_gpu(viewport.get_viewport_rid())
		cpu.append(frame_cpu)
		gpu.append(frame_gpu)
	var info := {"objects": 0, "primitives": 0, "draw_calls": 0, "shadow_primitives": 0, "shadow_draw_calls": 0}
	for viewport: Viewport in _measured_viewports():
		var rid := viewport.get_viewport_rid()
		info.objects += RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_OBJECTS_IN_FRAME)
		info.primitives += RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME)
		info.draw_calls += RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
		info.shadow_primitives += RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME)
		info.shadow_draw_calls += RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME)
	var row := {"frame_ms_p50": _percentile(frames, .5), "frame_ms_p95": _percentile(frames, .95),
		"process_ms_p50": _percentile(process, .5), "render_cpu_ms_p50": _percentile(cpu, .5),
		"render_gpu_ms_p50": _percentile(gpu, .5), "render_gpu_ms_p95": _percentile(gpu, .95)}
	row.merge(info)
	row.merge(_visible_instances())
	row.estimated_triangles = triangles
	return row


## Batched instances whose batch the first eye's frustum, far plane and
## visibility range admit, and the number of such batches.
func _visible_instances() -> Dictionary:
	var camera: Camera3D = _measured_viewports()[0].get_camera_3d()
	if camera == null: return {}
	var planes := camera.get_frustum()
	var instances := 0
	var batches := 0
	var roots: Array[Node] = [_view.mesh_batches]
	if _view.street_signage != null and _view.street_signage.batches() != null: roots.append(_view.street_signage.batches())
	for batch_root: Node in roots:
		for batch: Node in batch_root.get_children():
			var instance := batch as MultiMeshInstance3D
			if instance == null or not instance.is_visible_in_tree(): continue
			var bounds: AABB = instance.global_transform * instance.multimesh.custom_aabb
			if instance.visibility_range_end > 0.0 and camera.global_position.distance_to(bounds.get_center()) > instance.visibility_range_end: continue
			var inside := true
			for plane: Plane in planes:
				if _outside(plane, bounds):
					inside = false
					break
			if not inside: continue
			batches += 1
			instances += instance.multimesh.instance_count
	return {"visible_batches": batches, "visible_batched_instances": instances}


## Triangles the main pass draws through `viewport`, counting every MultiMesh
## row (the engine counts one row per batch) and choosing each surface's LOD
## the way the Mobile renderer does. Shadow-only geometry is left out.
func _estimated_triangles(viewport: Viewport) -> int:
	var camera: Camera3D = viewport.get_camera_3d()
	if camera == null: return 0
	var planes := camera.get_frustum()
	var origin := camera.global_position
	var multiplier := camera.get_camera_projection().get_lod_multiplier() / maxf(viewport.scaling_3d_scale, 0.01)
	var threshold := viewport.mesh_lod_threshold / float(maxi(1, viewport.get_visible_rect().size.x))
	var total := 0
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
		var nearest := Vector3.ZERO.max(bounds.position - origin).max(origin - bounds.end)
		var distance := nearest.length()
		if distance > camera.far: continue
		var inside := true
		for plane: Plane in planes:
			if _outside(plane, bounds):
				inside = false
				break
		if not inside: continue
		var axes := instance.global_basis.get_scale().abs()
		var scale := maxf(axes.x, maxf(axes.y, axes.z)) * instance.lod_bias
		for surface: Array in _surface_lods(mesh):
			var count: int = surface[0]
			if threshold > 0.0 and distance > 0.0:
				for lod: Array in surface[1]:
					if lod[0] * scale / (distance * multiplier) > threshold: break
					count = lod[1]
			total += count / 3 * rows
	return total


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
	# The box corner furthest along the plane normal is still in front: outside.
	var corner := bounds.position
	if plane.normal.x < 0.0: corner.x += bounds.size.x
	if plane.normal.y < 0.0: corner.y += bounds.size.y
	if plane.normal.z < 0.0: corner.z += bounds.size.z
	return plane.distance_to(corner) > 0.0


func _summary(samples: Array) -> Dictionary:
	var summary := {}
	for key: String in ["frame_ms_p50", "frame_ms_p95", "process_ms_p50", "render_cpu_ms_p50", "render_gpu_ms_p50",
			"render_gpu_ms_p95", "objects", "primitives", "estimated_triangles", "draw_calls", "shadow_primitives", "shadow_draw_calls",
			"visible_batches", "visible_batched_instances"]:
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
