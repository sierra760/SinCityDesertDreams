# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Each suite starts without the autosaves and recovery copies an earlier
## suite left, and only ever clears a private test folder.
extends "res://tests/test_case.gd"

const BASE := "user://leftover-copies-test"

func before_each() -> void:
	_remove_tree(BASE)
	for folder: String in ["autosaves", "recovery", "saves"]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(BASE.path_join(folder)))

func after_each() -> void:
	_remove_tree(BASE)

func _remove_tree(path: String) -> void:
	var absolute := ProjectSettings.globalize_path(path)
	if not DirAccess.dir_exists_absolute(absolute): return
	for folder: String in DirAccess.get_directories_at(path): _remove_tree(path.path_join(folder))
	for file: String in DirAccess.get_files_at(path): DirAccess.remove_absolute(absolute.path_join(file))
	DirAccess.remove_absolute(absolute)

func _plant(path: String) -> void:
	var file := FileAccess.open(BASE.path_join(path), FileAccess.WRITE)
	file.store_string("x")
	file.close()

func _has(path: String) -> bool:
	return FileAccess.file_exists(BASE.path_join(path))

func _plant_leftovers() -> void:
	for path: String in ["autosaves/city-old.1.sc2d", "autosaves/new-0badcafe.2.sc2d", "autosaves/notes.txt", "recovery/suspended.sc2d", "recovery/suspended-destination.json", "saves/kept.sc2d"]:
		_plant(path)


func test_only_a_private_test_folder_is_ever_cleared() -> void:
	var support := "/Users/someone/Library/Application Support/"
	check(may_clear_user_copies(support + "SinCityDesertDreamsTests-scratch", "SinCityDesertDreamsTests-scratch", true, false), "the runner's own folder")
	check(may_clear_user_copies(support + "IsolatedCopy", "IsolatedCopy", true, true), "a project the caller isolated for the runner")
	check(not may_clear_user_copies(support + "IsolatedCopy", "IsolatedCopy", true, false), "an unknown folder is left alone")
	check(not may_clear_user_copies(support + PLAYER_USER_DIR, PLAYER_USER_DIR, true, true), "never the player's folder")
	check(not may_clear_user_copies(support + PLAYER_USER_DIR, PLAYER_USER_DIR, true, false))
	check(not may_clear_user_copies(support + "Godot/app_userdata/Game", "SinCityDesertDreamsTests-scratch", false, true), "never the engine's default folder")
	check(not may_clear_user_copies(support + "Other", "SinCityDesertDreamsTests-scratch", true, true), "the folder in use must be the one named")
	check(not may_clear_user_copies(support + "Tests-", "", true, true))


func test_a_suite_starts_without_an_earlier_suites_copies() -> void:
	_plant_leftovers()
	var mark := clear_leftover_copies(BASE)
	check(FileAccess.file_exists(mark), "the running suite leaves its mark")
	for gone: String in ["autosaves/city-old.1.sc2d", "autosaves/new-0badcafe.2.sc2d", "recovery/suspended.sc2d", "recovery/suspended-destination.json"]:
		check(not _has(gone), "cleared: " + gone)
	check(_has("saves/kept.sc2d"), "named saves are not leftovers")
	check(_has("autosaves/notes.txt"), "only city copies leave the autosave folder")
	# The same suite asking again is not held up by its own mark.
	_plant("autosaves/city-old.1.sc2d")
	clear_leftover_copies(BASE)
	check(not _has("autosaves/city-old.1.sc2d"))


func test_nothing_is_cleared_while_another_suite_runs_beside_this_one() -> void:
	_plant_leftovers()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(BASE.path_join("test-runs")))
	_plant("test-runs/1")
	clear_leftover_copies(BASE)
	check(_has("autosaves/city-old.1.sc2d") and _has("recovery/suspended.sc2d"), "another running suite keeps the copies it is using")
	check(_has("test-runs/1"), "a fresh mark stays")


func test_default_run_of_this_suite_cleared_or_left_the_folder_by_the_rule() -> void:
	var allowed := may_clear_user_copies(OS.get_user_data_dir(), String(ProjectSettings.get_setting("application/config/custom_user_dir_name", "")),
		bool(ProjectSettings.get_setting("application/config/use_custom_user_dir", false)), not OS.get_environment("TEST_GAME_PATH").is_empty())
	check_eq(not _run_mark.is_empty(), allowed, "the suite marks its run exactly where clearing is allowed")
	if allowed: check(FileAccess.file_exists(_run_mark))
