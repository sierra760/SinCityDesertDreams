# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Minimal test harness. A test file extends this, defines `func test_*()`
## methods, and is run headless with `godot --headless -s tests/<file>.gd`.
## The runner in tools/run_tests.py looks for the final "Results:" line.
extends SceneTree

## The player's own data folder. Nothing in it is ever cleared.
const PLAYER_USER_DIR := "SinCityDesertDreams"
## A run mark older than this belongs to a suite that never finished.
const RUN_MARK_SECONDS := 2400.0

var _passed := 0
var _failed := 0
var _current := ""
var _run_mark := ""


## No suite reaches the street-map, place-search or map-settings servers; suites that
## exercise them install fake backends.
class OfflineMapBackend:
	extends Node
	signal finished(result: int, code: int, headers: PackedStringArray, body: PackedByteArray)
	func start(_url: String, _headers: PackedStringArray) -> int: return ERR_UNAVAILABLE
	func abort() -> void: pass


func _init() -> void:
	var offline := func() -> Node: return OfflineMapBackend.new()
	TerrainBasemap.default_request_factory = offline
	TerrainPlaceSearch.default_request_factory = offline
	TerrainMapConfig.default_request_factory = offline
	if may_clear_user_copies(OS.get_user_data_dir(), String(ProjectSettings.get_setting("application/config/custom_user_dir_name", "")),
			bool(ProjectSettings.get_setting("application/config/use_custom_user_dir", false)), not OS.get_environment("TEST_GAME_PATH").is_empty()):
		_run_mark = clear_leftover_copies("user://")
	call_deferred("_run_all")


## Static factories must not outlive this script at engine shutdown.
func _finalize() -> void:
	if not _run_mark.is_empty(): DirAccess.remove_absolute(ProjectSettings.globalize_path(_run_mark))
	TerrainBasemap.default_request_factory = Callable()
	TerrainPlaceSearch.default_request_factory = Callable()
	TerrainMapConfig.default_request_factory = Callable()


## Whether `data_dir` is a private test folder whose leftover copies may be
## cleared: the runner's own "…Tests-…" folder, or the folder of a project the
## caller isolated for the runner. Never the player's folder, and never the
## engine's default folder for a project without a custom name.
static func may_clear_user_copies(data_dir: String, custom_name: String, custom_enabled: bool, isolated_by_caller: bool) -> bool:
	if not custom_enabled or custom_name.is_empty() or custom_name == PLAYER_USER_DIR: return false
	if data_dir.simplify_path().get_file() != custom_name: return false
	return custom_name.contains("Tests-") or isolated_by_caller


## Remove the autosaves and recovery copies an earlier suite left under
## `base`, so this suite's title does not offer to continue another suite's
## city. Shards started side by side share one folder: each suite leaves a
## run mark while it runs, and nothing is cleared while another suite's mark
## is fresh. Returns this suite's mark, to remove when it ends.
static func clear_leftover_copies(base: String) -> String:
	var marks := base.path_join("test-runs")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(marks))
	var mine := marks.path_join(str(OS.get_process_id()))
	var now := Time.get_unix_time_from_system()
	var alone := true
	for mark: String in DirAccess.get_files_at(marks):
		var path := marks.path_join(mark)
		if path == mine: continue
		if now - float(FileAccess.get_modified_time(path)) > RUN_MARK_SECONDS: DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		else: alone = false
	var file := FileAccess.open(mine, FileAccess.WRITE)
	if file != null: file.close()
	if not alone: return mine
	for folder: String in ["autosaves", "recovery"]:
		var dir := base.path_join(folder)
		if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(dir)): continue
		for leftover: String in DirAccess.get_files_at(dir):
			if folder == "recovery" or leftover.get_extension() == SaveFormat.EXTENSION:
				DirAccess.remove_absolute(ProjectSettings.globalize_path(dir.path_join(leftover)))
	return mine


func _run_all() -> void:
	before_all()
	for m in get_method_list():
		var n: String = m.name
		if n.begins_with("test_"):
			_current = n
			var before := _failed
			_require_synchronous("before_each", call("before_each"))
			_require_synchronous(n, call(n))
			_require_synchronous("after_each", call("after_each"))
			if _failed == before:
				_passed += 1
			else:
				print("  FAIL %s" % n)
	after_all()
	print("Results: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


## This runner does not wait for frames: a test that awaits would be counted
## before its checks run, so it fails here instead of passing silently.
func _require_synchronous(method_name: String, result: Variant) -> void:
	if result is Object and is_instance_valid(result) and (result as Object).get_class() == "GDScriptFunctionState":
		_failed += 1
		print("    %s: %s awaits frames; extend res://tests/exploration/async_test_case.gd so its checks run" % [_current, method_name])


func before_all() -> void: pass
func after_all() -> void: pass
func before_each() -> void: pass
func after_each() -> void: pass


func check(cond: bool, message: String = "") -> void:
	if not cond:
		_failed += 1
		print("    %s: %s" % [_current, message if message != "" else "check failed"])


func check_eq(actual, expected, message: String = "") -> void:
	if actual != expected:
		_failed += 1
		print("    %s: expected %s, got %s %s" % [_current, str(expected), str(actual), message])


func check_ne(actual, unexpected, message: String = "") -> void:
	if actual == unexpected:
		_failed += 1
		print("    %s: did not expect %s %s" % [_current, str(unexpected), message])


func check_gt(actual, floor_value, message: String = "") -> void:
	if not (actual > floor_value):
		_failed += 1
		print("    %s: expected > %s, got %s %s" % [_current, str(floor_value), str(actual), message])


func check_ge(actual, floor_value, message: String = "") -> void:
	if not (actual >= floor_value):
		_failed += 1
		print("    %s: expected >= %s, got %s %s" % [_current, str(floor_value), str(actual), message])


func check_lt(actual, ceiling, message: String = "") -> void:
	if not (actual < ceiling):
		_failed += 1
		print("    %s: expected < %s, got %s %s" % [_current, str(ceiling), str(actual), message])


func check_between(actual, lo, hi, message: String = "") -> void:
	if actual < lo or actual > hi:
		_failed += 1
		print("    %s: expected %s..%s, got %s %s" % [_current, str(lo), str(hi), str(actual), message])


## A flat, dry, empty city with the given funds. Tests build on it.
static func flat_city(funds: int = 20000, height: int = 4) -> City:
	var c := City.new()
	c.funds = funds
	for y in City.HEIGHT:
		for x in City.WIDTH:
			c.terrain.put(x, y, Terrain.FLAT)
			c.set_heights(x, y, height, 0)
	return c


## A bare simulation context for driving systems directly. The clock starts at
## its defaults; tests that depend on the city's date set it themselves.
static func make_context(c: City, seed_value: int = 7) -> SimContext:
	var ctx := SimContext.new()
	ctx.city = c
	ctx.stats = CityStats.new()
	ctx.rng = SimRng.new(seed_value)
	ctx.clock = GameClock.new()
	ctx.events = CityEvents.new()
	return ctx


## A Simulation node ready to advance, attached to the tree root.
func make_simulation(c: City, seed_value: int = 12345) -> Simulation:
	var sim := Simulation.new()
	root.add_child(sim)
	sim.setup(c, seed_value)
	return sim
