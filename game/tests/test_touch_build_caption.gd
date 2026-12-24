# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The price or refusal of a build shows where a finger does not cover it.
extends "res://tests/exploration/async_test_case.gd"

const HostFixture := preload("res://tests/helpers/host_fixture.gd")
var host: GameHost


func before_each() -> void:
	host = HostFixture.make_host(self, "touch-caption")
	host.select_tool(Tools.Kind.ROAD)


func after_each() -> void:
	host.free()
	await process_frame


func _finger(cell: Vector2i, pressed := true, dragging := false) -> Vector2:
	var at := host.city_view_3d.project_cell(cell)
	var event: InputEvent = InputEventScreenDrag.new() if dragging else InputEventScreenTouch.new()
	event.set("position", at)
	if not dragging: event.set("pressed", pressed)
	root.push_input(event, false)
	return at


func test_a_finger_never_covers_the_price_or_the_refusal() -> void:
	# Something in the way refuses the longer drag.
	host.sim.city.building.put(67, 60, 251)
	for profile: Array in [[Vector2i(375, 667), Rect2i(0, 20, 375, 647)], [Vector2i(667, 375), Rect2i(0, 0, 667, 375)],
			[Vector2i(390, 844), Rect2i(0, 47, 390, 763)], [Vector2i(844, 390), Rect2i(47, 0, 750, 369)], [Vector2i(1194, 834), Rect2i(0, 24, 1194, 790)]]:
		root.size = profile[0]
		host.display_layout.refresh_with_mobile_metrics(profile[0], 1.0, profile[1])
		host.city_view_3d.set_camera_state(Vector3(65.5, CityGeometry3D.surface_height(host.sim.city, Vector2i(65, 60)), 60.5), 0, 16)
		await HostFixture.settle(self, 6)
		await physics_frame
		for end: Vector2i in [Vector2i(66, 60), Vector2i(68, 60)]:
			_finger(Vector2i(64, 60))
			var at := _finger(end, true, true)
			await HostFixture.settle(self, 3)
			var caption := host.cursor_caption_3d
			var label := "%s '%s'" % [profile[0], caption.text]
			check(caption.visible and not caption.text.is_empty(), label + ": the caption shows")
			var rect := caption.get_global_rect()
			var nearest := at.clamp(rect.position, rect.end)
			check_ge(nearest.distance_to(at), 40.0, label + ": it is clear of the fingertip")
			check_lt(rect.get_center().y, at.y + 1.0, label + ": and above the hand")
			check(host.display_layout.logical_rect().encloses(rect), label + ": it stays on screen")
			check(caption.has_theme_stylebox_override("normal"), label + ": it has a face of its own")
			var cancel := InputEventScreenTouch.new()
			cancel.position = at
			cancel.canceled = true
			root.push_input(cancel, false)
			await HostFixture.settle(self, 2)
	host.construction.preview_drag(Vector2i(60, 60), Vector2i(62, 60))
	host.sync_3d_cursor()
	check(not host.cursor_caption_3d.has_theme_stylebox_override("normal"), "the pointer's caption comes back without a finger")
	host.construction.end_drag()


func test_a_mouse_keeps_the_caption_at_the_pointer() -> void:
	host.construction.preview_drag(Vector2i(60, 60), Vector2i(62, 60))
	host.sync_3d_cursor()
	var point := host.city_view_3d.project_cell(Vector2i(62, 60))
	check(host.cursor_caption_3d.position.is_equal_approx(point + Vector2(14, 20)), "the mouse caption is unchanged")
	check(not host.cursor_caption_3d.has_theme_stylebox_override("normal"))


func test_near_the_top_the_caption_moves_beside_or_below_the_finger() -> void:
	var available := Rect2(0, 40, 390, 700)
	var short := DisplayLayout.touch_caption_rect(Vector2(200, 80), Vector2(50, 28), available)
	check(short.end.x <= 140.0 and available.encloses(short), "a price goes beside it: %s" % short)
	var right := DisplayLayout.touch_caption_rect(Vector2(40, 80), Vector2(50, 28), available)
	check(right.position.x >= 100.0 and available.encloses(right), "or on its other side: %s" % right)
	var wide := DisplayLayout.touch_caption_rect(Vector2(200, 80), Vector2(360, 48), available)
	check(wide.position.y >= 140.0 and available.encloses(wide), "a long refusal goes below it: %s" % wide)
