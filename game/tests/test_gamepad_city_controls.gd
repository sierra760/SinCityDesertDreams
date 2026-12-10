# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Build with a controller: Start pauses and resumes, the triggers change
## the speed, and the camera controls keep working while a tool has focus.
## The footer's speed readout is the same pause control for a mouse or finger.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const PREFERENCES := "user://test-gamepad-city-controls.cfg"

var host: GameHost


func before_each() -> void:
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	root.size = Vector2i(1280, 800)
	host = MAIN.instantiate()
	host.preferences_path = PREFERENCES
	root.add_child(host)
	host.display_layout.set_ui_scale(100)
	host.begin_city(flat_city(20000), {}, 7, CityStats.new())
	host.sim.set_speed(GameClock.Speed.FAST)
	for i in 4: await process_frame


func after_each() -> void:
	host.free()
	if FileAccess.file_exists(PREFERENCES): DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFERENCES))
	await physics_frame


func _pad_axis(axis: JoyAxis, value: float, device := 0) -> void:
	var event := InputEventJoypadMotion.new()
	event.device = device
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


func _squeeze(axis: JoyAxis) -> void:
	# A trigger reports many values on its way down and back up.
	for value: float in [0.2, 0.6, 0.9, 1.0, 0.7, 0.4, 0.1, 0.0]:
		_pad_axis(axis, value)
	await process_frame


func _mouse(at: Vector2, pressed: bool) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion)
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = at
	event.global_position = at
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	root.push_input(event)


func _click(at: Vector2) -> void:
	_mouse(at, true)
	await process_frame
	_mouse(at, false)
	for i in 2: await process_frame


func test_start_pauses_and_resumes_at_the_last_speed() -> void:
	await _tap(JOY_BUTTON_START)
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "Start pauses the city")
	check_eq(host.status_bar.speed_label.text, "Paused")
	await _tap(JOY_BUTTON_START)
	check_eq(host.sim.speed, GameClock.Speed.FAST, "Start resumes at the speed the city had")
	_pad_button(JOY_BUTTON_START, true)
	for i in 6: await process_frame
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "a held Start pauses once")
	_pad_button(JOY_BUTTON_START, false)


func test_triggers_step_the_speed_once_per_squeeze() -> void:
	await _squeeze(JOY_AXIS_TRIGGER_RIGHT)
	check_eq(host.sim.speed, GameClock.Speed.FASTEST, "the right trigger speeds the city up one step")
	await _squeeze(JOY_AXIS_TRIGGER_RIGHT)
	check_eq(host.sim.speed, GameClock.Speed.FASTEST, "the fastest speed is the limit")
	await _squeeze(JOY_AXIS_TRIGGER_LEFT)
	check_eq(host.sim.speed, GameClock.Speed.FAST, "the left trigger slows the city one step")
	_pad_axis(JOY_AXIS_TRIGGER_LEFT, 1.0)
	for i in 6:
		_pad_axis(JOY_AXIS_TRIGGER_LEFT, 0.95)
		await process_frame
	check_eq(host.sim.speed, GameClock.Speed.MEDIUM, "a held trigger changes the speed once")
	_pad_axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
	await _squeeze(JOY_AXIS_TRIGGER_LEFT)
	await _squeeze(JOY_AXIS_TRIGGER_LEFT)
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "slowing past Slow pauses, as the key does")
	await _tap(JOY_BUTTON_START)
	check_eq(host.sim.speed, GameClock.Speed.SLOW, "Start resumes at the last running speed")


func test_start_and_triggers_wait_behind_a_dialog_and_before_founding() -> void:
	host.files.open_save_dialog()
	for i in 2: await process_frame
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "the dialog holds the city")
	await _tap(JOY_BUTTON_START)
	await _squeeze(JOY_AXIS_TRIGGER_RIGHT)
	host.save_dialog.close()
	for i in 2: await process_frame
	check_eq(host.sim.speed, GameClock.Speed.FAST, "the city returns to the speed it had")
	host.start_new_city({"name":"Shaping", "seed":123}, flat_city())
	for i in 3: await process_frame
	check_eq(host.stage, GameHost.Stage.EDITING)
	await _tap(JOY_BUTTON_START)
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "there is no clock to start before founding")
	check(host.status_bar.message_label.text.contains("Found the city"), "Start explains why nothing happened: " + host.status_bar.message_label.text)


func test_left_stick_and_bumpers_work_while_a_tool_has_focus() -> void:
	var view := host.city_view_3d
	await _tap(JOY_BUTTON_DPAD_DOWN)
	var focused := root.gui_get_focus_owner()
	check(focused != null and host.toolbar.is_ancestor_of(focused), "the D-pad starts at the tools")
	var start := view.center
	_pad_axis(JOY_AXIS_LEFT_X, 0.8)
	for i in 6: await process_frame
	_pad_axis(JOY_AXIS_LEFT_X, 0.0)
	await process_frame
	check(not view.center.is_equal_approx(start), "the left stick pans while a tool has focus")
	check_eq(root.gui_get_focus_owner(), focused, "the stick leaves the focus where the D-pad put it")
	var zoom := view.camera_size
	await _tap(JOY_BUTTON_RIGHT_SHOULDER)
	check_lt(view.camera_size, zoom, "the right bumper zooms in while a tool has focus")
	var angle := view.quarter_turn
	await _tap(JOY_BUTTON_X)
	check_eq(view.quarter_turn, posmod(angle + 1, 4), "the left face button rotates while a tool has focus")
	await _tap(JOY_BUTTON_START)
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "Start pauses while a tool has focus")


func test_left_stick_leaves_windows_and_text_fields_alone() -> void:
	var view := host.city_view_3d
	host.street_names.enter()
	for i in 2: await process_frame
	host.street_names.panel.name_edit.grab_focus()
	await process_frame
	var start := view.center
	_pad_axis(JOY_AXIS_LEFT_X, 0.8)
	for i in 6: await process_frame
	_pad_axis(JOY_AXIS_LEFT_X, 0.0)
	await process_frame
	check(view.center.is_equal_approx(start), "the stick does not pan while a text field has focus")
	host.street_names.leave()
	host.window_manager.open("budget")
	for i in 3: await process_frame
	start = view.center
	_pad_axis(JOY_AXIS_LEFT_X, 0.8)
	for i in 6: await process_frame
	_pad_axis(JOY_AXIS_LEFT_X, 0.0)
	await process_frame
	check(view.center.is_equal_approx(start), "the stick does not pan under an open window")


func test_footer_speed_readout_pauses_and_resumes_with_a_click() -> void:
	var control := host.status_bar.speed_label
	check(control is Button and control.is_visible_in_tree() and not control.disabled, "the speed readout is a control")
	check_eq(control.text, "Fast")
	check(not control.button_pressed, "a running city shows the control released")
	await _click(control.get_global_rect().get_center())
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "a click pauses")
	check_eq(control.text, "Paused")
	check(control.button_pressed, "a paused city shows the control pressed in")
	check_eq(root.gui_get_focus_owner(), null, "the click leaves the keyboard with the city")
	await _click(control.get_global_rect().get_center())
	check_eq(host.sim.speed, GameClock.Speed.FAST, "a second click resumes at the speed the city had")
	check(not control.button_pressed)
	# The footer row is shorter than a finger: the control answers over 44
	# points of height, all of it inside the footer.
	var rect := control.get_global_rect()
	var footer := host.status_bar.get_global_rect()
	check_lt(rect.size.y, 44.0, "the face fits a footer row")
	var hits := 0
	var outside := 0
	for y in range(int(footer.position.y) - 12, int(footer.end.y) + 12):
		var point := Vector2(rect.get_center().x, y + 0.5)
		if control._has_point(control.get_global_transform().affine_inverse() * point):
			hits += 1
			if not footer.has_point(point): outside += 1
	check_ge(hits, 44, "the touch target is 44 points tall")
	check_eq(outside, 0, "the touch target stays inside the footer")
	await _click(Vector2(rect.get_center().x, rect.end.y + 6.0))
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "a touch just below the face lands on the control")
	check_eq(host.status_bar.size.y, 48.0, "the control fits the footer's ordinary height")


func test_footer_speed_readout_is_plain_text_before_founding() -> void:
	host.start_new_city({"name":"Shaping", "seed":123}, flat_city())
	for i in 3: await process_frame
	var control := host.status_bar.speed_label
	check_eq(control.text, "Stopped")
	check(control.disabled, "there is nothing to press before founding")
	check_eq(control.focus_mode, Control.FOCUS_NONE, "focus skips it")
	check(not control.button_pressed)
	check(control.get_theme_stylebox("disabled") is StyleBoxEmpty, "it has no button face")
	await _click(control.get_global_rect().get_center())
	check_eq(host.sim.speed, GameClock.Speed.PAUSED)
	check_eq(host.stage, GameHost.Stage.EDITING)
	check(host.found_city())
	for i in 2: await process_frame
	check(not control.disabled, "founding makes it a control")


func test_speed_tooltip_follows_the_device_in_use() -> void:
	var control := host.status_bar.speed_label
	check(control.tooltip_text.contains("Click to pause or resume"), control.tooltip_text)
	await _tap(JOY_BUTTON_DPAD_DOWN)
	check(control.tooltip_text.contains("Start pauses or resumes") and control.tooltip_text.contains("triggers"), control.tooltip_text)
	var key := InputEventKey.new()
	key.keycode = KEY_F24
	key.pressed = true
	root.push_input(key)
	await process_frame
	check(control.tooltip_text.contains("Click to pause or resume"), "a key press returns the keyboard wording: " + control.tooltip_text)


func test_phone_footer_keeps_a_one_tap_pause_control() -> void:
	for display: Dictionary in [
		{"size":Vector2i(375,667),"safe":Rect2i(0,20,375,647)},
		{"size":Vector2i(390,844),"safe":Rect2i(0,47,390,763)}]:
		root.size = display.size
		host.display_layout.refresh_with_mobile_metrics(display.size,1.0,display.safe,0)
		for i in 6: await process_frame
		host.sim.set_speed(GameClock.Speed.FAST)
		host.select_tool(Tools.Kind.SUBWAY_STATION)
		for i in 3: await process_frame
		var bar := host.status_bar
		var pause: Button = bar.get("_touch_pause")
		check(pause != null and pause.is_visible_in_tree(), "the phone footer shows a pause control at %s" % display.size)
		if pause == null: continue
		var rect := pause.get_global_rect()
		check_ge(rect.size.x, 44.0, "44-point target width")
		check_ge(rect.size.y, 44.0, "44-point target height")
		check(bar.get_global_rect().grow(0.1).encloses(rect), "the control sits inside the footer: %s in %s" % [rect, bar.get_global_rect()])
		check(host.display_layout.logical_rect().grow(0.1).encloses(bar.get_global_rect()), "the footer stays on screen")
		var details: Button = bar.get("_details_button")
		check(host.display_layout.logical_rect().grow(0.1).encloses(details.get_global_rect()), "Details stays on screen: %s" % details.get_global_rect())
		check(not rect.intersects(details.get_global_rect()), "pause and Details do not overlap")
		for label: Label in [bar.population_label, bar.tourists_label]:
			check(not rect.intersects(label.get_global_rect()), "pause does not cover the counts")
		check(bar.size.y <= 64.0, "the phone footer stays compact: %s" % bar.size.y)
		var touch := InputEventScreenTouch.new()
		touch.position = rect.get_center()
		touch.pressed = true
		root.push_input(touch)
		await process_frame
		touch = InputEventScreenTouch.new()
		touch.position = rect.get_center()
		touch.pressed = false
		root.push_input(touch)
		for i in 3: await process_frame
		check_eq(host.sim.speed, GameClock.Speed.PAUSED, "one tap pauses at %s" % display.size)
		check(pause.button_pressed, "the control shows the city paused")
		pause.pressed.emit()
		for i in 2: await process_frame
		check_eq(host.sim.speed, GameClock.Speed.FAST, "the next tap resumes at the speed the city had")


func test_touch_speed_picker_changes_clock_on_phone_and_tablet() -> void:
	for dimensions: Vector2i in [Vector2i(375,667), Vector2i(1024,768)]:
		root.size = dimensions
		host.display_layout.refresh_with_mobile_metrics(dimensions,1.0,Rect2i(Vector2i.ZERO,dimensions))
		host.sim.set_speed(GameClock.Speed.PAUSED)
		for i in 4: await process_frame
		var bar := host.status_bar
		var picker := bar.touch_speed
		var pause := bar._touch_pause
		check(picker.is_visible_in_tree() and pause.is_visible_in_tree(), "both clock actions are on the face")
		check_eq(picker.text,"Paused")
		check_eq(pause.accessibility_name,"Resume the city")
		check_ge(picker.size.x,44.0)
		check_ge(picker.size.y,44.0)
		check(not picker.get_global_rect().intersects(pause.get_global_rect()))
		await _click(picker.get_global_rect().get_center())
		var popup := picker.get_popup()
		check(popup.visible,"pressing the current speed opens the choices")
		check_eq(host.sim.speed,GameClock.Speed.PAUSED,"the opening contact cannot choose a speed")
		check(host.display_layout.blocks_city_touch(),"the picker owns map input")
		check_eq(popup.item_count,GameClock.Speed.size())
		check_ge(popup.get_theme_constant("v_separation") + popup.get_theme_font_size("font_size"),44)
		# Medium is the middle of the five equal-height choices.
		await _click(Vector2(popup.position) + Vector2(popup.size) * 0.5)
		for i in 3: await process_frame
		check_eq(host.sim.speed,GameClock.Speed.MEDIUM)
		check_eq(picker.text,"Medium")
		check_eq(pause.accessibility_name,"Pause the city")
		pause.pressed.emit()
		check_eq(picker.text,"Paused")
		pause.pressed.emit()
		check_eq(picker.text,"Medium","Resume returns to the chosen speed")
		check(host.menu_bar.is_checked(&"speed",GameClock.Speed.MEDIUM))
