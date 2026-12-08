# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The last device used decides which names on-screen hints show. Synthetic
## events and a resting stick never count as use.
extends "res://tests/test_case.gd"


func before_each() -> void:
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE


func _key(device := 0) -> InputEventKey:
	var event := InputEventKey.new()
	event.device = device
	event.keycode = KEY_W
	event.pressed = true
	return event


func _axis(value: float, axis := JOY_AXIS_LEFT_X) -> InputEventJoypadMotion:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	return event


func _pad(pressed := true) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.button_index = JOY_BUTTON_A
	event.pressed = pressed
	return event


func test_a_controller_press_or_a_pushed_stick_selects_the_controller() -> void:
	check(not InputDevice.is_gamepad(), "keys and mouse are the starting device")
	check(not InputDevice.note(_axis(0.1)), "stick drift is not use")
	check(not InputDevice.note(_pad(false)), "a button release is not use")
	check(InputDevice.note(_pad()), "a controller press changes the device")
	check(InputDevice.is_gamepad())
	check(not InputDevice.note(_pad()), "a second press reports no change")
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	check(InputDevice.note(_axis(0.9)), "a pushed stick changes the device")
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	check(InputDevice.note(_axis(0.6, JOY_AXIS_TRIGGER_RIGHT)), "a squeezed trigger changes the device")


func test_keys_mouse_and_touch_take_the_hints_back() -> void:
	InputDevice.last = InputDevice.Kind.GAMEPAD
	check(InputDevice.note(_key()), "a key press returns to keyboard hints")
	check_eq(InputDevice.last, InputDevice.Kind.KEYBOARD_MOUSE)
	InputDevice.last = InputDevice.Kind.GAMEPAD
	check(InputDevice.note(InputEventMouseMotion.new()), "moving the mouse returns to keyboard hints")
	var touch := InputEventScreenTouch.new()
	touch.pressed = true
	check(InputDevice.note(touch), "a finger selects touch")
	check_eq(InputDevice.last, InputDevice.Kind.TOUCH)
	check(not InputDevice.is_gamepad())


func test_synthetic_events_never_change_the_device() -> void:
	InputDevice.last = InputDevice.Kind.GAMEPAD
	# The controller's own pointer and Escape, and a mouse emulated from touch.
	var pointer := InputEventMouseMotion.new()
	pointer.device = -3
	check(not InputDevice.note(pointer))
	check(not InputDevice.note(_key(-3)))
	var emulated := InputEventMouseButton.new()
	emulated.device = InputEvent.DEVICE_ID_EMULATION
	emulated.pressed = true
	check(not InputDevice.note(emulated))
	check(InputDevice.is_gamepad(), "the controller keeps its hints")


func test_every_explore_action_has_a_controller_name() -> void:
	for action: String in ["move", "look", "sprint", "jump", "brake", "interact", "explore_camera", "attack",
			"next_weapon", "explore_map", "menu", "back", "ascend", "descend", "pause", "faster", "slower"]:
		check(not InputDevice.pad_label(action).is_empty(), action + " has a controller name")
	check_eq(InputDevice.pad_label(&"no_such_action"), "")
