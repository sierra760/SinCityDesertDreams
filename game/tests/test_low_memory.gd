# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A low-memory warning autosaves a changed city at a quiet moment and frees
## what the view can build again; phones also give up Explore's leftovers when
## it ends; and nothing of a city outlives opening another one.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const CITY := "res://assets/cities/Salton Shores.sc2d"
const OTHER := "res://assets/cities/Adaven.sc2d"

var host: GameHost
var view: CityView3D


func before_each() -> void:
	host = MAIN.instantiate()
	host.preferences_path = "user://low-memory.cfg"
	root.add_child(host)
	await process_frame
	check(host.load_city(CITY), "the city opens")
	view = host.city_view_3d
	host.sim.set_speed(GameClock.Speed.PAUSED)
	for i: int in 3: await process_frame


func after_each() -> void:
	host.free()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	await process_frame


func _warn() -> void:
	root.propagate_notification(NOTIFICATION_OS_MEMORY_WARNING)
	await process_frame
	await process_frame


func _signs() -> int:
	return view.street_signage.get_node("Assemblies").get_child_count()


func _occluders() -> int:
	return view.buildings.find_children("*", "OccluderInstance3D", true, false).size()


func _kept_world() -> Node:
	return view.world.get_node_or_null("TraversalWorld")


static func _solids(node: Node) -> int:
	var total := 0
	if node is CollisionObject3D: total += node.get_shape_owners().size()
	for child: Node in node.get_children(): total += _solids(child)
	return total


func _explore() -> bool:
	var entered: bool = host.exploration.enter(host.sim.city, view.center)
	check(entered, "Explore starts")
	await physics_frame
	return entered


func test_warning_autosaves_a_changed_city_once() -> void:
	host.files.mark_saved()
	await _warn()
	var before := CityFileFlow.autosave_files(host.files._autosave_group_now()).size()
	host.sim.city.funds += 1234
	await _warn()
	var path: String = host.files._last_autosave
	check(not path.is_empty() and FileAccess.file_exists(path), "a changed city is autosaved on a warning")
	if path.is_empty(): return
	check_eq(SaveFormat.load(path).city.funds, host.sim.city.funds, "the copy holds the change")
	var written: Dictionary = host.files._autosave_written.duplicate()
	await _warn()
	check_eq(host.files._autosave_written, written, "an unchanged city is not written again")
	check_eq(CityFileFlow.autosave_files(host.files._autosave_group_now()).size(), before + 1, "two warnings leave one new copy")
	check(host.files._autosave_since <= Time.get_ticks_msec(), "the next timed autosave is not pushed back")


## Warnings come close together. They must not use up every copy of the city.
func test_warnings_in_a_row_rewrite_the_newest_copy_only() -> void:
	host.files.mark_saved()
	for funds: int in [110, 120, 130]:
		host.sim.city.funds = funds
		check_eq(host.autosave(), OK)
	for funds: int in [501, 502, 503, 504]:
		host.sim.city.funds = funds
		await _warn()
	check_eq(_kept_funds(), [110, 120, 504], "the earlier copies stay")
	# Once the newest copy is as old as the usual spacing, the next one is used.
	host.files._autosave_slot_msec = Time.get_ticks_msec() - host.files._autosave_spacing_msec()
	host.sim.city.funds = 600
	await _warn()
	check_eq(_kept_funds(), [120, 504, 600])


func _kept_funds() -> Array:
	var funds: Array = []
	for path: String in CityFileFlow.autosave_files(host.files._autosave_group_now()): funds.append(SaveFormat.load(path).city.funds)
	funds.sort()
	return funds


func test_warning_waits_for_a_quiet_moment_and_respects_the_setting() -> void:
	host.files.mark_saved()
	host.sim.city.funds += 77
	host._drag_active = true
	await _warn()
	check(host.files._last_autosave.is_empty(), "nothing is written in the middle of a stroke")
	host._drag_active = false
	await create_timer(0.8).timeout
	check(not host.files._last_autosave.is_empty(), "it is written once the stroke ends")
	var last: Dictionary = host.files._autosave_written.duplicate()
	host.preferences["autosave_minutes"] = 0
	host.sim.city.funds += 77
	await _warn()
	check_eq(host.files._autosave_written, last, "autosaves turned off stay off")


func test_a_computer_keeps_explore_ready_until_a_warning() -> void:
	view.release_explore_caches = false
	if not await _explore(): return
	var signs := _signs()
	var occluders := _occluders()
	check_gt(signs, 0, "signs stand in Explore")
	check_gt(occluders, 0, "occluders are placed")
	host.exploration.leave()
	await process_frame
	check_eq([_signs(), _occluders(), _kept_world() != null], [signs, occluders, true], "a computer keeps them for a quick return")
	await _warn()
	check_eq([_signs(), _occluders(), _kept_world() != null, view.local_batches.statistics.nodes], [0, 0, false, 0], "a warning frees them")
	if not await _explore(): return
	check_eq([_signs(), _occluders()], [signs, occluders], "the next entry builds the same again")
	check(view.local_batches.is_complete(), "and the close-up batches")


func test_a_phone_frees_explore_when_it_ends() -> void:
	view.release_explore_caches = true
	if not await _explore(): return
	var signs := _signs()
	var occluders := _occluders()
	var surfaces: Dictionary = view.traversal_snapshot().networks
	var bodies := _solids(host.exploration.traversal)
	host.exploration.leave()
	await process_frame
	check(view.networks._physics_incremental == null and view.networks._physical_cache.is_empty(), "the resolved road surfaces go too")
	check_eq([_signs(), _occluders(), _kept_world() != null, view.local_batches.statistics.nodes], [0, 0, false, 0], "leaving Explore frees its leftovers")
	if not await _explore(): return
	check_eq([_signs(), _occluders()], [signs, occluders], "the next entry builds the same again")
	check(view.traversal_snapshot().networks == surfaces, "on exactly the same road surfaces")
	check_eq(_solids(host.exploration.traversal), bodies, "and with the same solid bodies")
	host.exploration.leave()


func test_warning_in_explore_keeps_what_is_near() -> void:
	if not await _explore(): return
	var near := _signs()
	var spawn: Vector3 = view.exploration_camera().global_position
	# Look around far away, as a long walk would, then come back.
	var signage := view.street_signage
	for spot: Vector2 in [Vector2(20, 20), Vector2(100, 100), Vector2(spawn.x, spawn.z)]:
		signage._focus = spot
		signage.refresh()
		signage._build_queued(1 << 30)
	check_gt(_signs(), near, "signs passed on the way are kept")
	await _warn()
	check(host.exploration.is_active(), "Explore goes on")
	check_eq(_signs(), near, "a warning frees the far ones only")
	check(_occluders() > 0 and view.local_batches.is_complete(), "the surroundings stay as they were")
	host.exploration.leave()


func test_another_city_leaves_nothing_of_the_last_one() -> void:
	view.release_explore_caches = false
	if not await _explore(): return
	host.exploration.leave()
	await process_frame
	var catalog := view.catalog
	var had := catalog.runtime_scenes.size()
	check(host.load_city(OTHER), "another city opens")
	for i: int in 3: await process_frame
	check_eq([_signs(), _occluders(), _kept_world() != null], [0, 0, false], "the last city's signs, occluders and collision world are gone")
	var used := {}
	for lot: Node in view.buildings.get_children(): used[lot.get_meta("code")] = true
	var unused := 0
	for key: Array in catalog.runtime_scenes:
		if not used.has(key[0]) and not Buildings.is_agricultural(key[0]): unused += 1
	check_eq(unused, 0, "models only the last city used are gone (of %d)" % had)
	check(catalog.scenes.is_empty(), "no source model is held beside its compiled one")
	for code: int in used: check(catalog.runtime_scenes.has([code, true]) or not catalog.entries.has(code), "models in use stay")
