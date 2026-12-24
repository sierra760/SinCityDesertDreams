# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
## A phone that can be closed or crash at any moment and a second device, both
## on one simulated iCloud account. Shared by the Continue suites.
extends "res://tests/exploration/async_test_case.gd"
const MAIN := preload("res://scenes/main.tscn")
const SharedService := preload("res://tests/helpers/shared_apple_cloud.gd")
const NAME := "Continue Vee"
const START := 100000

var service: RefCounted
var directory: String
var phone: Dictionary = {}
var mac: Dictionary = {}
var now := 1000
var saves_before: Array[String] = []


func before_each() -> void:
	for entry in SaveFormat.list_saves(): saves_before.append(entry.path)
	_remove_fixture_files()
	directory = "user://cloud-continue-tests/" + CloudSaveTypes.uuid()
	service = SharedService.new(directory.path_join("service"))
	now = 1000


func after_each() -> void:
	for item in [phone, mac]:
		if not item.is_empty() and is_instance_valid(item.host): item.host.free()
	phone = {}
	mac = {}
	_remove_fixture_files()
	saves_before.clear()
	await process_frame


func _remove_fixture_files() -> void:
	for path in CityFileFlow.autosave_files(): _remove(path)
	for path in [CityFileFlow.AUTOSAVE_LEDGER, CityFileFlow.application_recovery_path(), CityFileFlow.application_recovery_fallback_path(), CityFileFlow.recovery_destination_path()]: _remove(path)
	for entry in SaveFormat.list_saves():
		if entry.path not in saves_before: _remove(entry.path)


func _remove(path: String) -> void:
	if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Start the game at its title. Local autosaves and the recovery copy are one
## folder per device; only the phone writes them in these tests.
func _launch(device_name: String, enabled: bool = true, online: bool = true, owner: String = "synthetic-account") -> Dictionary:
	var path := directory.path_join(device_name)
	var store := CloudSaveStore.new(path)
	check_eq(store.open_library(""), OK)
	var endpoint = service.endpoint()
	endpoint.online = online
	endpoint.owner = owner
	var coordinator := CloudSaveCoordinator.new(store, endpoint)
	coordinator.jitter = func(): return 0.0
	var host: GameHost = MAIN.instantiate()
	host.preferences_path = path.path_join("preferences.cfg")
	host.cloud_saves = CloudSaveSession.new(host, coordinator, store)
	root.add_child(host)
	host.set_process(false)
	coordinator.set_enabled(enabled)
	return {"host": host, "store": store, "coordinator": coordinator, "endpoint": endpoint}


## The system ends the app without another word.
func _kill(item: Dictionary) -> void:
	item.endpoint.online = false
	service.endpoints.erase(item.endpoint)
	item.host.free()
	await process_frame


func _pump(rounds: int = 24) -> void:
	for i in rounds:
		now += 100
		for item in [phone, mac]:
			if not item.is_empty() and is_instance_valid(item.host): item.coordinator.advance(now)
		service.step()
	await process_frame


## Header times are whole seconds; the next write must be a later one.
func _later() -> void:
	OS.delay_msec(1100)


func _new_city(item: Dictionary, funds: int = START, city_name: String = NAME) -> City:
	var city := flat_city(funds)
	city.name = city_name
	item.host.begin_city(city, {}, 173, null)
	item.host.sim.set_speed(GameClock.Speed.PAUSED)
	item.host.save_path = ""
	item.host.cloud_saves.begin_session()
	return city


func _funds(item: Dictionary) -> int:
	return item.host.sim.city.funds if item.host.in_game else -1


func _play_to(item: Dictionary, funds: int) -> void:
	item.host.sim.city.funds = funds


func _checkpoint(item: Dictionary) -> void:
	check_eq(item.host.cloud_saves.capture(&"test"), OK)


func _continue(item: Dictionary) -> void:
	await item.host.files.continue_city()
	for i in 3: await process_frame


func _row(item: Dictionary, id: String) -> Dictionary:
	for value in item.store.slots():
		if value.slot_id == id: return value
	return {}


func _live_records() -> int:
	var count := 0
	for entry in service.records().values():
		if not entry.remote.tombstone: count += 1
	return count


## Every city content the account's live records hold, by funds.
func _cloud_funds() -> Array:
	var values: Array = []
	for entry in service.records().values():
		if not entry.remote.tombstone: values.append((SaveFormat.load(entry.assets.continuation).city as City).funds)
	values.sort()
	return values


func _offered_funds(item: Dictionary) -> int:
	var offer: Dictionary = item.host.files.continue_offer()
	return (SaveFormat.load(offer.path).city as City).funds if not offer.is_empty() and not String(offer.path).is_empty() else -1


func _listed() -> Array[Dictionary]:
	var none: Array[Dictionary] = []
	return phone.coordinator.library_entries(none)


func _open_on_mac(id: String) -> void:
	mac = _launch("mac")
	await _pump()
	var entry := _row(mac, id)
	check(not entry.is_empty(), "the second device lists the city")
	if not entry.is_empty(): check(mac.host.load_city(entry.path))


func _named_city_closed_in_background(saved: int, closed_at: int) -> String:
	phone = _launch("phone")
	await _pump()
	_new_city(phone, saved)
	check_ne(phone.host.files.save_city_as(NAME), "")
	await _pump()
	_later()
	_play_to(phone, closed_at)
	check_eq(phone.host.suspend_for_background(), OK)
	await _pump()
	var id: String = phone.host.cloud_saves.slot_id
	await _kill(phone)
	return id
