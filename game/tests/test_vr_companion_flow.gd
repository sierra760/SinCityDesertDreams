# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The VR companion from lobby to Explore and back, driven through Main in
## desktop test mode with a stand-in for the network link.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const FakeClient := preload("res://tests/helpers/fake_companion_link_client.gd")
const PREFS := "user://test_vr_companion_flow.cfg"
const CITY_PATH := "user://test_vr_companion_city.sc2d"
const START := Vector3(20.5, 0, 22.5)

var host: GameHost
var client: FakeClient
var companion: VrCompanion

func before_each() -> void:
	root.size = Vector2i(1280, 800)
	host = MAIN.instantiate()
	host.preferences_path = PREFS
	root.add_child(host)
	client = FakeClient.new()
	companion = host.start_companion(client)
	await process_frame

func after_each() -> void:
	if host.sim._ctx != null: host.sim._ctx.systems.clear()
	host.sim.systems.clear()
	host.free()
	client = null
	companion = null
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	for path: String in [PREFS, CITY_PATH]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await physics_frame

## A founded city with a street, written as the native save the link sends.
func _write_city() -> void:
	var city := flat_city()
	city.name = "Companion Test"
	for x: int in range(14, 34): city.building.put(x, 22, 30)
	var sim := make_simulation(city, 99)
	var snapshot := sim.snapshot()
	sim.free()
	check_eq(SaveFormat.save(CITY_PATH, city, snapshot, SaveFormat.STAGE_PLAY, {}, {}), OK)

func _receive() -> void:
	_write_city()
	client.send_city(CITY_PATH, START)
	await _opened()

## The panel says "Opening…" first; the city opens a few frames later.
func _opened() -> void:
	for frame in 30:
		if companion.state != VrCompanion.State.OPENING: return
		await process_frame

func _explore() -> bool:
	await _receive()
	client.start_requested.emit(false)
	for frame in 6: await process_frame
	await physics_frame
	await physics_frame
	check(host.is_exploring(), "Explore started for the headset")
	return host.is_exploring()

func _saved_files() -> PackedStringArray:
	var found := PackedStringArray()
	for folder: String in [SaveFormat.default_dir(), "user://autosaves", "user://recovery", "user://cloud-saves"]:
		var dir := DirAccess.open(folder)
		if dir == null: continue
		for file: String in dir.get_files(): found.append(folder.path_join(file))
	return found

func test_the_lobby_replaces_the_title_and_the_build_shell() -> void:
	check(host.is_companion_session())
	check(not host.title_screen.visible, "no title screen")
	check(not host.ui_layer.visible, "no Build menus, toolbar or status bar")
	check(companion.lobby.visible, "the desert lobby is shown")
	check(companion.menu.is_visible_in_tree())
	check_eq(host.explore_hud.get_parent(), companion.panel_viewport, "the Explore HUD draws on the world panel")
	check_eq(host.modal_layer.get_parent(), companion.panel_viewport, "notices draw on the world panel")
	check_eq(companion.rig.get_parent(), companion.lobby.world)
	check(companion.rig.head.current)
	check(client.discovering, "the lobby listens for Build devices")
	check(not host.sim.is_processing(), "the city clock is held")
	check_eq(companion.state, VrCompanion.State.LOBBY)

func test_choosing_a_host_and_typing_the_code_joins() -> void:
	client.hosts_changed.emit([{"name":"Studio Mac", "city":"La Presa", "address":"192.168.1.20", "port":47240, "version":"0.7"}])
	check_eq(companion.menu.hosts_list.item_count, 1)
	companion.menu.request_join()
	check_eq(client.calls_named("join"), 0, "nothing chosen yet")
	companion.menu.hosts_list.select(0)
	companion.menu.hosts_list.item_selected.emit(0)
	check_eq(companion.menu.address_edit.text, "192.168.1.20")
	for key: String in ["1","2","3","4","5"]: companion.menu.press_key(key)
	companion.menu.request_join()
	check_eq(client.calls_named("join"), 0, "five digits are not a code")
	check(companion.menu.status_label.text.contains("six-digit"))
	companion.menu.press_key("6")
	companion.menu.press_key("7")
	check_eq(companion.menu.code_edit.text, "123456", "a code has six digits")
	companion.menu.request_join()
	check_eq(client.calls_named("join"), 1)
	check_eq(client.calls[-1], ["join", "192.168.1.20", 47240, "123456"])
	check_eq(companion.state, VrCompanion.State.CONNECTING)
	companion.menu.set_target(&"address")
	for key: String in ["⌫","⌫"]: companion.menu.press_key(key)
	companion.menu.press_key("5")
	check_eq(companion.menu.address_edit.text, "192.168.1.5", "the pad also types addresses")

func test_typed_address_with_a_port() -> void:
	companion.menu.address_edit.text = "10.0.0.7:47999"
	companion.menu.code_edit.text = "000123"
	companion.menu.request_join()
	check_eq(client.calls[-1], ["join", "10.0.0.7", 47999, "000123"])

func test_received_city_opens_paused_with_no_save_path_and_never_ticks() -> void:
	await _receive()
	check(host.in_game)
	check_eq(host.stage, GameHost.Stage.PLAY)
	check_eq(host.sim.city.name, "Companion Test")
	check_eq(host.save_path, "", "no save destination")
	check_eq(host.sim.speed, GameClock.Speed.PAUSED)
	check(client.bound == host.sim, "city changes from the host apply to this simulation")
	check(not host.ui_layer.visible, "the Build shell stays hidden")
	check_eq(host.tool, GameHost.NO_TOOL)
	check_eq(companion.state, VrCompanion.State.READY)
	var days := [0]
	host.sim.day_advanced.connect(func(_y: int, _m: int, _d: int) -> void: days[0] += 1)
	var before := SaveFormat.encode_city(host.sim.city)
	# Even a speed chosen somehow cannot run the city here.
	host.sim.set_speed(GameClock.Speed.FASTEST)
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec()-started < 1500: await process_frame
	check_eq(days[0], 0, "no simulated day passes on the headset")
	check_eq(SaveFormat.encode_city(host.sim.city), before)
	check(not host.sim.is_processing())

func test_every_save_path_is_refused() -> void:
	await _receive()
	var files_before := _saved_files()
	# Another suite may have left an annual backup in a shared test folder;
	# what matters is that nothing here writes one.
	var backups_before := [FileAccess.get_modified_time(CityFileFlow.autosave_path()), FileAccess.get_modified_time(CityFileFlow.application_recovery_path())]
	check_ne(host.save_city(), OK, "Save")
	check_eq(host.files.save_city_as("Copy"), "", "Save As")
	check_eq(host.autosave(), ERR_UNAVAILABLE, "annual backup")
	check_eq(host.suspend_for_background(), ERR_UNAVAILABLE, "background recovery copy")
	check_eq(host.cloud_saves._capture(&"test", true), ERR_UNAVAILABLE, "cloud checkpoint")
	for action: StringName in [&"city_save", &"city_save_as", &"city_share", &"city_new", &"city_load"]:
		host._on_menu_action(action, null)
	host.files.request_city_action(&"new")
	host.files.request_city_action(&"load")
	await process_frame
	check(not host.save_dialog.is_open(), "no save dialog")
	check(not host.new_city_dialog.is_open())
	check(not host.load_dialog.is_open())
	check(not host.notice_dialog.is_open(), "no save prompt either")
	check_eq(_saved_files(), files_before, "nothing written")
	check_eq([FileAccess.get_modified_time(CityFileFlow.autosave_path()), FileAccess.get_modified_time(CityFileFlow.application_recovery_path())], backups_before, "no annual backup or recovery copy written")

func test_start_explores_in_first_person_and_leaving_returns_to_the_lobby() -> void:
	if not await _explore(): return
	var view := host.city_view_3d
	check_eq(companion.state, VrCompanion.State.EXPLORING)
	check_eq(companion.rig.get_parent(), view.world, "the rig moved into the city")
	check(companion.rig.head.current, "the headset view is first person")
	check(view.active)
	check(not companion.lobby.visible)
	check(not companion.menu.visible)
	check(host.explore_hud.visible, "the HUD shows on the panel")
	check_eq(client.entered, 1, "the host hears that Explore started")
	check_eq(companion.rig.panel_mode, &"hud")
	check(VrRenderProfile.is_active(view), "the headset render tier is on while exploring")
	check(view.street_signage != null and view.street_signage.focus_radius == VrRenderProfile.SIGN_RADIUS, "street signs are built only around the explorer")
	check_eq(view.viewport.get_camera_3d(), companion.rig.head, "after the head camera took over the view")
	check_eq(XrSession.crowd_share, 1.0, "desktop test mode keeps the desktop crowds")
	# A standalone headset reports a touch screen; its controllers replace the on-screen sticks.
	host.explore_hud.set_touch_controls_enabled(true)
	check(not host.explore_hud.touch_controls._enabled, "no on-screen sticks or buttons on the headset panel")
	var at: Vector3 = host.exploration.pedestrian.global_position
	check_lt(Vector2(at.x-START.x, at.z-START.z).length(), 3.0, "started near the host's view")
	await physics_frame
	check_gt(client.poses.size(), 0, "the explorer's position goes to the host")
	check_eq(int(client.poses[-1][2]), ExploreActorProfile.Mode.WALK)
	check_lt((client.poses[-1][0] as Vector3).distance_to(host.exploration.pedestrian.global_position), .01)
	check(not host.sim.is_processing())
	var leave: Button
	for button: Button in host.explore_hud.find_children("*", "Button", true, false):
		if button.text == "Leave Explore": leave = button
	check(leave != null, "the HUD's menu leaves Explore")
	if leave == null: return
	leave.pressed.emit()
	await process_frame
	check(not host.is_exploring())
	check_eq(companion.state, VrCompanion.State.READY)
	check_eq(client.left_messages.size(), 1, "the host hears that Explore ended")
	check_eq(companion.rig.get_parent(), companion.lobby.world)
	check(companion.menu.is_visible_in_tree())
	check(not host.ui_layer.visible, "Build stays hidden after leaving")
	check(not host.notice_dialog.is_open())
	check(not host.sim.is_processing(), "leaving Explore never starts the city clock")
	check(not VrRenderProfile.is_active(view), "the render tier is restored in the lobby")
	check_eq(view.street_signage.focus_radius, VrRenderProfile.SIGN_RADIUS, "a headset never builds the whole city's signs")
	client.start_requested.emit(false)
	for frame in 6: await process_frame
	check(host.is_exploring(), "the host can start Explore again")

func test_city_updates_redraw_the_view() -> void:
	if not await _explore(): return
	var view := host.city_view_3d
	var rebuilt := [0]
	view.geometry_rebuilt.connect(func(_revision: int) -> void: rebuilt[0] += 1)
	var changed := [0]
	host.sim.map_changed.connect(func(_rect: Rect2i) -> void: changed[0] += 1)
	for y: int in range(10, 22): host.sim.city.building.put(26, y, 30)
	client.send_update(["building"])
	for frame in 4: await process_frame
	check_eq(changed[0], 1, "handled like any map change")
	check_gt(rebuilt[0], 0, "the new street is drawn")
	check(not view.is_night_mode())
	client.send_update([], [], true)
	check(view.is_night_mode(), "night falls on the headset with the host")
	check_eq(ViewPreferences.read(PREFS).night_mode, false, "this device's own Night Mode setting is untouched")

## A running clock's daily changes (date, treasury, the simulation's maps)
## redraw nothing; a change to what is built redraws its area only.
func test_clock_updates_do_not_redraw_the_map() -> void:
	if not await _explore(): return
	var rects: Array = []
	host.sim.map_changed.connect(func(rect: Rect2i) -> void: rects.append(rect))
	client.send_update(["traffic", "pollution", "land_value"], ["day", "funds"])
	for frame in 4: await process_frame
	check(rects.is_empty(), "a day of the running clock is not a map change")
	client.city_updated.emit({"layers": ["building"], "fields": [], "area": Rect2i(20, 30, 128, 4)})
	for frame in 4: await process_frame
	check_eq(rects, [Rect2i(20, 30, 128, 4)], "a new building redraws its rows only")


func test_received_night_mode_and_applied_street_names() -> void:
	_write_city()
	client.send_city(CITY_PATH, START, false, true)
	await _opened()
	check(host.city_view_3d.is_night_mode(), "a city received at night opens at night")
	var naming := host.sim.city.street_naming.duplicate(true)
	client.send_update([], ["street_naming"])
	check(host.street_topology.is_bound_to(host.sim.city), "the street topology follows applied names")
	check_eq(host.sim.city.street_naming, naming)

func test_disconnect_returns_to_the_lobby_with_the_reason() -> void:
	if not await _explore(): return
	client.disconnected.emit("The Build device closed the city.")
	await process_frame
	check(not host.is_exploring())
	check_eq(companion.state, VrCompanion.State.LOBBY)
	check(companion.menu.status_label.text.contains("closed the city"))
	check_eq(client.left_messages.size(), 0, "a host that is gone is not told")
	check(not VrRenderProfile.is_active(host.city_view_3d), "a lost host also restores the render tier")
	client.start_requested.emit(false)
	for frame in 4: await process_frame
	check(not host.is_exploring(), "no start without a host")

func test_headset_focus_loss_pauses_like_a_modal() -> void:
	if not await _explore(): return
	companion.xr.set_focus(false)
	await physics_frame
	await physics_frame
	check(host.exploration.is_suspended(), "the system menu or a removed headset pauses Explore")
	companion.xr.set_focus(true)
	for frame in 3: await physics_frame
	check(not host.exploration.is_suspended(), "and Explore carries on when the player is back")

func test_casino_tables_wait_for_vr() -> void:
	if not await _explore(): return
	host.exploration.casino_table_requested.emit(&"arcology_plymouth", &"blackjack", {})
	await process_frame
	check(not host.is_casino_open(), "no 2D table the headset could not show")
	check_eq(host.exploration._message, VrCompanion.CASINO_MESSAGE)
	client.casino_refused.emit("The Build device's treasury cannot cover that bet.")
	check_eq(host.exploration._message, "The Build device's treasury cannot cover that bet.")

func test_last_mission_write_survives_return_to_lobby_and_disconnect() -> void:
	if not await _explore(): return
	host.mod_progress.commit("test.pack", 1, "1", {"done": true})
	host.explore_switch.leave()
	check(not client.progress.is_empty() and client.progress.back() == host.mod_progress.snapshot(), "last write reaches the client before the lobby")
	client.start_requested.emit(false)
	for frame in 6: await process_frame
	check(host.is_exploring())
	host.mod_progress.commit("test.pack", 1, "1", {"bonus": true})
	companion.disconnect_from_host("Finished")
	check(not client.progress.is_empty() and client.progress.back() == host.mod_progress.snapshot(), "immediate disconnect keeps the final write")


func test_stop_hosting_stops_missions_before_the_link_says_goodbye() -> void:
	if not await _explore(): return
	host.exploration.active_changed.connect(func(on: bool) -> void:
		if not on: host.mod_progress.commit("ending", 1, "1", {"saved": true}))
	client.host_stopping.emit()
	check(not host.is_exploring())
	check(not client.progress.is_empty() and client.progress.back() == host.mod_progress.snapshot(), "the link can now acknowledge Stop Hosting")
	client.disconnected.emit("The Build device stopped hosting.")
	check_eq(companion.state, VrCompanion.State.LOBBY)


func test_mission_progress_goes_to_the_host() -> void:
	if not await _explore(): return
	check_eq(client.progress.size(), 0)
	check(bool(host.mod_progress.commit("test.pack", 1, "1.0.0", {"deliveries": 1}).ok))
	var started := Time.get_ticks_msec()
	while client.progress.is_empty() and Time.get_ticks_msec()-started < 3000: await physics_frame
	check_eq(client.progress.size(), 1)
	if not client.progress.is_empty(): check_eq(client.progress[0], host.mod_progress.snapshot())

func test_a_bundled_city_opens_as_an_included_city_does() -> void:
	client.send_city("res://assets/cities/Adaven.sc2d")
	await _opened()
	check(host.in_game)
	check_eq(host.sim.city.name, "Adaven")
	check_eq(host.save_path, "")
	check_eq(host.sim.speed, GameClock.Speed.PAUSED)
	check(not host.sim.is_processing())
	check(not host.city_view_3d.active, "the city waits behind the lobby until Explore starts")

func test_desktop_mouse_clicks_the_panel() -> void:
	for frame in 3: await process_frame
	var enter_code := companion.menu.code_button
	var centre := enter_code.get_global_rect().get_center()
	var local := Vector3((centre.x/VrWorldPanel.PIXELS.x-.5)*companion.panel.size.x, (.5-centre.y/VrWorldPanel.PIXELS.y)*companion.panel.size.y, 0)
	var world := companion.panel.mesh.global_transform*local
	var pixel := companion.rig.head.unproject_position(world)
	var window := Vector2(root.size)
	var at := pixel*window/Vector2(companion.lobby.viewport.size)
	for pressed: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = pressed
		click.position = at
		click.global_position = at
		root.push_input(click)
		await process_frame
	check_eq(companion.menu.page, &"code", "the mouse pressed Enter code instead on the panel")
