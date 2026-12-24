# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Timed and yearly autosaves: rotating copies per city, the quiet-moment
## rule, opening a copy without replacing the named save, the title's
## Continue offer, and the background recovery copy of another city.
extends "res://tests/exploration/async_test_case.gd"

const MainScene := preload("res://scenes/main.tscn")
const PREFERENCES := "user://autosave-rotation.cfg"
const NAME := "Rotation Wells"
const OTHER := "Rotation Flats"
const MANUAL := "user://saves/Rotation Wells.sc2d"
const AUTOSAVES := "user://autosaves"
const INTERVAL := 5 * 60 * 1000
const PARAMS := {"name": NAME, "seed": 4242, "hills": 20, "water": 10, "trees": 10,
	"coast": "none", "river": false, "difficulty": City.Difficulty.EASY, "founded_year": 1950}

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


## Only this suite's cities: other suites may share the folder.
func _remove_fixture_files() -> void:
	for path: String in [MANUAL, "user://saves/Rotation Flats.sc2d", PREFERENCES, CityFileFlow.application_recovery_path(), CityFileFlow.recovery_destination_path()]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	for path in _autosave_files():
		var header := SaveFormat.read_header(path)
		if header.is_empty() or String(header.get("name", "")) in [NAME, OTHER]:
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func _autosave_files(prefix: String = "") -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(AUTOSAVES)
	if dir == null: return out
	for file in dir.get_files():
		if file.ends_with(".sc2d") and file != "autosave.sc2d" and file.begins_with(prefix): out.append(AUTOSAVES.path_join(file))
	out.sort()
	return out


func _supported() -> bool:
	var ready := host.files.has_method("advance_autosave") and host.files.has_method("last_autosave_path")
	check(ready, "the game keeps timed, rotating autosaves")
	return ready


func _open_city(city_name: String = NAME, named: bool = true) -> City:
	var city := flat_city()
	city.name = city_name
	host.begin_city(city, {}, 123, null)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	host.save_path = ""
	if named: check_eq(host.files.save_city_as(city_name), "user://saves/%s.sc2d" % city_name)
	return city


## Give a save file a later (or earlier) time of writing than it really has.
func _stamp(path: String, seconds: int) -> void:
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	doc["header"]["saved_at"] = int(doc["header"]["saved_at"]) + seconds
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(doc))
	file.close()


func _funds_in(path: String) -> int:
	var result := SaveFormat.load(path)
	check(result.ok, "%s loads" % path.get_file())
	return (result.city as City).funds if result.ok else -1


func _wait_for_loading() -> void:
	await process_frame
	while host.loading_screen.visible: await process_frame
	await process_frame


func test_timed_autosave_waits_for_the_interval_a_change_and_a_quiet_moment() -> void:
	if not _supported(): return
	_open_city()
	var manual := FileAccess.get_file_as_bytes(MANUAL)
	var files := host.files
	var start := 1000
	files.advance_autosave(start)
	# Nothing has changed since the save: the interval passes without a copy.
	files.advance_autosave(start + INTERVAL)
	check_eq(files.last_autosave_path(), "", "an unchanged city is not autosaved")
	host.sim.city.funds -= 10
	files.advance_autosave(start + 2 * INTERVAL - 1000)
	check_eq(files.last_autosave_path(), "", "the interval has not passed yet")
	files.advance_autosave(start + 2 * INTERVAL)
	var first := files.last_autosave_path()
	check(first.begins_with(AUTOSAVES.path_join("city-%s." % NAME)), "the copy is kept under the city's save name: %s" % first)
	check(FileAccess.file_exists(first))
	check_eq(_funds_in(first), host.sim.city.funds, "the copy holds the paused city as it is now")
	check_eq(FileAccess.get_file_as_bytes(MANUAL), manual, "the named save is untouched")
	check_eq(host.save_path, MANUAL)
	check(files.has_unsaved_changes(), "an autosave does not mark the city saved")
	# The same content is not written twice.
	files.advance_autosave(start + 3 * INTERVAL)
	files.advance_autosave(start + 4 * INTERVAL)
	check_eq(_autosave_files("city-%s." % NAME).size(), 1, "an unchanged city keeps its one copy")
	# A question on screen postpones the autosave to the next quiet moment.
	host.sim.city.funds -= 10
	host.push_modal()
	files.advance_autosave(start + 5 * INTERVAL)
	files.advance_autosave(start + 6 * INTERVAL)
	check_eq(files.last_autosave_path(), first, "no autosave while a dialog holds a decision")
	host.pop_modal()
	host._drag_active = true
	files.advance_autosave(start + 6 * INTERVAL + 16)
	check_eq(files.last_autosave_path(), first, "no autosave in the middle of a map stroke")
	host._drag_active = false
	files.advance_autosave(start + 6 * INTERVAL + 32)
	var second := files.last_autosave_path()
	check_ne(second, first, "the postponed autosave is written at the next quiet moment")
	check_eq(_funds_in(second), host.sim.city.funds)
	# A manual save restarts the interval and leaves nothing to autosave.
	check_eq(files.save_city(), OK)
	files.advance_autosave(start + 7 * INTERVAL)
	files.advance_autosave(start + 8 * INTERVAL)
	check_eq(files.last_autosave_path(), second, "a saved city is not autosaved again")


func test_setting_turns_the_timed_autosave_off_and_changes_its_interval() -> void:
	if not _supported(): return
	check_eq(int(ViewPreferences.sanitize({}).get("autosave_minutes", -1)), 5, "autosave defaults to every 5 minutes")
	check_eq(int(ViewPreferences.sanitize({"autosave_minutes": 7}).get("autosave_minutes", -1)), 5, "only the offered choices are kept")
	check_eq(int(ViewPreferences.sanitize({"autosave_minutes": 0}).get("autosave_minutes", -1)), 0)
	_open_city()
	var files := host.files
	var options := host.open_window("options") as OptionsWindow
	await process_frame
	files.advance_autosave(0)
	check_eq(options.autosave_button.get_item_text(options.autosave_button.selected), "Every 5 minutes", "Settings shows the stored choice")
	check_ge(options.autosave_button.custom_minimum_size.y, 44.0, "touch-sized")
	options.autosave_button.select(options.AUTOSAVE_VALUES.find(15))
	options.autosave_button.item_selected.emit(options.AUTOSAVE_VALUES.find(15))
	check_eq(int(host.preferences.get("autosave_minutes", -1)), 15)
	check_eq(options.autosave_button.get_item_text(options.autosave_button.selected), "Every 15 minutes", "Settings keeps showing the new choice")
	check_eq(int(ViewPreferences.read(PREFERENCES).get("autosave_minutes", -1)), 15, "the choice is stored with the other settings")
	host.sim.city.funds -= 10
	files.advance_autosave(1000)
	files.advance_autosave(1000 + 2 * INTERVAL)
	check_eq(files.last_autosave_path(), "", "ten minutes is too soon at 15")
	files.advance_autosave(1000 + 3 * INTERVAL)
	check_ne(files.last_autosave_path(), "", "fifteen minutes autosaves")
	var written := files.last_autosave_path()
	options.autosave_button.item_selected.emit(options.AUTOSAVE_VALUES.find(0))
	check_eq(int(host.preferences.get("autosave_minutes", -1)), 0)
	check_eq(options.autosave_button.get_item_text(options.autosave_button.selected), "Off", "and shows Off when it is off")
	host.sim.city.funds -= 10
	files.advance_autosave(2000)
	files.advance_autosave(2000 + 10 * INTERVAL)
	check_eq(files.last_autosave_path(), written, "Off writes no timed autosave")
	options.close()
	# A later session shows the stored choice as soon as Settings opens,
	# before the autosave timer has had a turn to fill it in.
	host.prefs.set_value("autosave_minutes", 10)
	_new_host()
	options = host.open_window("options") as OptionsWindow
	check_eq(options.autosave_button.get_item_text(options.autosave_button.selected), "Every 10 minutes", "Settings opens on the stored choice")
	options.close()


func test_each_city_keeps_three_rotating_copies_of_its_own() -> void:
	if not _supported(): return
	var city := _open_city()
	var written: Array[String] = []
	for round in 4:
		city.funds -= 1
		check_eq(host.autosave(), OK)
		written.append(host.files.last_autosave_path())
	check_eq(_autosave_files("city-%s." % NAME).size(), 3, "three copies are kept")
	check(written[0] != written[1] and written[1] != written[2] and written[0] != written[2], "each copy has its own file")
	check_eq(written[3], written[0], "the oldest copy is the one replaced")
	check_eq(_funds_in(written[3]), city.funds)
	check_eq(_funds_in(written[1]), city.funds + 2, "the earlier copies keep their progress")
	# Another city, never saved, does not touch them.
	var other := _open_city(OTHER, false)
	other.funds -= 77
	check_eq(host.autosave(), OK)
	var unnamed := host.files.last_autosave_path()
	check(unnamed.get_file().begins_with("new-"), "a city with no save yet has its own copies: %s" % unnamed)
	check_eq(_funds_in(unnamed), other.funds)
	check_eq(_autosave_files("city-%s." % NAME).size(), 3, "the first city's copies are all still there")
	check_eq(_funds_in(written[3]), city.funds)


func test_land_being_shaped_is_autosaved_once_it_has_been_edited() -> void:
	if not _supported(): return
	var city := host.start_new_city(PARAMS)
	check_eq(host.stage, GameHost.Stage.EDITING)
	var files := host.files
	files.advance_autosave(0)
	files.advance_autosave(INTERVAL)
	check_eq(files.last_autosave_path(), "", "land exactly as generated is not autosaved")
	city.set_heights(5, 5, city.ground_height(5, 5) + 2)
	files.advance_autosave(2 * INTERVAL)
	var draft := files.last_autosave_path()
	check_ne(draft, "", "edited land is autosaved before the city is founded")
	if draft.is_empty(): return
	check_eq(String(SaveFormat.read_header(draft).get("stage", "")), SaveFormat.STAGE_EDITING)
	# Founding keeps the same rotation, so the draft does not linger beside the city.
	check(host.found_city())
	host.sim.city.funds -= 5
	check_eq(host.autosave(), OK)
	check_eq(CityFileFlow.autosave_group(files.last_autosave_path()), CityFileFlow.autosave_group(draft), "the founded city continues the draft's copies")


func test_opening_a_newer_autosave_keeps_the_named_save_until_the_player_saves() -> void:
	if not _supported(): return
	var city := _open_city()
	var manual := FileAccess.get_file_as_bytes(MANUAL)
	var saved_funds := city.funds
	city.funds -= 500
	var expected := city.funds
	check_eq(host.autosave(), OK)
	var copy := host.files.last_autosave_path()
	_stamp(copy, 100)
	_new_host()
	host.files.open_load_dialog()
	var dialog := host.load_dialog
	var index := dialog.paths.find(copy)
	var saved_index := dialog.paths.find(MANUAL)
	check(index >= 0 and saved_index >= 0, "Load City lists the save and its autosave")
	if index < 0 or saved_index < 0:
		dialog.close()
		return
	check(index < saved_index, "the newer autosave appears before the named save")
	for row in dialog.item_list.item_count:
		check(not dialog.paths[row].is_empty() and dialog.item_list.is_item_selectable(row), "every row points to a city file")
	check(dialog.item_list.get_item_text(index).contains("Autosave"), "the row says it is an autosave")
	dialog.select(index)
	check(dialog.details_label.text.contains("does not replace your save"), "the details say what loading it does")
	check(not dialog.load_button.disabled)
	dialog.confirm()
	await _wait_for_loading()
	check(host.in_game)
	check_eq(host.sim.city.funds, expected, "the autosaved progress opens")
	check_eq(host.save_path, MANUAL, "the named save stays the destination")
	check(host.files.has_unsaved_changes(), "the city opens marked unsaved")
	check_eq(FileAccess.get_file_as_bytes(MANUAL), manual, "loading an autosave does not replace the named save")
	check_eq(_funds_in(MANUAL), saved_funds)
	check_eq(host.files.save_city(), OK)
	check_eq(_funds_in(MANUAL), expected, "Save then writes the named save")
	check(not host.files.has_unsaved_changes())


func test_an_autosave_older_than_the_save_opens_without_a_destination() -> void:
	if not _supported(): return
	var city := _open_city()
	city.funds -= 40
	var older := city.funds
	check_eq(host.autosave(), OK)
	var copy := host.files.last_autosave_path()
	_stamp(copy, -100)
	city.funds -= 60
	check_eq(host.files.save_city(), OK)
	var manual := FileAccess.get_file_as_bytes(MANUAL)
	check(host.load_city(copy))
	check_eq(host.sim.city.funds, older)
	check_eq(host.save_path, "", "an older autosave never becomes a silent overwrite of the newer save")
	check(host.files.has_unsaved_changes())
	host._on_menu_action(&"city_save", null)
	check(host.save_dialog.is_open(), "Save asks for a name")
	host.save_dialog.close()
	check_eq(FileAccess.get_file_as_bytes(MANUAL), manual)


func test_title_offers_to_continue_a_city_that_was_never_saved() -> void:
	if not _supported(): return
	var city := _open_city(NAME, false)
	city.funds -= 321
	var expected := city.funds
	check_eq(host.autosave(), OK)
	var copy := host.files.last_autosave_path()
	# Later than anything another suite left in the shared folder.
	_stamp(copy, 100)
	# The game ends without a save: the next launch offers the city back.
	_new_host()
	var title := host.title_screen
	check(title.visible and title.continue_button.visible, "the title offers to continue")
	check_eq(title.continue_button.text, "Continue %s" % NAME)
	check(title.continue_button.has_focus(), "Continue is the first action")
	check(title.continue_button.get_index() < title.new_button.get_index(), "Continue sits above New City")
	title.continue_button.pressed.emit()
	await _wait_for_loading()
	check(host.in_game and not title.visible, "the city opens")
	if not host.in_game: return
	check_eq(host.sim.city.funds, expected)
	check_eq(host.save_path, "", "a city never saved has no destination yet")
	check(host.files.has_unsaved_changes(), "it opens marked unsaved")
	# Its next autosave joins the same copies.
	host.sim.city.funds -= 1
	check_eq(host.autosave(), OK)
	var second := host.files.last_autosave_path()
	check_eq(CityFileFlow.autosave_group(second), CityFileFlow.autosave_group(copy))
	# Don't Save and then backing out of the next dialog keeps the city and
	# both copies: nothing is removed until the city is really gone.
	host.files.request_city_action(&"new")
	check(host.notice_dialog.is_open(), "leaving asks about the unsaved city")
	host.notice_dialog.dismiss(&"discard")
	if host.new_city_dialog.is_open(): host.new_city_dialog.close()
	check(FileAccess.file_exists(second), "the session's autosave stays while the city is still open")
	check(FileAccess.file_exists(copy), "the copy the city was opened from stays, like a recovery copy")
	# Saving it under a name supersedes the copies kept while it had none.
	check_eq(host.files.save_city_as(NAME), MANUAL)
	check(not FileAccess.file_exists(copy) and not FileAccess.file_exists(second), "a named save removes the unnamed city's autosaves")
	check_ne(String(host.files.continue_offer().get("name", "")), NAME, "a saved city is no longer offered")
	_new_host()
	check(not host.title_screen.continue_button.visible or host.title_screen.continue_button.text != "Continue %s" % NAME, "no Continue for a city whose save is current")
	check(host.title_screen.continue_button.visible or host.title_screen.new_button.has_focus(), "New City leads when nothing is offered")


func test_title_offer_ignores_an_autosave_older_than_the_named_save() -> void:
	if not _supported(): return
	var city := _open_city()
	city.funds -= 5
	check_eq(host.autosave(), OK)
	var copy := host.files.last_autosave_path()
	city.funds -= 5
	check_eq(host.files.save_city(), OK)
	_stamp(MANUAL, 200)
	check_ne(String(host.files.continue_offer().get("path", "")), copy, "the save is newer than its autosave")
	# The same copy, once it is the newer of the two, is offered.
	_stamp(copy, 400)
	var offer := host.files.continue_offer()
	check_eq(String(offer.get("path", "")), copy)
	check_eq(String(offer.get("name", "")), NAME)


func test_old_single_backup_is_still_listed_and_loadable() -> void:
	if not _supported(): return
	var city := _open_city(OTHER, false)
	var legacy := CityFileFlow.autosave_path()
	var had_legacy := FileAccess.file_exists(legacy)
	var kept := FileAccess.get_file_as_bytes(legacy) if had_legacy else PackedByteArray()
	check_eq(SaveFormat.save(legacy, city, host.sim.snapshot()), OK)
	host.files.open_load_dialog()
	var index := host.load_dialog.paths.find(legacy)
	check(index >= 0, "the yearly backup of an earlier version is listed")
	if index >= 0: check(host.load_dialog.item_list.get_item_text(index).contains("Automatic backup"))
	host.load_dialog.close()
	check(host.load_city(legacy), "and loads")
	check_eq(host.save_path, "")
	check_eq(host.autosave(), OK)
	check_ne(host.files.last_autosave_path(), legacy, "new autosaves go to the rotating copies")
	if had_legacy:
		var file := FileAccess.open(legacy, FileAccess.WRITE)
		file.store_buffer(kept)
		file.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(legacy))


func test_background_recovery_copy_of_another_city_is_kept() -> void:
	if not _supported(): return
	var recovery := CityFileFlow.application_recovery_path()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(recovery.get_base_dir()))
	# An earlier session left the app with this city open and never came back.
	var first := _open_city(NAME, false)
	first.funds -= 900
	var first_funds := first.funds
	check_eq(host.suspend_for_background(), OK)
	check_eq(String(SaveFormat.read_header(recovery).get("name", "")), NAME)
	_new_host()
	check_eq(String(host.files.continue_offer().get("name", "")), NAME, "the title offers the recovery copy")
	check(host.title_screen.continue_button.visible and host.title_screen.continue_button.text == "Continue %s" % NAME)
	# The player starts another city instead and leaves the app again.
	var second := _open_city(OTHER, false)
	second.funds -= 5
	check_eq(host.suspend_for_background(), OK)
	check_eq(String(SaveFormat.read_header(recovery).get("name", "")), OTHER, "the open city's copy is written")
	var kept := ""
	for path in _autosave_files():
		if String(SaveFormat.read_header(path).get("name", "")) == NAME: kept = path
	check_ne(kept, "", "the first city's copy was moved aside, not overwritten")
	if not kept.is_empty(): check_eq(_funds_in(kept), first_funds)
	# The copy this session wrote for its own city is not set aside again.
	var copies := _autosave_files().size()
	host.files.preserve_unclaimed_recovery(recovery)
	check_eq(_autosave_files().size(), copies, "the open city's own copy is replaced in place")
	host.resume_from_background()


func test_title_with_continue_fits_desktop_tablet_and_phone_screens() -> void:
	if is_instance_valid(host): host.free()
	var title := TitleScreen.new()
	root.add_child(title)
	if title.get("continue_button") == null:
		check(false, "the title has a Continue entry")
		title.free()
		return
	title.set_continue("Valle del Mar and the Seven Sister Cities of the Coast", "Dec 6, 2026")
	title.open()
	var actions: Array[Button] = [title.continue_button, title.new_button, title.load_button, title.import_button, title.settings_button, title.help_button, title.quit_button]
	# Screens with room show every action at once.
	var roomy := {
		"macOS 1440x900": Rect2(0, 0, 1440, 900), "macOS 1280x800": Rect2(0, 0, 1280, 800),
		"Windows 1366x768": Rect2(0, 0, 1366, 768), "Windows 1280x720": Rect2(0, 0, 1280, 720),
		"iPad 1180x820": Rect2(0, 24, 1180, 796), "iPad 1024x768": Rect2(0, 24, 1024, 744),
		"iPad portrait 820x1180": Rect2(0, 24, 820, 1156),
	}
	for label: String in roomy:
		var bounds: Rect2 = roomy[label]
		root.size = Vector2i(bounds.end)
		title.apply_layout(bounds)
		for frame in 6: await process_frame
		var clip := title._actions_scroll.get_global_rect()
		check(bounds.encloses(title.get_node("Panel").get_global_rect()), label + ": title frame fits")
		check(title._actions.get_combined_minimum_size().y <= clip.size.y + .5, label + ": the action column needs no scrolling")
		for button in actions:
			if button == title.quit_button and not button.visible: continue
			check(clip.encloses(button.get_global_rect()), label + ": " + button.text.left(12) + " is fully in view")
			check(button.size.y >= 44, label + ": " + button.text.left(12) + " keeps its touch height")
	# Short and narrow screens keep every action reachable, scrolling if they must.
	for bounds: Rect2 in [Rect2(0, 0, 900, 620), Rect2(0, 0, 640, 400), Rect2(0, 20, 320, 548), Rect2(0, 47, 390, 763), Rect2(0, 0, 667, 375), Rect2(12, 12, 616, 220)]:
		root.size = Vector2i(bounds.end)
		title.apply_layout(bounds)
		for frame in 6: await process_frame
		check(bounds.grow(.1).encloses(title.get_node("Panel").get_global_rect()), "title frame fits %s" % bounds)
		for button in actions:
			if not button.visible: continue
			button.grab_focus()
			for frame in 6: await process_frame
			check(title._actions_scroll.get_global_rect().grow(.1).encloses(button.get_global_rect()), "%s: %s is reachable" % [bounds, button.text.left(12)])
			check(button.size.x >= 44 and button.size.y >= 44, "%s: %s keeps its touch target" % [bounds, button.text.left(12)])
		check(title.continue_button.size.x <= title._actions_scroll.size.x + .5, "%s: a long city name does not widen the column" % bounds)
	title.free()


func test_saving_older_copy_preserves_newer_sibling() -> void:
	for group in ["new-d1510200", "city-Rotation Wells"]:
		var city := flat_city(10000)
		city.name = NAME
		var older := AUTOSAVES.path_join(group + ".1.sc2d")
		var newer := AUTOSAVES.path_join(group + ".2.sc2d")
		check_eq(SaveFormat.save(older, city), OK)
		city.funds = 50000
		check_eq(SaveFormat.save(newer, city), OK)
		_stamp(newer, 20)
		var newer_bytes := FileAccess.get_file_as_bytes(newer)
		check(await host.files.load_autosave(older))
		var saved := host.files.save_city_as(OTHER)
		check_eq(_funds_in(saved), 10000)
		check_eq(FileAccess.get_file_as_bytes(newer), newer_bytes, "saving the older branch keeps the newer copy")
		DirAccess.remove_absolute(newer)


## Saving a city that came back from an autosave also settles the copies
## written before it: Continue must not lead back to an older state.
func test_title_does_not_offer_copies_from_before_the_saved_city() -> void:
	for from_recovery: bool in [false, true]:
		_remove_fixture_files()
		_new_host()
		var city := _open_city(NAME, false)
		var copies: Array[String] = []
		for round in 3:
			city.funds -= 100
			check_eq(host.autosave(), OK)
			copies.append(host.files.last_autosave_path())
		for round in 3: _stamp(copies[round], 100 + 10 * round)
		var opened := copies[2]
		if from_recovery:
			city.funds -= 100
			check_eq(host.suspend_for_background(), OK)
			opened = CityFileFlow.application_recovery_path()
			# The recovery copy is the latest of them all.
			for round in 3: _stamp(copies[round], -200)
		_new_host()
		check_eq(String(host.files.continue_offer().get("path", "")), opened)
		host.title_screen.continue_button.pressed.emit()
		await _wait_for_loading()
		check(host.in_game)
		check_eq(host.files.save_city_as(NAME), MANUAL)
		check_ne(String(host.files.continue_offer().get("name", "")), NAME, "nothing older than the save is offered")
		_new_host()
		check(not host.title_screen.continue_button.visible or host.title_screen.continue_button.text != "Continue %s" % NAME)
		# The older copies are still there to load by hand, marked as older.
		var kept := 0
		for row in host.files.autosave_entries():
			if String(row.path) not in copies: continue
			kept += 1
			check_eq(String(row.autosave_manual), MANUAL)
			check(not row.autosave_unsaved)
			check(LoadDialog.autosave_text(row).contains("older than your last save"))
		check_eq(kept, 3 if from_recovery else 2, "no copy is deleted")
		# Without that save, they are the city's only trace and count again.
		DirAccess.remove_absolute(ProjectSettings.globalize_path(MANUAL))
		check_eq(String(host.files.continue_offer().get("name", "")), NAME)
		# Going on from an old copy makes new progress, which is offered.
		check(await host.files.load_autosave(copies[0]))
		host.sim.city.funds -= 7
		check_eq(host.autosave(), OK)
		_stamp(host.files.last_autosave_path(), 900)
		check_eq(String(host.files.continue_offer().get("path", "")), host.files.last_autosave_path())


func test_saving_an_older_branch_does_not_bring_back_saved_copies() -> void:
	var city := _open_city(NAME, false)
	var copies: Array[String] = []
	for round in 3:
		city.funds -= 100
		check_eq(host.autosave(), OK)
		copies.append(host.files.last_autosave_path())
		_stamp(copies[round], 100 + 10 * round)
	_new_host()
	check(await host.files.load_autosave(copies[2]))
	check_eq(host.files.save_city_as(NAME), MANUAL)
	check(await host.files.load_autosave(copies[0]))
	check_eq(host.files.save_city_as(OTHER), "user://saves/%s.sc2d" % OTHER)
	check(FileAccess.file_exists(copies[1]))
	check_ne(String(host.files.continue_offer().get("path", "")), copies[1], "the copy between them is in the first save")


## The recovery copy of a city left behind moves aside when another city is
## backgrounded. It still belongs with that city's autosaves.
func test_recovery_copy_set_aside_still_overtakes_its_autosaves() -> void:
	var city := _open_city(NAME, false)
	for round in 3:
		city.funds -= 100
		check_eq(host.autosave(), OK)
		_stamp(host.files.last_autosave_path(), -200 + 10 * round)
	city.funds -= 100
	var latest := city.funds
	check_eq(host.suspend_for_background(), OK)
	_new_host()
	_open_city(OTHER, false)
	check_eq(host.suspend_for_background(), OK)
	host.resume_from_background()
	var aside := ""
	for path in _autosave_files():
		if String(SaveFormat.read_header(path).get("name", "")) == NAME and _funds_in(path) == latest: aside = path
	check_ne(aside, "")
	_new_host()
	check(await host.files.load_autosave(aside))
	check_eq(host.files.save_city_as(NAME), MANUAL)
	_new_host()
	check_ne(String(host.files.continue_offer().get("name", "")), NAME, "its earlier autosaves are not offered")


func test_failed_continue_offers_an_older_copy_and_retries_changed_bytes() -> void:
	var city := flat_city(10000)
	city.name = NAME
	var good := AUTOSAVES.path_join("new-d1510201.1.sc2d")
	var latest := AUTOSAVES.path_join("new-d1510201.2.sc2d")
	check_eq(SaveFormat.save(good, city), OK)
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(good))
	doc.header.saved_at += 300
	var contents: Dictionary = doc.city
	doc.erase("city")
	check_eq(SaveFormat._write_replacement(latest, JSON.stringify(doc).to_utf8_buffer()), OK)
	check_eq(String(host.files.continue_offer().get("path", "")), latest)
	await host.files.continue_city()
	check(not host.in_game)
	check_eq(String(host.files.continue_offer().get("path", "")), good)
	doc.city = contents
	check_eq(SaveFormat._write_replacement(latest, JSON.stringify(doc).to_utf8_buffer()), OK)
	check_eq(String(host.files.continue_offer().get("path", "")), latest)


func test_suspension_archives_unrelated_fallback() -> void:
	var city := flat_city(19000)
	city.name = NAME
	var fallback := CityFileFlow.application_recovery_fallback_path()
	check_eq(SaveFormat.save(fallback, city), OK)
	var original := FileAccess.get_file_as_bytes(fallback)
	_open_city(OTHER, false)
	check_eq(host.suspend_for_background(), OK)
	check(not FileAccess.file_exists(fallback))
	var preserved := false
	for path in _autosave_files():
		if FileAccess.get_file_as_bytes(path) == original: preserved = true
	check(preserved, "retiring the fallback preserves unrelated bytes")
	host.resume_from_background()


func test_failed_recovery_archive_leaves_original_bytes_in_place() -> void:
	var old := flat_city(19000)
	old.name = NAME
	var recovery := CityFileFlow.application_recovery_path()
	check_eq(SaveFormat.save(recovery, old), OK)
	var original := FileAccess.get_file_as_bytes(recovery)
	_open_city(OTHER, false)
	var backup := "user://autosaves-rotation-test-backup"
	DirAccess.make_dir_recursive_absolute(AUTOSAVES)
	var move := DirAccess.rename_absolute(AUTOSAVES, backup)
	check_eq(move, OK)
	if move != OK: return
	var blocked := FileAccess.open(AUTOSAVES, FileAccess.WRITE)
	check(blocked != null)
	if blocked != null:
		blocked.store_string("blocks archive creation")
		blocked.close()
	var error := host.suspend_for_background()
	var retained := FileAccess.get_file_as_bytes(recovery)
	DirAccess.remove_absolute(AUTOSAVES)
	check_eq(DirAccess.rename_absolute(backup, AUTOSAVES), OK)
	check_ne(error, OK)
	check_eq(retained, original)
	check_eq(host.suspend_for_background(), OK, "suspension can retry after archive storage becomes writable")
	check_eq(SaveFormat.read_header(recovery).get("name"), OTHER)
	host.resume_from_background()
