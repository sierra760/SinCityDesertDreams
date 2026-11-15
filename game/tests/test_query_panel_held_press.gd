# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The open inspector is redrawn after simulated days whenever its figures
## change. A click held on its More details or Tourism button across such a
## redraw must still count: hiding or moving a button mid-press drops it.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const PREFERENCES := "user://test-query-panel-held-press.cfg"
const SITE := Vector2i(40, 40)

var host: GameHost


func before_each() -> void:
	root.size = Vector2i(1280, 800)
	host = MAIN.instantiate()
	host.preferences_path = PREFERENCES
	root.add_child(host)
	var city := flat_city(20000)
	city.stamp_building(SITE.x, SITE.y, Buildings.ARCOLOGY_COMSTOCK)
	host.begin_city(city, {}, 7, CityStats.new())
	host.sim.set_speed(GameClock.Speed.PAUSED)
	for i in 4: await process_frame


func after_each() -> void:
	host.free()
	if FileAccess.file_exists(PREFERENCES): DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFERENCES))
	await physics_frame


func _button(at: Vector2, pressed: bool) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion)
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = at
	event.global_position = at
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	root.push_input(event)


## Change what the inspector shows, as a simulated day would, and redraw it.
func _day_changes_the_figures(step: int) -> void:
	var city := host.sim.city
	for y in range(SITE.y / 2 - 2, SITE.y / 2 + 4):
		for x in range(SITE.x / 2 - 2, SITE.x / 2 + 4):
			city.pollution.put(x, y, 70 + step * 60)
			city.crime.put(x, y, 70 + step * 60)
	var before := host.query_panel.info.duplicate()
	host.query_panel.refresh(city, host.sim)
	check(host.query_panel.info != before, "fixture: the figures changed")


func _held_click(button: Button) -> void:
	var at := button.get_global_rect().get_center()
	_button(at, true)
	await process_frame
	await _day_changes_the_figures(1)
	await process_frame
	_button(at, false)
	await process_frame
	await process_frame


func test_more_details_counts_a_click_held_across_a_refresh() -> void:
	host.open_query(SITE)
	for i in 3: await process_frame
	var details := host.query_panel.details_button
	check(details.is_visible_in_tree(), "fixture: More details is offered")
	await _held_click(details)
	check(host.query_panel.details_open(), "the held click opened the details")


func test_tourism_counts_a_click_held_across_a_refresh() -> void:
	host.open_query(SITE)
	for i in 3: await process_frame
	var tourism := host.query_panel.tourism_button
	if not tourism.is_visible_in_tree():
		check(false, "fixture: the resort offers its Tourism report")
		return
	await _held_click(tourism)
	check(host.window_manager.is_open("tourism"), "the held click opened Tourism")


func test_control_a_click_without_a_refresh_opens_the_details() -> void:
	host.open_query(SITE)
	for i in 3: await process_frame
	var at := host.query_panel.details_button.get_global_rect().get_center()
	_button(at, true)
	for i in 2: await process_frame
	_button(at, false)
	for i in 2: await process_frame
	check(host.query_panel.details_open(), "an ordinary click opens the details")


# Guards against: a redraw measuring the panel before its secondary actions
# row was laid out, leaving the inspector one row too short (and scrolling)
# although the display had room for the whole description.
func test_a_redrawn_inspector_fits_its_whole_description_when_there_is_room() -> void:
	var query := QueryPanel.new()
	root.add_child(query)
	query.size = Vector2(320, 280)
	var city := flat_city()
	query.show_tile(city, null, Vector2i(20, 20))
	for i in 4: await process_frame
	city.signs[Vector2i(20, 20)] = "New service district"
	query.refresh(city, null)
	for i in 4: await process_frame
	var bar := query.body_scroll.get_v_scroll_bar()
	check(query.size.y < root.size.y - 16.0, "fixture: the display has room: %s" % query.size)
	check(bar.max_value <= bar.page + 0.5, "the whole description shows without scrolling: range %s page %s" % [bar.max_value, bar.page])
	query.free()
