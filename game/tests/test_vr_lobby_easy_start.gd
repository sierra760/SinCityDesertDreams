# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Getting into a city from the VR lobby: scan the Build device's QR code
## (camera headsets), choose the device and have it allowed there, join the
## device from last time again, or type the code; and a clear "Opening…"
## while a received city loads. Stand-ins replace the headset camera, the QR
## reader and the network link.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const FakeClient := preload("res://tests/helpers/fake_companion_link_client.gd")
const FakeCamera := preload("res://tests/helpers/fake_headset_camera.gd")
const FakeReader := preload("res://tests/helpers/fake_qr_reader.gd")
const FakeJoinUri := preload("res://tests/helpers/fake_join_uri.gd")
const PREFS := "user://test_vr_lobby_easy_start.cfg"
const CITY_PATH := "user://test_vr_lobby_easy_start_city.sc2d"
const URI := "scdd-vr://join?a=10.0.0.9,192.168.4.48&p=47240&c=377003&v=0.7&n=Studio%20Mac"
const STUDIO := {"name":"Studio Mac", "city":"Valle del Mar", "address":"192.168.4.48", "port":47240, "version":"0.7", "busy":false, "approval":true}

var host: GameHost
var client: FakeClient
var camera: FakeCamera
var reader: FakeReader
var companion: VrCompanion


func before_each() -> void:
	root.size = Vector2i(1280, 800)
	for path: String in [PREFS, CITY_PATH]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func after_each() -> void:
	if is_instance_valid(host):
		if host.sim._ctx != null: host.sim._ctx.systems.clear()
		host.sim.systems.clear()
		host.free()
	host = null
	companion = null
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	for path: String in [PREFS, CITY_PATH]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await physics_frame


## Start the companion. `with_camera` false is a headset without camera access.
func _start(with_camera: bool = true, arguments: PackedStringArray = PackedStringArray()) -> void:
	host = MAIN.instantiate()
	host.preferences_path = PREFS
	root.add_child(host)
	client = FakeClient.new()
	camera = FakeCamera.new()
	reader = FakeReader.new()
	var options := {"camera": camera if with_camera else null, "camera_supported": with_camera, "reader": reader,
		"parse_uri": func(text: String) -> Dictionary: return FakeJoinUri.parse(text), "launch_arguments": arguments}
	companion = host.start_companion(client, options)
	if not with_camera: camera.free()
	await process_frame


func _frames(seconds: float) -> void:
	var until := Time.get_ticks_msec()+int(seconds*1000.0)
	while Time.get_ticks_msec() < until:
		if is_instance_valid(camera): camera.send_frame()
		await process_frame


func test_lobby_uses_the_shared_measurement_preference() -> void:
	check_eq(ViewPreferences.write({"measurement_system": "metric"}, PREFS), OK)
	await _start(false)
	var picker := companion.menu.find_child("LobbyMeasurementSystem", true, false) as OptionButton
	check_eq(picker.get_item_text(picker.selected), "Metric")
	check_eq(picker.get_item_text(MeasurementUnits.SYSTEMS.find("imperial")), "Imperial (United States)")
	var index := MeasurementUnits.SYSTEMS.find("kokintz")
	check_eq(picker.get_item_text(index), "Kokintz (Molossia)")
	picker.select(index)
	picker.item_selected.emit(index)
	check_eq(ViewPreferences.read(PREFS).measurement_system, "kokintz")
	check_eq(host.explore_hud._speed_label.text, "Speed: 0.0 IN/h")
	check_eq(VrPreferences.read(PREFS).vr_refresh_rate, 72)


func test_a_camera_headset_explains_then_scans() -> void:
	await _start()
	var menu := companion.menu
	check_eq(menu.page, &"start")
	check(menu.scan_box.visible, "camera headsets start with the QR code")
	check(menu.camera_note.visible and menu.camera_note.text.contains("only to read the QR code"), "one line says what the camera is for")
	check_eq(camera.starts, 0, "the camera waits until the player agrees")
	check(menu.hosts_list.is_visible_in_tree(), "the list of Build devices is beside it")
	menu.scan_button.pressed.emit()
	check_eq(camera.starts, 1)
	check(menu.preview.visible, "a live camera preview")
	camera.permission_result.emit(true)
	check_eq(VrPreferences.read(PREFS).vr_camera_allowed, true, "remembered, so next time it scans at once")
	await _frames(1.2)
	check(menu.preview.texture != null, "the frames are shown")
	var reads := reader.call_count()
	check_between(reads, 3, 9, "about four or five reads a second, not every frame")


func test_scanning_the_build_device_joins_at_once_and_remembers_it() -> void:
	await _start()
	companion.menu.scan_button.pressed.emit()
	reader.answers = PackedStringArray(["https://example.invalid/something-else"])
	await _frames(.6)
	check_eq(client.calls_named("join_any"), 0)
	check(companion.menu.status_label.text.contains("not from a Build device"), "another QR code says so and scanning goes on")
	check(camera.running)
	reader.answers = PackedStringArray([URI])
	await _frames(.6)
	check_eq(client.calls_named("join_any"), 1, "a valid code joins at once")
	var call: Array = client.calls[client.calls.size()-1]
	check_eq(call[0], "join_any")
	check_eq(Array(call[1]), ["10.0.0.9", "192.168.4.48"], "every address the Build device has, in its order")
	check_eq(call[2], 47240)
	check_eq(call[3], "377003")
	check(not camera.running, "the camera stops")
	check_eq(companion.state, VrCompanion.State.CONNECTING)
	check(companion.menu.big_label.text.contains("Joining Studio Mac"))
	client.joined.emit()
	var stored := VrPreferences.read(PREFS)
	check_eq(stored.vr_last_host_name, "Studio Mac")
	check_eq(stored.vr_last_host_address, "10.0.0.9,192.168.4.48")
	check_eq(stored.vr_last_host_port, 47240)
	check(not FileAccess.get_file_as_string(PREFS).contains("377003"), "the code is never remembered")


func test_a_refused_camera_leaves_the_list_and_the_code() -> void:
	await _start()
	companion.menu.scan_button.pressed.emit()
	camera.permission_result.emit(false)
	check(not camera.running)
	check(companion.menu.scan_button.visible and companion.menu.scan_button.text == "Try the camera again")
	check(companion.menu.status_label.text.contains("not allowed"))
	check_eq(VrPreferences.read(PREFS).vr_camera_allowed, false)
	client.hosts_changed.emit([STUDIO])
	check_eq(companion.menu.hosts_list.item_count, 1, "the Build devices are still offered")


func test_an_unticked_headset_cameras_box_says_which_to_tick() -> void:
	await _start()
	camera.denial = "Scanning needs \"Headset cameras\". Tick it when the headset asks."
	companion.menu.scan_button.pressed.emit()
	camera.permission_result.emit(false)
	check(companion.menu.status_label.text.contains("Headset cameras"), "the camera's own explanation is shown")
	check_eq(companion.menu.scan_button.text, "Try the camera again")


func test_a_camera_that_never_shows_a_picture_returns_to_the_list() -> void:
	await _start()
	companion.menu.scan_button.pressed.emit()
	camera.permission_result.emit(true)
	camera.failed.emit("This headset does not share its cameras with apps. Join by choosing your Build device instead.")
	check(not camera.running, "the camera is stopped")
	check(companion.menu.status_label.text.contains("does not share its cameras"), "the reason is shown, not an endless scan")
	check(companion.menu.hosts_list.is_visible_in_tree(), "the list of Build devices is still there")


func test_without_a_camera_choose_the_device_and_allow_it_there() -> void:
	await _start(false)
	var menu := companion.menu
	check(not menu.scan_box.visible, "no camera: the lobby opens on the list")
	client.hosts_changed.emit([STUDIO])
	check(menu.status_label.text.contains("allow this headset"))
	menu.hosts_list.select(0)
	menu.hosts_list.item_selected.emit(0)
	check_eq(client.calls[client.calls.size()-1], ["request_approval", "192.168.4.48", 47240])
	check_eq(companion.state, VrCompanion.State.APPROVAL)
	check_eq(menu.page, &"approval")
	check_eq(menu.approval_label.text, "Allow Test headset on Studio Mac")
	client.approval_pending.emit()
	check(menu.status_label.text.contains("Choose Allow there"))
	client.approval_denied.emit("The Build player chose not to allow this headset.")
	check_eq(companion.state, VrCompanion.State.LOBBY)
	check_eq(menu.page, &"start")
	check(menu.status_label.text.contains("chose not to allow"), "the reason is shown")
	menu.hosts_list.item_selected.emit(0)
	menu.cancel_button.pressed.emit()
	check_eq(client.calls[client.calls.size()-1], ["leave"], "Cancel stops asking")
	check_eq(companion.state, VrCompanion.State.LOBBY)
	menu.hosts_list.item_selected.emit(0)
	client.joined.emit()
	check_eq(VrPreferences.read(PREFS).vr_last_host_address, "192.168.4.48", "an allowed device is remembered too")


func test_join_the_device_from_last_time_again() -> void:
	VrPreferences.write({"vr_last_host_name":"Studio Mac", "vr_last_host_address":"10.0.0.9,192.168.4.48", "vr_last_host_port":47250}, PREFS)
	await _start(false)
	var menu := companion.menu
	check(menu.rejoin_button.visible)
	check_eq(menu.rejoin_button.text, "Join Studio Mac again")
	menu.rejoin_button.pressed.emit()
	check_eq(client.calls[client.calls.size()-1], ["request_approval", "10.0.0.9", 47250], "the remembered address, still allowed on the device")
	menu.cancel_button.pressed.emit()
	var moved := STUDIO.duplicate()
	moved.address = "192.168.4.77"
	client.hosts_changed.emit([moved])
	menu.rejoin_button.pressed.emit()
	check_eq(client.calls[client.calls.size()-1], ["request_approval", "192.168.4.77", 47240], "a device heard under that name gives its new address")


func test_enter_code_instead() -> void:
	await _start()
	var menu := companion.menu
	menu.code_button.pressed.emit()
	check_eq(menu.page, &"code")
	check(menu.code_edit.is_visible_in_tree() and menu.address_edit.is_visible_in_tree())
	menu.address_edit.text = "192.168.4.48"
	for key: String in ["3","7","7","0","0","3"]: menu.press_key(key)
	menu.join_button.pressed.emit()
	check_eq(client.calls[client.calls.size()-1], ["join", "192.168.4.48", 47240, "377003"])
	check(menu.big_label.text.contains("Joining"))
	client.disconnected.emit("That pairing code is not right.")
	check_eq(menu.page, &"start", "a refused code goes back to the start")
	menu.code_button.pressed.emit()
	menu.back_button.pressed.emit()
	check_eq(menu.page, &"start")


func test_the_scan_starts_at_once_once_the_camera_was_allowed() -> void:
	VrPreferences.write({"vr_camera_allowed": true}, PREFS)
	await _start()
	check_eq(camera.starts, 1, "straight into scanning")
	check(companion.menu.preview.visible)


func test_launch_arguments_still_join_directly() -> void:
	VrPreferences.write({"vr_camera_allowed": true}, PREFS)
	await _start(true, PackedStringArray(["--vr-companion", "--vr-join=10.0.0.7:47999", "--vr-code=000123"]))
	check_eq(client.calls_named("join"), 1)
	check_eq(client.calls[client.calls.size()-1], ["join", "10.0.0.7", 47999, "000123"])
	check(not client.discovering, "no discovery needed")
	check_eq(camera.starts, 0, "no scanning either")


func test_opening_a_city_says_so_and_a_start_waits_for_it() -> void:
	await _start(false)
	var city := flat_city()
	city.name = "Valle Test"
	for x: int in range(14, 34): city.building.put(x, 22, 30)
	var sim := make_simulation(city, 7)
	var snapshot := sim.snapshot()
	sim.free()
	check_eq(SaveFormat.save(CITY_PATH, city, snapshot, SaveFormat.STAGE_PLAY, {}, {}), OK)
	client.send_city(CITY_PATH, Vector3(20.5, 0, 22.5))
	# The link sends the start right behind the city, in the same moment.
	client.start_requested.emit(false)
	check_eq(companion.state, VrCompanion.State.OPENING)
	check_eq(companion.menu.big_label.text, "Opening Valle Test…", "the panel says what is happening while it loads")
	check(not host.in_game or host.sim.city == null or host.sim.city.name != "Valle Test", "the city opens only after that is shown")
	var started := Time.get_ticks_msec()
	while not host.is_exploring() and Time.get_ticks_msec()-started < 20000: await process_frame
	check(host.is_exploring(), "the start that arrived meanwhile runs once the city is open")
	check_eq(host.sim.city.name, "Valle Test")


func test_a_link_lost_while_opening_cancels_the_opening() -> void:
	await _start(false)
	var city := flat_city()
	city.name = "Never Opened"
	check_eq(SaveFormat.save(CITY_PATH, city, {}, SaveFormat.STAGE_PLAY, {}, {}), OK)
	client.send_city(CITY_PATH)
	client.disconnected.emit("The headset lost the connection.")
	for frame in 8: await process_frame
	check_eq(companion.state, VrCompanion.State.LOBBY)
	check(not host.in_game, "the city is not opened after the link is gone")
	check(companion.menu.status_label.text.contains("lost the connection"))
