# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends "res://tests/exploration/async_test_case.gd"

const MainScene := preload("res://scenes/main.tscn")
const PREFERENCES := "user://test-saved-city-deletion.cfg"
const SAVE := "user://saves/Test Deletion.sc2d"
const OTHER := "user://saves/Test Other.sc2d"
const AUTOSAVE := "user://autosaves/city-Test Deletion.1.sc2d"

var host: GameHost


func before_each() -> void:
	for path in [SAVE, OTHER, AUTOSAVE]:
		check_eq(DirAccess.make_dir_recursive_absolute(path.get_base_dir()), OK)
	var city := flat_city(18000)
	city.name = "Same City Name"
	check_eq(SaveFormat.save(SAVE, city, {}), OK)
	check_eq(SaveFormat.save(OTHER, city, {}), OK)
	host = MainScene.instantiate()
	host.preferences_path = PREFERENCES
	root.add_child(host)


func after_each() -> void:
	host.free()
	for path in [SAVE, OTHER, AUTOSAVE, PREFERENCES, CityFileFlow.application_recovery_path()]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
	CityFileFlow.clear_recovery_destination()
	await process_frame


func _choose_save(path: String) -> bool:
	if not host.load_dialog.is_open(): host.files.open_load_dialog()
	var index := host.load_dialog.paths.find(path)
	check(index >= 0, "saved file is listed")
	if index < 0: return false
	host.load_dialog.select(index)
	return true


func _delete_button() -> Button:
	var button := host.load_dialog.find_child("DeleteSave", true, false) as Button
	check(button != null, "Load City offers Delete")
	return button


func test_cancel_keeps_the_file_and_confirm_deletes_only_the_selected_copy() -> void:
	check_eq(DirAccess.copy_absolute(SAVE, AUTOSAVE), OK)
	if not _choose_save(SAVE): return
	var button := _delete_button()
	if button == null: return
	check(not button.disabled)
	button.pressed.emit()
	check(host.notice_dialog.is_open())
	check(host.notice_dialog.body_label.text.contains(SAVE.get_file()), "confirmation identifies the exact file")
	check(FileAccess.file_exists(SAVE), "asking does not delete")
	host.notice_dialog.dismiss()
	check(FileAccess.file_exists(SAVE), "closing the confirmation is Cancel")
	check_eq(host.load_dialog.selected_path(), SAVE)
	button.pressed.emit()
	host.notice_dialog.choice_buttons[1].pressed.emit()
	check(not FileAccess.file_exists(SAVE))
	check(FileAccess.file_exists(OTHER), "a second save of the same city survives")
	check(FileAccess.file_exists(AUTOSAVE), "the city's autosave is a separate copy")
	check(host.load_dialog.is_open())
	check_eq(host.load_dialog.paths.find(SAVE), -1)
	check_eq(host.modal_depth, 1, "Load City still owns one modal hold")


func test_damaged_save_can_be_deleted_but_an_included_city_cannot() -> void:
	var damaged := FileAccess.open(SAVE, FileAccess.WRITE)
	check(damaged != null, "fixture file can be truncated")
	if damaged == null: return
	damaged.close()
	if not _choose_save(SAVE): return
	var button := _delete_button()
	if button == null: return
	check(host.load_dialog.selected_entry().get("damaged", false))
	check(not button.disabled)
	button.pressed.emit()
	host.notice_dialog.dismiss(&"delete")
	check(not FileAccess.file_exists(SAVE))
	var included := host.load_dialog.paths.size() - 1
	host.load_dialog.select(included)
	check(host.load_dialog.selected_entry().get("included_city", false))
	check(button.disabled)


func test_confirming_a_file_that_changed_while_the_prompt_was_open_keeps_it() -> void:
	if not _choose_save(SAVE): return
	var button := _delete_button()
	if button == null: return
	button.pressed.emit()
	var replacement := flat_city(24000)
	replacement.name = "Replacement"
	check_eq(SaveFormat.save(SAVE, replacement, {}), OK)
	host.notice_dialog.dismiss(&"delete")
	check_eq(SaveFormat.read_header(SAVE).get("name"), "Replacement")
	check(host.notice_dialog.is_open(), "a changed save reports why deletion did not complete")


func test_deleting_the_latest_autosave_updates_continue() -> void:
	DirAccess.remove_absolute(SAVE)
	var city := flat_city(18000)
	city.name = "Continue This City"
	check_eq(SaveFormat.save(AUTOSAVE, city, {}), OK)
	host.files.refresh_continue_offer()
	check(host.title_screen.continue_button.visible)
	if not _choose_save(AUTOSAVE): return
	var button := _delete_button()
	if button == null: return
	button.pressed.emit()
	host.notice_dialog.dismiss(&"delete")
	check(not FileAccess.file_exists(AUTOSAVE))
	check(not host.title_screen.continue_button.visible)


func test_deleting_the_open_city_save_leaves_the_city_unsaved_in_memory() -> void:
	check(host.load_city(SAVE))
	if not _choose_save(SAVE): return
	var button := _delete_button()
	if button == null: return
	button.pressed.emit()
	host.notice_dialog.dismiss(&"delete")
	check(not FileAccess.file_exists(SAVE))
	check(host.in_game)
	check_eq(host.sim.city.name, "Same City Name")
	check_eq(host.save_path, "")
	check(host.files.has_unsaved_changes())


func test_deleting_a_recovery_copy_also_clears_its_save_destination_note() -> void:
	var recovery := CityFileFlow.application_recovery_path()
	check_eq(DirAccess.make_dir_recursive_absolute(recovery.get_base_dir()), OK)
	check_eq(DirAccess.copy_absolute(SAVE, recovery), OK)
	CityFileFlow.write_recovery_destination(recovery, SAVE)
	check_eq(CityFileFlow.recovery_destination(recovery), SAVE)
	if not _choose_save(recovery): return
	var button := _delete_button()
	if button == null: return
	button.pressed.emit()
	host.notice_dialog.dismiss(&"delete")
	check(not FileAccess.file_exists(recovery))
	check(not FileAccess.file_exists(CityFileFlow.recovery_destination_path()))
	check(FileAccess.file_exists(SAVE), "the manual save survives")


func test_an_icloud_row_cannot_delete_its_local_cache() -> void:
	host.load_dialog.open([{
		"name": "Synced City", "path": SAVE, "slot_id": "test-slot", "cloud_owned": true
	}])
	var button := _delete_button()
	if button == null: return
	check(button.disabled)
	button.pressed.emit()
	check(not host.notice_dialog.is_open())
	check(FileAccess.file_exists(SAVE))
