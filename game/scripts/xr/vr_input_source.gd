# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Headset controllers as a third Explore input source, beside the keyboard
## and touch. It turns one controller sample into an `ExploreInputFrame` plus
## a turn of the view. The layout follows common Quest games:
##
## On foot: left stick walks where the player looks, a left stick click
## sprints until the player stops, right stick turns (snap 45 degrees by
## default, smooth as an option), A jumps, the right grip interacts (get in or
## out, doors, plaques), the right trigger swings the weapon and B picks the
## next one.
## Driving (cars, buses, trucks, boats): the right trigger accelerates with
## its pressure, the left trigger brakes and then reverses, the left stick
## steers and the right grip gets out.
## Flying: left stick flies forward, back and sideways, right stick turns,
## the right trigger climbs and the left trigger descends.
## The menu button opens the Explore menu in every mode.
class_name VrInputSource
extends RefCounted

const DEADZONE := .15
const SNAP_ON := .7
const SNAP_OFF := .35
const BUTTONS: Array[StringName] = [&"a", &"b", &"x", &"y", &"menu", &"left_trigger", &"left_grip",
	&"right_trigger", &"right_grip", &"left_stick_click"]

var turn_mode := "snap"
var snap_radians := deg_to_rad(45.0)
var smooth_radians_per_second := deg_to_rad(90.0)
## The menu button went down this sample.
var menu_pressed := false
## How much the view turned this sample, in radians (positive turns left).
var turn := 0.0
## A snap turn happened this sample, for the comfort vignette.
var snapped := false
var _previous: Dictionary = {}
var _snap_ready := true
var _move_ready := true
var _sprinting := false


func configure(settings: Dictionary) -> void:
	turn_mode = String(settings.get("vr_turn_mode", "snap"))
	snap_radians = deg_to_rad(float(settings.get("vr_snap_angle", 45)))
	smooth_radians_per_second = deg_to_rad(float(settings.get("vr_smooth_turn_speed", 90.0)))


## Buttons already held (entering Explore, or a menu just closed) do nothing
## until released, and a held stick must return to centre first.
func arm(state: Dictionary = {}) -> void:
	_previous.clear()
	for button: StringName in BUTTONS: _previous[button] = _held(state, button) if state.has(button) else true
	_move_ready = false
	_snap_ready = false
	_sprinting = false


## One controller sample: {left_stick, right_stick: Vector2 (up is +y),
## left_trigger, right_trigger: 0..1 (or booleans)} and the other booleans
## named in BUTTONS, for the travel `mode` (ExploreActorProfile.Mode). Returns
## the frame for actor physics; `turn`, `snapped` and `menu_pressed` describe
## the same sample.
func sample(state: Dictionary, delta: float, mode: int = ExploreActorProfile.Mode.WALK) -> ExploreInputFrame:
	var frame := ExploreInputFrame.idle()
	var left := _stick(state.get("left_stick", Vector2.ZERO))
	var right := _stick(state.get("right_stick", Vector2.ZERO))
	var right_pull := _pull(state, &"right_trigger")
	var left_pull := _pull(state, &"left_trigger")
	if not _move_ready and left.length() < .2 and right_pull < .2 and left_pull < .2: _move_ready = true
	if _move_ready:
		match mode:
			ExploreActorProfile.Mode.DRIVE:
				# Negative is forward, as on the keyboard; pulling the left
				# trigger against the motion brakes, then reverses.
				# Steering and speed are separate axes: full lock never
				# takes away throttle.
				frame.move = Vector2(clampf(left.x, -1.0, 1.0), clampf(left_pull-right_pull, -1.0, 1.0))
			ExploreActorProfile.Mode.FLY:
				frame.move = Vector2(left.x, -left.y).limit_length(1.0)
				frame.vertical = clampf(right_pull-left_pull, -1.0, 1.0)
			_:
				frame.move = Vector2(left.x, -left.y).limit_length(1.0)
	var walking := mode == ExploreActorProfile.Mode.WALK
	if walking and _edge(state, &"left_stick_click"): _sprinting = not _sprinting
	if not walking or left.length() < .2: _sprinting = false
	frame.sprint = _sprinting
	frame.jump = _edge(state, &"a")
	frame.interact = _edge(state, &"right_grip")
	frame.attack = walking and _edge(state, &"right_trigger")
	frame.next_weapon = walking and _edge(state, &"b")
	menu_pressed = _edge(state, &"menu")
	turn = 0.0
	snapped = false
	var steer := right.x
	if turn_mode == "smooth":
		if absf(steer) > DEADZONE: turn = -steer*smooth_radians_per_second*clampf(delta, 0.0, .1)
	else:
		if absf(steer) < SNAP_OFF: _snap_ready = true
		elif _snap_ready and absf(steer) >= SNAP_ON:
			turn = -signf(steer)*snap_radians
			snapped = true
			_snap_ready = false
	for button: StringName in BUTTONS: _previous[button] = _held(state, button)
	return frame


## A trigger's pull, 0..1; a boolean sample counts as fully pulled or not.
func _pull(state: Dictionary, trigger: StringName) -> float:
	var value: Variant = state.get(trigger, 0.0)
	if value is bool: return 1.0 if value else 0.0
	if value is float or value is int:
		var pull := clampf(float(value), 0.0, 1.0)
		return 0.0 if pull < .05 else pull
	return 0.0


func _held(state: Dictionary, button: StringName) -> bool:
	var value: Variant = state.get(button, false)
	if value is float: return value > .5
	return bool(value)


func _edge(state: Dictionary, button: StringName) -> bool:
	return _held(state, button) and not bool(_previous.get(button, false))


func _stick(value: Variant) -> Vector2:
	if not value is Vector2 or not (value as Vector2).is_finite(): return Vector2.ZERO
	var stick: Vector2 = (value as Vector2).limit_length(1.0)
	return Vector2.ZERO if stick.length() < DEADZONE else stick


## Read a sample from the two tracked controllers, using the names of the
## engine's default OpenXR action map.
static func read_controllers(left: XRController3D, right: XRController3D) -> Dictionary:
	var state := {}
	if is_instance_valid(left) and left.get_is_active():
		state["left_stick"] = left.get_vector2("primary")
		state["left_trigger"] = left.get_float("trigger")
		state["left_grip"] = left.get_float("grip") > .5
		state["x"] = left.is_button_pressed("ax_button")
		state["y"] = left.is_button_pressed("by_button")
		state["menu"] = left.is_button_pressed("menu_button")
		state["left_stick_click"] = left.is_button_pressed("primary_click")
	if is_instance_valid(right) and right.get_is_active():
		state["right_stick"] = right.get_vector2("primary")
		state["right_trigger"] = right.get_float("trigger")
		state["right_grip"] = right.get_float("grip") > .5
		state["a"] = right.is_button_pressed("ax_button")
		state["b"] = right.is_button_pressed("by_button")
	return state
