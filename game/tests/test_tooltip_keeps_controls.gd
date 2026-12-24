# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A tooltip is only a hint. While one shows, the controller, P and the arrow
## keys keep working in Build.
extends "res://tests/exploration/async_test_case.gd"

const HostFixture := preload("res://tests/helpers/host_fixture.gd")
var host: GameHost


func before_each() -> void:
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	root.size = Vector2i(1280, 800)
	host = HostFixture.make_host(self, "tooltip-controls")
	await HostFixture.settle(self, 6)


func after_each() -> void:
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	host.free()
	await process_frame


func _axis(axis: JoyAxis, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	root.push_input(event, true)


func _button(button: JoyButton) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = button
		event.pressed = pressed
		root.push_input(event, true)
		await HostFixture.settle(self, 2)


func _key(keycode: Key) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = keycode
		event.physical_keycode = keycode
		event.pressed = pressed
		root.push_input(event, true)
	await HostFixture.settle(self, 2)


func _tooltip() -> Window:
	for node: Node in root.find_children("*", "Window", true, false):
		var window := node as Window
		if window.visible and window.theme_type_variation == &"TooltipPanel": return window
	return null


## Rest the pointer on `control` until its tooltip shows.
func _rest_on(control: Control) -> void:
	var motion := InputEventMouseMotion.new()
	motion.device = -3 if host._gamepad_navigation.visible else 0
	motion.position = control.get_global_rect().get_center()
	motion.global_position = motion.position
	motion.relative = Vector2(1, 0)
	root.push_input(motion, true)
	for i in 240:
		await process_frame
		if _tooltip() != null: break
	check(_tooltip() != null, "fixture: the tooltip shows")


func test_controller_picks_the_tool_and_runs_the_city_under_a_tooltip() -> void:
	var road := host.toolbar.button_for(Tools.Kind.ROAD)
	_axis(JOY_AXIS_RIGHT_X, 0.6)
	await HostFixture.settle(self, 1)
	_axis(JOY_AXIS_RIGHT_X, 0.0)
	await HostFixture.settle(self, 2)
	check(host._gamepad_navigation.visible, "fixture: the controller's pointer shows")
	host._gamepad_navigation.position = road.get_global_rect().get_center()
	await _rest_on(road)
	await HostFixture.settle(self, 4)
	check(not host.display_layout.has_popup(), "a tooltip is not a menu")
	check(host._gamepad_navigation.visible, "the pointer stays")
	await _button(JOY_BUTTON_A)
	check_eq(host.tool, Tools.Kind.ROAD, "A presses the button under the pointer")
	var speed := host.sim.speed
	await _rest_on(host.toolbar.button_for(Tools.Kind.RAIL))
	await _button(JOY_BUTTON_START)
	check_ne(host.sim.speed, speed, "Start still runs the city")


func test_p_and_the_arrow_keys_work_under_a_tooltip() -> void:
	host.display_layout.release_city_focus()
	await _rest_on(host.toolbar.button_for(Tools.Kind.ROAD))
	check(not host.display_layout.blocks_city_keyboard(), "the arrow keys still pan")
	check(not host.display_layout.blocks_city_touch(), "and a finger still builds")
	var speed := host.sim.speed
	await _key(KEY_P)
	check_ne(host.sim.speed, speed, "P still runs the city")


func test_menus_and_lists_still_take_the_input() -> void:
	var popup := PopupMenu.new()
	popup.add_item("One")
	host.add_child(popup)
	popup.popup(Rect2i(200, 200, 120, 60))
	check(host.display_layout.has_popup(), "an open menu keeps its input")
	popup.hide()
	check(not host.display_layout.has_popup())
