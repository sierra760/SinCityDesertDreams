# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Incidents must remain distinct from ordinary traffic in the actual 3D path.
extends "res://tests/exploration/async_test_case.gd"

func test_crash_plane_uses_the_traffic_mesh_and_flies_to_the_impact_tile() -> void:
	var city := flat_city()
	var sim := make_simulation(city)
	var disasters := sim.get_system(&"disasters") as DisasterSystem
	disasters.load({"active": {"kind": "plane_crash", "x": 40, "y": 40, "remaining": 8, "wrecked": 0, "burned": 0},
		"entities": [{"kind": "plane", "x": 32, "y": 40, "tx": 40, "ty": 40, "frame": 2, "heading": 2}]})
	var source := CityEntityRecords.new()
	source.simulation = sim
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(city)
	feedback.day_seconds = GameClock.seconds_per_day(GameClock.Speed.FASTEST, true)
	feedback.sync_records(source.gather())
	var impacts: Array[int] = []
	feedback.plane_impacted.connect(func() -> void: impacts.append(1))
	var start := feedback.moving_incident_point()
	var surface := CityGeometry3D.surface_height(city, Vector2i(40, 40))
	check_gt(start.y, surface + 1.0, "the aircraft starts in the air")
	var aircraft: Node3D = feedback.disaster_visuals.get_child(0)
	var shared_mesh := CityTrafficCatalog.mesh_for(&"plane")
	check(aircraft.find_children("*", "MeshInstance3D", true, false).any(
		func(part: MeshInstance3D) -> bool: return part.mesh == shared_mesh), "the crash uses the regular traffic aircraft mesh and materials")
	check(aircraft.find_children("*", "AnimationPlayer", true, false).is_empty(), "the nose and bank are driven by the flight, with no repeating fall animation")
	feedback.advance_disasters(0.0)
	check_eq(feedback.moving_incident_point(), start, "pausing holds the crash approach")

	sim.advance_day()
	feedback.sync_records(source.gather())
	check_eq(feedback.moving_incident_point(), start, "a fast simulation step keeps the rendered plane for the final descent")
	feedback.advance_disasters(0.15)
	var approach := feedback.moving_incident_point()
	check(approach.x > start.x and approach.x < 40.5, "the plane visibly flies forward before impact")
	check(approach.y < start.y and approach.y > surface, "the plane descends in the air")
	check((-aircraft.basis.z).y < -0.05 and absf(aircraft.basis.x.y) > 0.03, "the plane banks and pitches nose-down")
	check(impacts.is_empty(), "impact sound waits for the visible aircraft to reach the site")
	feedback.advance_disasters(0.35)
	var impact := feedback.moving_incident_point()
	check(impact.distance_to(Vector3(40.5, surface, 40.5)) < 0.01, "the camera follows through contact with the simulated crash site")
	check_eq(impacts.size(), 1, "the visual impact triggers exactly once")
	var plume := aircraft.get_node_or_null("ImpactPlume") as CPUParticles3D
	check(plume != null and plume.emitting and plume.global_position.distance_to(impact) < 0.25, "the impact raises a plume from the crash site")
	feedback.advance_disasters(1.0)
	check_eq(feedback.moving_incident_point(), Vector3.INF, "the crash effect clears after impact")
	check_eq(impacts.size(), 1, "clearing the effect does not replay the impact")
	feedback.free()
	sim.free()
	await process_frame


func test_crash_started_and_finished_in_one_batch_can_still_be_seen() -> void:
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(flat_city())
	feedback.day_seconds = GameClock.SECONDS_PER_DAY[GameClock.Speed.FASTEST]
	feedback.begin_crash_plane(Vector2(0, 40), Vector2i(0, 40))
	feedback.sync_records([])
	var start := feedback.moving_incident_point()
	feedback.advance_disasters(1.0 / 60.0)
	var in_flight := feedback.moving_incident_point()
	check(in_flight.is_finite() and in_flight.x < start.x, "a crash on its entry tile still has a visible approach")
	feedback.bind_city(flat_city())
	check_eq(feedback.moving_incident_point(), Vector3.INF, "loading a different city removes the pending crash")
	feedback.free()
	await process_frame


func test_riots_are_published_and_disaster_planes_keep_their_owner() -> void:
	var city := flat_city()
	city.building.put(40, 40, Buildings.ROAD_FIRST)
	var sim := make_simulation(city)
	var disasters := sim.get_system(&"disasters") as DisasterSystem
	disasters.load({"active": {"kind": "riot", "x": 40, "y": 40, "remaining": 8}, "riots": {"40,40": 1}})
	var source := CityEntityRecords.new()
	source.simulation = sim
	var records := source.gather()
	var riots := records.filter(func(r: Dictionary) -> bool: return r.kind == &"riot")
	check_eq(riots.size(), 1, "live riot reaches the 3D renderer")
	if not riots.is_empty(): check_eq(riots[0].pos, Vector2(40, 40))
	disasters.load({"active": {"kind": "plane_crash", "x": 40, "y": 40, "remaining": 8},
		"entities": [{"kind": "plane", "x": 15, "y": 20, "frame": 1, "heading": 2}]})
	var planes := source.gather().filter(func(r: Dictionary) -> bool: return r.kind == &"plane")
	check_eq(planes.size(), 1)
	if not planes.is_empty():
		check_eq(planes[0].get("source", &""), &"disasters", "crash plane bypasses ordinary traffic filtering")
		check_eq(planes[0].get("crash_site"), Vector2i(40, 40), "a restored plane can use the active incident's target")
	sim._ctx.systems.clear()
	sim.systems.clear()
	sim.free()

func test_moving_disasters_have_owned_models_and_leave_no_generic_cars() -> void:
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(flat_city())
	var records: Array = []
	for kind: StringName in [&"tornado", &"monster", &"hurricane", &"beam", &"riot", &"plane"]:
		records.append({"kind": kind, "pos": Vector2(30 + records.size() * 4, 40), "source": &"disasters", "frame": 3})
	feedback.sync_records(records)
	var layer := feedback.get_node_or_null("Disasters") as Node3D
	check(layer != null, "dedicated incident geometry exists")
	check(feedback.traffic.multimesh == null, "hazards never turn into generic vehicle boxes")
	if layer != null:
		check_eq(layer.get_child_count(), 5, "live incidents draw without the legacy hurricane model")
		for visual: Node3D in layer.get_children():
			check(not visual.find_children("*", "MeshInstance3D", true, false).is_empty(), "incident has visible original geometry")
			check(visual.find_children("*", "CollisionObject3D", true, false).is_empty(), "presentation adds no physical obstacles")
		var first := layer.get_child(0)
		records[0].pos = Vector2(33, 41)
		feedback.sync_records(records)
		check_eq(layer.get_child(0), first, "moving incident reuses visual resources")
		check_eq((first as Node3D).position.x, 30.5, "a new daily position is reached by gliding, not a jump")
		feedback.advance_disasters(feedback.day_seconds * 0.5)
		check(absf((first as Node3D).position.x - 32.0) < 0.001, "halfway through the day it is halfway there")
		feedback.advance_disasters(feedback.day_seconds * 0.5)
		check_eq((first as Node3D).position.x, 33.5, "visual follows live position")
		feedback.sync_records([])
		check_eq(layer.get_child_count(), 0, "ended disasters disappear immediately")
	feedback.free()
	await process_frame

func test_incident_rendering_preserves_city_and_rng() -> void:
	var city := flat_city()
	var payload := SaveFormat.encode_city(city)
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(city)
	feedback.sync_records([{ "kind": &"monster", "pos": Vector2(30, 40), "source": &"disasters" },
		{ "kind": &"riot", "pos": Vector2(INF, 40), "source": &"disasters" }])
	check_eq(SaveFormat.encode_city(city), payload, "incident models are read-only")
	feedback.clear()
	var layer := feedback.get_node_or_null("Disasters")
	if layer != null: check_eq(layer.get_child_count(), 0, "city replacement clears old incidents")
	feedback.free()
	await process_frame

func test_plane_and_monster_face_their_clockwise_simulation_heading() -> void:
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(flat_city())
	for example: Array in [[2, Vector3.RIGHT], [6, Vector3.LEFT]]:
		feedback.sync_records([{"kind": &"plane", "pos": Vector2(30, 40), "source": &"disasters", "heading": example[0]},
			{"kind": &"monster", "pos": Vector2(34, 40), "source": &"disasters", "heading": example[0]}])
		feedback.advance_disasters(feedback.day_seconds * 20.0)
		for visual: Node3D in feedback.disaster_visuals.get_children():
			check((visual.basis * Vector3.FORWARD).is_equal_approx(example[1]), "directional incident faces its travel direction")
			(visual as CityDisasterVisual3D)._process(0.5)
			check((visual.basis * Vector3.FORWARD).is_equal_approx(example[1]), "art motion preserves simulation heading")
	feedback.free()
	await process_frame

func test_disaster_assets_are_imported_editable_model_exports() -> void:
	for kind: StringName in [&"tornado", &"monster", &"beam", &"riot", &"fire"]:
		var path := "res://assets/desert-dreams-disasters/%s.glb" % kind
		check(ResourceLoader.exists(path), "authored Blender export exists: " + String(kind))
		var visual := CityDisasterVisual3D.new()
		visual.build(kind)
		root.add_child(visual)
		check_eq(visual.get_meta("authored_model", ""), path, "actual visual uses the authored resource")
		var meshes := visual.find_children("*", "MeshInstance3D", true, false)
		check(not meshes.is_empty(), "model has rendered mesh parts")
		for part: MeshInstance3D in meshes:
			check(part.mesh.get_aabb().size.is_finite(), "mesh bounds are finite")
			for surface in part.mesh.get_surface_count():
				var arrays := part.mesh.surface_get_arrays(surface)
				var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
				var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
				var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
				check_eq(normals.size(), vertices.size(), "export has normals")
				check_eq(uv.size(), vertices.size(), "editable model retains UV mapping")
		check(visual.find_children("*", "CollisionObject3D", true, false).is_empty(), "incident art adds no obstacles")
		visual.free()
	await process_frame

func test_ground_fire_retains_authored_incident_marker() -> void:
	var city := flat_city()
	city.building.put(30, 40, Buildings.SMALL_PARK)
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(city)
	feedback.sync_records([{ "kind": &"fire", "pos": Vector2(30, 40), "source": &"disasters" }])
	check_eq(feedback.marker_count(), 1, "one flame marker per burning tile")
	var flame := feedback.markers.get_child(0) as Node3D
	check_eq(flame.get_meta("authored_model", ""), "res://assets/desert-dreams-disasters/fire.glb", "fire uses its Blender model")
	check(flame.position.y >= CityGeometry3D.surface_height(city, Vector2i(30, 40)), "flame starts on a supported surface")
	feedback.sync_records([])
	check_eq(feedback.marker_count(), 0, "extinguished flame disappears")
	feedback.free()
	await process_frame

func test_fire_visual_follows_current_building_and_demolition() -> void:
	var city := flat_city()
	city.stamp_building(30, 40, Buildings.RES_1X1_FIRST)
	var feedback := CityFeedback3D.new()
	feedback.catalog = CityModelCatalog.new()
	check_eq(feedback.catalog.load_manifest(CityModelCatalog.ROOT + "catalog.json"), OK)
	root.add_child(feedback)
	feedback.bind_city(city)
	var records := [{"kind": &"fire", "pos": Vector2(30, 40), "source": &"disasters"}]
	feedback.sync_records(records)
	var visual := feedback.markers.get_child(0) as Node3D
	var pockets := visual.find_children("*", "MultiMeshInstance3D", true, false)
	check_eq(pockets.size(), 1, "house fire batches its roof and wall flames")
	if not pockets.is_empty():
		check(pockets[0].multimesh.instance_count > 1, "a house has several small flame pockets")
		check(pockets[0].multimesh.custom_aabb.size.y < 1.75, "house flames stay at house scale")
	city.clear_footprint(30, 40)
	feedback.sync_records(records)
	check_eq((feedback.markers.get_child(0) as Node3D).position.y, CityGeometry3D.surface_height(city, Vector2i(30, 40)), "remaining fire moves to the cleared ground")
	check(feedback.markers.get_child(0).find_children("*", "MultiMeshInstance3D", true, false).is_empty(), "cleared ground loses the building flame pockets")
	feedback.free()
	await process_frame

func test_large_buildings_burn_across_their_width_and_height_once_per_lot() -> void:
	var city := flat_city()
	city.stamp_building(30, 40, Buildings.STADIUM)
	city.stamp_building(50, 40, Buildings.ARCOLOGY_COMSTOCK)
	var feedback := CityFeedback3D.new()
	feedback.catalog = CityModelCatalog.new()
	check_eq(feedback.catalog.load_manifest(CityModelCatalog.ROOT + "catalog.json"), OK)
	root.add_child(feedback)
	feedback.bind_city(city)
	var records := [{"kind": &"fire", "pos": Vector2(32, 41)}, {"kind": &"fire", "pos": Vector2(30, 40)},
		{"kind": &"fire", "pos": Vector2(52, 41)}]
	feedback.sync_records(records)
	check_eq(feedback.marker_count(), 2, "two burning tiles of the stadium share one building fire")
	var stadium := feedback.markers.get_child(0) as Node3D
	var stadium_pockets := stadium.find_children("*", "MultiMeshInstance3D", true, false)
	check_eq(stadium_pockets.size(), 1, "stadium uses one draw for distributed flames")
	if not stadium_pockets.is_empty():
		var sites := feedback.catalog.fire_sites(Buildings.STADIUM, float(feedback.catalog.entries[Buildings.STADIUM].height))
		check_eq(stadium_pockets[0].multimesh.instance_count, sites.size(), "the batch draws each stadium contact point")
		var bounds := _site_bounds(sites)
		check(bounds.size.x > 2.0 and bounds.size.z > 2.0, "flames reach across the wide stadium")
	var tower := feedback.markers.get_child(feedback.marker_count() - 1) as Node3D
	var tower_pockets := tower.find_children("*", "MultiMeshInstance3D", true, false)
	check_eq(tower_pockets.size(), 1, "arcology uses one draw for distributed flames")
	if not tower_pockets.is_empty():
		var sites := feedback.catalog.fire_sites(Buildings.ARCOLOGY_COMSTOCK, float(feedback.catalog.entries[Buildings.ARCOLOGY_COMSTOCK].height))
		check_eq(tower_pockets[0].multimesh.instance_count, sites.size(), "the batch draws each arcology contact point")
		var bounds := _site_bounds(sites)
		check(bounds.position.y < 2.0 and bounds.end.y > 4.5, "flames reach both the lower walls and the upper arcology")
	feedback.sync_records([records[1], records[2]])
	check_eq(feedback.markers.get_child(0), stadium, "remaining fire on any footprint tile keeps its playback")
	feedback.free()
	await process_frame

func _site_bounds(sites: PackedVector3Array) -> AABB:
	var bounds := AABB(sites[0], Vector3.ZERO)
	for site: Vector3 in sites:
		bounds = bounds.expand(site)
	return bounds

func test_fire_uses_the_entire_sloped_building_foundation() -> void:
	var city := flat_city()
	city.terrain_surface = TerrainSurface.new(4)
	city.stamp_building(30, 40, Buildings.RES_2X2_FIRST)
	city.terrain_surface.set_vertex(32, 42, 6)
	var feedback := CityFeedback3D.new()
	feedback.catalog = CityModelCatalog.new()
	check_eq(feedback.catalog.load_manifest(CityModelCatalog.ROOT + "catalog.json"), OK)
	root.add_child(feedback)
	feedback.bind_city(city)
	feedback.sync_records([{"kind": &"fire", "pos": Vector2(31, 40), "source": &"disasters"}])
	var foundation := 6 * CityGeometry3D.HEIGHT
	check(absf((feedback.markers.get_child(0) as Node3D).position.y - foundation) < 0.000001, "fire on a non-anchor tile follows the whole rendered lot")
	feedback.free()
	await process_frame

func test_fire_updates_after_corner_only_and_encoded_terrain_edits() -> void:
	var city := flat_city()
	city.terrain_surface = TerrainSurface.new(4)
	city.stamp_building(30, 40, Buildings.RES_1X1_FIRST)
	var feedback := CityFeedback3D.new()
	feedback.catalog = CityModelCatalog.new()
	check_eq(feedback.catalog.load_manifest(CityModelCatalog.ROOT + "catalog.json"), OK)
	root.add_child(feedback)
	feedback.bind_city(city)
	var records := [{"kind": &"fire", "pos": Vector2(30, 40), "source": &"disasters"}]
	feedback.sync_records(records)
	var altitude_before := city.altitude.data.duplicate()
	city.terrain_surface.set_vertex(30, 40, 5)
	city.terrain_surface.set_vertex(30, 41, 5)
	feedback.sync_records(records)
	check_eq(city.altitude.data, altitude_before, "corner edit retains tile minimum bytes")
	var foundation := 5 * CityGeometry3D.HEIGHT
	check(absf((feedback.markers.get_child(0) as Node3D).position.y - foundation) < 0.000001, "corner-only edit raises the flame with the rigid foundation")
	city.terrain_surface = null
	feedback.sync_records(records)
	var before := (feedback.markers.get_child(0) as Node3D).position.y
	# Raised cap changes visible corners without modifying altitude words.
	for y in range(39, 42):
		for x in range(29, 32): city.terrain.put(x, y, Terrain.PLATEAU)
	feedback.sync_records(records)
	check((feedback.markers.get_child(0) as Node3D).position.y > before, "encoded terrain edit refreshes the flame")
	feedback.free()
	await process_frame

func test_imported_flames_retain_the_authored_emission_palette() -> void:
	var visual := CityDisasterVisual3D.new()
	visual.build(&"fire")
	var strengths: Dictionary = {}
	for part: MeshInstance3D in visual.find_children("*", "MeshInstance3D", true, false):
		check_eq((part.material_override as ShaderMaterial).shader, CityDisasterVisual3D.fire_material().shader, "shared authored fire shader with independent playback time")
		for surface in part.mesh.get_surface_count():
			var arrays := part.mesh.surface_get_arrays(surface)
			var properties: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
			check(not properties.is_empty(), "export carries each vertex's emission and roughness")
			for value: Vector2 in properties:
				strengths[roundi(value.x * 1000)] = true
				check(value.y >= 0.0 and value.y <= 1.0, "authored roughness remains valid")
	for strength in [0, 150, 300, 600, 1200]:
		check(strengths.has(strength), "matte smoke and four distinct warm emission strengths survive batching")
	for name: StringName in [&"core_emission", &"amber_emission", &"orange_emission", &"coal_emission"]:
		var color: Vector3 = CityDisasterVisual3D.fire_material().get_shader_parameter(name)
		check(color.x > color.z + 0.1, "actual shader palette retains warm emission")
	visual.free()


func test_moving_incidents_turn_gradually_and_the_giant_walks_with_the_ground() -> void:
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(flat_city())
	feedback.day_seconds = 1.0
	feedback.sync_records([{"kind": &"monster", "pos": Vector2(30, 40), "source": &"disasters", "heading": 0}])
	var giant := feedback.disaster_visuals.get_child(0) as CityDisasterVisual3D
	var player := giant.find_children("*", "AnimationPlayer", true, false)[0] as AnimationPlayer
	feedback.sync_records([{"kind": &"monster", "pos": Vector2(31, 39), "source": &"disasters", "heading": 1}])
	feedback.advance_disasters(0.1)
	var yaw := giant.rotation.y
	check(yaw < 0.0 and yaw > -PI / 4.0, "an eighth-turn is eased into, not snapped: %f" % yaw)
	var before := player.current_animation_position
	feedback.advance_disasters(0.0)
	check_eq(player.current_animation_position, before, "a paused city holds Tsawhawbitts mid-stride")
	for i in 20: feedback.advance_disasters(0.04)
	check_ne(player.current_animation_position, before, "walking over the ground advances the stride")
	check(feedback.moving_incident_point().is_finite(), "the camera can find the moving giant")
	feedback.advance_disasters(0.5)
	var walked := player.current_animation_position
	feedback.advance_disasters(0.5)
	check(absf(player.current_animation_position - walked) < 0.01, "standing at the day's tile, the stride settles instead of running on")
	feedback.sync_records([{"kind": &"monster", "pos": Vector2(90, 90), "source": &"disasters", "heading": 1}])
	check_eq(giant.position.x, 90.5, "a jump across the map (a load) cuts rather than glides")
	feedback.sync_records([])
	check(not feedback.moving_incident_point().is_finite(), "nothing to follow once it is gone")
	feedback.free()
	await process_frame
