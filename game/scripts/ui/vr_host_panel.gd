# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Explore in VR window: host this city for a VR headset on the same network.
## Getting started comes first and easiest first: a QR code a headset with a
## camera can look at, then joining by choosing this device on the headset and
## allowing it here, then the six-digit code for anything else. A headset
## asking to join shows at the top with Allow and Deny.
class_name VrHostPanel
extends Control

signal closed

const CLOCK_RUNNING := 0
const CLOCK_PAUSED := 1
const START_VIEW := 0
const START_HOUSE := 1
## Screen pixels per QR module (before display scaling); large enough for a
## headset camera across a desk.
const QR_SCALE := 6

var link: CompanionLinkHost
var _host: GameHost
var _root: PanelContainer
var request_box: PanelContainer
var request_label: Label
var allow_button: Button
var deny_button: Button
var qr_rect: TextureRect
var qr_caption: Label
var intro_label: Label
var status_label: Label
var approval_label: Label
var code_label: Label
var address_label: Label
var clock_button: OptionButton
var start_button: OptionButton
var host_button: Button
var send_button: Button
var done_button: Button
## The join address the QR code shows, "" when there is none.
var shown_uri := ""
var _start_error := ""


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var chrome := UIFactory.make_window_chrome("Explore in VR")
	_root = chrome["root"]
	_root.size = Vector2(560, 680)
	var body: VBoxContainer = chrome["body"]
	(chrome["close_button"] as Button).pressed.connect(close)
	request_box = UIFactory.make_panel()
	var request_column := VBoxContainer.new()
	request_label = _wrapped("")
	request_column.add_child(request_label)
	var request_actions := HBoxContainer.new()
	request_actions.alignment = BoxContainer.ALIGNMENT_END
	deny_button = UIFactory.make_button("Deny")
	deny_button.pressed.connect(_answer.bind(false))
	request_actions.add_child(deny_button)
	allow_button = UIFactory.make_primary_button("Allow")
	allow_button.pressed.connect(_answer.bind(true))
	request_actions.add_child(allow_button)
	request_column.add_child(request_actions)
	request_box.add_child(request_column)
	request_box.hide()
	body.add_child(request_box)
	intro_label = _wrapped("Walk this city on a VR headset on the same network. Start the game on the headset in VR, then:")
	body.add_child(intro_label)
	qr_rect = TextureRect.new()
	qr_rect.name = "JoinCode"
	qr_rect.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	qr_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	qr_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	qr_rect.custom_minimum_size = Vector2(264, 264)
	body.add_child(qr_rect)
	qr_caption = UIFactory.make_label("Look at this code with the headset.")
	qr_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.add_child(qr_caption)
	approval_label = _wrapped("")
	body.add_child(approval_label)
	code_label = UIFactory.make_label("", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	code_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(code_label)
	address_label = UIFactory.make_label("", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	address_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(address_label)
	status_label = UIFactory.make_label("")
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(status_label)
	body.add_child(UIFactory.make_section_header("While the headset explores"))
	clock_button = OptionButton.new()
	clock_button.add_item("Keep the city running", CLOCK_RUNNING)
	clock_button.add_item("Pause the city while exploring", CLOCK_PAUSED)
	clock_button.select(CLOCK_PAUSED)
	clock_button.item_selected.connect(func(_index: int) -> void: _apply_choices())
	body.add_child(clock_button)
	body.add_child(UIFactory.make_section_header("Start at"))
	start_button = OptionButton.new()
	start_button.add_item("Current View", START_VIEW)
	start_button.add_item("Mayor’s House", START_HOUSE)
	start_button.item_selected.connect(func(_index: int) -> void: _apply_choices())
	body.add_child(start_button)
	var actions: Container = chrome["actions"]
	send_button = UIFactory.make_button("Send to Explore", "Start the headset exploring again")
	send_button.pressed.connect(_send_to_explore)
	actions.add_child(send_button)
	host_button = UIFactory.make_button("Stop Hosting")
	host_button.pressed.connect(_toggle_hosting)
	actions.add_child(host_button)
	done_button = UIFactory.make_button("Done")
	done_button.pressed.connect(close)
	actions.add_child(done_button)
	add_child(_root)
	_root.set_anchors_preset(Control.PRESET_CENTER)
	_root.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_root.grow_vertical = Control.GROW_DIRECTION_BOTH
	WindowDrag.enable(chrome["title_bar"], _root)
	hide()


func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or WindowManager.host_owns_escape(self):
		return
	var key_event := event as InputEventKey
	if key_event != null and key_event.pressed and not key_event.echo and key_event.keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()


## Show this panel for `value`, hosted by `host`'s city. Opening the window is
## the player asking to explore in VR, so hosting starts if it is off.
func bind_link(value: CompanionLinkHost, host: GameHost) -> void:
	if is_instance_valid(link) and link.status_changed.is_connected(refresh):
		link.status_changed.disconnect(refresh)
	link = value
	_host = host
	if is_instance_valid(link):
		link.status_changed.connect(refresh)
		clock_button.select(CLOCK_RUNNING if link.live_clock else CLOCK_PAUSED)
		start_button.select(START_HOUSE if link.start_at_house else START_VIEW)
		if not link.is_hosting() and _host != null:
			_start_hosting()
	refresh()


func open() -> void:
	refresh()
	visible = true


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func refresh() -> void:
	if intro_label == null:
		return
	var hosting := is_instance_valid(link) and link.is_hosting()
	var has_house := _host != null and _host.sim != null and _host.sim.city != null and not ExploreMayorsHouse.find(_host.sim.city).is_empty()
	start_button.set_item_disabled(START_HOUSE, not has_house)
	if not has_house and start_button.selected == START_HOUSE:
		start_button.select(START_VIEW)
		_apply_choices()
	host_button.text = "Stop Hosting" if hosting else "Start Hosting"
	var request := link.pending_request() if hosting else {}
	request_box.visible = not request.is_empty()
	if not request.is_empty():
		request_label.text = request_text(request)
	_refresh_qr(hosting)
	var addresses := link.addresses() if hosting else PackedStringArray()
	intro_label.visible = hosting
	qr_caption.visible = hosting and not shown_uri.is_empty()
	approval_label.visible = hosting and link.accept_approval_requests
	approval_label.text = "Or choose “%s” on the headset and allow it here." % host_label() if hosting else ""
	if hosting:
		code_label.text = "No camera? Enter code %s on the headset." % spaced_code(link.pairing_code)
		var where := ", ".join(addresses) if not addresses.is_empty() else "no network address found"
		address_label.text = "This device: %s (port %d)." % [where, link.port]
		if not link.beacon_enabled:
			address_label.text += " It cannot announce itself, so choose it on the headset by typing this address."
	else:
		code_label.text = ""
		address_label.text = "Start hosting to show the QR code."
	status_label.text = status_text()
	send_button.visible = hosting and link.has_headset() and not link.is_exploring()


## How this device appears in the headset's list: "Mac — Valle del Mar".
func host_label() -> String:
	var city := _host.sim.city.name if _host != null and _host.sim != null and _host.sim.city != null else ""
	var device := link.device_name if is_instance_valid(link) else ""
	return device if city.is_empty() else "%s — %s" % [device, city]


## "377 003": easier to read out and type than six digits in a row.
static func spaced_code(code: String) -> String:
	return code if code.length() != 6 else code.left(3) + " " + code.right(3)


## What the panel says about a waiting request.
static func request_text(request: Dictionary) -> String:
	var who := String(request.get("name", ""))
	who = "this headset" if who.is_empty() else "“%s”" % who
	return "Allow %s to explore this city? It asks from %s; allow it only if you know it." % [who, String(request.get("address", ""))]


## What the panel says about the link, for the player.
func status_text() -> String:
	if not is_instance_valid(link) or not link.is_hosting():
		if not _start_error.is_empty(): return _start_error
		return "Not hosting. The city is sent only over the local network to a headset you let in."
	if not link.has_headset():
		return "Waiting for a headset…"
	var info := link.headset_info()
	var who := String(info.get("name", ""))
	who = "A headset" if who.is_empty() else "The %s headset" % who
	if link.is_exploring():
		return "%s is exploring the city. %s" % [who, "The city is paused until it returns." if not link.live_clock else "The city keeps running."]
	return "%s is connected and waiting in its lobby." % who


## Show the join address as a QR code; drop addresses from the end in the
## unlikely case that they do not all fit.
func _refresh_qr(hosting: bool) -> void:
	var uri := ""
	var modules: Array = []
	if hosting:
		var addresses := link.addresses()
		while not addresses.is_empty():
			uri = link.join_uri(addresses)
			modules = QrCodeEncoder.encode(uri)
			if not modules.is_empty():
				break
			addresses = addresses.slice(0, addresses.size() - 1)
		if addresses.is_empty():
			uri = ""
	if uri == shown_uri:
		return
	shown_uri = uri
	qr_rect.texture = ImageTexture.create_from_image(QrCodeEncoder.to_image(modules, QR_SCALE)) if not uri.is_empty() else null
	qr_rect.visible = not uri.is_empty()


func _apply_choices() -> void:
	if not is_instance_valid(link):
		return
	link.live_clock = clock_button.selected == CLOCK_RUNNING
	link.start_at_house = start_button.selected == START_HOUSE


func _toggle_hosting() -> void:
	if not is_instance_valid(link) or _host == null:
		return
	if link.is_hosting():
		link.stop()
	else:
		_start_hosting()
	refresh()


func _start_hosting() -> void:
	_apply_choices()
	var made := link.start(_host)
	_start_error = ""
	if made != OK:
		_start_error = "Hosting could not start (another program may be using port %d). Close it and try again." % link.port if made == ERR_ALREADY_IN_USE or made == ERR_CANT_CREATE else "Hosting could not start on this device."


func _answer(allow: bool) -> void:
	if is_instance_valid(link):
		link.answer_join_request(allow)
	refresh()


func _send_to_explore() -> void:
	if is_instance_valid(link):
		link.request_start(start_button.selected == START_HOUSE)
	refresh()


func _wrapped(text: String) -> Label:
	var label := UIFactory.make_label(text)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size.x = 420
	return label
