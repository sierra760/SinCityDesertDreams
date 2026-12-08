# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Which autosaves survive: the copy a city was opened from, the copies of a
## city the player decided to stay in, the only copy of a city never saved,
## and the spacing between a fast clock's January copies.
extends "res://tests/exploration/async_test_case.gd"

const MainScene := preload("res://scenes/main.tscn")
const PREFERENCES := "user://autosave-keeping.cfg"
const NAME := "Keeping Wells"
const MANUAL := "user://saves/Keeping Wells.sc2d"
const AUTOSAVES := "user://autosaves"
const PLANTED := "Keeping Plant"
const HELD := "user://autosaves-held-for-keeping"

var host: GameHost
## Named saves planted beside the suite's own.
var planted_saves: Array[String] = []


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
	for path: String in [MANUAL, PREFERENCES] + planted_saves:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	planted_saves.clear()
	var dir := DirAccess.open(AUTOSAVES)
	if dir == null: return
	for file in dir.get_files():
		var path := AUTOSAVES.path_join(file)
		if dir.dir_exists(file) or not file.ends_with(".sc2d") or file == "autosave.sc2d": continue
		var header := SaveFormat.read_header(path)
		if header.is_empty() or String(header.get("name", "")).begins_with("Keeping"): dir.remove(file)
	for folder in dir.get_directories():
		if folder.begins_with("city-Keeping"): dir.remove(folder)
	# Copies other suites left, set aside while the folder limit was tested.
	var held := DirAccess.open(HELD)
	if held == null: return
	for file in held.get_files(): held.rename(file, AUTOSAVES.path_join(file))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(HELD))


## The folder limit counts every city's copies: set aside the ones other
## suites left so that only this suite's are counted.
func _hold_foreign_copies() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(HELD))
	var dir := DirAccess.open(AUTOSAVES)
	if dir == null: return
	for file in dir.get_files():
		if file.ends_with(".sc2d") and file != "autosave.sc2d": dir.rename(file, HELD.path_join(file))


func _copies(prefix: String = "") -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(AUTOSAVES)
	if dir == null: return out
	for file in dir.get_files():
		if file.ends_with(".sc2d") and file != "autosave.sc2d" and file.begins_with(prefix): out.append(AUTOSAVES.path_join(file))
	out.sort()
	return out


func _open_city(named: bool = true) -> City:
	var city := flat_city()
	city.name = NAME
	host.begin_city(city, {}, 123, null)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	host.save_path = ""
	if named: check_eq(host.files.save_city_as(NAME), MANUAL)
	return city


## Give a save file a later (or earlier) time of writing than it really has.
func _stamp(path: String, seconds: int) -> void:
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	doc["header"]["saved_at"] = int(doc["header"]["saved_at"]) + seconds
	_store(path, JSON.stringify(doc))


func _store(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


## A copy of `template` under another file name and city name, written
## `seconds` away from the template's own time.
func _plant(template: String, path: String, city_name: String, seconds: int) -> void:
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(template))
	doc["header"]["name"] = city_name
	doc["header"]["saved_at"] = int(doc["header"]["saved_at"]) + seconds
	_store(path, JSON.stringify(doc))
	if path.begins_with("user://saves/"): planted_saves.append(path)


func _funds_in(path: String) -> int:
	var result := SaveFormat.load(path)
	check(result.ok, "%s loads" % path.get_file())
	return (result.city as City).funds if result.ok else -1


func _settle() -> void:
	for frame in 3: await process_frame
	while host.loading_screen.visible: await process_frame
	for frame in 3: await process_frame


## Leave the open city with Don't Save and start another one.
func _leave_without_saving() -> void:
	host.files.request_city_action(&"new")
	check(host.notice_dialog.is_open(), "leaving asks about the unsaved city")
	host.notice_dialog.dismiss(&"discard")
	if host.new_city_dialog.is_open(): host.new_city_dialog.close()
	var next := flat_city()
	next.name = "Keeping Elsewhere"
	host.begin_city(next, {}, 9, null)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	host.save_path = ""
	host.files.mark_saved()
	await _settle()


## The copy an earlier session left when the game closed without a save.
func _crash_copy(named: bool) -> String:
	var city := _open_city(named)
	city.funds = 19500
	check_eq(host.autosave(), OK)
	var copy: String = host.files.last_autosave_path()
	_stamp(copy, 100)
	_new_host()
	return copy


func test_dont_save_after_a_long_session_keeps_the_copy_a_named_city_was_opened_from() -> void:
	var copy := _crash_copy(true)
	check(host.load_city(copy))
	check_eq(host.save_path, MANUAL)
	for round in 4:
		host.sim.city.funds -= 7
		check_eq(host.autosave(), OK)
		check_ne(host.files.last_autosave_path(), copy, "an autosave never takes the place of the copy the city was opened from")
	check_eq(_copies("city-%s." % NAME).size(), 3)
	check_eq(_funds_in(copy), 19500, "the copy holds what it held")
	await _leave_without_saving()
	check_eq(_copies("city-%s." % NAME), [copy] as Array[String], "Don't Save removes this session's copies and keeps the one it began from")
	check_eq(_funds_in(copy), 19500)
	check_eq(_funds_in(MANUAL), 20000, "the named save is as it was")
	check_eq(String(host.files.continue_offer().get("path", "")), copy, "the recovered progress is still offered")


func test_dont_save_after_a_long_session_keeps_the_copy_of_a_city_never_saved() -> void:
	var copy := _crash_copy(false)
	check(host.load_city(copy))
	check_eq(host.save_path, "")
	for round in 5:
		host.sim.city.funds -= 7
		check_eq(host.autosave(), OK)
	check(FileAccess.file_exists(copy))
	await _leave_without_saving()
	check_eq(_copies(CityFileFlow.autosave_group(copy) + "."), [copy] as Array[String])
	check_eq(_funds_in(copy), 19500, "the city is still there to continue")
	check_eq(String(host.files.continue_offer().get("path", "")), copy)


func test_newest_copy_from_an_earlier_session_is_kept_until_the_city_is_saved() -> void:
	var city := _open_city()
	var earlier: Array[String] = []
	for round in 3:
		city.funds -= 100
		check_eq(host.autosave(), OK)
		earlier.append(host.files.last_autosave_path())
		_stamp(earlier[round], 10 * (round + 1))
	var newest := earlier[2]
	var held := FileAccess.get_file_as_bytes(newest)
	# A later session opens the named save, not a copy.
	_new_host()
	check(host.load_city(MANUAL))
	for round in 4:
		host.sim.city.funds -= 3
		check_eq(host.autosave(), OK)
	check_eq(FileAccess.get_file_as_bytes(newest), held, "the newest earlier copy is not written over")
	# Saving puts everything in the named save; every slot rotates again.
	check_eq(host.files.save_city(), OK)
	var written: Dictionary = {}
	for round in 3:
		host.sim.city.funds -= 3
		check_eq(host.autosave(), OK)
		written[host.files.last_autosave_path()] = true
	check_eq(written.size(), 3, "after a save all three copies are in use")


func test_dont_save_then_staying_keeps_the_autosaves() -> void:
	var city := _open_city()
	var written: Array[String] = []
	for round in 2:
		city.funds -= 50
		check_eq(host.autosave(), OK)
		written.append(host.files.last_autosave_path())
	host.files.request_city_action(&"new")
	host.notice_dialog.dismiss(&"discard")
	check(host.new_city_dialog.is_open(), "the next dialog can still be cancelled")
	await _settle()
	host.new_city_dialog.close()
	await _settle()
	check_eq(host.sim.city, city, "the city is still open")
	check(host.files.has_unsaved_changes())
	for path in written: check(FileAccess.file_exists(path), "a city the player stayed in keeps its autosaves")
	# Playing on and leaving for good removes them.
	city.funds -= 50
	check_eq(host.autosave(), OK)
	written.append(host.files.last_autosave_path())
	await _leave_without_saving()
	for path in written: check(not FileAccess.file_exists(path), "leaving without saving removes the declined copies")


func test_folder_limit_spares_the_only_copy_of_a_city_never_saved() -> void:
	var limit := 24
	_hold_foreign_copies()
	var city := _open_city()
	city.funds -= 1
	check_eq(host.autosave(), OK)
	var template: String = host.files.last_autosave_path()
	# Eight saved cities with three copies each, all older than their saves,
	# and one older city that was never saved.
	for index in 8:
		var planted := "%s %d" % [PLANTED, index]
		_plant(template, "user://saves/%s.sc2d" % planted, planted, -50)
		for slot in range(1, 4):
			_plant(template, AUTOSAVES.path_join("city-%s.%d.sc2d" % [planted, slot]), planted, -100 - slot)
	var lone := AUTOSAVES.path_join("new-0eeb1a5e.1.sc2d")
	_plant(template, lone, "Keeping Unsaved", -900)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(template))
	# Autosaves of the open city push the folder past its limit.
	for round in 2:
		city.funds -= 1
		check_eq(host.autosave(), OK)
	check(FileAccess.file_exists(lone), "the only copy of a city never saved stays")
	check_eq(_copies().size(), limit, "the folder is back at its limit")
	check_eq(_copies("city-%s " % PLANTED).size(), 21, "copies older than their city's save go first")
	check_eq(_copies("city-%s." % NAME).size(), 2, "the open city keeps its own")


func test_folder_limit_takes_spare_copies_before_last_ones() -> void:
	_hold_foreign_copies()
	var city := _open_city()
	city.funds -= 1
	check_eq(host.autosave(), OK)
	var template: String = host.files.last_autosave_path()
	# Cities never saved with one copy each fill the folder, beside one saved
	# city with two copies newer than its save and one with a single such copy.
	var singles: Array[String] = []
	for index in 20:
		singles.append(AUTOSAVES.path_join("new-0eeb%04x.1.sc2d" % index))
		_plant(template, singles[index], "Keeping Unsaved %d" % index, -5000 - index)
	var pair := "%s Pair" % PLANTED
	_plant(template, "user://saves/%s.sc2d" % pair, pair, -400)
	_plant(template, AUTOSAVES.path_join("city-%s.1.sc2d" % pair), pair, -300)
	_plant(template, AUTOSAVES.path_join("city-%s.2.sc2d" % pair), pair, -200)
	var solo := "%s Solo" % PLANTED
	_plant(template, "user://saves/%s.sc2d" % solo, solo, -400)
	_plant(template, AUTOSAVES.path_join("city-%s.1.sc2d" % solo), solo, -100)
	# 20 + 2 + 1 planted and the open city's one: 24. The next goes over.
	check_eq(_copies().size(), 24)
	city.funds -= 1
	check_eq(host.autosave(), OK)
	check(not FileAccess.file_exists(AUTOSAVES.path_join("city-%s.1.sc2d" % pair)), "the older of two copies goes first")
	check(FileAccess.file_exists(AUTOSAVES.path_join("city-%s.2.sc2d" % pair)))
	for path in singles: check(FileAccess.file_exists(path), "no city loses its only copy while a spare one exists")
	# With no spare copy left, a saved city's last copy goes before one of a
	# city that has no save at all.
	city.funds -= 1
	check_eq(host.autosave(), OK)
	check_eq(_copies().size(), 24)
	check(not FileAccess.file_exists(AUTOSAVES.path_join("city-%s.2.sc2d" % pair)) or not FileAccess.file_exists(AUTOSAVES.path_join("city-%s.1.sc2d" % solo)), "a saved city gives up its last copy first")
	for path in singles: check(FileAccess.file_exists(path), "cities never saved keep their only copy")


func test_january_copies_on_a_fast_clock_stay_an_interval_apart() -> void:
	var city := _open_city()
	var spacing := 5 * 60 * 1000
	var now := 1000000
	city.funds -= 1
	check_eq(host.files.callv("write_autosave", [false, now]), OK)
	var first: String = host.files.last_autosave_path()
	# Januaries a few seconds apart replace the newest copy.
	for year in 3:
		now += 4000
		city.funds -= 1
		check_eq(host.files.callv("write_autosave", [true, now]), OK)
		check_eq(host.files.last_autosave_path(), first, "a January copy inside the interval replaces the newest copy")
	check_eq(_copies("city-%s." % NAME).size(), 1)
	check_eq(_funds_in(first), city.funds, "and holds the latest city")
	# One interval after the copy took its place, January takes the next one.
	now = 1000000 + spacing
	city.funds -= 1
	check_eq(host.files.callv("write_autosave", [true, now]), OK)
	check_ne(host.files.last_autosave_path(), first)
	check_eq(_copies("city-%s." % NAME).size(), 2)
	# A timed autosave always takes the next copy.
	city.funds -= 1
	check_eq(host.files.callv("write_autosave", [false, now + 1000]), OK)
	check_eq(_copies("city-%s." % NAME).size(), 3)
	# The January backup itself asks for the yearly rule.
	var newest: String = host.files.last_autosave_path()
	city.funds -= 1
	host._on_budget_review_due(1951)
	check_eq(host.files.last_autosave_path(), newest)
	check_eq(_copies("city-%s." % NAME).size(), 3)
	check_eq(_funds_in(newest), city.funds)


func test_failed_january_copy_and_failed_timed_autosave_say_the_same_thing() -> void:
	var city := _open_city()
	# Folders where the copies would go: nothing can be written there.
	for slot in range(1, 4):
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(AUTOSAVES.path_join("city-%s.%d.sc2d" % [NAME, slot])))
	city.funds -= 1
	host.files.advance_autosave(1000)
	host.files.advance_autosave(1000 + 5 * 60 * 1000)
	check(host.notice_dialog.is_open(), "a failed autosave is reported")
	var title := host.notice_dialog.title_label.text
	var body := host.notice_dialog.body_label.text
	check_eq(title, "Autosave Failed")
	host.notice_dialog.dismiss()
	# A later session's January copy fails the same way.
	_new_host()
	check(host.load_city(MANUAL))
	host.sim.city.funds -= 1
	host._on_budget_review_due(1951)
	var titles: Array[String] = []
	var bodies: Array[String] = []
	for guard in 4:
		if not host.notice_dialog.is_open(): break
		titles.append(host.notice_dialog.title_label.text)
		bodies.append(host.notice_dialog.body_label.text)
		host.notice_dialog.dismiss()
	check(titles.has(title), "the January copy uses the same title: %s" % str(titles))
	check(bodies.has(body), "and the same explanation")
	check(not titles.has("Automatic Backup Failed"))


func test_continue_tooltip_fits_a_recovery_copy_as_well_as_an_autosave() -> void:
	host.title_screen.set_continue("Keeping Wells", "Dec 6, 2026")
	var tip := host.title_screen.continue_button.tooltip_text
	check(tip.contains("Keeping Wells") and tip.contains("Dec 6, 2026"), tip)
	check(not tip.to_lower().contains("autosave"), "the copy offered may be a background recovery copy: %s" % tip)
	check(tip.contains("not replaced until you save"), tip)
	host.files.refresh_continue_offer()
