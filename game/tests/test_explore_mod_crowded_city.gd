# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## In a large city the ambient crowd fills the shared pedestrian budget
## (512). Mission packs must still be able to place their own walkers: the
## furthest ambient pedestrian makes way, and the total stays within budget.
extends "res://tests/exploration/explore_session_case.gd"

func _street() -> bool:
	var value := flat_city()
	for y in range(16,32): value.building.put(22,y,NetworkShapes.shape_id(NetworkShapes.Family.ROAD,5))
	for x in range(4,60): value.building.put(x,40,NetworkShapes.shape_id(NetworkShapes.Family.ROAD,10))
	return _setup(value)

func _service() -> ExploreModService:
	var service := ExploreModService.new()
	service.bind(session,[],ExploreModProgress.new())
	session.mod_service = service
	service.enter()
	return service

func _spawn(service: ExploreModService, kind: String, key: String, options: Dictionary) -> Dictionary:
	options = options.duplicate(true)
	options["key"] = key
	return service.api.apply({"owner":"mission","generation":service.generation,"request_id":1,"kind":"actor.spawn","args":{"kind":kind,"options":options}})

## Fill traffic with ambient pedestrians on the far street, up to the budget.
func _crowd(count: int) -> void:
	view.traffic.actors.clear()
	for i in count:
		var cell := Vector2i(4+i%56,40)
		view.traffic.actors.append({"id":100+i,"type":&"pedestrian","kind":&"pedestrian","domain":&"road","cell":cell,
			"previous":cell-Vector2i(1,0),"next":cell+Vector2i(1,0),"lane":0,"t":.5,"variant":i%16,"turns":0,"side":1.0,
			"speed":.08,"length":.1,"stopped":false})

func test_full_ambient_crowd_makes_way_for_a_mission_walker() -> void:
	if not _street() or not await _enter(Vector3(22.5,GROUND,26.5)): return
	session.set_physics_process(false)
	var service := _service()
	_crowd(CityTraffic3D.MAX_PEDESTRIANS)
	var player: Vector3 = session.pedestrian.global_position
	var furthest := -1
	var distance := -1.0
	for a: Dictionary in view.traffic.actors:
		var d := (Vector2(a.cell)+Vector2(.5,.5)).distance_squared_to(Vector2(player.x,player.z))
		if d >= distance:
			distance = d
			furthest = a.id
	var spawned := _spawn(service,"pedestrian","courier",{"near_player":true})
	check_eq(spawned.code,"ok","a mission walker is admitted although ambient pedestrians fill the budget")
	var people := 0
	var ids: Dictionary = {}
	for a: Dictionary in view.traffic.actors:
		if a.type == &"pedestrian": people += 1
		ids[a.id] = true
	check_eq(people,CityTraffic3D.MAX_PEDESTRIANS,"the shared pedestrian budget still holds")
	check(not ids.has(furthest),"the ambient pedestrian furthest from the player made way")
	# Scripted walkers are never displaced: with only scripted pedestrians
	# filling the budget a new one is refused as before.
	for a: Dictionary in view.traffic.actors: a["mod_owner"] = "other"
	check_eq(_spawn(service,"pedestrian","second",{"near_player":true}).code,"quota_exceeded","scripted actors keep their places")
	for a: Dictionary in view.traffic.actors: a.erase("mod_owner")
	view.traffic.actors.clear()
	service.leave("test")

func test_full_vehicle_budget_makes_way_for_a_mission_van() -> void:
	if not _street() or not await _enter(Vector3(22.5,GROUND,26.5)): return
	session.set_physics_process(false)
	var service := _service()
	view.traffic.actors.clear()
	for i in CityTraffic3D.MAX_VEHICLES:
		var cell := Vector2i(4+i%56,40)
		view.traffic.actors.append({"id":100+i,"type":&"road","kind":&"car","domain":&"road","cell":cell,
			"previous":cell-Vector2i(1,0),"next":cell+Vector2i(1,0),"lane":0,"t":float(i/56)/8.0,"variant":0,"turns":0,"side":1.0,
			"speed":1.0,"length":.3,"stopped":false})
	var spawned := _spawn(service,"van","delivery_car",{"enterable":true})
	check_eq(spawned.code,"ok","a mission van is admitted although ambient vehicles fill the budget")
	var vehicles := 0
	for a: Dictionary in view.traffic.actors:
		if a.type != &"pedestrian": vehicles += 1
	check_eq(vehicles,CityTraffic3D.MAX_VEHICLES,"the shared vehicle budget still holds")
	view.traffic.actors.clear()
	service.leave("test")

func test_a_refused_spawn_displaces_nobody() -> void:
	if not _street() or not await _enter(Vector3(22.5,GROUND,26.5)): return
	session.set_physics_process(false)
	var service := _service()
	_crowd(CityTraffic3D.MAX_PEDESTRIANS)
	var before := view.traffic.actors.size()
	check_eq(_spawn(service,"pedestrian","bad_variant",{"near_player":true,"variant":"bogus"}).code,"invalid_argument","an unknown variant is refused")
	check_eq(_spawn(service,"pedestrian","bad_variant_far",{"variant":99}).code,"invalid_argument","an out-of-range variant is refused")
	check_eq(_spawn(service,"pedestrian","off_graph",{"position":{"x":50.5,"y":GROUND,"z":10.5}}).code,"no_route","a position off the street graph is refused")
	check_eq(view.traffic.actors.size(),before,"refused spawns leave the ambient crowd as it was")
	view.traffic.actors.clear()
	service.leave("test")
