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


func _remove_tree(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(absolute): return
	for folder: String in DirAccess.get_directories_at(path): _remove_tree(path.path_join(folder))
	for file: String in DirAccess.get_files_at(path): DirAccess.remove_absolute(absolute.path_join(file))
	DirAccess.remove_absolute(absolute)


# Guards against: a city sent to the game on an iPhone or iPad (AirDrop, Mail,
# "Open in") staying unseen in the system's Inbox folder.
func test_city_sent_on_ios_opens_at_the_title_and_waits_while_a_city_is_open() -> void:
	if not _supported(): return
	var arrivals := FOLDER.path_join("arrivals")
	var folders := {"os_name": "iOS", "inbox_dir": arrivals.path_join("Inbox"), "saves_dir": arrivals.path_join("saves"), "received_dir": arrivals.path_join("received")}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folders.inbox_dir))
	check_eq(DirAccess.copy_absolute(ProjectSettings.globalize_path(VISITOR), ProjectSettings.globalize_path(String(folders.inbox_dir).path_join("Sent City.sc2d"))), OK)
	# On any other system the folder is not looked at.
	var desktop := folders.duplicate()
	desktop.os_name = "macOS"
	host.incoming_environment = desktop
	host.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await _settle()
	check(not host.in_game and FileAccess.file_exists(String(folders.inbox_dir).path_join("Sent City.sc2d")), "only iOS has an Inbox to collect from")
	host.incoming_environment = folders
	host.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	await _settle()
	check(host.in_game and not host.title_screen.visible, "a city that arrives at the title opens")
	if not host.in_game:
		_remove_tree(arrivals)
		return
	check_eq(host.sim.city.name, "Visitor Springs")
	check(FileAccess.file_exists(String(folders.saves_dir).path_join("Sent City.sc2d")), "the city has joined the player's cities")
	check(not FileAccess.file_exists(String(folders.inbox_dir).path_join("Sent City.sc2d")), "the Inbox is emptied")
	check(not host.notice_dialog.is_open())
	# A second city arrives while the first is open: it waits in the list.
	host.sim.city.name = "Still Open"
	check_eq(DirAccess.copy_absolute(ProjectSettings.globalize_path(VISITOR), ProjectSettings.globalize_path(String(folders.inbox_dir).path_join("Later.sc2d"))), OK)
	host.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	await _settle()
	check_eq(host.sim.city.name, "Still Open", "an open city is never replaced by an arrival")
	check(not host.choice_dialog.visible and not host.notice_dialog.is_open(), "and nothing asks about it")
	check(FileAccess.file_exists(String(folders.saves_dir).path_join("Later.sc2d")), "the later city waits under Load City")
	_remove_tree(arrivals)


func test_ios_classic_arrivals_are_visible_and_importable_during_play() -> void:
	var inbox := FOLDER.path_join("Inbox")
	var received := FOLDER.path_join("received")
	var first := received.path_join("First.sc2")
	var second := received.path_join("Second.sc2")
	host.incoming_environment = {"os_name": "iOS", "inbox_dir": inbox, "received_dir": received}
	DirAccess.make_dir_recursive_absolute(inbox)
	DirAccess.make_dir_recursive_absolute(received)
	check_eq(DirAccess.copy_absolute(CLASSIC, first), OK)
	check_eq(DirAccess.copy_absolute(CLASSIC, inbox.path_join("Second.sc2")), OK)
	var resident := _open_resident()
	host._open_incoming_city()
	check_eq(host.sim.city, resident)
	check_eq(MobilePlatform.received_classic_cities(host.incoming_environment), PackedStringArray([first, second]))
	host.files.open_import_dialog()
	check(host.notice_dialog.is_open())
	host.notice_dialog.dismiss(&"received")
	await process_frame
	check(host.load_dialog.is_open())
	check_eq(host.load_dialog.paths, PackedStringArray([first, second]))
	host.load_dialog.close()
	check(FileAccess.file_exists(first) and FileAccess.file_exists(second), "cancel leaves both files")
	host.files.open_load_dialog(true)
	host.load_dialog.select(host.load_dialog.paths.find(second))
	check_eq(host.load_dialog.load_button.text, "Import")
	host.load_dialog.confirm()
	await _settle()
	check_ne(host.sim.city, resident)
	check_eq(MobilePlatform.received_classic_cities(host.incoming_environment), PackedStringArray([first]))
	var archived := received.path_join("Imported/Second.sc2")
	check(FileAccess.file_exists(archived))
	for path in [first, second, archived, archived.get_base_dir(), received, inbox]:
		DirAccess.remove_absolute(path)
