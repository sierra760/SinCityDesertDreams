# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Saved cities that cannot be opened: a file cut short stays listed as a
## damaged save, and a city from a later version of the game says so.
extends "res://tests/exploration/async_test_case.gd"

const MainScene := preload("res://scenes/main.tscn")
const PREFERENCES := "user://unreadable-saves.cfg"
const NAME := "Unreadable Mesa"
const SAVED := "user://saves/Unreadable Mesa.sc2d"
const LATER := "user://saves/Unreadable Later.sc2d"
const SCRATCH := "user://unreadable-saves-scratch.sc2d"

var host: GameHost


func before_each() -> void:
	_remove_fixture_files()
	host = MainScene.instantiate()
	host.preferences_path = PREFERENCES
	root.add_child(host)
	var city := flat_city(18000)
	city.name = NAME
	host.begin_city(city, {}, 321, null)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	host.save_path = ""
	check_eq(host.files.save_city_as(NAME), SAVED)


func after_each() -> void:
	if is_instance_valid(host): host.free()
	_remove_fixture_files()
	await process_frame


func _remove_fixture_files() -> void:
	for path: String in [SAVED, LATER, SCRATCH, PREFERENCES]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var dir := DirAccess.open("user://autosaves")
	if dir == null: return
	for file in dir.get_files():
		if file.begins_with("city-%s." % NAME): dir.remove(file)


func _document(path: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(path))


func _store(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func _row(path: String) -> int:
	return host.load_dialog.paths.find(path)


func test_save_header_names_the_game_version_and_older_saves_load_unchanged() -> void:
	var version := String(ProjectSettings.get_setting("application/config/version", ""))
	check(not version.is_empty())
	var doc := _document(SAVED)
	check_eq(String(doc["header"].get("app_version", "")), version, "the header carries the version that wrote it")
	var listed := SaveFormat.read_header(SAVED)
	check(not listed.is_empty() and not listed.has("app_version"), "the listing fields are as before")
	# A save from before the field existed reads exactly the same.
	var with_field := SaveFormat.load(SAVED)
	doc["header"].erase("app_version")
	_store(SCRATCH, JSON.stringify(doc))
	var without_field := SaveFormat.load(SCRATCH)
	check(with_field.ok and without_field.ok)
	if with_field.ok and without_field.ok:
		check_eq(SaveFormat.encode_city(without_field.city), SaveFormat.encode_city(with_field.city), "the same city either way")
		check_eq(without_field.snapshot, with_field.snapshot)


func test_save_cut_short_stays_listed_as_damaged_and_points_to_its_autosave() -> void:
	var whole := FileAccess.get_file_as_string(SAVED)
	_store(SAVED, whole.left(whole.length() / 2))
	host.files.open_load_dialog()
	var dialog := host.load_dialog
	var index := _row(SAVED)
	check(index >= 0, "a save that cannot be read is still listed")
	if index < 0:
		dialog.close()
		return
	var label := dialog.item_list.get_item_text(index)
	check(label.contains(NAME) and label.contains("Damaged save"), label)
	dialog.select(index)
	check(dialog.load_button.disabled, "it cannot be loaded")
	check(dialog.share_button.disabled)
	check(dialog.details_label.text.contains("can't be read"), dialog.details_label.text)
	check(dialog.details_label.text.contains("No autosave of this city was found"), "with no autosave, the details say so")
	dialog.confirm()
	check(dialog.is_open(), "activating the row does nothing")
	dialog.close()
	# With an autosave of the same city, the details point to it.
	if not host.files.has_method("last_autosave_path"):
		check(false, "the damaged save points to the city's autosave")
		return
	host.sim.city.funds -= 10
	check_eq(host.autosave(), OK)
	var copy: String = host.files.last_autosave_path()
	host.files.open_load_dialog()
	index = _row(SAVED)
	check(index >= 0 and _row(copy) >= 0, "the damaged save and the autosave are both listed")
	if index >= 0:
		dialog.select(index)
		check(dialog.details_label.text.contains("Look for an Autosave entry with this city's name"), dialog.details_label.text)
	dialog.close()
	# The autosave opens and keeps the damaged save's name as its destination.
	check(host.load_city(copy))
	check_eq(host.save_path, SAVED)
	check_eq(host.files.save_city(), OK)
	check(not SaveFormat.read_header(SAVED).is_empty(), "saving restores a readable save")


func test_city_from_a_later_version_is_called_newer_not_damaged() -> void:
	# Content this version cannot read, in a save a later version wrote.
	var doc := _document(SAVED)
	doc["stage"] = "seasons"
	doc["header"]["app_version"] = "99.0.0"
	_store(SCRATCH, JSON.stringify(doc))
	var later := SaveFormat.load(SCRATCH)
	check(not later.ok)
	check_eq(String(later.error), SaveFormat.MESSAGE_NEWER, "a later version's city is not called damaged")
	# The same content from this version, or from an unversioned save, is damage.
	doc["header"]["app_version"] = String(ProjectSettings.get_setting("application/config/version", ""))
	_store(SCRATCH, JSON.stringify(doc))
	check_eq(String(SaveFormat.load(SCRATCH).error), SaveFormat.MESSAGE_DAMAGED)
	doc["header"].erase("app_version")
	_store(SCRATCH, JSON.stringify(doc))
	check_eq(String(SaveFormat.load(SCRATCH).error), SaveFormat.MESSAGE_DAMAGED)
	# A later version's city whose listing fields this version cannot read is
	# listed as newer, and cannot be loaded.
	doc = _document(SAVED)
	doc["header"]["app_version"] = "99.0.0"
	doc["header"]["population"] = "many"
	_store(LATER, JSON.stringify(doc))
	host.files.open_load_dialog()
	var index := _row(LATER)
	check(index >= 0, "the later version's city is listed")
	if index >= 0:
		check(host.load_dialog.item_list.get_item_text(index).contains("Saved by a newer version of the game"), host.load_dialog.item_list.get_item_text(index))
		host.load_dialog.select(index)
		check(host.load_dialog.load_button.disabled)
		check(host.load_dialog.details_label.text.contains("Update the game"), host.load_dialog.details_label.text)
	host.load_dialog.close()


func test_version_numbers_compare_by_their_parts() -> void:
	var methods := (SaveFormat as Script).get_script_method_list().map(func(method: Dictionary) -> String: return String(method["name"]))
	if not methods.has("compare_versions"):
		check(false, "saves compare game versions")
		return
	check_eq(SaveFormat.compare_versions("0.10.0", "0.9.1"), 1)
	check_eq(SaveFormat.compare_versions("0.9", "0.9.0"), 0)
	check_eq(SaveFormat.compare_versions("0.9.0", "1.0"), -1)
	check_eq(SaveFormat.compare_versions("nightly", "0.9.0"), 0, "an unreadable version decides nothing")
	check_eq(SaveFormat.compare_versions("", "0.9.0"), 0)


func test_valid_header_with_unsupported_format_cannot_be_loaded() -> void:
	var doc := _document(SAVED)
	doc["version"] = SaveFormat.VERSION + 1
	_store(LATER, JSON.stringify(doc))
	host.files.open_load_dialog()
	var index := _row(LATER)
	check(index >= 0)
	if index >= 0:
		host.load_dialog.select(index)
		check(host.load_dialog.load_button.disabled)
		check(host.load_dialog.details_label.text.contains("Update the game"))
	host.load_dialog.close()
