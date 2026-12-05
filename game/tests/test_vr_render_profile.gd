# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The headset render tier applies its distance, culling and effect settings and
## restore() returns the view to exactly its previous state, including while
## quality, night mode and Explore cameras change underneath it.
extends "res://tests/exploration/async_test_case.gd"

const VIEWPORT_PROPERTIES: Array[StringName] = [&"msaa_3d", &"screen_space_aa", &"use_taa", &"use_debanding",
	&"mesh_lod_threshold", &"scaling_3d_mode", &"scaling_3d_scale", &"vrs_mode", &"size", &"use_occlusion_culling"]
const LIGHT_PROPERTIES: Array[StringName] = [&"shadow_enabled", &"directional_shadow_mode", &"directional_shadow_max_distance",
	&"directional_shadow_split_1", &"directional_shadow_split_2", &"directional_shadow_split_3",
	&"directional_shadow_fade_start", &"light_energy", &"light_color"]
const ENVIRONMENT_PROPERTIES: Array[StringName] = [&"glow_enabled", &"glow_intensity", &"ssao_enabled", &"ssil_enabled",
	&"ssr_enabled", &"sdfgi_enabled", &"volumetric_fog_enabled", &"fog_enabled", &"fog_mode", &"fog_light_color",
	&"fog_light_energy", &"fog_sun_scatter", &"fog_density", &"fog_aerial_perspective", &"fog_sky_affect",
	&"fog_depth_begin", &"fog_depth_end", &"fog_depth_curve", &"ambient_light_energy", &"background_mode"]


func _city() -> City:
	var city := flat_city()
	for x: int in range(20, 110):
		city.building.put(x, 64, Buildings.ROAD_FIRST)
	for x: int in range(22, 108, 3):
		city.stamp_building(x, 62, Buildings.RES_1X1_FIRST + x % 8)
		city.stamp_building(x, 66, Buildings.RES_1X1_FIRST + (x + 3) % 8)
	return city


func _properties(target: Object, names: Array[StringName]) -> Dictionary:
	var result := {}
	for property: StringName in names: result[property] = target.get(property)
	return result


func _batches(batcher: Node3D) -> Array:
	var result: Array = []
	for batch: MultiMeshInstance3D in batcher.get_children():
		result.append([str(batch.get_meta("chunk")), String(batch.get_meta("domain")), batch.get_meta("source_ids"),
			batch.get_meta("uploaded_transforms"), batch.multimesh.instance_count, batch.visibility_range_end,
			batch.cast_shadow, batch.layers, batch.visible, batch.lod_bias])
	result.sort_custom(func(a: Array, b: Array) -> bool: return str(a) < str(b))
	return result


## Everything the tier may touch, read back from the view.
func _state(view: CityView3D, viewports: Array) -> Dictionary:
	var lamps: Array = []
	for node: Node in view.street_lamps.find_children("*", "MultiMeshInstance3D", true, false):
		lamps.append([String(node.name), (node as MultiMeshInstance3D).visible, (node as MultiMeshInstance3D).multimesh.instance_count])
	var state := {"meta": view.get_meta_list(), "share": view.traffic.actor_share, "radius": view.traffic.focus_radius, "step": view.traffic.explore_step,
		"physics_steps": Engine.max_physics_steps_per_frame, "lamps": lamps,
		"spatial": view.mesh_batches.spatial_chunk_size(), "batches": _batches(view.mesh_batches),
		"environment": _properties(view.get("_environment"), ENVIRONMENT_PROPERTIES)}
	var hidden: Array = []
	for source_root: Node3D in [view.buildings, view.networks]:
		for mesh: MeshInstance3D in source_root.find_children("*", "MeshInstance3D", true, false):
			if not mesh.visible: hidden.append(mesh.get_instance_id())
	hidden.sort()
	state.hidden = hidden
	state.occluders = view.buildings.find_children("*", "OccluderInstance3D", true, false).size()
	state.lots_carry_occluders = view.buildings.occluders
	var lights: Array = []
	for child: Node in view.world.get_children():
		if child is DirectionalLight3D: lights.append(_properties(child, LIGHT_PROPERTIES))
	state.lights = lights
	var cameras: Array = []
	for viewport: Viewport in viewports:
		cameras.append(_properties(viewport, VIEWPORT_PROPERTIES))
		var camera := viewport.get_camera_3d()
		if camera != null:
			cameras.append(camera.far)
			if camera.environment != null: cameras.append(_properties(camera.environment, ENVIRONMENT_PROPERTIES))
	state.viewports = cameras
	return state


func _view() -> CityView3D:
	root.size = Vector2i(800, 600)
	var view := CityView3D.new()
	root.add_child(view)
	view.bind_city(_city())
	view.set_active(true)
	view.refresh(true)
	return view


func test_apply_sets_the_headset_tier_and_restore_returns_exactly() -> void:
	var view := _view()
	view.traffic.detail_interval = 0.25
	var before := _state(view, [view.viewport])
	check(view.mesh_batches.get_child_count() > 0, "fixture has batches")
	VrRenderProfile.apply(view.viewport, view)
	check(VrRenderProfile.is_active(view))
	check_eq(view.viewport.msaa_3d, VrRenderProfile.MSAA)
	check_eq(view.viewport.screen_space_aa, Viewport.SCREEN_SPACE_AA_DISABLED)
	check_eq(view.viewport.mesh_lod_threshold, VrRenderProfile.MESH_LOD_THRESHOLD)
	check_eq(view.traffic.actor_share, VrRenderProfile.ACTOR_SHARE)
	check_eq(view.traffic.focus_radius, VrRenderProfile.ACTOR_RADIUS, "traffic lives around the player")
	check_eq(view.traffic.explore_step, VrRenderProfile.ACTOR_STEP)
	check_eq(view.traffic.detail_interval, VrRenderProfile.DETAIL_INTERVAL, "nearby detail is chosen ten times a second")
	check_eq(Engine.max_physics_steps_per_frame, VrRenderProfile.MAX_PHYSICS_STEPS, "slow frames do not snowball into physics catch-up")
	check_eq(view.mesh_batches.spatial_chunk_size(), VrRenderProfile.BATCH_CHUNK)
	check_eq(view.street_lamps.spatial_chunk_size(), VrRenderProfile.BATCH_CHUNK, "lamps are drawn per chunk")
	check_eq(view.camera.far, VrRenderProfile.FAR_PLANE, "the active camera ends at the haze")
	check(view.viewport.use_occlusion_culling, "what is wholly behind buildings is not drawn")
	var occluders := view.buildings.find_children("*", "OccluderInstance3D", true, false)
	check(occluders.size() > 0 and occluders.size() <= view.buildings.get_child_count() * 4, "the lots carry their boxes")
	VrRenderProfile.set_indoors(view, true)
	check(not view.viewport.use_occlusion_culling, "indoors the view is drawn without occlusion culling")
	VrRenderProfile.set_indoors(view, false)
	check(view.viewport.use_occlusion_culling, "outdoors again it is back")
	var environment: Environment = view.get("_environment")
	check(environment.fog_enabled and environment.fog_mode == Environment.FOG_MODE_DEPTH, "depth haze")
	check_eq(environment.fog_depth_end, VrRenderProfile.VIEW_DISTANCE)
	check(not environment.glow_enabled and not environment.ssao_enabled and not environment.ssr_enabled)
	for child: Node in view.world.get_children():
		if child is DirectionalLight3D:
			check_eq(child.directional_shadow_mode, DirectionalLight3D.SHADOW_ORTHOGONAL, "one shadow cascade")
			check_eq(child.directional_shadow_max_distance, VrRenderProfile.SHADOW_DISTANCE)
			if child.sky_mode != DirectionalLight3D.SKY_MODE_SKY_ONLY:
				check_eq(child.shadow_enabled, VrRenderProfile.SHADOWS, "sun shadows follow the tier")
	for batch: MultiMeshInstance3D in view.mesh_batches.get_children():
		check(batch.visibility_range_end >= VrRenderProfile.BATCH_CHUNK * 1.5 and batch.visibility_range_end <= VrRenderProfile.BATCH_RANGE,
			"every batch ends by the haze, small models sooner")
		var chunk: Vector2i = batch.get_meta("chunk")
		var bounds: AABB = batch.multimesh.custom_aabb
		check(bounds.size.x <= VrRenderProfile.BATCH_CHUNK + 2.0 and bounds.size.z <= VrRenderProfile.BATCH_CHUNK + 2.0,
			"chunk %s batches span one small chunk" % chunk)
	# A second apply is harmless.
	VrRenderProfile.apply(view.viewport, view)
	VrRenderProfile.restore(view.viewport, view)
	check(not VrRenderProfile.is_active(view))
	check(_state(view, [view.viewport]) == before, "restore returns every value, batch and hidden mesh")
	check_eq(view.traffic.detail_interval, 0.25, "the headset restores the previous selection interval")
	view.free()


func test_settings_written_while_on_are_the_ones_restored() -> void:
	var view := _view()
	var camera := Camera3D.new()
	view.world.add_child(camera)
	VrRenderProfile.apply(view.viewport, view)
	view.set_render_options("balanced", 75)
	view.set_exploration_camera(camera)
	check_eq(view.viewport.msaa_3d, VrRenderProfile.MSAA, "quality changes keep the tier")
	check_eq(view.viewport.mesh_lod_threshold, VrRenderProfile.MESH_LOD_THRESHOLD)
	check(camera.environment.fog_enabled, "a new Explore camera joins the tier")
	check_eq(camera.far, VrRenderProfile.FAR_PLANE)
	view.set_night_mode(true, true)
	check(not camera.environment.glow_enabled and not view.get("_environment").glow_enabled, "night keeps glow off")
	check(camera.environment.fog_light_color.is_equal_approx(VrRenderProfile.HAZE_NIGHT), "the haze darkens at night")
	VrRenderProfile.restore(view.viewport, view)
	var restored := _state(view, [view.viewport])
	# The same changes without the tier.
	var control := _view()
	var control_camera := Camera3D.new()
	control.world.add_child(control_camera)
	control.set_render_options("balanced", 75)
	control.set_exploration_camera(control_camera)
	control.set_night_mode(true, true)
	var expected := _state(control, [control.viewport])
	check(restored.environment == expected.environment, "environment as if the tier was never on")
	check(restored.viewports == expected.viewports, "viewport and camera as if the tier was never on")
	check(restored.lights == expected.lights, "sun as if the tier was never on")
	check_eq(restored.share, expected.share)
	check_eq(restored.spatial, 0)
	check(camera.environment.glow_enabled, "night glow returns")
	view.free()
	control.free()


func test_each_eye_viewport_restores_and_the_view_waits_for_the_last() -> void:
	var view := _view()
	var eyes: Array = []
	for i: int in 2:
		var eye := SubViewport.new()
		eye.size = Vector2i(64, 64)
		eye.world_3d = view.viewport.find_world_3d()
		var camera := Camera3D.new()
		eye.add_child(camera)
		camera.current = true
		view.add_child(eye)
		eyes.append(eye)
	var before := _state(view, eyes)
	for eye: SubViewport in eyes: VrRenderProfile.apply(eye, view)
	for eye: SubViewport in eyes:
		check_eq(eye.msaa_3d, VrRenderProfile.MSAA)
		check_eq(eye.get_camera_3d().far, VrRenderProfile.FAR_PLANE)
	VrRenderProfile.restore(eyes[0], view)
	check(VrRenderProfile.is_active(view), "the view stays in the tier while an eye is on")
	check_eq((eyes[1] as SubViewport).msaa_3d, VrRenderProfile.MSAA)
	VrRenderProfile.restore(eyes[1], view)
	check(not VrRenderProfile.is_active(view))
	check(_state(view, eyes) == before, "both eyes and the view return exactly")
	view.free()


func test_street_signs_are_built_only_around_the_explorer_while_on() -> void:
	var view := _view()
	var signage := StreetSignage3D.new()
	view.add_child(signage)
	view.street_signage = signage
	VrRenderProfile.apply(view.viewport, view)
	check_eq(signage.focus_radius, VrRenderProfile.SIGN_RADIUS, "signs only around the explorer")
	check_ge(VrRenderProfile.SIGN_RADIUS * .75, VrRenderProfile.SIGN_RANGE, "every sign within drawing range exists between re-centrings")
	VrRenderProfile.restore(view.viewport, view)
	check_eq(signage.focus_radius, 0.0, "the whole city's signs come back")
	view.free()


## A headset's view is batched once, in the tier's layout, before its city is
## built; entering and leaving Explore keep that layout instead of rebuilding.
func test_a_prepared_view_is_batched_once_in_the_headset_layout() -> void:
	root.size = Vector2i(800, 600)
	var view := CityView3D.new()
	root.add_child(view)
	VrRenderProfile.prepare_view(view)
	view.bind_city(_city())
	view.set_active(true)
	view.refresh(true)
	check_eq(view.mesh_batches.spatial_chunk_size(), VrRenderProfile.BATCH_CHUNK, "built in the headset's chunks from the start")
	check_gt(view.buildings.find_children("*", "OccluderInstance3D", true, false).size(), 0, "lots carry their boxes from the start")
	check(view.ground_ignores_occlusion, "the ground skips culling from the start")
	var batches_before: Array = []
	for batch: Node in view.mesh_batches.get_children(): batches_before.append(batch.get_instance_id())
	VrRenderProfile.apply(view.viewport, view)
	var batches_after: Array = []
	for batch: Node in view.mesh_batches.get_children(): batches_after.append(batch.get_instance_id())
	check_eq(batches_after, batches_before, "entering Explore does not rebuild the batches")
	check(view.viewport.use_occlusion_culling)
	VrRenderProfile.restore(view.viewport, view)
	check_eq(view.mesh_batches.spatial_chunk_size(), VrRenderProfile.BATCH_CHUNK, "leaving Explore keeps the layout")
	check_gt(view.buildings.find_children("*", "OccluderInstance3D", true, false).size(), 0, "and the boxes")
	check(not view.viewport.use_occlusion_culling, "culling itself is off outside Explore")
	view.free()


## Terrain and unbatched network meshes skip culling while the tier is on:
## toward the edges of a wide view they reach past the far distance, where
## Godot's culling counts them as hidden.
func test_the_ground_skips_occlusion_culling_on_a_headset() -> void:
	var view := _view()
	var terrain: Array = view.chunks.get_children().filter(func(node: Node) -> bool: return node is GeometryInstance3D)
	check_gt(terrain.size(), 0)
	check(not (terrain[0] as GeometryInstance3D).ignore_occlusion_culling)
	VrRenderProfile.apply(view.viewport, view)
	for node: GeometryInstance3D in terrain: check(node.ignore_occlusion_culling, "terrain chunk skips culling")
	var drawn: Array = view.networks.find_children("*", "GeometryInstance3D", true, false).filter(func(node: Node) -> bool: return (node as GeometryInstance3D).visible)
	for node: GeometryInstance3D in drawn: check(node.ignore_occlusion_culling, "unbatched network mesh skips culling")
	VrRenderProfile.restore(view.viewport, view)
	for node: GeometryInstance3D in terrain: check(not node.ignore_occlusion_culling, "and is culled again on a screen")
	view.free()
