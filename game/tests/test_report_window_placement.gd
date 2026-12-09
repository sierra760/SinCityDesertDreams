# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A report or settings window opens in the middle of the screen the first
## time it is shown, rather than with its corner at the centre (which pushed
## it into the bottom-right corner over the footer), and afterwards keeps
## the place it or the player chose.
extends "res://tests/exploration/async_test_case.gd"

const HostFixture := preload("res://tests/helpers/host_fixture.gd")
const WINDOWS: Array[String] = ["budget", "population", "graphs", "industries", "ordinances", "advisors",
	"newspaper", "city_maps", "neighbors", "tourism", "options", "help", "vegetation", "privacy", "license"]

var host: GameHost


func before_each() -> void:
	root.size = Vector2i(1280, 800)
	host = HostFixture.make_host(self, "report-window-placement-tests")
	await HostFixture.settle(self, 4)


func after_each() -> void:
	host.free()
	await process_frame


func _panel(w: Control) -> Control:
	var panel := w.get("_root") as Control
	if panel == null: panel = w.get("panel") as Control
	return panel


## The rect the window may use: the display below the menu bar.
func _usable() -> Rect2:
	var bounds := host.display_layout.logical_rect()
	var top := maxf(bounds.position.y, host.menu_bar.get_global_rect().end.y)
	return Rect2(Vector2(bounds.position.x, top), Vector2(bounds.size.x, bounds.end.y - top))


func test_windows_open_centred_on_first_show() -> void:
	var usable := _usable()
	for window_name: String in WINDOWS:
		var w := host.window_manager.open(window_name)
		check(w != null, window_name)
		await HostFixture.settle(self, 6)
		var panel := _panel(w)
		check(panel != null, "%s has a panel" % window_name)
		var rect := panel.get_global_rect()
		check(usable.grow(0.5).encloses(rect), "%s fits below the menu: %s" % [window_name, rect])
		if rect.size.x < usable.size.x - 2.0:
			check(absf(rect.get_center().x - usable.get_center().x) <= 2.0, "%s is centred horizontally: %s in %s" % [window_name, rect, usable])
		if rect.size.y < usable.size.y - 2.0:
			check(absf(rect.get_center().y - usable.get_center().y) <= 2.0, "%s is centred vertically: %s in %s" % [window_name, rect, usable])
		host.window_manager.close_all()
		await HostFixture.settle(self, 2)


func test_terrain_sources_dialog_opened_from_help_clears_the_menu() -> void:
	var help := host.open_window("help") as HelpWindow
	help.sources_button.pressed.emit()
	await HostFixture.settle(self, 8)
	var rect := help.sources_dialog.panel.get_global_rect()
	check(_usable().grow(-8.0).grow(0.5).encloses(rect), "terrain sources fit below the menu: %s" % rect)


func test_budget_leaves_the_footer_uncovered_on_desktop() -> void:
	var w := host.window_manager.open("budget")
	await HostFixture.settle(self, 6)
	var rect := _panel(w).get_global_rect()
	check(rect.end.y <= host.status_bar.get_global_rect().position.y, "Budget %s clears the footer %s" % [rect, host.status_bar.get_global_rect()])


func test_a_moved_window_keeps_its_place_when_reopened() -> void:
	var w := host.window_manager.open("graphs")
	await HostFixture.settle(self, 6)
	var panel := _panel(w)
	panel.position = Vector2(260, 90)
	await HostFixture.settle(self, 3)
	var placed := panel.position
	host.window_manager.close_all()
	await HostFixture.settle(self, 2)
	host.window_manager.open("graphs")
	await HostFixture.settle(self, 6)
	check(panel.position.is_equal_approx(placed), "reopened where it was left: %s vs %s" % [panel.position, placed])
