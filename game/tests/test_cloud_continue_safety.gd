# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
## Continue when a device's clock is wrong, when another city takes a save's
## name, and when the app is left again and again.
extends "res://tests/helpers/cloud_devices_case.gd"

const DAY := 86400


## Rewrite a save as a device whose clock is `seconds` off would have made it.
func _stamp(path: String, seconds: int) -> void:
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	doc.header.saved_at = int(doc.header.saved_at) + seconds
	var before := FileAccess.get_sha256(path)
	check_eq(SaveFormat._write_replacement(path, JSON.stringify(doc).to_utf8_buffer()), OK)
	if not FileAccess.file_exists(CityFileFlow.AUTOSAVE_LEDGER): return
	# What was noted of the file is noted of what that device wrote.
	var ledger := FileAccess.get_file_as_string(CityFileFlow.AUTOSAVE_LEDGER)
	check_eq(SaveFormat._write_replacement(CityFileFlow.AUTOSAVE_LEDGER, ledger.replace(before, FileAccess.get_sha256(path)).to_utf8_buffer()), OK)


func _fresh_account() -> void:
	service = SharedService.new(directory.path_join("service-" + CloudSaveTypes.uuid()))


## Another device plays on to `funds` with its clock `seconds` off.
func _mac_plays(id: String, funds: int, seconds: int = 0, named: bool = false) -> void:
	await _open_on_mac(id)
	_later()
	var city: City = mac.host.sim.city
	city.funds = funds
	var file := directory.path_join("mac-%d.sc2d" % funds)
	check_eq(SaveFormat.save(file, city, mac.host.sim.snapshot()), OK)
	_stamp(file, seconds)
	check(not mac.store.stage(id, file, file if named else "").is_empty())
	mac.coordinator.notify_local_commit()
	await _pump()


func _crash_and_launch(online: bool = true) -> void:
	await _kill(phone)
	phone = _launch("phone", true, online)
	if online: await _pump()


## The phone's own version has moved to a branch and it goes on with the other
## device's: a crash before the first checkpoint must not mix the two up.
func test_autosave_of_the_other_devices_version_leaves_the_branch_alone() -> void:
	for released: bool in [false, true]:
		_remove_fixture_files()
		_fresh_account()
		phone = _launch("phone")
		await _pump()
		_new_city(phone, 100)
		check_ne(phone.host.files.save_city_as(NAME), "")
		await _pump()
		var id: String = phone.host.cloud_saves.slot_id
		await _open_on_mac(id)
		_play_to(mac, 900)
		_checkpoint(mac)
		await _pump()
		_later()
		_play_to(phone, 210)
		phone.coordinator.refresh(&"foreground")
		await _pump()
		check_ne(phone.host.cloud_saves.slot_id, id)
		check_eq(_cloud_funds(), [210, 900])
		if released:
			# The branch was made by a version that did not count arrivals.
			var state: Dictionary = phone.store._state.duplicate(true)
			for slot: Dictionary in state.slots.values():
				for key: String in ["elsewhere", "made", "manual_made"]: slot.erase(key)
				for fork: Dictionary in slot.forks.values():
					for key: String in ["elsewhere", "made"]: fork.erase(key)
			check_eq(phone.store._commit(state), OK)
			await _crash_and_launch()
		check(phone.host.load_city(_row(phone, id).path))
		check_eq(_funds(phone), 900)
		_later()
		_play_to(phone, 950)
		check_eq(phone.host.autosave(), OK)
		await _crash_and_launch()
		check_eq(_offered_funds(phone), 950)
		await _continue(phone)
		check_eq(_funds(phone), 950)
		check_eq(phone.host.cloud_saves.slot_id, id)
		_play_to(phone, 960)
		_checkpoint(phone)
		await _pump()
		check(210 in _cloud_funds(), "the phone's own version is still there")
		check(960 in _cloud_funds())
		await _kill(phone)
		await _kill(mac)


## The fork is known before the other device's version has come down.
func test_autosave_before_the_other_version_arrives_follows_its_branch() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	check_ne(phone.host.files.save_city_as(NAME), "")
	await _pump()
	var id: String = phone.host.cloud_saves.slot_id
	await _open_on_mac(id)
	_play_to(mac, 900)
	_checkpoint(mac)
	await _pump()
	_later()
	_play_to(phone, 205)
	check_eq(phone.host.autosave(), OK)
	phone.endpoint.hold = "download"
	_later()
	_play_to(phone, 210)
	_checkpoint(phone)
	await _pump()
	check_ne(phone.host.cloud_saves.slot_id, id)
	await _crash_and_launch()
	await _continue(phone)
	_play_to(phone, _funds(phone) + 1)
	_checkpoint(phone)
	await _pump()
	check(900 in _cloud_funds())
	check_eq(_funds(phone), 211)


func test_a_corrected_clock_does_not_bring_back_an_older_autosave() -> void:
	for named: bool in [true, false]:
		_remove_fixture_files()
		var device_name := "phone-%s" % named
		phone = _launch(device_name)
		await _pump()
		_new_city(phone, 100)
		if named: check_ne(phone.host.files.save_city_as(NAME), "")
		_later()
		_play_to(phone, 200)
		check_eq(phone.host.autosave(), OK)
		_stamp(phone.host.files.last_autosave_path(), DAY)
		_play_to(phone, 500)
		_checkpoint(phone)
		await _pump()
		var id: String = phone.host.cloud_saves.slot_id
		var before := _live_records()
		await _kill(phone)
		phone = _launch(device_name)
		await _pump()
		check_eq(_offered_funds(phone), 500)
		await _continue(phone)
		check_eq(phone.host.cloud_saves.slot_id, id)
		_play_to(phone, 501)
		_checkpoint(phone)
		await _pump()
		check(501 in _cloud_funds())
		check_eq(_live_records(), before)
		# Opening the old autosave by hand never replaces the later work.
		var autosave := CityFileFlow.autosave_files()[0]
		check(phone.host.load_city(autosave))
		_play_to(phone, 201)
		_checkpoint(phone)
		await _pump()
		check(501 in _cloud_funds() and 201 in _cloud_funds())
		await _kill(phone)


## The other device's clock is a day ahead of the phone's.
func test_progress_after_another_devices_fast_clock_is_offered() -> void:
	for named: bool in [true, false]:
		_remove_fixture_files()
		phone = _launch("phone")
		await _pump()
		_new_city(phone, 100)
		if named: check_ne(phone.host.files.save_city_as(NAME), "")
		_play_to(phone, 110)
		_checkpoint(phone)
		await _pump()
		var id: String = phone.host.cloud_saves.slot_id
		await _kill(phone)
		await _mac_plays(id, 900, DAY)
		await _kill(mac)
		phone = _launch("phone")
		await _pump()
		check(phone.host.load_city(_row(phone, id).path))
		check_eq(_funds(phone), 900)
		phone.endpoint.online = false
		_later()
		_play_to(phone, 950)
		check_eq(phone.host.autosave(), OK)
		await _crash_and_launch()
		check_eq(_offered_funds(phone), 950)
		await _continue(phone)
		check_eq(phone.host.cloud_saves.slot_id, id)
		_play_to(phone, 951)
		_checkpoint(phone)
		await _pump()
		check(951 in _cloud_funds())
		await _kill(phone)


## The same when that device saved the city by name, and the phone wrote that
## save into its own folder.
func test_progress_after_another_devices_fast_clock_save_is_offered() -> void:
	await _open_mac_first(900)
	phone = _launch("phone")
	await _pump()
	var id := _first_id(phone)
	check(phone.host.load_city(_row(phone, id).path))
	check_eq(_funds(phone), 900)
	var named: String = phone.host.save_path
	check(FileAccess.file_exists(named), "the phone keeps the named save")
	phone.endpoint.online = false
	_play_to(phone, 950)
	check_eq(phone.host.autosave(), OK)
	await _crash_and_launch(false)
	check_eq(_offered_funds(phone), 950)
	await _continue(phone)
	check_eq(phone.host.save_path, named, "and goes on with it")
	_play_to(phone, 955)
	check_eq(phone.host.suspend_for_background(), OK)
	await _crash_and_launch(false)
	check_eq(_offered_funds(phone), 955)


func _open_mac_first(funds: int) -> void:
	mac = _launch("mac")
	await _pump()
	_new_city(mac, funds)
	var file := directory.path_join("mac-first.sc2d")
	check_eq(SaveFormat.save(file, mac.host.sim.city, mac.host.sim.snapshot()), OK)
	_stamp(file, DAY)
	check(not mac.store.stage(mac.host.cloud_saves.slot_id, file, file).is_empty())
	mac.coordinator.notify_local_commit()
	await _pump()
	await _kill(mac)


func _first_id(item: Dictionary) -> String:
	for row in item.store.slots():
		if not String(row.path).is_empty(): return row.slot_id
	return ""


## Don't Save puts the older checkpoint back in the slot. The autosave the city
## was opened from is still the later work.
func test_dont_save_leaves_the_later_autosave_on_offer() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	check_eq(phone.host.autosave(), OK)
	_later()
	_play_to(phone, 110)
	_checkpoint(phone)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	await _pump()
	await _crash_and_launch()
	await _continue(phone)
	check_eq(_funds(phone), 200)
	_play_to(phone, 205)
	_checkpoint(phone)
	await _pump()
	check_eq(phone.host.cloud_saves.discard(), OK)
	await _pump()
	check_eq(_cloud_funds(), [110])
	await _crash_and_launch()
	check_eq(_offered_funds(phone), 200)
	await _continue(phone)
	_play_to(phone, 206)
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [206])


func test_dont_save_does_not_bring_back_what_came_before_the_checkpoint() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	check_eq(phone.host.autosave(), OK)
	_later()
	_play_to(phone, 110)
	_checkpoint(phone)
	await _pump()
	await _crash_and_launch()
	check_eq(_offered_funds(phone), 110)
	await _continue(phone)
	_play_to(phone, 205)
	_checkpoint(phone)
	check_eq(phone.host.cloud_saves.discard(), OK)
	await _pump()
	check_eq(_cloud_funds(), [110])
	await _crash_and_launch()
	check_eq(_offered_funds(phone), 110)


## City A's later progress is only in its background copy when city B is saved
## under A's name with Replace.
func test_replaced_name_leaves_the_other_citys_progress_on_offer() -> void:
	for enabled: bool in [true, false]:
		for copy: String in ["background", "set aside", "autosave"]:
			_remove_fixture_files()
			_fresh_account()
			var device_name := "phone-%s-%s" % [enabled, copy.replace(" ", "")]
			phone = _launch(device_name, enabled)
			await _pump()
			_new_city(phone, 100)
			var named: String = phone.host.files.save_city_as("Continue Town")
			await _pump()
			_later()
			_play_to(phone, 200)
			if copy == "autosave": check_eq(phone.host.autosave(), OK)
			else: check_eq(phone.host.suspend_for_background(), OK)
			await _pump()
			await _kill(phone)
			phone = _launch(device_name, enabled)
			await _pump()
			_new_city(phone, 5000, "Continue Other")
			if copy == "set aside":
				check_eq(phone.host.suspend_for_background(), OK)
				phone.host.resume_from_background()
			_later()
			check_eq(phone.host.files.save_city_as("Continue Town"), named)
			await _pump()
			var label := "%s, sync %s" % [copy, enabled]
			check_eq(_offered_funds(phone), 200, label)
			for row in phone.host.files.autosave_entries(): check(row.autosave_unsaved and String(row.autosave_manual).is_empty(), label)
			await _kill(phone)
			phone = _launch(device_name, enabled)
			await _pump()
			check_eq(_offered_funds(phone), 200, label)
			await _continue(phone)
			check_eq(_funds(phone), 200)
			check_ne(phone.host.save_path, named, "Save does not go to the other city's file")
			_play_to(phone, 201)
			if enabled:
				_checkpoint(phone)
				await _pump()
				check_eq(_cloud_funds(), [201, 5000], label)
			check(phone.host.save_city() != OK or phone.host.save_path != named)
			check_eq((SaveFormat.load(named).city as City).funds, 5000)
			await _kill(phone)


## Opening the last save by hand, to look at it, does not settle the later play.
func test_opening_the_last_save_keeps_the_later_progress_on_offer() -> void:
	for copy: String in ["autosave", "background"]:
		for online: bool in [false, true]:
			_remove_fixture_files()
			_fresh_account()
			phone = _launch("phone-%s-%s" % [copy, online])
			await _pump()
			_new_city(phone, 100)
			var named: String = phone.host.files.save_city_as("Continue Town")
			await _pump()
			_later()
			_play_to(phone, 150)
			check_eq(phone.host.autosave() if copy == "autosave" else phone.host.suspend_for_background(), OK)
			await _pump()
			await _kill(phone)
			phone = _launch("phone-%s-%s" % [copy, online], true, online)
			await _pump()
			var label := "%s, online %s" % [copy, online]
			check_eq(_offered_funds(phone), 150, label)
			check(phone.host.load_city(named))
			check_eq(_funds(phone), 100)
			await _pump()
			await _kill(phone)
			phone = _launch("phone-%s-%s" % [copy, online], true, online)
			await _pump()
			check_eq(_offered_funds(phone), 150, "still, after a look at the save: " + label)
			await _kill(phone)


## A Replace that could not be written leaves everything as it was.
func test_failed_replace_keeps_the_copies_with_their_city() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	var named: String = phone.host.files.save_city_as("Continue Town")
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	await _pump()
	await _crash_and_launch()
	_new_city(phone, 5000, "Continue Other")
	var folder := ProjectSettings.globalize_path(named.get_base_dir())
	var allowed := FileAccess.get_unix_permissions(folder)
	FileAccess.set_unix_permissions(folder, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_EXECUTE_OWNER)
	var written: String = phone.host.files.save_city_as("Continue Town")
	FileAccess.set_unix_permissions(folder, allowed)
	check(written.is_empty(), "fixture: the save fails")
	check_eq((SaveFormat.load(named).city as City).funds, 100)
	await _crash_and_launch()
	check_eq(_offered_funds(phone), 200)
	await _continue(phone)
	check_eq(phone.host.save_path, named, "its later progress still belongs to it")


## The same city saved again under its own name is no other city.
func test_saving_over_its_own_name_keeps_the_copies_with_it() -> void:
	phone = _launch("phone", false)
	_new_city(phone, 100)
	var named: String = phone.host.files.save_city_as(NAME)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	_later()
	_play_to(phone, 300)
	check_eq(phone.host.files.save_city_as(NAME), named)
	check_eq(phone.host.files.continue_offer(), {})
	check_eq(CityFileFlow.autosave_files().size(), 1)
	check_eq(String(phone.host.files.autosave_entries()[0].autosave_manual), named)


## A phone that starts without its account keeps the last city's background copy
## where it is; leaving again and again must not fill the folder with it.
func test_leaving_repeatedly_offline_does_not_archive_the_same_copy() -> void:
	phone = _launch("phone")
	await _pump()
	var others: Array[String] = []
	for i in 5:
		_new_city(phone, 5000 + i, "Continue Other %d" % i)
		check_eq(phone.host.autosave(), OK)
		others.append(phone.host.files.last_autosave_path())
	_new_city(phone, 300)
	var named: String = phone.host.files.save_city_as(NAME)
	await _pump()
	_new_city(phone, 700, "Continue Unnamed")
	check_eq(phone.host.suspend_for_background(), OK)
	await _pump()
	await _crash_and_launch(false)
	var copy := FileAccess.get_file_as_bytes(CityFileFlow.application_recovery_path())
	check(phone.host.load_city(named))
	for i in 30:
		_play_to(phone, 301 + i)
		check_eq(phone.host.suspend_for_background(), OK)
		phone.host.resume_from_background()
	for other in others: check(FileAccess.file_exists(other), "another city's only autosave stays")
	check_eq(CityFileFlow.autosave_files().size(), 5, "nothing was about to be written over")
	check_eq(FileAccess.get_file_as_bytes(CityFileFlow.application_recovery_path()), copy)
	# Online again the copy gives up its place, once.
	phone.endpoint.online = true
	await _pump()
	for i in 3:
		check_eq(phone.host.suspend_for_background(), OK)
		phone.host.resume_from_background()
	check_eq(CityFileFlow.autosave_files().size(), 6)


func test_two_background_copies_keep_a_record_each() -> void:
	var id := await _named_city_closed_in_background(100, 150)
	phone = _launch("phone", true, false)
	await _continue(phone)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.suspend_for_background(), OK)
	await _crash_and_launch()
	var fallback := CityFileFlow.application_recovery_fallback_path()
	check(FileAccess.file_exists(fallback))
	_new_city(phone, 5000, "Continue Other")
	check_ne(phone.host.files.save_city_as("Continue Other"), "")
	await _pump()
	# The game is closed right after the other city's copy was written.
	var recovery := CityFileFlow.application_recovery_path()
	var host: GameHost = phone.host
	check_eq(host.files.preserve_unclaimed_recovery(recovery), OK)
	check_eq(host.cloud_saves.prepare_application_recovery(recovery), OK)
	check_eq(SaveFormat.save(recovery, host.sim.city, host.sim.snapshot()), OK)
	host.files.note_recovery_copy(host.sim.city, recovery)
	await _crash_and_launch()
	check(phone.host.load_city(fallback))
	check_eq(_funds(phone), 200)
	check_eq(phone.host.save_path.get_file(), NAME + ".sc2d")
	check_eq(phone.host.cloud_saves.slot_id, id)


## The same all the way: the first copy is set aside with its name and slot.
func test_fallback_copy_set_aside_keeps_its_name_and_slot() -> void:
	var id := await _named_city_closed_in_background(100, 150)
	phone = _launch("phone", true, false)
	await _continue(phone)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.suspend_for_background(), OK)
	await _crash_and_launch()
	_new_city(phone, 5000, "Continue Other")
	check_ne(phone.host.files.save_city_as("Continue Other"), "")
	check_eq(phone.host.suspend_for_background(), OK)
	phone.host.resume_from_background()
	await _pump()
	await _crash_and_launch()
	check_eq(_offered_funds(phone), 200)
	await _continue(phone)
	check_eq(phone.host.save_path.get_file(), NAME + ".sc2d")
	check_eq(phone.host.cloud_saves.slot_id, id)


## An older ledger has one record, whichever of the two files it is for.
func test_ledger_with_one_record_still_names_the_fallback_copy() -> void:
	var id := await _named_city_closed_in_background(100, 150)
	phone = _launch("phone", true, false)
	await _continue(phone)
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.suspend_for_background(), OK)
	await _kill(phone)
	var ledger: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(CityFileFlow.AUTOSAVE_LEDGER))
	if ledger.has("fallback"):
		ledger.recovery = ledger.fallback
		ledger.erase("fallback")
	check_eq(SaveFormat._write_replacement(CityFileFlow.AUTOSAVE_LEDGER, JSON.stringify(ledger).to_utf8_buffer()), OK)
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 5000, "Continue Other")
	check_ne(phone.host.files.save_city_as("Continue Other"), "")
	check_eq(phone.host.suspend_for_background(), OK)
	phone.host.resume_from_background()
	await _pump()
	await _crash_and_launch()
	check_eq(_offered_funds(phone), 200)
	await _continue(phone)
	check_eq(phone.host.save_path.get_file(), NAME + ".sc2d")
	check_eq(phone.host.cloud_saves.slot_id, id)


## A city's background copy, set aside, is part of what a later save of that
## city covers when the save goes on from something later still.
func test_saved_city_covers_the_background_copy_set_aside_before_it() -> void:
	phone = _launch("phone", false)
	_new_city(phone, 100)
	check_eq(phone.host.autosave(), OK)
	_later()
	_play_to(phone, 110)
	check_eq(phone.host.suspend_for_background(), OK)
	await _kill(phone)
	phone = _launch("phone", false)
	await _continue(phone)
	check_eq(_funds(phone), 110)
	_later()
	_play_to(phone, 120)
	check_eq(phone.host.autosave(), OK)
	var latest: String = phone.host.files.last_autosave_path()
	await _kill(phone)
	phone = _launch("phone", false)
	_new_city(phone, 5000, "Continue Other")
	check_ne(phone.host.files.save_city_as("Continue Other"), "")
	check_eq(phone.host.suspend_for_background(), OK)
	phone.host.resume_from_background()
	check(await phone.host.files.load_autosave(latest))
	_later()
	_play_to(phone, 500)
	check_ne(phone.host.files.save_city_as("Continue Town"), "")
	await _kill(phone)
	phone = _launch("phone", false)
	check_eq(phone.host.files.continue_offer(), {}, "everything is in the save")


## The player opened the earlier of two copies by hand, went on and saved. The
## title no longer calls the other one the latest; Load City still has it.
func test_title_does_not_offer_a_copy_older_than_the_save_made_from_an_earlier_one() -> void:
	for aside: bool in [false, true]:
		_remove_fixture_files()
		phone = _launch("phone", false)
		_new_city(phone, 100)
		_play_to(phone, 110)
		check_eq(phone.host.autosave(), OK)
		var autosave: String = phone.host.files.last_autosave_path()
		_later()
		_play_to(phone, 120)
		check_eq(phone.host.suspend_for_background(), OK)
		await _kill(phone)
		phone = _launch("phone", false)
		check_eq(_offered_funds(phone), 120)
		check(await phone.host.files.load_autosave(autosave))
		if aside:
			check_eq(phone.host.suspend_for_background(), OK)
			phone.host.resume_from_background()
		_later()
		_play_to(phone, 500)
		check_ne(phone.host.files.save_city_as("Continue Town"), "")
		await _kill(phone)
		phone = _launch("phone", false)
		check_eq(phone.host.files.continue_offer(), {})
		if aside:
			var rows: Array[Dictionary] = phone.host.files.autosave_entries()
			check_eq(rows.size(), 1)
			check(rows.size() == 1 and rows[0].autosave_unsaved, "its progress is still marked as unsaved")
		else: check(FileAccess.file_exists(CityFileFlow.application_recovery_path()))
		# Another city takes that name: the copy is the city's latest again.
		_new_city(phone, 5000, "Continue Other")
		_later()
		check_ne(phone.host.files.save_city_as("Continue Town"), "")
		check_eq(_offered_funds(phone), 120)
		await _kill(phone)


## Damaged notes cost at most a name: every copy is still offered and opens.
func test_damaged_ledger_still_opens_every_copy() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	check_ne(phone.host.files.save_city_as(NAME), "")
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	_later()
	_play_to(phone, 210)
	check_eq(phone.host.suspend_for_background(), OK)
	await _pump()
	await _kill(phone)
	var good := FileAccess.get_file_as_string(CityFileFlow.AUTOSAVE_LEDGER)
	var odd: Dictionary = JSON.parse_string(good)
	for key: String in odd:
		if odd[key] is Dictionary:
			for inner: String in odd[key]: odd[key][inner] = [7]
	var worse: Dictionary = JSON.parse_string(good)
	worse.recovery.cloud = 7
	worse.recovery.saved = {}
	for file: String in worse.cloud: worse.cloud[file].generation = {"a": 1}
	var names: Dictionary = JSON.parse_string(good)
	names.recovery.cloud.generation = "three"
	names.recovery.cloud.elsewhere = []
	names.recovery.manual = 5
	names.recovery.manual_sha256 = {}
	var copies := CityFileFlow.autosave_files()
	for text: String in ["", "{", good.left(good.length() / 2), "[]", JSON.stringify(odd), JSON.stringify(worse), JSON.stringify(names)]:
		check_eq(SaveFormat._write_replacement(CityFileFlow.AUTOSAVE_LEDGER, text.to_utf8_buffer()), OK)
		phone = _launch("phone")
		await _pump()
		check_eq(_offered_funds(phone), 210)
		check_eq(phone.host.files.autosave_entries().size(), copies.size())
		check(await phone.host.files.load_autosave(copies[0]))
		check_eq(_funds(phone), 200)
		await _kill(phone)


## The named save is renamed in the Files app.
func test_save_renamed_outside_the_game_loses_nothing() -> void:
	for enabled: bool in [true, false]:
		_remove_fixture_files()
		var device_name := "phone-%s" % enabled
		phone = _launch(device_name, enabled)
		await _pump()
		_new_city(phone, 100)
		var named: String = phone.host.files.save_city_as(NAME)
		_later()
		_play_to(phone, 200)
		check_eq(phone.host.autosave(), OK)
		_later()
		_play_to(phone, 210)
		check_eq(phone.host.suspend_for_background(), OK)
		await _pump()
		await _kill(phone)
		var renamed := CityFileFlow.save_path_for("Continue Renamed")
		check_eq(DirAccess.rename_absolute(named, renamed), OK)
		phone = _launch(device_name, enabled)
		await _pump()
		check_eq(_offered_funds(phone), 210)
		await _continue(phone)
		check_eq(_funds(phone), 210)
		_play_to(phone, 220)
		check_eq(phone.host.save_city(), OK)
		await _pump()
		check_eq((SaveFormat.load(renamed).city as City).funds, 100, "the renamed file is left alone")
		check_ne(phone.host.save_path, renamed)
		if enabled: check(220 in _cloud_funds())
		await _kill(phone)


## Memory runs out while a checkpoint is on its way to iCloud.
func test_low_memory_autosave_during_an_upload_goes_on_in_its_city() -> void:
	for lost: bool in [false, true]:
		_remove_fixture_files()
		_fresh_account()
		var device_name := "phone-%s" % lost
		phone = _launch(device_name)
		await _pump()
		_new_city(phone, 100)
		check_ne(phone.host.files.save_city_as(NAME), "")
		await _pump()
		var id: String = phone.host.cloud_saves.slot_id
		var before := _live_records()
		_later()
		_play_to(phone, 150)
		phone.endpoint.hold = "" if lost else "save"
		phone.endpoint.lose_next_save_ack = lost
		_checkpoint(phone)
		await _pump(4)
		check(phone.store.has_inflight())
		_later()
		_play_to(phone, 200)
		root.propagate_notification(NOTIFICATION_OS_MEMORY_WARNING)
		for i in 3: await process_frame
		check_eq((SaveFormat.load(phone.host.files.last_autosave_path()).city as City).funds, 200)
		await _kill(phone)
		phone = _launch(device_name)
		await _pump()
		check_eq(_offered_funds(phone), 200)
		await _continue(phone)
		check_eq(phone.host.cloud_saves.slot_id, id)
		_play_to(phone, 201)
		_checkpoint(phone)
		await _pump()
		check_eq(_live_records(), before)
		check_eq(_cloud_funds(), [201])
		await _kill(phone)
