# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
## Background copies set aside for another city, files of released versions, and
## Load City rows for cities with nothing saved yet.
extends "res://tests/helpers/cloud_devices_case.gd"


## Save, leave, be closed, reopen through Load City: each time the copy of the
## time before holds nothing the save lacks.
func test_saved_city_reopened_from_its_save_leaves_no_copies_behind() -> void:
	for enabled: bool in [true, false]:
		_remove_fixture_files()
		var device_name := "phone-loop-%s" % enabled
		phone = _launch(device_name, enabled)
		await _pump()
		_new_city(phone, 5000, "Continue Other")
		check_eq(phone.host.autosave(), OK)
		var other: String = phone.host.files.last_autosave_path()
		_new_city(phone, 100)
		var named: String = phone.host.files.save_city_as(NAME)
		await _pump()
		for round in 5:
			_later()
			_play_to(phone, 110 + round)
			check_eq(phone.host.save_city(), OK)
			check_eq(phone.host.suspend_for_background(), OK)
			await _pump()
			await _kill(phone)
			phone = _launch(device_name, enabled)
			await _pump()
			check(phone.host.load_city(named))
			check_eq(_funds(phone), 110 + round)
		check_eq(CityFileFlow.autosave_files().size(), 1, "sync %s: only the other city's autosave" % enabled)
		check(FileAccess.file_exists(other))
		await _kill(phone)


## The same with something unsaved each time: the copies stay with their city.
func test_unsaved_copies_set_aside_stay_with_their_named_city() -> void:
	for enabled: bool in [true, false]:
		_remove_fixture_files()
		var device_name := "phone-aside-%s" % enabled
		phone = _launch(device_name, enabled)
		await _pump()
		_new_city(phone, 5000, "Continue Other")
		check_eq(phone.host.autosave(), OK)
		var other: String = phone.host.files.last_autosave_path()
		_new_city(phone, 100)
		var named: String = phone.host.files.save_city_as(NAME)
		await _pump()
		for round in 6:
			_play_to(phone, 200 + round)
			check_eq(phone.host.suspend_for_background(), OK)
			await _pump()
			await _kill(phone)
			phone = _launch(device_name, enabled)
			await _pump()
			check(phone.host.load_city(named))
			_later()
			_play_to(phone, 110 + round)
			check_eq(phone.host.save_city(), OK)
		check(FileAccess.file_exists(other), "another city's autosave is never pushed out")
		var aside := 0
		for row in phone.host.files.autosave_entries():
			if row.path == other: continue
			aside += 1
			check_eq(String(row.autosave_manual), named, "it is listed with its own city")
			check(not row.autosave_unsaved, "the later save covers it")
		check_eq(aside, 5, "unsaved progress is set aside, not dropped")
		await _kill(phone)
		phone = _launch(device_name, enabled)
		await _pump()
		check_ne(String(phone.host.files.continue_offer().get("name", "")), NAME, "everything of it is saved")
		await _kill(phone)


## A full folder gives up the copies a later save has overtaken before any
## autosave of another city.
func test_full_folder_gives_up_overtaken_copies_first() -> void:
	phone = _launch("phone", false)
	_new_city(phone, 5000, "Continue Other")
	var others: Array[String] = []
	for round in CityFileFlow.AUTOSAVE_COPIES:
		_play_to(phone, 5000 + round)
		check_eq(phone.host.autosave(), OK)
		others.append(phone.host.files.last_autosave_path())
	_new_city(phone, 100)
	var named: String = phone.host.files.save_city_as(NAME)
	var set_aside := 0
	var recovery := CityFileFlow.application_recovery_path()
	while CityFileFlow.autosave_files().size() < CityFileFlow.AUTOSAVE_FILE_LIMIT:
		# One launch after another: something unsaved, closed in the background.
		_play_to(phone, 200 + set_aside)
		check_eq(phone.host.suspend_for_background(), OK)
		phone.host._application_suspended = false
		phone.host.files._recovery_city = null
		check_eq(phone.host.files.preserve_unclaimed_recovery(recovery), OK)
		set_aside += 1
	_later()
	check_eq(phone.host.save_city(), OK)
	_play_to(phone, 300)
	check_eq(phone.host.suspend_for_background(), OK)
	phone.host._application_suspended = false
	phone.host.files._recovery_city = null
	check_eq(phone.host.files.preserve_unclaimed_recovery(recovery), OK)
	check_eq(CityFileFlow.autosave_files().size(), CityFileFlow.AUTOSAVE_FILE_LIMIT)
	for path in others: check(FileAccess.file_exists(path), "another city's autosave stays")
	check(FileAccess.file_exists(named))


func test_set_aside_copy_newer_than_the_save_is_offered_with_its_name() -> void:
	for enabled: bool in [true, false]:
		_remove_fixture_files()
		var device_name := "phone-ahead-%s" % enabled
		phone = _launch(device_name, enabled)
		await _pump()
		_new_city(phone, 100)
		var named: String = phone.host.files.save_city_as(NAME)
		var id: String = phone.host.cloud_saves.slot_id
		_later()
		_play_to(phone, 200)
		check_eq(phone.host.suspend_for_background(), OK)
		await _pump()
		await _kill(phone)
		phone = _launch(device_name, enabled)
		await _pump()
		_new_city(phone, 5000, "Continue Other")
		check_eq(phone.host.save_city(), OK)
		check_eq(phone.host.suspend_for_background(), OK)
		phone.host.resume_from_background()
		await _pump()
		await _kill(phone)
		phone = _launch(device_name, enabled)
		await _pump()
		check_eq(String(phone.host.files.continue_offer().get("name", "")), NAME)
		check_eq(_offered_funds(phone), 200)
		await _continue(phone)
		check_eq(_funds(phone), 200)
		check_eq(phone.host.save_path, named)
		check_eq(phone.host.cloud_saves.slot_id, id)
		await _kill(phone)


## Files written by released versions carry none of the newer facts.
func test_files_of_released_versions_still_continue() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	check_eq(phone.host.autosave(), OK)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.suspend_for_background(), OK)
	await _pump()
	var id: String = phone.host.cloud_saves.slot_id
	var ledger: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CityFileFlow.AUTOSAVE_LEDGER))
	var released := {"saved": ledger.get("saved", {}), "origin": ledger.get("origin", {}),
		"recovery": {"group": ledger.recovery.group, "sha256": ledger.recovery.sha256}}
	await _kill(phone)
	check_eq(SaveFormat._write_replacement(CityFileFlow.AUTOSAVE_LEDGER, JSON.stringify(released).to_utf8_buffer()), OK)
	var store := CloudSaveStore.new(directory.path_join("phone"))
	check_eq(store.open_library("synthetic-account"), OK)
	var state := store._state.duplicate(true)
	for slot in state.slots.values(): slot.erase("elsewhere")
	check_eq(store._commit(state), OK)
	phone = _launch("phone")
	await _pump()
	check_eq(_offered_funds(phone), 200)
	await _continue(phone)
	check_eq(_funds(phone), 200)
	check_eq(phone.host.cloud_saves.slot_id, id)
	await _pump()
	check_eq(_cloud_funds(), [200])


func test_background_copy_of_a_released_version_gives_way_to_newer_play() -> void:
	var id := await _named_city_closed_in_background(100, 300)
	var ledger := CityFileFlow._read_autosave_ledger()
	ledger.recovery = {}
	CityFileFlow._write_autosave_ledger(ledger)
	await _open_on_mac(id)
	_later()
	_play_to(mac, 900)
	_checkpoint(mac)
	await _pump()
	phone = _launch("phone")
	await _pump()
	check_eq(_offered_funds(phone), 900)
	await _continue(phone)
	check_eq(phone.host.cloud_saves.slot_id, id)


func test_cities_with_no_saved_content_are_not_listed() -> void:
	phone = _launch("phone")
	await _pump()
	for i in 3: _new_city(phone, 100 + i)
	check_eq(phone.store.slots().size(), 3)
	check_eq(_listed().size(), 0, "nothing to open yet")
	var slots: int = phone.store._state.slots.size()
	_play_to(phone, 200)
	_checkpoint(phone)
	check_eq(_listed().size(), 1, "a city with saved content is always listed")
	await _pump()
	await _kill(phone)
	phone = _launch("phone")
	await _pump()
	var rows: Array[Dictionary] = _listed()
	check_eq(rows.size(), 1)
	if rows.size() == 1: check_eq((SaveFormat.load(rows[0].path).city as City).funds, 200)
	check_eq(phone.store._state.slots.size(), slots, "the empty ones are hidden, not deleted")
