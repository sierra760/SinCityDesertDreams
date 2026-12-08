# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Sliders inside scrolling forms leave the mouse wheel to the form: scrolling
## past one never changes its value. Dragging and keys still adjust it.
extends "res://tests/exploration/async_test_case.gd"

var holder: Control


func before_each() -> void:
	root.size = Vector2i(1280, 800)
	holder = Control.new()
	holder.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(holder)


func after_each() -> void:
	holder.free()
	await process_frame


func _sliders(node: Node, out: Array[Slider] = []) -> Array[Slider]:
	if node is Slider:
		out.append(node)
	for child in node.get_children():
		_sliders(child, out)
	return out


func _scroll_parent(control: Control) -> ScrollContainer:
	var node := control.get_parent()
	while node != null and not (node is ScrollContainer):
		node = node.get_parent()
	return node as ScrollContainer


func _wheel(at: Vector2, index: int) -> void:
	var move := InputEventMouseMotion.new()
	move.position = at
	move.global_position = at
	root.push_input(move)
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = index
		event.pressed = pressed
		event.factor = 1.0
		event.position = at
		event.global_position = at
		root.push_input(event)


func _check_all_leave_the_wheel(window: Node, expected: int, what: String) -> void:
	var found := _sliders(window)
	check_eq(found.size(), expected, what + " sliders found")
	for slider in found:
		check(_scroll_parent(slider) != null, "%s: %s sits in a scrolling form" % [what, slider.name])
		check(not slider.scrollable, "%s: %s ignores the wheel" % [what, slider.name])
		check(slider.editable and slider.focus_mode == Control.FOCUS_ALL, "%s: %s still takes drags and keys" % [what, slider.name])


func test_new_city_sliders_leave_the_wheel_to_the_form() -> void:
	var dialog := NewCityDialog.new()
	dialog.terrain_transport_factory = preload("res://tests/real_world/fake_terrain_transport.gd").new().make_transport
	holder.add_child(dialog)
	dialog.open()
	await process_frame
	_check_all_leave_the_wheel(dialog, 3, "New City")


func test_budget_funding_sliders_leave_the_wheel_to_the_form() -> void:
	var sim := make_simulation(flat_city())
	var budget := BudgetWindow.new()
	holder.add_child(budget)
	budget.bind(sim)
	budget.open()
	await process_frame
	var found := _sliders(budget)
	check_gt(found.size(), 0, "the Budget has funding sliders")
	for slider in found:
		check(_scroll_parent(slider) != null, "Budget: funding slider sits in a scrolling form")
		check(not slider.scrollable, "Budget: funding slider ignores the wheel")
	budget.free()
	sim.free()


func test_settings_sliders_leave_the_wheel_to_the_form() -> void:
	var options := OptionsWindow.new()
	holder.add_child(options)
	options.open()
	await process_frame
	_check_all_leave_the_wheel(options, 3, "Settings")


## The real event path: a wheel turn over a slider scrolls the form and keeps the value.
func test_wheel_over_a_slider_scrolls_the_form_and_keeps_the_value() -> void:
	var dialog := NewCityDialog.new()
	dialog.terrain_transport_factory = preload("res://tests/real_world/fake_terrain_transport.gd").new().make_transport
	holder.add_child(dialog)
	dialog.open()
	await process_frame
	await process_frame
	var slider := dialog.trees_slider
	var scroll := _scroll_parent(slider)
	check(scroll != null, "the form scrolls")
	if scroll == null:
		return
	# A tall form so there is somewhere to scroll at any window size.
	var content := scroll.get_child(0) as Control
	content.custom_minimum_size.y = scroll.size.y + 600.0
	await process_frame
	await process_frame
	scroll.scroll_vertical = 0
	scroll.ensure_control_visible(slider)
	await process_frame
	var before_value := slider.value
	var before_scroll := scroll.scroll_vertical
	var at := slider.get_global_rect().get_center()
	check(scroll.get_global_rect().has_point(at), "the slider is on screen")
	_wheel(at, MOUSE_BUTTON_WHEEL_DOWN)
	await process_frame
	check_eq(slider.value, before_value, "the wheel leaves the slider alone")
	check_gt(scroll.scroll_vertical, before_scroll, "and scrolls the form")
	# Keys still adjust a focused slider.
	slider.grab_focus()
	var key := InputEventAction.new()
	key.action = &"ui_right"
	key.pressed = true
	root.push_input(key)
	await process_frame
	check_eq(slider.value, before_value + 1.0, "keys still move the slider")
