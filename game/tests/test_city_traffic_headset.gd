# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## On a headset, ambient traffic shrinks with the actor share (its caps too,
## so a dense city cannot fill them anyway), lives only around the camera and
## steps less often. With the ordinary settings nothing changes.
extends "res://tests/test_case.gd"


func _dense_city() -> City:
	var city := flat_city()
	for y: int in range(10, 110, 2):
		for x: int in range(5, 120):
			city.building.put(x, y, NetworkShapes.shape_id(NetworkShapes.Family.ROAD, 10))
			city.building.put(x, y + 1, Buildings.COM_1X1_FIRST)
	return city


func _counts(traffic: CityTraffic3D) -> Dictionary:
	var counts := {"vehicles": 0, "pedestrians": 0}
	for actor: Dictionary in traffic.actors:
		counts["pedestrians" if actor.type == &"pedestrian" else "vehicles"] += 1
	return counts


func test_ordinary_settings_fill_the_ordinary_caps() -> void:
	var traffic := CityTraffic3D.new()
	traffic.bind_city(_dense_city())
	traffic.advance(0, true)
	var counts := _counts(traffic)
	check_eq(counts.vehicles, CityTraffic3D.MAX_VEHICLES - 24, "the dense city fills the road budget")
	check_eq(counts.pedestrians, CityTraffic3D.MAX_PEDESTRIANS, "and the pedestrian cap")
	check_eq(traffic.explore_step, CityTraffic3D.STEP)
	traffic.free()


func test_actor_share_scales_the_caps_of_a_dense_city() -> void:
	var traffic := CityTraffic3D.new()
	traffic.bind_city(_dense_city())
	traffic.actor_share = 0.25
	traffic.advance(0, true)
	var counts := _counts(traffic)
	check(counts.vehicles <= roundi(CityTraffic3D.MAX_VEHICLES * 0.25) - 24, "vehicles stay under the scaled cap: %d" % counts.vehicles)
	check(counts.pedestrians <= roundi(CityTraffic3D.MAX_PEDESTRIANS * 0.25), "pedestrians stay under the scaled cap: %d" % counts.pedestrians)
	check_gt(counts.pedestrians, 0)
	traffic.actor_share = 1.0
	traffic.advance(0, true)
	counts = _counts(traffic)
	check_eq(counts.pedestrians, CityTraffic3D.MAX_PEDESTRIANS, "the ordinary share fills the cap again")
	traffic.free()


func test_focus_radius_keeps_traffic_around_the_camera() -> void:
	var traffic := CityTraffic3D.new()
	var city := _dense_city()
	traffic.bind_city(city)
	root.add_child(traffic)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.global_position = Vector3(30.0, 4.0, 30.0)
	traffic.focus_radius = 20.0
	traffic.advance(0, true, [], camera)
	check_gt(traffic.actors.size(), 20, "traffic remains around the camera")
	var inside := true
	for actor: Dictionary in traffic.actors:
		inside = inside and Vector2(actor.cell).distance_to(Vector2(30.0, 30.0)) <= 20.0
	check(inside, "every ambient actor is within the radius")
	# Moving well away re-plans: traffic follows the camera.
	camera.global_position = Vector3(90.0, 4.0, 90.0)
	traffic.advance(0, true, [], camera)
	var followed := true
	for actor: Dictionary in traffic.actors:
		followed = followed and Vector2(actor.cell).distance_to(Vector2(90.0, 90.0)) <= 20.0
	check(followed, "traffic follows the camera")
	traffic.focus_radius = 0.0
	traffic.advance(0, true, [], camera)
	var far := false
	for actor: Dictionary in traffic.actors:
		far = far or Vector2(actor.cell).distance_to(Vector2(90.0, 90.0)) > 40.0
	check(far, "without a radius the whole city has traffic again")
	traffic.free()
	camera.free()


func test_headset_step_is_used_for_perspective_views() -> void:
	var traffic := CityTraffic3D.new()
	traffic.bind_city(_dense_city())
	root.add_child(traffic)
	var camera := Camera3D.new()
	root.add_child(camera)
	traffic.explore_step = 1.0 / 20.0
	traffic.advance(0.01, false, [], camera)
	check_eq(traffic.statistics.simulation_hz, 20, "perspective views step at the headset rate")
	traffic.explore_step = CityTraffic3D.STEP
	traffic.advance(0.01, false, [], camera)
	check_eq(traffic.statistics.simulation_hz, 30)
	traffic.free()
	camera.free()
