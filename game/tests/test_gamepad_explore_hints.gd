# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Explore with a controller: the hints name the controller's buttons for
## everything the keyboard hints cover, and Select opens and closes the map.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const PREFERENCES := "user://test-gamepad-explore-hints.cfg"

var host: GameHost


func before_each() -> void:
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	root.size = Vector2i(1280, 800)
	host = MAIN.instantiate()
	host.preferences_path = PREFERENCES
	root.add_child(host)


func after_each() -> void:
	host.free()
	if FileAccess.file_exists(PREFERENCES): DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFERENCES))
	await physics_frame


func _enter() -> bool:
	var city := flat_city()
	for x in range(18,34): city.building.put(x,20,NetworkShapes.shape_id(NetworkShapes.Family.ROAD,10))
	host.begin_city(city,{},173,null)
	host.sim.set_process(false)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	host.city_view_3d.set_camera_state(Vector3(22.5,4*CityGeometry3D.HEIGHT,20.5),1,12)
	await physics_frame
	var entered := host.enter_explore()
	check(entered, "Explore starts on the road")
	if entered: host.exploration.set_physics_process(false)
	for i in 2: await process_frame
	return entered


func _pad_axis(axis: JoyAxis, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	root.push_input(event, true)


func _pad_button(button: JoyButton, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = pressed
	root.push_input(event, true)


func _tap(button: JoyButton) -> void:
	_pad_button(button, true)
	_pad_button(button, false)
	for i in 2: await process_frame


func _press_key(code: Key) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		root.push_input(event)
	for i in 2: await process_frame


func _use_pad() -> void:
	_pad_axis(JOY_AXIS_LEFT_Y, -0.9)
	await process_frame
	_pad_axis(JOY_AXIS_LEFT_Y, 0.0)
	await process_frame


func test_walking_hint_names_every_controller_action() -> void:
	if not await _enter(): return
	var keys := host.explore_hud.controls_hint()
	check(keys.contains("Mouse look") and keys.contains("sprint") and keys.contains("jump") and keys.contains("map"), "keyboard hint: " + keys)
	await _use_pad()
	var hint := host.explore_hud.controls_hint()
	for part: String in ["Left stick move", "Right stick look", "Left stick click sprint", "Left face button jump",
			"Bottom button interact", "Left bumper weapon", "Right bumper swing", "Top button camera", "Select map", "Start menu"]:
		check(hint.contains(part), "the walking hint has '%s': %s" % [part, hint])
	for wrong: String in ["Esc", "Mouse", "click to", "wheel", "WASD"]:
		check(not hint.contains(wrong), "the controller hint has no '%s': %s" % [wrong, hint])
	check(host.explore_hud._hint_panel.visible and host.explore_hud._hint_label.text == hint, "the hint is on screen")
	var usable := host.display_layout.logical_rect()
	check(usable.grow(0.1).encloses(host.explore_hud._hint_panel.get_global_rect()), "the longer hint stays on screen: %s" % host.explore_hud._hint_panel.get_global_rect())
	await _press_key(KEY_F24)
	check(host.explore_hud.controls_hint().contains("Mouse look"), "a key press returns the keyboard hint")


func test_vehicle_and_ride_hints_cover_camera_map_and_menu() -> void:
	if not await _enter(): return
	await _use_pad()
	var hud := host.explore_hud
	for context: String in ["ride", "fly", "rail", "drive"]:
		hud._hint_context = context
		var hint := hud.controls_hint()
		for part: String in ["Top button camera", "Select map", "Start menu"]:
			check(hint.contains(part), "%s hint has '%s': %s" % [context, part, hint])
		check(not hint.contains("Esc") and not hint.contains("Mouse"), "%s hint names no keys: %s" % [context, hint])
	hud._hint_context = "fly"
	check(hud.controls_hint().contains("Triggers climb and descend") and hud.controls_hint().contains("Bottom button exit (landed)"), hud.controls_hint())
	hud._hint_context = "drive"
	check(hud.controls_hint().contains("Left stick steer") and hud.controls_hint().contains("Left face button brake"), hud.controls_hint())
	hud._hint_context = "ride"
	check(hud.controls_hint().begins_with("Left stick walk"), hud.controls_hint())


func test_platform_line_names_the_controller_button() -> void:
	if not await _enter(): return
	var status := {"nearby":true,"station_id":0,"destinations":[{"id":2,"name":"West"},{"id":3,"name":"East"}],"selected_destination":3,"can_choose_destination":true}
	host.explore_hud.set_transit_status(status)
	check(host.explore_hud._transit_label.text.contains("Esc to change"), host.explore_hud._transit_label.text)
	await _use_pad()
	host.explore_hud.set_transit_status(status)
	check(host.explore_hud._transit_label.text.contains("To: East — Start to change"), host.explore_hud._transit_label.text)


func test_select_opens_and_closes_the_map() -> void:
	if not await _enter(): return
	var session := host.exploration
	var navigation := host.explore_hud.navigation
	check_eq(navigation._open_button.text, "Map (M)", "keyboard caption")
	await _tap(JOY_BUTTON_BACK)
	check(navigation.expanded and session.is_suspended(), "Select opens the map and pauses Explore")
	check_eq(navigation._close_button.text, "Close (Select)", "the close button names the controller button")
	check(navigation._caption.text.contains("Right stick"), "the map explains controller panning: " + navigation._caption.text)
	check(host.display_layout.logical_rect().grow(0.1).encloses(navigation._expanded.get_global_rect()), "the map stays on screen")
	_pad_button(JOY_BUTTON_BACK, true)
	for i in 5: await process_frame
	check(not navigation.expanded and not session.is_suspended(), "Select closes the map and resumes; holding it does not reopen")
	_pad_button(JOY_BUTTON_BACK, false)
	await process_frame
	check_eq(navigation._open_button.text, "Map (Select)", "the corner button names the controller button")
	await _tap(JOY_BUTTON_BACK)
	check(navigation.expanded)
	await _tap(JOY_BUTTON_B)
	check(not navigation.expanded and not session.is_suspended(), "the right face button closes the map too")
	await _press_key(KEY_F24)
	check_eq(navigation._open_button.text, "Map (M)", "a key press returns the key caption")


func test_select_keeps_a_manual_pause_and_waits_behind_a_dialog() -> void:
	if not await _enter(): return
	var session := host.exploration
	var navigation := host.explore_hud.navigation
	await _tap(JOY_BUTTON_START)
	check(session.is_suspended(), "Start opens the Explore menu")
	await _tap(JOY_BUTTON_BACK)
	check(navigation.expanded)
	await _tap(JOY_BUTTON_BACK)
	check(not navigation.expanded and session.is_suspended(), "a map opened from the menu returns to the menu")
	host.notice_dialog.show_notice("Notice", "Something happened.")
	for i in 2: await process_frame
	await _tap(JOY_BUTTON_BACK)
	check(not navigation.expanded, "Select does not open the map under a dialog")


# Guards against: a controller player being told to press a key or turn a
# mouse wheel when a weapon is switched or swung with empty hands.
func test_weapon_messages_name_the_bumpers_with_a_controller() -> void:
	if not await _enter(): return
	var exploration := host.exploration
	var swing := ExploreInputFrame.new()
	swing.attack = true
	var switch := ExploreInputFrame.new()
	switch.next_weapon = true
	exploration._handle_mayhem_input(swing)
	check(exploration._message.contains("turn the wheel"), "fixture: the keyboard wording comes first: " + exploration._message)
	await _use_pad()
	check(exploration._gamepad_hint_device != -1, "fixture: the controller is in use")
	exploration._handle_mayhem_input(swing)
	check_eq(exploration._message, "Empty hands. Press the left bumper to pick a weapon.")
	exploration._handle_mayhem_input(switch)
	check_eq(exploration._message, "Rubber Chicken: right bumper to swing, left bumper to switch.")
	for text: String in [exploration._message]:
		check(not text.contains("click") and not text.contains("wheel") and not text.contains("Tap"), text)
	await _press_key(KEY_W)
	exploration._handle_mayhem_input(switch)
	check(exploration._message.contains("or click to swing"), "the keyboard wording returns with the keyboard: " + exploration._message)
