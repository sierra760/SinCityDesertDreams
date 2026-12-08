# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## With several packs on: Interact goes to whichever is nearer, the vehicle the
## walker stands at or a pack's character, and the prompt names it; the tracked
## objective is the job last started; and a pack that stops says so in plain
## words and can be started again.
extends "res://tests/exploration/explore_session_case.gd"

const Registry := preload("res://scripts/exploration/mods/explore_mod_registry.gd")
const START := Vector3(23.5,GROUND,17.5)
const ALL: Array[String] = ["air_patrol","crooner_hunt","desert_atmosphere","desert_delivery","desert_stroll","neon_rally","silver_express"]

var serial := Time.get_ticks_usec()

func _loop_city() -> City:
	var value := flat_city()
	var cells := {}
	for i in range(17,31):
		for cell: Vector2i in [Vector2i(i,17),Vector2i(i,30),Vector2i(17,i),Vector2i(30,i)]: cells[cell] = true
	for cell: Vector2i in cells:
		var mask := 0
		for index in NetworkShapes.DIRECTIONS.size():
			if cells.has(cell+NetworkShapes.DIRECTIONS[index]): mask |= NetworkShapes.DIRECTION_BITS[index]
		value.building.put(cell.x,cell.y,NetworkShapes.shape_id(NetworkShapes.Family.ROAD,mask))
	for x in range(27,30):
		for z in range(22,25): value.building.put(x,z,Buildings.HOSPITAL)
	return value

func _service(ids: Array[String]) -> ExploreModService:
	var packs: Array[Dictionary] = []
	for id in ids: packs.append(ExploreModPack.read("res://explore_mods/"+id))
	var service := ExploreModService.new()
	service.bind(session,packs,ExploreModProgress.new())
	service.enter()
	session.mod_service = service
	for i in 72: service.step(.1,false)
	return service

func _actor(service: ExploreModService, owner: String, key: String) -> Dictionary:
	for id: String in service.actors._actors:
		var actor: Dictionary = service.actors._actors[id]
		if actor.owner == owner and String(actor.key) == key: return {"id":id,"record":actor.record,"at":view.traffic.actor_pose(actor.record).origin}
	return {}

func _stand(service: ExploreModService, at: Vector3) -> void:
	session.pedestrian.place(Transform3D(Basis.IDENTITY,at))
	service.step(.1,false)
	session._publish_status()

func _dialogue(service: ExploreModService) -> Dictionary:
	return service.api.interactions._dialogue

func _until_dialogue(service: ExploreModService, key: String) -> bool:
	for i in 150:
		if _dialogue(service).get("key","") == key: return true
		service.step(.1,false)
	return _dialogue(service).get("key","") == key

func _fixture(id: String, title: String, source: String) -> String:
	serial += 1
	var path := "user://interact-choice-source-%d" % serial
	DirAccess.make_dir_recursive_absolute(path)
	var f := FileAccess.open(path.path_join("manifest.json"),FileAccess.WRITE)
	f.store_string(JSON.stringify({"id":id,"name":title,"version":"1.0.0","api_version":1,"state_version":1,"entry":"main.lua"})); f.close()
	f = FileAccess.open(path.path_join("main.lua"),FileAccess.WRITE)
	f.store_string(source); f.close()
	return path

func test_a_vehicle_the_walker_stands_at_is_entered_with_a_pack_character_in_range() -> void:
	if not _setup(_loop_city()) or not await _enter(START): return
	session.set_physics_process(false)
	var service := _service(ALL)
	check(service.runtime.diagnostics.is_empty(),str(service.runtime.diagnostics))
	var contested := 0
	for vehicle: Array in [["desert_delivery","delivery_car"],["silver_express","express_pickup"],["neon_rally","rally_car"]]:
		var found := _actor(service,vehicle[0],vehicle[1])
		check(not found.is_empty(),"%s parks its vehicle" % vehicle[0])
		if found.is_empty(): continue
		# The road side of the vehicle, away from the characters on the sidewalk.
		_stand(service,found.at+Vector3(0,0,-.12))
		var reach: Dictionary = session._vehicle_in_reach()
		check(reach.has("traffic") and int(reach.traffic.id) == int(found.record.id),"the walker stands at the %s vehicle" % vehicle[0])
		if not service.api.interactions.nearby(service.queries.player).is_empty(): contested += 1
		check(hud._prompt_label.text.contains("enter"),"the prompt offers the %s vehicle, not a conversation: %s" % [vehicle[0],hud._prompt_label.text])
	check_gt(contested,0,"at least one vehicle has another pack's character within talking range")
	# Lou Lamarr stands on the sidewalk beside the Delivery Van.
	var van := _actor(service,"desert_delivery","delivery_car")
	var lou := _actor(service,"crooner_hunt","lou")
	if van.is_empty() or lou.is_empty(): return
	check_lt(van.at.distance_to(lou.at),.5,"another pack's character stands beside the van")
	_stand(service,van.at+Vector3(0,0,-.12))
	check(session.request_interaction(),"Interact gets into the van")
	check_eq(session.mode,1,"the walker is now driving")
	check(_dialogue(service).is_empty(),"nobody was spoken to")
	service.leave("test")

func test_walking_up_to_a_pack_character_beside_a_vehicle_still_talks() -> void:
	if not _setup(_loop_city()) or not await _enter(START): return
	session.set_physics_process(false)
	var service := _service(ALL)
	var van := _actor(service,"desert_delivery","delivery_car")
	var lou := _actor(service,"crooner_hunt","lou")
	check(not van.is_empty() and not lou.is_empty(),"the van and the promoter are placed")
	if van.is_empty() or lou.is_empty(): return
	# Just past Lou, on the side away from the van: he is the nearer of the two.
	var away: Vector3 = (lou.at-van.at)*Vector3(1,0,1)
	_stand(service,lou.at+away.normalized()*.04)
	check(not session._vehicle_in_reach().is_empty(),"the van is still within entry reach")
	check(hud._prompt_label.text.contains("Lou Lamarr"),"the prompt names the conversation: "+hud._prompt_label.text)
	check(session.request_interaction(),"Interact starts the conversation")
	check_eq(session.mode,0,"the walker stays on foot")
	check(_until_dialogue(service,"offer") and _dialogue(service).owner == "crooner_hunt","Lou makes his offer")
	service.api.interactions.choose("")
	service.step(.1,false)
	# Between the two but nearer the van, the van wins.
	_stand(service,van.at+away.normalized()*.09)
	check(hud._prompt_label.text.contains("enter"),"nearer the van, the prompt offers the van: "+hud._prompt_label.text)
	# Every mission giver can be reached on foot from its own side.
	for giver: Array in [["air_patrol","captain","Captain"],["desert_delivery","courier","Marisol"],["neon_rally","fran","Fran"],["silver_express","hank","Hank"]]:
		var person := _actor(service,giver[0],giver[1])
		check(not person.is_empty(),"%s places its character" % giver[0])
		if person.is_empty(): continue
		_stand(service,person.at+Vector3(0,0,.04))
		check(hud._prompt_label.text.contains(giver[2]),"walking up to %s offers the conversation: %s" % [giver[2],hud._prompt_label.text])
	service.leave("test")

func test_the_helicopter_can_be_boarded_with_the_air_patrol_captain_nearby() -> void:
	if not _setup(_loop_city()) or not await _enter(START): return
	session.set_physics_process(false)
	var service := _service(["air_patrol"])
	var captain := _actor(service,"air_patrol","captain")
	var craft: CharacterBody3D = session.helicopter
	check(not captain.is_empty() and is_instance_valid(craft),"the captain and the helicopter are placed")
	if captain.is_empty() or not is_instance_valid(craft): return
	# Beside the helicopter, on the side away from the captain.
	var away: Vector3 = (craft.global_position-captain.at)*Vector3(1,0,1)
	var half: Vector3 = ExploreActorProfile.geometry(2).size*.5
	_stand(service,craft.global_position+away.normalized()*(maxf(half.x,half.z)+.06))
	var reach: Dictionary = session._vehicle_in_reach()
	check(reach.get("actor") == craft,"the walker stands at the helicopter")
	check_eq(service.api.interactions.nearby(service.queries.player).get("key",""),"patrol","the captain is within talking range")
	check(hud._prompt_label.text.contains("enter"),"the prompt offers the helicopter: "+hud._prompt_label.text)
	check(session.request_interaction(),"Interact boards the helicopter")
	check_eq(session.occupied,craft,"the player is in the pilot's seat")
	check(_dialogue(service).is_empty(),"the captain was not spoken to")
	service.leave("test")

func test_the_patrol_helicopter_at_the_mayors_house_is_boarded_from_all_round() -> void:
	var value := flat_city()
	value.stamp_building(20,20,Buildings.MAYORS_RESIDENCE)
	for x: int in range(12,31): value.building.putv(Vector2i(x,22),30)
	if not _setup(value): return
	view.buildings.rebuild(city,view.catalog)
	await physics_frame
	check(session.enter(city,Vector3(21,GROUND,22.5),true),"Explore starts at the Mayor's House")
	await physics_frame
	session.set_physics_process(false)
	var service := _service(["air_patrol"])
	var captain := _actor(service,"air_patrol","captain")
	var craft: CharacterBody3D = session.helicopter
	check(not captain.is_empty() and is_instance_valid(craft),"the captain and the helipad helicopter are placed")
	if captain.is_empty() or not is_instance_valid(craft): return
	var pad := craft.global_position
	# Every spot a walker can board from, all round the helicopter: the prompt
	# offers the helicopter except where the captain is the nearer of the two.
	var reachable := 0
	var contested := 0
	var boarding := 0
	var wrong := 0
	for step in 72:
		var angle := TAU*float(step)/72.0
		for radius: float in [.12,.2,.28,.36,.44]:
			_stand(service,pad+Vector3(cos(angle)*radius,0,sin(angle)*radius))
			var reach: Dictionary = session._vehicle_in_reach()
			if reach.get("actor") != craft: continue
			reachable += 1
			if not service.api.interactions.nearby(service.queries.player).is_empty(): contested += 1
			var nearer: bool = session.pedestrian.global_position.distance_to(captain.at)-ExploreActorProfile.WALK_RADIUS < float(reach.gap)
			var offers: bool = hud._prompt_label.text.contains("enter")
			if offers: boarding += 1
			if offers == nearer or (nearer and not hud._prompt_label.text.contains("Captain")): wrong += 1
	check_gt(reachable,300,"the helicopter can be reached from all round")
	check_gt(contested,100,"the captain is within talking range of much of the helipad: %d" % contested)
	check_eq(wrong,0,"each spot offers whichever is nearer, the helicopter or the captain")
	check_gt(boarding*10,reachable*9,"nearly every spot at the helicopter offers boarding: %d of %d" % [boarding,reachable])
	# Take a shift, then walk from the captain straight to the helicopter.
	_stand(service,captain.at+Vector3(0,0,-.04))
	check(hud._prompt_label.text.contains("Captain"),"walking up to the captain offers the conversation: "+hud._prompt_label.text)
	check(session.request_interaction(),"talk to the captain")
	check(_until_dialogue(service,"offer"),"the captain offers a shift")
	service.api.interactions.choose("shift")
	check(_until_dialogue(service,"brief"),"the dispatcher briefs the first call")
	service.api.interactions.choose("go")
	for i in 5: service.step(.1,false)
	var toward: Vector3 = (pad-captain.at)*Vector3(1,0,1)
	_stand(service,pad-toward.normalized()*.3)
	check_eq(session._vehicle_in_reach().get("actor"),craft,"the walker has reached the helicopter")
	check(hud._prompt_label.text.contains("enter"),"the prompt offers the helicopter on duty: "+hud._prompt_label.text)
	check(session.request_interaction(),"Interact boards the helicopter on duty")
	check_eq(session.occupied,craft,"the pilot is aboard")
	check(_dialogue(service).is_empty(),"the captain was not asked to end the shift")
	service.leave("test")

func test_an_interaction_a_pack_puts_on_its_own_vehicle_still_answers_there() -> void:
	if not _setup(_loop_city()) or not await _enter(START): return
	session.set_physics_process(false)
	var service := _service(["desert_delivery"])
	var van := _actor(service,"desert_delivery","delivery_car")
	check(not van.is_empty(),"the van is parked")
	if van.is_empty(): return
	check_eq(service.api.interactions.register("desert_delivery","hatch",{"id":van.id},"open the van's hatch").code,"ok")
	_stand(service,van.at+Vector3(0,0,-.12))
	check(not session._vehicle_in_reach().is_empty(),"the walker stands at the van")
	check(hud._prompt_label.text.contains("open the van's hatch"),"the pack's own vehicle interaction is offered: "+hud._prompt_label.text)
	check(session.request_interaction(),"Interact goes to the pack")
	check_eq(session.mode,0,"the walker stays on foot")
	service.leave("test")

func test_the_tracked_objective_is_the_job_just_started() -> void:
	if not _setup(_loop_city()) or not await _enter(START): return
	session.set_physics_process(false)
	var service := _service(ALL)
	var hank := _actor(service,"silver_express","hank")
	check(not hank.is_empty(),"Hank is at his counter")
	if hank.is_empty(): return
	_stand(service,hank.at+Vector3(0,0,.04))
	check(session.request_interaction(),"talk to Hank")
	check(_until_dialogue(service,"offer"),"Hank offers his jobs")
	service.api.interactions.choose("rush")
	check(_until_dialogue(service,"brief"),"Hank briefs the rush job")
	service.api.interactions.choose("go")
	for i in 20: service.step(.1,false)
	session._publish_status()
	var job := ""
	for entry: Dictionary in service.api.objectives.list_owned("silver_express"):
		if entry.key == "express": job = String(entry.text)
	check(job.begins_with("Pick up"),"the courier job is running: "+job)
	check_eq(hud._objective_label.text,job,"the objective line shows the job the player just took")
	# When that job's line ends, the line returns to another pack's active one.
	check_eq(service.api.objectives.set_objective("silver_express","express","Delivered.","completed").code,"ok")
	session._publish_status()
	check(not hud._objective_label.text.is_empty() and hud._objective_label.text != "Delivered.","an ended job gives the line back: "+hud._objective_label.text)
	service.leave("test")

func test_objectives_rank_by_what_last_started_or_moved_on() -> void:
	var objectives := ExploreModObjectives.new()
	var tracked := func() -> String:
		for entry: Dictionary in objectives.journal():
			if entry.status == "active": return String(entry.text)
		return ""
	objectives.set_objective("alpha","job","Talk to A","active")
	objectives.set_objective("beta","job","Talk to B","active")
	objectives.set_objective("gamma","job","Talk to C","active")
	objectives.advance(10)
	objectives.set_objective("beta","job","B: 60 s left","active")
	check_eq(tracked.call(),"B: 60 s left","a job that starts takes the line")
	# B counts down every second while A starts later and counts down too.
	for second in range(1,4):
		objectives.advance(1)
		objectives.set_objective("beta","job","B: %d s left" % (60-second),"active")
	objectives.set_objective("alpha","job","A: 90 s left","active")
	check_eq(tracked.call(),"A: 90 s left","the job started later takes the line")
	for second in range(1,8):
		objectives.advance(.5)
		objectives.set_objective("beta","job","B: %d s left" % (57-second),"active")
		objectives.advance(.5)
		objectives.set_objective("alpha","job","A: %d s left" % (90-second),"active")
		check_eq(tracked.call(),"A: %d s left" % (90-second),"two running jobs do not trade the line every second")
	# A still pack that speaks up once shows briefly, then the running job returns.
	objectives.set_objective("gamma","job","C is ready","active")
	check_eq(tracked.call(),"C is ready","a change after a still spell is shown")
	for second in range(1,5):
		objectives.advance(1)
		objectives.set_objective("alpha","job","A: %d s left" % (83-second),"active")
	check_eq(tracked.call(),"A: 79 s left","the running job takes the line back")
	# Ending the tracked job falls back to the next most recent active one.
	objectives.set_objective("alpha","job","A done","completed")
	check_eq(tracked.call(),"C is ready","an ended job hands over to the next most recent")
	objectives.remove("gamma","job")
	check(String(tracked.call()).begins_with("B: "),"and then to the one before that")
	var listed := objectives.list_owned("alpha")
	check_eq(listed.size(),1)
	if listed.size() == 1: check_eq(listed[0],{"owner":"alpha","key":"job","text":"A done","status":"completed"},"listed entries keep their four fields")

const STUMBLE := 'return {on_start=function(api) api.state.set("starts",api.state.get("starts",0)+1) end,on_tick=function(api) if api.state.get("starts",0) < 2 then error("intentional") end end}'

func _stumbler(registry: ExploreModRegistry) -> bool:
	registry.install_directory = "user://interact-choice-install-%d" % Time.get_ticks_usec()
	check(registry.import_pack(_fixture("stumbler","Stumbling Tours",STUMBLE)).ok,"the pack installs")
	check(registry.set_enabled("stumbler",true).ok,"the pack is on")
	session.mod_packs = registry.active_packs()
	return not session.mod_packs.is_empty()

func test_a_stopped_pack_tells_the_player_and_restarts_from_its_row() -> void:
	check(ExploreLuaBridge.available(),"the stopped-pack regression requires the actual VM")
	if not ExploreLuaBridge.available(): return
	if not _setup(_loop_city()): return
	var registry := Registry.new()
	if not _stumbler(registry) or not await _enter(START): return
	session.set_physics_process(false)
	var service: ExploreModService = session.mod_service
	registry.service = service
	check(service.runtime.has_owner("stumbler"),"the pack starts with Explore")
	for i in 3: service.step(.1,false)
	check(not service.runtime.has_owner("stumbler"),"the pack stopped on its error")
	check_eq(hud._message_label.text,"Stumbling Tours stopped. It will restart the next time you enter Explore.","the player is told once, by name, in plain words")
	session.show_message("")
	for i in 3: service.step(.1,false)
	check_eq(hud._message_label.text,"","the message is not repeated")
	session._suspend(true)
	var panel := ExploreModsPanel.new()
	panel.progress = session.mod_progress
	root.add_child(panel)
	panel.bind(registry,service)
	panel.open()
	var text := ""
	for label: Node in panel.rows.find_children("*","Label",true,false): text += (label as Label).text+"\n"
	check(text.contains("Stopped"),"the row says the pack stopped: "+text)
	check(not text.contains("starts when you resume"),"the row does not promise a start that will not happen")
	var restart := panel.rows.find_child("Restart_stumbler",true,false) as Button
	check(restart != null and restart.is_visible_in_tree(),"the row has a Restart button without opening Details")
	if restart != null:
		check_gt(restart.get_combined_minimum_size().y,43.0,"Restart is a full-size touch target")
		restart.pressed.emit()
		check(panel.rows.find_child("Restart_stumbler",true,false) == null,"Restart is offered once")
		check(panel.status.visible and panel.status.text.contains("Stumbling Tours"),"the restart is confirmed in plain words: "+panel.status.text)
	panel.close()
	panel.free()
	session.resume()
	for i in 3: service.step(.1,false)
	check(service.runtime.has_owner("stumbler"),"Restart then Resume starts the pack again")
	check_eq(session.mod_progress.get_state("stumbler",1).data.get("starts",0),2,"the pack really started a second time")
	check_eq(hud._message_label.text,"","a running pack has nothing to report")

func test_a_stopped_pack_restarts_on_the_next_explore_entry() -> void:
	check(ExploreLuaBridge.available(),"the stopped-pack regression requires the actual VM")
	if not ExploreLuaBridge.available(): return
	if not _setup(_loop_city()): return
	var registry := Registry.new()
	if not _stumbler(registry) or not await _enter(START): return
	session.set_physics_process(false)
	for i in 3: session.mod_service.step(.1,false)
	check(not session.mod_service.runtime.has_owner("stumbler"),"the pack stopped on its error")
	session.leave()
	await physics_frame
	if not await _enter(START): return
	session.set_physics_process(false)
	for i in 3: session.mod_service.step(.1,false)
	check(session.mod_service.runtime.has_owner("stumbler"),"entering Explore again starts the pack")
	check_eq(hud._message_label.text,"","nothing is reported for a pack that runs")

func test_turning_a_pack_off_or_leaving_explore_reports_no_stop() -> void:
	if not _setup(_loop_city()) or not await _enter(START): return
	session.set_physics_process(false)
	var service := _service(["desert_delivery","silver_express"])
	service.disable("desert_delivery")
	for i in 3: service.step(.1,false)
	check_eq(hud._message_label.text,"","turning a pack off is not a stop")
	service.leave("test")
	session._publish_status()
	check_eq(hud._message_label.text,"","leaving Explore is not a stop")
