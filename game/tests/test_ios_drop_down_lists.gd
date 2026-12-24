# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Drop-down lists on iOS. A tap in a scrolling window is replayed as a press
## and a release in one call. A list that opened on the press could lie over
## its own button, and the release then chose a row the player never saw.
extends "res://tests/exploration/async_test_case.gd"

const HostFixture := preload("res://tests/helpers/host_fixture.gd")


func _touch(point: Vector2, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.position = point
	event.pressed = pressed
	root.push_input(event, false)


func _tap(point: Vector2) -> void:
	_touch(point, true)
	for i in 3: await process_frame
	_touch(point, false)
	for i in 6: await process_frame


func _add_registry(host: Node) -> void:
	# The registry the game installs on iOS, without changing the OS here.
	var registry := IOSGestureScroll.Registry.new()
	registry.name = "IOSScrollRegistry"
	host.add_child(registry)


func test_a_list_over_its_own_button_opens_on_every_tap_and_changes_nothing() -> void:
	root.size = Vector2i(667, 375)
	var holder := Control.new()
	holder.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(holder)
	_add_registry(holder)
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(20, 20)
	scroll.size = Vector2(300, 340)
	var picker := OptionButton.new()
	picker.theme = UITheme.control_theme()
	picker.custom_minimum_size = Vector2(260, 44)
	for year in 7: picker.add_item("Founding year %d" % (1900 + year))
	scroll.add_child(picker)
	holder.add_child(scroll)
	for i in 6: await process_frame
	var popup := picker.get_popup()
	var shown := [0]
	popup.about_to_popup.connect(func() -> void: shown[0] += 1)
	# On a short screen the list is clamped over the button that opened it.
	popup.size_changed.connect(func() -> void: popup.position = Vector2i(20, 8))
	for turn in 4:
		await _tap(picker.get_global_rect().position + Vector2(24, 22))
		check(popup.visible, "tap %d opens the list" % (turn + 1))
		check(Rect2(popup.position, popup.size).has_point(picker.get_global_rect().position + Vector2(24, 22)), "fixture: the list covers the tapped point")
		check_eq(picker.selected, 0, "tap %d chooses nothing by itself" % (turn + 1))
		popup.hide()
		for i in 3: await process_frame
	check_eq(shown[0], 4, "every tap opened it once")
	holder.free()


func test_every_list_in_the_game_opens_on_release_on_ios_and_on_press_elsewhere() -> void:
	var host := HostFixture.make_host(self, "ios-lists")
	await HostFixture.settle(self, 4)
	var desktop := host.new_city_dialog.year_button
	check_eq(desktop.action_mode, BaseButton.ACTION_MODE_BUTTON_PRESS, "a mouse still opens a list on the press")
	_add_registry(host)
	# Windows built later are covered as they appear.
	for window: String in ["options", "advisors", "budget"]:
		host.open_window(window)
		await HostFixture.settle(self, 2)
	var late := OptionButton.new()
	host.open_window("options").add_child(late)
	var pickers := host.find_children("*", "OptionButton", true, false)
	check_gt(pickers.size(), 12, "fixture: the game's lists are there")
	for picker: OptionButton in pickers:
		check_eq(picker.action_mode, BaseButton.ACTION_MODE_BUTTON_RELEASE, "%s opens when the finger lifts" % picker.get_path())
	host.free()
	await process_frame
