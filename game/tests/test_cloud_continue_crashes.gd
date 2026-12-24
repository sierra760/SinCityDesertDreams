# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
## One phone with iCloud saves that crashes or is closed at any moment: Continue
## opens the latest work and the city stays one city.
extends "res://tests/helpers/cloud_devices_case.gd"


func test_crash_and_continue_stay_one_city() -> void:
	for named: bool in [true, false]:
		_remove_fixture_files()
		phone = _launch("phone-%s" % named)
		await _pump()
		_new_city(phone, 100)
		if named: check_ne(phone.host.files.save_city_as(NAME), "")
		_play_to(phone, 110)
		_checkpoint(phone)
		await _pump()
		var id: String = phone.host.cloud_saves.slot_id
		var before := _live_records()
		for round in 3:
			_later()
			_play_to(phone, 200 + 10 * round)
			check_eq(phone.host.autosave(), OK)
			await _kill(phone)
			# Every other launch the account answers only after Continue.
			phone = _launch("phone-%s" % named, true, round != 1)
			if round != 1: await _pump()
			await _continue(phone)
			check_eq(_funds(phone), 200 + 10 * round)
			check_eq(phone.host.cloud_saves.slot_id, id, "round %d rejoins the same city" % round)
			check(phone.host.files.has_unsaved_changes(), "an autosave still asks to be saved")
			check_eq(phone.host.save_path.get_file(), NAME + ".sc2d" if named else "")
			phone.endpoint.online = true
			await _pump()
			_checkpoint(phone)
			await _pump()
			check_eq(_live_records(), before)
		_later()
		_play_to(phone, 260)
		check_eq(phone.host.save_city(), OK)
		await _pump()
		check_eq(_live_records(), before)
		await _kill(phone)
		phone = _launch("phone-%s" % named)
		await _pump()
		check_eq(phone.host.files.continue_offer(), {}, "everything is saved: nothing older is offered")
		await _kill(phone)


func test_continue_prefers_a_checkpoint_made_after_the_last_autosave() -> void:
	for named: bool in [true, false]:
		for verified: bool in [true, false]:
			_remove_fixture_files()
			var device_name := "phone-%s-%s" % [named, verified]
			phone = _launch(device_name)
			await _pump()
			_new_city(phone, 100)
			if named: check_ne(phone.host.files.save_city_as(NAME), "")
			_later()
			_play_to(phone, 200)
			check_eq(phone.host.autosave(), OK)
			var autosave: String = phone.host.files.last_autosave_path()
			_later()
			_play_to(phone, 215)
			_checkpoint(phone)
			await _pump()
			var id: String = phone.host.cloud_saves.slot_id
			var before := _live_records()
			await _kill(phone)
			phone = _launch(device_name, true, verified)
			if verified: await _pump()
			check_eq(_offered_funds(phone), 215)
			await _continue(phone)
			check_eq(_funds(phone), 215)
			check_eq(phone.host.cloud_saves.slot_id, id)
			check(phone.host.files.has_unsaved_changes())
			phone.endpoint.online = true
			await _pump()
			_later()
			_play_to(phone, 220)
			_checkpoint(phone)
			await _pump()
			check_eq(_live_records(), before)
			check(FileAccess.file_exists(autosave))
			# Choosing the older autosave by hand keeps the later checkpoint.
			check(phone.host.load_city(autosave))
			check_ne(phone.host.cloud_saves.slot_id, id)
			check_eq((SaveFormat.load(_row(phone, id).path).city as City).funds, 220)
			await _kill(phone)


func test_background_close_after_continue_keeps_the_city_and_its_name() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	var named: String = phone.host.files.save_city_as(NAME)
	await _pump()
	var id: String = phone.host.cloud_saves.slot_id
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	await _kill(phone)
	phone = _launch("phone")
	await _pump()
	await _continue(phone)
	_later()
	_play_to(phone, 230)
	check_eq(phone.host.suspend_for_background(), OK)
	await _pump()
	await _kill(phone)
	phone = _launch("phone")
	await _pump()
	check_eq(_offered_funds(phone), 230)
	await _continue(phone)
	check_eq(phone.host.save_path.get_file(), NAME + ".sc2d")
	check_eq(phone.host.cloud_saves.slot_id, id)
	_later()
	_play_to(phone, 260)
	check_eq(phone.host.save_city(), OK)
	check_eq((SaveFormat.load(named).city as City).funds, 260)
	await _pump()
	check_eq(_cloud_funds(), [260])
	await _kill(phone)
	phone = _launch("phone")
	await _pump()
	check_eq(phone.host.files.continue_offer(), {})


## Going to the background writes the copy, a note about it and its iCloud
## record. The app can be closed after any of them.
func test_background_copy_survives_a_close_between_its_steps() -> void:
	for steps in 3:
		_remove_fixture_files()
		var device_name := "phone-steps-%d" % steps
		phone = _launch(device_name)
		await _pump()
		_new_city(phone, 100)
		check_ne(phone.host.files.save_city_as(NAME), "")
		await _pump()
		var id: String = phone.host.cloud_saves.slot_id
		var before := _live_records()
		# An earlier copy is already there.
		_later()
		_play_to(phone, 150)
		check_eq(phone.host.suspend_for_background(), OK)
		await _pump()
		phone.host._application_suspended = false
		_later()
		_play_to(phone, 200)
		var host: GameHost = phone.host
		var recovery := CityFileFlow.application_recovery_path()
		check_eq(host.files.preserve_unclaimed_recovery(recovery), OK)
		check_eq(host.cloud_saves.prepare_application_recovery(recovery), OK)
		if steps > 0: check_eq(SaveFormat.save(recovery, host.sim.city, host.sim.snapshot(), SaveFormat.STAGE_PLAY, {}, host.explore_progress_snapshot()), OK)
		if steps > 1: host.files.note_recovery_copy(host.sim.city, recovery)
		await _kill(phone)
		phone = _launch(device_name)
		await _pump()
		await _continue(phone)
		check_eq(_funds(phone), 200 if steps > 0 else 150, "closed after step %d" % steps)
		check_eq(phone.host.save_path.get_file(), NAME + ".sc2d")
		check_eq(phone.host.cloud_saves.slot_id, id)
		_play_to(phone, 210)
		_checkpoint(phone)
		await _pump()
		check_eq(_live_records(), before)
		await _kill(phone)


## The same with iCloud saves off: the copy still belongs to its named save.
func test_background_copy_keeps_its_name_with_sync_off() -> void:
	for steps in 2:
		_remove_fixture_files()
		phone = _launch("phone-off-%d" % steps, false)
		_new_city(phone, 100)
		check_ne(phone.host.files.save_city_as(NAME), "")
		_later()
		_play_to(phone, 200)
		var host: GameHost = phone.host
		var recovery := CityFileFlow.application_recovery_path()
		check_eq(host.files.preserve_unclaimed_recovery(recovery), OK)
		check_eq(host.cloud_saves.prepare_application_recovery(recovery), OK)
		check_eq(SaveFormat.save(recovery, host.sim.city, host.sim.snapshot(), SaveFormat.STAGE_PLAY, {}, host.explore_progress_snapshot()), OK)
		if steps > 0: host.files.note_recovery_copy(host.sim.city, recovery)
		await _kill(phone)
		phone = _launch("phone-off-%d" % steps, false)
		await _continue(phone)
		check_eq(_funds(phone), 200)
		check_eq(phone.host.save_path.get_file(), NAME + ".sc2d")
		await _kill(phone)


## No connection to the account at all: the copy goes to the fallback file.
func test_background_close_before_the_account_answers_keeps_city_and_name() -> void:
	var id := await _named_city_closed_in_background(100, 200)
	phone = _launch("phone", true, false)
	await _continue(phone)
	check_eq(_funds(phone), 200)
	_later()
	_play_to(phone, 220)
	check_eq(phone.host.suspend_for_background(), OK)
	await _kill(phone)
	phone = _launch("phone", true, false)
	check_eq(_offered_funds(phone), 220)
	phone.endpoint.online = true
	await _pump()
	await _continue(phone)
	check_eq(_funds(phone), 220)
	check_eq(phone.host.save_path.get_file(), NAME + ".sc2d")
	check_eq(phone.host.cloud_saves.slot_id, id)
	_play_to(phone, 221)
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [221])


## The same with a crash instead: autosaves written while the account had not
## answered still know their slot.
func test_crash_before_the_account_answers_keeps_one_city() -> void:
	var id := await _named_city_closed_in_background(100, 200)
	phone = _launch("phone", true, false)
	await _continue(phone)
	_later()
	_play_to(phone, 220)
	check_eq(phone.host.autosave(), OK)
	await _kill(phone)
	phone = _launch("phone")
	await _pump()
	check_eq(_offered_funds(phone), 220)
	await _continue(phone)
	check_eq(phone.host.cloud_saves.slot_id, id)
	_play_to(phone, 221)
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [221])


func test_dont_save_after_continue_returns_the_slot_to_its_checkpoint() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	_play_to(phone, 110)
	_checkpoint(phone)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	await _pump()
	await _kill(phone)
	phone = _launch("phone")
	await _pump()
	await _continue(phone)
	check(not phone.host.cloud_saves.unchanged_since_opened(), "leaving asks")
	_play_to(phone, 205)
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [205])
	check_eq(phone.host.cloud_saves.discard(), OK)
	await _pump()
	check_eq(_cloud_funds(), [110])


## Turned off, then on again: the autosaves in between belong to the slot only
## when they say so; nothing is lost either way.
func test_sync_turned_off_between_autosaves_keeps_every_version() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	check_ne(phone.host.files.save_city_as(NAME), "")
	await _pump()
	phone.coordinator.set_enabled(false)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	await _kill(phone)
	phone = _launch("phone", false)
	check_eq(_offered_funds(phone), 200)
	await _continue(phone)
	check_eq(_funds(phone), 200)
	check_eq(phone.host.save_path.get_file(), NAME + ".sc2d")
	phone.coordinator.set_enabled(true)
	await _pump()
	_play_to(phone, 210)
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [100, 210])


func test_crash_before_the_account_was_ever_verified_keeps_one_city() -> void:
	phone = _launch("phone", true, false)
	_new_city(phone, 100)
	_checkpoint(phone)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	await _kill(phone)
	phone = _launch("phone")
	await _pump()
	await _continue(phone)
	check_eq(_funds(phone), 200)
	_play_to(phone, 205)
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [205])


func test_another_account_never_receives_or_reveals_the_checkpoint() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	_later()
	_play_to(phone, 215)
	_checkpoint(phone)
	await _pump()
	var id: String = phone.host.cloud_saves.slot_id
	await _kill(phone)
	phone = _launch("phone", true, true, "other-account")
	await _pump()
	check_eq(_offered_funds(phone), 200)
	await _continue(phone)
	check_ne(phone.host.cloud_saves.slot_id, id)
	check_eq(_cloud_funds(), [215])


## The offer was read from the account's cities on this device; a different
## account answers while the city is open.
func test_continue_before_verification_stays_with_its_own_account() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	await _pump()
	await _kill(phone)
	phone = _launch("phone", true, false, "other-account")
	await _continue(phone)
	check_eq(_funds(phone), 200)
	phone.endpoint.online = true
	await _pump()
	_play_to(phone, 201)
	phone.host.cloud_saves.capture(&"test")
	await _pump()
	check(service.records("other-account").is_empty(), "the city is not sent to another account")
