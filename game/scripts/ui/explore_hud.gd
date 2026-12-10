# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The Explore heads-up display: status, controls hint, transit destination
## choice and the pause panel, laid out in logical UI coordinates. Pointer
## motion for looking around is handled by the Explore session.
class_name ExploreHUD
extends CanvasLayer

signal chrome_changed
signal destination_selected(station_id: int, destination_id: int)
signal resume_requested
signal menu_requested
signal touch_input_canceled
signal recover_requested
signal return_requested
signal recenter_requested
signal camera_view_selected(view_mode: int)
signal settings_requested
signal mods_requested

var navigation: ExploreNavigation
var sensitivity := 1.0
var invert_y := false
var _chrome_top := 0.0
var _chrome_bottom := 0.0
var _layout: DisplayLayout
var _mods_button: Button
var _phone_summary: Label
var _phone_details: Label
var _status_panel: PanelContainer
var _status_scroll: ScrollContainer
var _critical_scroll: ScrollContainer
var _panel: PanelContainer
var _scroll: ScrollContainer
var _actor_label: Label
var _speed_label: Label
var _altitude_label: Label
var _prompt_label: Label
var _message_label: Label
var _objective_label: Label
var _journal_label: Label
var _transit_label: Label
var _destination_picker: OptionButton
var _transit_station := -1
var _destinations: Array = []
var touch_controls: ExploreTouchControls
## The shell's city-name button sits above the active phone summary, beside
## Map/Menu. It does not take height from thumb controls or the expanded map.
var city_name_height := 0.0
var _touch_enabled := false
var _gamepad_active := false
var _suspended := false
var controls := ControlBindings.new()
var _base_actor_text := "Walking"
var _speed_mps := 0.0
var _altitude_metres := 0.0
var _transit_speed_mps := 0.0
var _transit_passenger := false
## Controls hint: shown briefly after entering Explore and after each change
## between walking, driving, flying and riding, and always in the paused panel.
const HINT_MSEC := 8000
var _hint_panel: PanelContainer
var _hint_label: Label
var _panel_hint_label: Label
var _hint_context := ""
var _hint_until_msec := 0
var _mode := 0
var _vehicle_kind := &""
var _resume_button: Button
var _camera_view_picker: OptionButton
## The paused phone panel's Map entry; see `ExploreNavigation.hide_compact`.
var _panel_map_button: Button
var _destination_header: Label
## Full-screen black used for door transitions.
var _fade: ColorRect
var _fade_tween: Tween
var _companion := false

func _ready() -> void:
	_build()
	_reflow()
	show_session(false)

func bind_layout(layout: DisplayLayout) -> void:
	if is_instance_valid(_layout) and _layout.metrics_changed.is_connected(_on_metrics_changed):
		_layout.metrics_changed.disconnect(_on_metrics_changed)
	_layout = layout
	if is_instance_valid(_layout):
		_layout.metrics_changed.connect(_on_metrics_changed)
	_reflow()

## The VR companion shows this HUD on a world panel. It has no Build to
## return to and no desktop settings: leaving goes back to the VR lobby.
func set_companion(on: bool) -> void:
	_companion = on
	for button: Button in find_children("*","Button",true,false):
		if button.text in ["Return to Build","Leave Explore"]: button.text = "Leave Explore" if on else "Return to Build"
		elif button.text == "Control settings": button.visible = not on
	# The headset's controllers move and act; the on-screen sticks and
	# buttons are only for touch screens.
	if is_instance_valid(touch_controls): touch_controls.set_enabled(_touch_enabled and not on)
	if is_instance_valid(_camera_view_picker): _camera_view_picker.visible = not on
	_reflow()

func set_touch_controls_enabled(on: bool) -> void:
	_touch_enabled=on
	if is_instance_valid(touch_controls): touch_controls.set_enabled(on and not _companion)
	_update_hint()
	_reflow()

func clear_touch_input() -> void:
	if is_instance_valid(touch_controls): touch_controls.clear_input()

func set_camera_view(view_mode: int) -> void:
	if not is_instance_valid(_camera_view_picker): return
	_camera_view_picker.select(view_mode)
	_hint_until_msec = Time.get_ticks_msec() + HINT_MSEC
	_update_hint()

## Main calls this before GUI delivery. Fingers that begin on a HUD panel stay
## with that panel and never turn into camera swipes.
func handle_touch_event(event: InputEvent, ui_blocked: bool = false) -> bool:
	if not is_instance_valid(touch_controls): return false
	var at: Vector2 = event.position if event is InputEventScreenTouch or event is InputEventScreenDrag else Vector2.ZERO
	var blocked := ui_blocked or (is_instance_valid(navigation) and navigation.owns_touch(at)) or (_status_panel.visible and _status_panel.get_global_rect().has_point(at)) or (_panel.visible and _panel.get_global_rect().has_point(at))
	return touch_controls.handle_event(event,blocked)

## Insets are logical UI units measured by Main's menu and city-status chrome.
func set_chrome_insets(top: float, bottom: float) -> void:
	var next_top := maxf(0.0, top) if is_finite(top) else 0.0
	var next_bottom := maxf(0.0, bottom) if is_finite(bottom) else 0.0
	var changed := next_top!=_chrome_top or next_bottom!=_chrome_bottom
	_chrome_top = next_top
	_chrome_bottom = next_bottom
	var waiting := is_instance_valid(touch_controls) and touch_controls.is_waiting_for_release()
	_reflow()
	# A taller or shorter menu or footer only moves the controls, and fingers
	# keep what they hold. Input is cancelled only when the controls had to
	# drop their contacts for the new layout.
	if _touch_enabled and changed and not waiting and is_instance_valid(touch_controls) and touch_controls.is_waiting_for_release(): touch_input_canceled.emit()

func show_session(on: bool) -> void:
	visible = on
	if is_instance_valid(navigation):
		set_navigation_expanded(false)
		navigation.set_session_active(on)
	if on:
		_hint_until_msec = Time.get_ticks_msec()+HINT_MSEC
		set_suspended(false)

## `focus_resume` gives Resume keyboard focus so Enter/Space resumes; it is
## off when a modal took the input, so the modal keeps its own focus.
func set_suspended(on: bool, focus_resume: bool = true) -> void:
	var changed := _suspended != on
	_suspended=on
	if is_instance_valid(touch_controls): touch_controls.set_suspended(on)
	if is_instance_valid(_panel):
		_panel.visible = on and not (is_instance_valid(navigation) and navigation.expanded)
	_update_hint()
	_reflow()
	if changed: chrome_changed.emit()
	if on and focus_resume and (not _touch_enabled or _gamepad_active):
		focus_resume_button()


func focus_resume_button() -> void:
	if is_instance_valid(_resume_button) and _resume_button.is_visible_in_tree():
		_resume_button.grab_focus()


func set_gamepad_active(on: bool) -> void:
	if _gamepad_active == on: return
	_gamepad_active = on
	_hint_until_msec = Time.get_ticks_msec() + HINT_MSEC
	_update_hint()

## The one-line controls summary for the current activity, built from the live
## bindings so rebinding keeps it correct.
func controls_hint() -> String:
	if _gamepad_active:
		var interact_pad := InputDevice.pad_label(&"interact")
		var brake_pad := InputDevice.pad_label(&"brake")
		var tail := "%s camera · %s map · %s menu" % [InputDevice.pad_label(&"explore_camera"),
			InputDevice.pad_label(&"explore_map"),InputDevice.pad_label(&"menu")]
		match _hint_context:
			"ride": return "Left stick walk · Right stick look · %s" % tail
			"fly": return "Left stick move · Right stick look · Triggers climb and descend · %s exit (landed) · %s" % [interact_pad,tail]
			"rail": return "Triggers accelerate and reverse · %s brake · %s exit · %s" % [brake_pad,interact_pad,tail]
			"drive": return "Left stick steer · Triggers accelerate and reverse · %s brake · %s exit · %s" % [brake_pad,interact_pad,tail]
		return "Left stick move · Right stick look · %s sprint · %s jump · %s interact · %s weapon · %s swing · %s" % [
			InputDevice.pad_label(&"sprint"),InputDevice.pad_label(&"jump"),interact_pad,
			InputDevice.pad_label(&"next_weapon"),InputDevice.pad_label(&"attack"),tail]
	var interact := controls.caption(&"interact",0)
	var esc := "%s map · Esc menu" % controls.caption(&"explore_map",0)
	if not _companion and not _suspended and is_instance_valid(_camera_view_picker):
		esc = "%s camera (%s) · %s" % [controls.caption(&"explore_camera",0),
			CityExploreCamera3D.VIEW_NAMES[_camera_view_picker.selected],esc]
	match _hint_context:
		"ride":
			return "%s walk · Mouse look · %s" % [_move_caption(),esc]
		"fly":
			return "%s move · Mouse look · %s climb · %s descend · %s exit (landed) · %s" % [_move_caption(),
				controls.caption(&"ascend",0),controls.caption(&"descend",0),interact,esc]
		"drive":
			return "%s/%s throttle · %s/%s steer · %s brake · %s exit · %s" % [controls.caption(&"move_forward",0),
				controls.caption(&"move_back",0),controls.caption(&"move_left",0),controls.caption(&"move_right",0),
				controls.caption(&"brake",0),interact,esc]
		"rail":
			return "%s/%s throttle · %s brake · %s exit · %s" % [controls.caption(&"move_forward",0),
				controls.caption(&"move_back",0),controls.caption(&"brake",0),interact,esc]
	return "%s move · Mouse look · %s sprint · %s jump · %s interact · %s" % [_move_caption(),
		controls.caption(&"sprint",0),controls.caption(&"jump",0),interact,esc]

func _move_caption() -> String:
	var keys := PackedStringArray()
	var single := true
	for action: StringName in [&"move_forward",&"move_left",&"move_back",&"move_right"]:
		var key := controls.caption(action,0)
		single = single and key.length() == 1
		keys.append(key)
	return "".join(keys) if single else "/".join(keys)

func _current_hint_context() -> String:
	if _transit_passenger and _mode == ExploreActorProfile.Mode.WALK: return "ride"
	if _mode == ExploreActorProfile.Mode.FLY: return "fly"
	if _mode == ExploreActorProfile.Mode.DRIVE:
		return "rail" if CityTrafficCatalog.domain(_vehicle_kind) == &"rail" else "drive"
	return "walk"

## Restart the hint on a change of activity and refresh its labels. Touch play
## has its own on-screen controls, so keyboard hints stay hidden there.
func _update_hint() -> void:
	if not is_instance_valid(_hint_label): return
	var context := _current_hint_context()
	if context != _hint_context:
		_hint_context = context
		_hint_until_msec = Time.get_ticks_msec()+HINT_MSEC
	var show_hint := not _touch_enabled or _gamepad_active
	var timed := show_hint and not _suspended and Time.get_ticks_msec() < _hint_until_msec
	var paused := show_hint and _suspended
	# Captions are only formatted while a hint is actually on screen.
	var text := controls_hint() if timed or paused else ""
	var moved := _set_label_text(_hint_label,text) if timed else false
	moved = _set_visible(_hint_panel,timed) or moved
	if paused: _set_label_text(_panel_hint_label,text)
	_set_visible(_panel_hint_label,show_hint)
	if moved: _place_hint()

func _place_hint() -> void:
	if not is_instance_valid(_hint_panel) or not _hint_panel.visible: return
	var available := _usable_rect()
	var width := minf(640.0,maxf(0.0,available.size.x-16.0))
	_hint_label.custom_minimum_size.x = maxf(0.0,width-UITheme.MARGIN*2.0)
	_hint_label.size.x = _hint_label.custom_minimum_size.x
	_hint_panel.size = Vector2(width,0)
	_hint_panel.position = Vector2(available.position.x+(available.size.x-width)*.5,available.end.y-8.0-_hint_panel.size.y)

func set_status(status: Dictionary) -> void:
	if not is_instance_valid(_actor_label): return
	# The journal arrives most recent first: the tracked line is the active
	# objective of the job last started or last moved on.
	var journal: Array = status.get("objectives",[])
	var tracked := ""
	var lines := PackedStringArray()
	for objective: Dictionary in journal:
		if tracked.is_empty() and objective.status == "active": tracked = String(objective.text).replace("\n"," ").replace("\r"," ")
		lines.append("%s: %s" % [String(objective.status).capitalize(),String(objective.text)])
	var changed := _set_label_text(_objective_label,tracked)
	changed = _set_visible(_objective_label,not tracked.is_empty()) or changed
	_set_label_text(_journal_label,"Journal\n"+"\n".join(lines))
	_set_visible(_journal_label,not lines.is_empty())
	if not is_instance_valid(_actor_label):
		return
	var mode := clampi(int(status.get("mode", 0)), 0, 2)
	if is_instance_valid(touch_controls): touch_controls.set_mode(mode)
	_base_actor_text = ["Walking", "Driving", "Flying"][mode]
	var kind := StringName(status.get("vehicle",""))
	_mode = mode
	_vehicle_kind = kind
	_update_hint()
	if not kind.is_empty(): _base_actor_text = CityTrafficCatalog.display_name(kind)
	_speed_mps = maxf(0.0, float(status.get("speed", 0.0))) * ExploreActorProfile.METRES_PER_TILE
	_altitude_metres = maxf(0.0, float(status.get("altitude", 0.0))) * ExploreActorProfile.METRES_PER_TILE
	# Passenger text belongs to the transit status. Keep it between the
	# controller's paired updates instead of flipping to Walking every tick.
	if not _transit_passenger or mode != ExploreActorProfile.Mode.WALK:
		changed = _set_label_text(_actor_label,_base_actor_text) or changed
		changed = _set_label_text(_speed_label,"Speed: " + MeasurementUnits.speed_text(_speed_mps)) or changed
	changed = _set_label_text(_altitude_label,"Altitude: " + MeasurementUnits.short_text(_altitude_metres)) or changed
	changed = _set_visible(_altitude_label,mode == ExploreActorProfile.Mode.FLY) or changed
	changed = _set_label_text(_prompt_label,_touch_caption(str(status.get("prompt", "")))) or changed
	changed = _set_label_text(_message_label,str(status.get("message", ""))) or changed
	changed = _set_visible(_prompt_label,not _prompt_label.text.is_empty()) or changed
	changed = _set_visible(_message_label,not _message_label.text.is_empty()) or changed
	changed = _set_visible(_status_scroll,_message_label.visible) or changed
	if changed: _reflow()

func refresh_measurements() -> void:
	if not is_instance_valid(_speed_label): return
	var speed := _transit_speed_mps if _transit_passenger else _speed_mps
	var changed := _set_label_text(_speed_label, "Speed: " + MeasurementUnits.speed_text(speed))
	changed = _set_label_text(_altitude_label, "Altitude: " + MeasurementUnits.short_text(_altitude_metres)) or changed
	navigation.refresh_measurements()
	if changed: _reflow()

static func _set_label_text(label: Label, text: String) -> bool:
	if label.text == text: return false
	label.text = text
	return true

static func _set_visible(control: Control, on: bool) -> bool:
	if control.visible == on: return false
	control.visible = on
	return true

func _build() -> void:
	_status_panel = UIFactory.make_panel()
	_status_panel.name = "ExploreStatus"
	add_child(_status_panel)
	# Captured movement cannot scroll: keep actor metrics and the E action outside
	# the message viewport. Only optional, potentially long feedback scrolls.
	var status_column := VBoxContainer.new()
	status_column.name = "ExploreCriticalStatus"
	status_column.add_theme_constant_override("separation", 4)
	status_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_critical_scroll = ScrollContainer.new()
	_critical_scroll.name = "PhoneStatusScroll"
	_critical_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_critical_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_critical_scroll.follow_focus = true
	_status_panel.add_child(_critical_scroll)
	_critical_scroll.add_child(status_column)
	_actor_label = UIFactory.make_section_header("Walking")
	_speed_label = UIFactory.make_label("Speed: " + MeasurementUnits.speed_text(0.0))
	_altitude_label = UIFactory.make_label("Altitude: " + MeasurementUnits.short_text(0.0))
	_prompt_label = UIFactory.make_label("")
	for label in [_actor_label, _speed_label, _altitude_label, _prompt_label]:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		status_column.add_child(label)
	_status_scroll = ScrollContainer.new()
	_status_scroll.name = "ExploreStatusScroll"
	_status_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_status_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_status_scroll.follow_focus = true
	status_column.add_child(_status_scroll)
	_objective_label = UIFactory.make_label("",UITheme.FONT_SMALL)
	_objective_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_objective_label.max_lines_visible = 2
	_objective_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_objective_label.clip_text = true
	_objective_label.custom_minimum_size.y = UITheme.FONT_SMALL*2.0+8.0
	_critical_scroll.get_child(0).add_child(_objective_label)
	_message_label = UIFactory.make_label("")
	_message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_scroll.add_child(_message_label)
	_phone_summary = UIFactory.make_label("",UITheme.FONT_SMALL)
	_phone_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_phone_summary.max_lines_visible = 4
	_phone_summary.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_phone_summary.clip_text = false
	_phone_summary.hide()
	_status_panel.add_child(_phone_summary)
	_status_panel.minimum_size_changed.connect(_reflow)
	_panel = UIFactory.make_panel()
	_panel.name = "ExplorePanel"
	add_child(_panel)
	_scroll = ScrollContainer.new()
	_scroll.name = "ExploreControlsScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.follow_focus = true
	_panel.add_child(_scroll)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", UITheme.VSEP)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(column)
	column.add_child(UIFactory.make_section_header("Explore"))
	for row in [["Resume", "resume_requested"], ["Recover", "recover_requested"],
		["Return to Build", "return_requested"]]:
		var button := UIFactory.make_button(row[0])
		button.pressed.connect(func() -> void: emit_signal(row[1]))
		column.add_child(button)
		if row[0] == "Resume":
			_resume_button = button
			_panel_map_button = UIFactory.make_button("Map")
			_panel_map_button.name = "ExplorePanelMap"
			_panel_map_button.pressed.connect(func() -> void:
				if is_instance_valid(navigation): navigation.toggle_requested.emit())
			_panel_map_button.hide()
			column.add_child(_panel_map_button)
	var camera_row := HBoxContainer.new()
	camera_row.add_theme_constant_override("separation", UITheme.VSEP)
	column.add_child(camera_row)
	_camera_view_picker = OptionButton.new()
	_camera_view_picker.name = "ExploreCameraView"
	_camera_view_picker.theme = UITheme.control_theme()
	_camera_view_picker.custom_minimum_size.y = 44
	_camera_view_picker.fit_to_longest_item = false
	_camera_view_picker.clip_text = true
	_camera_view_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_camera_view_picker.size_flags_stretch_ratio = 2.0
	for caption: String in CityExploreCamera3D.VIEW_NAMES:
		_camera_view_picker.add_item("Camera · " + caption.trim_suffix(" follow"))
	_camera_view_picker.select(CityExploreCamera3D.ViewMode.STANDARD)
	_camera_view_picker.item_selected.connect(func(index: int) -> void: camera_view_selected.emit(index))
	_camera_view_picker.visible = not _companion
	camera_row.add_child(_camera_view_picker)
	var reset_camera := UIFactory.make_button("Reset camera")
	reset_camera.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reset_camera.pressed.connect(func() -> void: recenter_requested.emit())
	camera_row.add_child(reset_camera)
	_phone_details = UIFactory.make_label("",UITheme.FONT_SMALL)
	_phone_details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_phone_details.hide()
	column.add_child(_phone_details)
	_panel_hint_label = UIFactory.make_label("",UITheme.FONT_SMALL)
	_panel_hint_label.name = "ExplorePanelControlsHint"
	_panel_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_panel_hint_label)
	_journal_label = UIFactory.make_label("",UITheme.FONT_SMALL)
	_journal_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_journal_label)
	column.move_child(_journal_label,2)
	_transit_label = UIFactory.make_label("",UITheme.FONT_SMALL)
	_transit_label.name = "TransitStatus"
	_transit_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_column.add_child(_transit_label)
	_destination_header = UIFactory.make_section_header("Destination")
	_destination_header.name = "TransitDestinationHeader"
	column.add_child(_destination_header)
	_destination_header.hide()
	_destination_picker = OptionButton.new()
	_destination_picker.name = "TransitDestination"
	_destination_picker.custom_minimum_size.y = 44
	_destination_picker.fit_to_longest_item = false
	_destination_picker.theme = UITheme.control_theme()
	_destination_picker.item_selected.connect(func(index: int) -> void:
		destination_selected.emit(_transit_station,int(_destination_picker.get_item_metadata(index))))
	column.add_child(_destination_picker)
	_destination_picker.hide()
	_destination_picker.tooltip_text="Choose your destination while waiting at a station."
	var settings := UIFactory.make_button("Control settings")
	settings.pressed.connect(func() -> void: settings_requested.emit())
	column.add_child(settings)
	_mods_button = UIFactory.make_button("Explore Mods")
	_mods_button.name = "ExploreMods"
	_mods_button.pressed.connect(func() -> void: mods_requested.emit())
	column.add_child(_mods_button)
	touch_controls=ExploreTouchControls.new()
	touch_controls.name="ExploreTouchControls"
	add_child(touch_controls)
	touch_controls.set_enabled(_touch_enabled)
	touch_controls.menu_requested.connect(func() -> void: menu_requested.emit())
	_hint_panel = UIFactory.make_panel()
	_hint_panel.name = "ExploreControlsHint"
	_hint_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_hint_panel)
	_hint_label = UIFactory.make_label("",UITheme.FONT_SMALL)
	_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint_panel.add_child(_hint_label)
	_hint_panel.hide()
	navigation = ExploreNavigation.new()
	navigation.name = "ExploreNavigation"
	add_child(navigation)
	_update_hint()

## Fade to black over half of `seconds`, call `midpoint`, then fade back in.
func fade_through(midpoint: Callable, seconds: float = .3) -> void:
	cancel_fade()
	if seconds<=0.0 or not is_inside_tree():
		midpoint.call()
		return
	if not is_instance_valid(_fade):
		_fade = ColorRect.new()
		_fade.name = "ExploreDoorFade"
		_fade.color = Color.BLACK
		_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
		add_child(_fade)
	move_child(_fade,get_child_count()-1)
	_fade.modulate.a = 0.0
	_fade.show()
	_fade_tween = create_tween()
	_fade_tween.tween_property(_fade,"modulate:a",1.0,seconds*.5)
	_fade_tween.tween_callback(midpoint)
	_fade_tween.tween_property(_fade,"modulate:a",0.0,seconds*.5)
	_fade_tween.tween_callback(_fade.hide)

func cancel_fade() -> void:
	if _fade_tween != null: _fade_tween.kill()
	_fade_tween = null
	if is_instance_valid(_fade): _fade.hide()

func _touch_caption(caption: String) -> String:
	var action := "Bottom button" if _gamepad_active else ("Interact" if _touch_enabled else controls.caption(&"interact"))
	return caption.replace("F to ", action + " to ")

func _on_metrics_changed(_metrics: Dictionary) -> void:
	clear_touch_input()
	if _touch_enabled: touch_input_canceled.emit()
	_reflow()

func _usable_rect() -> Rect2:
	var available := _layout.logical_rect() if is_instance_valid(_layout) else Rect2(0, 0, 1280, 800)
	var reserved_top := minf(_chrome_top, maxf(0.0, available.size.y - 80.0))
	var reserved_bottom := minf(_chrome_bottom, maxf(0.0, available.size.y - reserved_top - 80.0))
	available.position.y += reserved_top
	available.size.y -= reserved_top + reserved_bottom
	return available

func _phone_status_text(full: bool = false) -> String:
	var lines := PackedStringArray()
	if full or _mode != ExploreActorProfile.Mode.WALK or _transit_passenger:
		lines.append(_actor_label.text + " · " + _speed_label.text.trim_prefix("Speed: "))
	if _mode == ExploreActorProfile.Mode.FLY: lines.append(_altitude_label.text)
	if not full and _transit_passenger and _transit_label.visible:
		var transit_lines := _transit_label.text.split("\n")
		for line: String in transit_lines:
			if line.begins_with("Doors:"): lines.append(line)
		for line: String in transit_lines:
			if line.begins_with("Next:"): lines.append(line)
	else:
		for label: Label in [_prompt_label,_transit_label,_message_label,_objective_label]:
			if label.visible and not label.text.is_empty():
				var text := label.text
				if not full: text = text.replace("Interact to ","Interact: ").replace("nearby vehicle","vehicle")
				lines.append(text)
	return "\n".join(lines)

func mods_available() -> bool:
	var platform := String(_layout.metrics.get("platform_name","")) if is_instance_valid(_layout) else ""
	if platform.is_empty(): platform = OS.get_name()
	return ExploreLuaBridge.supported_environment(platform,OS.has_feature("x86_64"))

func _reflow() -> void:
	if not is_instance_valid(_panel) or not is_instance_valid(_status_panel):
		return
	_mods_button.visible = mods_available() and not _companion
	var available := _usable_rect()
	_place_hint()
	if is_instance_valid(touch_controls): touch_controls.set_usable_rect(available)
	var margin := 8.0
	var phone := _touch_enabled and is_instance_valid(_layout) and DisplayLayout.is_phone(_layout.metrics)
	touch_controls.set_phone_layout(phone)
	if is_instance_valid(navigation):
		navigation.phone_layout = phone
		var hide_compact := phone and _suspended
		if navigation.hide_compact != hide_compact:
			navigation.hide_compact = hide_compact
			navigation._refresh_visibility()
	if is_instance_valid(_panel_map_button): _panel_map_button.visible = phone and _suspended
	_critical_scroll.visible = not phone
	_phone_summary.visible = phone
	_phone_details.visible = phone and _suspended
	var mobile_touch := _touch_enabled and is_instance_valid(_layout) and bool(_layout.metrics.get("mobile",false))
	var summary := _phone_status_text() if mobile_touch else ""
	if phone:
		_set_label_text(_phone_summary,summary)
		_set_label_text(_phone_details,_phone_status_text(true)+"\nMove with the pad. Drag the open world to look.")
	var map_open := is_instance_valid(navigation) and navigation.expanded
	# The walking avatar already shows its mode. Report prompts and changes
	# as soon as they arrive. Tablets also keep their live walking speed.
	var idle_walk := mobile_touch and not _suspended and summary.is_empty() and (phone or is_zero_approx(_speed_mps))
	_status_panel.visible = not map_open and not idle_walk and not (phone and _suspended)
	_critical_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if phone else ScrollContainer.SCROLL_MODE_DISABLED
	# Put the current interaction directly after actor identity on phones;
	# metrics and longer transit feedback remain in the same touch scroll.
	var status_column := _actor_label.get_parent()
	status_column.move_child(_prompt_label,1 if phone else 3)
	_status_panel.position = available.position + Vector2(margin, margin)
	if not _suspended: _status_panel.position.y += city_name_height
	# Hidden controls do not consume the captured player's critical status space.
	var status_height := minf(150.0, maxf(0.0, available.size.y - margin * 2.0))
	var status_width := minf(330.0, available.size.x * .39)
	if _touch_enabled:
		# Portrait uses a readable compact summary above both thumbs. The
		# suspended menu starts below it, leaving Resume visible immediately.
		status_width=minf(330.0,maxf(200.0,available.size.x-128.0))
		status_height=minf(status_height,maxf(0.0,available.size.y-200.0))
		if phone:
			status_height = minf(150.0,maxf(44.0,available.size.y-180.0))
	# Wrapped labels need the intended content width before their minimum height
	# is queried; otherwise their first layout can count one character per line.
	for label in [_actor_label, _speed_label, _altitude_label, _prompt_label, _transit_label]:
		label.size.x = maxf(0.0,status_width - UITheme.MARGIN * 2.0)
		# Godot 4.7 defers reshaping after resize; refresh the text minimum now
		# so the parent card never retains its initial one-character line height.
		label.get_minimum_size()
	# Without a scrolling message the card fits its lines instead of leaving
	# an empty band below them.
	if not _status_scroll.visible:
		var status_style := _status_panel.get_theme_stylebox(&"panel")
		var status_chrome := status_style.get_minimum_size().y if status_style != null else 0.0
		status_height = minf(status_height,maxf(44.0,(status_column as Control).get_combined_minimum_size().y+status_chrome))
	if phone:
		var face := UITheme.window_stylebox()
		face.set_content_margin_all(6)
		_status_panel.add_theme_stylebox_override("panel",face)
		status_width = maxf(100,available.size.x-172)
		if available.size.x>=600: status_width=minf(360,status_width)
		_phone_summary.size.x = status_width-12
		_phone_summary.get_minimum_size()
		var font := _phone_summary.get_theme_font("font")
		var line_height := font.get_height(_phone_summary.get_theme_font_size("font_size"))
		var line_count := mini(4,maxi(1,_phone_summary.get_line_count()))
		status_height = ceilf(line_height*line_count + _phone_summary.get_theme_constant("line_spacing")*maxi(0,line_count-1))+12
		_phone_summary.custom_minimum_size.y = status_height-12
	else:
		_status_panel.add_theme_stylebox_override("panel",UITheme.window_stylebox())
	_status_panel.size = Vector2(status_width, status_height)
	var status_rect := _status_panel.get_rect() if _status_panel.visible else Rect2()
	if is_instance_valid(navigation):
		navigation.apply_layout(available,status_rect,_touch_enabled)
		if _touch_enabled and is_instance_valid(touch_controls._look_label):
			touch_controls._look_label.visible = not phone and not _suspended and not touch_controls._look_label.get_rect().intersects(navigation._compact.get_rect())
	if is_instance_valid(touch_controls): touch_controls.set_status_rect(status_rect)
	var width := minf(390.0, available.size.x - margin * 2.0)
	# The paused panel is as tall as its content, up to the usable height;
	# only what does not fit scrolls.
	var height := minf(_panel_content_height(width), available.size.y - margin * 2.0)
	if _touch_enabled:
		panel_touch_reflow(available,margin,width,height)
		return
	var panel_position := available.position + (available.size - Vector2(width, height)) * .5
	if Rect2(panel_position, Vector2(width, height)).intersects(status_rect):
		var below_height := available.end.y - margin - status_rect.end.y - margin
		var heading := _scroll.get_child(0).get_child(0) as Label
		var resume_height := heading.get_combined_minimum_size().y + UITheme.VSEP + 44.0 + UITheme.MARGIN * 2.0
		if below_height >= resume_height:
			panel_position.y = status_rect.end.y + margin
			height = minf(below_height,_panel_content_height(width))
		else:
			# A wrapped Main footer can leave only 185 logical units. Beside the
			# critical status, Resume retains its full 44-unit target and controls
			# scroll independently without pushing flight instructions offscreen.
			panel_position = Vector2(status_rect.end.x + margin, available.position.y + margin)
			width = available.end.x - margin - panel_position.x
	_scroll.custom_minimum_size = Vector2(width - UITheme.MARGIN * 2.0, minf(height - UITheme.MARGIN * 2.0, 100.0))
	_panel.position = panel_position
	_panel.size = Vector2(width, height)

## Full height of the paused panel's column at `width`, with wrapped labels
## measured at the column's width.
func _panel_content_height(width: float) -> float:
	var column := _scroll.get_child(0) as Control
	var inner := maxf(0.0,width - UITheme.MARGIN * 2.0)
	for child: Node in column.get_children():
		if child is Label and (child as Label).autowrap_mode != TextServer.AUTOWRAP_OFF: (child as Label).size.x = inner
	var chrome := 0.0
	var style := _panel.get_theme_stylebox(&"panel")
	if style != null: chrome = style.get_minimum_size().y
	return column.get_combined_minimum_size().y + chrome

func panel_touch_reflow(available: Rect2, margin: float, width: float, height: float) -> void:
	var top := _status_panel.get_rect().end.y+margin if _status_panel.visible else available.position.y+margin
	var room := maxf(0.0,available.end.y-margin-top)
	height=minf(height,room)
	# Usable iPad portrait and narrow canvases have room below status. On
	# exceptionally short canvases use the right column, as on desktop.
	var at := Vector2(available.position.x+(available.size.x-width)*.5,top)
	if room<100.0:
		at=Vector2(_status_panel.get_rect().end.x+margin,available.position.y+64.0)
		width=maxf(0.0,available.end.x-margin-at.x)
		height=maxf(0.0,available.end.y-margin-at.y)
	_scroll.custom_minimum_size=Vector2(maxf(0.0,width-UITheme.MARGIN*2.0),minf(maxf(0.0,height-UITheme.MARGIN*2.0),100.0))
	_panel.position=at
	_panel.size=Vector2(width,height)

func set_transit_status(status: Dictionary) -> void:
	if not is_instance_valid(_transit_label): return
	var show_transit := _mode == ExploreActorProfile.Mode.WALK and bool(status.get("nearby",true))
	var text := str(status.get("message","")) if bool(status.get("message_literal",false)) else _touch_caption(str(status.get("message","")))
	if not show_transit: text=""
	if text==_prompt_label.text or text==_touch_caption(str(status.get("elevator_prompt",""))): text=""
	var actor_text := _base_actor_text
	var was_passenger := _transit_passenger
	# Only a walker rides as a passenger; a driver or pilot keeps their own
	# vehicle's name and speed even while a service train is nearby.
	_transit_passenger = bool(status.get("passenger",false)) and _mode == ExploreActorProfile.Mode.WALK
	_transit_speed_mps = maxf(0.0, float(status.get("speed_mps", 0.0)))
	if _transit_passenger:
		actor_text = "Riding subway" if status.get("transit_kind","")=="subway" else "Riding train"
		var doors := str(status.get("door_state",status.get("doors","closed")))
		if doors == "boarding": doors = "open"
		elif doors in ["departing","approaching","braking"]: doors = "closed"
		var current := str(status.get("current_stop",""))
		# The final stop shares the Next line, so compact ride status keeps its height.
		var next_stop := str(status.get("next_stop",""))
		var final_stop := str(status.get("destination",""))
		if not final_stop.is_empty() and final_stop != next_stop: next_stop += " · To: "+final_stop
		text = ("At: %s\n" % current if not current.is_empty() else "")+"Next: %s\nDoors: %s" % [next_stop,doors]
		if doors=="open":
			var seconds := int(status.get("departure_seconds",-1))
			if bool(status.get("doorway_blocked",false)): text+=" · Keep doorway clear"
			elif seconds>=0: text+=" · Departs in %ds" % seconds
	elif show_transit and int(status.get("station_id",-1)) >= 0 and (status.get("destinations",[]) as Array).size() > 1 \
			and bool(status.get("can_choose_destination",true)):
		# Waiting on a platform: name the chosen service and how to change it.
		var chosen := _destination_name(status)
		if not chosen.is_empty():
			var line := "To: %s — %s to change" % [chosen,InputDevice.pad_label(&"menu") if _gamepad_active else ("Menu" if _touch_enabled else "Esc")]
			text = line if text.is_empty() else text+"\n"+line
	_update_hint()
	var changed := _set_label_text(_actor_label,actor_text)
	if _transit_passenger or was_passenger:
		var speed := _transit_speed_mps if _transit_passenger else _speed_mps
		changed = _set_label_text(_speed_label,"Speed: " + MeasurementUnits.speed_text(speed)) or changed
	changed = _set_label_text(_transit_label,text) or changed
	changed = _set_visible(_transit_label,not text.is_empty()) or changed
	var destinations: Array = status.get("destinations",[]) if show_transit else []
	var station := int(status.get("station_id",-1))
	if destinations != _destinations or station != _transit_station:
		changed = true
		_destinations = destinations.duplicate(true)
		_transit_station = station
		_destination_picker.clear()
		for destination: Dictionary in destinations:
			_destination_picker.add_item(str(destination.get("name","Station")))
			_destination_picker.set_item_metadata(_destination_picker.item_count-1,int(destination.get("id",-1)))
	changed = _set_visible(_destination_picker,destinations.size()>1) or changed
	changed = _set_visible(_destination_header,destinations.size()>1) or changed
	_destination_picker.disabled=not bool(status.get("can_choose_destination",not bool(status.get("passenger",false))))
	var selected := int(status.get("selected_destination",-1))
	for index: int in _destination_picker.item_count:
		if int(_destination_picker.get_item_metadata(index))==selected:
			_destination_picker.select(index)
			break
	if changed: _reflow()

static func _destination_name(status: Dictionary) -> String:
	var selected := int(status.get("selected_destination",-1))
	for destination: Variant in status.get("destinations",[]):
		if destination is Dictionary and int(destination.get("id",-1)) == selected:
			return str(destination.get("name",""))
	return str(status.get("destination",""))

func set_navigation_expanded(on: bool) -> void:
	if not is_instance_valid(navigation): return
	var changed := navigation.expanded != on
	touch_controls.set_session_active(visible and not on)
	navigation.set_expanded(on)
	_panel.visible = _suspended and not on
	_status_panel.visible = not on
	_reflow()
	if changed: chrome_changed.emit()
