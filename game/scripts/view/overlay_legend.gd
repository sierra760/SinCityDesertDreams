# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The small key on the map while a data overlay is on: which one it is and what
## its colours mean. Purely a display; clicks and touches reach the city.
class_name OverlayLegend
extends PanelContainer

## Bare desert ground, which the see-through overlay colours are drawn over.
const GROUND := Color(0.78, 0.65, 0.48)
const TEXT_COLOR := Color("f5edd8")
## Room the key needs when it is one bar or a couple of colours.
const NARROW_WIDTH := 220.0
const RAMP_HEIGHT := 14.0
const RAMP_STEPS := 16

var kind: StringName = &""
## The lower right limit for a key beside or below the other one: clear of the
## footer and the folded list of first steps. Zero until the window layout says.
var map_limit := Vector2.ZERO:
	set(value):
		if map_limit == value: return
		map_limit = value
		_place()
var _anchor: Control
var _rows: VBoxContainer
var _grid: GridContainer


## The dark panel shared with the underground key.
static func panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(.06,.11,.15,.92)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	return style


func _init() -> void:
	name = "OverlayLegend"
	theme = UITheme.control_theme()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_stylebox_override("panel",panel_style())
	_rows = VBoxContainer.new()
	_rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rows.add_theme_constant_override("separation",4)
	add_child(_rows)
	visible = false


## Take the place the window layout gives the underground key, or sit below
## that key while both are on screen.
func follow(anchor: Control) -> void:
	_anchor = anchor
	anchor.item_rect_changed.connect(_place)
	anchor.visibility_changed.connect(_place)
	_place()


func show_kind(value: StringName) -> void:
	if value == kind: return
	kind = value
	for child: Node in _rows.get_children():
		_rows.remove_child(child)
		child.queue_free()
	_grid = null
	if kind == &"": return
	_rows.add_child(_caption(String(GameMenuBar.OVERLAY_TITLES.get(kind,String(kind).capitalize())),UITheme.FONT_BODY))
	var entries := CityOverlaySampler.legend_entries(kind)
	if CityOverlaySampler.RAMPS.has(kind) or kind == &"growth":
		# The map's own colours from the lowest value to the highest.
		var ends: Array[String] = [String(entries[0][1]),String(entries[1][1])]
		if kind == &"growth": ends.reverse()
		_rows.add_child(_ramp())
		var labels := HBoxContainer.new()
		labels.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var low := _caption(ends[0])
		low.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		labels.add_child(low)
		labels.add_child(_caption(ends[1]))
		_rows.add_child(labels)
	else:
		_grid = GridContainer.new()
		_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_grid.add_theme_constant_override("h_separation",12)
		_grid.add_theme_constant_override("v_separation",2)
		for entry: Array in entries: _grid.add_child(_swatch(entry[0],entry[1]))
		_rows.add_child(_grid)
	_place()


## What the key says, for checks.
func text() -> String:
	var lines: Array[String] = []
	for label: Label in _rows.find_children("*","Label",true,false): lines.append(label.text)
	return "; ".join(lines)


func _place() -> void:
	if _anchor == null: return
	var width := _anchor.size.x if kind == &"zones" else minf(NARROW_WIDTH,_anchor.size.x)
	if _grid != null:
		# Two columns only where the longest names fit side by side.
		custom_minimum_size.x = 0.0
		_grid.columns = 2
		if get_combined_minimum_size().x > width: _grid.columns = 1
	custom_minimum_size.x = width
	size = Vector2(width,0)
	position = _anchor.position
	if not _anchor.visible: return
	var beside := _anchor.size+Vector2(8,8)
	if map_limit == Vector2.ZERO or position.y+beside.y+size.y <= map_limit.y: position.y += beside.y
	elif position.x+beside.x+size.x <= map_limit.x: position.x += beside.x
	# With room for one key only, the overlay's covers the other.


func _caption(value: String, font_size: int = UITheme.FONT_SMALL) -> Label:
	var label := Label.new()
	label.text = value
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size",font_size)
	label.add_theme_color_override("font_color",TEXT_COLOR)
	return label


func _swatch(color: Color, caption: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation",6)
	var box := ColorRect.new()
	box.color = GROUND.lerp(color,CityOverlaySampler.MAX_ALPHA)
	box.custom_minimum_size = Vector2(14,14)
	box.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(box)
	row.add_child(_caption(caption))
	return row


func _ramp() -> TextureRect:
	var gradient := Gradient.new()
	var offsets := PackedFloat32Array()
	var colors := PackedColorArray()
	for step: int in RAMP_STEPS+1:
		var share := float(step)/RAMP_STEPS
		var color := CityOverlaySampler.cell_color(kind,roundi(share*255.0))
		offsets.append(share)
		colors.append(GROUND.lerp(Color(color,1.0),color.a))
	gradient.offsets = offsets
	gradient.colors = colors
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.height = 1
	var bar := TextureRect.new()
	bar.texture = texture
	bar.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bar.custom_minimum_size = Vector2(0,RAMP_HEIGHT)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return bar
