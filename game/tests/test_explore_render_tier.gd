# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Explore on a screen: sun shadows fitted to a street view, occlusion culling
## behind the buildings' own boxes, and on Performance a view that ends in
## desert haze. Build is untouched and returns exactly.
extends "res://tests/exploration/async_test_case.gd"

const Quality := preload("res://scripts/view/city_render_quality.gd")

func _sun(view: CityView3D) -> DirectionalLight3D:
	for child: Node in view.world.get_children():
		if child is DirectionalLight3D: return child
	return null


func _explore(view: CityView3D) -> Camera3D:
	var camera := Camera3D.new()
	view.world.add_child(camera)
	view.set_exploration_camera(camera)
	return camera


func test_explore_shadows_fit_a_street_view_and_build_returns() -> void:
	var view := CityView3D.new()
	root.add_child(view)
	var sun := _sun(view)
	var build_distance := sun.directional_shadow_max_distance
	var camera := _explore(view)
	for quality: String in ["high", "balanced"]:
		view.set_render_options(quality, 100)
		check(sun.shadow_enabled, quality + " keeps sun shadows")
		check(sun.directional_shadow_max_distance <= 48.0, "Explore shadows cover the streets around the walker, not the whole map")
		check(sun.directional_shadow_max_distance >= 16.0, "and reach at least a quarter of a kilometre")
		# The nearest cascade resolves a person: a few tens of metres deep.
		check(sun.directional_shadow_split_1 * sun.directional_shadow_max_distance <= 3.0, "the first cascade stays near the walker")
		check(sun.directional_shadow_split_1 < sun.directional_shadow_split_2 and sun.directional_shadow_split_2 < sun.directional_shadow_split_3 and sun.directional_shadow_split_3 < 1.0)
	view.set_render_options("performance", 100)
	check(not sun.shadow_enabled, "Performance has no sun shadows")
	view.set_render_options("high", 100)
	view.clear_exploration_camera()
	check_eq(sun.directional_shadow_max_distance, build_distance, "Build's shadow range returns")
	camera.free()
	view.free()


func test_view_distance_and_haze_follow_the_quality() -> void:
	var view := CityView3D.new()
	root.add_child(view)
	var aerial: Environment = view.get("_environment")
	var camera := _explore(view)
	for quality: String in ["high", "balanced"]:
		view.set_render_options(quality, 100)
		check(not camera.environment.fog_enabled, quality + " sees to the horizon")
		check(camera.far >= 1000.0)
		check_eq(Quality.explore_view_distance(quality), 0.0)
	view.set_render_options("performance", 100)
	var distance: float = Quality.explore_view_distance("performance")
	check(distance >= 48.0 and distance <= 96.0, "Performance ends the view about a kilometre out")
	var environment := camera.environment
	check(environment.fog_enabled and environment.fog_mode == Environment.FOG_MODE_DEPTH, "the view ends in haze")
	check_eq(environment.fog_depth_end, distance, "the haze is complete at the view distance")
	check(environment.fog_depth_begin < distance * 0.6, "and begins well before it")
	check(camera.far > distance and camera.far <= distance + 8.0, "the camera sees just past full haze, so the far plane never shows")
	check(not aerial.fog_enabled, "the aerial view has no haze")
	# Night tints the haze.
	var day_haze := camera.environment.fog_light_color
	view.set_night_mode(true, true)
	check(camera.environment.fog_light_color != day_haze, "night darkens the haze")
	check(camera.environment.fog_light_color.get_luminance() < day_haze.get_luminance())
	view.set_night_mode(false, true)
	check_eq(camera.environment.fog_light_color, day_haze, "day restores it")
	view.set_render_options("high", 100)
	check(not camera.environment.fog_enabled and camera.far >= 1000.0, "High removes the haze again")
	view.clear_exploration_camera()
	check(not aerial.fog_enabled)
	camera.free()
	view.free()


func test_occlusion_culling_is_on_outdoors_only_while_exploring() -> void:
	var loaded := Sc2Import.load("res://assets/cities/La Presa.sc2")
	check(loaded.ok, "La Presa imports")
	var view := CityView3D.new()
	root.add_child(view)
	view.bind_city(loaded.city)
	view.set_active(true)
	check(not view.viewport.use_occlusion_culling, "the aerial view needs no occlusion culling")
	check_eq(view.buildings.find_children("*", "OccluderInstance3D", true, false).size(), 0, "and carries no occluders before Explore")
	var camera := _explore(view)
	check(view.viewport.use_occlusion_culling, "Explore hides what stands behind buildings")
	var occluders := view.buildings.find_children("*", "OccluderInstance3D", true, false).size()
	check(occluders > 1000, "every lot carries its model's boxes")
	check(view.ground_ignores_occlusion, "the ground is never culled by them")
	var shapes: Dictionary = {}
	for node: Node in view.buildings.find_children("*", "OccluderInstance3D", true, false): shapes[(node as OccluderInstance3D).occluder.get_instance_id()] = true
	check(shapes.size() * 8 < occluders, "lots share one shape per box size")
	var hidden_sources_flagged := 0
	for node: Node in view.networks.find_children("*", "MeshInstance3D", true, false):
		if not (node as MeshInstance3D).visible and (node as MeshInstance3D).ignore_occlusion_culling: hidden_sources_flagged += 1
	check_eq(hidden_sources_flagged, 0, "batched road pieces keep their own flag, so their batches stay cullable")
	var unculled := true
	for mesh: MeshInstance3D in view.terrain_meshes().values(): unculled = unculled and mesh.ignore_occlusion_culling
	check(unculled, "terrain chunks ignore occlusion")
	var parts := 0
	var culled := true
	for node: Node in view.local_batches.find_children("*", "MultiMeshInstance3D", true, false):
		if (node as MultiMeshInstance3D).get_meta("domain", &"") != &"buildings": continue
		parts += 1
		culled = culled and not (node as MultiMeshInstance3D).ignore_occlusion_culling
	check(parts > 50 and culled, "building batches can be hidden behind nearer buildings")
	view.set_explore_indoors(true)
	check(not view.viewport.use_occlusion_culling, "inside a building its own box must not hide the room")
	view.set_explore_indoors(false)
	check(view.viewport.use_occlusion_culling, "outdoors again")
	view.clear_exploration_camera()
	check(not view.viewport.use_occlusion_culling, "Build turns it off")
	view.set_explore_indoors(true)
	check(not view.viewport.use_occlusion_culling, "and a late indoor report cannot turn it on")
	view.set_explore_indoors(false)
	check(not view.viewport.use_occlusion_culling)
	camera.free()
	view.queue_free()
	await process_frame


func test_a_headset_keeps_its_own_tier() -> void:
	var view := CityView3D.new()
	root.add_child(view)
	var eye := SubViewport.new()
	root.add_child(eye)
	VrRenderProfile.apply(eye, view)
	var camera := _explore(view)
	view.set_render_options("performance", 100)
	check(not view.viewport.use_occlusion_culling, "the city's own viewport is left to the headset tier")
	check_eq(camera.far, VrRenderProfile.far_plane(), "the headset's view distance stands")
	check_eq(camera.environment.fog_depth_end, VrRenderProfile.view_distance())
	view.set_render_options("high", 100)
	check_eq(camera.far, VrRenderProfile.far_plane())
	check(camera.environment.fog_enabled, "and its haze")
	VrRenderProfile.restore(eye, view)
	view.set_render_options("high", 100)
	check(not camera.environment.fog_enabled and camera.far >= 1000.0, "the screen's own tier returns afterwards")
	view.clear_exploration_camera()
	eye.free()
	camera.free()
	view.free()
