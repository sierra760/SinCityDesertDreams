# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Explore on a gaming resort floor: the door, the third-person camera,
## table prompts and requests, stepping outside, the marina guard and closing.
extends "res://tests/exploration/explore_session_case.gd"

const ANCHOR := Vector2i(20,18)
const ROAD := Vector2i(22,24)
const Access := preload("res://scripts/exploration/resorts/resort_entrance_access.gd")
var _patron_authority: Simulation

func after_each() -> void:
	await super.after_each()
	if is_instance_valid(_patron_authority): _patron_authority.free()
	_patron_authority = null

func _resort_city(code: int = Buildings.ARCOLOGY_COMSTOCK, marina: bool = false) -> City:
	var value := flat_city()
	value.stamp_building(ANCHOR.x,ANCHOR.y,code)
	value.building.putv(ROAD,30)
	value.building.putv(ROAD+Vector2i.RIGHT,30)
	if marina: value.stamp_building(ANCHOR.x+4,ANCHOR.y+1,Buildings.MARINA)
	return value

## Tests run doors instantly; restore the shipped fade for later suites.
func after_all() -> void:
	ExploreResortService.transition_seconds = .3

func _halls() -> Array[Node]:
	var halls: Array[Node] = []
	for child: Node in session.resort_service.get_children():
		if child is ResortInteriorWorld3D and not child.is_queued_for_deletion(): halls.append(child)
	return halls

func _remove_resort() -> void:
	for y: int in range(ANCHOR.y,ANCHOR.y+4):
		for x: int in range(ANCHOR.x,ANCHOR.x+4): city.building.put(x,y,0)
	view.sample_chunks = [CityGeometry3D.build_chunk(city,Rect2i(16,16,16,16))]
	view.revision += 1
	view.geometry_rebuilt.emit(view.revision)

func _start(code: int = Buildings.ARCOLOGY_COMSTOCK, marina: bool = false) -> bool:
	ExploreResortService.transition_seconds = 0.0
	if not _setup(_resort_city(code,marina)): return false
	return await _enter(Vector3(ROAD.x+.5,GROUND,ROAD.y+.5))

func _walk_to(point: Vector3) -> void:
	session.pedestrian.clear_support_frame()
	session.pedestrian.global_position = point+Vector3.UP*.002
	session.pedestrian.stop_input()
	await physics_frame
	await physics_frame

func _status() -> Dictionary:
	var captured: Array[Dictionary] = []
	var listener := func(status: Dictionary) -> void: captured.append(status)
	session.status_changed.connect(listener)
	session._publish_status()
	session.status_changed.disconnect(listener)
	return captured[0] if not captured.is_empty() else {}

func _go_inside() -> bool:
	var threshold := Access.threshold(city,ANCHOR)
	await _walk_to(threshold.origin)
	var status := _status()
	check_eq(String(status.get("prompt","")),"F to enter Comstock Grand","door prompt names the resort")
	check(session.request_interaction(),"F at the door enters")
	await physics_frame
	await physics_frame
	return session.resort_service.is_inside()

func test_enter_supports_walker_with_third_person_camera_and_city_unchanged() -> void:
	if not await _start(): return
	var before := SaveFormat.encode_city(city)
	check(await _go_inside(),"walker is on the casino floor")
	var service: ExploreResortService = session.resort_service
	var feet: Vector3 = session.pedestrian.global_position
	var hall := ResortInteriorLayouts.hall_origin(ANCHOR)
	check_lt(feet.distance_to(hall+ResortInteriorLayouts.layout(&"arcology_comstock").entrance.mat.origin),.02,"entry lands on the mat")
	check(service.contains(feet),"pocket contains the walker")
	check(not service.support_for(feet).is_empty(),"floor supports the walker")
	check(session._valid_actor(session.pedestrian,true),"walker on the floor is a valid actor")
	for frame: int in 20: await physics_frame
	feet = session.pedestrian.global_position
	check(service.is_inside(),"stays inside after physics")
	check_lt(absf(feet.y-hall.y),.01,"walker rests on the hall floor")
	check_eq(String(session._message),"","no recovery message")
	check(not session.camera_rig.interior_active,"resort floors use the third-person camera")
	check(not session.camera_rig.cabin_active)
	check(service.contains(session.camera_rig.camera.global_position),"camera stays inside the hall")
	var status := _status()
	check(bool(status.get("resort",{}).get("inside",false)),"status reports the floor")
	check_eq(String(status.resort.floor),"The Assay Office")
	check_eq(SaveFormat.encode_city(city),before,"entering never edits the city")

func test_table_prompt_and_request_and_door_returns_to_threshold() -> void:
	if not await _start(): return
	var before := SaveFormat.encode_city(city)
	check(await _go_inside())
	var service: ExploreResortService = session.resort_service
	var world := service.world_for({"anchor": ANCHOR, "code": Buildings.ARCOLOGY_COMSTOCK, "key": &"arcology_comstock"})
	var requests: Array = []
	session.casino_table_requested.connect(func(resort: StringName, game: StringName, table: Dictionary) -> void:
		requests.append([resort,game,table]))
	var seen := {}
	for table: Dictionary in world.tables():
		await _walk_to(table.seat)
		var prompt := String(_status().get("prompt",""))
		check(prompt.begins_with("F to play "+String(table.name)),"seat prompt names "+String(table.name))
		check(prompt.ends_with("· $100 minimum"),"seat prompt shows the table minimum")
		check(session.request_interaction(),"F at a seat requests the table")
		seen[table.game] = true
	check_eq(requests.size(),world.tables().size(),"every seat requests its table")
	for game: StringName in [&"blackjack",&"roulette",&"slots",&"money_wheel",&"video_poker",&"faro"]:
		check(seen.has(game),"seat for "+String(game))
	if not requests.is_empty():
		var request: Array = requests[0]
		check_eq(request[0],&"arcology_comstock")
		var pose: Transform3D = session.casino_table_pose(request[2])
		check(pose.is_finite() and service.contains(pose.origin),"table view is inside the hall")
		check(_status().has("table_camera"),"status exposes the held table view")
		session.hold_casino_table_view(request[2],0.0)
		check(session.camera_rig.camera.global_transform.is_equal_approx(pose),"camera holds the table view")
		session.camera_rig.update_follow(.1)
		check(session.camera_rig.camera.global_transform.is_equal_approx(pose),"follow respects the held view")
		session.release_casino_table_view()
		check(not Dictionary(request[2]).is_empty(),"releasing the view leaves the requested table record intact")
		check(not _status().has("table_camera"),"released view leaves the status")
		check(not session.camera_rig.table_view_active)
	# Walk back up to the door from inside the hall, as a player does, so the
	# model is turned toward the door (+Z) when the door is used.
	await _walk_to(world.mat_transform().origin+Vector3(0,0,-.6))
	var toward_door := ExploreInputFrame.idle()
	toward_door.move = Vector2(0,1)
	for _i in 24:
		session.pedestrian.step(toward_door,0.0,1.0/60.0)
		await physics_frame
	check_gt((session.pedestrian._visual.global_basis*Vector3.FORWARD).z,.9,"the model faces the door while walking up to it")
	await _walk_to(world.mat_transform().origin)
	check_eq(String(_status().get("prompt","")),"F to step outside","mat offers the door")
	check(session.request_interaction(),"F at the mat leaves")
	await physics_frame
	await physics_frame
	var threshold := Access.threshold(city,ANCHOR)
	var feet: Vector3 = session.pedestrian.global_position
	check(not service.is_inside(),"walker is outside")
	check_lt(Vector2(feet.x-threshold.origin.x,feet.z-threshold.origin.z).length(),.35,"door returns to the threshold")
	check_lt(absf(feet.y-threshold.origin.y),.02,"threshold is on the ground")
	check_gt((session.pedestrian.global_basis*Vector3.FORWARD).z,.9,"walker faces the street")
	# The visible model turns with the walker's motion; stepping out must turn
	# it to the street too, not leave it facing the door it walked up to.
	check_gt((session.pedestrian._visual.global_basis*Vector3.FORWARD).z,.9,"the model faces the street as well")
	check_eq(SaveFormat.encode_city(city),before,"playing never edits the city")

func test_marina_beside_resort_never_prompts_inside() -> void:
	if not await _start(Buildings.ARCOLOGY_COMSTOCK,true): return
	check(await _go_inside())
	var hall := ResortInteriorLayouts.hall_origin(ANCHOR)
	# The hall's east wall sits beside the marina lot overhead.
	await _walk_to(hall+Vector3(1.355,0,.6))
	check(session.resort_service.contains(session.pedestrian.global_position))
	var marina_access := preload("res://scripts/exploration/explore_marina_access.gd")
	check(not marina_access.nearby(city,session.pedestrian.global_position).is_empty(),"fixture: the marina lot is within reach in plan")
	var prompt := String(_status().get("prompt",""))
	check(not prompt.contains("marina") and not prompt.contains("vehicle"),"no marina or vehicle prompt inside")
	check(not session.request_interaction(),"F away from a seat does nothing inside")
	check_eq(session.occupied,session.pedestrian,"never boards a boat from the casino floor")
	check(session.resort_service.is_inside())

func test_removed_resort_ejects_the_walker() -> void:
	if not await _start(): return
	check(await _go_inside())
	var messages: Array[String] = []
	session.resort_service.ejected.connect(func(message: String) -> void: messages.append(message))
	_remove_resort()
	for frame: int in 4: await physics_frame
	check_eq(messages,["Comstock Grand is gone; you're back on the street."],"closing names the resort and where the walker is")
	check(_halls().is_empty(),"the closed hall is freed")
	check(not session.resort_service.fill.visible,"the shared fill is off once ejected")
	check(not session.resort_service.is_inside(),"walker no longer inside")
	var feet: Vector3 = session.pedestrian.global_position
	check_gt(feet.y,0.0,"walker is back above ground")
	check(session._valid_actor(session.pedestrian),"walker stands on outdoor ground")
	check(session.is_active(),"Explore continues")

func test_removed_resort_never_drops_the_walker_into_water_or_an_obstruction() -> void:
	if not await _start(): return
	check(await _go_inside())
	var door := Access.threshold(city,ANCHOR)
	var door_cell := Vector2i(floori(door.origin.x),floori(door.origin.z))
	# The resort is replaced by a flooded lot reaching the old front door.
	for y: int in range(ANCHOR.y,door_cell.y+2):
		for x: int in range(ANCHOR.x-1,ANCHOR.x+5):
			city.building.put(x,y,0)
			city.terrain.put(x,y,Terrain.SUBMERGED)
			city.set_heights(x,y,2,4)
	view.sample_chunks = [CityGeometry3D.build_chunk(city,Rect2i(16,16,16,16))]
	view.revision += 1
	view.geometry_rebuilt.emit(view.revision)
	for frame: int in 4: await physics_frame
	check(session.is_active(),"Explore continues")
	check(not session.resort_service.is_inside(),"walker no longer inside")
	check(not session.resort_service.ejection_pending(),"the ejection was settled against the rebuilt world")
	check(not session.traversal.touches_water(session.pedestrian.global_position),"the walker is not left in the new water")
	check(session._valid_actor(session.pedestrian,true),"the walker stands supported with full-body clearance")
	var feet: Vector3 = session.pedestrian.global_position
	check(Vector2(feet.x-door.origin.x,feet.z-door.origin.z).length()>.3,"the walker is not left on the flooded threshold")

func test_recover_from_inside_reaches_road_and_marks_outside() -> void:
	if not await _start(): return
	check(await _go_inside())
	check(session.recover(),"Recover from the casino floor")
	await physics_frame
	await physics_frame
	check(not session.resort_service.is_inside(),"containment watch notices the walker left")
	check_gt(session.pedestrian.global_position.y,0.0)

func test_one_shared_fill_and_only_the_occupied_hall_shows() -> void:
	if not await _start(): return
	var service: ExploreResortService = session.resort_service
	check(is_instance_valid(service.fill),"the service owns the fill")
	check(not service.fill.visible,"no fill before entering")
	check(await _go_inside())
	var fills := service.find_children("*","DirectionalLight3D",true,false)
	check_eq(fills.size(),1,"one directional fill for every hall")
	check(service.fill.visible,"the fill is on inside")
	check_eq(service.fill.light_cull_mask,ResortInteriorWorld3D.LAYER,"the fill lights only layer 21")
	check(not service.fill.shadow_enabled,"the fill casts no shadow")
	var halls := _halls()
	check_eq(halls.size(),1,"one hall built")
	if halls.is_empty(): return
	var hall: ResortInteriorWorld3D = halls[0]
	check(hall.visible,"the occupied hall is visible with its lamps")
	check_eq(hall.find_children("*","DirectionalLight3D",true,false).size(),0,"a hall adds no directional light")
	check_between(hall.find_children("*","OmniLight3D",true,false).size(),1,6,"at most six lamps per hall")
	await _walk_to(hall.mat_transform().origin)
	check(session.request_interaction(),"F at the mat leaves")
	await physics_frame
	check(not service.is_inside())
	check(not hall.visible,"the hall hides after leaving")
	check(not service.fill.visible,"the fill is off outside")
	check(not service.contains(hall.mat_transform().origin),"a hidden hall is not consulted for containment")
	check(not service.recover_pose(hall.mat_transform().origin).is_empty(),"recovery may still use the last hall")
	check(await _go_inside(),"the hall is entered again")
	check(hall.visible and service.fill.visible,"re-entering shows the cached hall")

func test_hall_closed_mid_fade_cancels_the_door() -> void:
	ExploreResortService.transition_seconds = .3
	if not _setup(_resort_city()): return
	if not await _enter(Vector3(ROAD.x+.5,GROUND,ROAD.y+.5)): return
	var threshold := Access.threshold(city,ANCHOR)
	await _walk_to(threshold.origin)
	check(session.request_interaction(),"door accepted")
	check(session.resort_service.is_transitioning(),"door fades")
	_remove_resort()
	for frame: int in 4: await physics_frame
	check(not session.resort_service.is_transitioning(),"the fade is cancelled with the hall")
	await create_timer(.5).timeout
	check(not session.resort_service.is_inside(),"the walker never enters a closed hall")
	check(_halls().is_empty(),"the closed hall is freed")
	check_gt(session.pedestrian.global_position.y,0.0,"the walker stays outdoors")
	check(session.is_active(),"Explore continues")
	ExploreResortService.transition_seconds = 0.0

func test_fade_transition_moves_walker_at_black() -> void:
	ExploreResortService.transition_seconds = .3
	if not _setup(_resort_city()): return
	if not await _enter(Vector3(ROAD.x+.5,GROUND,ROAD.y+.5)): return
	var threshold := Access.threshold(city,ANCHOR)
	await _walk_to(threshold.origin)
	check(session.request_interaction(),"door accepted")
	check(session.resort_service.is_transitioning(),"door fades first")
	check(not session.request_interaction(),"no second request mid-fade")
	await create_timer(.6).timeout
	check(not session.resort_service.is_transitioning(),"fade finished")
	check(session.resort_service.is_inside(),"walker inside after the fade")
	ExploreResortService.transition_seconds = 0.0

## A first visit builds the hall while the screen is faded out, not before
## the fade starts: the door responds at once and the build (a noticeable
## pause on phones) happens behind black.
func test_first_visit_builds_the_hall_behind_the_fade() -> void:
	ExploreResortService.transition_seconds = .3
	if not _setup(_resort_city()): return
	if not await _enter(Vector3(ROAD.x+.5,GROUND,ROAD.y+.5)): return
	var threshold := Access.threshold(city,ANCHOR)
	await _walk_to(threshold.origin)
	check(session.request_interaction(),"door accepted")
	check(session.resort_service.is_transitioning(),"door fades first")
	check(_halls().is_empty(),"the hall is not built before the screen is dark")
	await create_timer(.6).timeout
	check(session.resort_service.is_inside(),"walker inside after the fade")
	check_eq(_halls().size(),1,"the hall was built at black")
	ExploreResortService.transition_seconds = 0.0

func test_patron_clocks_follow_explore_pause_and_cached_hall_presence() -> void:
	if not await _start(): return
	# Explicit current tourism fixture; an unbound hall correctly stays empty.
	_patron_authority = Simulation.new()
	_patron_authority.setup(city,7)
	TourismFixture.set_served(city,ANCHOR,true,true)
	_patron_authority.tourism().reconcile_now()
	var state: TourismState = _patron_authority.tourism().get("_state")
	var rows := state.records()
	rows[0].guests = 16
	TourismFixture.segment_rows(rows)
	check_eq(state.replace_records(rows),OK)
	_patron_authority.tourism().reconcile_now()
	session.resort_service.bind(view,session.traversal,session.pedestrian,hud,_patron_authority)
	var before := SaveFormat.encode_city(city)
	check(await _go_inside())
	var service: ExploreResortService = session.resort_service
	var world := service.world_for({"anchor":ANCHOR,"code":251,"key":&"arcology_comstock"})
	var crowd: Node3D = world.get_node_or_null("Patrons")
	check(crowd != null,"actual Explore entry populates the hall")
	if crowd == null: return
	var initial: Array = crowd.call("states")
	for frame: int in 12: await physics_frame
	check_ne(crowd.call("states"),initial,"active Explore advances the crowd")
	session.suspend()
	var paused: Array = crowd.call("states")
	for frame: int in 12: await physics_frame
	check_eq(crowd.call("states"),paused,"Explore pause freezes all patron clocks")
	session.resume()
	check(not session.is_suspended())
	for frame: int in 12: await physics_frame
	check_ne(crowd.call("states"),paused,"resume continues patron activity")
	await _walk_to(world.mat_transform().origin)
	check(session.request_interaction())
	var outside: Array = crowd.call("states")
	for frame: int in 12: await physics_frame
	check_eq(crowd.call("states"),outside,"cached halls do no visitor work outside")
	check_eq(SaveFormat.encode_city(city),before,"patrons cannot change city data or the casino ledger")
	_remove_resort()
	for frame: int in 4: await physics_frame
	check(not is_instance_valid(crowd),"removal releases the crowd along with its hall")

## The slapstick weapons work on a casino floor: a visitor pops into pieces
## that land on the hall floor, are lit like the hall, and hop back together
## where the visitor stood about fifteen seconds later. Leaving the hall
## puts anyone still in pieces back at once. The city is never edited.
func test_slapstick_weapons_pop_casino_visitors_who_hop_back_together() -> void:
	if not await _start(): return
	var before := SaveFormat.encode_city(city)
	check(await _go_inside(),"walker is on the casino floor")
	var service: ExploreResortService = session.resort_service
	var world := service.world_for({"anchor":ANCHOR,"code":251,"key":&"arcology_comstock"})
	world.set_attendance(16)
	await physics_frame
	var crowd := service.patrons_inside()
	var mayhem: ExploreMayhem = session.mayhem
	check(crowd != null,"the occupied hall offers its visitors")
	check(mayhem.indoor == crowd,"Explore hands the floor's visitors to the weapons")
	if crowd == null: return
	var targets: Array = crowd.call("pedestrian_targets",session.pedestrian.global_position,20.0)
	check_gt(targets.size(),0,"visitors are within reach of the floor")
	if targets.is_empty(): return
	var target: Dictionary = targets[0]
	var id := int(target.id)
	var standing: Vector3 = (target.pose as Transform3D).origin
	var walker := session.pedestrian as ExplorePedestrian
	walker.place(Transform3D(Basis.IDENTITY,standing+Vector3(.06,0,0)))
	var yaw := atan2(.06,0.0)
	mayhem.set_weapon(ExploreWeapons.Kind.CHICKEN)
	check(mayhem.attack(yaw),"the chicken swings indoors")
	var tick := 1.0/30.0
	var run := func(seconds: float) -> void:
		for step: int in ceili(seconds/tick): mayhem.step(tick,true)
	run.call(.5)
	check(bool(crowd.call("is_knocked",id)),"the visitor pops apart")
	var visual: Node3D = null
	for child: Node in crowd.get_children():
		if child.name == "Visitor_%02d" % id: visual = child
	check(visual != null and not visual.visible,"and is not drawn whole")
	var pieces: Array = []
	for entry: Dictionary in mayhem._knocked:
		if int(entry.id) == id and entry.source == crowd: pieces = entry.pieces
	check_eq(pieces.size(),6,"the visitor is in six pieces")
	for piece: Dictionary in pieces:
		check_eq((piece.node as MeshInstance3D).layers,ResortInteriorWorld3D.LAYER,"pieces are lit like the hall")
	check(not (crowd.call("pedestrian_targets",standing,.2) as Array).any(func(t: Dictionary) -> bool: return int(t.id) == id),"a visitor in pieces is no longer a target")
	run.call(5.0)
	var lying := 0
	for piece: Dictionary in pieces:
		var at: Vector3 = piece.position
		if piece.resting and absf(at.y-standing.y) < .03: lying += 1
	check_ge(lying,4,"most pieces come to rest on the hall floor")
	run.call(8.0)
	check(bool(crowd.call("is_knocked",id)),"still in pieces after thirteen seconds")
	run.call(6.0)
	check(not bool(crowd.call("is_knocked",id)),"back together about fifteen seconds after the hit")
	check_eq(mayhem.knocked_count(),0,"no loose pieces remain")
	check(visual != null and visual.visible,"and drawn whole again")
	check((crowd.call("knocked_pose",id) as Transform3D).origin.is_equal_approx(standing),"exactly where the visitor stood")
	# A pie thrown on the floor below ground flies on its arc, rather than
	# being dropped as if it had fallen out of the world.
	mayhem.set_weapon(ExploreWeapons.Kind.PIE)
	check(mayhem.attack(yaw+PI),"the pie is thrown indoors")
	var strike := float(ExploreWeapons.SPECS[ExploreWeapons.Kind.PIE].strike)
	run.call(strike+tick*3.0)
	check_eq(int(mayhem.debug_state().pies)+mayhem.knocked_count(),1,"the pie is in flight or has hit someone")
	run.call(3.0)
	check_eq(int(mayhem.debug_state().pies),0,"and comes down on the floor or a visitor")
	run.call(20.0)
	check_eq(mayhem.knocked_count(),0,"everyone is whole before the next test")
	# Pop someone again, then walk out: they are back on the floor at once.
	mayhem.set_weapon(ExploreWeapons.Kind.MALLET)
	walker.place(Transform3D(Basis.IDENTITY,standing+Vector3(.06,0,0)))
	check(mayhem.attack(yaw),"the mallet swings indoors")
	run.call(1.0)
	check_gt(mayhem.knocked_count(),0,"the mallet pops visitors too")
	check(service.leave(),"the door leads back out")
	run.call(tick)
	check_eq(mayhem.knocked_count(),0,"leaving the hall reassembles its visitors")
	check(not bool(crowd.call("is_knocked",id)),"the visitor is whole again")
	await physics_frame
	check(mayhem.indoor == null,"outdoors the weapons reach only the street")
	check_eq(SaveFormat.encode_city(city),before,"slapstick indoors never edits the city")
