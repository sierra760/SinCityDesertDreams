# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The VR lobby's menu, shown on the world panel. Getting started is meant to
## take one step: look at the QR code on the Build device (headsets with
## cameras), or choose the Build device from the list and allow the headset
## there. Typing an address and pairing code on a number pad stays as the
## fallback. Comfort options and Quit sit beside every page.
class_name VrLobbyMenu
extends Control

## Join with an address and pairing code (the number pad page).
signal join_requested(address: String, port: int, code: String)
## Ask a listed Build device to let this headset in.
signal approval_requested(host: Dictionary)
## Ask the Build device joined last time to let this headset in again.
signal rejoin_requested
## Start, or retry, reading QR codes with the headset camera.
signal scan_requested
## Stop waiting for the Build player to answer.
signal cancel_requested
signal disconnect_requested
signal quit_requested
signal settings_changed(settings: Dictionary)
signal measurement_system_changed(system: String)

const CODE_LENGTH := 6
const DEFAULT_PORT := 47240
## Pages: &"start" (camera and Build devices), &"code" (number pad),
## &"approval" (waiting for the Build player) and &"status" (joining,
## opening a city, or connected).
const PAGES: Array[StringName] = [&"start", &"code", &"approval", &"status"]
const CAMERA_NOTE := "The headset's cameras are used only to read the QR code on your Build device. Nothing is recorded."

var status_label: Label
var page := &"start"
var preview: TextureRect
var scan_box: Control
var scan_button: Button
var camera_note: Label
var hosts_list: ItemList
var rejoin_button: Button
var code_button: Button
var address_edit: LineEdit
var code_edit: LineEdit
var join_button: Button
var back_button: Button
var approval_label: Label
var cancel_button: Button
var big_label: Label
var disconnect_button: Button
var vignette_check: CheckButton
var strength_slider: HSlider
var turn_picker: OptionButton
var refresh_picker: OptionButton
var quit_button: Button
var settings: Dictionary = VrPreferences.sanitize({})
## Which field the number pad types into: &"code" or &"address".
var target := &"code"
var _hosts: Array = []
var _port := DEFAULT_PORT
var _code_target: Button
var _address_target: Button
var _pages: Dictionary = {}


func _init() -> void:
	name = "VrLobbyMenu"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	theme = UITheme.control_theme()
	_build()


func _build() -> void:
	var frame := UIFactory.make_panel()
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.offset_left = 24
	frame.offset_top = 24
	frame.offset_right = -24
	frame.offset_bottom = -24
	add_child(frame)
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 24)
	frame.add_child(columns)
	var main := VBoxContainer.new()
	main.add_theme_constant_override("separation", UITheme.VSEP)
	main.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	main.size_flags_stretch_ratio = 2.4
	columns.add_child(main)
	main.add_child(UIFactory.make_section_header("Explore in VR"))
	status_label = UIFactory.make_label("Looking for a Build device on this network…")
	status_label.name = "LobbyStatus"
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size.y = 52
	main.add_child(status_label)
	_pages[&"start"] = _build_start_page()
	_pages[&"code"] = _build_code_page()
	_pages[&"approval"] = _build_approval_page()
	_pages[&"status"] = _build_status_page()
	for key: StringName in PAGES:
		var content: Control = _pages[key]
		content.size_flags_vertical = Control.SIZE_EXPAND_FILL
		main.add_child(content)
	disconnect_button = UIFactory.make_button("Disconnect")
	disconnect_button.name = "LobbyDisconnect"
	disconnect_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	disconnect_button.pressed.connect(func() -> void: disconnect_requested.emit())
	disconnect_button.hide()
	main.add_child(disconnect_button)
	columns.add_child(_build_comfort())
	set_target(&"code")
	show_page(&"start")


func _build_start_page() -> Control:
	var row := HBoxContainer.new()
	row.name = "LobbyStartPage"
	row.add_theme_constant_override("separation", 20)
	scan_box = VBoxContainer.new()
	scan_box.name = "LobbyScan"
	scan_box.add_theme_constant_override("separation", UITheme.VSEP)
	row.add_child(scan_box)
	scan_box.add_child(UIFactory.make_label("Look at the QR code on your Build device"))
	preview = TextureRect.new()
	preview.name = "LobbyCameraPreview"
	preview.custom_minimum_size = Vector2(400, 300)
	preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	scan_box.add_child(preview)
	camera_note = UIFactory.make_label(CAMERA_NOTE, UITheme.FONT_SMALL)
	camera_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	camera_note.custom_minimum_size.x = 400
	scan_box.add_child(camera_note)
	scan_button = UIFactory.make_primary_button("Scan the QR code")
	scan_button.name = "LobbyScanButton"
	scan_button.pressed.connect(func() -> void: scan_requested.emit())
	scan_box.add_child(scan_button)
	var devices := VBoxContainer.new()
	devices.add_theme_constant_override("separation", UITheme.VSEP)
	devices.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(devices)
	var devices_hint := UIFactory.make_label("Or choose your Build device, then allow this headset there", UITheme.FONT_SMALL)
	devices_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	devices.add_child(devices_hint)
	hosts_list = ItemList.new()
	hosts_list.name = "LobbyHosts"
	hosts_list.custom_minimum_size.y = 180
	hosts_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hosts_list.theme = UITheme.control_theme()
	hosts_list.item_selected.connect(_on_host_selected)
	devices.add_child(hosts_list)
	rejoin_button = UIFactory.make_button("Join again")
	rejoin_button.name = "LobbyRejoin"
	rejoin_button.pressed.connect(func() -> void: rejoin_requested.emit())
	rejoin_button.hide()
	devices.add_child(rejoin_button)
	code_button = UIFactory.make_button("Enter code instead")
	code_button.name = "LobbyEnterCode"
	code_button.pressed.connect(func() -> void: show_page(&"code"))
	devices.add_child(code_button)
	return row


func _build_code_page() -> Control:
	var page_box := VBoxContainer.new()
	page_box.name = "LobbyCodePage"
	page_box.add_theme_constant_override("separation", UITheme.VSEP)
	var fields := GridContainer.new()
	fields.columns = 2
	fields.add_theme_constant_override("h_separation", 12)
	page_box.add_child(fields)
	_address_target = UIFactory.make_button("Address")
	_address_target.toggle_mode = true
	_address_target.pressed.connect(func() -> void: set_target(&"address"))
	fields.add_child(_address_target)
	address_edit = LineEdit.new()
	address_edit.name = "LobbyAddress"
	address_edit.placeholder_text = "Address shown on the Build device"
	address_edit.custom_minimum_size = Vector2(360, 44)
	address_edit.theme = UITheme.control_theme()
	address_edit.focus_entered.connect(func() -> void: set_target(&"address"))
	fields.add_child(address_edit)
	_code_target = UIFactory.make_button("Code")
	_code_target.toggle_mode = true
	_code_target.pressed.connect(func() -> void: set_target(&"code"))
	fields.add_child(_code_target)
	code_edit = LineEdit.new()
	code_edit.name = "LobbyCode"
	code_edit.placeholder_text = "Six-digit pairing code"
	code_edit.max_length = CODE_LENGTH
	code_edit.custom_minimum_size = Vector2(360, 44)
	code_edit.theme = UITheme.control_theme()
	code_edit.focus_entered.connect(func() -> void: set_target(&"code"))
	fields.add_child(code_edit)
	var pad := GridContainer.new()
	pad.name = "LobbyKeypad"
	pad.columns = 6
	pad.add_theme_constant_override("h_separation", 6)
	pad.add_theme_constant_override("v_separation", 6)
	page_box.add_child(pad)
	for key: String in ["1","2","3","4","5","6","7","8","9","0",".","⌫"]:
		var button := UIFactory.make_button(key)
		button.custom_minimum_size = Vector2(72, 52)
		button.name = "Key" + ("Back" if key == "⌫" else ("Dot" if key == "." else key))
		button.pressed.connect(press_key.bind(key))
		pad.add_child(button)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 12)
	page_box.add_child(actions)
	join_button = UIFactory.make_primary_button("Join")
	join_button.name = "LobbyJoin"
	join_button.custom_minimum_size.x = 160
	join_button.pressed.connect(request_join)
	actions.add_child(join_button)
	back_button = UIFactory.make_button("Back")
	back_button.name = "LobbyBack"
	back_button.pressed.connect(func() -> void: show_page(&"start"))
	actions.add_child(back_button)
	return page_box


func _build_approval_page() -> Control:
	var page_box := VBoxContainer.new()
	page_box.name = "LobbyApprovalPage"
	page_box.add_theme_constant_override("separation", UITheme.VSEP*2)
	approval_label = UIFactory.make_label("", UITheme.FONT_TITLE)
	approval_label.name = "LobbyApproval"
	approval_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page_box.add_child(approval_label)
	cancel_button = UIFactory.make_button("Cancel")
	cancel_button.name = "LobbyCancel"
	cancel_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	cancel_button.pressed.connect(func() -> void: cancel_requested.emit())
	page_box.add_child(cancel_button)
	return page_box


func _build_status_page() -> Control:
	var page_box := VBoxContainer.new()
	page_box.name = "LobbyStatusPage"
	big_label = UIFactory.make_label("", UITheme.FONT_TITLE)
	big_label.name = "LobbyBigStatus"
	big_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page_box.add_child(big_label)
	return page_box


func _build_comfort() -> Control:
	var comfort := VBoxContainer.new()
	comfort.add_theme_constant_override("separation", UITheme.VSEP)
	comfort.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	comfort.add_child(UIFactory.make_section_header("Comfort"))
	vignette_check = CheckButton.new()
	vignette_check.name = "LobbyVignette"
	vignette_check.text = "Darken the edges while moving"
	vignette_check.theme = UITheme.control_theme()
	vignette_check.toggled.connect(func(on: bool) -> void: _set_setting("vr_vignette", on))
	comfort.add_child(vignette_check)
	comfort.add_child(UIFactory.make_label("Vignette strength", UITheme.FONT_SMALL))
	strength_slider = HSlider.new()
	strength_slider.name = "LobbyVignetteStrength"
	strength_slider.min_value = 0.0
	strength_slider.max_value = 1.0
	strength_slider.step = .05
	strength_slider.custom_minimum_size.y = 44
	strength_slider.theme = UITheme.control_theme()
	strength_slider.value_changed.connect(func(value: float) -> void: _set_setting("vr_vignette_strength", value))
	comfort.add_child(strength_slider)
	comfort.add_child(UIFactory.make_label("Turning", UITheme.FONT_SMALL))
	turn_picker = OptionButton.new()
	turn_picker.name = "LobbyTurn"
	turn_picker.custom_minimum_size.y = 44
	turn_picker.theme = UITheme.control_theme()
	turn_picker.add_item("Snap turn (45°)")
	turn_picker.add_item("Snap turn (30°)")
	turn_picker.add_item("Smooth turn")
	turn_picker.item_selected.connect(func(index: int) -> void:
		_set_setting("vr_turn_mode", "smooth" if index == 2 else "snap")
		if index < 2: _set_setting("vr_snap_angle", 30 if index == 1 else 45))
	comfort.add_child(turn_picker)
	comfort.add_child(UIFactory.make_label("Refresh rate", UITheme.FONT_SMALL))
	refresh_picker = OptionButton.new()
	refresh_picker.name = "LobbyRefresh"
	refresh_picker.custom_minimum_size.y = 44
	refresh_picker.theme = UITheme.control_theme()
	refresh_picker.add_item("72 Hz")
	refresh_picker.add_item("90 Hz")
	refresh_picker.item_selected.connect(func(index: int) -> void: _set_setting("vr_refresh_rate", 90 if index == 1 else 72))
	comfort.add_child(refresh_picker)
	comfort.add_child(UIFactory.make_label("Measurement system", UITheme.FONT_SMALL))
	var measurement_picker := OptionButton.new()
	measurement_picker.name = "LobbyMeasurementSystem"
	measurement_picker.custom_minimum_size.y = 44
	measurement_picker.theme = UITheme.control_theme()
	for label: String in MeasurementUnits.LABELS: measurement_picker.add_item(label)
	measurement_picker.select(MeasurementUnits.SYSTEMS.find(MeasurementUnits.current))
	measurement_picker.item_selected.connect(func(index: int) -> void:
		measurement_system_changed.emit(MeasurementUnits.SYSTEMS[index]))
	comfort.add_child(measurement_picker)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	comfort.add_child(spacer)
	quit_button = UIFactory.make_button("Quit")
	quit_button.name = "LobbyQuit"
	quit_button.pressed.connect(func() -> void: quit_requested.emit())
	comfort.add_child(quit_button)
	return comfort


func show_page(next: StringName) -> void:
	page = next if next in PAGES else &"start"
	for key: StringName in PAGES:
		(_pages[key] as Control).visible = key == page


## Show the stored comfort settings without reporting them as changes.
func show_settings(values: Dictionary) -> void:
	settings = VrPreferences.sanitize(values)
	vignette_check.set_pressed_no_signal(bool(settings.vr_vignette))
	strength_slider.set_value_no_signal(float(settings.vr_vignette_strength))
	turn_picker.select(2 if settings.vr_turn_mode == "smooth" else (1 if int(settings.get("vr_snap_angle", 45)) == 30 else 0))
	refresh_picker.select(1 if int(settings.vr_refresh_rate) == 90 else 0)
	var last := String(settings.vr_last_host_name)
	rejoin_button.text = "Join %s again" % last
	rejoin_button.visible = not String(settings.vr_last_host_address).is_empty()


func _set_setting(key: String, value: Variant) -> void:
	settings[key] = value
	settings = VrPreferences.sanitize(settings)
	settings_changed.emit(settings.duplicate())


func set_status(text: String) -> void:
	status_label.text = text


## A large message on its own page: joining, opening a city, connected.
func show_message(text: String) -> void:
	big_label.text = text
	show_page(&"status")


## Waiting for the Build player to allow this headset.
func show_approval(text: String) -> void:
	approval_label.text = text
	show_page(&"approval")


## Whether the camera half of the start page is shown, and its state:
## &"ask" (explain and offer to start), &"scanning" or &"denied".
func set_camera_state(supported: bool, camera_state: StringName = &"ask") -> void:
	scan_box.visible = supported
	preview.visible = camera_state == &"scanning"
	scan_button.visible = camera_state != &"scanning"
	scan_button.text = "Try the camera again" if camera_state == &"denied" else "Scan the QR code"
	camera_note.visible = camera_state != &"scanning"


func set_preview(texture: Texture2D) -> void:
	preview.texture = texture


## Connected (or connecting): Disconnect is offered.
func set_connected(on: bool) -> void:
	disconnect_button.visible = on


func set_hosts(hosts: Array) -> void:
	_hosts = []
	hosts_list.clear()
	for entry: Variant in hosts:
		if not entry is Dictionary: continue
		var host: Dictionary = entry
		_hosts.append(host)
		var label := "%s — %s" % [String(host.get("name", "Build device")), String(host.get("city", ""))]
		if bool(host.get("busy", false)): label += " (in use)"
		hosts_list.add_item(label)


func host_entries() -> Array:
	return _hosts.duplicate(true)


## A listed device: ask it to let this headset in when it accepts requests;
## otherwise its address goes to the number pad page.
func _on_host_selected(index: int) -> void:
	if index < 0 or index >= _hosts.size(): return
	var host: Dictionary = _hosts[index]
	hosts_list.deselect_all()
	if bool(host.get("approval", false)):
		approval_requested.emit(host.duplicate())
		return
	address_edit.text = String(host.get("address", ""))
	_port = int(host.get("port", DEFAULT_PORT))
	set_target(&"code")
	show_page(&"code")
	set_status("Type the six-digit pairing code shown on %s." % String(host.get("name", "the Build device")))


func set_target(field: StringName) -> void:
	target = field if field in [&"code", &"address"] else &"code"
	_code_target.set_pressed_no_signal(target == &"code")
	_address_target.set_pressed_no_signal(target == &"address")


## A number pad key: digits, a dot (addresses only) or backspace.
func press_key(key: String) -> void:
	var edit := code_edit if target == &"code" else address_edit
	if key == "⌫":
		edit.text = edit.text.left(maxi(0, edit.text.length()-1))
	elif key == "." and target == &"code":
		return
	elif target != &"code" or edit.text.length() < CODE_LENGTH:
		edit.text += key
	edit.caret_column = edit.text.length()


## Join with the typed address (an optional ":port" suffix) and code.
func request_join() -> void:
	var address := address_edit.text.strip_edges()
	var port := _port
	var colon := address.rfind(":")
	if colon > 0 and address.count(":") == 1:
		var suffix := address.substr(colon+1)
		if suffix.is_valid_int(): port = int(suffix)
		address = address.left(colon)
	var code := code_edit.text.strip_edges()
	if address.is_empty():
		set_status("Type the address shown on the Build device, or go back and choose it from the list.")
		return
	if code.length() != CODE_LENGTH or not code.is_valid_int():
		set_status("Type the six-digit pairing code shown on the Build device.")
		return
	join_requested.emit(address, port, code)
