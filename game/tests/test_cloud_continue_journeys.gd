# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
## The title's Continue with iCloud saves on, when a second device plays the
## same city or the account answers late.
extends "res://tests/helpers/cloud_devices_case.gd"


func test_continue_opens_the_newer_play_from_another_device() -> void:
	var id := await _named_city_closed_in_background(100, 300)
	await _open_on_mac(id)
	check_eq(_funds(mac), 300)
	_later()
	_play_to(mac, 900)
	_checkpoint(mac)
	await _pump()
	phone = _launch("phone")
	await _pump()
	check(phone.host.title_screen.continue_button.visible)
	check_eq(phone.host.title_screen.continue_button.text, "Continue " + NAME)
	check_eq(_offered_funds(phone), 900, "older work is never offered as the latest")
	await _continue(phone)
	check_eq(_funds(phone), 900)
	check_eq(phone.host.cloud_saves.slot_id, id)
	_play_to(phone, 901)
	_checkpoint(phone)
	await _pump()
	check_eq(_live_records(), 1, "one city stays one city")
	check_eq(_cloud_funds(), [901])
	check_eq(phone.host.save_path.get_file(), NAME + ".sc2d", "it keeps its name")


func test_title_offer_follows_the_sync_that_finishes_while_it_is_shown() -> void:
	var id := await _named_city_closed_in_background(100, 300)
	await _open_on_mac(id)
	_later()
	_play_to(mac, 900)
	mac.host.sim.city.name = "Continue Vee Two"
	_checkpoint(mac)
	await _pump()
	phone = _launch("phone", true, false)
	await _pump()
	check_eq(phone.host.title_screen.continue_button.text, "Continue " + NAME)
	phone.endpoint.online = true
	await _pump()
	check_eq(phone.host.title_screen.continue_button.text, "Continue Continue Vee Two")


## Both play at once: the phone's work moves to a branch of its own, and a
## crash after that goes on in the branch.
func test_crash_after_a_branch_goes_on_in_the_branch() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	check_ne(phone.host.files.save_city_as(NAME), "")
	await _pump()
	var id: String = phone.host.cloud_saves.slot_id
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	await _open_on_mac(id)
	_play_to(mac, 900)
	_checkpoint(mac)
	await _pump()
	_later()
	_play_to(phone, 210)
	phone.coordinator.refresh(&"foreground")
	await _pump()
	var branch: String = phone.host.cloud_saves.slot_id
	check_ne(branch, id)
	await _kill(phone)
	phone = _launch("phone")
	await _pump()
	check_eq(_offered_funds(phone), 210, "the branch's checkpoint, not the older autosave")
	await _continue(phone)
	check_eq(phone.host.cloud_saves.slot_id, branch)
	_later()
	_play_to(phone, 220)
	check_eq(phone.host.autosave(), OK)
	await _kill(phone)
	phone = _launch("phone")
	await _pump()
	await _continue(phone)
	check_eq(_funds(phone), 220)
	check_eq(phone.host.cloud_saves.slot_id, branch)
	_play_to(phone, 221)
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [221, 900])


## A slow connection: the newer version is known but still on its way.
func test_continue_waits_for_a_newer_version_that_is_still_downloading() -> void:
	var id := await _named_city_closed_in_background(100, 300)
	await _open_on_mac(id)
	_later()
	_play_to(mac, 900)
	_checkpoint(mac)
	await _pump()
	phone = _launch("phone")
	phone.endpoint.hold = "download"
	await _pump()
	await _continue(phone)
	check(not phone.host.in_game, "the older copy is not opened as the latest")
	check(phone.host.load_dialog.is_open(), "Load City shows the city on its way")
	phone.endpoint.hold = ""
	await _pump()
	for i in 4: await process_frame
	while phone.host.loading_screen.visible: await process_frame
	for i in 4: await process_frame
	check_eq(_funds(phone), 900)
	check_eq(phone.host.cloud_saves.slot_id, id)


func test_continue_rejoins_its_slot_when_nobody_else_played() -> void:
	var id := await _named_city_closed_in_background(100, 300)
	phone = _launch("phone")
	await _pump()
	check_eq(_offered_funds(phone), 300)
	await _continue(phone)
	check_eq(_funds(phone), 300)
	check_eq(phone.host.cloud_saves.slot_id, id)
	check_eq(phone.host.save_path.get_file(), NAME + ".sc2d")
	_play_to(phone, 301)
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [301])


func test_two_devices_offline_keep_both_cities_and_offer_the_later_one() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	check_ne(phone.host.files.save_city_as(NAME), "")
	await _pump()
	var id: String = phone.host.cloud_saves.slot_id
	await _open_on_mac(id)
	phone.endpoint.online = false
	_later()
	_play_to(phone, 300)
	check_eq(phone.host.suspend_for_background(), OK)
	await _pump()
	await _kill(phone)
	_later()
	_play_to(mac, 900)
	_checkpoint(mac)
	await _pump()
	phone = _launch("phone")
	await _pump()
	check_eq(_cloud_funds(), [300, 900], "both versions are kept")
	check_eq(_offered_funds(phone), 900)
	await _continue(phone)
	check_eq(_funds(phone), 900)
	# The phone's own version is still there to choose, without a third copy.
	check(phone.host.load_city(CityFileFlow.application_recovery_path()))
	check_eq(_funds(phone), 300)
	_play_to(phone, 302)
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [302, 900])


func test_continue_before_the_other_device_is_known_keeps_both() -> void:
	var id := await _named_city_closed_in_background(100, 300)
	await _open_on_mac(id)
	_later()
	_play_to(mac, 900)
	_checkpoint(mac)
	await _pump()
	phone = _launch("phone", true, false)
	await _continue(phone)
	check_eq(_funds(phone), 300)
	_play_to(phone, 310)
	phone.endpoint.online = true
	await _pump()
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [310, 900])


## An autosave of a city another device has gone on with opens as a city of its
## own, and Save asks before it touches the named file they shared.
func test_autosave_left_behind_by_another_device_stays_apart() -> void:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, 100)
	var named: String = phone.host.files.save_city_as(NAME)
	await _pump()
	var id: String = phone.host.cloud_saves.slot_id
	_later()
	_play_to(phone, 200)
	check_eq(phone.host.autosave(), OK)
	var autosave: String = phone.host.files.last_autosave_path()
	await _kill(phone)
	await _open_on_mac(id)
	_later()
	_play_to(mac, 900)
	_checkpoint(mac)
	await _pump()
	phone = _launch("phone")
	await _pump()
	check_eq(_offered_funds(phone), 900)
	check(phone.host.load_city(autosave))
	check_eq(_funds(phone), 200)
	check_ne(phone.host.cloud_saves.slot_id, id)
	check_eq(phone.host.save_path, "", "Save asks for a name")
	check_eq(phone.host.save_city(), ERR_ALREADY_EXISTS)
	check_eq((SaveFormat.load(named).city as City).funds, 100)
	_play_to(phone, 201)
	_checkpoint(phone)
	await _pump()
	check_eq(_cloud_funds(), [201, 900])
