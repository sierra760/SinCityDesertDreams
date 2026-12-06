# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Stadium broadcast and its input capture. All game state belongs to this
## visit. The host releases the city and restores the walker when it closes.
extends Control

signal closed

const Match := preload("res://scripts/exploration/stadium/bankline_match.gd")
const Court := preload("res://scripts/exploration/stadium/bankline_court.gd")
const CourtSounds := preload("res://scripts/exploration/stadium/zorvek_sounds.gd")
const Audience := preload("res://scripts/exploration/stadium/stadium_audience.gd")
const COURT_LEVELS := {&"roll": -12.0, &"bank": -5.0, &"dive": -9.0, &"block": -5.0,
	&"save": -4.0, &"goal": -4.0, &"whistle": -9.0, &"fumble": -9.0}
const Platform := preload("res://scripts/platform/mobile_platform.gd")
const INK := Color("#102623")
const TEXT := Color("#f7ecd6")
const MUTED := Color("#b8c8b8")
const GATE_POINTS := "Wide gate +1  ·  Narrow gate +2"

var match_state := Match.new()
var _court: Court
var _content: VBoxContainer
var _header: HBoxContainer
var _title: Label
var _scoreboard: HBoxContainer
var _feedback: BoxContainer
var _compact_landscape := false
var _screen: Control
var _top_band: ColorRect
var _bottom_band: ColorRect
var _instructions: Label
var _score_left: Label
var _score_right: Label
var _round: Label
var _call: Label
var _left: Button
var _right: Button
var _roll: Button
var _leave: Button
var _rematch: Button
var _power: ProgressBar
var _release_band: ColorRect
var _audio: GameAudio
var _layout: DisplayLayout
var _held: Dictionary = {}
var _touch_actions: Dictionary = {}
var _roller := ""
var _stick := 0.0
var _pad_device := -1
var _gamepad_hints := false
var _touch_presentation := false
var _opened := false
var _focused := true
var _held_by_host := false
var _rendered_phase := -1
var _rendered_possession := -1
var _rendered_bank := false
var _rendered_fumble := false
var _rendered_dive_ready := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	set_process(false)
	set_process_input(false)
	get_window().focus_exited.connect(_lose_focus)
	get_window().focus_entered.connect(func() -> void: _focused = true)
	Input.joy_connection_changed.connect(_on_gamepad_connection_changed)
	_build_chrome()
	match_state.play_cue.connect(_on_court_cue)


func open(layout: DisplayLayout, court: Court, touch_controls: bool, gamepad: bool, audio: GameAudio) -> void:
	_layout = layout
	_layout.metrics_changed.connect(_fit_layout)
	_opened = true
	_focused = DisplayServer.get_name() == "headless" or get_window().has_focus()
	_court = court
	_audio = audio
	if is_instance_valid(_audio): CourtSounds.prepare()
	_gamepad_hints = gamepad
	_touch_presentation = touch_controls or Platform.uses_touch()
	if _touch_presentation:
		for button: Button in [_left, _right, _roll, _leave, _rematch]:
			button.custom_minimum_size.y = 44.0
	_fit_layout()
	_start_match()
	show()
	set_process_input(true)
	set_process(true)


func close() -> void:
	if not _opened: return
	_opened = false
	_clear_input()
	hide()
	set_process_input(false)
	set_process(false)
	closed.emit()
	queue_free()


func set_held(value: bool) -> void:
	_held_by_host = value
	if value: _clear_input()


func _lose_focus() -> void:
	_focused = false
	_clear_input()


func _clear_input() -> void:
	_held.clear()
	_touch_actions.clear()
	_stick = 0.0
	_pad_device = -1
	_roller = ""
	match_state.cancel_charge()


func _start_match() -> void:
	_clear_input()
	match_state.reset(Time.get_ticks_usec())
	_rendered_phase = -1
	_court.draw_match(match_state, 0)
	_present_state()
	_power.value = 0.0
	_on_court_cue(&"whistle")


func _on_court_cue(cue: StringName) -> void:
	if not _opened: return
	var cheers := cue == &"goal" or cue == &"save"
	if cheers:
		var spectators := _court.get_node_or_null("Spectators") as Audience
		if is_instance_valid(spectators): spectators.cheer()
	if not is_instance_valid(_audio): return
	var sound := &"block" if cue in [&"save", &"fumble"] else cue
	_audio.play_stream(StringName("zorvek_" + String(cue)), CourtSounds.get_stream(sound),
		float(COURT_LEVELS[cue]), 0.67 if cue == &"fumble" else 1.0)
	if cheers: _audio.play(&"crowd_cheer", -13.0 if cue == &"goal" else -16.0, 1.0, 0.65)


func _build_chrome() -> void:
	_top_band = ColorRect.new()
	_bottom_band = ColorRect.new()
	for band: ColorRect in [_top_band, _bottom_band]:
		band.color = INK
		band.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(band)
	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 6)
	add_child(_content)

	_header = HBoxContainer.new()
	_header.add_theme_constant_override("separation", 10)
	_content.add_child(_header)
	_title = _label("Zorvek", 21, TEXT)
	_title.add_theme_font_override("font", UITheme.DISPLAY_FONT)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_header.add_child(_title)
	_leave = _button("Leave match")
	_leave.pressed.connect(close)
	_header.add_child(_leave)

	_scoreboard = HBoxContainer.new()
	_scoreboard.add_theme_constant_override("separation", 8)
	_scoreboard.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.add_child(_scoreboard)
	_score_left = _label("", 21, Court.PLAYER)
	_score_right = _label("", 21, Court.COMPUTER)
	_score_left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_score_right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_score_right.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_round = _label("", 15, MUTED)
	_round.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for item in [_score_left, _round, _score_right]: _scoreboard.add_child(item)

	_screen = Control.new()
	_screen.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_content.add_child(_screen)
	_screen.item_rect_changed.connect(_frame_court)

	_feedback = BoxContainer.new()
	_feedback.vertical = true
	_feedback.add_theme_constant_override("separation", 6)
	_content.add_child(_feedback)
	_call = _label("", 18, TEXT)
	_call.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_feedback.add_child(_call)
	_instructions = _label("", 14, MUTED)
	_instructions.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_instructions.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_instructions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_instructions.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_feedback.add_child(_instructions)

	_power = ProgressBar.new()
	_power.custom_minimum_size.y = 5
	_power.max_value = 1.0
	_power.show_percentage = false
	_power.add_theme_stylebox_override("background", _style(Color("#2e4c44")))
	_power.add_theme_stylebox_override("fill", _style(Court.PLAYER))
	_content.add_child(_power)
	_release_band = ColorRect.new()
	_release_band.color = Color(Court.GOLD, 0.48)
	_release_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power.add_child(_release_band)
	_release_band.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_release_band.anchor_left = Match.RELEASE_BAND

	var controls := HBoxContainer.new()
	controls.alignment = BoxContainer.ALIGNMENT_CENTER
	controls.add_theme_constant_override("separation", 8)
	_content.add_child(controls)
	_left = _button("← Left")
	_right = _button("Right →")
	_roll = _button("Hold to roll")
	for action: Button in [_left, _roll, _right]:
		action.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		controls.add_child(action)
	_bind_button(_left, &"left")
	_bind_button(_right, &"right")
	_bind_button(_roll, &"roll")
	_rematch = _button("Play again")
	_rematch.hide()
	_rematch.pressed.connect(_start_match)
	controls.add_child(_rematch)


func _fit_layout(_metrics: Dictionary = {}) -> void:
	var safe := _layout.logical_rect().grow(-10)
	var compact := safe.size.x >= 480 and safe.size.x >= 1.4 * safe.size.y and safe.size.y < 435
	if compact != _compact_landscape:
		_compact_landscape = compact
		_title.visible = not compact
		var score_parent: BoxContainer = _header if compact else _content
		_scoreboard.reparent(score_parent, false)
		score_parent.move_child(_scoreboard, 1)
		_feedback.vertical = not compact
		_feedback.add_theme_constant_override("separation", 12 if compact else 6)
		_content.add_theme_constant_override("separation", 4 if compact else 6)
	_present_state()
	_instructions.custom_minimum_size.y = 34 if safe.size.x < 455 else 18
	_content.position = safe.position
	_content.size = safe.size
	# Wrapping and reparenting can change the minimum size one layout pass later.
	_fit_after_minimum_size.call_deferred()


func _fit_after_minimum_size() -> void:
	_content.size = _layout.logical_rect().grow(-10).size
	_frame_court()


func _frame_court() -> void:
	if not is_instance_valid(_court): return
	var stage := _screen.get_global_rect()
	var bounds: Rect2 = _layout.metrics.get("full_logical_rect", get_viewport_rect())
	_top_band.size = Vector2(size.x, maxf(0.0, stage.position.y))
	_bottom_band.position = Vector2(0, stage.end.y)
	_bottom_band.size = Vector2(size.x, maxf(0.0, size.y - stage.end.y))
	_court.fit_camera(stage, bounds)


func _label(caption: String, font_size: int, color: Color) -> Label:
	return UIFactory.make_label(caption, font_size, color)


func _button(caption: String) -> Button:
	var button := UIFactory.make_button(caption)
	button.custom_minimum_size = Vector2(0, 44 if Platform.uses_touch() else 31)
	for property: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color"]:
		button.add_theme_color_override(property, TEXT)
	button.add_theme_color_override("font_disabled_color", MUTED.darkened(0.22))
	button.add_theme_stylebox_override("disabled", _style(Color("#1b302a")))
	button.add_theme_stylebox_override("normal", _style(Color("#24413a")))
	button.add_theme_stylebox_override("hover", _style(Color("#35584d")))
	button.add_theme_stylebox_override("pressed", _style(Color("#4e6852")))
	return button


func _style(color: Color) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.set_corner_radius_all(4)
	box.content_margin_left = 10
	box.content_margin_right = 10
	return box


func _bind_button(button: Button, action: StringName) -> void:
	# Keyboard and gamepad actions are read directly, so arrows can steer
	# while the shot button stays held. Touch inputs retain separate fingers.
	button.focus_mode = Control.FOCUS_NONE
	var source := "button_" + String(action)
	button.button_down.connect(_action.bind(action, source, true))
	button.button_up.connect(_action.bind(action, source, false))


func _action(action: StringName, source: String, pressed: bool) -> void:
	if not _focused or _held_by_host: return
	if action != &"roll":
		if pressed: _held[source] = action
		else: _held.erase(source)
		return
	if pressed:
		if match_state.try_dive(_axis()): return
		if _can_roll() and _roller.is_empty():
			_roller = source
			match_state.cancel_charge()
	elif _roller == source:
		if _can_roll(): match_state.release_charge()
		_roller = ""


func _can_roll() -> bool:
	return match_state.phase == Match.Phase.AIM and match_state.player_shooting()


func _input(event: InputEvent) -> void:
	if _held_by_host: return
	if event is InputEventScreenTouch:
		if event.pressed: _set_gamepad_hints(false)
		if _touch(event): get_viewport().set_input_as_handled()
		return
	var action: StringName = &""
	var source := ""
	var pressed := false
	if event is InputEventKey:
		if event.pressed and (event.alt_pressed or event.meta_pressed or event.ctrl_pressed): return
		var code: Key = event.physical_keycode if event.physical_keycode else event.keycode
		if code in [KEY_A, KEY_LEFT]: action = &"left"
		elif code in [KEY_D, KEY_RIGHT]: action = &"right"
		elif code == KEY_SPACE: action = &"roll"
		elif code == KEY_ENTER and match_state.phase == Match.Phase.FINISHED:
			if event.pressed and not event.echo: _start_match()
			get_viewport().set_input_as_handled()
			return
		source = "key_%d" % code
		pressed = event.pressed
		if pressed and action != &"": _set_gamepad_hints(false)
		if event.echo:
			if action != &"": get_viewport().set_input_as_handled()
			return
	elif event is InputEventJoypadMotion and event.axis == JOY_AXIS_LEFT_X:
		if _pad_device != -1 and _pad_device != event.device: return
		_stick = signf(event.axis_value) * inverse_lerp(0.21, 1.0, maxf(0.21, absf(event.axis_value)))
		if not is_zero_approx(_stick):
			_pad_device = event.device
			_set_gamepad_hints(true)
		get_viewport().set_input_as_handled()
		return
	elif event is InputEventJoypadButton:
		if event.button_index not in [JOY_BUTTON_DPAD_LEFT, JOY_BUTTON_DPAD_RIGHT, JOY_BUTTON_A, JOY_BUTTON_B]: return
		if _pad_device != -1 and _pad_device != event.device: return
		_pad_device = event.device
		_set_gamepad_hints(true)
		match event.button_index:
			JOY_BUTTON_DPAD_LEFT: action = &"left"
			JOY_BUTTON_DPAD_RIGHT: action = &"right"
			JOY_BUTTON_A:
				if match_state.phase == Match.Phase.FINISHED and event.pressed:
					_start_match()
					get_viewport().set_input_as_handled()
					return
				action = &"roll"
			JOY_BUTTON_B:
				if event.pressed: close()
				get_viewport().set_input_as_handled()
				return
		source = "pad_%d_%d" % [event.device, event.button_index]
		pressed = event.pressed
	if action == &"": return
	_action(action, source, pressed)
	get_viewport().set_input_as_handled()


func _set_gamepad_hints(on: bool) -> void:
	if _gamepad_hints == on: return
	_gamepad_hints = on
	_present_state()


func _on_gamepad_connection_changed(device: int, connected: bool) -> void:
	if not connected and device == _pad_device:
		_clear_input()
		_set_gamepad_hints(false)


func _touch(event: InputEventScreenTouch) -> bool:
	var source := "touch_%d" % event.index
	if not event.pressed:
		if not _touch_actions.has(event.index): return false
		var action: StringName = _touch_actions[event.index]
		_touch_actions.erase(event.index)
		if event.canceled and _roller == source:
			_roller = ""
			match_state.cancel_charge()
		else:
			_action(action, source, false)
		return true
	for pair: Array in [[_left, &"left"], [_right, &"right"], [_roll, &"roll"]]:
		var button: Button = pair[0]
		if button.visible and not button.disabled and button.get_global_rect().has_point(event.position):
			_touch_actions[event.index] = pair[1]
			_action(pair[1], source, true)
			return true
	return false


func _process(delta: float) -> void:
	if not _focused or _held_by_host: return
	var axis := _axis()
	if _can_roll():
		match_state.aim_at(match_state.aim + axis * 1.24 * delta)
		if not _roller.is_empty(): match_state.charge_for(delta)
	match_state.step(delta, axis)
	_court.draw_match(match_state, delta)
	_power.value = match_state.charge
	if (match_state.phase != _rendered_phase or match_state.possessions != _rendered_possession
			or match_state.banked != _rendered_bank or match_state.overcharged != _rendered_fumble
			or match_state.can_dive() != _rendered_dive_ready):
		_present_state()


func _axis() -> float:
	var commands := _held.values()
	var digital := float(commands.has(&"right")) - float(commands.has(&"left"))
	return digital if not is_zero_approx(digital) else _stick


func _present_state() -> void:
	_rendered_phase = match_state.phase
	_rendered_possession = match_state.possessions
	_rendered_bank = match_state.banked
	_rendered_fumble = match_state.overcharged
	_rendered_dive_ready = match_state.can_dive()
	_score_left.text = "You  %d" % match_state.player_score
	_score_right.text = "%d  Rival" % match_state.computer_score
	_round.text = "Overtime" if match_state.overtime() else "Round %d / %d" % [match_state.possessions / 2 + 1, Match.SHOTS_PER_SIDE]
	var final := match_state.phase == Match.Phase.FINISHED
	if final:
		_round.text = "Final"
		_call.text = "You win!" if match_state.player_score > match_state.computer_score else "Your rival wins"
		_instructions.text = "Play another match or return to Explore."
	elif match_state.phase == Match.Phase.RESULT:
		_call.text = match_state.last_call
		_instructions.text = GATE_POINTS
	elif _can_roll():
		_call.text = "Your shot"
		if match_state.cpu_shade != 0:
			_call.text = "They’re leaning left" if match_state.cpu_shade < 0 else "They’re leaning right"
		if _gamepad_hints: _instructions.text = "Aim with the stick. Hold the bottom button, then let go in gold."
		elif _touch_presentation: _instructions.text = "Hold Roll. Let go in the gold."
		else: _instructions.text = "Aim with ← →. Hold Space, then let go in gold."
		if match_state.overcharged:
			_call.text = "Held it too long"
			_instructions.text = "Let go. This one will come up short."
	elif match_state.player_shooting():
		_call.text = "Off the board!" if match_state.banked else "On its way"
		_instructions.text = GATE_POINTS
	else:
		_call.text = "Get set" if match_state.phase == Match.Phase.AIM else "Here it comes!"
		if _gamepad_hints: _instructions.text = "Move with the stick or D-pad. Tap the bottom button to dive."
		elif _touch_presentation: _instructions.text = "Move left or right. Tap Dive as the ball gets close."
		else: _instructions.text = "Move with ← → or A/D. Tap Space to dive."
	if _compact_landscape and _layout.logical_rect().size.x >= 560:
		_round.text = "Zorvek  ·  " + _round.text
	_left.visible = not final
	_right.visible = not final
	_roll.visible = not final
	_roll.text = "Hold to roll" if match_state.player_shooting() else "Dive"
	_roll.disabled = not (_can_roll() or _rendered_dive_ready)
	_release_band.visible = _can_roll() and not match_state.overcharged
	_rematch.visible = final
	_power.modulate.a = 1.0 if _can_roll() else 0.26
