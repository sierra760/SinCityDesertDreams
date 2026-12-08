# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A city file handed to the game from outside: the system's "open with", or
## a file named when the game was started.
extends "res://tests/exploration/async_test_case.gd"

const MainScene := preload("res://scenes/main.tscn")
const PREFERENCES := "user://external-city-open.cfg"
const FOLDER := "user://external-city-open"
const VISITOR := "user://external-city-open/Visitor.sc2d"
const NOT_A_CITY := "user://external-city-open/notes.txt"
const SAVED := "user://saves/External Resident.sc2d"
const CLASSIC := "res://assets/cities/Oro Canyon.sc2"

var host: GameHost


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(FOLDER))
	var visitor := flat_city(31000)
	visitor.name = "Visitor Springs"
	check_eq(SaveFormat.save(VISITOR, visitor, {}), OK)
	var note := FileAccess.open(NOT_A_CITY, FileAccess.WRITE)
	note.store_string("not a city")
	note.close()
	host = MainScene.instantiate()
	host.preferences_path = PREFERENCES
	root.add_child(host)
	await process_frame


func after_each() -> void:
	if is_instance_valid(host): host.free()
	for path: String in [VISITOR, NOT_A_CITY, SAVED, PREFERENCES, FOLDER]:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await process_frame


func _supported() -> bool:
	var ready := host.has_method("open_external_city")
	check(ready, "the game can be handed a city file")
	return ready


func _settle() -> void:
	for frame in 4: await process_frame
	while host.loading_screen.visible: await process_frame
	await process_frame


func _open_resident() -> City:
	var city := flat_city()
	city.name = "External Resident"
	host.begin_city(city, {}, 77, null)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	host.save_path = ""
	check_eq(host.files.save_city_as("External Resident"), SAVED)
	return city


func test_city_file_opens_from_the_title_as_browse_would() -> void:
	if not _supported(): return
	check(host.title_screen.visible)
	host.open_external_city(ProjectSettings.globalize_path(VISITOR))
	await _settle()
	check(host.in_game and not host.title_screen.visible, "the city opens")
	if not host.in_game: return
	check_eq(host.sim.city.name, "Visitor Springs")
	check_eq(host.sim.city.funds, 31000)
	check_eq(host.save_path, "", "a file from another folder is not the save destination")
	check(not host.notice_dialog.is_open())


func test_saved_city_file_opens_as_an_ordinary_load() -> void:
	if not _supported(): return
	_open_resident()
	host.begin_city(flat_city(), {}, 5, null)
	host.save_path = ""
	host.files.mark_saved()
	host.open_external_city(ProjectSettings.globalize_path(SAVED))
	await _settle()
	check_eq(host.sim.city.name, "External Resident")
	check_eq(host.save_path, ProjectSettings.globalize_path(SAVED), "a file in the saved cities folder keeps its place")


func test_open_city_with_unsaved_changes_is_offered_a_save_first() -> void:
	if not _supported(): return
	var city := _open_resident()
	city.funds -= 250
	host.open_external_city(ProjectSettings.globalize_path(VISITOR))
	await process_frame
	check(host.notice_dialog.is_open(), "leaving asks about the unsaved city")
	check(host.notice_dialog.body_label.text.contains("before opening another city"), host.notice_dialog.body_label.text)
	host.notice_dialog.dismiss(&"cancel")
	await _settle()
	check_eq(host.sim.city, city, "Cancel keeps the open city")
	check_eq(host.sim.city.funds, 19750)
	# Asked again, Save writes the city and then opens the file.
	host.open_external_city(ProjectSettings.globalize_path(VISITOR))
	await process_frame
	check(host.notice_dialog.is_open())
	host.notice_dialog.dismiss(&"save")
	await _settle()
	await _settle()
	check_eq(host.sim.city.name, "Visitor Springs", "the file opens after the save")
	var saved := SaveFormat.load(SAVED)
	check(saved.ok)
	if saved.ok: check_eq((saved.city as City).funds, 19750, "the open city was saved first")


func test_file_that_cannot_be_opened_says_so_and_keeps_the_city() -> void:
	if not _supported(): return
	var city := _open_resident()
	host.open_external_city(ProjectSettings.globalize_path(NOT_A_CITY))
	await _settle()
	check(host.notice_dialog.is_open(), "a file of another kind is refused in a dialog")
	check_eq(host.notice_dialog.title_label.text, "Cannot Open")
	host.notice_dialog.dismiss()
	host.open_external_city(ProjectSettings.globalize_path(FOLDER.path_join("Gone.sc2d")))
	await _settle()
	check(host.notice_dialog.is_open(), "a missing file is reported")
	check(host.notice_dialog.body_label.text.contains("Gone.sc2d"))
	host.notice_dialog.dismiss()
	# A damaged city file reports through the usual load dialog.
	var broken := FileAccess.open(VISITOR, FileAccess.WRITE)
	broken.store_string("{\"format\": \"sc2d\"")
	broken.close()
	host.open_external_city(ProjectSettings.globalize_path(VISITOR))
	await _settle()
	check(host.notice_dialog.is_open())
	check_eq(host.notice_dialog.title_label.text, "Cannot Load")
	host.notice_dialog.dismiss()
	check_eq(host.sim.city, city, "the open city is still open")
	check_eq(host.save_path, SAVED)


func test_request_made_while_a_dialog_is_up_waits_for_it() -> void:
	if not _supported(): return
	host.files.open_new_city_dialog()
	check(host.new_city_dialog.is_open())
	host.open_external_city(ProjectSettings.globalize_path(VISITOR))
	await _settle()
	check(not host.in_game and host.new_city_dialog.is_open(), "the dialog is not interrupted")
	host.new_city_dialog.close()
	await _settle()
	check(host.in_game, "the file opens once the dialog is closed")
	if host.in_game: check_eq(host.sim.city.name, "Visitor Springs")


func test_classic_city_file_is_imported() -> void:
	if not _supported(): return
	host.open_external_city(ProjectSettings.globalize_path(CLASSIC))
	await _settle()
	check(host.in_game, "the classic city is imported")
	if not host.in_game: return
	check_eq(host.sim.city.name, "Oro Canyon")
	check_eq(host.save_path, "", "an imported city needs a save of its own")


func test_first_city_file_named_at_startup_is_chosen() -> void:
	if not _supported(): return
	var visitor := ProjectSettings.globalize_path(VISITOR)
	var classic := ProjectSettings.globalize_path(CLASSIC)
	check_eq(GameHost.startup_city_argument(PackedStringArray(["--headless", "--path", "game", visitor, classic])), visitor)
	check_eq(GameHost.startup_city_argument(PackedStringArray(["--fullscreen", classic])), classic, "a classic city is accepted")
	check_eq(GameHost.startup_city_argument(PackedStringArray(["-s", "res://tests/test_save_format.gd", ProjectSettings.globalize_path(NOT_A_CITY)])), "", "other files are ignored")
	check_eq(GameHost.startup_city_argument(PackedStringArray([ProjectSettings.globalize_path(FOLDER.path_join("Gone.sc2d"))])), "", "a file that is not there is ignored")
	check_eq(GameHost.startup_city_argument(PackedStringArray(["res://assets/cities/Oro Canyon.sc2d"])), "", "a packaged path is not a file handed over")
