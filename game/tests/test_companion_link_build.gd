# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Build-side controls for the VR headset link in the real game host: the
## View menu item, the Explore in VR window, the city clock and the explorer
## marker on the minimap.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const PREFS := "user://test_companion_link_build.cfg"
var host: GameHost
var client: CompanionLinkClient
var port := 0
var reasons: Array = []
var received: Array = []


func before_each() -> void:
	root.size = Vector2i(1280, 800)
	host = MAIN.instantiate()
	host.preferences_path = PREFS
	root.add_child(host)
	port = 47800 + randi() % 400
	client = CompanionLinkClient.new()
	root.add_child(client)
	reasons = []
	received = []
	client.disconnected.connect(func(reason: String) -> void: reasons.append(reason))
	client.city_received.connect(func(doc: Dictionary) -> void: received.append(doc))


func after_each() -> void:
	client.leave()
	client.free()
	if host.sim._ctx != null: host.sim._ctx.systems.clear()
	host.sim.systems.clear()
	host.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFS))
	await physics_frame


func _play() -> void:
	var city := flat_city()
	city.building.put(10, 10, 30)
	host.begin_city(city, {}, 4242, CityStats.new())
	host.sim.set_speed(GameClock.Speed.SLOW)
	await process_frame


## Let both ends run frames until `done` holds.
func _frames_until(done: Callable, limit: int = 600) -> bool:
	for _i in limit:
		if done.call(): return true
		await process_frame
		OS.delay_msec(1)
	return bool(done.call())


func _menu_item_disabled(action: StringName) -> bool:
	var entry: Dictionary = host.menu_bar._entries[host.menu_bar._key(action, null)]
	var menu: PopupMenu = entry.menu
	return menu.is_item_disabled(menu.get_item_index(entry.id))


## Open Explore in VR on a test port. Opening the window starts hosting, so
## the link is set up for loopback first.
func _open_panel() -> VrHostPanel:
	var link := host.companion_host()
	link.port = port
	link.bind_address = "127.0.0.1"
	link.beacon_enabled = false
	host._on_menu_action(&"explore_vr", null)
	return host.window_manager.windows.get("vr_host") as VrHostPanel


func test_view_menu_offers_vr_once_a_city_is_founded() -> void:
	check(host.menu_bar.has_action(&"explore_vr"), "View has Explore in VR")
	var entry: Dictionary = host.menu_bar._entries[host.menu_bar._key(&"explore_vr", null)]
	check(entry.menu == host.menu_bar._menus["View"], "in the View menu")
	check(_menu_item_disabled(&"explore_vr"), "greyed out before a city is founded")
	await _play()
	check(not _menu_item_disabled(&"explore_vr"), "available in a founded city")


func test_panel_starts_hosting_and_shows_the_qr_code_first() -> void:
	await _play()
	var panel := _open_panel()
	check(panel != null and panel.visible, "the menu opens the Explore in VR window")
	if panel == null: return
	var link := panel.link
	check(host.window_manager.is_open("vr_host"))
	check(link.is_hosting(), "opening the window starts hosting")
	check(panel.start_button.is_item_disabled(VrHostPanel.START_HOUSE), "no Mayor's House, no house start")
	var body := panel.qr_rect.get_parent()
	check_lt(panel.qr_rect.get_index(), panel.approval_label.get_index(), "the QR code comes before approving here")
	check_lt(panel.approval_label.get_index(), panel.code_label.get_index(), "and the code comes last")
	check(body == panel.code_label.get_parent())
	if link.addresses().is_empty():
		check(not panel.qr_rect.visible, "without a network address there is no QR code")
	else:
		check(panel.qr_rect.visible and panel.qr_rect.texture != null, "the QR code is shown")
		var shown := CompanionLinkCodec.parse_join_uri(panel.shown_uri)
		check(shown.ok, "it carries a join address")
		check_eq(shown.code, link.pairing_code)
		check_eq(shown.port, port)
		check_eq(shown.addresses, link.addresses(), "with every local address")
		check_eq(panel.qr_rect.texture.get_size(), Vector2((QrCodeEncoder.encode(panel.shown_uri).size() + 8) * VrHostPanel.QR_SCALE, (QrCodeEncoder.encode(panel.shown_uri).size() + 8) * VrHostPanel.QR_SCALE))
	check(panel.approval_label.text.contains(link.device_name), "it names this device for the headset's list")
	check(panel.code_label.text.contains(VrHostPanel.spaced_code(link.pairing_code)), "the code is there in small print")
	check(panel.address_label.text.contains("port %d" % port), "with the port")
	check(panel.status_text().begins_with("Waiting"), "and waits for a headset")
	check(not panel.request_box.visible, "no request yet")
	panel.host_button.pressed.emit()
	check(not link.is_hosting(), "Stop Hosting stops")
	check(not panel.qr_rect.visible, "and the QR code goes away")
	check_eq(panel.host_button.text, "Start Hosting")
	panel.close()
	check(not host.window_manager.is_open("vr_host"))


func test_request_shows_in_the_window_with_allow_and_deny() -> void:
	await _play()
	var panel := _open_panel()
	check(panel != null, "the window opens")
	if panel == null: return
	var link := panel.link
	client.device_name = "Quest 2"
	check_eq(client.request_approval("127.0.0.1", port), OK)
	check(await _frames_until(func() -> bool: return panel.request_box.visible), "the request shows in the window")
	check(panel.request_label.text.contains("Quest 2"), "with the headset's name")
	check(not host.notice_dialog.is_open(), "no separate notice while the window is open")
	panel.allow_button.pressed.emit()
	check(await _frames_until(func() -> bool: return not received.is_empty() and link.is_exploring()), "Allow lets the headset in")
	check(not panel.request_box.visible)
	check(not host.sim.is_processing(), "and it explores like any other")


func test_request_asks_with_a_notice_when_the_window_is_closed() -> void:
	await _play()
	var panel := _open_panel()
	check(panel != null, "the window opens")
	if panel == null: return
	var link := panel.link
	panel.close()
	check(link.is_hosting(), "hosting stays on with the window closed")
	client.device_name = "Quest Pro"
	check_eq(client.request_approval("127.0.0.1", port), OK)
	check(await _frames_until(func() -> bool: return host.notice_dialog.is_open()), "a notice asks the Build player")
	check_eq(host.notice_dialog.title_label.text, GameHost.VR_REQUEST_TITLE)
	host.notice_dialog.dismiss(&"allow")
	check(await _frames_until(func() -> bool: return not received.is_empty()), "Allow on the notice lets it in")


func test_unanswered_notice_goes_away() -> void:
	await _play()
	var panel := _open_panel()
	check(panel != null, "the window opens")
	if panel == null: return
	var link := panel.link
	panel.close()
	link.approval_timeout_msec = 400
	var denied := []
	client.approval_denied.connect(func(reason: String) -> void: denied.append(reason))
	check_eq(client.request_approval("127.0.0.1", port), OK)
	check(await _frames_until(func() -> bool: return host.notice_dialog.is_open()))
	check(await _frames_until(func() -> bool: return not denied.is_empty()), "the request times out")
	check(not host.notice_dialog.is_open(), "and its notice closes")
	check_eq(host.notices.pending(), 0)
	check(not link.has_headset())


func test_headset_explores_with_the_city_paused_and_shows_on_the_map() -> void:
	await _play()
	var panel := _open_panel()
	check(panel != null, "the window opens")
	if panel == null: return
	panel.clock_button.select(VrHostPanel.CLOCK_PAUSED)
	panel.clock_button.item_selected.emit(VrHostPanel.CLOCK_PAUSED)
	var link := panel.link
	check(link.is_hosting())
	check_eq(client.join("127.0.0.1", port, link.pairing_code), OK)
	check(await _frames_until(func() -> bool: return not received.is_empty() and link.is_exploring()), "the headset joins and explores")
	check(host._sim_process_holds.has(CompanionLinkHost.HOLD), "the Build city holds its clock")
	check(not host.sim.is_processing())
	check(panel.status_text().contains("exploring"), "the window says the headset explores")
	check_eq(host.mini_map.explore_marker(), {}, "no marker before a position")
	client.send_pose(Vector3(12.5, 1.0, 20.5), 0.0, 0)
	check(await _frames_until(func() -> bool: return not host.mini_map.explore_marker().is_empty()), "the minimap shows the explorer")
	var marker := host.mini_map.explore_marker()
	check(not marker.is_empty() and marker.remote, "as a headset marker")
	panel.clock_button.select(VrHostPanel.CLOCK_RUNNING)
	panel.clock_button.item_selected.emit(VrHostPanel.CLOCK_RUNNING)
	check(link.live_clock, "Keep the city running switches the clock")
	check(not host._sim_process_holds.has(CompanionLinkHost.HOLD), "and releases the city")
	check(host.sim.is_processing())
	panel.clock_button.select(VrHostPanel.CLOCK_PAUSED)
	panel.clock_button.item_selected.emit(VrHostPanel.CLOCK_PAUSED)
	check(not host.sim.is_processing(), "pausing again holds it")
	client.report_explore_left("")
	check(await _frames_until(func() -> bool: return not link.is_exploring()), "the headset goes back to its lobby")
	check(host.sim.is_processing(), "leaving releases the city")
	check(panel.send_button.visible, "the window offers to send it to Explore again")
	panel.send_button.pressed.emit()
	check(link.is_exploring() and not host.sim.is_processing(), "Send to Explore holds the city again")
	client.leave()
	check(await _frames_until(func() -> bool: return not link.has_headset()), "the host notices the headset left")
	check(host.sim.is_processing(), "a disconnected headset releases the city")
	check(host._sim_process_holds.is_empty())


func test_closing_the_city_sends_the_headset_back() -> void:
	await _play()
	var panel := _open_panel()
	check(panel != null, "the window opens")
	if panel == null: return
	var link := panel.link
	check_eq(client.join("127.0.0.1", port, link.pairing_code), OK)
	check(await _frames_until(func() -> bool: return link.is_exploring()))
	await _play()
	check(await _frames_until(func() -> bool: return not reasons.is_empty()), "replacing the city tells the headset")
	check(not link.has_headset())
	check(link.is_hosting(), "hosting stays on for the new city")
	check(host._sim_process_holds.is_empty(), "the old hold is gone")
	check(host.sim.is_processing(), "the new city runs")
	link.stop()
