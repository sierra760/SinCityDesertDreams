# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Explore chooses the nearby traffic shown as detailed models a few times a
## second; between choices the chosen models still follow their actors every
## frame. With no interval the choice is made every frame, as before.
extends "res://tests/exploration/async_test_case.gd"

class CountingDetail:
	extends ExploreActorDetailManager
	var choices := 0
	func update(candidates: Array[Dictionary], camera: Camera3D) -> Dictionary:
		choices += 1
		return super.update(candidates, camera)

var host: Node3D


func after_each() -> void:
	if is_instance_valid(host): host.free()
	await process_frame


func fixture() -> Dictionary:
	host = Node3D.new()
	root.add_child(host)
	var traffic := CityTraffic3D.new()
	host.add_child(traffic)
	var city := flat_city()
	for x in range(4, 124): city.building.put(x, 20, NetworkShapes.shape_id(NetworkShapes.Family.ROAD, 10))
	traffic.bind_city(city)
	traffic.actors.clear()
	for i in 6:
		var cell := Vector2i(20 + i, 20)
		traffic.actors.append({"id": i + 1, "type": &"road", "kind": &"car", "domain": &"road", "cell": cell, "previous": cell - Vector2i(1, 0), "next": cell + Vector2i(1, 0), "lane": 0, "t": .5, "variant": 0, "turns": 0, "side": 1.0, "speed": 0.0, "length": .3, "stopped": true})
	traffic.set_detail_enabled(true)
	traffic.detail_manager = CountingDetail.new()
	traffic.detail_manager.bind(traffic)
	var camera := Camera3D.new()
	host.add_child(camera)
	camera.current = true
	var near: Transform3D = traffic.actor_pose(traffic.actors[0])
	camera.position = near.origin + Vector3(0, .3, .9)
	camera.look_at(near.origin)
	return {"traffic": traffic, "camera": camera}


func _choices(traffic: CityTraffic3D) -> int:
	return (traffic.detail_manager as CountingDetail).choices


func test_choices_follow_the_interval_and_models_move_every_frame() -> void:
	var f := fixture()
	var traffic: CityTraffic3D = f.traffic
	var camera: Camera3D = f.camera
	check_eq(traffic.detail_interval, .1, "ordinary Explore selects detailed actors at 10 Hz")
	traffic._render_delta = .03
	traffic._render(camera)
	var chosen: Array = traffic.detail_manager.debug_state().ids
	check(not chosen.is_empty(), "the near car is shown in detail")
	var after_first := _choices(traffic)
	var samples := int(traffic.detail_manager.debug_state().owner_updates)
	var visual: Node3D = traffic.detail_manager.current()[chosen[0]]
	var before := visual.global_position
	# The car moves along its lane; no new choice is due for 0.1 s.
	traffic.actors[0].t = .9
	traffic._render(camera)
	traffic._render(camera)
	check_eq(_choices(traffic), after_first, "no new choice inside the interval")
	check_eq(int(traffic.detail_manager.debug_state().owner_updates), samples + 2, "the chosen models are sampled every frame")
	check_ne(visual.global_position, before, "the chosen model follows its car between choices")
	traffic._render(camera)
	traffic._render(camera)
	check_gt(_choices(traffic), after_first, "a new choice once the interval has passed")


func test_no_interval_chooses_every_frame() -> void:
	var f := fixture()
	var traffic: CityTraffic3D = f.traffic
	var camera: Camera3D = f.camera
	traffic.detail_interval = 0.0
	traffic._render_delta = .03
	traffic._render(camera)
	var first := _choices(traffic)
	traffic._render(camera)
	traffic._render(camera)
	check_eq(_choices(traffic), first + 2, "every frame chooses again")

func test_empty_selection_waits_and_camera_cuts_and_claims_refresh_immediately() -> void:
	var f := fixture()
	var traffic: CityTraffic3D = f.traffic
	var camera: Camera3D = f.camera
	var near := camera.transform
	traffic._render_delta = .01
	camera.position.x += 60.0
	traffic._render(camera)
	check(traffic.detail_manager.is_empty())
	var first := _choices(traffic)
	traffic._render(camera)
	check_eq(_choices(traffic), first, "an empty street also waits between searches")
	camera.transform = near
	traffic._render(camera)
	check(traffic.detail_manager.contains("ambient:1"), "camera cut picks up the nearby car")
	check(not traffic.claim_vehicle(1).is_empty())
	traffic._render(camera)
	check(not traffic.detail_manager.contains("ambient:1"), "boarding immediately removes the traffic model")

func test_external_record_disappears_between_detail_choices() -> void:
	var f := fixture()
	var traffic: CityTraffic3D = f.traffic
	var camera: Camera3D = f.camera
	var point := traffic.actor_pose(traffic.actors[0]).origin
	traffic._render_delta = .01
	traffic._external.assign([{"presentation_id": -1, "kind": &"car", "presentation_position": point, "presentation_yaw": 0.0}])
	traffic._render(camera)
	check(traffic.detail_manager.contains("external:-1"))
	var first := _choices(traffic)
	traffic._render(camera)
	check_eq(_choices(traffic), first, "a retained external record waits between choices")
	traffic._external.clear()
	traffic._render(camera)
	check(not traffic.detail_manager.contains("external:-1"), "a disappearing vehicle immediately releases its detailed model")
