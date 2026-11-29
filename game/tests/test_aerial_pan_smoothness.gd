# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Held pan keys move the Build view by the same amount every frame, however
## hilly the ground under the view is. The camera target keeps resting on the
## ground (rotation pivots and zoom anchors there) by sliding along the view
## direction, which leaves the picture where it was.
extends "res://tests/test_case.gd"

const MainScene := preload("res://scenes/main.tscn")
const PREFS := "user://test_aerial_pan_smoothness.cfg"
var host: GameHost


func before_all() -> void:
	root.size = Vector2i(1280, 800)


## A hillside rising one level per tile across x 30..50, then ridges and
## valleys (one level per tile) in both directions past x 60.
static func _height(vx: int, vy: int) -> int:
	if vx < 60:
		return 4 + clampi(vx - 30, 0, 20)
	var ridge_x := absi((vx % 12) - 6)
	var ridge_y := absi((vy % 10) - 5)
	return 6 + ridge_x + ridge_y


func before_each() -> void:
	ViewPreferences.write({}, PREFS)
	host = MainScene.instantiate()
	host.preferences_path = PREFS
	root.add_child(host)
	var city := flat_city()
	city.name = "Hill Pan Test"
	var surface := TerrainSurface.new(4)
	for vy: int in TerrainSurface.VERTS_Y:
		for vx: int in TerrainSurface.VERTS_X:
			surface.set_vertex(vx, vy, _height(vx, vy))
	surface.project(city)
	host.start_new_city({"name": city.name, "seed": 4127, "difficulty": City.Difficulty.EASY}, city)
	host.found_city()
	host.sim.set_speed(GameClock.Speed.PAUSED)


func after_each() -> void:
	host.sim._ctx.systems.clear()
	host.sim.systems.clear()
	root.remove_child(host)
	host.free()
	host = null
	if FileAccess.file_exists(PREFS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFS))


## Pan `frames` steps as a held key would at 60 fps and return the largest
## difference between one frame's on-screen motion and the first frame's.
func _pan_wobble(axis: Vector2, frames: int) -> float:
	var view := host.city_view_3d
	var marker := Vector3(64, 0, 64)
	var previous := view.camera.unproject_position(marker)
	var first := Vector2.INF
	var worst := 0.0
	for i: int in frames:
		var forward := view.camera.global_basis.z
		forward.y = 0
		view._pan((view.camera.global_basis.x * axis.x + forward.normalized() * axis.y) * (1.0 / 60.0) * view.camera_size * 0.6)
		var now := view.camera.unproject_position(marker)
		var step := now - previous
		previous = now
		if first == Vector2.INF:
			first = step
		else:
			worst = maxf(worst, step.distance_to(first))
	return worst


func _ground_under(view: CityView3D) -> float:
	var cell := Vector2i(clampi(int(view.center.x), 0, City.WIDTH - 1), clampi(int(view.center.z), 0, City.HEIGHT - 1))
	var corners := CityGeometry3D.surface_corners(host.sim.city, cell)
	return CityGeometry3D.point_over_corners(corners, cell, Vector2(view.center.x - cell.x, view.center.z - cell.y)).y


func test_held_pan_moves_evenly_up_a_hillside() -> void:
	var view := host.city_view_3d
	check(host.sim.city.terrain_surface != null, "fixture keeps its native hillside")
	# Sideways across the screen and into the screen both cross the slope.
	for axis: Vector2 in [Vector2(1, 0), Vector2(0, -1), Vector2(1, -1)]:
		view.set_camera_state(Vector3(26, 2.5, 64), 0, 16.0)
		view._pan(Vector3.ZERO)
		var wobble := _pan_wobble(axis, 150)
		check(wobble < 0.01, "axis %s: picture moves evenly (worst frame differs by %.3f px)" % [axis, wobble])


func test_held_pan_moves_evenly_over_ridges() -> void:
	var view := host.city_view_3d
	for turn: int in 4:
		view.set_camera_state(Vector3(92, 8.0, 64), turn, 16.0)
		view._pan(Vector3.ZERO)
		var wobble := _pan_wobble(Vector2(1, -1), 120)
		check(wobble < 0.01, "rotation %d: picture moves evenly over ridges (worst %.3f px)" % [turn, wobble])


func test_target_stays_on_the_ground_while_panning() -> void:
	var view := host.city_view_3d
	view.set_camera_state(Vector3(26, 2.5, 90), 0, 16.0)
	var worst := 0.0
	# Screen-right climbs the hillside (east) at this rotation.
	for i: int in 400:
		view._pan(view.camera.global_basis.x * (1.0 / 60.0) * view.camera_size * 0.6)
		worst = maxf(worst, absf(view.center.y - _ground_under(view)))
	check(worst < 0.01, "camera target rests on the ground (worst %.4f)" % worst)
	check(view.center.y > 4 * CityGeometry3D.HEIGHT + 1.0, "the pan climbed the hill")


func test_flat_ground_pan_is_unchanged() -> void:
	var view := host.city_view_3d
	view.set_camera_state(Vector3(10, 4 * CityGeometry3D.HEIGHT, 64), 0, 16.0)
	view._pan(Vector3(2, 0, -1))
	check(view.center.distance_to(Vector3(12, 4 * CityGeometry3D.HEIGHT, 63)) < 0.0001, "flat ground pans exactly by the offset")


func test_held_pan_stops_at_the_map_edge_on_its_ground() -> void:
	var view := host.city_view_3d
	view.set_camera_state(Vector3(120, 8.0, 64), 0, 16.0)
	for i: int in 300:
		view._pan(Vector3(0.5, 0, 0))
	check_eq(view.center.x, float(City.WIDTH), "the target stops at the east edge")
	check(absf(view.center.y - _ground_under(view)) < 0.0001, "and rests on the ground there")
	var held := view.center
	view._pan(Vector3(0.5, 0, 0))
	check(view.center.distance_to(held) < 0.0001, "pushing past the edge holds still")
