# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const PREFS := "user://stadium-bankline-test.cfg"
const ANCHOR := Vector2i(20, 20)
const StadiumAccess := preload("res://scripts/exploration/stadium/stadium_access.gd")

var host: GameHost
var original_window_size: Vector2i


func before_each() -> void:
	original_window_size = root.size
	host = MAIN.instantiate()
	host.preferences_path = PREFS
	root.add_child(host)


func after_each() -> void:
	host.free()
	root.content_scale_factor = 1.0
	root.size = original_window_size
	if FileAccess.file_exists(PREFS): DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFS))
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await physics_frame


func _at_gate(city: City = null) -> Vector3:
	if city == null: city = flat_city()
	city.stamp_building(ANCHOR.x, ANCHOR.y, Buildings.STADIUM)
	var road := NetworkShapes.shape_id(NetworkShapes.Family.ROAD, 10)
	for x in range(17, 28): city.building.putv(Vector2i(x, 24), road)
	host.begin_city(city, {}, 7, CityStats.new())
	var entry := Vector3(22.5, 4 * CityGeometry3D.HEIGHT, 24.5)
	await physics_frame
	host.city_view_3d.set_camera_state(entry, 0, 16.0)
	check(host.explore_switch.enter_at(false), "Explore starts on the stadium street")
	if not host.exploration.is_active(): return Vector3.INF
	await physics_frame
	preload("res://tests/exploration/session_vehicle_fixture.gd").park(host.exploration)
	var threshold := Vector3(22.71, entry.y + 0.014, 23.65)
	host.exploration.pedestrian.place(Transform3D(Basis.IDENTITY, threshold))
	return threshold


func test_walk_up_enter_and_return_to_the_same_stadium_gate() -> void:
	var threshold := await _at_gate()
	if not threshold.is_finite(): return
	var prompts: Array[String] = []
	host.exploration.status_changed.connect(func(status: Dictionary) -> void: prompts.append(status.prompt))
	host.exploration._publish_status()
	check(not prompts.is_empty() and prompts[-1].contains("Zorvek"), "the regular Explore prompt advertises the stadium game")
	var explore_camera := host.city_view_3d.exploration_camera()
	var chrome_visible := host.ui_layer.visible
	var entered: bool = host.exploration.request_interaction()
	check(entered, "the ordinary walking interaction enters the stadium")
	if not entered: return
	var overlay: Control = host.modal_layer.get_node_or_null("Bankline")
	check(overlay != null and overlay.is_visible_in_tree(), "the broadcast court opens inside Explore")
	if overlay == null: return
	check_eq(host._bankline._title.text, "Zorvek", "the match uses the chosen name")
	var court := host.city_view_3d.world.get_node_or_null("BanklineCourt") as Node3D
	check(court != null, "Bankline builds on the stadium field in the live city world")
	if court != null:
		check(court.global_position.is_equal_approx(Vector3(22, 4 * CityGeometry3D.HEIGHT, 22)), "the selected stadium anchors the court")
		check_eq(host.city_view_3d.viewport.get_camera_3d().get_parent(), court, "the broadcast camera draws the live city")
	check(host.is_input_blocked(), "the stadium owns input during a game")
	check(not host.ui_layer.visible, "ordinary city chrome does not cover the court")
	check(host.exploration.is_suspended(), "the walker is held at the entrance")
	host.escape()
	check(not overlay.is_visible_in_tree(), "Escape returns to the gate")
	check(not host.is_input_blocked())
	check_eq(host.ui_layer.visible, chrome_visible)
	check(host.city_view_3d.world.get_node_or_null("BanklineCourt") == null, "court fixtures clear on exit")
	check(not host.exploration.is_suspended())
	check_eq(host.city_view_3d.viewport.get_camera_3d(), explore_camera, "the walking camera is restored")
	check(host.exploration.pedestrian.global_position.is_equal_approx(threshold))


func test_walkable_approaches_and_the_stadium_interior_can_start_bankline() -> void:
	var gate := await _at_gate()
	if not gate.is_finite(): return
	var walker := host.exploration.pedestrian as ExplorePedestrian
	var center := Vector2(ANCHOR) + Vector2(2, 2)
	var excludes: Array[RID] = [walker.get_rid()]
	# Test ground at the end of a diagonal approach, the inside circulation
	# path, the field, and a corner of the apron away from the old buttons.
	for offset: Vector2 in [Vector2(21, 18), Vector2(0, -15), Vector2.ZERO, Vector2(-30, -30)]:
		var point := center + offset / 16.0
		var above := Vector3(point.x, gate.y + 0.63, point.y)
		var surface := host.exploration.traversal.support_near(above, 0.0, 0.68, excludes)
		check(not surface.is_empty(), "fixture has a walkable surface at %s" % [offset])
		if surface.is_empty(): continue
		var feet: Vector3 = surface.position + Vector3.UP * 0.003
		walker.place(Transform3D(Basis.IDENTITY, feet))
		host.exploration._publish_status()
		check(host.explore_hud._prompt_label.text.contains("Zorvek"), "show a prompt at %s" % [offset])
		var entered := host.exploration.request_interaction()
		check(entered and is_instance_valid(host._bankline), "start from %s" % [offset])
		if is_instance_valid(host._bankline):
			check(not walker.visual_node().visible, "the walking avatar does not appear as a third athlete")
			host.escape()
			check(walker.visual_node().visible, "the walking avatar is restored")
			check(walker.global_position.is_equal_approx(feet), "return to the same approach")
			await process_frame
	var city := host.sim.city
	check(StadiumAccess.nearby(city, Vector3(center.x, gate.y - 0.4, center.y)).is_empty(), "no prompt below the stadium")
	check(StadiumAccess.nearby(city, Vector3(center.x, gate.y, center.y + 2.65)).is_empty(), "no prompt from the next block")


func test_broadcast_frames_the_court_below_a_real_city_building() -> void:
	var city := flat_city()
	var tower := Vector2i(34, 21)
	var tower_code := Buildings.RES_3X3_LAST
	city.stamp_building(tower.x, tower.y, tower_code)
	var gate := await _at_gate(city)
	if not gate.is_finite(): return
	check(host.exploration.request_interaction(), "start Bankline in the city fixture")
	var overlay = host._bankline
	if overlay == null: return
	for frame in 4: await process_frame
	var city_view := host.city_view_3d
	var broadcast := city_view.viewport.get_camera_3d()
	var tower_height: float = city_view.catalog.entries[tower_code].height
	var tower_top := Vector3(tower.x + 1.5, 4 * CityGeometry3D.HEIGHT + tower_height, tower.y + 1.5)
	var stage: Rect2 = overlay._screen.get_global_rect()
	var stage_origin := city_view.container.position
	var conversion := city_view.container.size / Vector2(city_view.viewport.size)
	var skyline := stage_origin + broadcast.unproject_position(tower_top) * conversion
	var court_point: Vector3 = overlay._court.to_global(Vector3(0, 0.34, 0))
	var court_center := stage_origin + broadcast.unproject_position(court_point) * conversion
	check(not broadcast.is_position_behind(tower_top) and stage.has_point(skyline), "the camera looks toward the developed side of the stadium")
	check(stage.has_point(court_center) and skyline.y < court_center.y - stage.size.y * 0.18, "the city reads above the playable court")
	check(broadcast.environment == city_view.exploration_camera().environment, "the broadcast uses the live city sky")
	host.escape()


func test_landscape_touch_can_enter_charge_cancel_aim_defend_and_leave() -> void:
	await _check_touch_flow(Vector2i(2532, 1170), Rect2i(132, 0, 2268, 1080))


func test_landscape_keeps_the_court_open_across_display_changes() -> void:
	var threshold := await _at_gate()
	if not threshold.is_finite(): return
	host.exploration.set_touch_controls_enabled(true)
	check(host.exploration.request_interaction(), "enter the normal stadium overlay")
	var overlay = host._bankline
	if overlay == null: return
	overlay.match_state.cpu_shade = 1
	# Include a rotation back from portrait while the same match remains open.
	var layouts := [
		[Vector2i(844, 390), Rect2i(44, 0, 756, 360)],
		[Vector2i(667, 375), Rect2i(0, 0, 667, 354)],
		[Vector2i(390, 844), Rect2i(0, 59, 390, 751)],
		[Vector2i(640, 340), Rect2i(20, 0, 600, 320)],
	]
	for layout: Array in layouts:
		var drawable: Vector2i = layout[0]
		root.size = drawable
		host.display_layout.refresh_with_mobile_metrics(drawable, 1.0, layout[1], 0, "iOS")
		for frame in 6: await process_frame
		var safe := host.display_layout.logical_rect()
		var stage: Rect2 = overlay._screen.get_global_rect()
		check_eq(overlay._call.text, "They’re leaning right")
		check_ge(stage.size.y, safe.size.y * 0.5, "court gets at least half the safe height at %s" % [safe.size])
		for button: Button in [overlay._left, overlay._right, overlay._roll, overlay._leave]:
			check_ge(button.size.y, 44.0)
			check(safe.encloses(button.get_global_rect()), "%s is reachable at %s" % [button.text, safe.size])
		for label: Label in [overlay._score_left, overlay._score_right, overlay._round, overlay._call, overlay._instructions]:
			check(safe.encloses(label.get_global_rect()), "score or guidance fits the safe area")
	host.escape()


func test_portrait_touch_can_enter_charge_cancel_aim_defend_and_leave() -> void:
	await _check_touch_flow(Vector2i(1170, 2532), Rect2i(0, 177, 1170, 2253))


func _check_touch_flow(drawable: Vector2i, safe_pixels: Rect2i) -> void:
	root.size = drawable
	host.display_layout.refresh_with_mobile_metrics(drawable, 3.0, safe_pixels, 0, "iOS")
	host.exploration.set_touch_controls_enabled(true)
	for frame in 4: await process_frame
	var threshold := await _at_gate()
	if not threshold.is_finite(): return
	host.exploration.resume()
	var controls := host.explore_hud.touch_controls
	var interact := controls.control_rect(&"interact").get_center()
	_finger(interact, true, 0)
	for frame in 3: await physics_frame
	var overlay = host._bankline
	check(overlay != null, "a held Explore touch opens Bankline")
	if overlay == null:
		_finger(interact, false, 0)
		return
	_finger(interact, false, 0)
	check(not controls.is_waiting_for_release(), "opening finger is retired even while the match owns touch")
	for frame in 3: await process_frame
	var safe := host.display_layout.logical_rect()
	for button: Button in [overlay._left, overlay._right, overlay._roll, overlay._leave]:
		check_ge(button.size.y, 44.0, "phone controls have a full touch target")
		check(safe.encloses(button.get_global_rect()), "phone controls stay inside the safe area")
	var city_view := host.city_view_3d
	var broadcast := city_view.viewport.get_camera_3d()
	var stage: Rect2 = overlay._screen.get_global_rect()
	for point: Vector3 in [Vector3(-4.82, 0.95, 8), Vector3(4.82, 0.95, 8),
			Vector3(-4.82, 0.95, -8), Vector3(4.82, 0.95, -8)]:
		var pixel := broadcast.unproject_position(overlay._court.to_global(point))
		var screen_point := city_view.container.position + pixel * city_view.container.size / Vector2(city_view.viewport.size)
		check(stage.has_point(screen_point), "players can see both ends of each sideboard")
	var roll: Vector2 = overlay._roll.get_global_rect().get_center()
	var left: Vector2 = overlay._left.get_global_rect().get_center()
	var state = overlay.match_state
	# A mobile device can emit its synthesized mouse event before the raw
	# finger. An OS cancellation must discard the charge in either stream.
	_touch_mouse(roll, true)
	_finger(roll, true, 0)
	await create_timer(0.25).timeout
	_touch_mouse(roll, false)
	_finger(roll, false, 0, true)
	check_eq(state.phase, state.Phase.AIM, "a cancelled charge never releases a ball")
	if state.phase != state.Phase.AIM: return
	var original_angle: float = state.aim
	_finger(roll, true, 0)
	_finger(left, true, 1)
	await create_timer(0.22).timeout
	_finger(left, false, 1)
	check_lt(state.aim, original_angle - 0.08, "a second finger can aim while charging")
	check_gt(overlay._power.value, 0.1, "the first finger still charges the roll")
	_finger(roll, false, 0)
	check_eq(state.phase, state.Phase.ROLLING, "releasing the charge rolls once")
	await _wait_for_defense(state)
	var old_x: float = state.defender_x
	_finger(left, true, 0)
	await create_timer(0.18).timeout
	_finger(left, false, 0)
	check_lt(state.defender_x, old_x - 0.35, "touch moves the defender")
	var flight := create_timer(2.0)
	while state.phase == state.Phase.AIM and flight.time_left > 0.0: await process_frame
	check_eq(overlay._roll.text, "Dive")
	check(not overlay._roll.disabled)
	var dive_button: Vector2 = overlay._roll.get_global_rect().get_center()
	_finger(dive_button, true, 0)
	_finger(dive_button, false, 0)
	check(state.dive_used, "the touch action dives once the ball is in flight")
	var exit_at: Vector2 = overlay._leave.get_global_rect().get_center()
	_finger(exit_at, true, 1)
	_finger(exit_at, false, 1)
	check(host._bankline == null, "native touch alone can exit the stadium")
	check(not host.exploration.is_suspended(), "Explore resumes after touch exit")
	check(host.exploration.pedestrian.global_position.distance_to(threshold) < 0.09, "touch returns to the same gate")
	check(not controls.is_waiting_for_release(), "no fresh contact is needed to reset Explore touch")
	var walker := host.exploration.pedestrian
	var returned_to := walker.global_position
	# The host recalculates the Explore safe area on its next layout pass.
	for frame in 3: await process_frame
	var pad := controls.control_rect(&"move").get_center()
	_finger(pad, true, 0)
	var drag := InputEventScreenDrag.new()
	drag.index = 0
	drag.position = pad + Vector2(0, 40)
	drag.relative = Vector2(0, 40)
	drag.screen_relative = drag.relative
	root.push_input(drag, true)
	for frame in 28: await physics_frame
	_finger(drag.position, false, 0)
	check(walker.global_position.distance_to(returned_to) > 0.015, "the first new thumbstick contact moves the walker")


func test_gamepad_controls_explore_stadium_match_and_return() -> void:
	var threshold := await _at_gate()
	if not threshold.is_finite(): return
	var walker := host.exploration.pedestrian
	var start := threshold + Vector3(0, 0, 0.35)
	walker.place(Transform3D(Basis.IDENTITY, start))
	host.exploration.camera_rig.yaw = 0.0
	_joy_axis(JOY_AXIS_LEFT_Y, -1.0)
	await create_timer(1.3).timeout
	_joy_axis(JOY_AXIS_LEFT_Y, 0.0)
	check_lt(walker.global_position.z, start.z - 0.07, "left stick walks towards the stadium gate")
	var old_yaw := host.exploration.camera_rig.yaw
	_joy_axis(JOY_AXIS_RIGHT_X, 0.8)
	await create_timer(0.22).timeout
	_joy_axis(JOY_AXIS_RIGHT_X, 0.0)
	check(absf(host.exploration.camera_rig.yaw - old_yaw) > 0.1, "right stick controls the Explore camera")
	check(host.explore_hud._prompt_label.text.begins_with("Bottom button to play Zorvek"), "the gate advertises the controller button")
	_joy_button(JOY_BUTTON_A, true)
	for frame in 3: await physics_frame
	var overlay = host._bankline
	check(overlay != null, "A enters the stadium")
	_joy_button(JOY_BUTTON_A, false)
	if overlay == null: return
	var state = overlay.match_state
	check(overlay._instructions.text.contains("Hold the bottom button"), "the court shows controller guidance on entry")
	check_eq(state.phase, state.Phase.AIM, "the entry button release does not shoot")
	await process_frame
	var angle: float = state.aim
	_joy_axis(JOY_AXIS_LEFT_X, 0.8)
	_joy_button(JOY_BUTTON_A, true)
	await create_timer(0.30).timeout
	_joy_axis(JOY_AXIS_LEFT_X, 0.0)
	check_gt(state.aim, angle + 0.12, "left stick aims while A charges")
	check_gt(overlay._power.value, 0.16)
	_joy_button(JOY_BUTTON_A, false)
	check_eq(state.phase, state.Phase.ROLLING)
	await _wait_for_defense(state)
	var old_x: float = state.defender_x
	_joy_button(JOY_BUTTON_DPAD_RIGHT, true)
	await create_timer(0.18).timeout
	_joy_button(JOY_BUTTON_DPAD_RIGHT, false)
	check_gt(state.defender_x, old_x + 0.36, "the D-pad moves the defender")
	var flight := create_timer(2.0)
	while state.phase == state.Phase.AIM and flight.time_left > 0.0: await process_frame
	_joy_button(JOY_BUTTON_A, true)
	_joy_button(JOY_BUTTON_A, false)
	check(state.dive_used, "A dives instead of charging a shot while defending")
	_joy_button(JOY_BUTTON_B, true)
	_joy_button(JOY_BUTTON_B, false)
	check(host._bankline == null, "B exits directly to Explore")
	check(not host.exploration.is_suspended())
	check_eq(host.city_view_3d.viewport.get_camera_3d(), host.exploration.camera_rig.camera)
	var after_exit := walker.global_position
	_joy_axis(JOY_AXIS_LEFT_X, 1.0)
	await create_timer(0.4).timeout
	_joy_axis(JOY_AXIS_LEFT_X, 0.0)
	check(walker.global_position.distance_to(after_exit) > 0.015, "the controller can move again after exit")


func _wait_for_defense(state) -> void:
	var elapsed := create_timer(4.0)
	while state.possessions == 0 and elapsed.time_left > 0.0:
		await process_frame
	check_eq(state.possessions, 1, "the computer takes its turn")


func _finger(at: Vector2, pressed: bool, index: int, canceled: bool = false) -> void:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.position = at
	event.pressed = pressed
	event.canceled = canceled
	root.push_input(event, true)


func _touch_mouse(at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.device = InputEvent.DEVICE_ID_EMULATION
	root.push_input(event, true)


func _joy_axis(axis: JoyAxis, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	root.push_input(event, true)


func _joy_button(index: JoyButton, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = index
	event.pressed = pressed
	root.push_input(event, true)


func test_spectators_fill_seating_rows_for_the_match() -> void:
	var gate := await _at_gate()
	if not gate.is_finite(): return
	check(host.exploration.request_interaction())
	var court := host._bankline_court
	if court == null: return
	var spectators := court.get_node_or_null("Spectators") as Node3D
	check(spectators != null, "a crowd sits on the stadium's original terraces")
	if spectators == null: return
	var people := 0
	for child: MultiMeshInstance3D in spectators.get_children():
		people += child.multimesh.instance_count
		# The dummy renderer keeps instance counts but returns identity transforms.
		if DisplayServer.get_name() == "headless": continue
		for index in child.multimesh.instance_count:
			var point := child.multimesh.get_instance_transform(index).origin
			var radial := Vector2(point.x, point.z / 0.88).length()
			check_between(radial, 18.0, 29.0, "spectators sit in the bowl, clear of the court")
			check_between(point.y, 1.3, 8.8, "spectators sit at row height")
	check_gt(people, 100, "enough spectators to read as a crowd")
	host.escape()
	await process_frame
	check(not is_instance_valid(spectators), "spectators leave with the match")


func test_authored_stadium_masts_light_the_ground_at_night_outside_matches() -> void:
	var gate := await _at_gate()
	if not gate.is_finite(): return
	var city_view := host.city_view_3d
	check(city_view.world.find_children("StadiumBeam*", "SpotLight3D", true, false).is_empty(), "daytime masts are off")
	city_view.set_night_mode(true, true)
	var lights := city_view.world.find_children("StadiumBeam*", "SpotLight3D", true, false)
	check_eq(lights.size(), 6, "six existing stadium masts cast light")
	var lenses := city_view.world.find_children("StadiumLens*", "MeshInstance3D", true, false)
	check_eq(lenses.size(), 6, "each mast has a glowing lens")
	for lens: MeshInstance3D in lenses:
		check(lens.global_basis.get_scale().is_equal_approx(Vector3.ONE / 16.0), "the lens matches the scale of the authored mast")
	for light: SpotLight3D in lights:
		check_gt(light.light_energy, 0.0)
		var toward_field := Vector3(22, gate.y, 22) - light.global_position
		check_gt((-light.global_basis.z).normalized().dot(toward_field.normalized()), 0.98, "the beam points into the bowl")
	check(host.exploration.request_interaction())
	check_eq(city_view.world.find_children("StadiumBeam*", "SpotLight3D", true, false).size(), 6, "the same lights illuminate play")
	host.escape()
	city_view.set_night_mode(false, true)
	check(city_view.world.find_children("StadiumBeam*", "SpotLight3D", true, false).is_empty(), "dawn removes the lights")


func test_match_sounds_and_visible_reactions_follow_real_play() -> void:
	var gate := await _at_gate()
	if not gate.is_finite(): return
	host.audio.record_cues = true
	check(host.exploration.request_interaction())
	var overlay = host._bankline
	if overlay == null: return
	await process_frame
	var state = overlay.match_state
	state.reset(14)
	state.roll(state.aim, 1.0)
	for frame in 300:
		if state.phase == state.Phase.RESULT: break
		state.step(1.0 / 120.0, 0.0)
	check_eq(state.player_score, 1)
	for cue: StringName in [&"zorvek_whistle", &"zorvek_roll", &"zorvek_bank", &"zorvek_goal", &"crowd_cheer"]:
		check(host.audio.played.has(cue), "a real roll plays %s" % cue)
	var audience: Node3D = host._bankline_court.get_node("Spectators")
	check(is_instance_valid(audience.get("_reaction")), "a goal also triggers a visible cheer")
	var sounds := preload("res://scripts/exploration/stadium/zorvek_sounds.gd")
	var previous := PackedByteArray()
	for cue: StringName in sounds.LENGTHS:
		var sound := sounds.get_stream(cue)
		check_between(sound.get_length(), 0.14, 0.40, "court sounds are short one-shots")
		check_ne(sound.data, previous, "each cue has its own sample")
		previous = sound.data
	host.escape()


func test_held_touch_roll_overcharges_and_drops_the_meter() -> void:
	var gate := await _at_gate()
	if not gate.is_finite(): return
	host.exploration.set_touch_controls_enabled(true)
	check(host.exploration.request_interaction())
	var overlay = host._bankline
	if overlay == null: return
	for frame in 3: await process_frame
	var at: Vector2 = overlay._roll.get_global_rect().get_center()
	_finger(at, true, 0)
	await create_timer(1.25).timeout
	check_eq(overlay._power.value, 0.0)
	check_eq(overlay._call.text, "Held it too long")
	_finger(at, false, 0)
	check_lt(overlay.match_state.velocity.length(), 7.0, "the released touch rolls weakly")
	host.escape()


func test_gamepad_drives_and_pauses_explore() -> void:
	var gate := await _at_gate()
	if not gate.is_finite(): return
	var explore := host.exploration
	if not is_instance_valid(explore.car):
		check(false, "the session has a car")
		return
	check(explore._enter_vehicle({"actor": explore.car}), "begin in the driver's seat")
	_joy_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await create_timer(0.20).timeout
	check_gt(absf(explore.car.speed()), 0.01, "right trigger accelerates a vehicle")
	check(host.explore_hud.controls_hint().contains("Triggers accelerate"), "the driving hint follows controller input")
	_joy_button(JOY_BUTTON_START, true)
	_joy_button(JOY_BUTTON_START, false)
	await physics_frame
	check(explore.is_suspended(), "Start pauses Explore")
	_joy_axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	_joy_button(JOY_BUTTON_B, true)
	_joy_button(JOY_BUTTON_B, false)
	await physics_frame
	check(not explore.is_suspended(), "Back resumes Explore")
	check_lt(absf(explore.car.speed()), 0.01, "the car has no stale acceleration after the pause")


func test_gamepad_climbs_and_disconnect_releases_flight_input() -> void:
	var gate := await _at_gate()
	if not gate.is_finite(): return
	var explore := host.exploration
	var helicopter := explore.helicopter
	if not is_instance_valid(helicopter):
		check(false, "the session has a helicopter")
		return
	check(explore._enter_vehicle({"actor": helicopter}), "begin in the helicopter")
	var start := helicopter.global_position.y
	_joy_axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await create_timer(0.30).timeout
	check_gt(helicopter.global_position.y, start + 0.02, "right trigger climbs")
	Input.joy_connection_changed.emit(0, false)
	for i in 60: await physics_frame
	check_lt(absf(helicopter.velocity.y), 0.01, "disconnect settles to a hover")


func test_reboard_a_helicopter_landed_on_the_stadium_field() -> void:
	var gate := await _at_gate()
	if not gate.is_finite(): return
	var session := host.exploration
	var landing := session._parking_pose(Vector3(22, gate.y, 22), 2)
	check(not landing.is_empty(), "the stadium field has a legal landing")
	if landing.is_empty(): return
	var craft := session.helicopter as ExploreHelicopter
	craft.global_transform = landing.transform
	check(session._enter_vehicle({"actor": craft}))
	for frame in 12: await physics_frame
	check(craft.landed())
	check(session.request_interaction(), "the pilot can exit on the field")
	check_eq(session.occupied, session.pedestrian)
	check(host.explore_hud._prompt_label.text.contains("vehicle"), "the prompt offers reboarding")
	check(session.request_interaction())
	check_eq(session.occupied, craft, "the pilot reboards the same helicopter")
	check(not is_instance_valid(host._bankline), "boarding leaves the match closed")
	if session.occupied != craft: return
	check(session.request_interaction())
	session.pedestrian.place(Transform3D(Basis.IDENTITY, gate))
	session._publish_status()
	check(host.explore_hud._prompt_label.text.contains("Zorvek"), "the gate still offers the match")
	check(session.request_interaction() and is_instance_valid(host._bankline))


func test_a_vehicle_nearer_than_the_stadium_is_entered_from_the_apron() -> void:
	var gate := await _at_gate()
	if not gate.is_finite(): return
	var session := host.exploration
	var traffic := host.city_view_3d.traffic
	session.car.global_position += Vector3(4, 0, 0)
	session.helicopter.global_position += Vector3(-4, 0, 0)
	# A car stopped in the lane beside the stadium.
	var record := {}
	for heading: int in [1, -1]:
		var candidate := {"id": 7022, "type": &"road", "kind": &"compact", "domain": &"road", "cell": Vector2i(22, 24),
			"previous": Vector2i(22 - heading, 24), "next": Vector2i(22 + heading, 24), "lane": 0, "t": 0.5, "variant": 0,
			"turns": 0, "side": 1.0, "speed": 1.05, "length": CityTrafficCatalog.dimensions(&"compact").z, "stopped": true}
		if record.is_empty() or traffic.actor_pose(candidate).origin.z < traffic.actor_pose(record).origin.z: record = candidate
	traffic.actors.append(record)
	var pose: Transform3D = traffic.actor_pose(record)
	var near_edge: float = pose.origin.z - CityTrafficCatalog.dimensions(&"compact").x * 0.5
	# Standing at the car's door, the car is nearer than the stadium lot.
	var at_car := Vector3(pose.origin.x, pose.origin.y, near_edge - 0.05)
	session.pedestrian.place(Transform3D(Basis.IDENTITY, at_car))
	check(not StadiumAccess.nearby(host.sim.city, at_car).is_empty(), "the car stands on the stadium apron")
	session._publish_status()
	var prompt: String = host.explore_hud._prompt_label.text
	check(prompt.contains("enter") and not prompt.contains("Zorvek"), "the prompt offers the car the walker stands at: " + prompt)
	# At the edge of the lot, with the car still in reach, the match is nearer.
	var at_lot := Vector3(pose.origin.x, pose.origin.y, maxf(24.01, near_edge - 0.2))
	session.pedestrian.place(Transform3D(Basis.IDENTITY, at_lot))
	check(not session._vehicle_in_reach().is_empty(), "the car is still within entry reach")
	session._publish_status()
	check(host.explore_hud._prompt_label.text.contains("Zorvek"), "nearer the stadium, the match is offered: " + host.explore_hud._prompt_label.text)
	session.pedestrian.place(Transform3D(Basis.IDENTITY, at_car))
	check(session.request_interaction(), "Interact gets into the car")
	check_eq(session.mode, 1, "the walker is now driving")
	check(not is_instance_valid(host._bankline), "the match stays closed")
