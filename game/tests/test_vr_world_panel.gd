# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The world panel: rays become mouse events inside its SubViewport.
extends "res://tests/exploration/async_test_case.gd"

var panel: VrWorldPanel

func before_each() -> void:
	panel = VrWorldPanel.new()
	root.add_child(panel)
	await process_frame

func after_each() -> void:
	panel.free()

func _ray_at(local: Vector3) -> Array:
	var target := panel.global_transform*local
	var origin := panel.global_transform*Vector3(local.x, local.y, .05)
	return [origin, (target-origin).normalized()]

func test_ray_hits_map_to_pixels() -> void:
	var centre: Array = _ray_at(Vector3.ZERO)
	var hit := panel.ray_hit(centre[0], centre[1])
	check(not hit.is_empty())
	check((hit.pixel as Vector2).distance_to(Vector2(VrWorldPanel.PIXELS)*.5) < .5, "centre is the middle pixel")
	var corner: Array = _ray_at(Vector3(-panel.size.x*.5+.0001, panel.size.y*.5-.0001, 0))
	hit = panel.ray_hit(corner[0], corner[1])
	check((hit.pixel as Vector2).distance_to(Vector2.ZERO) < 4.0, "top left is pixel 0,0")
	var outside: Array = _ray_at(Vector3(panel.size.x, 0, 0))
	check(panel.ray_hit(outside[0], outside[1]).is_empty(), "beside the panel misses")
	var behind := panel.global_transform*Vector3(0, 0, -.05)
	check(panel.ray_hit(behind, panel.global_basis.z).is_empty(), "the back face does not take clicks")

func test_moved_and_turned_panel() -> void:
	panel.global_transform = Transform3D(Basis(Vector3.UP, 1.2)*Basis(Vector3.RIGHT, -.6), Vector3(3, 2, -1))
	var ray: Array = _ray_at(Vector3(panel.size.x*.25, -panel.size.y*.25, 0))
	var hit := panel.ray_hit(ray[0], ray[1])
	check((hit.pixel as Vector2).distance_to(Vector2(VrWorldPanel.PIXELS)*.75) < .5)

func test_pointing_clicks_a_button() -> void:
	var button := Button.new()
	button.position = Vector2(540, 350)
	button.size = Vector2(200, 100)
	panel.viewport.add_child(button)
	await process_frame
	var presses := [0]
	button.pressed.connect(func() -> void: presses[0] += 1)
	var pixel_local := Vector3((640.0/VrWorldPanel.PIXELS.x-.5)*panel.size.x, (.5-400.0/VrWorldPanel.PIXELS.y)*panel.size.y, 0)
	var ray: Array = _ray_at(pixel_local)
	check(panel.point(ray[0], ray[1], false))
	check(panel.is_hovering())
	check(panel.point(ray[0], ray[1], true))
	check(panel.point(ray[0], ray[1], false))
	check_eq(presses[0], 1, "press and release on the button clicks it once")
	var away: Array = _ray_at(Vector3(panel.size.x*.45, panel.size.y*.45, 0))
	panel.point(away[0], away[1], true)
	panel.point(away[0], away[1], false)
	check_eq(presses[0], 1, "a click elsewhere does not")
	var miss := panel.global_transform*Vector3(0, 0, .05)
	check(not panel.point(miss, Vector3.UP, false))
	check(not panel.is_hovering())

func test_hidden_panel_takes_nothing() -> void:
	panel.set_shown(false)
	var ray: Array = _ray_at(Vector3.ZERO)
	check(panel.ray_hit(ray[0], ray[1]).is_empty())
	panel.set_shown(true)
	check(not panel.ray_hit(ray[0], ray[1]).is_empty())

func test_a_stick_push_scrolls_the_list_under_the_pointer() -> void:
	var scroller := ScrollContainer.new()
	scroller.position = Vector2(340, 200)
	scroller.size = Vector2(600, 400)
	var list := VBoxContainer.new()
	for i: int in 60:
		var row := Label.new()
		row.text = "Row %d" % i
		list.add_child(row)
	scroller.add_child(list)
	panel.viewport.add_child(scroller)
	await process_frame
	await process_frame
	var pixel_local := Vector3((640.0/VrWorldPanel.PIXELS.x-.5)*panel.size.x, (.5-400.0/VrWorldPanel.PIXELS.y)*panel.size.y, 0)
	var ray: Array = _ray_at(pixel_local)
	panel.scroll(-1)
	await process_frame
	check_eq(scroller.scroll_vertical, 0, "nothing scrolls before the pointer is on the panel")
	check(panel.point(ray[0], ray[1], false))
	for i: int in 3: panel.scroll(-1)
	await process_frame
	check_gt(scroller.scroll_vertical, 0, "pushing down scrolls the list down")
	var down := scroller.scroll_vertical
	panel.scroll(1)
	await process_frame
	check_lt(scroller.scroll_vertical, down, "pushing up scrolls back")
