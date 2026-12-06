# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends RefCounted

## Godot provides normalized SDL-style positions across its input backends.
## Keep one device per gesture so another pad cannot supply half of a stick
## or release an action it did not start.
const STICK_DEADZONE := 0.22
const TRIGGER_DEADZONE := 0.08

var device := -1
var _axes: Dictionary = {}
var _held: Dictionary = {}
var _pressed: Dictionary = {}


func motion(event: InputEventJoypadMotion) -> bool:
	if event.axis not in [JOY_AXIS_LEFT_X, JOY_AXIS_LEFT_Y, JOY_AXIS_RIGHT_X, JOY_AXIS_RIGHT_Y,
			JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]: return false
	if device != -1 and event.device != device: return false
	if device == -1 and not is_actuated(event): return false
	device = event.device
	_axes[event.axis] = event.axis_value
	return true


static func is_actuated(event: InputEventJoypadMotion) -> bool:
	if event.axis in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]: return event.axis_value > TRIGGER_DEADZONE
	return absf(event.axis_value) > STICK_DEADZONE


func button(event: InputEventJoypadButton) -> bool:
	if device != -1 and event.device != device: return false
	if event.pressed:
		device = event.device
		if not held(event.button_index): _pressed[event.button_index] = true
		_held[event.button_index] = true
	else:
		_held.erase(event.button_index)
	return true


func held(index: JoyButton) -> bool:
	return _held.has(index)


func take_press(index: JoyButton) -> bool:
	return _pressed.erase(index)


func stick(x_axis: JoyAxis, y_axis: JoyAxis) -> Vector2:
	var raw := Vector2(_axes.get(x_axis, 0.0), _axes.get(y_axis, 0.0))
	var length := raw.length()
	if length <= STICK_DEADZONE: return Vector2.ZERO
	return raw * (inverse_lerp(STICK_DEADZONE, 1.0, minf(length, 1.0)) / length)


func clear_stick(x_axis: JoyAxis, y_axis: JoyAxis) -> void:
	_axes.erase(x_axis)
	_axes.erase(y_axis)


func trigger(axis: JoyAxis) -> float:
	return inverse_lerp(TRIGGER_DEADZONE, 1.0, clampf(_axes.get(axis, 0.0), TRIGGER_DEADZONE, 1.0))


func reset() -> void:
	device = -1
	_axes.clear()
	_held.clear()
	_pressed.clear()
