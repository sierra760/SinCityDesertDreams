# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A small modal quote for construction that needs the player's answer: which
## bridge to build, whether to bore a tunnel, whether to connect to the town
## next door. One row per option with its price, a Build button and Cancel.
## `chosen` carries the option key; `cancelled` means nothing is built.
class_name ConstructionChoiceDialog
extends Control

signal chosen(key: StringName)
signal cancelled

const PANEL_WIDTH := 400
## On a sideways phone the text and the options stand side by side.
const WIDE_PANEL_WIDTH := 760.0
## The key `chosen` carries when the optional middle button is pressed.
const EXTRA_KEY := &"_extra"

var title_label: Label
var body_label: Label
var price_label: Label
var option_rows: VBoxContainer
var build_button: Button
var cancel_button: Button
## An optional third action between Cancel and Build (hidden unless `open`
## names it); it emits `chosen(EXTRA_KEY)` whatever option is selected.
var extra_button: Button
var panel: UIFactory.ResponsivePanel
## One button per option, in the order given to `open`.
var option_buttons: Array[Button] = []
var _options: Array[Dictionary] = []
var _selected := -1
## Stacks the text above the options, or stands them side by side.
var _columns: BoxContainer
var _choice_column: VBoxContainer
var _funds := 0
var _shade: ColorRect
var _title_bar: Control
var _group: ButtonGroup
## A point on screen the panel keeps clear of, or (-1, -1).
var _clear_point := Vector2(-1, -1)


func _init() -> void:
	name = "ConstructionChoiceDialog"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build()
	visible = false
	# Turning a phone over an open question lays it out again.
	resized.connect(func() -> void:
		if not visible or (_columns.vertical and size.y >= 500.0): return
		_set_side_by_side(false)
		_fit_to_content.call_deferred())


func _build() -> void:
	_shade = ColorRect.new()
	_shade.color = Color(0, 0, 0, 0.22)
	_shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_shade)
	var chrome := UIFactory.make_window_chrome("Build")
	panel = chrome["root"]
	panel.name = "Panel"
	_title_bar = chrome["title_bar"]
	title_label = (_title_bar.get_child(0) as HBoxContainer).get_child(0)
	(chrome["close_button"] as Button).pressed.connect(cancel)
	var body: VBoxContainer = chrome["body"]
	body_label = UIFactory.make_label("", UITheme.FONT_BODY)
	body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body_label.custom_minimum_size = Vector2(0, 0)
	body_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_columns = BoxContainer.new()
	_columns.vertical = true
	_columns.add_theme_constant_override("separation", UITheme.VSEP)
	body.add_child(_columns)
	_columns.add_child(body_label)
	_choice_column = VBoxContainer.new()
	_choice_column.add_theme_constant_override("separation", UITheme.VSEP)
	_choice_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_columns.add_child(_choice_column)
	option_rows = VBoxContainer.new()
	option_rows.name = "Options"
	option_rows.add_theme_constant_override("separation", 2)
	_choice_column.add_child(option_rows)
	price_label = UIFactory.make_label("", UITheme.FONT_BODY, UITheme.TEXT_MUTED)
	price_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_choice_column.add_child(price_label)
	var buttons: HBoxContainer = chrome["actions"]
	buttons.name = "Buttons"
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 8)
	cancel_button = UIFactory.make_button("Cancel")
	cancel_button.custom_minimum_size = Vector2(80, 44)
	cancel_button.pressed.connect(cancel)
	buttons.add_child(cancel_button)
	extra_button = UIFactory.make_button("")
	extra_button.name = "Extra"
	extra_button.custom_minimum_size = Vector2(80, 44)
	extra_button.pressed.connect(choose_extra)
	extra_button.visible = false
	buttons.add_child(extra_button)
	build_button = UIFactory.make_button("Build")
	build_button.custom_minimum_size = Vector2(80, 44)
	build_button.pressed.connect(confirm)
	buttons.add_child(build_button)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -PANEL_WIDTH / 2.0
	panel.offset_right = PANEL_WIDTH / 2.0
	panel.offset_top = -90
	panel.offset_bottom = 90
	panel.set_meta("preferred_size",Vector2(PANEL_WIDTH,300))
	add_child(panel)
	WindowDrag.enable(_title_bar, panel)


## Show the quote. `options` is a list of {key, label, cost}; the first one
## is selected. `action` names the Build button and `dismiss` the Cancel
## button; `extra`, when given, names a third button between them. Options
## the treasury cannot pay for stay listed but cannot be chosen.
func open(title: String, body: String, options: Array, funds: int, action := "Build", dismiss := "Cancel", extra := "") -> void:
	title_label.text = title
	body_label.text = body
	_clear_point = Vector2(-1, -1)
	build_button.text = action
	cancel_button.text = dismiss
	extra_button.text = extra
	extra_button.visible = not extra.is_empty()
	_set_side_by_side(false)
	# Each question starts centred, whatever an earlier one or a drag did.
	_centre_horizontally()
	_funds = funds
	_options.clear()
	for b in option_buttons:
		b.queue_free()
	option_buttons.clear()
	_group = ButtonGroup.new()
	for entry in options:
		var option: Dictionary = entry
		_options.append(option)
	for i in _options.size():
		var option := _options[i]
		var b := CheckBox.new()
		b.custom_minimum_size.y = 44
		b.button_group = _group
		b.text = "%s  %s" % [String(option.get("label", String(option.get("key", "")))), _price(int(option.get("cost", 0)))]
		b.toggled.connect(func(on: bool) -> void:
			if on:
				_select_index(i))
		option_rows.add_child(b)
		option_buttons.append(b)
	visible = true
	_selected = -1
	if not option_buttons.is_empty():
		option_buttons[0].button_pressed = true
		_select_index(0)
	else:
		build_button.disabled = true
	panel.size.y = maxf(panel.size.y,260.0)
	UIFactory.contain_modal_focus(self,cancel_button if build_button.disabled else build_button)
	_fit_to_content.call_deferred()


## Once laid out, grow or shrink the panel to show its text and every option
## without scrolling where the screen allows, centred, then step aside from
## the point to keep clear of.
func _fit_to_content() -> void:
	# New option rows report their size only after a layout pass.
	if is_inside_tree():
		await get_tree().process_frame
	if not visible:
		return
	var body := _columns.get_parent() as Control
	var scroll := body.get_parent() as Control
	var bounds := _safe_bounds()
	var needed := panel.size.y - scroll.size.y + body.get_combined_minimum_size().y
	# Too short to show the text and every option: a long text would push the
	# options out of sight. Use the width beside it instead.
	if needed > bounds.size.y - 16.0 and bounds.size.x >= 560.0 and bounds.size.x > bounds.size.y:
		_set_side_by_side(true, bounds.size.x - 16.0)
		# The panel takes its new shape in the next layout pass.
		for i in 2: await get_tree().process_frame
		_step_aside()
		return
	panel.size.y = minf(maxf(needed, 260.0), maxf(0.0, bounds.size.y - 16.0))
	panel.global_position.y = bounds.position.y + (bounds.size.y - panel.size.y) / 2.0
	_centre_horizontally()
	_step_aside()


func _set_side_by_side(on: bool, room := 0.0) -> void:
	if _columns.vertical != on: return
	_columns.vertical = not on
	UIFactory.set_short_dialog_chrome(panel, on)
	panel.preferred_size = Vector2(minf(WIDE_PANEL_WIDTH, room) if on else float(PANEL_WIDTH), 300)
	panel.set_meta("preferred_size", panel.preferred_size)
	panel._schedule_fit()


## The shade spans the screen. Only the safe part of it can hold actions.
func _safe_bounds() -> Rect2:
	var bounds := get_global_rect()
	return bounds.intersection(panel.usable_rect()) if is_inside_tree() else bounds


func _centre_horizontally() -> void:
	var bounds := _safe_bounds()
	panel.global_position.x = bounds.position.x + maxf(0.0, (bounds.size.x - panel.size.x) / 2.0)


## Select an option by key; returns false when no such option is listed.
func select(key: StringName) -> bool:
	for i in _options.size():
		if StringName(String(_options[i].get("key", ""))) == key:
			option_buttons[i].button_pressed = true
			_select_index(i)
			return true
	return false


func _select_index(i: int) -> void:
	_selected = i
	var cost := int(_options[i].get("cost", 0))
	var affordable := cost <= _funds
	price_label.text = "Cost: %s" % _price(cost) if affordable else "Cost: %s (the treasury holds %s)" % [_price(cost), _price(_funds)]
	build_button.disabled = not affordable


## Move the panel off `point` (root coordinates) and the marker floating
## above it, so a highlighted spot on the map stays visible: above it when
## there is more room above, else below; beside it when neither fits.
func keep_clear_of(point: Vector2) -> void:
	_clear_point = point
	_step_aside()


func _step_aside() -> void:
	var point := _clear_point
	if not visible or point.x < 0.0:
		return
	var keep := Rect2(point.x - 48.0, point.y - 120.0, 96.0, 156.0)
	if not panel.get_global_rect().intersects(keep):
		return
	var bounds := _safe_bounds()
	var height := panel.size.y
	var above := keep.position.y - bounds.position.y
	var below := bounds.end.y - keep.end.y
	var top := keep.position.y - 12.0 - height if above >= below else keep.end.y + 12.0
	top = clampf(top, bounds.position.y + 8.0, maxf(bounds.position.y + 8.0, bounds.end.y - height - 8.0))
	panel.global_position.y = top
	if not panel.get_global_rect().intersects(keep):
		return
	# Too short to clear it vertically: move to the wider side instead.
	var width := panel.size.x
	var left := keep.position.x - 12.0 - width if keep.position.x - bounds.position.x >= bounds.end.x - keep.end.x else keep.end.x + 12.0
	panel.global_position.x = clampf(left, bounds.position.x + 8.0, maxf(bounds.position.x + 8.0, bounds.end.x - width - 8.0))


## Key of the selected option, or empty.
func selected_key() -> StringName:
	if _selected < 0 or _selected >= _options.size():
		return &""
	return StringName(String(_options[_selected].get("key", "")))


## Build with the selected option.
func confirm() -> void:
	if not visible or build_button.disabled:
		return
	var key := selected_key()
	if key == &"":
		return
	visible = false
	chosen.emit(key)


## Take the middle action.
func choose_extra() -> void:
	if not visible or not extra_button.visible:
		return
	visible = false
	chosen.emit(EXTRA_KEY)


func cancel() -> void:
	if not visible:
		return
	visible = false
	cancelled.emit()


func is_open() -> bool:
	return visible


static func _price(cost: int) -> String:
	return UIFactory.format_signed_amount(cost)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventKey and (event as InputEventKey).pressed:
		var key := event as InputEventKey
		if key.keycode == KEY_ESCAPE:
			cancel()
			accept_event()
		elif key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER:
			confirm()
			accept_event()
