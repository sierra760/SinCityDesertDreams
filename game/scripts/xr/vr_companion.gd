# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The VR Explore companion: the game run on a headset to explore a city
## that someone else is building. It shows a lobby, joins a Build device,
## opens the city it receives and explores it in first person.
##
## The companion never runs the city's simulation (a permanent hold stops
## its clock) and never writes a city save: the Build device owns the city,
## its money and its file. The Build interface stays hidden; everything the
## player reads appears on a panel in the world.
class_name VrCompanion
extends Node

signal state_changed(state: int)

## APPROVAL waits for the Build player to allow this headset; OPENING
## loads a received city (which can take seconds on a standalone headset).
enum State { LOBBY, CONNECTING, WAITING, READY, EXPLORING, APPROVAL, OPENING }

## Held for the companion's whole life, so no simulated day ever passes here.
const HOLD := &"vr_companion"
const CLIENT_SCRIPT := "res://scripts/link/companion_link_client.gd"
const CAMERA_SCRIPT := "res://scripts/xr/headset_camera.gd"
const READER_SCRIPT := "res://scripts/link/qr_code_reader.gd"
## How often a camera frame is searched for a QR code (about 4.5 a second).
const DECODE_INTERVAL_MSEC := 220
const RENDER_PROFILE_SCRIPT := "res://scripts/xr/vr_render_profile.gd"
const CASINO_MESSAGE := "Casino tables are coming to VR soon. Enjoy the floor for now!"
## Launch shortcuts (PC VR desktop shortcuts, automation): join this Build
## device with this pairing code as soon as the lobby opens.
const ARG_JOIN := "--vr-join="
const ARG_CODE := "--vr-code="
## Automation: append one JSON line per companion event (state, city hash,
## Explore, disconnect) to this file, and quit once the link ends.
const ARG_REPORT := "--vr-report="
const ARG_EXIT_AFTER_DISCONNECT := "--vr-exit-after-disconnect"

var host: GameHost
## The link to the Build device (a CompanionLinkClient, or a stand-in in tests).
var client: Node
var xr: XrSession
var rig: VrPlayerRig
var panel: VrWorldPanel
var panel_viewport: SubViewport
var lobby: VrLobbyStage
var menu: VrLobbyMenu
var settings: Dictionary = {}
var state := State.LOBBY
## Where "current view" starts, as sent by the Build device.
var start_center := Vector3.INF
var _render_profile: GDScript
var _profile_applied := false
var _last_progress: Dictionary = {}
var _progress_queued := false
var _starting := false
## The command line read at start; tests may replace it before start().
var launch_arguments: PackedStringArray = OS.get_cmdline_user_args()
var _report_file: FileAccess
var _exit_after_disconnect := false
## The headset camera (a HeadsetCamera, or a stand-in in tests); null when
## this headset has no camera the game may use.
var camera: Node
var camera_supported := false
## Finds QR codes in camera frames: decode(image) -> PackedStringArray.
var reader: Object
## Reads a join URI: text -> {ok, addresses, port, code, version, name}.
var parse_uri: Callable
var _scanning := false
var _camera_denied := false
var _preview_texture: ImageTexture
var _decode_task := -1
var _decode_image: Image
var _decode_result := PackedStringArray()
var _last_decode_msec := -DECODE_INTERVAL_MSEC
## The Build device being joined: {name, addresses, port}. Remembered once joined.
var _pending_host: Dictionary = {}
var _open_token := 0
## A start that arrived while the city was still opening (-1 none, 0/1 at_house).
var _pending_start := -1


func _init(game: GameHost) -> void:
	name = "VrCompanion"
	host = game


## Take over the game for the companion. `link` defaults to the real
## CompanionLinkClient when it is part of the build. `options` may supply
## "camera" (with "camera_supported"), "reader" and "parse_uri" in place of
## the headset camera, the QR reader and the join URI reader, and
## "launch_arguments" in place of the command line (tests).
func start(link: Node = null, options: Dictionary = {}) -> void:
	if options.has("launch_arguments"): launch_arguments = PackedStringArray(options.launch_arguments)
	xr = XrSession.new()
	xr.name = "XrSession"
	add_child(xr)
	xr.start()
	if xr.xr_active: XrSession.crowd_share = XrSession.HEADSET_CROWD_SHARE
	settings = VrPreferences.read(host.preferences_path)
	xr.set_refresh_rate(float(settings.vr_refresh_rate))
	if ResourceLoader.exists(RENDER_PROFILE_SCRIPT): _render_profile = load(RENDER_PROFILE_SCRIPT) as GDScript
	_hide_build()
	_build_panel()
	_build_rig()
	lobby = VrLobbyStage.new()
	add_child(lobby)
	_bind_exploration()
	client = link if link != null else _make_client()
	if client != null:
		if client.get_parent() == null: add_child(client)
		_connect_client()
	_open_report()
	_bind_scanning(options)
	_show_lobby("Looking for a Build device on this network…")
	var join_at := XrSession.user_arg(ARG_JOIN, "", launch_arguments)
	if client == null: menu.set_status("This build cannot connect to a Build device.")
	elif join_at.is_empty():
		client.call("start_discovery")
		# Once the camera was allowed, the lobby opens straight into scanning.
		if camera_supported and bool(settings.vr_camera_allowed): start_scan()
	else:
		menu.address_edit.text = join_at
		menu.code_edit.text = XrSession.user_arg(ARG_CODE, "", launch_arguments)
		menu.request_join()


## Find the headset camera, the QR reader and the join URI reader, unless
## `options` supplies stand-ins. Each is optional: without one the lobby
## offers the list of Build devices and the number pad.
func _bind_scanning(options: Dictionary) -> void:
	if options.has("camera"):
		camera = options.camera
		camera_supported = bool(options.get("camera_supported", camera != null))
	elif ResourceLoader.exists(CAMERA_SCRIPT):
		var camera_script := load(CAMERA_SCRIPT) as GDScript
		camera_supported = camera_script != null and bool(camera_script.call("supported"))
		if camera_supported: camera = camera_script.new() as Node
	if camera != null:
		if camera.get_parent() == null: add_child(camera)
		camera.connect("frame", _on_camera_frame)
		camera.connect("permission_result", _on_camera_permission)
		if camera.has_signal("failed"): camera.connect("failed", _on_camera_failed)
	else:
		camera_supported = false
	if options.has("reader"): reader = options.reader
	elif ResourceLoader.exists(READER_SCRIPT):
		var reader_script := load(READER_SCRIPT) as GDScript
		if reader_script != null and bool(reader_script.call("available")): reader = reader_script
	if options.has("parse_uri"): parse_uri = options.parse_uri
	else:
		for method: Dictionary in (CompanionLinkCodec as GDScript).get_script_method_list():
			if method.name == "parse_join_uri": parse_uri = Callable(CompanionLinkCodec, "parse_join_uri")
	# Scanning needs all three; a camera alone cannot join anything.
	if reader == null or not parse_uri.is_valid(): camera_supported = false


## The automation report: one JSON object per line, flushed as written.
func _open_report() -> void:
	_exit_after_disconnect = launch_arguments.has(ARG_EXIT_AFTER_DISCONNECT)
	var path := XrSession.user_arg(ARG_REPORT, "", launch_arguments)
	if path.is_empty(): return
	_report_file = FileAccess.open(path, FileAccess.WRITE)


func _report(event: String, data: Dictionary = {}) -> void:
	if _report_file == null: return
	var line := data.duplicate()
	line["event"] = event
	line["state"] = state
	_report_file.store_line(JSON.stringify(line))
	_report_file.flush()


func _report_city() -> void:
	if _report_file == null or host.sim.city == null: return
	var seq: Variant = client.get("delta_seq") if client != null else 0
	_report("city", {"name": host.sim.city.name, "hash": city_hash(host.sim.city), "seq": int(seq) if seq != null else 0,
		"day": host.sim.city.day, "funds": host.sim.city.funds})


## A fingerprint of everything a city save holds, to compare two devices' copies.
static func city_hash(city: City) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(var_to_bytes(SaveFormat.encode_city(city)))
	return context.finish().hex_encode()


func _make_client() -> Node:
	if not ResourceLoader.exists(CLIENT_SCRIPT): return null
	var script := load(CLIENT_SCRIPT) as GDScript
	return script.new() as Node if script != null else null


## The Build shell is not shown and nothing in it can change the city.
func _hide_build() -> void:
	host.acquire_sim_process_hold(HOLD)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	host.title_screen.close()
	host.ui_layer.visible = false
	host.mini_map.visible = false
	host.select_tool(GameHost.NO_TOOL)
	# Map clicks and the aerial camera keys would build or move the Build view.
	host.presentation.set_process_input(false)
	host.presentation.set_process_unhandled_input(false)
	host.city_view_3d.set_process_unhandled_input(false)
	host.city_view_3d.set_active(false)
	# Nothing here picks tiles, so the city is built without pick bodies.
	host.city_view_3d.pick_bodies = false
	host.explore_switch.show_exit_notice = false


## Menus, the Explore HUD and notices draw into one SubViewport shown on a
## world panel. The viewport stays a child of this node, so moving the panel
## between the lobby and the city never re-enters those controls.
func _build_panel() -> void:
	panel_viewport = SubViewport.new()
	panel_viewport.name = "VrPanelViewport"
	add_child(panel_viewport)
	panel = VrWorldPanel.new(panel_viewport)
	menu = VrLobbyMenu.new()
	panel_viewport.add_child(menu)
	menu.show_settings(settings)
	menu.join_requested.connect(join)
	menu.approval_requested.connect(request_approval)
	menu.rejoin_requested.connect(rejoin)
	menu.scan_requested.connect(start_scan)
	menu.cancel_requested.connect(cancel_join)
	menu.disconnect_requested.connect(func() -> void: disconnect_from_host("You disconnected from the Build device."))
	menu.quit_requested.connect(quit)
	menu.settings_changed.connect(apply_settings)
	menu.measurement_system_changed.connect(func(system: String) -> void:
		host.set_option(&"measurement_system", system))
	for layer: Node in [host.explore_hud, host.modal_layer]:
		layer.reparent(panel_viewport, false)
	host.explore_hud.bind_layout(null)
	host.explore_hud.set_companion(true)


func _build_rig() -> void:
	rig = VrPlayerRig.new()
	rig.xr_active = xr.xr_active
	rig.configure(settings)
	rig.panel = panel
	rig.add_child(panel)
	rig.menu_requested.connect(func() -> void: host.exploration.pause.call_deferred())
	rig.resume_requested.connect(func() -> void: host.exploration.resume.call_deferred())


func _bind_exploration() -> void:
	var exploration := host.exploration
	exploration.vr_rig = rig
	exploration.input_blocked = explore_input_blocked
	exploration.active_changed.connect(_on_explore_active)
	host.explore_switch.left.connect(_on_explore_left)
	# Coalesce mission callbacks in one frame. Leaving also flushes synchronously.
	host.mod_progress.changed.connect(_queue_progress)
	host.explore_hud.recenter_requested.connect(func() -> void: rig.recenter(host.exploration))
	xr.focus_changed.connect(_on_focus_changed)
	# Headset focus replaces window focus for pausing Explore.
	if xr.xr_active and host.get_window().focus_exited.is_connected(exploration.suspend):
		host.get_window().focus_exited.disconnect(exploration.suspend)
	xr.stopping.connect(func() -> void: quit())


func _connect_client() -> void:
	client.connect("hosts_changed", _on_hosts_changed)
	client.connect("joined", _on_joined)
	client.connect("city_received", _on_city_received)
	client.connect("city_updated", _on_city_updated)
	client.connect("start_requested", _on_start_requested)
	client.connect("pause_changed", _on_pause_changed)
	client.connect("disconnected", _on_disconnected)
	client.connect("host_stopping", _finish_link_progress)
	if client.has_signal("approval_pending"): client.connect("approval_pending", _on_approval_pending)
	if client.has_signal("approval_denied"): client.connect("approval_denied", _on_approval_denied)
	if client.has_signal("casino_refused"): client.connect("casino_refused", _on_casino_refused)


## Explore pauses, as it does for a modal, while the headset is not focused
## (the system menu is open or the headset was taken off). With a headset the
## desktop window's own focus does not matter: on PC VR it is often behind
## another window while the player is in the headset.
func explore_input_blocked() -> bool:
	if xr != null and xr.xr_active: return host.is_input_blocked() or not xr.has_focus()
	return host.is_explore_input_blocked() or (xr != null and not xr.has_focus())


func _modal_or_unfocused() -> bool:
	return host.is_input_blocked() or (xr != null and not xr.has_focus())


func _set_state(next: int) -> void:
	if state == next: return
	state = next
	state_changed.emit(state)


# ── Lobby ────────────────────────────────────────────────────────────────

func _show_lobby(message: String) -> void:
	if is_instance_valid(lobby):
		lobby.show_stage(true)
		# With a headset the lobby is drawn only into it, not copied to the window.
		lobby.display.visible = not xr.xr_active
		if rig.get_parent() != lobby.world:
			if rig.get_parent() == null: lobby.world.add_child(rig)
			else: rig.reparent(lobby.world, false)
	# Standing on the sand; without a headset the eye is put at walking height.
	rig.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 0.0 if xr.xr_active else VrPlayerRig.EYE_HEIGHT, 0))
	rig.reset_view()
	rig.panel_mode = &"menu"
	rig.head.make_current()
	xr.attach(lobby.viewport)
	host.city_view_3d.set_active(false)
	host.mini_map.visible = false
	host.ui_layer.visible = false
	menu.show()
	panel.set_shown(true)
	menu.set_status(message)
	menu.set_connected(state != State.LOBBY)
	if state == State.LOBBY: _show_start_page()
	_report("lobby", {"message": message})


## The start page: the camera (when this headset has one) beside the list
## of Build devices, and the way to the number pad.
func _show_start_page() -> void:
	menu.set_camera_state(camera_supported, &"scanning" if _scanning else (&"denied" if _camera_denied else &"ask"))
	menu.show_page(&"start")


## The name this headset shows to the Build player.
func headset_name() -> String:
	var named: Variant = client.get("device_name") if client != null else null
	return String(named) if named != null and not String(named).is_empty() else "this headset"


# ── Scanning ─────────────────────────────────────────────────────────────

## Start reading QR codes. The system asks for camera permission the first
## time; the page has already said what the camera is for.
func start_scan() -> void:
	if not camera_supported or camera == null or state != State.LOBBY: return
	_camera_denied = false
	_scanning = bool(camera.call("start"))
	if not _scanning: _camera_denied = true
	_show_start_page()
	menu.set_status("Look at the QR code on your Build device. Or choose it from the list." if _scanning else "The camera could not start. Choose your Build device from the list, or enter its code.")


func stop_scan() -> void:
	if _scanning and camera != null: camera.call("stop")
	_scanning = false
	_finish_decode()
	menu.set_preview(null)
	_preview_texture = null


func _on_camera_permission(granted: bool) -> void:
	if granted:
		if not bool(settings.vr_camera_allowed):
			settings["vr_camera_allowed"] = true
			_store_settings()
		return
	stop_scan()
	_camera_denied = true
	if state == State.LOBBY:
		_show_start_page()
		menu.set_status(String(camera.call("denial_reason")) if camera != null and camera.has_method("denial_reason")
			else "The camera was not allowed. Choose your Build device from the list, or enter its code.")


## The camera was allowed but never delivered a picture.
func _on_camera_failed(reason: String) -> void:
	stop_scan()
	_camera_denied = true
	if state == State.LOBBY:
		_show_start_page()
		menu.set_status(reason)


## Show the frame and, a few times a second, look for a QR code in it on a
## worker thread (the reader is native code).
func _on_camera_frame(image: Image) -> void:
	if not _scanning or state != State.LOBBY or image == null or image.is_empty(): return
	if _preview_texture == null or Vector2i(_preview_texture.get_size()) != image.get_size(): _preview_texture = ImageTexture.create_from_image(image)
	else: _preview_texture.update(image)
	menu.set_preview(_preview_texture)
	var now := Time.get_ticks_msec()
	if _decode_task >= 0 or reader == null or now-_last_decode_msec < DECODE_INTERVAL_MSEC: return
	_last_decode_msec = now
	_decode_image = image.duplicate() as Image
	_decode_task = WorkerThreadPool.add_task(_decode_in_background, false, "Read QR code")


func _decode_in_background() -> void:
	_decode_result = reader.call("decode", _decode_image)


## Collect a finished search; returns what it found.
func _finish_decode() -> PackedStringArray:
	if _decode_task < 0: return PackedStringArray()
	WorkerThreadPool.wait_for_task_completion(_decode_task)
	_decode_task = -1
	var found := _decode_result
	_decode_result = PackedStringArray()
	return found


func _check_decode() -> void:
	if _decode_task < 0 or not WorkerThreadPool.is_task_completed(_decode_task): return
	var found := _finish_decode()
	if not _scanning or state != State.LOBBY: return
	for text: String in found:
		var info: Dictionary = parse_uri.call(text)
		if bool(info.get("ok", false)):
			join_scanned(info)
			return
	if not found.is_empty(): menu.set_status("That QR code is not from a Build device. Open View → Explore in VR… there and look at its code.")


## A scanned join URI: join at once on whichever address answers first.
func join_scanned(info: Dictionary) -> void:
	if client == null: return
	stop_scan()
	var addresses := PackedStringArray(info.get("addresses", PackedStringArray()))
	var port := int(info.get("port", VrLobbyMenu.DEFAULT_PORT))
	var code := String(info.get("code", ""))
	var host_name := String(info.get("name", ""))
	_pending_host = {"name": host_name if not host_name.is_empty() else "the Build device", "addresses": addresses, "port": port}
	_set_state(State.CONNECTING)
	menu.set_connected(true)
	var error: int = client.call("join_any", addresses, port, code) if client.has_method("join_any") else (client.call("join", addresses[0], port, code) if not addresses.is_empty() else ERR_INVALID_PARAMETER)
	if error != OK:
		_back_to_start("Could not reach %s. Make sure both devices are on the same network." % _pending_host.name)
		return
	menu.show_message("Joining %s…" % _pending_host.name)
	menu.set_status("Found the QR code. Connecting…")
	_report("scanned", {"name": _pending_host.name})


# ── Approval on the Build device ─────────────────────────────────────────

## Ask a listed Build device to let this headset in; its player allows it there.
func request_approval(target: Dictionary) -> void:
	if client == null: return
	var address := String(target.get("address", ""))
	var port := int(target.get("port", VrLobbyMenu.DEFAULT_PORT))
	var target_name := String(target.get("name", "")) if not String(target.get("name", "")).is_empty() else address
	if address.is_empty(): return
	if not client.has_method("request_approval"):
		menu.address_edit.text = address
		menu.show_page(&"code")
		return
	stop_scan()
	_pending_host = {"name": target_name, "addresses": PackedStringArray([address]), "port": port}
	var error: int = client.call("request_approval", address, port)
	if error != OK:
		_back_to_start("Could not reach %s. Make sure both devices are on the same network." % target_name)
		return
	_set_state(State.APPROVAL)
	menu.set_connected(false)
	menu.show_approval("Allow %s on %s" % [headset_name(), target_name])
	menu.set_status("Choose Allow on %s to let this headset in." % target_name)
	_report("approval", {"name": target_name})


## Ask the Build device joined last time again (it still has to allow it).
## A device heard on the network under that name gives its current address.
func rejoin() -> void:
	var last_name := String(settings.vr_last_host_name)
	var addresses := String(settings.vr_last_host_address).split(",", false)
	var target := {"name": last_name, "address": addresses[0] if not addresses.is_empty() else "", "port": int(settings.vr_last_host_port), "approval": true}
	for heard: Dictionary in menu.host_entries():
		if not last_name.is_empty() and String(heard.get("name", "")) == last_name:
			target.address = String(heard.get("address", target.address))
			target.port = int(heard.get("port", target.port))
	request_approval(target)


func cancel_join() -> void:
	if client != null: client.call("leave")
	_back_to_start("Choose a Build device, or look at its QR code.")


func _on_approval_pending() -> void:
	if state == State.APPROVAL: menu.set_status("%s is asking its player. Choose Allow there." % String(_pending_host.get("name", "The Build device")))


func _on_approval_denied(reason: String) -> void:
	_back_to_start(reason if not reason.is_empty() else "The Build player did not allow this headset.")


## Back to the start page with `message`; scanning resumes when allowed.
func _back_to_start(message: String) -> void:
	_set_state(State.LOBBY)
	_pending_host = {}
	menu.set_connected(false)
	_show_start_page()
	menu.set_status(message)
	if camera_supported and bool(settings.vr_camera_allowed) and not _camera_denied: start_scan()
	menu.set_status(message)


func _store_settings() -> void:
	VrPreferences.write(settings, host.preferences_path)
	menu.show_settings(settings)


## Remember the joined Build device (never its code).
func _remember_host() -> void:
	if _pending_host.is_empty(): return
	settings["vr_last_host_name"] = String(_pending_host.name)
	settings["vr_last_host_address"] = ",".join(PackedStringArray(_pending_host.addresses))
	settings["vr_last_host_port"] = int(_pending_host.port)
	settings = VrPreferences.sanitize(settings)
	_store_settings()


func join(address: String, port: int, code: String) -> void:
	if client == null: return
	stop_scan()
	var known_name := address
	for heard: Dictionary in menu.host_entries():
		if String(heard.get("address", "")) == address: known_name = String(heard.get("name", address))
	_pending_host = {"name": known_name, "addresses": PackedStringArray([address]), "port": port}
	_set_state(State.CONNECTING)
	menu.set_connected(true)
	var error: int = client.call("join", address, port, code)
	if error != OK:
		_set_state(State.LOBBY)
		menu.set_connected(false)
		menu.set_status("Could not reach %s. Check the address and try again." % address)
		return
	menu.show_message("Joining %s…" % known_name)
	menu.set_status("Connecting to %s…" % address)


func _finish_link_progress() -> void:
	# Stopping missions can itself commit their final progress.
	if host.is_exploring(): host.explore_switch.leave()
	_flush_progress()


func _leave_link() -> void:
	_finish_link_progress()
	if client != null: client.call("leave")


func disconnect_from_host(reason: String) -> void:
	_leave_link()
	_on_disconnected(reason)


func apply_settings(values: Dictionary) -> void:
	# The comfort page reports only its own choices; keep the rest.
	var merged := settings.duplicate()
	merged.merge(values, true)
	for key: String in ["vr_camera_allowed", "vr_last_host_name", "vr_last_host_address", "vr_last_host_port"]: merged[key] = settings.get(key)
	settings = VrPreferences.sanitize(merged)
	rig.configure(settings)
	xr.set_refresh_rate(float(settings.vr_refresh_rate))
	VrPreferences.write(settings, host.preferences_path)


func quit() -> void:
	_leave_link()
	host.files.request_city_action(&"quit")


func _on_hosts_changed(hosts: Array) -> void:
	menu.set_hosts(hosts)
	if state == State.LOBBY and menu.page == &"start" and not hosts.is_empty() and not _scanning:
		menu.set_status("Choose your Build device, then allow this headset there.")


func _on_joined() -> void:
	stop_scan()
	_set_state(State.WAITING)
	_remember_host()
	menu.set_connected(true)
	menu.show_message("Connected. Receiving the city…")
	menu.set_status("Connected. Receiving the city…")
	_report("joined")


func _on_pause_changed(paused: bool) -> void:
	if state == State.EXPLORING:
		host.exploration.show_message("The Build player paused the city." if paused else "The city's clock is running.")


func _on_disconnected(reason: String) -> void:
	var was_exploring := host.is_exploring()
	_open_token += 1
	_pending_start = -1
	_pending_host = {}
	_set_state(State.LOBBY)
	if was_exploring: host.explore_switch.leave()
	_restore_render_profile()
	_show_lobby(reason if not reason.is_empty() else "Disconnected from the Build device.")
	_report("disconnected", {"reason": reason})
	if _exit_after_disconnect: quit.call_deferred()
	elif camera_supported and bool(settings.vr_camera_allowed) and not _camera_denied: start_scan()


# ── The received city ────────────────────────────────────────────────────

## A city arrived. Opening it can stall a standalone headset for seconds,
## so the panel first says so, and the opening runs once that is shown. A
## start sent meanwhile waits for the city.
func _on_city_received(document: Dictionary) -> void:
	if not bool(document.get("ok", false)):
		disconnect_from_host("The city could not be opened. %s" % String(document.get("error", "")))
		return
	if String(document.get("stage", SaveFormat.STAGE_PLAY)) != SaveFormat.STAGE_PLAY:
		disconnect_from_host("The Build player's city is not founded yet. Found it, then join again.")
		return
	var incoming: City = document.get("city", null)
	var city_name := incoming.name if incoming != null else "the city"
	if host.is_exploring(): host.explore_switch.leave()
	_open_token += 1
	var token := _open_token
	_pending_start = -1
	_set_state(State.OPENING)
	_show_lobby("This can take a little while. Explore starts when the Build player is ready.")
	menu.show_message("Opening %s…" % city_name)
	_report("opening", {"name": city_name})
	for frame in 3: await get_tree().process_frame
	if token != _open_token or state != State.OPENING: return
	_open_city(document)
	if state == State.READY and _pending_start >= 0:
		var at_house := _pending_start == 1
		_pending_start = -1
		_on_start_requested(at_house)


## Open the received city as an included city opens: paused, credited as it
## is, with no save destination. It is never simulated here.
func _open_city(document: Dictionary) -> void:
	var city: City = document.get("city", null)
	var snapshot: Dictionary = document.get("snapshot", {})
	var topology: StreetTopology = document.get("topology", null)
	if host.is_exploring(): host.explore_switch.leave()
	# Build the city once, in the headset's batch layout with its occluders,
	# instead of as on a screen and again when Explore starts.
	if _render_profile != null: _render_profile.call("prepare_view", host.city_view_3d)
	if city == null or not host.begin_city(city, snapshot, -1, null, topology):
		if host.notice_dialog.is_open(): host.notice_dialog.dismiss()
		disconnect_from_host("The city could not be opened on this headset.")
		return
	host.mod_progress.restore(document.get("explore_mods", {}))
	_last_progress = host.mod_progress.snapshot()
	host.save_path = ""
	host.files.forget_saved()
	host.sim.set_speed(GameClock.Speed.PAUSED)
	host.speed_before_modal = GameClock.Speed.PAUSED
	host.select_tool(GameHost.NO_TOOL)
	host.shell.set_chrome_visible(false)
	start_center = _center_from(document.get("view_center", null), Vector3(City.WIDTH*.5, 0, City.HEIGHT*.5))
	# The headset shows the city as the Build device does, without changing
	# this device's own Night Mode preference.
	host.city_view_3d.set_night_mode(bool(document.get("night_mode", false)), true)
	# Bound only after setup: the link reinstalls the host's exact city.
	if client != null: client.call("bind_simulation", host.sim)
	_set_state(State.READY)
	_show_lobby("The Build player can start Explore when you are ready.")
	menu.show_message("Connected to %s." % city.name)
	_report_city()


## Where Explore starts for "current view": a map point as a Vector3, or a
## Vector2 of map x and z. The link reports zero until the host sends a view.
static func _center_from(value: Variant, fallback: Vector3) -> Vector3:
	if value is Vector3 and (value as Vector3).is_finite() and value != Vector3.ZERO: return value
	if value is Vector2 and (value as Vector2).is_finite() and value != Vector2.ZERO: return Vector3((value as Vector2).x, 0, (value as Vector2).y)
	return fallback


## Fields that change with the clock alone and are never drawn.
const CLOCK_FIELDS: Array[String] = ["day", "funds", "status", "founded_year", "difficulty", "mayor"]


## The Build device changed the city: redraw what changed the way Main does
## after a map change (the 3D view, minimap and street names follow), for the
## area whose buildings or ground changed. A running clock sends the date,
## treasury and the simulation's own maps (traffic, pollution, values) many
## times a minute; those redraw nothing. Applied street names are adopted
## again, which rebuilds the street topology as a load does.
func _on_city_updated(summary: Dictionary) -> void:
	var city := host.sim.city
	if city == null: return
	var layers: Array = summary.get("layers", []) if summary.get("layers", []) is Array else []
	var fields: Array = summary.get("fields", []) if summary.get("fields", []) is Array else []
	if fields.has("street_naming") and host.street_topology.is_bound_to(city):
		host.street_naming_service.bind_city(city, host.street_topology)
	var area: Rect2i = summary.get("area", Rect2i())
	if not summary.has("area") and layers.any(func(layer: Variant) -> bool: return String(layer) in CompanionCityDelta.GEOMETRY_LAYERS):
		area = Rect2i(0, 0, City.WIDTH, City.HEIGHT)
	# The map change queues the view's refresh, as in Build.
	if area.has_area(): host.sim.map_changed.emit(area)
	elif fields.any(func(field: Variant) -> bool: return not String(field) in CLOCK_FIELDS):
		host.city_view_3d.queue_refresh()
	if summary.has("night"):
		host.city_view_3d.set_night_mode(bool(summary.night))
		_reimpose_render_profile()
	host.status_bar.refresh(host.sim)
	_report_city()


## The headset render tier is on only while exploring: applied once the head
## camera has taken over the view, restored when Explore ends.
func _apply_render_profile() -> void:
	if _render_profile == null or _profile_applied: return
	_render_profile.call("apply", host.city_view_3d.viewport, host.city_view_3d)
	_profile_applied = true
	# A city too heavy for the refresh rate falls back to frame synthesis.
	if xr != null: xr.frame_synthesis_watch = true


func _reimpose_render_profile() -> void:
	if _render_profile != null and _profile_applied: _render_profile.call("reimpose", host.city_view_3d)


func _restore_render_profile() -> void:
	if _render_profile == null or not _profile_applied: return
	_render_profile.call("restore", host.city_view_3d.viewport, host.city_view_3d)
	_profile_applied = false
	if xr != null: xr.frame_synthesis_watch = false


# ── Explore ──────────────────────────────────────────────────────────────

## The Build player started Explore for the headset.
func _on_start_requested(at_house: bool) -> void:
	if state == State.OPENING:
		_pending_start = 1 if at_house else 0
		return
	if state != State.READY or _starting or host.sim.city == null: return
	_starting = true
	menu.show_message("Preparing Explore…")
	menu.set_status("Preparing walking paths, vehicles and station interiors.")
	# Let the headset show the message before the synchronous preparation.
	for frame in 2: await get_tree().process_frame
	_starting = false
	if state != State.READY: return
	var view := host.city_view_3d
	view.set_active(true)
	# The link keeps the latest start the Build player picked.
	var center := _center_from(client.get("start_center") if client != null else null, start_center)
	center.y = CityGeometry3D.surface_height(host.sim.city, Vector2i(clampi(int(center.x), 0, City.WIDTH-1), clampi(int(center.z), 0, City.HEIGHT-1)))
	view.set_camera_state(center, view.quarter_turn, view.camera_size)
	if rig.get_parent() != view.world: rig.reparent(view.world, false)
	rig.reset_view()
	rig.arm()
	# Street signs are built only around the explorer from the very start: built
	# for the whole city first, their memory would stay with the process even
	# once freed, and Valle del Mar has none to spare on a Quest 3.
	if view.street_signage != null and _render_profile != null:
		view.street_signage.focus_radius = float(_render_profile.get_script_constant_map().get("SIGN_RADIUS", 0.0))
	if not host.explore_switch.enter_at(at_house, false):
		if host.notice_dialog.is_open(): host.notice_dialog.dismiss()
		var reason: String = host.exploration.take_exit_message()
		_show_lobby(reason if not reason.is_empty() else "Explore could not start: there is no safe outdoor road near the start. Ask the Build player to choose another view.")
		menu.show_message("Connected to %s." % host.sim.city.name)
		if client != null: client.call("report_explore_left", "Explore could not start on the headset.")
		return


func _on_explore_active(on: bool) -> void:
	if not on: return
	_set_state(State.EXPLORING)
	var exploration := host.exploration
	exploration.modal_open = _modal_or_unfocused
	lobby.show_stage(false)
	xr.attach(host.city_view_3d.viewport)
	# The city is drawn once, by its viewport into the headset; the desktop
	# window does not also copy it.
	host.city_view_3d.container.visible = not xr.xr_active
	rig.head.make_current()
	_apply_render_profile()
	menu.hide()
	rig.panel_mode = &"hud"
	host.ui_layer.visible = false
	if is_instance_valid(exploration.occupied):
		var b := exploration.occupied.global_basis
		rig.reset_view(atan2(b.z.x, b.z.z))
	# The Build device holds its clock (if asked to) once Explore really starts.
	if client != null: client.call("report_explore_entered")
	var at: Vector3 = exploration.occupied.global_position if is_instance_valid(exploration.occupied) else Vector3.INF
	_report("explore", {"x": at.x, "y": at.y, "z": at.z})


func _on_explore_left(message: String) -> void:
	rig.release_body()
	_restore_render_profile()
	host.city_view_3d.container.visible = true
	if state != State.EXPLORING: return
	_flush_progress()
	_set_state(State.READY)
	if client != null: client.call("report_explore_left", message)
	_report("left", {"message": message})
	host.shell.set_chrome_visible(false)
	_show_lobby(message if not message.is_empty() else "You left Explore. The Build player can start it again.")
	menu.show_message("Connected to %s." % host.sim.city.name if host.sim.city != null else "Connected.")


func _on_focus_changed(focused: bool) -> void:
	if not focused and host.is_exploring(): host.exploration.suspend()


## The host turned down a stake already taken here; it has been returned.
func _on_casino_refused(reason: String) -> void:
	if host.is_exploring(): host.exploration.show_message(reason if not reason.is_empty() else "The Build device turned down that bet. Your stake was returned.")
	host.status_bar.refresh(host.sim)


## A casino table needs its own VR presentation; until then the floor is
## open but the tables say so.
func decline_casino_table() -> void:
	host.exploration.release_casino_table_view()
	host.exploration.show_message(CASINO_MESSAGE, 6.0)


## While walking the panel rides low like a tablet; the Explore menu, a
## notice or a mission conversation brings it up in front of the eyes.
func _process(_delta: float) -> void:
	_check_decode()
	if state != State.EXPLORING: return
	rig.panel_mode = &"menu" if host.exploration.is_suspended() or host.is_input_blocked() else &"hud"
	if _render_profile != null and _profile_applied: _render_profile.call("set_indoors", host.city_view_3d, _explorer_indoors())


## Inside a building's interior or a station: occlusion culling is set aside.
func _explorer_indoors() -> bool:
	var explore: Node = host.exploration
	var camera_rig: Variant = explore.get("camera_rig")
	if is_instance_valid(camera_rig) and bool(camera_rig.get("interior_active")): return true
	var resorts: Variant = explore.get("resort_service")
	return is_instance_valid(resorts) and bool(resorts.call("is_inside"))


func _physics_process(_delta: float) -> void:
	if state != State.EXPLORING or client == null: return
	var actor := host.exploration.occupied
	if is_instance_valid(actor) and actor.is_inside_tree():
		client.call("send_pose", actor.global_position, actor.global_rotation.y, host.exploration.mode)


func _queue_progress() -> void:
	if _progress_queued: return
	_progress_queued = true
	_flush_progress.call_deferred()


func _flush_progress() -> void:
	_progress_queued = false
	if state not in [State.EXPLORING, State.READY] or not is_instance_valid(client): return
	var progress := host.mod_progress.snapshot()
	if progress == _last_progress: return
	_last_progress = progress
	client.call("send_mod_progress", progress)


# ── Desktop test mode ────────────────────────────────────────────────────

## Without a headset the mouse looks around (captured, or with the right
## button held) and clicks the panel; typed text reaches a focused field.
func _input(event: InputEvent) -> void:
	if xr == null or xr.xr_active: return
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or (motion.button_mask & MOUSE_BUTTON_MASK_RIGHT) != 0:
			rig.desktop_look(motion.relative)
			get_viewport().set_input_as_handled()
			return
		if _point_desktop(motion.position, (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0): get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED: return
		var button := event as InputEventMouseButton
		if _point_desktop(button.position, button.pressed): get_viewport().set_input_as_handled()
	elif event is InputEventKey and panel_viewport.gui_get_focus_owner() is LineEdit:
		panel_viewport.push_input(event)
		get_viewport().set_input_as_handled()


func _point_desktop(window_position: Vector2, pressed: bool) -> bool:
	var target := rig.head.get_viewport()
	if target == null or not rig.head.current: return false
	var window := get_viewport().get_visible_rect().size
	if window.x <= 0 or window.y <= 0: return false
	var pixel := window_position*Vector2(target.get_visible_rect().size)/window
	var ray := rig.desktop_ray(pixel)
	return rig.point_panel(ray[0], ray[1], pressed)


func _exit_tree() -> void:
	XrSession.crowd_share = 1.0
	stop_scan()
	if client != null and is_instance_valid(client) and client.has_method("leave"): client.call("leave")
	_restore_render_profile()
	if is_instance_valid(host): host.release_sim_process_hold(HOLD)
