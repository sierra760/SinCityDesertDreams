# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## One opaque loading surface above the city, chrome and modal dialogs.
## The host gives it a draw before starting work and before revealing the view.
class_name GameLoadingScreen
extends Control

const INK := Color("101f20")
const SECONDARY := Color("ded7c8")
const GOLD := Color("f0c67b")

var heading: Label
var detail: Label
var _content: MarginContainer
var _panel: PanelContainer
var _column: VBoxContainer
var _layout: DisplayLayout
var _brand: Label
var _phase: Label
var _artwork: TextureRect
var _artwork_rng := RandomNumberGenerator.new()
var _last_view: Dictionary[int, int] = {}


func _init() -> void:
	name = "LoadingScreen"
	theme = UITheme.control_theme()
	_artwork_rng.randomize()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL

	var backdrop := ColorRect.new()
	backdrop.color = INK
	_fill_screen(backdrop)
	_artwork = TextureRect.new()
	_artwork.name = "LoadingArtwork"
	_artwork.texture_filter = Control.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_artwork.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_artwork.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_fill_screen(_artwork)
	var shade := TextureRect.new()
	var gradient := Gradient.new()
	gradient.offsets = PackedFloat32Array([0.0, 0.45, 1.0])
	gradient.colors = PackedColorArray([Color(INK, 0.08), Color(INK, 0.27), Color(INK, 0.91)])
	var gradient_texture := GradientTexture2D.new()
	gradient_texture.width = 2
	gradient_texture.height = 128
	gradient_texture.gradient = gradient
	gradient_texture.fill_to = Vector2(0, 1)
	shade.texture = gradient_texture
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.texture_filter = Control.TEXTURE_FILTER_LINEAR
	_fill_screen(shade)

	_content = MarginContainer.new()
	_content.name = "Content"
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_content)
	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_panel.size_flags_vertical = Control.SIZE_SHRINK_END
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(INK, 0.94)
	panel_style.border_color = Color(SECONDARY, 0.24)
	panel_style.set_border_width_all(1)
	panel_style.set_corner_radius_all(16)
	panel_style.set_content_margin_all(24.0)
	_panel.add_theme_stylebox_override("panel", panel_style)
	_content.add_child(_panel)

	_column = VBoxContainer.new()
	_column.name = "Column"
	_column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(_column)
	_brand = UIFactory.make_label("SIN CITY · DESERT DREAMS", UITheme.FONT_SMALL, GOLD)
	_brand.add_theme_font_override("font", UITheme.FALLBACK_FONT)
	_brand.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_column.add_child(_brand)
	heading = UIFactory.make_label("Loading…", 32, UITheme.TITLE_TEXT)
	heading.add_theme_font_override("font", UITheme.DISPLAY_FONT)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_column.add_child(heading)
	detail = UIFactory.make_label("", UITheme.FONT_BODY, SECONDARY)
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_column.add_child(detail)
	var activity := ProgressBar.new()
	activity.custom_minimum_size.y = 5
	activity.show_percentage = false
	activity.indeterminate = true
	activity.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var track := StyleBoxFlat.new()
	track.bg_color = Color(SECONDARY, 0.23)
	track.set_corner_radius_all(3)
	activity.add_theme_stylebox_override("background", track)
	var fill := track.duplicate() as StyleBoxFlat
	fill.bg_color = GOLD
	activity.add_theme_stylebox_override("fill", fill)
	_column.add_child(activity)
	_phase = UIFactory.make_label("", UITheme.FONT_SMALL, GOLD)
	_phase.name = "Phase"
	_phase.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_column.add_child(_phase)
	hide()
	resized.connect(_fit)


func _fill_screen(child: Control) -> void:
	child.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	child.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(child)


func _ready() -> void:
	var ancestor := get_parent()
	while ancestor != null:
		if ancestor is GameHost:
			_layout = ancestor.display_layout
			_layout.metrics_changed.connect(func(_metrics: Dictionary) -> void: _fit())
			break
		ancestor = ancestor.get_parent()
	_fit()

func _fit() -> void:
	if not is_inside_tree(): return
	var usable := _layout.logical_rect() if is_instance_valid(_layout) else Rect2(Vector2.ZERO, size)
	var compact := usable.size.y < 320.0 or usable.size.x < 520.0
	var gutter := 12 if compact else roundi(clampf(usable.size.x * 0.045, 28, 64))
	_content.add_theme_constant_override("margin_left", gutter)
	_content.add_theme_constant_override("margin_right", gutter)
	_content.add_theme_constant_override("margin_bottom", gutter)
	var panel_style := _panel.get_theme_stylebox("panel") as StyleBoxFlat
	panel_style.set_content_margin_all(12.0 if compact else 24.0)
	_brand.visible = not compact
	_column.add_theme_constant_override("separation", 5 if compact else 12)
	heading.add_theme_font_size_override("font_size", 22 if compact else 32)
	heading.max_lines_visible = 1 if compact else 2
	detail.max_lines_visible = 1 if compact else 2
	_column.custom_minimum_size.x = maxf(1.0, minf(460.0, usable.size.x - 2 * gutter - panel_style.get_minimum_size().x))
	_content.position = usable.position
	_content.size = usable.size


func open(title: String, message: String, mode := CityPreviewArt.Mode.BUILD) -> void:
	var index := CityPreviewArt.pick_loading_view(mode, _last_view.get(mode, -1), _artwork_rng)
	_artwork.texture = CityPreviewArt.texture(index)
	_last_view[mode] = index
	heading.text = title
	detail.text = message
	detail.visible = not message.is_empty()
	set_phase("")
	_fit()
	show()
	grab_focus()


## Name the work currently in progress. The indicator does not estimate time.
func set_phase(phase: String) -> void:
	_phase.text = phase
	_phase.visible = not phase.is_empty()


func close() -> void:
	hide()
	_artwork.texture = null


## Leave a full frame to draw the overlay. A minimized, headless or suspended
## window may skip rendering, so do not require a renderer signal to proceed.
func presented_frame() -> void:
	await get_tree().process_frame
	await get_tree().process_frame


func _gui_input(_event: InputEvent) -> void:
	accept_event()

func _input(_event: InputEvent) -> void:
	if not visible: return
	# Covered dialogs may reclaim focus in their Tab handlers or when an
	# error opens. Consume input before it can reach their GUI controls.
	grab_focus()
	get_viewport().set_input_as_handled()
