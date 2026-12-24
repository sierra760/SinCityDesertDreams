# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends "res://tests/exploration/async_test_case.gd"
const Fixtures := preload("res://tests/test_explore_transit_network.gd")
const Service := preload("res://scripts/exploration/transit/explore_transit_service.gd")

class SnapshotView extends CityView3D:
	var snapshot_chunks: Array[Dictionary] = []
	var snapshot_networks: Dictionary = {}
	func traversal_snapshot() -> Dictionary:
		return {"chunks":snapshot_chunks,"networks":snapshot_networks,"revision":_geometry_revision,"city":city}

var view: SnapshotView
var traversal: CityTraversalWorld3D
var walker: ExplorePedestrian
var service: ExploreTransitService

func test_boarding_guidance_disappears_after_walking_away_and_returns_near_platform() -> void:
	await _setup()
	check(_wait_boarding())
	var station := service.network.station_for_route(service.route_data,0)
	for state_name: String in ["opening","boarding","closing","departing","approaching","braking"]:
		service.state = state_name
		walker.global_position = station.platform+Vector3.UP*.002
		check(not String(service.status().message).is_empty(),"near platform guidance for "+state_name)
		walker.global_position = station.platform+Vector3(2,.002,2)
		var status := service.status()
		check_eq(status.message,"","walking away hides "+state_name+" reminder")
		walker.global_position = station.platform+Vector3(.5,.002,0)
		check(not String(service.status().message).is_empty(),"approaching platform restores "+state_name+" guidance")
	walker.global_position = station.platform+Vector3(1.1,.002,0)
	check_eq(service.status().message,"","service preparation radius does not become the reminder radius")
	walker.global_position = station.platform+Vector3(0,1,0)
	check_eq(service.status().message,"","passing above a platform is not approaching boarding")
	walker.visible = false
	check_eq(service.status().message,"","inactive walker cannot show train reminders to a driver")

func test_subway_guidance_stays_at_entrance_lift_platform_and_in_train() -> void:
	await _setup(true)
	check(_wait_boarding())
	var station := service.network.station_for_route(service.route_data,0)
	for point: Vector3 in service.world.access_waypoints(station):
		walker.global_position = point
		check(not String(service.status().message).is_empty(),"station access retains guidance at "+str(point))
	var lift: Node3D = service.world.elevators[0]
	lift.cabin.position.y = (float(lift.heights[0])+float(lift.heights[1]))*.5
	walker.global_position = lift.cabin.global_position+Vector3.UP*.002
	check(not String(service.status().message).is_empty(),"guidance remains inside the lift between street and platform")
	walker.global_position = station.platform+Vector3(2,.002,2)
	check_eq(service.status().message,"","underground location alone is not a station")
	walker.global_position = service.train.global_transform*Vector3(0,.027,0)
	check(service.status().passenger,"actual rider retains transit status")
	check(not String(service.status().message).is_empty(),"passenger still receives door guidance")

func test_platform_guidance_tracks_doors_and_the_actual_next_departure() -> void:
	await _setup()
	check(_wait_boarding())
	var origin := service.network.stations[0]
	var destination := service.network.stations[1]
	var status := service.status()
	check_eq(status.get("current_stop"),origin.name,"stopped train reports its current platform")
	check_eq(status.next_stop,destination.name,"next means the next departure, not the platform beneath the train")
	check_eq(status.destination,destination.name,"terminus reversal is reflected before departure")
	for i: int in 81: service.step(.1,walker)
	check_eq(service.state,"closing")
	check(service.status().message.contains("closing"),"platform tells users not to board closing doors")
	check(not service.status().message.contains("open doorway"),"old boarding invitation cannot survive door closure")
	for i: int in 20: service.step(.1,walker)
	check(service.status().message.contains("depart"),"platform reports the departing train")

func test_internal_route_changes_reject_an_occupied_train_or_lift() -> void:
	await _setup(true)
	check(_wait_boarding())
	check(service.choose_destination(0,1),"the train is empty and the route is valid")
	walker.global_position=service.train.global_transform*Vector3(0,.027,0)
	check(not service.choose_destination(0,1),"occupied train rejects a route change")
	check_eq(service.status().get("transit_kind"),"subway")
	var lift: Node3D=service.world.elevators[0]
	walker.global_position=lift.cabin.global_position+Vector3.UP*.002
	check(not service.choose_destination(0,1),"rejected lift choice is not queued silently")

func _setup(subway: bool = false, supplied: City = null) -> void:
	var city := supplied if supplied != null else Fixtures.subway_city() if subway else Fixtures.rail_city()
	view = SnapshotView.new()
	root.add_child(view)
	view.bind_city(city)
	view._geometry_revision = 1
	view.networks.rebuild(city)
	view.snapshot_chunks = [CityGeometry3D.build_chunk(city,Rect2i(16,16,24,16))]
	view.snapshot_networks = view.networks.physical_data()
	traversal = CityTraversalWorld3D.new()
	view.world.add_child(traversal)
	traversal.rebuild(city,view.snapshot_chunks,view.snapshot_networks,1)
	walker = ExplorePedestrian.new()
	view.world.add_child(walker)
	walker.bind(traversal)
	service = Service.new()
	view.world.add_child(service)
	service.bind(view,traversal,walker)
	var station: Dictionary = service.network.stations[0]
	walker.global_position = Vector3(station.anchor.x+.5,station.surface+.002,station.anchor.y+.5)
	service.step(.016,walker)
	await physics_frame
	await physics_frame

func after_each() -> void:
	if is_instance_valid(service): service.clear()
	if is_instance_valid(view): view.free()
	view = null
	service = null
	walker = null
	traversal = null
	await physics_frame

func _wait_boarding() -> bool:
	for i: int in 180:
		service.step(.1,walker)
		if service.state == "boarding": return true
	return false

func test_service_approach_doors_dwell_and_obstruction() -> void:
	await _setup()
	check_eq(service.state,"approaching")
	check(_wait_boarding(),"automatic arrival bounded to 18 active seconds")
	check_eq(service.speed,0.0)
	check_eq(service.train.door_fraction,1.0)
	var pose := service.train.global_transform
	for i: int in 79: service.step(.1,walker)
	check_eq(service.state,"boarding","eight seconds fully open")
	check_eq(service.train.global_transform,pose)
	walker.global_position = service.train.global_transform*Vector3(service.train.door_side*.12,.027,0)
	for i: int in 30: service.step(.1,walker)
	check_eq(service.state,"boarding","doorway obstruction holds stop indefinitely")
	walker.global_position += service.train.global_basis.x*service.train.door_side*.2
	service.step(.1,walker)
	check_eq(service.state,"closing")
	walker.global_position = service.train.global_transform*Vector3(service.train.door_side*.12,.027,0)
	service.step(.1,walker)
	check_eq(service.state,"opening","obstruction reopens closing doors")

func test_stopped_train_waits_for_a_walker_still_on_the_way() -> void:
	await _setup()
	var station := service.network.station_for_route(service.route_data,int(service.route_data.stops[0].station))
	# Near enough for the service to be prepared, too far to have reached the platform.
	walker.global_position = station.platform+Vector3(0,.002,2.4)
	check_eq(service._nearest_station(walker.global_position),int(service.route_data.stops[0].station),"this is the walker's station")
	check(_wait_boarding())
	for i: int in 300: service.step(.1,walker)
	check_eq(service.state,"boarding","the train keeps its doors open for a walker on the way")
	check_eq(service.stop_index,0)
	walker.global_position = station.platform+Vector3(0,.002,.3)
	for i: int in 79: service.step(.1,walker)
	check_eq(service.state,"boarding","a full dwell starts once the walker reaches the platform")
	for i: int in 3: service.step(.1,walker)
	check_eq(service.state,"closing","the train then leaves on time")

func test_subway_train_gives_its_full_dwell_after_the_lift_and_the_walk() -> void:
	await _setup(true)
	walker.transit_support = service
	var station := service.network.station_for_route(service.route_data,0)
	var points := service.world.access_waypoints(station)
	walker.global_position = points[0]
	check(_wait_boarding(),"the train stands at the walker's station")
	var arrived := -1
	var timer_on_arrival := 0.0
	var timer_in_lift := 0.0
	for destination: Vector3 in points:
		if absf(destination.y-walker.global_position.y)>.10 and service.world.in_elevator(walker.global_position):
			check(service.interact_elevator(),"the lift goes down")
		for i: int in 1200:
			var delta := Vector2(destination.x-walker.global_position.x,destination.z-walker.global_position.z)
			if delta.length()<.008 and absf(destination.y-walker.global_position.y)<.025: break
			if service.world.elevator_prompt(walker.global_position)=="F to call elevator": service.interact_elevator()
			service.step(1.0/60.0,walker)
			if service.world.in_elevator(walker.global_position): timer_in_lift = maxf(timer_in_lift,service._timer)
			if arrived<0 and service._on_platform(walker.global_position,station):
				arrived = i
				timer_on_arrival = service._timer
			var frame := ExploreInputFrame.idle()
			frame.move = delta.normalized()*clampf(delta.length()/.03,0,1.0) if delta.length()>.008 else Vector2.ZERO
			walker.step(frame,0,1.0/60.0)
			await physics_frame
	check_eq(timer_in_lift,0.0,"no countdown inside the lift")
	check(arrived>=0,"the walk ends on the platform")
	check_lt(timer_on_arrival,.05,"the eight seconds start on the platform")
	check_eq(service.state,"boarding","an ordinary walk catches the waiting train")

func test_waiting_train_leaves_after_a_bounded_hold_or_when_the_walker_goes() -> void:
	await _setup()
	var station := service.network.station_for_route(service.route_data,int(service.route_data.stops[0].station))
	walker.global_position = station.platform+Vector3(0,.002,2.4)
	check(_wait_boarding())
	for i: int in int((Service.HOLD_LIMIT+ExploreTransitTrain.DWELL)*10.0)+5: service.step(.1,walker)
	check(service.state != "boarding","the hold is bounded")
	await after_each()
	await _setup()
	station = service.network.station_for_route(service.route_data,int(service.route_data.stops[0].station))
	walker.global_position = station.platform+Vector3(0,.002,2.4)
	check(_wait_boarding())
	for i: int in 100: service.step(.1,walker)
	check_eq(service.state,"boarding")
	# Walking right away from every station releases the train.
	walker.global_position = station.platform+Vector3(0,.002,9)
	check_eq(service._nearest_station(walker.global_position),-1)
	for i: int in 82: service.step(.1,walker)
	check_eq(service.state,"closing","a walker who leaves no longer holds the train")

func test_platform_guidance_says_where_an_absent_train_is() -> void:
	await _setup()
	check(_wait_boarding())
	var first := int(service.route_data.stops[0].station)
	var origin := service.network.station_for_route(service.route_data,first)
	walker.global_position = origin.platform+Vector3(0,.002,.3)
	for i: int in 110: service.step(.1,walker)
	check_eq(service.state,"departing")
	check_eq(service.stop_index,1)
	var bound := service.network.station_for_route(service.route_data,int(service.route_data.stops[1].station))
	var message := String(service.status().message)
	check(message.contains(String(bound.name)),"the platform says where the train went: "+message)
	check(message.contains("Next train here in about"),"and when the next one is due: "+message)
	check(not message.contains("approaching"),message)
	var estimate := service._seconds_until(0)
	# Ride the clock until the train stands at the far stop.
	var steps := 0
	while not (service.state == "boarding" and service.stop_index != 0) and steps < 6000:
		service.step(.1,walker)
		steps += 1
	check(service.state == "boarding" and service.stop_index != 0,"the train reaches the far stop")
	message = String(service.status().message)
	check(not message.contains("open doorway"),"no boarding invitation for a train standing elsewhere: "+message)
	check(message.contains("The train is at "),message)
	check(message.contains("Next train here in about"),message)
	# And until it is back with its doors open here.
	var back := 0
	while not (service.state == "boarding" and service.stop_index == 0) and back < 12000:
		service.step(.1,walker)
		back += 1
		if service.stop_index == 0 and service.state in ["departing","braking"] and service._seconds_until(0) < 5.0:
			check(String(service.status().message).contains("approaching"),"the returning train is announced as it arrives")
	check(service.state == "boarding" and service.stop_index == 0,"the train comes back")
	check_lt(absf(float(steps+back)*.1-estimate),maxf(8.0,estimate*.15),"the announced wait matches the real one")
	check(String(service.status().message).contains("open doorway"),"boarding is invited once the train is really here")

func test_pause_network_edit_and_city_immutability() -> void:
	await _setup()
	var bytes := SaveFormat.encode_city(view.city)
	check(_wait_boarding())
	var before := service.train.global_transform
	service.set_suspended(true)
	for i: int in 30: service.step(.1,walker)
	check_eq(service.train.global_transform,before)
	check_eq(service.state,"boarding")
	service.set_suspended(false)
	check_eq(SaveFormat.encode_city(view.city),bytes)
	view.city.building.put(25,20,Buildings.NONE)
	view._geometry_revision += 1
	service.step(.016,walker)
	check_eq(service.state,"idle","changed route retires before another movement")
	check(service.network.destinations(0).is_empty())

func test_subway_support_and_cabin_are_explicit_and_bounded() -> void:
	await _setup(true)
	check(_wait_boarding())
	var station: Dictionary = service.network.stations[0]
	check(service.contains(station.platform+Vector3.UP*.002))
	check(not service.contains(Vector3(5,-5,5)),"below-world position is not a tunnel")
	var inside := service.train.global_transform*Vector3(0,.027,0)
	var support := service.support_for(inside)
	check_eq(support.get("frame"),service.train,"only cabin has moving support")
	check(not service.support_for(station.platform).has("frame"))
	check_eq(service.status().station_id,0)
	check(not service.status().message.contains("F to"),"boarding has no key")

func test_walk_through_open_door_and_carry_without_drift() -> void:
	await _setup()
	check(_wait_boarding())
	walker.transit_support = service
	var station: Dictionary = service.network.stations[0]
	walker.global_position = station.platform+Vector3.UP*.002
	await physics_frame
	var local_move := -Vector3(station.normal)
	var frame := ExploreInputFrame.idle()
	frame.move = Vector2(local_move.x,local_move.z)
	var boarded := false
	for i: int in 180:
		service.step(1.0/60.0,walker)
		walker.step(frame,0,1.0/60.0)
		await physics_frame
		if service.train.contains(walker.global_position):
			boarded = true
			break
	check(boarded,"actual walking crosses the open doorway without F/E")
	if not boarded:
		print("BOARDING_STATE ",walker.global_position," platform ",station.platform," train ",service.train.global_transform)
		return
	# Walk farther inside before doors close, then coast to zero relative speed.
	for i: int in 35:
		service.step(1.0/60.0,walker)
		walker.step(frame,0,1.0/60.0)
		await physics_frame
	for i: int in 20:
		service.step(1.0/60.0,walker)
		walker.step(ExploreInputFrame.idle(),0,1.0/60.0)
		await physics_frame
	var inside: Vector3 = service.train.global_transform.affine_inverse()*walker.global_position
	var moved := false
	for i: int in 650:
		service.step(1.0/60.0,walker)
		walker.step(ExploreInputFrame.idle(),0,1.0/60.0)
		await physics_frame
		if service.speed>.1: moved = true
	var after: Vector3 = service.train.global_transform.affine_inverse()*walker.global_position
	check(moved,"service departed with passenger")
	check_lt(Vector2(after.x-inside.x,after.z-inside.z).length(),.002,"carriage motion applied exactly once; stationary rider has no drift")
	check(service.train.contains(walker.global_position),"passenger retained in cabin")
	frame = ExploreInputFrame.idle()
	frame.move = Vector2(0,-1)
	for i: int in 50:
		service.step(1.0/60.0,walker)
		walker.step(frame,service.train.global_rotation.y,1.0/60.0)
		await physics_frame
	var walking: Vector3 = service.train.global_transform.affine_inverse()*walker.global_position
	check_lt(walking.z,after.z-.04,"passenger can walk along the cabin while train moves")
	check(service.train.contains(walker.global_position),"walking rider stays inside moving carriage")

func test_closed_door_is_physical_and_platform_side_only() -> void:
	await _setup()
	check(_wait_boarding())
	await physics_frame
	var train := service.train
	var inside := train.global_transform*Vector3(0,.027,0)
	var pose := Transform3D(Basis.IDENTITY,inside)
	var side := float(train.door_side)
	check(walker.test_move(pose,train.global_basis.x*(-side*.22)),"far door stays physically shut")
	train.set_doors(0,service.network.stations[0].normal)
	await physics_frame
	check(walker.test_move(pose,train.global_basis.x*(side*.22)),"closed platform door blocks walking")
	train.set_doors(1,service.network.stations[0].normal)
	await physics_frame
	check(not walker.test_move(pose,train.global_basis.x*(side*.20)),"open doorway permits actual capsule motion")

func test_subway_elevator_walks_down_and_back_to_surface() -> void:
	await _setup(true)
	walker.transit_support = service
	var station: Dictionary = service.network.stations[0]
	station = service.network.station_for_route(service.route_data,0)
	var points := service.world.access_waypoints(station)
	walker.global_position = points[0]
	var recoveries: Array = []
	walker.recovery_requested.connect(func(reason): recoveries.append(reason))
	for journey: int in 2:
		for destination: Vector3 in points:
			if absf(destination.y-walker.global_position.y)>.10 and Vector2(destination.x-walker.global_position.x,destination.z-walker.global_position.z).length()<.012 and service.world.in_elevator(walker.global_position):
				check(service.interact_elevator(),"request physical elevator ride")
			for i: int in 1200:
				var delta := Vector2(destination.x-walker.global_position.x,destination.z-walker.global_position.z)
				if delta.length()<.008 and absf(destination.y-walker.global_position.y)<.025 or walker._reported: break
				if service.world.elevator_prompt(walker.global_position)=="F to call elevator": service.interact_elevator()
				service.step(1.0/60.0,walker)
				var frame := ExploreInputFrame.idle()
				frame.move = delta.normalized()*clampf(delta.length()/.03,0,1.0) if delta.length()>.008 else Vector2.ZERO
				walker.step(frame,0,1.0/60.0)
				await physics_frame
			check_lt(Vector2(destination.x-walker.global_position.x,destination.z-walker.global_position.z).length(),.025,"walk reaches lift/lobby waypoint "+str(destination)+" actual "+str(walker.global_position))
			check_lt(absf(walker.global_position.y-destination.y),.025,"walk reaches the actual lift/lobby height")
		if journey==0: check_lt(absf(walker.global_position.y-station.platform.y),.012,"walk actually descends to the underground platform")
		points.reverse()
	check(recoveries.is_empty(),"continuous support across both landings and the moving elevator")
	check_lt(absf(walker.global_position.y-station.surface),.01,"walk climbs back onto surface")

func test_track_intrusion_emergency_stop_respects_front_overhang() -> void:
	await _setup()
	service.distance = 4.0
	service.direction = 1
	service.stop_index = 1
	service.state = "departing"
	service.speed = .75
	service.train.global_transform = ExploreTransitNetwork.sample(service.route_data,service.distance)
	walker.global_position = service.train.global_transform*Vector3(0,.028,-.55)
	var before := service.train.global_transform
	service.step(.1,walker)
	check_eq(service.speed,0.0,"unexpected intrusion stops before front overhang can hit walker")
	check_eq(service.train.global_transform,before,"no braking creep through pedestrian")
	walker.global_position += service.train.global_basis.x*.25
	service.step(.1,walker)
	check_gt(service.speed,0.0,"clear track resumes service")

func test_manual_surface_train_reserves_track_and_releases_service() -> void:
	await _setup()
	check(is_instance_valid(service.train))
	var cells: Array[Vector2i] = [Vector2i(20,20),Vector2i(21,20),Vector2i(22,20)]
	service.begin_surface_drive_route(cells)
	check_eq(service.state,"driving")
	check(not is_instance_valid(service.train),"no simultaneous passenger train on controlled track")
	check_eq(view.traffic._reserved_rail.size(),3)
	check(not service.status().passenger,"driving route has safe status without passenger stops")
	service.end_drive_route()
	check_eq(service.state,"idle")
	check(view.traffic._reserved_rail.is_empty())

func test_city_edit_discards_stale_destination_ids() -> void:
	await _setup()
	service._choices[0] = 99
	view._geometry_revision += 1
	service.step(.016,walker)
	check(service._choices.is_empty(),"rebuilt station IDs cannot retain stale destination choice")
	service.step(.016,walker)
	check_eq(service.state,"approaching","connected service resumes after reindexing")

func test_manual_subway_survives_unrelated_revision_and_holds_support_for_invalid_handoff() -> void:
	await _setup(true)
	var route := service.prepare_drive_route(walker.global_position,true)
	check(not route.is_empty())
	var points: PackedVector3Array = route.points
	view._geometry_revision += 1
	service.refresh_geometry()
	check_eq(service.state,"driving","unrelated city edit preserves occupied manual service")
	check(not service.manual_route_invalidated)
	check_eq(service.route_data.points,points)
	check(not service.world.route_data.is_empty(),"manual tunnel projection remains available")
	view.city.underground.put(25,20,0)
	view._geometry_revision += 1
	service.refresh_geometry()
	check(service.manual_route_invalidated,"controller must recover before another driving step")
	check(not service.world.route_data.is_empty(),"retain current support until controller handoff")

func test_destination_changes_preserve_waiting_underground_support() -> void:
	var city := Fixtures.subway_city()
	city.building.put(24,20,Buildings.SUBWAY_STATION)
	city.underground.put(24,20,NetworkShapes.STATION_LINK)
	await _setup(true,city)
	check(service.choose_destination(0,2),"queue branch selection while approaching")
	check(_wait_boarding())
	check_eq(service.route_data.to,2,"choice applied before doors open")
	walker.transit_support = service
	walker.global_position = service.network.station(0).platform+Vector3.UP*.002
	var train_id := service.train.get_instance_id()
	check(service.choose_destination(0,1))
	check_eq(service.train.get_instance_id(),train_id,"same carriage reroutes at the stop")
	check_eq(service.route_data.to,1)
	check(service.world.contains(walker.global_position),"destination change cannot erase waiting platform")

func test_unoccupied_local_service_follows_a_different_station_network() -> void:
	var city := Fixtures.rail_city()
	for x: int in range(18,34): city.building.put(x,26,NetworkShapes.shape_id(NetworkShapes.Family.RAIL,10))
	for anchor: Vector2i in [Vector2i(20,27),Vector2i(29,27)]:
		for y: int in range(anchor.y,anchor.y+2):
			for x: int in range(anchor.x,anchor.x+2): city.building.put(x,y,Buildings.RAIL_STATION)
	await _setup(false,city)
	walker.global_position = Vector3(20.5,CityGeometry3D.ground_height(city,Vector2i(20,27))+.002,27.5)
	service.step(.1,walker)
	check_eq(service.state,"approaching")
	check_eq(service.network.station(int(service.route_data.from)).anchor,Vector2i(20,27),"approaching a different network prepares its local train")

func test_recovery_offers_the_platform_only_inside_the_station() -> void:
	await _setup(true)
	check(_wait_boarding())
	var station := service.network.station_for_route(service.route_data,0)
	var platform: Vector3 = station.platform
	check(is_instance_valid(service.world),"the station world outlives the walker's visit")
	var inside := service.recover_pose(platform+Vector3.UP*.002)
	check(not inside.is_empty(),"a walker on the platform recovers to it")
	if not inside.is_empty(): check(inside.transform.origin.distance_to(platform)<.01,"recovery stands on the platform")
	check(not service.recover_pose(platform+Vector3.DOWN*.2).is_empty(),"a walker fallen just under the platform recovers to it")
	check(not service.recover_pose(service.train.global_transform*Vector3(0,.027,0)).is_empty(),"a rider recovers to the platform")
	var surface := Vector3(station.anchor.x+.5,station.surface+.002,station.anchor.y+.5)
	check(service.recover_pose(surface+Vector3(8,0,6)).is_empty(),"a walker across town is not sent to the platform")
	check(service.recover_pose(Vector3(3.5,-4,3.5)).is_empty(),"a walker fallen under distant ground is not sent to the platform")
	check(service.recover_pose(Vector3.INF).is_empty(),"a non-finite position is nowhere in the station")
	check_eq(service.status().station_id,0,"the remembered station is unchanged by these questions")

func test_recovery_never_offers_a_platform_that_was_not_built() -> void:
	await _setup(true)
	check(_wait_boarding())
	var platform: Vector3 = service.network.station(0).platform
	service._retire()
	check_eq(service._station_id,0,"the service still remembers the station")
	check(service.world.supports.is_empty(),"its rooms are gone")
	check(service.recover_pose(platform+Vector3.UP*.002).is_empty(),"no floor, no platform recovery")
