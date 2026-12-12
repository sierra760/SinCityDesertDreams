# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Title identity, bundled-city views and the actions for starting a session.
class_name TitleScreen
extends Control

const BRAND_LOGO := preload("res://assets/ui/desert-dreams-logo.png")
const TitleSayings := preload("res://scripts/ui/title_sayings.gd")
const SHOWCASE_HOLD_SECONDS := 10.0
const SHOWCASE_FADE_SECONDS := 1.5

signal continue_requested
signal new_city_requested
signal load_requested
signal import_requested
signal settings_requested
signal help_requested
signal privacy_requested
signal license_requested
signal quit_requested

## "Continue <city>": shown only while an autosave or recovery copy holds
## progress that the city's own save does not.
var continue_button: Button
var new_button: Button
var load_button: Button
var import_button: Button
var quit_button: Button
var subtitle: Label
var settings_button: Button
var help_button: Button
## Main supplies whether a dialog, picker or loading screen owns input; the
## title's keyboard shortcuts wait while it returns true.
var shortcuts_blocked: Callable
var privacy_button: Button
var license_button: Button
var developer_credit: Label
var copyright_credit: Label
var _legal_actions: BoxContainer
var _panel: PanelContainer
var _poster: PanelContainer
var _content_margin: MarginContainer
var _content: VBoxContainer
var _header: HBoxContainer
var _body: BoxContainer
var _actions_scroll: ScrollContainer
var _city_actions: BoxContainer
var _preferences: BoxContainer
var _actions: VBoxContainer
var _small_brand: Label
var _logo: TextureRect
var _eyebrow: Label
var _artwork: TextureRect
var _outgoing_artwork: TextureRect
var _showcase_timer: Timer
var _showcase_fade: Tween
var _showcase_city: Label
var _showcase_mode: Label
var _view_index := 0
var _bounds := Rect2()
var _reveal_pending := false

func _init() -> void:
	name = "TitleScreen"
	theme = UITheme.control_theme()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	resized.connect(_reflow)

func _ready() -> void:
	_reflow()
	_poster.visibility_changed.connect(_sync_showcase_playback)
	_sync_showcase_playback()

func set_mayor_name(value: String) -> void:
	var mayor := ViewPreferences.clean_mayor_name(value)
	_eyebrow.text = "WELCOME, MAYOR" if mayor.is_empty() else "WELCOME, MAYOR %s" % mayor.to_upper()
	_reflow()

func _build() -> void:
	var backdrop := ColorRect.new()
	backdrop.name = "Backdrop"
	backdrop.color = UITheme.BACKDROP
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(backdrop)
	_panel = UIFactory.make_panel()
	_panel.name = "Panel"
	var frame := UITheme.window_stylebox()
	frame.set_content_margin_all(0)
	frame.border_color = UITheme.ACCENT_BRASS
	frame.shadow_size = 16
	frame.shadow_offset = Vector2(0, 8)
	_panel.add_theme_stylebox_override("panel", frame)
	add_child(_panel)
	_content_margin = MarginContainer.new()
	_panel.add_child(_content_margin)
	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 12)
	_content_margin.add_child(_content)
	_header = HBoxContainer.new()
	_header.add_theme_constant_override("separation", 24)
	_content.add_child(_header)
	_logo = TextureRect.new()
	_logo.name = "BrandLogo"
	_logo.texture = BRAND_LOGO
	_logo.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_logo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_logo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	_logo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_header.add_child(_logo)
	# Main builds the title once, so each launch shows one random saying.
	subtitle = UIFactory.make_label(TitleSayings.pick(), UITheme.FONT_BODY, UITheme.TEXT_MUTED)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	subtitle.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_header.add_child(subtitle)
	var rule := HSeparator.new()
	_content.add_child(rule)
	_body = BoxContainer.new()
	_body.name = "TitleBody"
	_body.add_theme_constant_override("separation", 32)
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_content.add_child(_body)
	_build_showcase()
	_build_actions()
	_build_credits()

func _build_showcase() -> void:
	_poster = PanelContainer.new()
	_poster.name = "Postcard"
	_poster.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_poster.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var mat := StyleBoxFlat.new()
	mat.bg_color = UITheme.BUTTON_FACE
	mat.border_color = UITheme.DIVIDER
	mat.set_border_width_all(1)
	_poster.add_theme_stylebox_override("panel", mat)
	_body.add_child(_poster)
	var layout := VBoxContainer.new()
	layout.add_theme_constant_override("separation", 0)
	_poster.add_child(layout)
	_artwork = TextureRect.new()
	_artwork.name = "DesertSkyline"
	_artwork.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_artwork.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_artwork.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_artwork.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_artwork.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(_artwork)
	# Keep the outgoing image above the incoming one in the same crop.
	_outgoing_artwork = _artwork.duplicate() as TextureRect
	_outgoing_artwork.name = "OutgoingCityView"
	_outgoing_artwork.hide()
	_artwork.add_child(_outgoing_artwork)
	_outgoing_artwork.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_showcase_timer = Timer.new()
	_showcase_timer.name = "ShowcaseTimer"
	_showcase_timer.one_shot = true
	_showcase_timer.timeout.connect(_advance_showcase)
	add_child(_showcase_timer)
	var caption_margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		caption_margin.add_theme_constant_override("margin_" + side, 6 if side in ["top", "bottom"] else 10)
	layout.add_child(caption_margin)
	var caption := HBoxContainer.new()
	caption.add_theme_constant_override("separation", 4)
	caption_margin.add_child(caption)
	var labels := VBoxContainer.new()
	labels.add_theme_constant_override("separation", 0)
	labels.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	labels.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	caption.add_child(labels)
	_showcase_city = UIFactory.make_heading("", UITheme.FONT_BODY)
	_showcase_city.name = "ShowcaseCity"
	_showcase_city.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	labels.add_child(_showcase_city)
	_showcase_mode = UIFactory.make_label("", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	_showcase_mode.name = "ShowcaseMode"
	labels.add_child(_showcase_mode)
	var previous := _button(caption, "←", _browse_showcase.bind(-1))
	var next := _button(caption, "→", _browse_showcase.bind(1))
	previous.name = "PreviousCityView"
	next.name = "NextCityView"
	previous.tooltip_text = "Previous city view"
	next.tooltip_text = "Next city view"
	for button: Button in [previous, next]:
		button.accessibility_name = button.tooltip_text
		button.size_flags_horizontal = Control.SIZE_FILL
	_show_view(0)

func _browse_showcase(direction: int) -> void:
	_clear_showcase_fade()
	_show_view(_view_index + direction)
	_sync_showcase_playback()

func _sync_showcase_playback() -> void:
	if _poster.is_visible_in_tree():
		_showcase_timer.start(SHOWCASE_HOLD_SECONDS)
	else:
		_showcase_timer.stop()
		_clear_showcase_fade()

func _advance_showcase() -> void:
	if not _poster.is_visible_in_tree(): return
	if shortcuts_blocked.is_valid() and bool(shortcuts_blocked.call()):
		_sync_showcase_playback()
		return
	_outgoing_artwork.texture = _artwork.texture
	_outgoing_artwork.self_modulate.a = 1.0
	_outgoing_artwork.show()
	_show_view(_view_index + 1)
	_showcase_fade = create_tween()
	_showcase_fade.tween_property(_outgoing_artwork, "self_modulate:a", 0.0, SHOWCASE_FADE_SECONDS) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_showcase_fade.finished.connect(_finish_showcase_fade)

func _finish_showcase_fade() -> void:
	_showcase_fade = null
	_clear_showcase_fade()
	_sync_showcase_playback()

func _clear_showcase_fade() -> void:
	if _showcase_fade != null:
		_showcase_fade.kill()
		_showcase_fade = null
	_outgoing_artwork.hide()
	_outgoing_artwork.texture = null

func _show_view(index: int) -> void:
	_view_index = posmod(index, CityPreviewArt.VIEWS.size())
	var view: Dictionary = CityPreviewArt.VIEWS[_view_index]
	var mode := "Build" if view.mode == CityPreviewArt.Mode.BUILD else "Explore"
	_showcase_city.text = view.city
	_showcase_mode.text = "%s · %s" % [mode, view.light]
	_artwork.texture = CityPreviewArt.texture(_view_index)
	_artwork.accessibility_name = "%s, %s" % [_showcase_city.text, _showcase_mode.text]

func _build_actions() -> void:
	_actions_scroll = ScrollContainer.new()
	_actions_scroll.name = "CityActions"
	_actions_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_actions_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_actions_scroll.follow_focus = true
	_actions_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body.add_child(_actions_scroll)
	_actions = VBoxContainer.new()
	_actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_actions.add_theme_constant_override("separation", 12)
	_actions_scroll.add_child(_actions)
	_small_brand = UIFactory.make_heading("SIN CITY: DESERT DREAMS", UITheme.FONT_SMALL)
	_small_brand.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_small_brand.hide()
	_actions.add_child(_small_brand)
	_eyebrow = UIFactory.make_label("WELCOME, MAYOR", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	_eyebrow.name = "MayorGreeting"
	_eyebrow.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_eyebrow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_actions.add_child(_eyebrow)
	continue_button = _button(_actions, "Continue", func() -> void: continue_requested.emit(), true)
	continue_button.name = "ContinueCity"
	# A long city name is cut with an ellipsis instead of widening the column.
	continue_button.clip_text = true
	continue_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	continue_button.hide()
	new_button = _button(_actions, "New City", func() -> void: new_city_requested.emit(), true)
	_city_actions = BoxContainer.new()
	_city_actions.add_theme_constant_override("separation", 8)
	_actions.add_child(_city_actions)
	load_button = _button(_city_actions, "Load City", func() -> void: load_requested.emit())
	import_button = _button(_city_actions, "Import Classic City", func() -> void: import_requested.emit())
	_preferences = BoxContainer.new()
	_preferences.add_theme_constant_override("separation", 8)
	_actions.add_child(_preferences)
	settings_button = _quiet_button(_preferences, "Settings", func() -> void: settings_requested.emit())
	help_button = _quiet_button(_preferences, "Help", func() -> void: help_requested.emit())
	help_button.tooltip_text = "Playing the Game: controls and how to start a city"
	quit_button = _quiet_button(_preferences, "Quit", func() -> void: quit_requested.emit())

func _build_credits() -> void:
	var footer := HBoxContainer.new()
	footer.name = "Credits"
	footer.add_theme_constant_override("separation", 12)
	_content.add_child(footer)
	var credits := VBoxContainer.new()
	credits.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	credits.add_theme_constant_override("separation", 2)
	footer.add_child(credits)
	developer_credit = UIFactory.make_label("Developed by Sierra Burkhart (sierra760)", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	developer_credit.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	credits.add_child(developer_credit)
	copyright_credit = UIFactory.make_label("© 2026 Bristlecone Artists LLC", UITheme.FONT_SMALL, UITheme.TEXT_MUTED)
	copyright_credit.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	credits.add_child(copyright_credit)
	for credit: Label in [developer_credit,copyright_credit]:
		credit.resized.connect(func() -> void: _reflow.call_deferred())
	_legal_actions = BoxContainer.new()
	_legal_actions.add_theme_constant_override("separation", 8)
	_legal_actions.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	footer.add_child(_legal_actions)
	privacy_button = _quiet_button(_legal_actions, "Privacy", func() -> void: privacy_requested.emit())
	privacy_button.size_flags_horizontal = Control.SIZE_FILL
	privacy_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	license_button = _quiet_button(_legal_actions, "License", func() -> void: license_requested.emit())
	license_button.size_flags_horizontal = Control.SIZE_FILL
	license_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER

func _button(parent: Control, text: String, handler: Callable, primary := false) -> Button:
	var button := UIFactory.make_primary_button(text) if primary else UIFactory.make_button(text)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(handler)
	parent.add_child(button)
	return button

func _quiet_button(parent: Control, text: String, handler: Callable) -> Button:
	var button := _button(parent, text, handler)
	button.theme_type_variation = "QuietButton"
	button.remove_theme_stylebox_override("normal")
	button.remove_theme_color_override("font_color")
	return button

## Main supplies the same safe/keyboard rectangle as the other UI.
func apply_layout(bounds: Rect2) -> void:
	_bounds = bounds
	_reflow()

func _reflow() -> void:
	if not is_inside_tree(): return
	var available := _bounds if _bounds.has_area() else Rect2(Vector2.ZERO, size)
	var compact := available.size.x < 900 or available.size.y < 620
	var portrait := available.size.x >= 340 and available.size.x < 850 \
		and available.size.y >= 580 and available.size.y > available.size.x
	var short_landscape := available.size.x > available.size.y and available.size.y <= 420
	var actions_only := (available.size.x < 620 and not portrait) or available.size.y < 300 or short_landscape
	var short := available.size.y < 300 or short_landscape
	var edge := 8.0 if short_landscape else (16.0 if compact else 24.0)
	var wanted := Vector2(minf(1120, available.size.x - edge * 2), minf(820 if portrait else 720, available.size.y - edge * 2))
	var padding := 8 if short_landscape else (16 if compact else 32)
	for side in ["left", "right", "top", "bottom"]:
		_content_margin.add_theme_constant_override("margin_" + side, padding)
	# Establish wrapped credit widths before the panel's minimum height is
	# measured. A fresh label's zero width otherwise counts every letter.
	_legal_actions.vertical = wanted.x < 300
	var credit_width := maxf(1.0,wanted.x-float(padding)*2.0-_legal_actions.get_combined_minimum_size().x-12.0)
	developer_credit.size.x = credit_width
	copyright_credit.size.x = credit_width
	_header.visible = not short
	subtitle.visible = not compact
	_small_brand.visible = short
	_eyebrow.visible = not short and not (compact and available.size.y < 420 and not actions_only)
	# Size the complete sign as one image; its lettering never stretches or
	# crops. Short screens retain the compact text identity in the actions.
	var identity_width := wanted.x - float(padding) * 2.0
	if subtitle.visible:
		identity_width -= subtitle.get_combined_minimum_size().x + 24.0
	var logo_ratio := BRAND_LOGO.get_size().aspect()
	var preferred_height := 96.0 if compact else 144.0
	if actions_only and available.size.y >= 500:
		preferred_height = 156.0
	_logo.custom_minimum_size.y = minf(preferred_height, identity_width / logo_ratio)
	_content.add_theme_constant_override("separation", 8 if compact else 12)
	_body.vertical = portrait and not actions_only
	_body.add_theme_constant_override("separation", 16 if compact else 32)
	_poster.visible = not actions_only
	_poster.custom_minimum_size = Vector2(0, (wanted.x - padding * 2) * 2.0 / 3.0 + 58) if _body.vertical else Vector2.ZERO
	_actions_scroll.custom_minimum_size.x = 0 if actions_only or _body.vertical else (240 if compact else 270)
	_actions_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL if actions_only or _body.vertical else Control.SIZE_FILL
	# A new wrapped greeting must have its column width before panel height is measured.
	var greeting_column := wanted.x-float(padding)*2.0 if actions_only or _body.vertical else _actions_scroll.custom_minimum_size.x
	_eyebrow.size.x = maxf(1.0,greeting_column-16.0) # Reserve the vertical scrollbar before container layout.
	_actions.custom_minimum_size.x = 0
	_actions.add_theme_constant_override("separation", 8)
	_city_actions.vertical = not short_landscape and ((not compact and not portrait) or actions_only)
	for button: Button in [continue_button, new_button, load_button, import_button, settings_button, help_button, quit_button]:
		button.custom_minimum_size = Vector2(44, 44 if compact else (54 if button in [new_button, continue_button] else 44))
		button.add_theme_font_size_override("font_size", 16 if compact else 18)
	if not _city_actions.vertical:
		var shared_width := maxf(load_button.get_minimum_size().x, import_button.get_minimum_size().x)
		load_button.custom_minimum_size.x = shared_width
		import_button.custom_minimum_size.x = shared_width
	if not _body.vertical:
		# The action column scrolls only as a last resort. Whenever the screen
		# has the room, the panel grows past its preferred height so every
		# action, the greeting and the credits are in view at once. On a
		# short screen the layout tightens step by step before it may scroll:
		# shorter buttons, then no greeting,
		# then no subtitle, then narrower padding.
		var room := available.size.y - edge * 2
		for tighten in 5:
			var body_min := _body.get_combined_minimum_size().y
			var needed := _content.get_combined_minimum_size().y - body_min + maxf(body_min, _actions.get_combined_minimum_size().y) + float(padding) * 2.0
			if needed <= room or tighten == 4:
				wanted.y = minf(maxf(wanted.y, needed), room)
				break
			match tighten:
				0:
					for button: Button in [continue_button, new_button, load_button, import_button, settings_button, help_button, quit_button]:
						button.custom_minimum_size.y = 44
					_actions.add_theme_constant_override("separation", 6)
				1: _eyebrow.visible = false
				2: subtitle.visible = false
				3:
					padding = 8 if short_landscape else 16
					for side in ["left", "right", "top", "bottom"]:
						_content_margin.add_theme_constant_override("margin_" + side, padding)
					_content.add_theme_constant_override("separation", 8)
	if _body.vertical:
		# Reserve the complete button list before assigning portrait artwork
		# height. The illustration yields space rather than clipping actions.
		var body_height := wanted.y - float(padding) * 2.0
		var visible_sections := 0
		for section: Control in _content.get_children():
			if not section.visible: continue
			visible_sections += 1
			if section != _body:
				body_height -= section.get_combined_minimum_size().y
		body_height -= float(maxi(0, visible_sections - 1) * _content.get_theme_constant("separation"))
		var artwork_height := body_height - _actions.get_combined_minimum_size().y - float(_body.get_theme_constant("separation"))
		_poster.custom_minimum_size.y = maxf(0.0, minf(_poster.custom_minimum_size.y, artwork_height))
	_panel.size = wanted
	_panel.position = available.position + (available.size - _panel.size) * 0.5
	_reveal_focused_action()

func _reveal_focused_action() -> void:
	if _reveal_pending or not is_inside_tree(): return
	_reveal_pending = true
	# Container reflow can move an already-focused action without emitting a
	# focus change. Bound one-shot callbacks also disconnect on host teardown.
	get_tree().process_frame.connect(_reveal_after_layout.bind(1), CONNECT_ONE_SHOT)

func _reveal_after_layout(frames_left: int) -> void:
	if not is_inside_tree():
		_reveal_pending = false
		return
	if frames_left > 0:
		get_tree().process_frame.connect(_reveal_after_layout.bind(frames_left - 1), CONNECT_ONE_SHOT)
		return
	_reveal_pending = false
	var focused := get_viewport().gui_get_focus_owner()
	if focused != null and _actions_scroll.is_ancestor_of(focused):
		# The first action fits with its greeting; discard stale scroll from an earlier wrapped height.
		if focused == new_button or focused == continue_button: _actions_scroll.scroll_vertical = 0
		_actions_scroll.ensure_control_visible(focused)

## The City menu's file shortcuts also work on the title, where the menu bar
## is hidden: Cmd/Ctrl+N, Cmd/Ctrl+O and Cmd/Ctrl+, (Settings). Handled as a
## shortcut so the hidden menu bar's accelerators cannot swallow them first.
func _shortcut_input(event: InputEvent) -> void:
	if not visible or not event is InputEventKey: return
	var key := event as InputEventKey
	if not key.pressed or key.echo or not key.is_command_or_control_pressed() or key.alt_pressed or key.shift_pressed: return
	if shortcuts_blocked.is_valid() and bool(shortcuts_blocked.call()): return
	match key.keycode:
		KEY_N: new_city_requested.emit()
		KEY_O: load_requested.emit()
		KEY_COMMA: settings_requested.emit()
		_: return
	get_viewport().set_input_as_handled()

## Offer `city_name`'s autosave or recovery copy, written at `saved_text`, as
## the first action; an empty name withdraws the offer.
func set_continue(city_name: String, saved_text: String = "") -> void:
	var had_focus := continue_button.has_focus()
	continue_button.visible = not city_name.is_empty()
	continue_button.text = "Continue %s" % city_name
	continue_button.tooltip_text = "Open the latest unsaved copy of %s%s. Your saved city is not replaced until you save." % [city_name, "" if saved_text.is_empty() else " (%s)" % saved_text]
	continue_button.accessibility_name = continue_button.text
	if had_focus and not continue_button.visible and visible: new_button.grab_focus()
	_reflow()

func set_received_classic_count(count: int) -> void:
	var label := "Import Classic City (%d)" % count if count > 0 else "Import Classic City"
	if import_button.text == label: return
	import_button.text = label
	import_button.accessibility_name = label
	_reflow()


func open() -> void:
	visible = true
	_reflow()
	(continue_button if continue_button.visible else new_button).grab_focus()

func close() -> void:
	visible = false
