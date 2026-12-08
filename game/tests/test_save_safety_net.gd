# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## What a player can count on after a crash, a full disk or a mixed pair of
## game versions, stated through files and screens only.
extends "res://tests/exploration/async_test_case.gd"

const MainScene := preload("res://scenes/main.tscn")
const PREFERENCES := "user://save-safety-net.cfg"
const FIRST := "Safety Net North"
const SECOND := "Safety Net South"
const SAVED := "user://saves/Safety Net North.sc2d"
const SCRATCH := "user://save-safety-net-scratch.sc2d"

var host: GameHost


func before_each() -> void:
	_remove_fixture_files()
	_new_host()


func after_each() -> void:
	if is_instance_valid(host): host.free()
	_remove_fixture_files()
	await process_frame


func _new_host() -> void:
	if is_instance_valid(host): host.free()
	host = MainScene.instantiate()
	host.preferences_path = PREFERENCES
	root.add_child(host)


func _remove_fixture_files() -> void:
	for path: String in [SAVED, SCRATCH, PREFERENCES, CityFileFlow.application_recovery_path(), CityFileFlow.recovery_destination_path()]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	for path in _copies_of(FIRST) + _copies_of(SECOND):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Autosave and recovery files that hold the city called `city_name`.
func _copies_of(city_name: String) -> Array[String]:
	var out: Array[String] = []
	for folder: String in ["user://autosaves", "user://recovery"]:
		var dir := DirAccess.open(folder)
		if dir == null: continue
		for file in dir.get_files():
			if not file.ends_with(".sc2d"): continue
			if String(SaveFormat.read_header(folder.path_join(file)).get("name", "")) == city_name: out.append(folder.path_join(file))
	return out


func _open(city_name: String) -> City:
	var city := flat_city()
	city.name = city_name
	host.begin_city(city, {}, 99, null)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	host.save_path = ""
	return city


func _store(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


func test_backup_of_one_city_is_not_overwritten_by_another() -> void:
	var first := _open(FIRST)
	first.funds -= 111
	check_eq(host.autosave(), OK)
	var second := _open(SECOND)
	second.funds -= 222
	check_eq(host.autosave(), OK)
	check(not _copies_of(SECOND).is_empty(), "the second city has its backup")
	check(not _copies_of(FIRST).is_empty(), "the first city's backup is still there")


func test_unsaved_city_is_offered_back_at_the_title() -> void:
	var city := _open(FIRST)
	city.funds -= 111
	check_eq(host.autosave(), OK)
	# The game ends without a save.
	_new_host()
	var button := host.title_screen.get("continue_button") as Button
	check(button != null and button.visible, "the title offers the unsaved city")
	if button != null: check(button.text.contains("Continue"), button.text)


func test_recovery_copy_of_one_city_survives_another_city_going_to_the_background() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://recovery"))
	var first := _open(FIRST)
	first.funds -= 111
	check_eq(host.suspend_for_background(), OK)
	check(not _copies_of(FIRST).is_empty(), "the copy is written")
	_new_host()
	var second := _open(SECOND)
	second.funds -= 222
	check_eq(host.suspend_for_background(), OK)
	check(not _copies_of(SECOND).is_empty())
	check(not _copies_of(FIRST).is_empty(), "the first city's unclaimed copy is kept")


func test_save_cut_short_is_still_listed() -> void:
	_open(FIRST)
	check_eq(host.files.save_city_as(FIRST), SAVED)
	var whole := FileAccess.get_file_as_string(SAVED)
	_store(SAVED, whole.left(whole.length() / 2))
	host.files.open_load_dialog()
	var index := host.load_dialog.paths.find(SAVED)
	check(index >= 0, "the damaged save has a row in Load City")
	if index >= 0: check(host.load_dialog.item_list.get_item_text(index).contains("Damaged save"), host.load_dialog.item_list.get_item_text(index))
	host.load_dialog.close()


func test_city_from_a_later_version_is_not_called_damaged() -> void:
	_open(FIRST)
	check_eq(host.files.save_city_as(FIRST), SAVED)
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SAVED))
	check(doc["header"].has("app_version"), "the save names the game version that wrote it")
	doc["header"]["app_version"] = "99.0.0"
	doc["stage"] = "seasons"
	_store(SCRATCH, JSON.stringify(doc))
	check_eq(String(SaveFormat.load(SCRATCH).error), "This city was saved by a newer version of the game.")


func test_game_can_be_handed_a_city_file_and_has_an_autosave_setting() -> void:
	check(host.has_method("open_external_city"), "a city file can be opened from outside the game")
	check(host.files.has_method("advance_autosave"), "the game autosaves on a timer")
	check_eq(int(ViewPreferences.sanitize({}).get("autosave_minutes", -1)), 5, "autosave defaults to every 5 minutes")
