# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## An Explore session: its actors, input, camera and HUD. City state and
## simulation stay with Main.
class_name CityExplorationController
extends Node

const LoadBudget := preload("res://scripts/view/loading_frame_budget.gd")

signal return_requested
signal status_changed(status: Dictionary)
signal active_changed(on: bool)
signal touch_controls_changed(on: bool)
## A casino table on a resort floor was chosen; the host opens the table and
## may hold `casino_table_pose(table)` as the camera while it is open.
signal casino_table_requested(resort: StringName, game: StringName, table: Dictionary)

var controls := ControlBindings.new()
const MarinaAccess := preload("res://scripts/exploration/explore_marina_access.gd")
const ResortAccess := preload("res://scripts/exploration/resorts/resort_entrance_access.gd")
const StadiumAccess := preload("res://scripts/exploration/stadium/stadium_access.gd")
const ACTOR_SCRIPTS := [preload("res://scripts/exploration/explore_pedestrian.gd"),
	preload("res://scripts/exploration/explore_car.gd"),preload("res://scripts/exploration/explore_helicopter.gd")]

var input_blocked: Callable
var stadium_available: Callable
var stadium_requested: Callable
var release_ui_focus: Callable
## Host policy: true while a notice or other modal owns input. A session that
## a modal suspended resumes by itself once the modal closes.
var mod_dialogue_presenter: Callable
var mod_dialogue_dismisser: Callable
var modal_open: Callable
## Host policy: true while a Build window (Options, reports) is open. Resume
## waits until it is closed.
var window_open: Callable
var view: CityView3D
var hud: ExploreHUD
var traversal: CityTraversalWorld3D
## Inert physical projection kept between sessions for the same view and city.
## Nothing queries it outside a session; the next entry's rebuild() reuses every
## body whose faces, box and transform are unchanged instead of rebuilding them.
var _retained_world: CityTraversalWorld3D
var _retained_world_city := 0
var pedestrian: CharacterBody3D
var pedestrian_character := "woman"
var car: CharacterBody3D
var helicopter: CharacterBody3D
## House fleet and service vehicles acquired during this visit; no parked clock.
var owned_vehicles: Array[CharacterBody3D] = []
var _house: Dictionary = {}
var _service_claims: Array[Dictionary] = []
var selected_vehicle: CharacterBody3D
var transit_service: Node3D
var mod_service: ExploreModService
var mod_packs: Array[Dictionary] = []
var mod_progress := ExploreModProgress.new()
var resort_service: ExploreResortService
var _simulation: Simulation
## The table record last requested on a resort floor, until it is released.
var _casino_table: Dictionary = {}
var _traffic_claim: Dictionary = {}
## Static stand-ins for nearby ambient traffic, so nothing drives or walks
## through it; see ExploreTrafficBodies.
var _traffic_bodies: ExploreTrafficBodies
## Slapstick weapons and pedestrians in pieces; see ExploreMayhem.
var mayhem: ExploreMayhem
## The host's sound player, if any; the slapstick effects play through it.
var audio: GameAudio
## A mouse click or wheel turn since the last tick (captured mouse only).
var _mouse_attack := false
var _mouse_weapon := false
var _marina_dock: Dictionary = {}
var _claimed_vehicle: CharacterBody3D
var occupied: CharacterBody3D
var camera_rig: CityExploreCamera3D
var mode := ExploreActorProfile.Mode.WALK
var _active := false
var _navigation_resume := false
var _suspended := false
var _arming := true
const StandardGamepad := preload("res://scripts/ui/standard_gamepad.gd")
var _gamepad := StandardGamepad.new()
var _gamepad_hint_device := -1
var _held: Dictionary = {}
var _edges: Dictionary = {}
var _last_safe: Dictionary = {}
## Where the walker recently stood, oldest first, for the times when the last
## safe pose no longer holds: a short way back beats a search that starts a
## whole tile out.
var _walked: Array[Transform3D] = []
const WALKED_STEP := .05
const WALKED_POSES := 10
var _revision_pending := false
var _pending_recovery := false
var _helicopter_in_flight := false
var _message := ""
## Transient feedback clears after this much active (unpaused) play.
const MESSAGE_SECONDS := 4.0
const EDGE_MESSAGE := "This is the edge of the city."
## How long a zoo plaque's text stays on screen.
const PLAQUE_SECONDS := 9.0
var _aged_message := ""
var _message_age := 0.0
var _message_limit := MESSAGE_SECONDS
var _message_hold := 0.0
## Why Explore ended, for the host to show after returning to Build.
var _exit_message := ""
## A pause the player asked for (Escape or Menu) never resumes by itself.
var _manual_pause := false
var _resume_when_unblocked := false
var _suspended_at_frame := 0
var _escape_pressed := false
var _touch_enabled := MobilePlatform.uses_touch()
## On a desktop platform (mouse and keyboard by default) the controls follow
## the pointer actually in use: the first real screen touch turns on the touch
## controls, and the next real mouse movement turns them off again. Phones
## and tablets always use touch.
var follow_pointer_kind := not MobilePlatform.uses_touch()
var _touch_hardware_quarantine: Dictionary = {}
## The headset rig when Explore runs in VR (first person); null otherwise.
var vr_rig: VrPlayerRig

func _enter_tree() -> void:
	# The corner minimap reads the player's position and heading from here.
	add_to_group(MiniMap.EXPLORE_MARKER_GROUP)

## Where the player is for the minimap: the occupied actor's map position
## (x,z) and its heading on the map plane, or {} outside a session.
func minimap_marker() -> Dictionary:
	if not _active or not is_instance_valid(occupied) or not occupied.is_inside_tree(): return {}
	var at := occupied.global_position
	var forward := occupied.global_basis*Vector3.FORWARD
	var heading := Vector2(forward.x,forward.z)
	if heading.length_squared() < 1e-6 and is_instance_valid(camera_rig): heading = Vector2(-sin(camera_rig.yaw),-cos(camera_rig.yaw))
	return {"position":Vector2(at.x,at.z),"heading":heading.normalized()}

func _ready() -> void:
	Input.joy_connection_changed.connect(_on_gamepad_connection_changed)


func bind(value: CityView3D, interface: ExploreHUD, simulation: Simulation = null) -> void:
	_simulation = simulation
	if is_instance_valid(view) and view.geometry_rebuilt.is_connected(_on_geometry_rebuilt):
		view.geometry_rebuilt.disconnect(_on_geometry_rebuilt)
	if view != value: _free_retained_world()
	view = value
	hud = interface
	view.geometry_rebuilt.connect(_on_geometry_rebuilt)
	hud.resume_requested.connect(resume)
	hud.menu_requested.connect(pause)
	hud.navigation.toggle_requested.connect(toggle_navigation)
	hud.touch_input_canceled.connect(cancel_touch_input)
	hud.set_touch_controls_enabled(_touch_enabled)
	hud.recover_requested.connect(recover)
	hud.return_requested.connect(func() -> void:
		_exit_message = ""
		return_requested.emit())
	hud.recenter_requested.connect(func() -> void:
		if is_instance_valid(camera_rig): camera_rig.recenter())
	hud.camera_view_selected.connect(_set_camera_view)

func _set_camera_view(value: int) -> void:
	if not _active or vr_rig != null or not is_instance_valid(camera_rig): return
	camera_rig.set_view_mode(value)
	hud.set_camera_view(camera_rig.view_mode)

func enter(city: City, origin: Vector3, at_house: bool = false) -> bool:
	var start := _enter
	return start.call(city, origin, at_house, null)


func enter_during_loading(city: City, origin: Vector3, at_house: bool, budget: LoadBudget) -> bool:
	return await _enter(city, origin, at_house, budget)


func _enter(city: City, origin: Vector3, at_house: bool, budget: LoadBudget) -> bool:
	if _active or city == null or city != view.city or not origin.is_finite(): return false
	_house = ExploreMayorsHouse.find(city)
	var road_cells := _entry_road_cells(origin)
	if road_cells.is_empty() and not (at_house and not _house.is_empty()): return false
	if budget != null: await budget.stage("Reading the street network")
	var snapshot := await view.traversal_snapshot_during_loading(budget) if budget != null else view.traversal_snapshot()
	if snapshot.chunks.is_empty(): return false
	traversal = _acquire_world(city)
	if budget != null:
		await budget.stage("Preparing walking and driving surfaces")
		await traversal.rebuild_during_loading(snapshot.chunks, snapshot.networks, snapshot.revision, budget)
	else:
		traversal.rebuild(city,snapshot.chunks,snapshot.networks,snapshot.revision)
	var pose := _house_pose(ExploreMayorsHouse.pose(_house,ExploreMayorsHouse.layout().walk),ExploreActorProfile.shape(0)) if at_house and not _house.is_empty() else {}
	var house_fallback := at_house and pose.is_empty()
	if pose.is_empty(): pose = _road_entry_pose(road_cells,origin)
	if pose.is_empty():
		_message = "No safe outdoor road is available for Explore mode."
		_clear_actors()
		return false
	pedestrian = _make_actor(0,pose.transform)
	pedestrian.call("set_character",pedestrian_character)
	occupied = pedestrian
	transit_service = ExploreTransitService.new()
	view.world.add_child(transit_service)
	transit_service.bind(view,traversal,pedestrian)
	pedestrian.transit_support = transit_service
	resort_service = ExploreResortService.new()
	resort_service.name = "ExploreResorts"
	view.world.add_child(resort_service)
	resort_service.bind(view,traversal,pedestrian,hud,_simulation)
	resort_service.table_requested.connect(_on_casino_table)
	resort_service.ejected.connect(func(reason: String) -> void: _message = reason)
	resort_service.moved.connect(func() -> void:
		_last_safe[pedestrian.get_instance_id()] = pedestrian.global_transform
		if is_instance_valid(camera_rig): camera_rig.recenter())
	mode = ExploreActorProfile.Mode.WALK
	_message = ""
	_exit_message = ""
	_manual_pause = false
	_resume_when_unblocked = false
	_create_house_vehicles()
	if house_fallback: _message = "The Mayor's House has no safe walking space. Starting on a street near the current view instead."
	camera_rig = CityExploreCamera3D.new()
	view.world.add_child(camera_rig)
	camera_rig.recovery_requested.connect(func() -> void: _pending_recovery = true)
	camera_rig.configure_target(occupied,mode)
	hud.set_camera_view(camera_rig.view_mode)
	camera_rig.update_follow(0)
	if budget != null:
		await view.set_exploration_camera_during_loading(camera_rig.camera, budget)
	else:
		view.set_exploration_camera(camera_rig.camera)
	view.traffic.set_detail_enabled(true)
	_traffic_bodies = ExploreTrafficBodies.new()
	_traffic_bodies.name = "ExploreTrafficBodies"
	view.world.add_child(_traffic_bodies)
	_traffic_bodies.bind(view.traffic)
	mayhem = ExploreMayhem.new()
	view.world.add_child(mayhem)
	mayhem.bind(view.traffic,pedestrian as ExplorePedestrian)
	mayhem.audio = audio
	if view.feedback != null: view.feedback.set_exploring(true)
	_active = true
	_sync_traffic_collision()
	_suspended = false
	_arming = true
	_arm_touch_hardware(false)
	_held.clear()
	_edges.clear()
	_last_safe[pedestrian.get_instance_id()] = pedestrian.global_transform
	hud.show_session(true)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if _touch_enabled else Input.MOUSE_MODE_CAPTURED
	if not mod_packs.is_empty():
		mod_service = ExploreModService.new()
		mod_service.bind(self,mod_packs,mod_progress)
		mod_service.enter()
	active_changed.emit(true)
	_publish_status()
	return true

## Reuse the retained world only for the same view tree and the same City
## object; any other retained projection is stale and is released here.
func _acquire_world(city: City) -> CityTraversalWorld3D:
	var world := _retained_world
	_retained_world = null
	if is_instance_valid(world) and world.get_parent() == view.world and _retained_world_city == city.get_instance_id():
		return world
	if is_instance_valid(world): world.free()
	world = CityTraversalWorld3D.new()
	world.name = "TraversalWorld"
	view.world.add_child(world)
	_retained_world_city = city.get_instance_id()
	return world

func _free_retained_world() -> void:
	if is_instance_valid(_retained_world): _retained_world.free()
	_retained_world = null
	_retained_world_city = 0

## The idle projection is a cache; a low-memory warning outside a session
## releases it, and the next entry simply rebuilds it from the city. During a
## session the casino halls the player is not in go; they too are built on use.
func _notification(what: int) -> void:
	if what != NOTIFICATION_OS_MEMORY_WARNING: return
	if not _active: _free_retained_world()
	elif is_instance_valid(resort_service): resort_service.release_unoccupied()

func _entry_road_cells(origin: Vector3) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	var graph: CityTrafficGraph = view.traffic.graph
	graph.refresh()
	# has_cell includes isolated roads, crossings, bridges and highways. The
	# ambient traffic list only includes cells with reciprocal neighbors.
	for y: int in City.HEIGHT:
		for x: int in City.WIDTH:
			var cell := Vector2i(x,y)
			if graph.has_cell(cell,&"road"): cells.append(cell)
	var center := Vector2(origin.x,origin.z)
	cells.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := (Vector2(a)+Vector2(.5,.5)).distance_squared_to(center)
		var db := (Vector2(b)+Vector2(.5,.5)).distance_squared_to(center)
		return da<db if da!=db else a.y<b.y if a.y!=b.y else a.x<b.x)
	return cells

func _road_entry_pose(cells: Array[Vector2i], origin: Vector3) -> Dictionary:
	var no_exclusions: Array[RID] = []
	return _outdoor_road_pose(cells,origin,ExploreActorProfile.shape(ExploreActorProfile.Mode.WALK),no_exclusions)

## Nearest outdoor pavement pose whose full shape clears the physical world.
## Vehicles also try the road's own axis before the perpendicular heading.
func _outdoor_road_pose(cells: Array[Vector2i], origin: Vector3, shape: Shape3D, exclusions: Array[RID], vehicle: bool = false) -> Dictionary:
	var graph: CityTrafficGraph = view.traffic.graph
	var lift := shape.get_debug_mesh().get_aabb().size.y*.5
	var offsets: Array[Vector2] = [Vector2(.5,.5),Vector2(.25,.5),Vector2(.75,.5),
		Vector2(.5,.25),Vector2(.5,.75),Vector2(.35,.35),Vector2(.65,.35),Vector2(.35,.65),Vector2(.65,.65),
		Vector2(.5,.08),Vector2(.5,.92),Vector2(.08,.5),Vector2(.92,.5)]
	for cell: Vector2i in cells:
		var samples := offsets.duplicate()
		if cell==Vector2i(floori(origin.x),floori(origin.z)):
			samples.push_front(Vector2(origin.x-cell.x,origin.z-cell.y))
		var yaws: Array[float] = [0.0]
		if vehicle:
			var across := false
			for next: Vector2i in graph.neighbors(cell,&"road"):
				if next.y==cell.y: across = true
				elif next.x==cell.x:
					across = false
					break
			yaws.assign([PI*.5,0.0] if across else [0.0,PI*.5])
		for offset: Vector2 in samples:
			var point := graph.point(cell,&"road",offset)
			# A tight height interval admits the rendered pavement, never a
			# terrain/verge fallback, building roof or a lower tunnel floor.
			var support := traversal.support_near(point+Vector3.UP*.002,.002,.006,exclusions)
			if support.is_empty(): continue
			var feet: Vector3 = support.position+Vector3.UP*.002
			if traversal.inside_road_tunnel(feet) or traversal.touches_water(feet): continue
			for yaw: float in yaws:
				var pose := Transform3D(Basis(Vector3.UP,yaw),feet)
				var shape_pose := pose
				shape_pose.origin.y += lift
				if traversal.has_clearance(shape_pose,shape,exclusions): return {"transform":pose}
	return {}

func _parking_pose(origin: Vector3, actor_mode: int) -> Dictionary:
	var exclusions: Array[RID] = []
	var pose := traversal.safe_pose(origin,actor_mode,exclusions)
	if pose.is_empty() or _parking_clears_actors(pose.transform,actor_mode): return pose
	# Same-call body creation can precede physics broadphase registration.
	# Keep world queries, and independently reserve existing actor bounds.
	for radius: int in range(1,17):
		for index: int in 16:
			var angle := TAU*float(index)/16.0
			var candidate := origin+Vector3(cos(angle),0,sin(angle))*(float(radius)*.5)
			var support := traversal.support_near(candidate,.045,8.0,exclusions)
			if support.is_empty(): continue
			var feet: Vector3 = support.position+Vector3.UP*.002
			if traversal.touches_water(feet) or feet.y>traversal.max_flight_y(): continue
			var at := Transform3D(Basis.IDENTITY,feet)
			if not _parking_clears_actors(at,actor_mode): continue
			if traversal.has_clearance(_shape_pose(at,actor_mode),ExploreActorProfile.shape(actor_mode),exclusions): return {"transform":at}
	return {}

func _parking_clears_actors(pose: Transform3D, actor_mode: int) -> bool:
	var shape := ExploreActorProfile.shape(actor_mode)
	var bounds: AABB = _shape_pose(pose,actor_mode)*shape.get_debug_mesh().get_aabb()
	if is_instance_valid(transit_service) and transit_service.network != null:
		for station: Dictionary in transit_service.network.stations:
			var platform: Vector3 = station.platform
			if Vector2(pose.origin.x-platform.x,pose.origin.z-platform.z).length()<.85: return false
	for actor: CharacterBody3D in _actors():
		if not is_instance_valid(actor): continue
		var other_pose := (actor as ExploreCar).collision_pose() if actor is ExploreCar else _actor_shape_pose(actor,actor.global_transform)
		var other_shape := _actor_shape(actor)
		var other_bounds: AABB = other_pose*other_shape.get_debug_mesh().get_aabb()
		if bounds.grow(.002).intersects(other_bounds): return false
	return true

func _make_actor(actor_mode: int, pose: Transform3D) -> CharacterBody3D:
	var actor: CharacterBody3D = ACTOR_SCRIPTS[actor_mode].new()
	actor.name = ["ExplorePedestrian","ExploreCar","ExploreHelicopter"][actor_mode]
	view.world.add_child(actor)
	actor.bind(traversal)
	if actor.has_signal("recovery_requested"):
		actor.connect("recovery_requested",func(reason: String) -> void:
			_recovery_needed(reason))
	if actor is ExplorePedestrian: actor.place(pose)
	else: actor.global_transform = pose
	_last_safe[actor.get_instance_id()] = pose
	return actor

## `reason` is either a sentence for the player or a short code. The recovery
## itself says what happened next, so of the codes only the city limits need
## words: an actor can rest there without being moved.
func _recovery_needed(reason: String) -> void:
	if reason == "bounds": _message = EDGE_MESSAGE
	elif reason.ends_with("."): _message = reason
	_pending_recovery = true

func is_active() -> bool: return _active
func is_suspended() -> bool: return _suspended

func set_pedestrian_character(value: String) -> void:
	pedestrian_character = value if value in ViewPreferences.EXPLORE_CHARACTERS else "woman"
	if is_instance_valid(pedestrian): pedestrian.call("set_character",pedestrian_character)

## Override hardware touch detection, for example from a player preference.
func set_touch_controls_enabled(on: bool) -> void:
	if _touch_enabled==on: return
	_touch_enabled=on
	_reset_input()
	if is_instance_valid(hud): hud.set_touch_controls_enabled(on)
	if _active: Input.mouse_mode=Input.MOUSE_MODE_VISIBLE if on or _suspended else Input.MOUSE_MODE_CAPTURED
	touch_controls_changed.emit(on)

func touch_controls_enabled() -> bool:
	return _touch_enabled


func using_walking_gamepad() -> bool:
	return mode == ExploreActorProfile.Mode.WALK and _gamepad_hint_device != -1

## Main passes every input event here first. Events the engine emulates
## (mouse from touch, touch from mouse) never switch the controls.
func note_pointer_event(event: InputEvent) -> void:
	if _gamepad_hint_device != -1 and event.device >= 0:
		if event is InputEventMouseMotion or ((event is InputEventKey or event is InputEventMouseButton or event is InputEventScreenTouch) and event.pressed):
			note_gamepad_input(-1)
	if not follow_pointer_kind or event.device==InputEvent.DEVICE_ID_EMULATION: return
	if event is InputEventScreenTouch and event.pressed and not _touch_enabled: set_touch_controls_enabled(true)
	elif event is InputEventMouseMotion and _touch_enabled: set_touch_controls_enabled(false)

func cancel_touch_input() -> void:
	_reset_input()

## Drop all held keys, edges and touch contacts. With touch controls on, keys
## still physically held must be released before they move the actor again.
func _reset_input(stop_actor: bool = true) -> void:
	_gamepad.reset()
	_arming = true
	_arm_touch_hardware()
	_held.clear()
	_edges.clear()
	if is_instance_valid(hud): hud.clear_touch_input()
	if stop_actor and is_instance_valid(occupied): occupied.stop_input()

## With touch controls, keyboard input comes from key events rather than
## polling. On a session transition, keys already held are quarantined until
## their release arrives, so a stale press cannot move the actor.
func _arm_touch_hardware(preserve_quarantine: bool = true) -> void:
	if not preserve_quarantine: _touch_hardware_quarantine.clear()
	if not _touch_enabled: return
	for key: int in controls.keys_for("Explore"):
		if bool(_held.get(key,false)) or Input.is_physical_key_pressed(key):
			_touch_hardware_quarantine[key]=true

## Suspend for a host reason (a menu, window, modal or lost focus). Escape
## pressed in this same input pass makes it a manual pause.
func suspend() -> void:
	if not _active: return
	_suspend(_escape_pressed)

## The player's own pause (Escape or the touch Menu). It stays paused until
## Resume, even after a notice that opens meanwhile is closed.
func pause() -> void:
	if not _active: return
	_suspend(true)

func _suspend(manual: bool, focus_resume: bool = true) -> void:
	var was_suspended := _suspended
	_suspended = true
	_escape_pressed = false
	if not was_suspended:
		_manual_pause = manual
		_resume_when_unblocked = false
		_suspended_at_frame = Engine.get_physics_frames()
	elif manual:
		_manual_pause = true
		_resume_when_unblocked = false
	_reset_input()
	# The stopped actor is what the HUD and sound hear while paused.
	if not was_suspended: _publish_status()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# A repeated suspension (for example a modal over the paused panel) never
	# takes keyboard focus from whatever opened.
	hud.set_suspended(true,focus_resume and not was_suspended)

func resume() -> void:
	if not _active: return
	if _suspended and window_open.is_valid() and bool(window_open.call()):
		_message = "Close the open window to resume Explore."
		_publish_status()
		return
	if is_instance_valid(hud.navigation) and hud.navigation.expanded: hud.set_navigation_expanded(false)
	if release_ui_focus.is_valid(): release_ui_focus.call()
	if input_blocked.is_valid() and bool(input_blocked.call()): return
	if mod_service == null and not mod_packs.is_empty():
		mod_service = ExploreModService.new()
		mod_service.bind(self,mod_packs,mod_progress)
		mod_service.enter()
	elif mod_service != null:
		mod_service.apply_configuration()
	_suspended = false
	_manual_pause = false
	_resume_when_unblocked = false
	_reset_input(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if _touch_enabled else Input.MOUSE_MODE_CAPTURED
	hud.set_suspended(false)

## For the host after a modal closes: resume now when the suspension was not
## the player's own pause and nothing else (a modal or Build window) holds
## input; otherwise stay paused exactly as the next physics tick would.
func resume_if_unblocked() -> void:
	if _active and _suspended: _check_auto_resume()

## While suspended: a modal that caused (or immediately followed) the
## suspension arms an automatic resume for the first tick after it closes.
func _check_auto_resume() -> void:
	if is_instance_valid(hud) and is_instance_valid(hud.navigation) and hud.navigation.expanded: return
	if _manual_pause or not modal_open.is_valid(): return
	if bool(modal_open.call()):
		if Engine.get_physics_frames()-_suspended_at_frame <= 2: _resume_when_unblocked = true
		return
	if not _resume_when_unblocked: return
	if window_open.is_valid() and bool(window_open.call()): return
	resume()

## Show `text` as Explore's transient message for `seconds` of play.
func show_message(text: String, seconds: float = MESSAGE_SECONDS) -> void:
	_message = text
	_message_hold = seconds if seconds != MESSAGE_SECONDS else 0.0
	_publish_status()

## Why the last session ended, when the controller ended it itself.
func last_exit_message() -> String:
	return _exit_message

## Return and clear the exit explanation so it is shown once.
func take_exit_message() -> String:
	var message := _exit_message
	_exit_message = ""
	return message

func _request_return(message: String) -> void:
	_message = message
	_exit_message = message
	return_requested.emit()

## Age transient feedback; a new message restarts its time.
func _tick_message(delta: float) -> void:
	if _message != _aged_message:
		_aged_message = _message
		_message_age = 0.0
		# A zoo plaque is longer than a status line; it stays up longer.
		_message_limit = _message_hold if _message_hold > 0.0 else MESSAGE_SECONDS
		_message_hold = 0.0
		return
	if _message.is_empty(): return
	_message_age += delta
	if _message_age >= _message_limit:
		_message = ""
		_aged_message = ""

func leave() -> void:
	if not _active: return
	_active = false
	_suspended = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_held.clear()
	_edges.clear()
	if is_instance_valid(hud): hud.clear_touch_input()
	view.clear_exploration_camera()
	if view.feedback != null: view.feedback.set_exploring(false)
	_clear_actors()
	hud.show_session(false)
	active_changed.emit(false)

func dispose() -> void:
	leave()
	_clear_actors()
	_free_retained_world()

func _clear_actors() -> void:
	_gamepad.reset()
	note_gamepad_input(-1)
	if is_instance_valid(view) and is_instance_valid(view.traffic):
		view.traffic.set_detail_enabled(false)
		view.traffic.set_explore_obstacles([])
	if is_instance_valid(_traffic_bodies): _traffic_bodies.free()
	_traffic_bodies = null
	# Everyone in pieces is whole again before the crowd is handed back.
	if is_instance_valid(mayhem):
		mayhem.clear()
		mayhem.free()
	mayhem = null
	_mouse_attack = false
	_mouse_weapon = false
	if mod_service != null:
		mod_service.leave("leave")
		_release_traffic_claim()
		mod_service.actors.release_detached()
		mod_service = null
	_release_traffic_claim()
	# Station/portal cut-outs restore their visuals now; the kept physical
	# world is brought up to date by the next entry's rebuild, before any query.
	if is_instance_valid(transit_service): transit_service.clear(false)
	if is_instance_valid(resort_service): resort_service.clear()
	if is_instance_valid(view): CityServiceParking.release(_service_claims,view.mesh_batches)
	if _drive_ins() != null: _drive_ins().release_claims()
	_casino_table = {}
	for actor: CharacterBody3D in _actors():
		if is_instance_valid(actor): actor.free()
	owned_vehicles.clear()
	_house.clear()
	for node: Node in [camera_rig,transit_service,resort_service]:
		if is_instance_valid(node): node.free()
	if is_instance_valid(traversal):
		if is_instance_valid(_retained_world) and _retained_world != traversal: _retained_world.free()
		_retained_world = traversal
		if is_instance_valid(view) and not view.keeps_explore_caches(): _free_retained_world()
	traversal = null
	camera_rig = null
	pedestrian = null
	car = null
	helicopter = null
	selected_vehicle = null
	transit_service = null
	resort_service = null
	occupied = null
	_last_safe.clear()
	_walked.clear()
	_marina_dock.clear()
	_revision_pending = false
	_pending_recovery = false
	_helicopter_in_flight = false

func handle_event(event: InputEvent, ui_blocked: bool = false) -> bool:
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		if is_instance_valid(hud): return hud.handle_touch_event(event,ui_blocked)
		return false
	if not _active: return false
	if _touch_enabled and event.device==InputEvent.DEVICE_ID_EMULATION and (event is InputEventMouseMotion or event is InputEventMouseButton): return not _suspended
	if event is InputEventKey:
		if handle_navigation_key(event): return true
		if event.pressed and not event.echo and event.keycode == KEY_ESCAPE and not _suspended: _escape_pressed = true
		var code: int = ControlBindings.event_code(event)
		if code not in controls.keys_for("Explore"): return code in controls.keys_for("Build")
		if event.pressed and (event.ctrl_pressed or event.meta_pressed or event.alt_pressed): return false
		if _touch_enabled:
			if not event.pressed: _touch_hardware_quarantine.erase(code)
			if _suspended or event.echo:
				if _suspended and event.pressed: _touch_hardware_quarantine[code]=true
				return true
			if _touch_hardware_quarantine.has(code): return true
		if _suspended or event.echo: return true
		if event.pressed and not bool(_held.get(code,false)): _edges[code] = true
		_held[code] = event.pressed
		return true
	if event is InputEventMouseMotion and not _suspended:
		camera_rig.orbit(event.screen_relative,hud.sensitivity,hud.invert_y)
		return true
	return false

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and handle_event(event):
		get_viewport().set_input_as_handled()

## With the mouse captured for looking, a left click swings the held weapon
## and the wheel switches weapons. Read before the GUI, which has no pointer
## position to act on while captured.
func _input(event: InputEvent) -> void:
	if event is InputEventJoypadMotion or event is InputEventJoypadButton:
		if _handle_gamepad(event): get_viewport().set_input_as_handled()
		return
	if not event is InputEventMouseButton or not _active or _suspended or _touch_enabled: return
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED: return
	var button := event as InputEventMouseButton
	if not button.pressed: return
	if button.button_index == MOUSE_BUTTON_LEFT: _mouse_attack = true
	elif button.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]: _mouse_weapon = true
	else: return
	get_viewport().set_input_as_handled()

## Modal UI owns the pad while paused. OpenXR supplies its own controllers.
func _handle_gamepad(event: InputEvent) -> bool:
	if not _active or _suspended or vr_rig != null: return false
	if input_blocked.is_valid() and input_blocked.call(): return false
	if event is InputEventJoypadMotion:
		if not _gamepad.motion(event): return false
		if StandardGamepad.is_actuated(event): note_gamepad_input(event.device)
		return true
	if event.button_index not in [JOY_BUTTON_A, JOY_BUTTON_X, JOY_BUTTON_Y, JOY_BUTTON_LEFT_STICK,
			JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER] or not _gamepad.button(event): return false
	if event.pressed: note_gamepad_input(event.device)
	return true


func note_gamepad_input(device: int) -> void:
	if _gamepad_hint_device == device: return
	_gamepad_hint_device = device
	if is_instance_valid(hud): hud.set_gamepad_active(device != -1)


func _gamepad_frame(delta: float) -> ExploreInputFrame:
	var frame := ExploreInputFrame.idle()
	frame.move = _gamepad.stick(JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y)
	frame.interact = _gamepad.take_press(JOY_BUTTON_A)
	var trigger := _gamepad.trigger(JOY_AXIS_TRIGGER_RIGHT) - _gamepad.trigger(JOY_AXIS_TRIGGER_LEFT)
	var west_pressed := _gamepad.take_press(JOY_BUTTON_X)
	var attack := _gamepad.take_press(JOY_BUTTON_RIGHT_SHOULDER)
	var next_weapon := _gamepad.take_press(JOY_BUTTON_LEFT_SHOULDER)
	match mode:
		ExploreActorProfile.Mode.WALK:
			frame.sprint = _gamepad.held(JOY_BUTTON_LEFT_STICK)
			frame.jump = west_pressed
			frame.attack = attack
			frame.next_weapon = next_weapon
		ExploreActorProfile.Mode.DRIVE:
			if not is_zero_approx(trigger): frame.move.y = -trigger
			frame.brake = _gamepad.held(JOY_BUTTON_X)
		ExploreActorProfile.Mode.FLY:
			frame.vertical = trigger
	var look := _gamepad.stick(JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y)
	if look != Vector2.ZERO: camera_rig.orbit(look * (620.0 * delta), hud.sensitivity, hud.invert_y)
	if _gamepad.take_press(JOY_BUTTON_Y):
		_set_camera_view((camera_rig.view_mode + 1) % CityExploreCamera3D.VIEW_NAMES.size())
	return frame


func _on_gamepad_connection_changed(device: int, connected: bool) -> void:
	if connected: return
	if device == _gamepad.device: _gamepad.reset()
	if device == _gamepad_hint_device: note_gamepad_input(-1)


func _physical_keys() -> Dictionary:
	if Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_META) or Input.is_key_pressed(KEY_ALT): return {}
	var keys := _held.duplicate()
	for key: int in controls.keys_for("Explore"):
		if Input.is_physical_key_pressed(key): keys[key] = true
	return keys

func _physics_process(delta: float) -> void:
	if not _active: return
	_escape_pressed = false
	if not _suspended and input_blocked.is_valid() and bool(input_blocked.call()):
		_suspend(false,false)
		if modal_open.is_valid() and bool(modal_open.call()): _resume_when_unblocked = true
		return
	if _suspended:
		_check_auto_resume()
		if _suspended:
			if mod_service != null: mod_service.step(0,true)
			if vr_rig != null: vr_rig.poll_paused(self)
			return
	_tick_message(delta)
	if not _reconcile_revision(): return
	if mod_service != null: mod_service.step(delta,false)
	if _pending_recovery:
		_pending_recovery = false
		if not _recover_nearby(): return
	var keys := _held.duplicate() if _touch_enabled else _physical_keys()
	if _arming and not _touch_enabled:
		var released := true
		for key: int in controls.keys_for("Explore"):
			if bool(keys.get(key,false)): released = false
		_edges.clear()
		# Keys held since before a boarding, pause or entry move nothing until
		# every one is up; Explore itself keeps running meanwhile.
		if released: _arming = false
		else: keys = {}
	var frame := ExploreInputFrame.from_keys(keys,_edges,controls)
	if _touch_enabled:
		if not _touch_hardware_quarantine.is_empty(): frame=ExploreInputFrame.idle()
		frame=ExploreInputFrame.combined(frame,hud.touch_controls.sample_frame())
		var look: Vector2= hud.touch_controls.take_look_delta()
		if look!=Vector2.ZERO: camera_rig.orbit(look,hud.sensitivity,hud.invert_y)
	if _touch_hardware_quarantine.is_empty() and controls.held(_edges,&"explore_camera"):
		_set_camera_view((camera_rig.view_mode + 1) % CityExploreCamera3D.VIEW_NAMES.size())
	_edges.clear()
	frame.attack = frame.attack or _mouse_attack
	frame.next_weapon = frame.next_weapon or _mouse_weapon
	_mouse_attack = false
	_mouse_weapon = false
	if _gamepad.device != -1:
		frame = ExploreInputFrame.combined(frame, _gamepad_frame(delta))
	if vr_rig != null: frame = ExploreInputFrame.combined(frame,vr_rig.apply_input(self))
	if frame.interact:
		var applied_gamepad := _gamepad.device != -1
		var previous_mode := mode
		request_interaction()
		if _suspended: return
		if mode != previous_mode:
			if _touch_enabled or applied_gamepad: frame = ExploreInputFrame.idle()
			_gamepad.reset()
	if not _active: return
	_handle_mayhem_input(frame)
	if is_instance_valid(transit_service): transit_service.step(delta,pedestrian)
	if is_instance_valid(resort_service): resort_service.step(delta,pedestrian)
	# On a casino floor the weapons reach its visitors as well as the street.
	if is_instance_valid(mayhem): mayhem.indoor = resort_service.patrons_inside() if is_instance_valid(resort_service) else null
	# Before traffic bodies are placed: anyone a moving vehicle is about to hit
	# pops apart and loses their body, so the vehicle drives through.
	if is_instance_valid(mayhem): mayhem.vehicle_hits(occupied,delta)
	_sync_traffic_collision()
	# The walker holds still while a resort door fades.
	if not (is_instance_valid(resort_service) and resort_service.is_transitioning()): occupied.step(frame,camera_rig.yaw,delta)
	if is_instance_valid(mayhem): mayhem.step(delta,occupied == pedestrian)
	if occupied is ExploreHelicopter:
		if occupied.landed(): _helicopter_in_flight = false
		elif frame.vertical > 0: _helicopter_in_flight = true
		if occupied.barrier == &"water":
			# Held above water it is flying, even when it taxied off a shore.
			if not occupied.landed(): _helicopter_in_flight = true
			_message = "The helicopter cannot land on water."
		elif occupied.barrier == &"edge": _message = EDGE_MESSAGE
	elif occupied == pedestrian:
		if pedestrian.barrier == &"edge": _message = EDGE_MESSAGE
		elif pedestrian.barrier == &"water": _message = "The water is too deep to walk into."
	if not _valid_actor(occupied):
		if not _recover_nearby(): return
	elif occupied.landed():
		_last_safe[occupied.get_instance_id()] = occupied.global_transform
		if occupied == pedestrian: _remember_walk(occupied.global_transform)
	var transit_status: Dictionary=transit_service.status() if is_instance_valid(transit_service) else {}
	_update_camera_space(transit_status)
	camera_rig.update_follow(delta)
	view.set_explore_indoors(camera_rig.interior_active or (is_instance_valid(resort_service) and resort_service.is_inside()))
	if vr_rig != null: vr_rig.follow(self,delta)
	_publish_status(transit_status)

## Weapons are for walking: switching names the new one; a swing needs one
## in hand, and asks for one the first time the hands are empty.
func _handle_mayhem_input(frame: ExploreInputFrame) -> void:
	if not is_instance_valid(mayhem) or occupied != pedestrian: return
	if frame.next_weapon:
		var weapon_name := mayhem.cycle_weapon()
		if mayhem.weapon == ExploreWeapons.Kind.NONE: _message = "Weapon put away."
		elif _gamepad_hint_device != -1: _message = "%s: %s to swing, %s to switch." % [weapon_name,InputDevice.pad_label(&"attack").to_lower(),InputDevice.pad_label(&"next_weapon").to_lower()]
		elif _touch_enabled: _message = "%s: tap %s to swing, %s for another." % [weapon_name,_touch_caption(&"attack"),_touch_caption(&"weapon")]
		else: _message = "%s: %s or click to swing, %s or the wheel to switch." % [weapon_name,_key_name(&"attack"),_key_name(&"next_weapon")]
	if frame.attack and not mayhem.attack(camera_rig.yaw) and mayhem.weapon == ExploreWeapons.Kind.NONE:
		if _gamepad_hint_device != -1: _message = "Empty hands. Press the %s to pick a weapon." % InputDevice.pad_label(&"next_weapon").to_lower()
		elif _touch_enabled: _message = "Empty hands. Tap %s to pick a weapon." % _touch_caption(&"weapon")
		else: _message = "Empty hands. Press %s or turn the wheel to pick a weapon." % _key_name(&"next_weapon")

## What the on-screen button says now; phones and tablets word some differently.
func _touch_caption(action: StringName) -> String:
	return (hud.touch_controls.get_node("Touch"+String(action).capitalize()) as Button).text

func _key_name(action: StringName) -> String:
	return controls.caption(action,0)

func _reconcile_revision() -> bool:
	if not _revision_pending: return true
	# Geometry edits must invalidate driving before this physics tick, even
	# when Main's ambient presentation refresh has not run yet.
	var traffic: Node3D = view.get("traffic")
	if traffic != null: traffic.graph.refresh()
	_house = ExploreMayorsHouse.find(view.city)
	for vehicle: CharacterBody3D in _vehicles():
		if vehicle is ExploreCar: vehicle.driveway = _house
	CityServiceParking.rebind(_service_claims,view.buildings,view.mesh_batches)
	var snapshot := view.traversal_snapshot()
	if is_instance_valid(transit_service):
		transit_service.refresh_geometry()
		if is_instance_valid(transit_service.world): snapshot = transit_service.world.apply_physical_projection(snapshot)
	if is_instance_valid(resort_service): resort_service.refresh_geometry()
	traversal.rebuild(view.city,snapshot.chunks,snapshot.networks,snapshot.revision)
	_revision_pending = false
	# A hall that closed around the walker: check the real outdoor pose now
	# that the physical world shows the edited city, else go to a road.
	if is_instance_valid(resort_service) and resort_service.ejection_pending() and not resort_service.settle_ejection():
		if occupied == pedestrian and not _recover_to_road():
			_request_return("No safe place remains. Returning to Build.")
			return false
	for actor: CharacterBody3D in _actors():
		var invalid_manual_route: bool = actor == occupied and actor is ExploreRouteVehicle and is_instance_valid(transit_service) and transit_service.manual_route_invalidated
		if is_instance_valid(actor) and (invalid_manual_route or not _valid_actor(actor,true)):
			if not _recover_actor(actor):
				_request_return("The city changed and this route is no longer safe.")
				return false
	return true

func _valid_actor(actor: CharacterBody3D, check_obstruction: bool = false) -> bool:
	var feet: Vector3 = actor.feet_position()
	if not feet.is_finite() or feet.x < 0 or feet.z < 0 or feet.x >= City.WIDTH or feet.z >= City.HEIGHT: return false
	if actor == pedestrian and is_instance_valid(resort_service) and resort_service.contains(feet): return true
	if actor == pedestrian and is_instance_valid(transit_service) and transit_service.contains(feet): return true
	if actor is ExploreRouteVehicle: return actor.has_support()
	if feet.y < -1 or feet.y > traversal.max_flight_y()+.01 or traversal.touches_water(feet): return false
	var actor_mode := _actor_mode(actor)
	if check_obstruction:
		var clearance_pose := (actor as ExploreCar).collision_pose() if actor is ExploreCar else _shape_pose(actor.global_transform,actor_mode)
		clearance_pose.origin.y += .002
		if not traversal.has_clearance(clearance_pose,_actor_shape(actor),[actor.get_rid()]): return false
	# Parked aircraft and newly occupied aircraft must prove support. Only a
	# flight actually started by the occupied actor can survive without a floor.
	if actor_mode == 2 and actor == occupied and _helicopter_in_flight and not actor.landed(): return true
	# A jump can temporarily be unsupported while gravity returns it to its floor.
	if actor_mode == 0 and actor.velocity.y != 0: return true
	if actor is ExploreCar:
		var road := actor as ExploreCar
		if not road.on_drivable_ground(): return false
		return road.has_support()
	if actor is ExploreHelicopter: return (actor as ExploreHelicopter).has_support()
	return not traversal.support_near(feet,.045,.12,[actor.get_rid()]).is_empty()

func _actor_mode(actor: CharacterBody3D) -> int:
	if actor is ExploreHelicopter: return 2
	if actor is ExploreCar or actor is ExploreRouteVehicle: return 1
	return 0

func _actor_shape(actor: CharacterBody3D) -> Shape3D:
	if actor.has_method("collision_shape"): return actor.collision_shape()
	return ExploreActorProfile.shape(_actor_mode(actor))

func _shape_pose(pose: Transform3D, actor_mode: int) -> Transform3D:
	pose.origin += pose.basis*Vector3.UP*float(ExploreActorProfile.geometry(actor_mode).foot_offset)
	return pose

## The visible Recover action always lands on outdoor pavement, using the same
## road search as Explore entry. A road vehicle or helicopter that fits stays
## occupied; otherwise the player leaves it and stands on the nearest road.
func recover() -> bool:
	if not _active or not is_instance_valid(occupied): return false
	# Recover is also available while suspended, before the next actor tick.
	if not _reconcile_revision():
		_publish_status()
		return false
	var ok := _recover_to_road()
	if ok: _message = "Recovered to the nearest outdoor road."
	else: _request_return("No outdoor road remains. Returning to Build.")
	_publish_status()
	return ok

## Automatic recovery after an invalid pose keeps the nearest supported floor.
func _recover_nearby() -> bool:
	var ok := _recover_actor(occupied)
	if ok: _message = "Moved you back to safe ground."
	else: _request_return("No safe place remains. Returning to Build.")
	_publish_status()
	return ok

const VEHICLE_ROAD_CELLS := 64

func _recover_to_road() -> bool:
	var origin: Vector3 = occupied.global_position
	var cells := _entry_road_cells(origin)
	if occupied is ExploreCar or occupied is ExploreHelicopter:
		var exclusions: Array[RID] = [occupied.get_rid()]
		var nearby: Array[Vector2i] = cells.slice(0,VEHICLE_ROAD_CELLS)
		var pose := _outdoor_road_pose(nearby,origin,_actor_shape(occupied),exclusions,true)
		if not pose.is_empty():
			_apply_safe_actor_pose(occupied,pose.transform)
			if occupied is ExploreHelicopter: _helicopter_in_flight = false
			_last_safe[occupied.get_instance_id()] = occupied.global_transform
			_reset_recovered_input()
			return true
	var walker_exclusions: Array[RID] = [pedestrian.get_rid()]
	var walk := _outdoor_road_pose(cells,origin,ExploreActorProfile.shape(ExploreActorProfile.Mode.WALK),walker_exclusions)
	if walk.is_empty(): return false
	pedestrian.clear_support_frame()
	if occupied == pedestrian:
		_apply_safe_actor_pose(pedestrian,walk.transform)
	else:
		var vehicle := occupied
		_leave_vehicle(walk.transform)
		pedestrian.stop_input()
		# A vehicle left off the road still needs its own supported parking.
		if is_instance_valid(vehicle) and not _valid_actor(vehicle): _recover_actor(vehicle)
		camera_rig.configure_target(occupied,mode)
	_last_safe[pedestrian.get_instance_id()] = pedestrian.global_transform
	_reset_recovered_input()
	return true

func _reset_recovered_input() -> void:
	_gamepad.reset()
	_held.clear()
	_edges.clear()
	_arming = true
	if _touch_enabled: cancel_touch_input()

func _recover_actor(actor: CharacterBody3D) -> bool:
	if actor is ExploreCar and actor.kind != &"mayormobile" and actor.route_graph != null:
		var traffic: Node3D = view.get("traffic")
		if traffic == null: return false
		var route: Dictionary = traffic.get_drive_route(actor.kind,actor.global_position)
		for point: Vector3 in route.get("points",[]):
			var support := traversal.support_near(point,.1,.2,[actor.get_rid()])
			if support.is_empty(): continue
			var pose := Transform3D(Basis.IDENTITY,support.position+Vector3.UP*.002)
			if traversal.has_clearance(_actor_shape_pose(actor,pose),_actor_shape(actor),[actor.get_rid()]):
				actor.apply_safe_pose(pose)
				return true
		return false
	if actor is ExploreRouteVehicle:
		var traffic: Node3D = view.get("traffic")
		if traffic == null: return false
		if actor.kind == &"subway" and is_instance_valid(transit_service):
			var route: Dictionary = transit_service.prepare_drive_route(actor.global_position,true)
			if route.is_empty(): return false
			route["transit"] = true
			return actor.configure(actor.kind,transit_service.network,route)
		var route: Dictionary = traffic.get_drive_route(actor.kind,actor.global_position)
		var configured: bool = actor.configure(actor.kind,traffic.graph,route)
		if configured and actor.kind == &"train" and is_instance_valid(transit_service): transit_service.begin_surface_drive_route(route.get("cells",[]))
		return configured
	if actor == pedestrian and is_instance_valid(resort_service):
		var hall_pose: Dictionary = resort_service.recover_pose(actor.global_position)
		if not hall_pose.is_empty():
			actor.clear_support_frame()
			_apply_safe_actor_pose(actor,hall_pose.transform)
			return true
	if actor == pedestrian and is_instance_valid(transit_service):
		var transit_pose: Dictionary = transit_service.recover_pose(actor.global_position)
		if not transit_pose.is_empty():
			actor.clear_support_frame()
			_apply_safe_actor_pose(actor,transit_pose.transform)
			return true
	var actor_mode := _actor_mode(actor)
	var origin: Vector3 = actor.global_position
	var minimum_normal_y := cos(actor.floor_max_angle) if actor is ExploreCar else CityTraversalWorld3D.MIN_NORMAL_Y
	var returns: Array[Transform3D] = []
	var saved: Variant = _last_safe.get(actor.get_instance_id())
	if saved is Transform3D: returns.append(saved)
	if actor == pedestrian:
		for index: int in range(_walked.size()-1,-1,-1):
			var gap := _walked[index].origin-origin
			if Vector2(gap.x,gap.z).length() < 1.0: returns.append(_walked[index])
	for candidate: Transform3D in returns:
		var checked := _safe_return(actor,candidate,minimum_normal_y)
		if checked.is_empty(): continue
		_apply_safe_actor_pose(actor,checked.transform)
		if actor is ExploreHelicopter: _helicopter_in_flight = false
		_last_safe[actor.get_instance_id()] = checked.transform
		return true
	var pose: Dictionary = traversal.safe_pose(origin,actor_mode,[actor.get_rid()],_actor_shape(actor),minimum_normal_y)
	if pose.is_empty(): return false
	if not traversal.has_clearance(_actor_shape_pose(actor,pose.transform),_actor_shape(actor),[actor.get_rid()]): return false
	_apply_safe_actor_pose(actor,pose.transform)
	if actor is ExploreHelicopter: _helicopter_in_flight = false
	_last_safe[actor.get_instance_id()] = actor.global_transform
	return true

## `pose` settled on the floor as it is now, or {} when it is no longer dry,
## supported and clear.
func _safe_return(actor: CharacterBody3D, pose: Transform3D, minimum_normal_y: float) -> Dictionary:
	var support: Dictionary = traversal.support_near(pose.origin,.045,.08,[actor.get_rid()],minimum_normal_y)
	if support.is_empty(): return {}
	if actor is ExploreCar: pose.basis = Basis(Vector3.UP,pose.basis.get_euler().y)
	var heights: Array[float] = [support.position.y+.002]
	# On a slope a round-bottomed walker rests above the floor under its centre,
	# where the settled height may be under water and is inside the hill. The
	# lift keeps the clearance query off the ground it stands on.
	if actor == pedestrian and pose.origin.y > heights[0] and pose.origin.y+.002-support.position.y <= .048: heights.append(pose.origin.y+.002)
	for height: float in heights:
		pose.origin.y = height
		if traversal.touches_water(pose.origin-(Vector3.UP*.002 if actor == pedestrian else Vector3.ZERO)): continue
		if actor is ExploreCar and actor.kind == &"mayormobile" and traversal.touches_water_footprint(_actor_shape_pose(actor,pose),actor.vehicle_size()): continue
		if traversal.has_clearance(_actor_shape_pose(actor,pose),_actor_shape(actor),[actor.get_rid()]): return {"transform":pose}
	return {}

func _remember_walk(pose: Transform3D) -> void:
	if not _walked.is_empty():
		var gap := pose.origin.distance_to(_walked[-1].origin)
		if gap < WALKED_STEP: return
		# A lift, a train ride or a boarding, not a walk.
		if gap > WALKED_STEP*4.0: _walked.clear()
	_walked.append(pose)
	if _walked.size() > WALKED_POSES: _walked.pop_front()

func _actor_shape_pose(actor: CharacterBody3D, pose: Transform3D) -> Transform3D:
	var shape := _actor_shape(actor)
	pose.origin += pose.basis*Vector3.UP*shape.get_debug_mesh().get_aabb().size.y*.5
	return pose

func _apply_safe_actor_pose(actor: CharacterBody3D, pose: Transform3D) -> void:
	if actor is ExploreCar:
		(actor as ExploreCar).apply_safe_pose(pose)
	else:
		actor.global_transform = pose
		actor.stop_input()

func request_interaction() -> bool:
	if not _active or _suspended: return false
	if mode == 0:
		if is_instance_valid(resort_service):
			# On a casino floor only the door and the tables respond; elevators,
			# marinas, parked and ambient vehicles are never reachable from here.
			if resort_service.is_transitioning(): return false
			if resort_service.is_inside():
				var used := resort_service.interact(pedestrian.global_position)
				_publish_status()
				return used
		var vehicle := _vehicle_in_reach()
		var stadium := _nearby_stadium(vehicle)
		if not stadium.is_empty() and bool(stadium_requested.call(stadium.anchor)): return true
		# Otherwise a vehicle within reach wins over doors, lifts and marinas, so a
		# building entrance beside the street never stops the player getting in.
		# A pack's interaction answers first only when it is the nearer of the two.
		if not vehicle.is_empty() and _mod_interaction(vehicle).is_empty(): return _enter_vehicle(vehicle)
		if is_instance_valid(transit_service) and transit_service.interact_elevator():
			_publish_status()
			return true
		if is_instance_valid(resort_service):
			var resort := ResortAccess.nearby(view.city,pedestrian.global_position)
			if not resort.is_empty():
				var entered := resort_service.enter(resort)
				_publish_status()
				return entered
		var marina := MarinaAccess.nearby(view.city,pedestrian.global_position)
		if not marina.is_empty(): return _board_marina(marina)
		if mod_service != null and mod_service.activate_interaction(): return true
		if not vehicle.is_empty(): return _enter_vehicle(vehicle)
		var exhibit := _zoo_exhibit()
		if not exhibit.is_empty():
			_message = view.zoo.perform(exhibit)
			if not _message.is_empty():
				_message_hold = PLAQUE_SECONDS
				# Reading the same plaque again restarts its time.
				_aged_message = ""
			_publish_status()
			return true
		_message = "Walk closer to a vehicle to get in."
		_publish_status()
		return false
	else:
		if absf(float(occupied.speed())) >= .01 or (mode == 2 and not occupied.landed()):
			_message = "Land and stop before exiting." if mode == 2 else "Stop before exiting."
			return false
		var exit_pose := _exit_pose()
		if exit_pose.is_empty():
			_message = "There is no clear place to exit."
			return false
		_leave_vehicle(exit_pose.transform)
	_message = ""
	_edges.clear()
	if _touch_enabled: cancel_touch_input()
	camera_rig.configure_target(occupied,mode)
	_publish_status()
	return true

func _leave_vehicle(pose: Transform3D) -> void:
	occupied.stop_input()
	if occupied is ExploreHelicopter: _helicopter_in_flight = false
	var ended_rail_drive: bool = occupied is ExploreRouteVehicle and occupied.kind in [&"train",&"subway"]
	var claimed_here := not _traffic_claim.is_empty() and (_claimed_vehicle == occupied or not is_instance_valid(_claimed_vehicle))
	# A borrowed traffic vehicle stays parked exactly where it stopped, still held
	# from traffic, until another vehicle replaces it or Explore ends. Scripted
	# (mod) vehicles and rail drives go back to their owners straight away.
	var keep_parked := claimed_here and occupied == selected_vehicle and not ended_rail_drive and not occupied is ExploreHelicopter and not _claim_owned_by_mod()
	var returned_ambient := claimed_here and occupied == selected_vehicle and not keep_parked
	if claimed_here and not keep_parked: _release_traffic_claim()
	pedestrian.place(pose)
	pedestrian.collision_layer = ExploreActorProfile.ACTOR
	pedestrian.collision_mask = ExploreActorProfile.WORLD|ExploreActorProfile.ACTOR
	pedestrian.show()
	occupied = pedestrian
	mode = 0
	if (returned_ambient or ended_rail_drive) and is_instance_valid(selected_vehicle):
		_last_safe.erase(selected_vehicle.get_instance_id())
		selected_vehicle.free()
		selected_vehicle = null
	if ended_rail_drive and is_instance_valid(transit_service): transit_service.end_drive_route()

## The session's own car, helicopter or selected vehicle whose body is nearest
## the walker within ExploreActorProfile.VEHICLE_REACH, or null.
func _nearest_vehicle() -> CharacterBody3D:
	var nearest: CharacterBody3D
	var distance := ExploreActorProfile.VEHICLE_REACH
	if not is_instance_valid(pedestrian): return nearest
	for actor: CharacterBody3D in _vehicles():
		if not is_instance_valid(actor) or actor == occupied: continue
		var gap := _body_gap(actor,pedestrian.global_position)
		if gap <= distance:
			distance = gap
			nearest = actor
	return nearest

## Walker-to-body gap for a session vehicle, from its first enabled collider.
func _body_gap(actor: CharacterBody3D, feet: Vector3) -> float:
	for child: Node in actor.get_children():
		var collider := child as CollisionShape3D
		if collider == null or collider.disabled or collider.shape == null: continue
		var bounds: AABB
		if collider.shape is BoxShape3D:
			var size: Vector3 = (collider.shape as BoxShape3D).size
			bounds = AABB(-size*.5,size)
		else: bounds = collider.shape.get_debug_mesh().get_aabb()
		return ExploreActorProfile.reach_gap(feet,collider.global_transform,bounds)
	return INF

## What F would get into from where the walker stands: {"actor": a session
## vehicle} or {"traffic": an ambient/mod claim record}, each with "gap", for
## whichever body is nearest within VEHICLE_REACH. Indoors (stations, lifts,
## casino floors) nothing is in reach, whatever lies beyond the walls.
func _vehicle_in_reach() -> Dictionary:
	if mode != 0 or not is_instance_valid(pedestrian) or not pedestrian.visible: return {}
	var feet := pedestrian.global_position
	if is_instance_valid(transit_service) and transit_service.indoors(feet): return {}
	if is_instance_valid(resort_service) and resort_service.is_inside(): return {}
	var best: Dictionary = {}
	var gap := ExploreActorProfile.VEHICLE_REACH
	var own := _nearest_vehicle()
	if own != null:
		gap = _body_gap(own,feet)
		best = {"actor":own,"gap":gap}
	var service := CityServiceParking.nearest(view.buildings,feet,gap)
	if not service.is_empty() and (best.is_empty() or float(service.gap) < gap):
		best = service
		gap = float(service.gap)
	var drive_ins := _drive_ins()
	if drive_ins != null:
		var parked := drive_ins.nearest(feet,gap)
		if not parked.is_empty() and (best.is_empty() or float(parked.gap) < gap):
			best = parked
			gap = float(parked.gap)
	var traffic: Node3D = view.get("traffic") if is_instance_valid(view) else null
	if traffic != null and traffic.has_method("nearest_vehicle_by_body"):
		var ambient: Dictionary = traffic.nearest_vehicle_by_body(feet,gap)
		# A session vehicle keeps an exact tie.
		if not ambient.is_empty() and (best.is_empty() or float(ambient.gap) < gap): best = {"traffic":ambient,"gap":ambient.gap}
	return best

## The pack interaction Interact goes to ahead of `vehicle`, or {}. With no
## vehicle in reach, the nearest interaction in range answers. At a vehicle it
## answers only when its point is nearer the walker than the vehicle's body,
## so standing at a vehicle gets in and walking up to a character talks. An
## interaction a pack placed on that same vehicle always answers there.
func _mod_interaction(vehicle: Dictionary) -> Dictionary:
	if mod_service == null: return {}
	var entry := mod_service.api.interactions.nearby(mod_service.queries.player)
	if entry.is_empty() or vehicle.is_empty(): return entry
	var target: Dictionary = entry.target
	if vehicle.has("traffic") and target.has("id") and mod_service.actors._actors.has(target.id) and int(mod_service.actors._actors[target.id].record.id) == int(vehicle.traffic.id): return entry
	return entry if float(entry.distance)-ExploreActorProfile.WALK_RADIUS < float(vehicle.gap) else {}

func _enter_vehicle(target: Dictionary) -> bool:
	if target.has("traffic"): return _board_traffic(target.traffic)
	if target.has("service"): return _board_service(target.service)
	var nearest: CharacterBody3D = target.actor
	pedestrian.stop_input()
	pedestrian.clear_support_frame()
	pedestrian.hide()
	pedestrian.collision_layer = 0
	pedestrian.collision_mask = 0
	occupied = nearest
	mode = _actor_mode(nearest)
	_gamepad.reset()
	_message = ""
	_edges.clear()
	if _touch_enabled: cancel_touch_input()
	camera_rig.configure_target(occupied,mode)
	_sync_traffic_collision()
	_publish_status()
	return true

## Offer boarding beside the player's own vehicle, and beside any other
## vehicle that is nearer the walker than the stadium lot. The rest of the
## grounds still offer the match.
func _nearby_stadium(vehicle: Dictionary) -> Dictionary:
	if vehicle.has("actor"): return {}
	if not stadium_requested.is_valid() or not stadium_available.is_valid() or not stadium_available.call(): return {}
	var feet := pedestrian.global_position
	var stadium := StadiumAccess.nearby(view.city, feet)
	if stadium.is_empty(): return {}
	if is_instance_valid(traversal) and traversal.inside_road_tunnel(feet): return {}
	if is_instance_valid(transit_service) and transit_service.indoors(feet): return {}
	if not vehicle.is_empty():
		var lot := Rect2(Vector2(stadium.anchor),Vector2(Buildings.size(Buildings.STADIUM)))
		var point := Vector2(feet.x,feet.z)
		if float(vehicle.gap) < point.distance_to(point.clamp(lot.position,lot.end))-ExploreActorProfile.WALK_RADIUS: return {}
	return stadium


## The zoo plaque a walking visitor can read, or {}.
func _zoo_exhibit() -> Dictionary:
	if mode != 0 or not is_instance_valid(view) or not ("zoo" in view) or view.zoo == null or not is_instance_valid(pedestrian): return {}
	return view.zoo.nearest_exhibit(pedestrian.global_position)

## Night show at drive-in theaters, while it exists.
func _drive_ins() -> DriveInNightShow:
	if not is_instance_valid(view) or not ("night" in view) or view.night == null: return null
	return view.night.drive_ins if is_instance_valid(view.night.drive_ins) else null

## A service vehicle at its station, or a moviegoer's car at a drive-in.
func _set_parked_claimed(slot: Node3D, claimed: bool) -> void:
	if slot.get_meta("drive_in",false):
		var drive_ins := _drive_ins()
		if drive_ins != null: drive_ins.set_claimed(slot,claimed)
	else: CityServiceParking.set_claimed(slot,view.mesh_batches,claimed)

func _board_service(slot: Node3D) -> bool:
	if not is_instance_valid(slot) or slot.get_meta("claimed",false): return false
	var at := slot.global_transform
	# The static body must leave before the normal support/clearance query.
	_set_parked_claimed(slot,true)
	var shape := BoxShape3D.new()
	shape.size = CityTrafficCatalog.dimensions(slot.get_meta("kind"))
	# The walker boarding it may be pressed against the vehicle.
	var pose := _house_pose(at,shape,pedestrian)
	if pose.is_empty():
		_set_parked_claimed(slot,false)
		_message = "This parking space is obstructed."
		_publish_status()
		return false
	var actor := _make_actor(1,at) as ExploreCar
	actor.configure_kind(slot.get_meta("kind"))
	actor.route_graph = view.traffic.graph
	actor.driveway = _house
	owned_vehicles.append(actor)
	if slot.get_meta("drive_in",false):
		# The space stays empty until Explore ends; the car may leave the lot.
		actor.service_driveway = _drive_ins().driveway(slot)
	else: _service_claims.append(CityServiceParking.claim(slot,actor,view.mesh_batches))
	_occupy(actor)
	return true

## Claim one ambient or mod vehicle and drive it from its own pose. On refusal
## the vehicle returns to traffic and the message explains why.
func _board_traffic(found: Dictionary) -> bool:
	var traffic: Node3D = view.get("traffic")
	if traffic == null or not traffic.has_method("claim_vehicle"): return false
	var claim: Dictionary = traffic.claim_vehicle(int(found.id))
	if claim.is_empty(): return false
	# The claimed record leaves traffic now; so does its body, before any pose
	# around it is checked for clearance.
	_sync_traffic_collision()
	if _select_vehicle(StringName(claim.kind),claim): return true
	traffic.release_vehicle(claim,claim.position,float(claim.get("yaw",INF)))
	_sync_traffic_collision()
	_publish_status()
	return false

## Explore actors as boxes that ambient traffic yields to, and bodies for the
## ambient traffic around the occupied actor.
func _sync_traffic_collision() -> void:
	if not _active or not is_instance_valid(view) or view.get("traffic") == null: return
	var obstacles: Array[Dictionary] = []
	for actor: CharacterBody3D in _actors():
		if not is_instance_valid(actor) or actor.collision_layer == 0 or not actor.is_inside_tree(): continue
		for child: Node in actor.get_children():
			var collider := child as CollisionShape3D
			if collider == null or collider.disabled or collider.shape == null: continue
			var bounds: AABB = collider.shape.get_debug_mesh().get_aabb()
			obstacles.append({"transform":collider.global_transform*Transform3D(Basis.IDENTITY,bounds.get_center()),"half":bounds.size*.5})
			break
	view.traffic.set_explore_obstacles(obstacles)
	if is_instance_valid(_traffic_bodies) and is_instance_valid(occupied): _traffic_bodies.sync(occupied.global_position)

func _exit_pose() -> Dictionary:
	var shape := ExploreActorProfile.shape(0)
	var size: Vector3 = occupied.vehicle_size() if occupied.has_method("vehicle_size") else ExploreActorProfile.geometry(mode).size
	for offset: Vector3 in [Vector3(size.x*.5+.06,0,0),Vector3(-size.x*.5-.06,0,0),Vector3(0,0,size.z*.5+.06),Vector3(0,0,-size.z*.5-.06)]:
		var candidate: Vector3 = occupied.global_position+occupied.global_basis*offset
		var support: Dictionary
		if is_instance_valid(transit_service): support = transit_service.support_for(candidate)
		var transit_exit := not support.is_empty()
		if support.is_empty(): support = traversal.support_near(candidate,.045,.10,[pedestrian.get_rid()])
		if support.is_empty() or (traversal.touches_water(support.position) and not transit_exit): continue
		if absf(float(support.position.y)-candidate.y)>.10: continue
		var pose := Transform3D(Basis.IDENTITY,support.position+Vector3.UP*.002)
		if traversal.has_clearance(_shape_pose(pose,0),shape,[pedestrian.get_rid()]): return {"transform":pose}
	if occupied == selected_vehicle and occupied is ExploreRouteVehicle and occupied.domain == &"water":
		return _marina_exit_pose()
	return {}

func _dry_marina_pose(candidate: Vector3, water_height: float) -> Dictionary:
	var support := traversal.support_near(candidate,.045,.10,[pedestrian.get_rid()])
	if support.is_empty() or traversal.touches_water(support.position): return {}
	# The dock's gangway joins the bank; the nearby floor and capsule still
	# pass the ordinary support and obstruction queries above/below.
	if absf(float(support.position.y)-water_height)>MarinaAccess.MAX_LANDING_RISE: return {}
	var capsule := ExploreActorProfile.shape(0) as CapsuleShape3D
	# Lift the rounded capsule just enough to clear this supported plane.
	# On slopes, placing its lowest point on the floor embeds its uphill rim.
	var skin := .002+capsule.radius*(1.0/float(support.normal.y)-1.0)
	var pose := Transform3D(Basis.IDENTITY,support.position+Vector3.UP*skin)
	if not traversal.has_clearance(_shape_pose(pose,0),capsule,[pedestrian.get_rid()]): return {}
	return {"transform":pose}

func _marina_exit_pose() -> Dictionary:
	var marina := MarinaAccess.nearby(view.city,occupied.global_position)
	if not _marina_dock.is_empty() and MarinaAccess.exists(view.city,_marina_dock.rect) and occupied.global_position.distance_to(_marina_dock.berth)<=.65:
		var remembered := _dry_marina_pose(_marina_dock.landing,occupied.global_position.y)
		if not remembered.is_empty(): return remembered
		marina={"rect":_marina_dock.rect}
	if marina.is_empty(): return {}
	var beside_berth := false
	for route: Dictionary in MarinaAccess.launch_routes(view.city,view.traffic.graph,marina.rect,occupied.global_position):
		if occupied.global_position.distance_to(route.points[0])<=.65:
			beside_berth=true
			break
	if not beside_berth: return {}
	for point: Vector3 in MarinaAccess.landings(view.city,marina.rect):
		var landing := _dry_marina_pose(point,occupied.global_position.y)
		if not landing.is_empty(): return landing
	return {}

func _board_marina(marina: Dictionary) -> bool:
	view.traffic.graph.refresh()
	var landing := pedestrian.global_position
	if not traversal.touches_water(landing):
		for route: Dictionary in MarinaAccess.launch_routes(view.city,view.traffic.graph,marina.rect,landing):
			if _dry_marina_pose(landing,route.points[0].y).is_empty(): continue
			if _select_vehicle(&"sailboat",{},route):
				_marina_dock={"rect":marina.rect,"landing":landing,"berth":occupied.global_position}
				return true
	_message="This marina has no clear berth connected to navigable water."
	_publish_status()
	return false

func _on_geometry_rebuilt(_revision: int) -> void:
	if _active: _revision_pending = true

func _update_camera_space(transit_status: Dictionary) -> void:
	var subway_driver: bool=mode==1 and occupied is ExploreRouteVehicle and occupied.kind==&"subway"
	camera_rig.set_interior(subway_driver or (mode==0 and bool(transit_status.get("interior",false))) or (mode!=2 and is_instance_valid(traversal) and is_instance_valid(occupied) and traversal.inside_road_tunnel(occupied.global_position)))
	camera_rig.set_cabin(transit_status.get("cabin_bounds",AABB()),transit_status.get("cabin_transform",Transform3D.IDENTITY),mode==0 and bool(transit_status.get("passenger",false)))

func _publish_status(transit_status: Dictionary = {}) -> void:
	if not _active or not is_instance_valid(occupied): return
	var prompt := "F to exit" if mode != 0 else ""
	var inside_resort := mode == 0 and is_instance_valid(resort_service) and resort_service.is_inside()
	# Same precedence as request_interaction: a vehicle in reach before doors,
	# lifts and marinas; a pack's interaction before the vehicle only when it
	# is the nearer of the two.
	var vehicle := _vehicle_in_reach() if mode == 0 and not inside_resort else {}
	var stadium := _nearby_stadium(vehicle) if mode == 0 and not inside_resort else {}
	var talk := _mod_interaction(vehicle) if mode == 0 and not inside_resort else {}
	if not stadium.is_empty() or not talk.is_empty(): vehicle = {}
	var resort_door: Dictionary = ResortAccess.nearby(view.city,pedestrian.global_position) if mode == 0 and not inside_resort and vehicle.is_empty() and stadium.is_empty() else {}
	if inside_resort: prompt = resort_service.prompt(pedestrian.global_position)
	elif not stadium.is_empty(): prompt = "F to play Zorvek"
	elif vehicle.has("actor") or bool(vehicle.get("traffic",{}).get("mod",false)): prompt = "F to enter nearby vehicle"
	elif vehicle.has("traffic"): prompt = "F to enter "+CityTrafficCatalog.display_name(StringName(vehicle.traffic.kind))
	elif vehicle.has("service") and vehicle.service.get_meta("drive_in",false): prompt = "F to steal the "+CityTrafficCatalog.display_name(vehicle.service.get_meta("kind"))
	elif vehicle.has("service"): prompt = "F to enter "+CityTrafficCatalog.display_name(vehicle.service.get_meta("kind"))
	elif not resort_door.is_empty(): prompt = CasinoLines.enter_prompt(ResortThemes.resort_name(resort_door.key))
	elif mode == 0:
		var marina := MarinaAccess.nearby(view.city,pedestrian.global_position)
		if not marina.is_empty(): prompt="F to board a boat at the marina"
		else:
			var exhibit := _zoo_exhibit()
			if not exhibit.is_empty(): prompt = "F to read about the "+String(exhibit.name)
	if transit_status.is_empty() and is_instance_valid(transit_service): transit_status=transit_service.status()
	if mode==0 and not inside_resort and stadium.is_empty() and vehicle.is_empty() and not String(transit_status.get("elevator_prompt","")).is_empty(): prompt=String(transit_status.elevator_prompt)
	var status := {"vehicle":"helicopter" if occupied is ExploreHelicopter else str(occupied.get("kind")) if occupied == selected_vehicle or occupied is ExploreCar else "","mode":mode,"speed":occupied.velocity.length(),"altitude":float(occupied.altitude()) if mode == 2 else 0.0,"prompt":prompt,"message":_message}
	if is_instance_valid(resort_service):
		status["resort"] = resort_service.status()
		if not _casino_table.is_empty(): status["table_camera"] = casino_table_pose(_casino_table)
	if mod_service != null:
		if not talk.is_empty() and resort_door.is_empty() and stadium.is_empty() and String(transit_status.get("elevator_prompt","")).is_empty() and MarinaAccess.nearby(view.city,pedestrian.global_position).is_empty(): status["prompt"] = "F to "+String(talk.label)
		status["objectives"] = mod_service.api.objectives.journal()
	hud.set_status(status)
	if is_instance_valid(transit_service):
		_update_camera_space(transit_status)
		hud.set_transit_status(transit_status)
	status_changed.emit(status)

func _exit_tree() -> void:
	dispose()

func _on_casino_table(resort: StringName, game: StringName, table: Dictionary) -> void:
	_casino_table = table
	_publish_status()
	casino_table_requested.emit(resort,game,table)

## The authored seated camera for a requested casino table (world space).
func casino_table_pose(table: Dictionary) -> Transform3D:
	return resort_service.table_camera(table) if is_instance_valid(resort_service) else Transform3D.IDENTITY

## Hold the table's seated view on the Explore camera while its game is open.
func hold_casino_table_view(table: Dictionary, seconds: float = .45) -> void:
	if is_instance_valid(camera_rig): camera_rig.set_table_view(casino_table_pose(table),seconds)

## Release the held table view; the follow camera resumes behind the walker.
func release_casino_table_view() -> void:
	_casino_table = {}
	if is_instance_valid(camera_rig): camera_rig.clear_table_view()
	_publish_status()

## The helicopter the player can fly this visit: the one being flown, otherwise
## the nearest parked one. Null when this city offers none; helicopters are
## kept at the Mayor's House.
func available_helicopter() -> ExploreHelicopter:
	if occupied is ExploreHelicopter: return occupied as ExploreHelicopter
	var nearest: ExploreHelicopter
	if not is_instance_valid(pedestrian): return nearest
	var best := INF
	for actor: CharacterBody3D in _vehicles():
		if not actor is ExploreHelicopter: continue
		var away := actor.global_position.distance_squared_to(pedestrian.global_position)
		if away < best:
			best = away
			nearest = actor as ExploreHelicopter
	return nearest

func _select_vehicle(kind: StringName, claim: Dictionary, marina_route: Dictionary = {}) -> bool:
	if not CityTrafficCatalog.is_drivable(kind):
		_message = "Airplanes can't be driven." if kind == &"plane" else "Unknown vehicle."
		_publish_status()
		return false
	if occupied != pedestrian:
		_message = "Exit your current vehicle before entering another."
		_publish_status()
		return false
	# The unique Mayormobile is boarded directly at its physical actor.
	if kind == &"mayormobile": return false
	if kind == &"helicopter":
		var borrowed := _make_actor(2,Transform3D.IDENTITY) as ExploreHelicopter
		if not _land_helicopter_at(claim,borrowed):
			_last_safe.erase(borrowed.get_instance_id())
			borrowed.free()
			_message = "The helicopter has no clear landing space here."
			_publish_status()
			return false
		_release_traffic_claim()
		if is_instance_valid(selected_vehicle):
			_last_safe.erase(selected_vehicle.get_instance_id())
			selected_vehicle.free()
		selected_vehicle = borrowed
		_traffic_claim = claim
		_claimed_vehicle = borrowed
		_occupy(borrowed)
		return true
	var traffic: Node3D = view.get("traffic")
	if traffic == null:
		_message = "No compatible traffic route is available."
		_publish_status()
		return false
	var origin: Vector3 = claim.get("position",pedestrian.global_position)
	var route: Dictionary
	var route_graph: RefCounted = traffic.graph
	if not marina_route.is_empty(): route=marina_route
	elif kind == &"subway" and is_instance_valid(transit_service):
		route = transit_service.prepare_drive_route(origin,true)
		if not route.is_empty():
			route["transit"] = true
			route_graph = transit_service.network
	else:
		# A boarded train starts where it stands, running the way it faces.
		if not claim.is_empty() and CityTrafficCatalog.domain(kind) == &"rail":
			route = traffic.get_drive_route(kind,origin,Basis(Vector3.UP,float(claim.get("yaw",0.0)))*Vector3.FORWARD)
		if route.is_empty(): route = traffic.get_drive_route(kind,origin)
	if route.is_empty():
		_message = _no_route_message(kind)
		_publish_status()
		return false
	var candidate: CharacterBody3D
	if CityTrafficCatalog.domain(kind) == &"road":
		var road := ExploreCar.new()
		view.world.add_child(road)
		road.bind(traversal)
		road.configure_kind(kind)
		road.route_graph = traffic.graph
		road.driveway = _house
		# Keep the traffic vehicle's pose and heading when there is clearance.
		# Use the route as a fallback for a blocked pose.
		var kept := _claimed_road_pose(road,claim)
		if not kept.is_empty():
			road.apply_safe_pose(kept.transform)
			if road.has_support(): candidate = road
		for point: Vector3 in route.points:
			if candidate != null: break
			if point.distance_to(origin)>8.0: continue
			var support := traversal.support_near(point,.1,.2,[pedestrian.get_rid()])
			if support.is_empty(): continue
			var pose := Transform3D(Basis.IDENTITY,support.position+Vector3.UP*.002)
			if traversal.has_clearance(_actor_shape_pose(road,pose),road.collision_shape(),[road.get_rid(),pedestrian.get_rid()]):
				road.apply_safe_pose(pose)
				candidate = road
		if candidate == null: road.free()
	else:
		var route_actor := ExploreRouteVehicle.new()
		view.world.add_child(route_actor)
		if route_actor.configure(kind,route_graph,route):
			var exclude: Array[RID]=[route_actor.get_rid(),pedestrian.get_rid()]
			if is_instance_valid(selected_vehicle): exclude.append(selected_vehicle.get_rid())
			if route_actor.domain==&"water" and not claim.is_empty(): _keep_claimed_boat_pose(route_actor,claim,exclude)
			if route_actor.domain!=&"water" or traversal.has_clearance(route_actor.collision_pose(),route_actor.collision_shape(),exclude): candidate=route_actor
		if candidate == null: route_actor.free()
	if candidate == null:
		_message = "The route has no clear space for this vehicle."
		_publish_status()
		return false
	if kind == &"train" and is_instance_valid(transit_service): transit_service.begin_surface_drive_route(route.get("cells",[]))
	_release_traffic_claim()
	if is_instance_valid(selected_vehicle):
		_last_safe.erase(selected_vehicle.get_instance_id())
		selected_vehicle.free()
	selected_vehicle = candidate
	_marina_dock.clear()
	selected_vehicle.name = "ExploreSelectedVehicle"
	selected_vehicle.recovery_requested.connect(func(reason: String) -> void:
		_recovery_needed(reason))
	_traffic_claim = claim
	_claimed_vehicle = selected_vehicle if not claim.is_empty() else null
	_occupy(selected_vehicle)
	return true

func _land_helicopter_at(claim: Dictionary, craft: ExploreHelicopter) -> bool:
	var at: Variant = claim.get("position")
	if not (at is Vector3) or not (at as Vector3).is_finite(): return false
	var exclusions: Array[RID] = [craft.get_rid(),pedestrian.get_rid()]
	var support := traversal.support_near(at,.1,.2,exclusions)
	if support.is_empty(): return false
	var feet: Vector3 = support.position+Vector3.UP*.002
	if traversal.touches_water(feet) or feet.y>traversal.max_flight_y(): return false
	var pose := Transform3D(Basis(Vector3.UP,float(claim.get("yaw",0.0))),feet)
	if not traversal.has_clearance(_shape_pose(pose,ExploreActorProfile.Mode.FLY),_actor_shape(craft),exclusions): return false
	_apply_safe_actor_pose(craft,pose)
	_helicopter_in_flight = false
	_last_safe[craft.get_instance_id()] = pose
	return true

## The claimed traffic pose for a road vehicle, when the car fits there on a
## road (or in a road tunnel) with full clearance; otherwise empty.
func _claimed_road_pose(road: ExploreCar, claim: Dictionary) -> Dictionary:
	var at: Variant = claim.get("position")
	if not (at is Vector3) or not (at as Vector3).is_finite(): return {}
	var point: Vector3 = at
	if not road.route_graph.has_cell(Vector2i(floori(point.x),floori(point.z)),&"road") and not traversal.inside_road_tunnel(point): return {}
	var exclusions: Array[RID] = [road.get_rid(),pedestrian.get_rid()]
	var support := traversal.support_near(point,.1,.2,exclusions)
	if support.is_empty(): return {}
	var feet: Vector3 = support.position+Vector3.UP*.002
	if traversal.touches_water(feet): return {}
	var pose := Transform3D(Basis(Vector3.UP,float(claim.get("yaw",0.0))),feet)
	if not traversal.has_clearance(_actor_shape_pose(road,pose),road.collision_shape(),exclusions): return {}
	return {"transform":pose}

## A boarded boat keeps the pose it was floating in when its whole hull is over
## water and clear; otherwise it stays at the start of its route.
func _keep_claimed_boat_pose(boat: ExploreRouteVehicle, claim: Dictionary, exclude: Array[RID]) -> void:
	var at: Variant = claim.get("position")
	if not (at is Vector3) or not (at as Vector3).is_finite(): return
	var point: Vector3 = at
	var cell := Vector2i(floori(point.x),floori(point.z))
	if not boat.graph.has_cell(cell,&"water"): return
	var configured := boat.global_transform
	point.y = boat.graph.point(cell,&"water").y
	boat.global_transform = Transform3D(Basis(Vector3.UP,float(claim.get("yaw",0.0))),point)
	if boat.has_support() and traversal.has_clearance(boat.collision_pose(),boat.collision_shape(),exclude): return
	boat.global_transform = configured

## True when the held traffic claim is a mod-scripted vehicle, including one
## handed to the session when its mod stopped; mods take it back at exit.
func _claim_owned_by_mod() -> bool:
	var traffic: Node3D = view.get("traffic")
	if traffic == null: return false
	var id := int(_traffic_claim.get("id",-1))
	if mod_service != null:
		for detached: Dictionary in mod_service.actors._detached.values():
			if int(detached.record.id) == id: return true
	for actor: Dictionary in traffic.actors:
		if actor.id == id: return actor.has("mod_owner")
	return false

func _occupy(actor: CharacterBody3D) -> void:
	pedestrian.stop_input()
	pedestrian.clear_support_frame()
	pedestrian.hide()
	pedestrian.collision_layer = 0
	pedestrian.collision_mask = 0
	occupied = actor
	mode = _actor_mode(actor)
	_reset_recovered_input()
	_message = ""
	camera_rig.configure_target(occupied,mode)
	_publish_status()

## Board the nearest ambient (or entry-allowing mod) vehicle within reach.
func _board_ambient() -> bool:
	var traffic: Node3D = view.get("traffic")
	if traffic == null or not traffic.has_method("nearest_vehicle_by_body"): return false
	var found: Dictionary = traffic.nearest_vehicle_by_body(pedestrian.global_position,ExploreActorProfile.VEHICLE_REACH)
	if found.is_empty(): return false
	return _board_traffic(found)

func _release_traffic_claim() -> void:
	if _traffic_claim.is_empty(): return
	# A parked borrowed vehicle hands its place back to traffic with the claim.
	var parked: CharacterBody3D = _claimed_vehicle if is_instance_valid(_claimed_vehicle) and _claimed_vehicle == selected_vehicle and occupied != selected_vehicle else null
	var traffic: Node3D = view.get("traffic") if is_instance_valid(view) else null
	if traffic != null and traffic.has_method("release_vehicle"):
		var position: Vector3 = _claimed_vehicle.global_position if is_instance_valid(_claimed_vehicle) else _traffic_claim.position
		var yaw: float = _claimed_vehicle.global_basis.get_euler().y if is_instance_valid(_claimed_vehicle) else float(_traffic_claim.get("yaw",INF))
		traffic.release_vehicle(_traffic_claim,position,yaw)
		if mod_service != null: mod_service.actors.release_detached()
	_traffic_claim.clear()
	_claimed_vehicle = null
	if parked != null:
		_last_safe.erase(parked.get_instance_id())
		parked.free()
		selected_vehicle = null

static func _no_route_message(kind: StringName) -> String:
	var noun := CityTrafficCatalog.display_name(kind).to_lower()
	match CityTrafficCatalog.domain(kind):
		&"water": return "No navigable water nearby for the %s." % noun
		&"rail": return "No connected track nearby for the %s." % noun
		&"road": return "No connected road nearby for the %s." % noun
	return "No connected route nearby for the %s." % noun

## Host owns the modal; no script receives GUI objects or callables.
func mod_dialogue_busy() -> bool:
	return not _active or _suspended or (input_blocked.is_valid() and bool(input_blocked.call())) or (is_instance_valid(resort_service) and resort_service.is_inside())

func present_mod_dialogue(data: Dictionary) -> bool:
	if mod_dialogue_busy(): return false
	if mod_dialogue_presenter.is_valid():
		var opened := bool(mod_dialogue_presenter.call(data))
		if opened and not _manual_pause: _resume_when_unblocked = true
		return opened
	_suspend(false,false)
	_resume_when_unblocked = true
	return true

func dismiss_mod_dialogue() -> void:
	if mod_dialogue_dismisser.is_valid(): mod_dialogue_dismisser.call()
	else: resume()

## The entry-allowing mod vehicle F would board, when its body is the nearest
## in reach (a nearer parked session vehicle or ambient one wins).
func _nearby_mod_vehicle() -> Dictionary:
	if mod_service == null: return {}
	var target := _vehicle_in_reach()
	if not target.has("traffic") or not bool(target.traffic.get("mod",false)): return {}
	return {"id":target.traffic.id,"kind":target.traffic.kind}

func _board_mod_vehicle() -> bool:
	var nearby := _nearby_mod_vehicle()
	if nearby.is_empty(): return false
	return _board_traffic(nearby)

## A map opened during a manual pause returns to that pause. One opened
## during play resumes only if no modal/window has since taken input.
func toggle_navigation() -> void:
	if not _active or not is_instance_valid(hud.navigation): return
	if hud.navigation.expanded:
		hud.set_navigation_expanded(false)
		if _navigation_resume:
			_manual_pause = false
			_resume_when_unblocked = true
			if not (modal_open.is_valid() and bool(modal_open.call())) and not (window_open.is_valid() and bool(window_open.call())): resume()
		_navigation_resume = false
	else:
		if (modal_open.is_valid() and bool(modal_open.call())) or (window_open.is_valid() and bool(window_open.call())): return
		_navigation_resume = not _suspended
		pause()
		hud.set_navigation_expanded(true)

func handle_navigation_key(event: InputEventKey) -> bool:
	if not _active or not is_instance_valid(hud) or not is_instance_valid(hud.navigation): return false
	if event.ctrl_pressed or event.meta_pressed or event.alt_pressed: return false
	if not controls.matches(event,&"explore_map") and not (hud.navigation.expanded and event.keycode == KEY_ESCAPE): return false
	if event.pressed and not event.echo: toggle_navigation()
	return true

func navigation_markers() -> Array[Dictionary]:
	if not _active or mod_service == null or not is_instance_valid(occupied) or mod_service._indoors(): return []
	return mod_service.api.markers.visible_markers(occupied.feet_position())

## Bounded actor lists shared by boarding, revisions, recovery and cleanup.
func _vehicles() -> Array[CharacterBody3D]:
	var result: Array[CharacterBody3D] = []
	for actor: CharacterBody3D in owned_vehicles:
		if is_instance_valid(actor): result.append(actor)
	for actor: CharacterBody3D in [car,helicopter,selected_vehicle]:
		if is_instance_valid(actor) and actor not in result: result.append(actor)
	return result

func _actors() -> Array[CharacterBody3D]:
	var result := _vehicles()
	if is_instance_valid(pedestrian): result.push_front(pedestrian)
	return result

## Exact authored slot, supported at lot grade. Never search roofs/other lots.
## `boarding` is the walker about to get in, who never obstructs the space.
func _house_pose(at: Transform3D, shape: Shape3D, boarding: CharacterBody3D = null) -> Dictionary:
	var exclude: Array[RID] = []
	if is_instance_valid(boarding): exclude.append(boarding.get_rid())
	var support := traversal.support_near(at.origin,.004,.008,exclude)
	if support.is_empty() or traversal.touches_water(support.position): return {}
	at.origin = support.position+Vector3.UP*.002
	var bounds := shape.get_debug_mesh().get_aabb()
	var shape_pose := at
	shape_pose.origin.y += bounds.size.y*.5
	if not traversal.has_clearance(shape_pose,shape,exclude): return {}
	var box := shape_pose*bounds
	for actor: CharacterBody3D in _actors():
		if actor.collision_layer == 0 or actor == boarding: continue
		var existing := _actor_shape_pose(actor,actor.global_transform)*_actor_shape(actor).get_debug_mesh().get_aabb()
		if box.grow(.003).intersects(existing): return {}
	# Full footprint support prevents parked vehicles hanging over a lot edge.
	if shape is BoxShape3D:
		for x: float in [-bounds.size.x*.5,bounds.size.x*.5]:
			for z: float in [-bounds.size.z*.5,bounds.size.z*.5]:
				var foot := at*Vector3(x,0,z)
				if traversal.support_near(foot,.004,.008,exclude).is_empty(): return {}
	return {"transform":at}

func _create_house_vehicles() -> void:
	if _house.is_empty(): return
	var skipped := 0
	for slot: Dictionary in ExploreMayorsHouse.layout().slots:
		# Retain the house model's car bay marker; replace only its occupant.
		var kind := &"mayormobile" if slot.kind == "car" else StringName(slot.kind)
		var actor_mode := 2 if kind == &"helicopter" else 1
		var shape := ExploreActorProfile.shape(actor_mode)
		if kind in [&"mayormobile",&"police",&"fire_engine"]:
			var box := BoxShape3D.new()
			box.size = CityTrafficCatalog.dimensions(kind)
			shape = box
		var at := ExploreMayorsHouse.pose(_house,slot.position,float(slot.yaw))
		var pose := _house_pose(at,shape)
		if pose.is_empty():
			skipped += 1
			continue
		var actor := _make_actor(actor_mode,pose.transform)
		actor.name = "ExploreMayor_"+String(kind)
		if actor is ExploreCar:
			if kind != &"car": actor.configure_kind(kind)
			actor.route_graph = view.traffic.graph
			actor.driveway = _house
			if kind == &"mayormobile": car = actor
		else: helicopter = actor
		owned_vehicles.append(actor)
		# Native renderer distance culling; parked actors never tick a visual.
		for mesh: Node in actor.find_children("*","GeometryInstance3D",true,false):
			mesh.visibility_range_end = 16.0
			mesh.visibility_range_end_margin = 2.0
	if skipped > 0: _message = "Some Mayor's House parking spaces are obstructed."
	elif not bool(_house.road_access): _message = "The Mayor's House has no adjacent ground-level road. The Mayormobile can cross dry terrain; the other vehicles can use the motor court."
