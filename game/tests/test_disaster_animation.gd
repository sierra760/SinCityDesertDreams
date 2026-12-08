# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Imported Blender timelines must really animate their independent instances.
extends "res://tests/exploration/async_test_case.gd"

const KINDS := [&"tornado", &"hurricane", &"monster", &"beam", &"riot", &"fire"]

func player_of(visual: Node) -> AnimationPlayer:
	var players := visual.find_children("*", "AnimationPlayer", true, false)
	return players[0] as AnimationPlayer if not players.is_empty() else null

func pose(visual: Node) -> Array:
	var values: Array = []
	for node: Node in visual.find_children("*", "", true, false):
		if node is Node3D: values.append((node as Node3D).transform)
		if node is Skeleton3D:
			for bone in (node as Skeleton3D).get_bone_count(): values.append((node as Skeleton3D).get_bone_pose(bone))
		if node is MeshInstance3D:
			for shape in (node as MeshInstance3D).get_blend_shape_count(): values.append((node as MeshInstance3D).get_blend_shape_value(shape))
			if (node as MeshInstance3D).material_override is ShaderMaterial:
				values.append(((node as MeshInstance3D).material_override as ShaderMaterial).get_shader_parameter(&"playback_seconds"))
	return values

func test_every_model_plays_an_imported_loop_with_visible_pose_changes() -> void:
	for kind: StringName in KINDS:
		var visual := CityDisasterVisual3D.new()
		visual.build(kind)
		root.add_child(visual)
		visual.set_process(false)
		var player := player_of(visual)
		check(player != null, "authored Blender animation imported: " + String(kind))
		if player != null:
			check(player.is_playing(), "timeline starts automatically")
			var animation := player.get_animation(player.current_animation)
			check(animation != null and animation.length >= 4, "substantial authored cycle")
			if animation != null: check_eq(animation.loop_mode, Animation.LOOP_LINEAR, "loop survives export/import")
			var before := pose(visual)
			visual._process(0.73)
			check_ne(pose(visual), before, "actual transform/bone/morph values change")
		visual.free()
	await process_frame

func test_creatures_have_independent_articulated_skeletons() -> void:
	for kind: StringName in [&"monster", &"riot"]:
		var visual := CityDisasterVisual3D.new()
		visual.build(kind)
		root.add_child(visual)
		visual.set_process(false)
		var skeletons := visual.find_children("*", "Skeleton3D", true, false)
		check(not skeletons.is_empty(), "creature has an imported skeleton")
		for skeleton: Skeleton3D in skeletons:
			check(skeleton.get_bone_count() >= (20 if kind == &"monster" else 70), "limbs and appendages have real joints")
			var before: Array[Transform3D] = []
			for bone in skeleton.get_bone_count(): before.append(skeleton.get_bone_pose(bone))
			visual._process(0.59)
			var changed := 0
			for bone in skeleton.get_bone_count():
				if not before[bone].is_equal_approx(skeleton.get_bone_pose(bone)): changed += 1
			check(changed >= 12, "many individual joints animate")
		visual.free()
	await process_frame

func test_weather_deforms_its_sculpted_meshes() -> void:
	for kind: StringName in [&"tornado", &"hurricane", &"beam"]:
		var visual := CityDisasterVisual3D.new()
		visual.build(kind)
		root.add_child(visual)
		visual.set_process(false)
		var before: Dictionary = {}
		for mesh: MeshInstance3D in visual.find_children("*", "MeshInstance3D", true, false):
			for shape in mesh.get_blend_shape_count(): before[[mesh, shape]] = mesh.get_blend_shape_value(shape)
		check(not before.is_empty(), "sculpted effect contains morph channels")
		visual._process(0.61)
		var changed := 0
		for key: Array in before:
			if not is_equal_approx(before[key], (key[0] as MeshInstance3D).get_blend_shape_value(key[1])): changed += 1
		check(changed > 0, "actual imported sculpt deformation advances")
		visual.free()
	await process_frame

func test_instances_share_assets_but_not_playback_or_owner_transforms() -> void:
	for kind: StringName in KINDS:
		var first := CityDisasterVisual3D.new()
		var second := CityDisasterVisual3D.new()
		first.build(kind); second.build(kind)
		root.add_child(first); root.add_child(second)
		first.set_process(false); second.set_process(false)
		first.position = Vector3(12, 3, 19); first.rotation.y = PI / 2
		var owner := first.transform
		var other_pose := pose(second)
		var a := player_of(first); var b := player_of(second)
		check(a != null and b != null, "two independent imported animation players")
		if a != null and b != null:
			check_eq(a.get_animation(a.current_animation), b.get_animation(b.current_animation), "animation resources are shared")
			first._process(0.83)
			check_eq(pose(second), other_pose, "advancing one instance never changes the other")
		check_eq(first.transform, owner, "animation cannot change city position or heading")
		first.free(); second.free()
	await process_frame

func test_animation_keeps_running_across_multiple_loop_boundaries() -> void:
	for kind: StringName in KINDS:
		var visual := CityDisasterVisual3D.new()
		visual.build(kind)
		root.add_child(visual)
		visual.set_process(false)
		var player := player_of(visual)
		check(player != null, "imported loop exists")
		if player != null:
			var animation := player.get_animation(player.current_animation)
			if animation != null:
				visual._process(animation.length * 2 + 0.47)
				check(player.is_playing(), "cycle does not stop at its end")
				check(absf(player.current_animation_position - 0.47) < 0.0001, "timeline wraps correctly")
		visual.free()
	await process_frame

func test_batched_disaster_days_do_not_teleport_moving_models() -> void:
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(flat_city())
	feedback.day_seconds = GameClock.SECONDS_PER_DAY[GameClock.Speed.FASTEST]
	for example: Array in [[&"tornado", 3], [&"beam", 4], [&"monster", 1], [&"plane", 8]]:
		var record := {"kind": example[0], "pos": Vector2(20, 40), "frame": 0, "source": &"disasters"}
		feedback.sync_records([record])
		var visual := feedback.disaster_visuals.get_child(0) as Node3D
		for batch in 4:
			var before := visual.position
			record.pos.x += example[1] * 3
			record.frame += 3
			feedback.sync_records([record])
			check_eq(visual.position, before, "%s stays in place when three days arrive together" % record.kind)
			feedback.advance_disasters(1.0 / 60.0)
			check_gt(visual.position.x, before.x, "%s moves on the next rendered frame" % record.kind)
		feedback.advance_disasters(feedback.day_seconds - 1.0 / 60.0)
		check_eq(visual.position.x, float(record.pos.x) + 0.5, "%s arrives at the newest tile" % record.kind)
		feedback.sync_records([])
	feedback.free()


func test_daily_tornado_turn_preserves_travel_and_authored_spin() -> void:
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(flat_city())
	feedback.day_seconds = 1.0
	var record := {"kind": &"tornado", "pos": Vector2(30, 40), "heading": 2, "frame": 0}
	feedback.sync_records([record])
	var tornado := feedback.disaster_visuals.get_child(0) as Node3D
	var original_facing := tornado.rotation.y
	record.pos = Vector2(33, 40)
	record.frame = 1
	feedback.sync_records([record])
	feedback.advance_disasters(0.5)
	var before := tornado.position
	record.pos = Vector2(36, 43)
	record.heading = 3
	record.frame = 2
	feedback.sync_records([record])
	feedback.advance_disasters(0.01)
	var step := tornado.position - before
	check(step.distance_to(Vector3(0.03, 0.0, 0.0)) < 0.002,
		"a new diagonal target starts in the current direction of travel, got %s" % step)
	feedback.advance_disasters(0.49)
	check_gt(tornado.position.z, before.z + 0.5, "the route bends toward the new tile")
	check_eq(tornado.rotation.y, original_facing, "a weather model's own spin is independent of its heading")
	feedback.advance_disasters(0.5)
	check_eq(tornado.position.z, 43.5)
	feedback.free()


func test_tornado_keeps_travelling_through_a_late_waypoint_and_turn() -> void:
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(flat_city())
	feedback.day_seconds = 0.56
	var record := {"kind": &"tornado", "pos": Vector2(30, 40), "frame": 0}
	feedback.sync_records([record])
	var tornado := feedback.disaster_visuals.get_child(0) as Node3D
	feedback.advance_disasters(0.68)
	record.pos = Vector2(33, 40)
	record.frame = 1
	feedback.sync_records([record])
	var shortest_step := INF
	for i in 45:
		var before := tornado.position
		feedback.advance_disasters(1.0 / 60.0)
		shortest_step = minf(shortest_step, tornado.position.x - before.x)
	check_gt(shortest_step, 0.02, "the funnel keeps moving between irregular updates")
	var late := tornado.position
	feedback.advance_disasters(1.0 / 60.0)
	var incoming := tornado.position - late
	var before_turn := tornado.position
	record.pos = Vector2(36, 43)
	record.frame = 2
	feedback.sync_records([record])
	check_eq(tornado.position, before_turn, "receiving a turn never moves the funnel instantly")
	feedback.advance_disasters(1.0 / 60.0)
	check((tornado.position - before_turn).distance_to(incoming) < 0.018, "the turn preserves the incoming velocity")
	var paused_at := tornado.position
	feedback.advance_disasters(0.0)
	check_eq(tornado.position, paused_at, "pausing holds the displayed position")
	for i in 120: feedback.advance_disasters(1.0 / 60.0)
	check_lt(tornado.position.distance_to(Vector3(36.5, tornado.position.y, 43.5)), 1.0,
		"a very late update cannot send the funnel more than one tile past its target")
	feedback.free()


func test_tornado_and_beam_follow_the_surface_between_daily_tiles() -> void:
	var city := flat_city()
	city.terrain_surface = TerrainSurface.new(4)
	for x in [32, 33]:
		for y in range(40, 43):
			city.terrain_surface.set_vertex(x, y, 6)
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(city)
	var records := [{"kind": &"tornado", "pos": Vector2(30, 40)}, {"kind": &"beam", "pos": Vector2(30, 41)}]
	feedback.sync_records(records)
	var base := (feedback.disaster_visuals.get_child(0) as Node3D).position.y
	for record: Dictionary in records:
		record.pos.x += 4
	feedback.sync_records(records)
	feedback.advance_disasters(feedback.day_seconds * 0.5)
	for visual: Node3D in feedback.disaster_visuals.get_children():
		check_gt(visual.position.y, base + CityGeometry3D.HEIGHT, "the visual follows the ridge between flat endpoints")
		check_eq(visual.position.x, 32.5)
	feedback.advance_disasters(0.0)
	check_eq((feedback.disaster_visuals.get_child(0) as Node3D).position.x, 32.5, "pausing holds an in-flight glide")
	feedback.advance_disasters(feedback.day_seconds * 0.5)
	check_eq((feedback.disaster_visuals.get_child(0) as Node3D).position.y, base, "the visual returns to the flat ground")
	feedback.free()


func test_live_fires_keep_their_animation_when_the_city_or_other_fires_change() -> void:
	var city := flat_city()
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(city)
	feedback.sync_records([{ "kind": &"fire", "pos": Vector2(30, 40), "source": &"disasters" }])
	var fire := feedback.markers.get_child(0) as CityDisasterVisual3D
	fire.set_process(false)
	var player := player_of(fire)
	check(player != null, "live fire has authored animation")
	if player != null:
		fire._process(0.81)
		var time := player.current_animation_position
		city.stamp_building(60, 60, Buildings.RES_1X1_FIRST)
		feedback.sync_records([{ "kind": &"fire", "pos": Vector2(30, 40), "source": &"disasters" },
			{ "kind": &"fire", "pos": Vector2(31, 40), "source": &"disasters" }])
		check_eq(feedback.markers.get_child(0), fire, "existing fire survives city edits and new outbreaks")
		check_eq(player.current_animation_position, time, "ongoing clip never restarts during feedback refresh")
		check_eq(feedback.marker_count(), 2)
		feedback.sync_records([])
		check_eq(feedback.marker_count(), 0, "ended fires disappear immediately")
	feedback.free()
	await process_frame

func test_live_disaster_art_follows_the_city_clock() -> void:
	var city := flat_city()
	city.stamp_building(30, 40, Buildings.RES_1X1_FIRST)
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(city)
	feedback.sync_records([{"kind": &"fire", "pos": Vector2(30, 40)},
		{"kind": &"fire", "pos": Vector2(31, 40)}, {"kind": &"tornado", "pos": Vector2(40, 44)}])
	var plumes: MultiMeshInstance3D = feedback.markers.find_children("*", "MultiMeshInstance3D", true, false)[0]
	var material := plumes.material_override as ShaderMaterial
	var ground := player_of(feedback.markers.get_child(1))
	var tornado := player_of(feedback.disaster_visuals.get_child(0))
	var ground_time := ground.current_animation_position
	var tornado_time := tornado.current_animation_position
	feedback.advance_disasters(0.0)
	await process_frame
	check_eq(ground.current_animation_position, ground_time, "ground fire holds while paused")
	check_eq(tornado.current_animation_position, tornado_time, "tornado spin holds while paused")
	feedback.day_seconds = 0.8
	feedback.advance_disasters(0.12)
	var slow: Variant = material.get_shader_parameter(&"playback_seconds")
	check(absf(ground.current_animation_position - ground_time - 0.12) < 0.0001, "ground fire advances at the Slow rate")
	check(absf(tornado.current_animation_position - tornado_time - 0.12) < 0.0001, "tornado advances at the Slow rate")
	check(absf(float(slow) - 0.12) < 0.0001, "building flames and smoke use the same clock")
	feedback.day_seconds = 0.32
	feedback.advance_disasters(0.12)
	check(absf(float(material.get_shader_parameter(&"playback_seconds")) - 0.42) < 0.0001,
		"Fastest advances the effect faster from its current phase")
	feedback.free()
	await process_frame

func test_fire_draw_cost_stays_bounded_for_city_wide_firestorms() -> void:
	var visual := CityDisasterVisual3D.new()
	visual.build(&"fire")
	root.add_child(visual)
	visual.set_process(false)
	var surfaces := 0
	var shapes := 0
	var meshes := visual.find_children("*", "MeshInstance3D", true, false)
	for mesh: MeshInstance3D in meshes:
		surfaces += mesh.mesh.get_surface_count()
		shapes += mesh.get_blend_shape_count()
	check(meshes.size() == 1, "firestorm must not instantiate dozens of separately drawn pieces per tile")
	check(surfaces == 1, "all fire palettes share one drawn surface")
	check(shapes == 0, "baked fire playback avoids per-instance Compatibility morph feedback")
	check(visual.find_children("*", "Skeleton3D", true, false).is_empty(), "baked fire playback avoids per-instance skeletal feedback")
	visual.free()
	await process_frame


func test_fire_atlas_preserves_authored_frames_and_material_playback() -> void:
	var material := CityDisasterVisual3D.fire_material()
	var positions := material.get_shader_parameter(&"motion_positions") as Texture2D
	var normals := material.get_shader_parameter(&"motion_normals") as Texture2D
	check(positions != null and normals != null, "shared Blender vertex animation textures are imported")
	if positions == null or normals == null: return
	var image := positions.get_image()
	var normal_image := normals.get_image()
	check_eq(image.get_size(), Vector2i(1024, 2405), "all 481 frames retain five vertex rows")
	check_eq(normal_image.get_size(), image.get_size(), "matching normal atlas")
	var provenance: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/desert-dreams-disasters/provenance.json"))
	var record: Dictionary = provenance.models.fire.vertex_animation
	for landmark: Dictionary in record.landmarks:
		var first := image.get_pixel(0, int(landmark.frame) * int(record.rows_per_frame))
		var expected: Array = landmark.vertex0_position
		check(Vector3(first.r, first.g, first.b).distance_to(Vector3(expected[0], expected[1], expected[2])) < 0.0001, "actual Godot import retains atlas orientation and signed positions")
		var normal := normal_image.get_pixel(0, int(landmark.frame) * int(record.rows_per_frame))
		var expected_normal: Array = landmark.vertex0_normal
		check(Vector3(normal.r, normal.g, normal.b).distance_to(Vector3(expected_normal[0], expected_normal[1], expected_normal[2])) < 0.0001, "actual Godot import retains authored normal vectors and their frame orientation")
		var last_index := int(record.vertex_count) - 1
		var last := image.get_pixel(last_index % 1024, int(landmark.frame) * 5 + last_index / 1024)
		var expected_last: Array = landmark.last_vertex_position
		check(Vector3(last.r, last.g, last.b).distance_to(Vector3(expected_last[0], expected_last[1], expected_last[2])) < 0.0001, "moving particle frame survives texture import")
	await process_frame


func test_matte_figure_materials_skip_the_specular_path_without_mutating_the_import() -> void:
	for kind: StringName in [&"monster", &"riot"]:
		var matte_name := "canyon_skin" if kind == &"monster" else "white"
		var first := CityDisasterVisual3D.new()
		var second := CityDisasterVisual3D.new()
		first.build(kind)
		second.build(kind)
		var meshes := first.find_children("*", "MeshInstance3D", true, false)
		var other_meshes := second.find_children("*", "MeshInstance3D", true, false)
		var found_matte := false
		for i in meshes.size():
			var mesh := meshes[i] as MeshInstance3D
			for surface in mesh.mesh.get_surface_count():
				var source := mesh.mesh.surface_get_material(surface) as BaseMaterial3D
				var active := mesh.get_active_material(surface) as BaseMaterial3D
				if source.resource_name != matte_name:
					check_eq(active, source, "other incident materials are unchanged")
					continue
				found_matte = true
				check_ne(active, source, "don't mutate the imported material")
				check_eq(active.specular_mode, BaseMaterial3D.SPECULAR_DISABLED, "no black Mobile highlights on matte cloth/skin")
				check_eq(active, (other_meshes[i] as MeshInstance3D).get_active_material(surface), "instances share the matte override")
		check(found_matte, "verified the actual matte surface on " + String(kind))
		first.free()
		second.free()
	await process_frame


func test_riot_placards_pick_distinct_images_at_each_new_incident() -> void:
	var expected := ["outrage.png", "i-protest.png", "shame-on-the-mayor.png", "angry-with-a-sign.png"]
	var seen := {}
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(flat_city())
	for tile in range(12, 24):
		feedback.sync_records([])
		feedback.sync_records([{"kind": &"riot", "pos": Vector2(tile, 30), "source": &"disasters"}])
		var riot := feedback.disaster_visuals.get_child(0) as CityDisasterVisual3D
		var placards := riot.find_children("PlacardFace_*", "MeshInstance3D", true, false)
		check_eq(placards.size(), 3, "each marching placard has a textured face")
		var chosen := {}
		for face: MeshInstance3D in placards:
			check(face.skin != null, "the placard face follows the marcher’s hand")
			var mat := face.get_active_material(0) as StandardMaterial3D
			check(mat != null and mat.albedo_texture != null, "the placard shows a raster slogan")
			if mat == null or mat.albedo_texture == null: continue
			var path := mat.albedo_texture.resource_path.get_file()
			check(path in expected, "one of the four approved slogans")
			chosen[path] = true
			seen[path] = true
		check_eq(chosen.size(), 3, "different slogans within one riot")
	check_eq(seen.size(), expected.size(), "all four images appear at different incidents")
	feedback.free()
	await process_frame
