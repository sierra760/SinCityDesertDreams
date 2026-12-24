# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A question with a long text shows its choices without a swipe on a phone
## held sideways, before Choose can accept one.
extends "res://tests/exploration/async_test_case.gd"

const HostFixture := preload("res://tests/helpers/host_fixture.gd")
const SPEECH := "Sky Ranger 7 is fueled and ready, parked 120 m northeast. Take a whole patrol shift and I'll radio calls as they come in, or pick one job yourself. Medevacs need a gentle landing beside the patient, pursuits need your spotlight on the suspect, traffic reports need a steady hover and charter passengers need, well, patience.\n\nNew on the roster? Good. We've got calls stacking up. Patrol points are bragging rights only; city funds never change."
const CHOICES := ["Patrol shift: three radio calls", "Medevac or search and rescue", "Police pursuit", "Traffic report for KDSD radio", "VIP charter flight", "Show my logbook", "Maybe later"]
var host: GameHost
var dialog: ConstructionChoiceDialog


func before_each() -> void:
	host = HostFixture.make_host(self, "phone-question")
	dialog = host.choice_dialog


func after_each() -> void:
	host.free()
	await process_frame


func _display(size: Vector2i, safe: Rect2i, mobile := true) -> void:
	root.size = size
	if mobile: host.display_layout.refresh_with_mobile_metrics(size, 1.0, safe)
	else: host.display_layout.refresh_with_metrics(size, 1.0)
	await HostFixture.settle(self, 8)


func _ask(count: int) -> void:
	var options: Array = []
	for i in count: options.append({"key": StringName("c%d" % i), "label": CHOICES[i], "cost": 0})
	dialog.open("Captain Dee Vance", SPEECH, options, 0, "Choose", "Close")
	dialog.price_label.hide()
	for i in count: dialog.option_buttons[i].text = CHOICES[i]
	await HostFixture.settle(self, 10)


func _shown_options() -> int:
	var body := (dialog.panel.get_meta("window_chrome").body_scroll as Control).get_global_rect().grow(0.5)
	var shown := 0
	for button: Button in dialog.option_buttons:
		if body.encloses(button.get_global_rect()): shown += 1
	return shown


func test_choices_show_at_once_on_a_sideways_phone() -> void:
	for profile: Array in [[Vector2i(667, 375), Rect2i(0, 0, 667, 375)], [Vector2i(844, 390), Rect2i(47, 0, 750, 369)], [Vector2i(874, 402), Rect2i(59, 0, 756, 381)]]:
		await _display(profile[0], profile[1])
		await _ask(7)
		check(host.display_layout.logical_rect().grow(0.5).encloses(dialog.panel.get_global_rect()), "%s: the question fits" % profile[0])
		check_ge(_shown_options(), 4, "%s: the first choices show beside the speech" % profile[0])
		check(not dialog.body_label.get_global_rect().intersects(dialog.option_buttons[0].get_global_rect()))
		check_gt(dialog.body_label.size.x, 200.0, "%s: the speech keeps a readable width" % profile[0])
		check(dialog.build_button.is_visible_in_tree() and dialog.cancel_button.is_visible_in_tree())
		dialog.cancel()
		await _ask(4)
		check_eq(_shown_options(), 4, "%s: all four choices show" % profile[0])
		dialog.cancel()


func test_upright_and_roomy_screens_keep_the_text_above_the_choices() -> void:
	await _display(Vector2i(844, 390), Rect2i(47, 0, 750, 369))
	await _ask(4)
	check_gt(dialog.option_buttons[0].global_position.x, dialog.body_label.get_global_rect().end.x - 1.0, "side by side")
	await _display(Vector2i(390, 844), Rect2i(0, 47, 390, 763))
	await HostFixture.settle(self, 8)
	check_ge(dialog.option_buttons[0].global_position.y, dialog.body_label.get_global_rect().end.y - 0.5, "turning the phone stacks the open question again")
	check(host.display_layout.logical_rect().grow(0.5).encloses(dialog.panel.get_global_rect()))
	check_eq(_shown_options(), 4)
	dialog.cancel()
	await _display(Vector2i(1280, 800), Rect2i(), false)
	await _ask(7)
	check_ge(dialog.option_buttons[0].global_position.y, dialog.body_label.get_global_rect().end.y - 0.5)
	check_eq(dialog.panel.size.x, 400.0, "desktop keeps its width")
	check_eq(_shown_options(), 7)
	dialog.cancel()
