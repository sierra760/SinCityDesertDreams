# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Typing on a phone: the field being typed in stays in sight above the
## on-screen keyboard, and a form that is already open makes room for it.
extends "res://tests/exploration/async_test_case.gd"

const HostFixture := preload("res://tests/helpers/host_fixture.gd")
## [name, screen, safe area, keyboard height], in points.
const LANDSCAPE := [
	["667x375", Vector2i(667, 375), Rect2i(0, 0, 667, 375), 200],
	["844x390", Vector2i(844, 390), Rect2i(47, 0, 750, 369), 209],
	["844x390 short keyboard", Vector2i(844, 390), Rect2i(47, 0, 750, 369), 171],
]
const PORTRAIT := [
	["375x667", Vector2i(375, 667), Rect2i(0, 20, 375, 647), 260],
	["390x844", Vector2i(390, 844), Rect2i(0, 47, 390, 763), 336],
]
const IPAD := ["1024x768", Vector2i(1024, 768), Rect2i(0, 24, 1024, 724), 398]
var host: GameHost


func before_each() -> void:
	host = HostFixture.make_host(self, "phone-keyboard")


func after_each() -> void:
	host.free()
	await process_frame


func _display(profile: Array, keyboard: bool) -> void:
	root.size = profile[1]
	host.display_layout.refresh_with_mobile_metrics(profile[1], 1.0, profile[2], profile[3] if keyboard else 0)
	await HostFixture.settle(self, 12)


## The part of `control` its scroll areas, the screen and the keyboard leave visible.
func _visible_part(control: Control) -> Rect2:
	var rect := control.get_global_rect().intersection(host.display_layout.logical_rect())
	var ancestor := control.get_parent()
	while ancestor is Control:
		if ancestor is ScrollContainer or (ancestor as Control).clip_contents:
			rect = rect.intersection((ancestor as Control).get_global_rect())
		ancestor = ancestor.get_parent()
	return rect


func _check_field(field: LineEdit, label: String) -> void:
	check(field.has_focus(), label + ": fixture: the field is being typed in")
	check_ge(_visible_part(field).size.y, minf(field.size.y, 44.0) - 0.5, label + ": the whole field shows")


func _check_inside(control: Control, label: String) -> void:
	check(host.display_layout.logical_rect().grow(0.5).encloses(control.get_global_rect()), "%s: %s stays above the keyboard" % [label, control.name if control.text.is_empty() else control.text])


func test_save_and_rename_show_their_field_in_landscape() -> void:
	for profile: Array in LANDSCAPE + PORTRAIT + [IPAD]:
		await _display(profile, false)
		host.save_dialog.open("Dry Gulch", {"population": 1200})
		await HostFixture.settle(self, 6)
		# Raise the keyboard, put it away and raise it again over the same dialog.
		for up: bool in [true, false, true]:
			await _display(profile, up)
			_check_field(host.save_dialog.name_edit, "Save %s keyboard %s" % [profile[0], up])
			_check_inside(host.save_dialog.save_button, "Save " + profile[0])
			_check_inside(host.save_dialog.cancel_button, "Save " + profile[0])
			for button: Button in host.save_dialog.panel.find_children("*", "Button", true, false):
				check_ge(minf(button.size.x, button.size.y), 44.0, "touch-sized")
		host.save_dialog.close()
		await _display(profile, false)
		host.session.prompt_rename()
		await HostFixture.settle(self, 6)
		await _display(profile, true)
		_check_field(host.notice_dialog.line_edit, "Rename " + profile[0])
		for button: Button in host.notice_dialog.choice_buttons: _check_inside(button, "Rename " + profile[0])
		host.notice_dialog.dismiss()


func test_the_full_title_bar_returns_with_the_keyboard_away() -> void:
	await _display(LANDSCAPE[0], false)
	host.save_dialog.open("Dry Gulch")
	await HostFixture.settle(self, 8)
	var bar := host.save_dialog.panel.get_meta("window_chrome").title_bar as Control
	var full := bar.size.y
	await _display(LANDSCAPE[0], true)
	check_lt(bar.size.y, full, "the title bar gives the field its padding")
	await _display(LANDSCAPE[0], false)
	check_eq(bar.size.y, full)


func test_street_names_shows_its_field_in_landscape() -> void:
	host.select_tool(Tools.Kind.ROAD)
	check(host.handle_drag(Vector2i(50, 60), Vector2i(56, 60)).ok)
	for profile: Array in LANDSCAPE:
		await _display(profile, false)
		host.street_names.enter()
		await HostFixture.settle(self, 6)
		var field: LineEdit = host.street_names.panel.name_edit
		field.grab_focus()
		await _display(profile, true)
		_check_field(field, "Street Names " + profile[0])
		host.street_names.finish()
		await HostFixture.settle(self, 2)


func test_open_new_city_makes_room_for_the_keyboard() -> void:
	for profile: Array in PORTRAIT + LANDSCAPE + [IPAD]:
		await _display(profile, false)
		var dialog := host.new_city_dialog
		dialog.open()
		await HostFixture.settle(self, 8)
		var before := dialog.panel.size
		await _display(profile, true)
		var label := "New City " + String(profile[0])
		check(host.display_layout.logical_rect().grow(0.5).encloses(dialog.panel.get_global_rect()), label + ": the window fits above the keyboard")
		_check_inside(dialog.start_button, label)
		_check_inside(dialog.cancel_button, label)
		_check_field(dialog.name_edit, label)
		dialog.seed_edit.grab_focus()
		await _display(profile, false)
		check(dialog.panel.size.is_equal_approx(before), label + ": the window grows back")
		await _display(profile, true)
		_check_field(dialog.seed_edit, label + " seed")
		dialog.close()
		await _display(profile, false)
		dialog.open()
		await HostFixture.settle(self, 6)
		check_eq((dialog.panel.get_meta("window_chrome").body_scroll as ScrollContainer).scroll_vertical, 0, label + ": it opens again at its top")
		dialog.close()
