# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A player with only a controller is never stuck at a text field: names are
## filled in or optional, the D-pad moves out of the field and the right
## face button closes or cancels.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const PREFERENCES := "user://test-gamepad-text-entry.cfg"

var host: GameHost


func before_each() -> void:
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	root.size = Vector2i(1280, 800)
	host = MAIN.instantiate()
	host.preferences_path = PREFERENCES
	root.add_child(host)
	for i in 3: await process_frame


func after_each() -> void:
	host.free()
	if FileAccess.file_exists(PREFERENCES): DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFERENCES))
	await physics_frame


func _begin() -> void:
	host.begin_city(flat_city(20000), {}, 7, CityStats.new())
	for i in 4: await process_frame


func _tap(button: JoyButton) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = button
		event.pressed = pressed
		root.push_input(event, true)
	for i in 2: await process_frame


## Press `button` until the focused control is a button captioned `caption`.
func _seek(button: JoyButton, caption: String) -> bool:
	for i in 24:
		var focused := root.gui_get_focus_owner()
		if focused is Button and (focused as Button).text == caption: return true
		await _tap(button)
	var last := root.gui_get_focus_owner()
	return last is Button and (last as Button).text == caption


## The D-pad moves focus out of `field` in at least one direction.
func _dpad_leaves(field: LineEdit) -> bool:
	for button: JoyButton in [JOY_BUTTON_DPAD_DOWN, JOY_BUTTON_DPAD_UP, JOY_BUTTON_DPAD_RIGHT]:
		field.grab_focus()
		await process_frame
		await _tap(button)
		if root.gui_get_focus_owner() != field and root.gui_get_focus_owner() != null: return true
	return false


func test_new_city_needs_no_typing() -> void:
	await _tap(JOY_BUTTON_A)
	var dialog := host.new_city_dialog
	check(dialog.is_open(), "the bottom button opens New City from the title")
	check_eq(root.gui_get_focus_owner(), dialog.name_edit, "the name field has focus first")
	var first_name := dialog.name_edit.text
	check(not first_name.strip_edges().is_empty(), "a city name is filled in")
	check(not dialog.seed_edit.text.strip_edges().is_empty(), "a seed is filled in")
	await _tap(JOY_BUTTON_DPAD_RIGHT)
	check_eq(root.gui_get_focus_owner(), dialog.reroll_button, "the D-pad reaches Another Name from the field")
	await _tap(JOY_BUTTON_A)
	check_ne(dialog.name_edit.text, first_name, "Another Name picks a different name without typing")
	check(await _dpad_leaves(dialog.name_edit), "the D-pad leaves the name field")
	check(await _dpad_leaves(dialog.seed_edit), "the D-pad leaves the seed field")
	dialog.name_edit.grab_focus()
	check(await _seek(JOY_BUTTON_DPAD_DOWN, "Cancel"), "the D-pad reaches the dialog's actions")
	check(await _seek(JOY_BUTTON_DPAD_RIGHT, "Shape City"), "the D-pad reaches Shape City")
	var suggested := dialog.name_edit.text.strip_edges()
	await _tap(JOY_BUTTON_A)
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline and (host.stage != GameHost.Stage.EDITING or host.loading_screen.visible):
		await process_frame
	check_eq(host.stage, GameHost.Stage.EDITING, "Shape City starts the city without typing")
	check_eq(host.sim.city.name, suggested, "the city carries the suggested name")


func test_right_button_closes_a_dialog_from_its_text_field() -> void:
	await _tap(JOY_BUTTON_A)
	check_eq(root.gui_get_focus_owner(), host.new_city_dialog.name_edit)
	await _tap(JOY_BUTTON_B)
	check(not host.new_city_dialog.is_open(), "the right button closes New City from the name field")
	await _begin()
	host.files.open_save_dialog()
	for i in 2: await process_frame
	check_eq(root.gui_get_focus_owner(), host.save_dialog.name_edit)
	check(not host.save_dialog.name_edit.text.is_empty(), "the save name is filled in")
	check(await _dpad_leaves(host.save_dialog.name_edit), "the D-pad leaves the save name")
	host.save_dialog.name_edit.grab_focus()
	check(await _seek(JOY_BUTTON_DPAD_DOWN, "Cancel") and await _seek(JOY_BUTTON_DPAD_RIGHT, "Save"), "the D-pad reaches Save")
	host.save_dialog.name_edit.grab_focus()
	await _tap(JOY_BUTTON_B)
	check(not host.save_dialog.is_open(), "the right button closes Save As from the name field")


func test_prompts_are_filled_in_or_optional() -> void:
	await _begin()
	var city_name := host.sim.city.name
	host.session.prompt_rename()
	for i in 2: await process_frame
	var field := host.notice_dialog.line_edit
	check_eq(root.gui_get_focus_owner(), field)
	check_eq(field.text, city_name, "the city's name is filled in")
	check(await _dpad_leaves(field), "the D-pad leaves the rename field")
	field.grab_focus()
	await _tap(JOY_BUTTON_B)
	check(not host.notice_dialog.is_open(), "the right button cancels the rename")
	check_eq(host.sim.city.name, city_name)
	host.construction.prompt_sign(Vector2i(30, 30))
	for i in 2: await process_frame
	check(host.notice_dialog.is_open() and root.gui_get_focus_owner() == field, "the sign prompt opens in its field")
	check(await _dpad_leaves(field), "the D-pad leaves the sign field")
	field.grab_focus()
	await _tap(JOY_BUTTON_B)
	check(not host.notice_dialog.is_open(), "the right button cancels the sign")
	check(host.sim.city.signs.is_empty(), "no sign was placed")
	check(host.open_cheat_dialog())
	for i in 2: await process_frame
	check(await _dpad_leaves(field), "the D-pad leaves the secret code field")
	field.grab_focus()
	await _tap(JOY_BUTTON_B)
	check(not host.notice_dialog.is_open(), "the right button closes the secret code box")


func test_mayor_name_is_optional_and_leaves_with_the_dpad() -> void:
	await _begin()
	host.window_manager.open("options")
	for i in 3: await process_frame
	var options := host.windows.options as OptionsWindow
	check(not root.gui_get_focus_owner() is LineEdit, "Settings does not open in a text field")
	check(not options.mayor_edit.placeholder_text.is_empty(), "an empty mayor name has a stand-in")
	check(await _dpad_leaves(options.mayor_edit), "the D-pad leaves the mayor name")
	options.mayor_edit.grab_focus()
	await _tap(JOY_BUTTON_B)
	check(host.window_manager.front() == null, "the right button closes Settings from the mayor name")


func test_right_button_stops_typing_a_street_name() -> void:
	await _begin()
	host.street_names.enter()
	for i in 2: await process_frame
	var field := host.street_names.panel.name_edit
	check(await _dpad_leaves(field), "the D-pad leaves the street name field")
	field.grab_focus()
	await process_frame
	await _tap(JOY_BUTTON_B)
	check(not field.has_focus(), "the right button stops typing")
	check(host.street_names.is_active(), "Street Names stays open after the first press")
	await _tap(JOY_BUTTON_B)
	check(not host.street_names.is_active(), "a second press leaves Street Names")


func test_place_search_is_optional_and_leaves_with_the_dpad() -> void:
	await _tap(JOY_BUTTON_A)
	var chooser := host.new_city_dialog.terrain_dialog
	chooser.open({})
	for i in 3: await process_frame
	check(not root.gui_get_focus_owner() is LineEdit, "the place chooser does not open in its search field")
	check(await _dpad_leaves(chooser.search_field), "the D-pad leaves the place search")
	chooser.search_field.grab_focus()
	await _tap(JOY_BUTTON_B)
	check(not chooser.visible, "the right button closes the place chooser from its search field")
	check(host.new_city_dialog.is_open(), "New City stays open")
