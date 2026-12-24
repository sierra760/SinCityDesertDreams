# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The rules sheet can be read on a short screen, and scrolled from the
## keyboard and a controller.
extends "res://tests/exploration/async_test_case.gd"

const COMSTOCK := &"arcology_comstock"
const ORBIT := &"arcology_orbit"
var sim: Simulation
var layout: DisplayLayout
var overlay: CasinoTableOverlay


func before_each() -> void:
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	sim = make_simulation(flat_city(1000000), 7)
	sim.set_speed(GameClock.Speed.PAUSED)
	layout = DisplayLayout.new()
	root.add_child(layout)
	layout.bind(root)
	overlay = CasinoTableOverlay.new()
	root.add_child(overlay)
	overlay.bind_layout(layout)
	CasinoTableOverlay.animation_scale = 0.0


func after_each() -> void:
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	CasinoTableOverlay.animation_scale = 1.0
	overlay.free()
	layout.free()
	sim.free()
	root.content_scale_factor = 1.0
	await process_frame


func _settle(frames := 8) -> void:
	for i in frames: await process_frame


func _phone(size: Vector2i, safe: Rect2i) -> void:
	root.size = size
	layout.refresh_with_mobile_metrics(size, 1.0, safe)
	await _settle()


func _desktop(size: Vector2i, percent := 100) -> void:
	root.size = size
	layout.ui_scale = percent
	layout.refresh_with_metrics(size, 1.0)
	await _settle()


func _open_rules(kind := &"blackjack", resort := COMSTOCK) -> ScrollContainer:
	overlay.open(sim, resort, kind, CasinoRng.new(11))
	await _settle()
	overlay.chrome.rules_button.button_pressed = true
	await _settle()
	return overlay.rules_label.get_parent() as ScrollContainer


func _key(code: Key) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = pressed
		root.push_input(event, true)
	await _settle(2)


func test_rules_use_the_whole_screen_on_a_short_display() -> void:
	for profile: Array in [[Vector2i(844, 390), Rect2i(47, 0, 750, 369)], [Vector2i(667, 375), Rect2i(0, 0, 667, 375)]]:
		await _phone(profile[0], profile[1])
		var scroll := await _open_rules()
		check_ge(scroll.size.y, 220.0, "%s: ten lines at a time, not three" % profile[0])
		check(layout.logical_rect().encloses(overlay.rules_panel.get_global_rect()), "%s: inside the safe area" % profile[0])
		var close := overlay.rules_panel.find_child("CloseRules", true, false) as Button
		check(layout.logical_rect().encloses(close.get_global_rect()) and close.size.y >= 44.0)
		close.pressed.emit()
		check(not overlay.rules_panel.visible)
		check(overlay.chrome.rules_button.has_focus(), "focus returns to Rules")
		overlay.force_close()
	await _desktop(Vector2i(1280, 800), 200)
	check_ge((await _open_rules()).size.y, 220.0, "a large interface on a small window too")
	overlay.force_close()
	await _desktop(Vector2i(1280, 800))
	await _open_rules()
	check(overlay._table_area.get_global_rect().encloses(overlay.rules_panel.get_global_rect()), "a roomy screen keeps them over the table")


func test_a_launch_in_flight_keeps_cash_out_beside_the_rules() -> void:
	await _phone(Vector2i(844, 390), Rect2i(47, 0, 750, 369))
	overlay.open(sim, ORBIT, &"trajectory", CasinoRng.new(11))
	overlay.press_chip(0)
	CasinoTableOverlay.animation_scale = 1.0
	overlay.perform_action(&"launch")
	check(overlay.round_in_progress(), "fixture: a launch climbs")
	overlay.chrome.rules_button.button_pressed = true
	await _settle(4)
	var cash_out := overlay.bet_bar.action_buttons.get(&"cash_out", null) as Button
	check(cash_out != null and cash_out.is_visible_in_tree() and not overlay.rules_panel.get_global_rect().intersects(cash_out.get_global_rect()), "Cash out stays in reach")


func test_keys_scroll_the_rules_to_their_end_and_stay_there() -> void:
	for setup: Array in [[Vector2i(1280, 800), 200], [Vector2i(1280, 720), 100]]:
		await _desktop(setup[0], setup[1])
		var scroll := await _open_rules()
		var close := overlay.rules_panel.find_child("CloseRules", true, false) as Button
		var bar := scroll.get_v_scroll_bar()
		check_gt(bar.max_value - bar.page, 1.0, "fixture: the rules need scrolling")
		await _key(KEY_DOWN)
		check_gt(scroll.scroll_vertical, 0, "Down scrolls")
		await _key(KEY_UP)
		check_eq(scroll.scroll_vertical, 0, "Up scrolls back")
		await _key(KEY_PAGEDOWN)
		check_gt(scroll.scroll_vertical, 66, "Page Down goes further")
		await _key(KEY_END)
		check_ge(float(scroll.scroll_vertical), bar.max_value - bar.page - 1.0, "End shows the last line")
		await _key(KEY_HOME)
		check_eq(scroll.scroll_vertical, 0)
		for code: Key in [KEY_TAB, KEY_LEFT, KEY_RIGHT, KEY_DOWN]:
			await _key(code)
			check(close.has_focus(), "focus never moves to the table behind")
		check_eq(overlay.game.total_staked(), 0)
		await _key(KEY_ENTER)
		check(not overlay.rules_panel.visible, "Enter closes the rules")
		overlay.force_close()


func test_a_controller_scrolls_the_rules() -> void:
	await _desktop(Vector2i(1280, 720))
	var scroll := await _open_rules()
	for i in 3:
		for pressed: bool in [true, false]:
			var event := InputEventJoypadButton.new()
			event.button_index = JOY_BUTTON_DPAD_DOWN
			event.pressed = pressed
			root.push_input(event, true)
		await _settle(2)
	check_gt(scroll.scroll_vertical, 60, "the D-pad scrolls")
	check((overlay.rules_panel.find_child("CloseRules", true, false) as Button).has_focus())
