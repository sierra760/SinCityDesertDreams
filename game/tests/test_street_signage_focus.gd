# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A headset builds street signs only around the explorer: none before the
## explorer is seen, the near ones once it is, re-centred after moving a
## quarter of the radius without planning the whole city again, and every
## sign again when the radius is switched off.
extends "res://tests/exploration/street_signs_case.gd"


func _see(s: Dictionary, camera: Camera3D, cell: Vector2) -> void:
	camera.global_position = Vector3(cell.x, 1.0, cell.y)
	s.layer._process(0.0)


func test_signs_follow_the_explorer_within_the_radius() -> void:
	if not _available(): return
	var f := Fixtures.junction()
	var s := _layer(f)
	check(s.names.assign(_keys(f.arms.north), "Palm Avenue", f.topology.revision).ok)
	check(s.names.assign(_keys(f.arms.east), "Fremont Street", f.topology.revision).ok)
	var everywhere := sign_names_at(s.layer)
	check_eq(everywhere, ["Fremont Street", "Palm Avenue"], "the ordinary view builds the junction's sign")
	var camera := Camera3D.new()
	root.add_child(camera)
	s.view._exploration_camera = camera
	s.layer.focus_radius = 6.0
	check(s.layer.is_processing(), "a radius follows the explorer")
	check_eq(_signs(s.layer).size(), 0, "nothing is built until the explorer is seen")
	_see(s, camera, Vector2(8.5, 9.5))
	check_eq(sign_names_at(s.layer), everywhere, "the sign beside the explorer is built")
	var plan: Dictionary = s.layer._plan
	var built := _signs(s.layer)[0].get_instance_id()
	var signature: Array = s.layer._signature
	_see(s, camera, Vector2(9.5, 9.5))
	check(s.layer._signature == signature, "a move under a quarter of the radius changes nothing")
	check_eq(_signs(s.layer)[0].get_instance_id(), built)
	_see(s, camera, Vector2(40.0, 40.0))
	check_eq(_signs(s.layer).size(), 0, "a sign beyond the radius is released")
	check(is_same(plan, s.layer._plan), "re-centring filters the plan, it does not plan the city again")
	check_eq(s.layer.diagnostics.size(), 0, "placement results are kept for the whole city")
	_see(s, camera, Vector2(7.0, 8.0))
	check_eq(sign_names_at(s.layer), everywhere, "coming back builds it again")
	s.layer.focus_radius = 0.0
	check(not s.layer.is_processing())
	check_eq(sign_names_at(s.layer), everywhere, "no radius is the whole city again")
	_see(s, camera, Vector2(40.0, 40.0))
	check_eq(sign_names_at(s.layer), everywhere, "without a radius the explorer's position does not matter")
	camera.free()
	_dispose(s)


func test_a_rename_inside_the_radius_still_shows() -> void:
	if not _available(): return
	var f := Fixtures.junction()
	var s := _layer(f)
	var camera := Camera3D.new()
	root.add_child(camera)
	s.view._exploration_camera = camera
	s.layer.focus_radius = 6.0
	_see(s, camera, Vector2(8.5, 8.5))
	check(s.names.assign(_keys(f.arms.north), "Palm Avenue", f.topology.revision).ok)
	check_eq(sign_names_at(s.layer), ["Palm Avenue"], "naming a street near the explorer shows at once")
	check(s.names.assign(_keys(f.arms.north), "Fremont Street", f.topology.revision).ok)
	check_eq(sign_names_at(s.layer), ["Fremont Street"])
	camera.free()
	_dispose(s)


## A long named street with a named cross street every 8 tiles.
func _avenue() -> Dictionary:
	var city := flat_city()
	Fixtures.road(city, Vector2i(4, 20), Vector2i(60, 20))
	for x: int in range(8, 57, 8): Fixtures.road(city, Vector2i(x, 18), Vector2i(x, 22))
	var f := Fixtures.from_city(city)
	var s := _layer(f)
	var main: Array[String] = []
	for x: int in range(4, 60): main.append("%d,20,open>%d,20,open" % [x, x + 1])
	check(s.names.assign(main, "Fremont Street", f.topology.revision).ok)
	for x: int in range(8, 57, 8):
		var cross: Array[String] = []
		for y: int in range(18, 22): cross.append("%d,%d,open>%d,%d,open" % [x, y, x, y + 1])
		check(s.names.assign(cross, "Cross %d" % x, f.topology.revision).ok)
	return s


func _keys_built(layer: Node) -> Array[String]:
	var keys: Array[String] = []
	for node: Node in layer._sources.get_children(): keys.append(String(node.get_meta("sign_key")))
	keys.sort()
	return keys


func _keys_near(layer: Node) -> Array[String]:
	var keys: Array[String] = []
	keys.assign(layer._near(layer._plan).keys())
	keys.sort()
	return keys


func test_walking_releases_far_signs_at_once_and_builds_near_ones_over_frames() -> void:
	if not _available(): return
	var s := _avenue()
	check_ge(_signs(s.layer).size(), 7, "every cross street has its sign")
	var camera := Camera3D.new()
	root.add_child(camera)
	s.view._exploration_camera = camera
	s.layer.focus_radius = 10.0
	camera.global_position = Vector3(8.5, 1.0, 20.5)
	s.layer._process(0.0)
	check_eq(_keys_built(s.layer), _keys_near(s.layer), "entering builds the near signs at once")
	check_eq(_keys_built(s.layer).size(), 2)
	# Walk 20 tiles east: two signs fall behind, two come into range.
	camera.global_position = Vector3(28.5, 1.0, 20.5)
	s.layer._focus = Vector2(28.5, 20.5)
	s.layer.refresh()
	check_eq(_keys_built(s.layer).size(), 0, "signs left behind are released at once")
	check_eq(s.layer._queue.size(), 2, "the near ones wait their turn")
	check(s.layer._distance(s.layer._queue[0][1]) <= s.layer._distance(s.layer._queue[1][1]), "nearest first")
	s.layer._build_queued(0)
	check_eq(s.layer._queue.size(), 1, "one per frame at the smallest budget")
	check_eq(_keys_built(s.layer).size(), 1)
	s.layer._build_queued(0)
	check_eq(_keys_built(s.layer), _keys_near(s.layer), "the signs within the radius exist once the queue is empty")
	check(s.layer._batches.get_child_count() > 0, "and are merged into batches")
	s.layer.focus_radius = 0.0
	check_eq(_signs(s.layer).size(), s.layer._plan.size(), "no radius builds the whole city again")
	check(s.layer._queue.is_empty())
	camera.free()
	_dispose(s)


func test_desktop_entry_builds_signs_around_the_resolved_spawn() -> void:
	if not _available(): return
	var s := _avenue()
	var all_keys := _keys_built(s.layer)
	check(s.layer.has_method("focus_explore_spawn"), "ordinary entry can supply the resolved spawn")
	if not s.layer.has_method("focus_explore_spawn"):
		_dispose(s)
		return
	s.layer.set_explore_active(false)
	s.layer.call("focus_explore_spawn", Vector3(8.5, 1, 20.5))
	s.layer.set_explore_active(true)
	var entry := _keys_built(s.layer)
	check(not entry.is_empty() and entry.size() < all_keys.size(), "the spawn has signs before movement, with distant intersections deferred")
	check_eq(entry, _keys_near(s.layer))
	var camera := Camera3D.new()
	root.add_child(camera)
	s.view._exploration_camera = camera
	_see(s, camera, Vector2(49.5,20.5))
	while not s.layer._queue.is_empty(): s.layer._build_queued(0)
	var traversed := _keys_built(s.layer)
	for key: String in _keys_near(s.layer):
		check(traversed.has(key), "the new area fills in when the camera moves")
	for key: String in entry:
		check(traversed.has(key), "visited signs remain ready if the explorer turns back")
	check(traversed.size() > entry.size(), "the distant streets are available as the explorer approaches")
	camera.free()
	_dispose(s)
