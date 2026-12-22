# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Presentation settings only. No city data, gameplay or UI scaling changes.
extends RefCounted

static func scaled_size(native_size: Vector2i, percent: int) -> Vector2i:
	var scale := percent if percent in [50,75,100] else 100
	return Vector2i(maxi(1,roundi(native_size.x * scale / 100.0)), maxi(1,roundi(native_size.y * scale / 100.0)))

static func apply(view: Node, quality: String) -> void:
	if view.viewport == null: return
	# A headset tier sees every value written here, even one equal to its own.
	VrRenderProfile.lift(view)
	var balanced := quality == "balanced"
	var performance := quality == "performance"
	var mobile := RenderingServer.get_current_rendering_method() == "mobile"
	var exploring := is_instance_valid(view.exploration_camera())
	view.viewport.msaa_3d = Viewport.MSAA_2X if balanced or performance else Viewport.MSAA_4X
	apply_mesh_detail(view, quality)
	# Night mode scales the backend's lighting; 1.0 by day.
	var night: Node = view.get("night")
	var sun_scale: float = night.sun_scale() if night != null else 1.0
	var ambient_scale: float = night.ambient_scale() if night != null else 1.0
	for child: Node in view.world.get_children():
		if child is DirectionalLight3D:
			child.shadow_enabled = not performance
			child.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if balanced and not mobile and is_instance_valid(view.exploration_camera()) else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
			child.directional_shadow_blend_splits = true
			# An orthographic view's cascades follow its depth range instead
			# (apply_shadow_focus); these distances serve the perspective view.
			child.directional_shadow_max_distance = float(EXPLORE_SHADOW_DISTANCE.get(quality, EXPLORE_SHADOW_DISTANCE.high)) if exploring else (320.0 if balanced else 400.0)
			child.light_energy = (0.7 if mobile else 0.325) * sun_scale
		elif child is WorldEnvironment:
			child.environment.ambient_light_energy = (0.4 if mobile else 0.195) * ambient_scale
	var explore_camera: Camera3D = view.exploration_camera()
	if is_instance_valid(explore_camera) and explore_camera.environment != null:
		explore_camera.environment.ambient_light_energy = (0.4 if mobile else 0.195) * ambient_scale
	apply_shadow_focus(view)
	apply_explore_tier(view)
	# A headset keeps its own tier over these settings until it is restored.
	VrRenderProfile.reimpose(view, true)


## Explore on a screen. Its sun shadows cover the streets around the walker:
## with the aerial view's range (the whole map) the nearest cascade was about
## 600 m deep, too coarse to hold a palm trunk or a person, and every cascade
## drew the city. Performance ends the view in desert haze, as a headset
## does: a street view of a large city otherwise draws ten to thirty million
## triangles. Tiles are 16 m, so 64 is about 1 km. High and Balanced see to
## the horizon; a Balanced distance can be set here (96 measured 13% fewer
## triangles in the largest bundled city, 64 about 43%).
const EXPLORE_SHADOW_DISTANCE := {"high": 32.0, "balanced": 20.0, "performance": 20.0}
const EXPLORE_SHADOW_SPLITS := Vector3(0.06, 0.18, 0.45)
const EXPLORE_VIEW_DISTANCE := {"high": 0.0, "balanced": 0.0, "performance": 64.0}
const EXPLORE_HAZE_BEGIN := {"performance": 24.0}
## The Explore camera's ordinary far distance (the engine's own default).
const EXPLORE_FAR := 4000.0


## Tiles the Explore view reaches at `quality`; 0 is the horizon.
static func explore_view_distance(quality: String) -> float:
	return float(EXPLORE_VIEW_DISTANCE.get(quality, 0.0))


## Occlusion culling, view distance and haze for the Explore camera, and their
## removal in Build. A headset's tier (VrRenderProfile) owns all of these.
static func apply_explore_tier(view: Node) -> void:
	if not view.has_method("set_explore_occlusion"): return
	if view.has_method("apply_explore_reflections"): view.apply_explore_reflections()
	if VrRenderProfile.is_active(view) or view.has_meta(VrRenderProfile.PREPARED): return
	var camera: Camera3D = view.exploration_camera()
	var exploring := is_instance_valid(camera)
	view.set_explore_occlusion(exploring)
	if not exploring: return
	var distance := explore_view_distance(view.render_quality)
	# The camera sees a little past full haze so the far plane never shows.
	camera.far = distance + 4.0 if distance > 0.0 else EXPLORE_FAR
	apply_explore_haze(view, camera.environment)


## Write the current quality's haze (or none) to an Explore environment.
static func apply_explore_haze(view: Node, environment: Environment) -> void:
	if environment == null: return
	if VrRenderProfile.is_active(view) or view.has_meta(VrRenderProfile.PREPARED): return
	var distance := explore_view_distance(view.render_quality) if is_instance_valid(view.exploration_camera()) else 0.0
	if distance <= 0.0:
		# Only this tier's own haze is removed; a mod's fog is density fog.
		if environment.fog_enabled and environment.fog_mode == Environment.FOG_MODE_DEPTH: environment.fog_enabled = false
		environment.fog_mode = Environment.FOG_MODE_EXPONENTIAL
		return
	var night: Node = view.get("night")
	var amount: float = clampf(float(night.get("amount")), 0.0, 1.0) if night != null else 0.0
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_DEPTH
	environment.fog_density = 1.0
	environment.fog_light_energy = 1.0
	environment.fog_sun_scatter = 0.0
	environment.fog_aerial_perspective = 0.0
	environment.fog_sky_affect = 0.0
	environment.fog_depth_curve = 1.0
	environment.fog_depth_begin = float(EXPLORE_HAZE_BEGIN.get(view.render_quality, distance * 0.5))
	environment.fog_depth_end = distance
	environment.fog_light_color = VrRenderProfile.HAZE_DAY.lerp(VrRenderProfile.HAZE_NIGHT, amount)


## Mesh detail error in pixels for the aerial view and for Explore, which
## targets at most one native pixel even when the 3D image is rendered below
## native resolution. Batched models are held four times finer than these
## (CityMeshBatcher.ORDINARY_DETAIL): their window bands and trim give the
## overview its texture.
const BUILD_DETAIL := {"high": 1.0, "balanced": 2.0, "performance": 4.0}
const EXPLORE_DETAIL := {"high": 0.25, "balanced": 0.5, "performance": 1.0}

static func apply_mesh_detail(view: Node, quality: String) -> void:
	var threshold: float = BUILD_DETAIL.get(quality, BUILD_DETAIL.high)
	if is_instance_valid(view.exploration_camera()):
		threshold = float(EXPLORE_DETAIL.get(quality, EXPLORE_DETAIL.high)) * view.render_scale / 100.0
	view.viewport.mesh_lod_threshold = threshold
	VrRenderProfile.reimpose(view)


## The aerial camera's depth range. Orthographic cascades span it on every
## renderer, and the first three follow the visible ground, so the fourth
## covers whatever depth is left past them and shades nothing on screen.
## With a distant far plane it is so large that the city is a speck in it: it
## costs no fill, but every object under that long box is drawn into it. In a
## close view that is five times the visible objects; there the range ends
## just past the visible ground instead (ground down to eight levels below
## the sea), and the fourth cascade holds only what is in view. A wide view
## has the whole city in view either way and keeps the distant plane, whose
## fourth cascade is the cheaper one to fill.
const AERIAL_DEPTH_MARGIN := 24.0
const AERIAL_DEPTH_LIMIT := 2048.0


static func apply_shadow_focus(view: Node) -> void:
	if view.world == null or view.camera == null: return
	var splits := EXPLORE_SHADOW_SPLITS
	var aerial := not is_instance_valid(view.exploration_camera())
	if aerial:
		# At 30 degrees, the top ground ray is sqrt(3) * half-height deeper than
		# the focus, plus twice the focus elevation down to sea level. Bound
		# that reach by the city corners so overview zooms stay useful.
		var focus: float = view.camera.position.distance_to(view.center)
		var size: float = minf(view.camera.size, 180.0)
		var limit := AERIAL_DEPTH_LIMIT - AERIAL_DEPTH_MARGIN
		var first := clampf(focus - maxf(35.0, size * 0.75), 1.0, limit - 3.0)
		var second := clampf(focus - maxf(15.0, size / 3.0), first + 1.0, limit - 2.0)
		var screen := Vector2(view.viewport.size)
		var half_height: float = view.camera.size * 0.5
		if view.camera.keep_aspect == Camera3D.KEEP_WIDTH:
			half_height *= screen.y / maxf(screen.x, 1.0)
		var visible_depth: float = focus + half_height * sqrt(3.0) + maxf(0.0, view.center.y) * 2.0
		var city_depth := focus
		for x: float in [0.0, float(City.WIDTH)]:
			for z: float in [0.0, float(City.HEIGHT)]:
				city_depth = maxf(city_depth, -view.camera.to_local(Vector3(x, 0.0, z)).z)
		var third := clampf(maxf(focus + 25.0, minf(visible_depth, city_depth) + 8.0), second + 1.0, limit - 1.0)
		var far := third + AERIAL_DEPTH_MARGIN if bool(view.get("close_view")) else AERIAL_DEPTH_LIMIT
		view.camera.far = far
		splits = Vector3(first, second, third) / far
	for child: Node in view.world.get_children():
		if child is DirectionalLight3D:
			child.directional_shadow_split_1 = splits.x
			child.directional_shadow_split_2 = splits.y
			child.directional_shadow_split_3 = splits.z
			# Shadows fade toward the end of their range. On the aerial camera
			# that range is the depth range, which now ends just past the view.
			child.directional_shadow_fade_start = 1.0 if aerial else 0.8
