# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Boxes, radio marks and slider handles read correctly on the ivory
## interface: empty when off, filled when on.
extends "res://tests/test_case.gd"

const SURFACES := [UITheme.FIELD_FACE, UITheme.BUTTON_FACE, UITheme.PANEL_FACE]


func _image(mark: String, type: String) -> Image:
	var icon := UITheme.control_theme().get_icon(mark, type) as DPITexture
	check(icon != null, "%s has its own %s" % [type, mark])
	var image := Image.new()
	image.load_svg_from_string(icon.get_source(), 1.0)
	return image


## `image`'s pixel at its relative `at`, over `surface`.
func _over(image: Image, at: Vector2, surface: Color) -> Color:
	return surface.blend(image.get_pixelv(Vector2i(at * Vector2(image.get_size()))))


func _contrast(a: Color, b: Color) -> float:
	var x := a.srgb_to_linear().get_luminance() + 0.05
	var y := b.srgb_to_linear().get_luminance() + 0.05
	return maxf(x, y) / minf(x, y)


func test_marks_that_are_off_are_empty_and_marks_that_are_on_are_filled() -> void:
	for type: String in ["CheckBox", "PopupMenu"]:
		for surface: Color in SURFACES:
			for off: String in ["unchecked", "radio_unchecked"]:
				var image := _image(off, type)
				check_lt(_contrast(_over(image, Vector2(0.5, 0.5), surface), surface), 1.4, "%s %s is empty" % [type, off])
				check_gt(_contrast(_over(image, Vector2(0.11, 0.5), surface), surface), 3.0, "%s %s has a clear outline" % [type, off])
		if type == "PopupMenu": check_gt(_contrast(_over(_image("radio_checked", type), Vector2(0.5, 0.5), UITheme.FIELD_FACE), UITheme.FIELD_FACE), 4.0, "a chosen menu row has a dark dot")
		for surface: Color in SURFACES:
			check_gt(_contrast(_over(_image("checked", type), Vector2(0.2, 0.2), surface), surface), 4.0, type + " ticked box is filled")
	check_gt(_contrast(_over(_image("radio_checked", "CheckBox"), Vector2(0.5, 0.5), UITheme.TITLE_BAR), UITheme.TITLE_BAR), 4.0, "a chosen radio button has a light dot on its teal row")
	# A ticked check box sits on a teal button, a pointed-at menu row is teal.
	for mark: String in ["checked", "radio_checked", "unchecked", "radio_unchecked"]:
		var best := 0.0
		var image := _image(mark, "CheckBox")
		for x in image.get_width():
			best = maxf(best, _contrast(_over(image, Vector2((x + 0.5) / image.get_width(), 0.5), UITheme.TITLE_BAR), UITheme.TITLE_BAR))
		check_gt(best, 3.0, mark + " also reads on teal")


func test_slider_handles_arrows_and_shortcuts_stand_out() -> void:
	for type: String in ["HSlider", "VSlider"]:
		check_gt(_contrast(_over(_image("grabber", type), Vector2(0.5, 0.5), UITheme.PANEL_FACE), UITheme.PANEL_FACE), 3.0, type + " handle")
	for arrow: Array in [["submenu", "PopupMenu"], ["submenu_mirrored", "PopupMenu"], ["arrow", "OptionButton"]]:
		var image := _image(arrow[0], arrow[1])
		var best := 0.0
		for y in image.get_height():
			for x in image.get_width():
				best = maxf(best, _contrast(UITheme.FIELD_FACE.blend(image.get_pixel(x, y)), UITheme.FIELD_FACE))
		check_gt(best, 4.5, "%s %s" % arrow)
	check_gt(_contrast(UITheme.control_theme().get_color("font_accelerator_color", "PopupMenu"), UITheme.FIELD_FACE), 4.5, "shortcut text")
