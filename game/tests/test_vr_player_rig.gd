# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The first-person headset rig follows the walker's eyes and the seats of
## what it rides, and the controllers move the actor like the keyboard.
extends "res://tests/exploration/explore_session_case.gd"

var rig: VrPlayerRig

func _start() -> bool:
	if not _setup(): return false
	for x: int in range(18,27): city.building.put(x,20,30)
	view.networks.rebuild(city)
	view.sample_networks = view.networks.physical_data()
	view.sample_chunks = [CityGeometry3D.build_chunk(city,Rect2i(16,16,16,16))]
	rig = VrPlayerRig.new()
	rig.use_sample_override = true
	view.world.add_child(rig)
	session.vr_rig = rig
	return await _enter()

func _ticks(count: int, sample: Dictionary = {}) -> void:
	rig.sample_override = sample
	for frame in count: await physics_frame

func _eye() -> Vector3:
	return session.pedestrian.global_position+Vector3.UP*VrPlayerRig.EYE_HEIGHT

func test_head_sits_at_the_walkers_eyes_and_the_body_is_hidden() -> void:
	if not await _start(): return
	await _ticks(3)
	check(rig.head.current, "the head camera shows the city")
	check_lt(rig.head.global_position.distance_to(_eye()), .0005)
	var visual: Node3D = session.pedestrian.get("_visual")
	check(visual != null and not visual.visible, "the player's own body is not drawn in first person")
	check_eq(rig.head.environment, session.camera_rig.camera.environment, "the Explore sky and light")
	check_eq(rig.head.cull_mask, session.camera_rig.camera.cull_mask)
	rig.release_body()
	check(visual.visible)

func test_desktop_head_turn_survives_frames() -> void:
	if not await _start(): return
	rig.desktop_look(Vector2(-PI*.5/VrPlayerRig.DESKTOP_LOOK_RATE, 0))
	await process_frame
	await _ticks(2)
	check_lt(absf(angle_difference(rig.view_yaw(), PI*.5)), .01, "a quarter turn left")
	check_lt(absf(angle_difference(session.camera_rig.yaw, rig.view_yaw())), .001, "walking follows the head")

func test_left_stick_walks_where_the_head_looks() -> void:
	if not await _start(): return
	rig.desktop_look(Vector2(-PI*.5/VrPlayerRig.DESKTOP_LOOK_RATE, 0))
	await _ticks(2)
	var before: Vector3 = session.pedestrian.global_position
	await _ticks(40, {"left_stick": Vector2(0, 1)})
	var moved: Vector3 = session.pedestrian.global_position-before
	check_lt(moved.x, -.02, "looking toward -x, forward walks toward -x")
	check_lt(absf(moved.z), absf(moved.x)*.25)
	await _ticks(2)
	check_lt(rig.head.global_position.distance_to(_eye()), .0005, "the eyes stay with the walker")

func test_snap_turn_turns_the_view_not_the_walker() -> void:
	if not await _start(): return
	await _ticks(2)
	var yaw := rig.view_yaw()
	var body_yaw: float = session.pedestrian.global_rotation.y
	await _ticks(1, {"right_stick": Vector2(.95, 0)})
	await _ticks(3, {"right_stick": Vector2(.95, 0)})
	check_lt(absf(angle_difference(rig.view_yaw(), yaw-deg_to_rad(45.0))), .001, "one 45 degree snap to the right")
	check_lt(absf(angle_difference(session.pedestrian.global_rotation.y, body_yaw)), .001, "standing still, the walker does not spin")
	await _ticks(2)
	await _ticks(1, {"right_stick": Vector2(-.95, 0)})
	await _ticks(1)
	check_lt(absf(angle_difference(rig.view_yaw(), yaw)), .001, "and back")

func test_room_scale_lean_is_limited_and_kept_out_of_walls() -> void:
	if not await _start(): return
	await _ticks(2)
	rig.head.transform = Transform3D(Basis.IDENTITY, Vector3(.1, .09, 0))
	await _ticks(2)
	var eye := _eye()
	var head: Vector3 = rig.head.global_position
	check_lt(absf(head.y-eye.y), .0005, "the eye height is the walker's, not the player's")
	check_lt(absf(Vector2(head.x-eye.x, head.z-eye.z).length()-VrPlayerRig.ROOM_RADIUS), .0005, "leaning further only reaches the limit")
	Fixture.box(view.world, eye+Vector3(.022, 0, 0), Vector3(.004, .2, .2), ExploreActorProfile.OBSTACLE)
	await _ticks(3)
	check_lt(rig.head.global_position.x, eye.x+.0085, "a wall stops the lean")
	check(session.camera_rig.point_clear(rig.head.global_position), "the eye stays clear of the wall")

func test_driving_puts_the_eyes_in_the_seat_and_the_triggers_drive() -> void:
	if not await _start(): return
	check(session.car != null, "fixture car")
	if session.car == null: return
	check(session._enter_vehicle({"actor":session.car}))
	await _ticks(3)
	var car: CharacterBody3D = session.car
	var size: Vector3 = car.vehicle_size()
	var local: Vector3 = car.global_transform.affine_inverse()*rig.head.global_position
	check(absf(local.x) < size.x*.5 and absf(local.z) < size.z*.5, "the eyes are inside the car's body")
	check_between(local.y, size.y*.4, size.y*1.0, "seated height")
	var yaw_in_car := angle_difference(car.global_rotation.y, rig.view_yaw())
	var before: Vector3 = car.global_position
	var heading: float = car.global_rotation.y
	await _ticks(45, {"left_stick": Vector2(.8, 0), "right_trigger": 1.0})
	check_gt(car.global_position.distance_to(before), .01, "the right trigger drives")
	check_lt(angle_difference(heading, car.global_rotation.y), -.05, "stick right steers right")
	check_lt(absf(angle_difference(car.global_rotation.y, rig.view_yaw())-yaw_in_car), .01, "the view turns with the car")
	await _ticks(2)
	local = car.global_transform.affine_inverse()*rig.head.global_position
	check(absf(local.x) < size.x*.5 and absf(local.z) < size.z*.5, "still seated after driving")

func test_flying_climbs_with_the_right_trigger() -> void:
	if not await _start(): return
	check(session.helicopter != null, "fixture helicopter")
	if session.helicopter == null: return
	check(session._enter_vehicle({"actor":session.helicopter}))
	await _ticks(3)
	var craft: CharacterBody3D = session.helicopter
	var start_y: float = craft.global_position.y
	await _ticks(60, {"right_trigger": 1.0})
	check_gt(craft.global_position.y, start_y+.01, "the right trigger climbs")
	var size: Vector3 = craft.vehicle_size() if craft.has_method("vehicle_size") else ExploreActorProfile.geometry(2).size
	var local: Vector3 = craft.global_transform.affine_inverse()*rig.head.global_position
	check(absf(local.x) <= size.x*.5 and absf(local.z) <= size.z*.5 and local.y >= 0.0, "the eyes ride in the cockpit")

func test_carriage_view_uses_the_cabin_eye_and_turns_with_the_carriage() -> void:
	if not await _start(): return
	await _ticks(2)
	session.pause()
	var at := Transform3D(Basis(Vector3.UP, .7), session.pedestrian.global_position)
	var bounds := AABB(Vector3(-.08, 0, -.2), Vector3(.16, .16, .4))
	var cam: CityExploreCamera3D = session.camera_rig
	cam.set_cabin(bounds, at, true)
	cam.update_follow(0)
	check(cam.cabin_first_person, "the orbit camera uses its cabin eye")
	rig.follow(session, 0)
	check_lt(rig.head.global_position.distance_to(cam.camera.global_position), .0005, "the headset uses the same eye")
	var yaw := rig.view_yaw()
	cam.set_cabin(bounds, Transform3D(Basis(Vector3.UP, 1.0), at.origin), true)
	cam.update_follow(0)
	rig.follow(session, 0)
	check_lt(absf(angle_difference(rig.view_yaw(), yaw+.3)), .001, "the view turns with the carriage")

func test_menu_button_pauses_and_resumes() -> void:
	if not await _start(): return
	var asks := [0, 0]
	rig.menu_requested.connect(func() -> void:
		asks[0] += 1
		session.pause())
	rig.resume_requested.connect(func() -> void:
		asks[1] += 1
		session.resume())
	await _ticks(2)
	await _ticks(2, {"menu": true})
	check_eq(asks[0], 1)
	check(session.is_suspended())
	await _ticks(2)
	await _ticks(2, {"menu": true})
	check_eq(asks[1], 1)
	check(not session.is_suspended())

func after_each() -> void:
	if is_instance_valid(session): session.vr_rig = null
	rig = null
	await super.after_each()
