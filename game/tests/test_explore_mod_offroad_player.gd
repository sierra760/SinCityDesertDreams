# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A player who starts Explore at the Mayor's House stands on its motor
## court, off the road graph. Implicit "near the player" requests (pedestrian
## spawns and landmark searches without `from`) start at the nearest street
## within three tiles instead of failing, so mission packs can set up there.
extends "res://tests/exploration/explore_session_case.gd"

func _street() -> bool:
	var value := flat_city()
	for y in range(12,32): value.building.put(22,y,NetworkShapes.shape_id(NetworkShapes.Family.ROAD,5))
	return _setup(value)

func _queries() -> ExploreWorldQueries:
	var queries := ExploreWorldQueries.new()
	queries.bind(view.traffic.graph,session.traversal)
	return queries

func _landmark(queries: ExploreWorldQueries, options: Dictionary = {}) -> Dictionary:
	queries.request("test","world.find_landmark",{"kind":"road_destination","options":options})
	for i in 64:
		var results := queries.step()
		if not results.is_empty(): return results[0]
	return {}

func _player_at(queries: ExploreWorldQueries, at: Vector3) -> void:
	queries.player = ExploreWorldQueries.copied_point(at,view.traffic.graph.revision)

func test_off_road_player_anchors_to_the_nearest_street() -> void:
	if not _street() or not await _enter(Vector3(22.5,GROUND,20.5)): return
	session.set_physics_process(false)
	var queries := _queries()
	# On the road the copied player point is used exactly.
	var on_road := Vector3(22.5,queries.route_point(Vector2i(22,20),&"pedestrian",&"road").y,20.9)
	_player_at(queries,on_road)
	check_eq(queries.player_anchor(),queries.player,"a player on the road anchors to their own point")
	# Two tiles east of the street, on open ground.
	_player_at(queries,Vector3(24.5,GROUND,20.5))
	var anchor := ExploreWorldQueries.point(queries.player_anchor())
	check_eq(Vector2i(floori(anchor.x),floori(anchor.z)),Vector2i(22,20),"the nearest street cell is the anchor")
	check(absf(anchor.y-queries.route_point(Vector2i(22,20),&"pedestrian",&"road").y) < .0001,"the anchor stands at that cell's route point")
	var found := _landmark(queries)
	check_eq(found.get("code",""),"ok","a landmark search without from starts at the nearest street")
	# An explicit from keeps its exact contract.
	var explicit := _landmark(queries,{"from":queries.player})
	check_eq(explicit.get("code",""),"no_route","an explicit off-road origin still fails")
	# Beyond three tiles nothing is substituted.
	_player_at(queries,Vector3(27.5,GROUND,20.5))
	check_eq(queries.player_anchor(),queries.player,"no street within three tiles keeps the player point")
	check_eq(_landmark(queries).get("code",""),"no_route","and the search fails as before")

func test_off_road_player_still_gets_a_nearby_mission_walker() -> void:
	if not _street() or not await _enter(Vector3(22.5,GROUND,20.5)): return
	session.set_physics_process(false)
	var service := ExploreModService.new()
	service.bind(session,[],ExploreModProgress.new())
	session.mod_service = service
	service.enter()
	session.pedestrian.place(Transform3D(Basis.IDENTITY,Vector3(24.5,GROUND+.002,20.5)))
	service.step(.1,false)
	var spawned := service.api.apply({"owner":"mission","generation":service.generation,"request_id":1,"kind":"actor.spawn","args":{"kind":"pedestrian","options":{"key":"host","near_player":true}}})
	check_eq(spawned.code,"ok","a near_player walker is admitted on the nearest street")
	if spawned.code == "ok":
		var at := ExploreWorldQueries.point(spawned.data.position)
		check_eq(floori(at.x),22,"the walker stands on the street, not on the open ground")
	service.leave("test")

## A pack that starts a search from an actor it spawned (Silver State
## Express starts every job at Hank's own pose) must be able to do so on a
## sloped street, where that pose sits on the road surface but well above
## the cell's canonical route point.
func test_admitted_pose_on_a_slope_starts_a_search() -> void:
	var value := flat_city()
	value.terrain_surface = TerrainSurface.new(4)
	for x in [22,23]: value.terrain_surface.set_vertex(x,19,5)
	for y in range(12,32): value.building.put(22,y,NetworkShapes.shape_id(NetworkShapes.Family.ROAD,5))
	if not _setup(value) or not await _enter(): return
	session.set_physics_process(false)
	var service := ExploreModService.new()
	service.bind(session,[],ExploreModProgress.new())
	session.mod_service = service
	service.enter()
	var anchor := ExploreWorldQueries.copied_point(service.queries.route_point(Vector2i(22,20),&"pedestrian",&"road"),view.traffic.graph.revision)
	service.api.apply({"owner":"one","generation":service.generation,"request_id":1,"kind":"actor.spawn","args":{"kind":"pedestrian","options":{"key":"anchor","position":anchor}}})
	var spawned := service.api.apply({"owner":"two","generation":service.generation,"request_id":2,"kind":"actor.spawn","args":{"kind":"pedestrian","options":{"key":"host","position":anchor,"near_player":true}}})
	check_eq(spawned.code,"ok","a walker is admitted on the slope")
	if spawned.code != "ok": return
	var at := ExploreWorldQueries.point(spawned.data.position)
	var cell := Vector2i(floori(at.x),floori(at.z))
	check(absf(service.queries.route_point(cell,&"pedestrian",&"road").y-at.y) >= .15,"the fixture's admitted pose is far from the canonical route height")
	service.queries.request("test","world.find_landmark",{"kind":"road_destination","options":{"from":spawned.data.position}})
	var found: Dictionary = {}
	for i in 64:
		var results := service.queries.step()
		if not results.is_empty():
			found = results[0]
			break
	check_eq(found.get("code",""),"ok","a search starts at the admitted sloped pose")
	service.leave("test")
