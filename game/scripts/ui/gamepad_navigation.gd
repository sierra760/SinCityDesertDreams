# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends Node2D

const StandardGamepad := preload("res://scripts/ui/standard_gamepad.gd")
const POINTER_DEVICE := -3
const CURSOR := [Vector2(0, 0), Vector2(0, 19), Vector2(5, 14), Vector2(9, 21), Vector2(12, 19), Vector2(8, 12), Vector2(15, 12)]

var host: GameHost
var _pad := StandardGamepad.new()
var _clicking := false
var _sent_press := false
var _pointer_revision := 0
var _canceled_click_device := -1
## Triggers held past their press point, as [device, axis] pairs, so one
## squeeze changes the speed once.
var _triggers_held: Dictionary = {}
const TRIGGER_PRESS := 0.5
const TRIGGER_RELEASE := 0.3


func _ready() -> void:
	hide()
	Input.joy_connection_changed.connect(_connection_changed)
	get_window().focus_exited.connect(reset)
	_add_ui_button(&"ui_accept", JOY_BUTTON_A)
	_add_ui_button(&"ui_cancel", JOY_BUTTON_B)


func _add_ui_button(action: StringName, button: JoyButton) -> void:
	var binding := InputEventJoypadButton.new()
	binding.device = -1
	binding.button_index = button
	if not InputMap.action_has_event(action, binding): InputMap.action_add_event(action, binding)


func _draw() -> void:
	var outline := PackedVector2Array(CURSOR)
	draw_colored_polygon(outline, Color.WHITE)
	outline.append(CURSOR[0])
	draw_polyline(outline, Color.BLACK, 2.0, true)


func _available() -> bool:
	return not host.is_companion_session() and not host._application_suspended and host._window_in_foreground \
		and not host.loading_screen.visible


func _explore_owns_pad() -> bool:
	return host.is_exploring() and not host.exploration.is_suspended() and not host.is_explore_input_blocked()


## The left stick, bumpers and rotate button keep working the Build camera
## while a tool, footer or menu button has focus: the D-pad moves that focus.
## A window, dialog, menu or text field takes them instead.
func _can_pan() -> bool:
	if not _build_owns_pad() or host.window_manager.front() != null: return false
	var focus := get_viewport().gui_get_focus_owner()
	return focus == null or host._is_city_chrome(focus)


func _build_owns_pad() -> bool:
	return host.in_game and not host.is_exploring() and not host.is_touch_camera_input_blocked() \
		and host.city_view_3d.active and host.city_view_3d.aerial_controls_enabled


func handle_event(event: InputEvent) -> bool:
	if event.device == POINTER_DEVICE: return false
	if event is InputEventMouseMotion or (event is InputEventMouseButton and event.pressed) or (event is InputEventScreenTouch and event.pressed):
		reset()
		return false
	if not (event is InputEventJoypadButton or event is InputEventJoypadMotion): return false
	if event is InputEventJoypadMotion and event.axis in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT] \
			and event.axis_value < TRIGGER_RELEASE:
		_triggers_held.erase([event.device, event.axis])
	if not _available() or is_instance_valid(host._bankline): return false
	# A PopupMenu has its own viewport and uses Godot's native focus actions.
	if host.display_layout.has_popup():
		reset()
		return false
	if event is InputEventJoypadMotion:
		if _explore_owns_pad(): return false
		match event.axis:
			JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y:
				if not _pad.motion(event): return false
				if not visible and _pad.stick(JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y) != Vector2.ZERO:
					position = get_viewport().get_visible_rect().get_center()
					host._pointer_navigation = true
					host._release_pointer_focus()
					show()
					_send_motion(Vector2.ZERO)
				return true
			JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y:
				if _can_pan(): return _pad.motion(event)
			JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT:
				return _handle_trigger(event)
		return false
	return _handle_button(event)


## In Build the left trigger slows the city one step and the right trigger
## speeds it up one step.
func _handle_trigger(event: InputEventJoypadMotion) -> bool:
	var key := [event.device, event.axis]
	if event.axis_value < TRIGGER_PRESS or _triggers_held.has(key): return false
	_triggers_held[key] = true
	if not _build_owns_pad(): return false
	host.step_speed(1 if event.axis == JOY_AXIS_TRIGGER_RIGHT else -1)
	return true


func _handle_button(event: InputEventJoypadButton) -> bool:
	var button := event.button_index
	if button == JOY_BUTTON_A and event.device == _canceled_click_device:
		_canceled_click_device = -1
		if not event.pressed: return true
	if button == JOY_BUTTON_B or (button == JOY_BUTTON_START and host.is_exploring()):
		if event.pressed:
			if _clicking:
				if event.device == _pad.device: reset()
			else:
				if host.is_exploring(): host.exploration.note_gamepad_input(event.device)
				if _typing_street_name():
					# Escape leaves that field to its typing, and a controller has
					# no other way out of it: stop the edit, as the system Back does.
					host.escape(true)
				else:
					# Run the same close, cancel or pause path as Escape, including
					# a focused text field, key capture and modal-specific handling.
					_send_escape()
		return true
	if button == JOY_BUTTON_START:
		# Start pauses the city or resumes it at its last speed.
		if event.pressed and host.in_game: host.toggle_pause()
		return host.in_game
	if button == JOY_BUTTON_BACK and host.is_exploring():
		# Select opens and closes the Explore map, as its key does.
		if event.pressed and not _clicking and not host.is_input_blocked() and host.window_manager.front() == null:
			host.exploration.note_gamepad_input(event.device)
			host.exploration.toggle_navigation()
		return true
	if _explore_owns_pad(): return false
	if button in [JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT]:
		if _clicking: return true
		if event.pressed:
			reset()
			host._pointer_navigation = false
			if host.is_exploring() and host.exploration.is_suspended():
				host.exploration.note_gamepad_input(event.device)
				if get_viewport().gui_get_focus_owner() == null and not host.is_input_blocked() and host.window_manager.front() == null:
					host.explore_hud.focus_resume_button()
			return host._begin_keyboard_navigation()
		return false
	if button == JOY_BUTTON_A and visible:
		if event.device != _pad.device: return true
		if event.pressed != _clicking:
			_clicking = event.pressed
			_send_button(_clicking)
		return true
	if not _can_pan() or button not in [JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_RIGHT_SHOULDER, JOY_BUTTON_X]: return false
	if not _pad.button(event): return true
	if _pad.take_press(button):
		match button:
			JOY_BUTTON_LEFT_SHOULDER: host.city_view_3d.zoom_out()
			JOY_BUTTON_RIGHT_SHOULDER: host.city_view_3d.zoom_in()
			JOY_BUTTON_X: host.city_view_3d.cycle_rotation()
		if visible: _send_motion(Vector2.ZERO)
	return true


func _process(delta: float) -> void:
	if _pad.device == -1: return
	if not _available() or _explore_owns_pad() or host.display_layout.has_popup() or is_instance_valid(host._bankline):
		reset()
		return
	var step := minf(delta, 0.05)
	var panned := false
	if _can_pan():
		var pan := _pad.stick(JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y)
		if pan != Vector2.ZERO:
			host.city_view_3d.pan_with_axis(pan, step)
			panned = true
	else:
		_pad.clear_stick(JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y)
	if not visible: return
	var bounds := get_viewport().get_visible_rect()
	var motion := _pad.stick(JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y)
	var next := (position + motion * motion.length() * bounds.size.y * step).clamp(bounds.position, bounds.end - Vector2.ONE)
	if next != position or panned:
		var relative := next - position
		position = next
		_send_motion(relative)


func reset() -> void:
	if _pad.device == -1: return
	# Invalidate any deferred clicks and motion that have not reached the GUI.
	_pointer_revision += 1
	if _clicking: _canceled_click_device = _pad.device
	_clicking = false
	if _sent_press:
		_sent_press = false
		host.cancel_map_gesture()
		_send_button(false, true)
	_pad.reset()
	hide()


func _typing_street_name() -> bool:
	return host.in_game and host.street_names != null and host.street_names.is_active() \
		and host.street_names.panel.name_edit.has_focus() and not host.is_input_blocked() \
		and host.window_manager.front() == null


func _connection_changed(device: int, connected: bool) -> void:
	if not connected:
		for key: Array in _triggers_held.keys():
			if key[0] == device: _triggers_held.erase(key)
	if not connected and device == _pad.device: reset()


## Feed the viewport in its own coordinates. This also works on platforms
## without a system pointer and gives the GUI first refusal on a click.
func _send_motion(relative: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.device = POINTER_DEVICE
	event.position = position
	event.global_position = position
	event.relative = relative
	event.screen_relative = relative
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if _clicking else 0
	_dispatch_mouse.call_deferred(event, _pointer_revision)


func _send_button(pressed: bool, canceled := false) -> void:
	var event := InputEventMouseButton.new()
	event.device = POINTER_DEVICE
	event.position = position
	event.global_position = position
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	event.pressed = pressed
	event.canceled = canceled
	if canceled:
		get_viewport().push_input.call_deferred(event, true)
	else:
		_dispatch_mouse.call_deferred(event, _pointer_revision)


func _dispatch_mouse(event: InputEventMouse, revision: int) -> void:
	if revision != _pointer_revision: return
	if event is InputEventMouseButton: _sent_press = event.pressed
	get_viewport().push_input(event, true)


func _send_escape() -> void:
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.device = POINTER_DEVICE
		event.keycode = KEY_ESCAPE
		event.physical_keycode = KEY_ESCAPE
		event.pressed = pressed
		get_viewport().push_input.call_deferred(event, true)
