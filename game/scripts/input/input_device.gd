# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The kind of device the player used last, and the plain names of a
## controller's buttons for on-screen hints. Face buttons are named by their
## position so the same words fit every brand of controller.
class_name InputDevice
extends RefCounted

enum Kind { KEYBOARD_MOUSE, TOUCH, GAMEPAD }

const StandardGamepad := preload("res://scripts/ui/standard_gamepad.gd")

## Controller names for the actions the keyboard hints cover. "menu" and
## "back" have no keyboard binding of their own (Escape does both).
const PAD_LABELS := {
	"move": "Left stick", "look": "Right stick", "sprint": "Left stick click",
	"jump": "Left face button", "brake": "Left face button", "interact": "Bottom button",
	"explore_camera": "Top button", "attack": "Right bumper", "next_weapon": "Left bumper",
	"explore_map": "Select", "menu": "Start", "back": "Right button",
	"ascend": "Right trigger", "descend": "Left trigger",
	"pause": "Start", "faster": "Right trigger", "slower": "Left trigger",
	"rotate": "Left face button", "zoom_in": "Right bumper", "zoom_out": "Left bumper",
}

static var last: Kind = Kind.KEYBOARD_MOUSE


## Record the device behind `event`; true when the kind changed. Events the
## engine or the game synthesize (a mouse emulated from touch, the
## controller's own pointer) carry a negative device and never count, and a
## resting stick or trigger is not use.
static func note(event: InputEvent) -> bool:
	var kind := last
	if event is InputEventJoypadButton:
		if event.pressed: kind = Kind.GAMEPAD
	elif event is InputEventJoypadMotion:
		if StandardGamepad.is_actuated(event): kind = Kind.GAMEPAD
	elif event.device < 0:
		return false
	elif event is InputEventScreenTouch:
		if event.pressed: kind = Kind.TOUCH
	elif event is InputEventKey or event is InputEventMouseButton:
		if event.pressed: kind = Kind.KEYBOARD_MOUSE
	elif event is InputEventMouseMotion:
		kind = Kind.KEYBOARD_MOUSE
	if kind == last: return false
	last = kind
	return true


static func is_gamepad() -> bool:
	return last == Kind.GAMEPAD


## The controller's name for `action`, or "" when it has none.
static func pad_label(action: StringName) -> String:
	return String(PAD_LABELS.get(String(action), ""))
