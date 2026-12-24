# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Expanded emergency details must leave independent Explore input targets.
extends "res://tests/exploration/async_test_case.gd"
const HostFixture := preload("res://tests/helpers/host_fixture.gd")
var host: GameHost
func before_each() -> void:
	host = HostFixture.make_host(self, "iphone-emergency-tests")
func after_each() -> void:
	host.free()
	await process_frame
func test_emergency_details_leave_phone_explore_touch_space() -> void:
	for display: Dictionary in [{"size":Vector2i(320,568),"safe":Rect2i(0,20,320,548)}, {"size":Vector2i(390,844),"safe":Rect2i(0,47,390,763)}, {"size":Vector2i(667,375),"safe":Rect2i(0,0,667,375)}, {"size":Vector2i(844,390),"safe":Rect2i(47,0,750,369)}]:
		root.size=display.size
		host.display_layout.refresh_with_mobile_metrics(root.size,1,display.safe)
		host.status_bar.set_population(1234567)
		if host.status_bar.has_method("set_tourists"): host.status_bar.call("set_tourists",2345678)
		host.status_bar.set_emergency_available(true)
		host.status_bar.set_alerts(PackedStringArray(["Emergency", "Power shortage", "Water shortage"]))
		host.show_message("Emergency crews are responding.")
		host.status_bar.set_details_open(true)
		host.explore_hud.set_touch_controls_enabled(true)
		host.explore_hud.show_session(true)
		host.explore_hud.set_status({"mode":0,"prompt":"Interact to ride the elevator"})
		await HostFixture.settle(self, 10)
		host.explore_hud.set_suspended(false)
		await HostFixture.settle(self, 10)
		var touch := host.explore_hud.touch_controls
		var status := host.explore_hud._status_panel.get_global_rect()
		for action: StringName in [&"move",&"menu"]+touch._mode_actions():
			check(not status.intersects(touch.control_rect(action)),"emergency summary clears "+str(action))
		check(not status.intersects(touch._move_label.get_global_rect()),"movement caption clears critical status")
		var tourists := host.status_bar.get("tourists_label") as Label
		check(tourists!=null,"emergency status includes tourists")
		if tourists!=null:
			var pop := host.status_bar.population_label
			check(pop.is_visible_in_tree() and tourists.is_visible_in_tree(),"emergency Details retains the visible count row")
			check(absf(pop.global_position.y-tourists.global_position.y)<1,"emergency counts remain adjacent")
			for label: Label in [pop,tourists]:
				var rect := label.get_global_rect()
				check(host.display_layout.logical_rect().grow(.1).encloses(rect),"emergency counter fits usable display")
				var ink := label.get_theme_font("font").get_string_size(label.text,HORIZONTAL_ALIGNMENT_LEFT,-1,label.get_theme_font_size("font_size"))
				check_ge(rect.size.x+.1,ink.x,"emergency counter text fits")
				check(not rect.intersects(host.status_bar._details_scroll.get_global_rect()),"scroll never covers fixed counts")
		check(host.status_bar.emergency_button.visible,"emergency action remains available in details")
		check_ge(host.status_bar.emergency_button.size.y,44)
		if host.status_bar.get("_details_scroll") != null:
			host.status_bar._details_scroll.ensure_control_visible(host.status_bar.emergency_button)
			await HostFixture.settle(self, 10)
			check(host.status_bar._details_scroll.get_global_rect().grow(.1).encloses(host.status_bar.emergency_button.get_global_rect()),"scroll reveals the complete emergency action")


# Guards against: a phone's Alerts button opening Details with the warnings
# drawn at no height, or below the part that shows without scrolling.
func test_phone_details_show_every_warning_first() -> void:
	for size_px: Vector2i in [Vector2i(320, 568), Vector2i(390, 844), Vector2i(844, 390)]:
		root.size = size_px
		host.display_layout.refresh_with_mobile_metrics(size_px, 1, Rect2i(Vector2i.ZERO, size_px))
		host.status_bar.set_alerts(PackedStringArray(["Power cut: 393 buildings", "Water cut: 399 buildings", "Education needed"]))
		host.show_message("Spent $190 · 17 tiles skipped: 13 too steep, 4 built on")
		host.status_bar.set_details_open(true)
		await HostFixture.settle(self, 10)
		var alerts := host.status_bar.alert_label
		check_ge(alerts.size.y, 18.0 * alerts.get_line_count(), "every line of the warnings has its height at %s" % size_px)
		check(host.status_bar._details_scroll.get_global_rect().grow(.1).encloses(alerts.get_global_rect()), "and shows without scrolling at %s" % size_px)
		check_ge(host.status_bar.message_label.size.y, 18.0 * host.status_bar.message_label.get_line_count(), "the whole message is shown too at %s" % size_px)
