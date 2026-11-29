# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The real link and the real companion together, as two processes on this
## machine. This process is the Build device (Main with an included city,
## hosting on 127.0.0.1); a second, headless copy of the game started with
## --vr-companion is the headset. The headset joins by launch arguments and
## reports what it sees, one JSON line per event, to a file this test reads.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const CITY := "res://assets/cities/Salton Shores.sc2d"
const PREFS := "user://test_vr_end_to_end.cfg"
const HEADSET_PREFS := "user://test_vr_end_to_end_headset.cfg"
const REPORT := "user://test_vr_end_to_end_report.jsonl"
const LOG := "user://test_vr_end_to_end_headset.log"
## Engine diagnostics that make a run unclean, as tools/run_tests.py checks them.
const ENGINE_ERROR := "SCRIPT ERROR:|Parse Error:|Compile Error:|(?:^|\\n)(?:ERROR|WARNING):|ObjectDB instances leaked|resources still in use"

var host: GameHost
var link: CompanionLinkHost
var pid := -1
var _events: Array[Dictionary] = []
var _read_lines := 0
var _deadline := 0


func before_each() -> void:
	root.size = Vector2i(1280, 800)
	for path: String in [REPORT, LOG, HEADSET_PREFS]: _remove(path)
	host = MAIN.instantiate()
	host.preferences_path = PREFS
	root.add_child(host)
	_deadline = Time.get_ticks_msec() + 110000


func after_each() -> void:
	if pid > 0 and OS.is_process_running(pid): OS.kill(pid)
	pid = -1
	if is_instance_valid(link): link.stop()
	if host.sim._ctx != null: host.sim._ctx.systems.clear()
	host.sim.systems.clear()
	host.free()
	for path: String in [PREFS, REPORT, LOG, HEADSET_PREFS]: _remove(path)
	await physics_frame


func _remove(path: String) -> void:
	if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Read new report lines from the headset.
func _poll_report() -> void:
	if not FileAccess.file_exists(REPORT): return
	var lines := FileAccess.get_file_as_string(REPORT).split("\n", false)
	for index in range(_read_lines, lines.size()):
		var parsed: Variant = JSON.parse_string(lines[index])
		if parsed is Dictionary: _events.append(parsed)
	_read_lines = lines.size()


func _last(event: String) -> Dictionary:
	for index in range(_events.size()-1, -1, -1):
		if _events[index].get("event") == event: return _events[index]
	return {}


## Run frames until `condition` holds or `seconds` (or the whole test's
## budget) runs out. Frames keep both the link and Main running.
func _wait(condition: Callable, seconds: float) -> bool:
	var until := mini(Time.get_ticks_msec()+int(seconds*1000.0), _deadline)
	while Time.get_ticks_msec() < until:
		_poll_report()
		if bool(condition.call()): return true
		await process_frame
	_poll_report()
	return bool(condition.call())


func _start_headset(port: int, code: String) -> void:
	var arguments := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://").trim_suffix("/"),
		"--log-file", ProjectSettings.globalize_path(LOG), "--",
		"--vr-companion", "--vr-join=127.0.0.1:%d" % port, "--vr-code=%s" % code,
		"--vr-report=%s" % ProjectSettings.globalize_path(REPORT), "--vr-exit-after-disconnect",
		"--vr-prefs=%s" % HEADSET_PREFS])
	pid = OS.create_process(OS.get_executable_path(), arguments)


## A straight run of empty, flat, dry ground where a road can be built.
func _road_site(city: City) -> Array[Vector2i]:
	for y: int in range(8, City.HEIGHT-8):
		var run := 0
		for x: int in range(8, City.WIDTH-8):
			var cell := Vector2i(x, y)
			var open: bool = city.building.at(x, y) == 0 and city.terrain.at(x, y) == Terrain.FLAT and city.zone.at(x, y) == 0
			run = run+1 if open else 0
			if run == 5: return [Vector2i(x-4, y), cell]
	return []


func test_build_device_and_headset_explore_one_city() -> void:
	check(host.session.open_included_city(CITY), "the Build device opens an included city")
	host.sim.set_speed(GameClock.Speed.PAUSED)
	link = host.companion_host()
	link.bind_address = "127.0.0.1"
	link.port = 48300 + randi() % 400
	link.beacon_enabled = false
	link.live_clock = false
	check_eq(link.start(host), OK, "hosting on the loopback address")
	var entered := [0]
	link.explore_entered.connect(func() -> void: entered[0] += 1)
	_start_headset(link.port, link.pairing_code)
	check_gt(pid, 0, "the headset process started")
	if pid <= 0: return

	# Join, the city and Explore.
	check(await _wait(func() -> bool: return link.has_headset(), 40.0), "the headset joined with the code")
	check(await _wait(func() -> bool: return entered[0] > 0 and not _last("explore").is_empty(), 50.0), "the headset entered Explore and said so")
	var first_city := _last("city")
	check_eq(String(first_city.get("name", "")), host.sim.city.name, "the headset opened the Build device's city")
	check_eq(String(first_city.get("hash", "")), VrCompanion.city_hash(host.sim.city), "byte for byte")
	if _last("explore").is_empty(): return

	# The paused clock holds the city while the headset explores.
	var days := [0]
	host.sim.day_advanced.connect(func(_y: int, _m: int, _d: int) -> void: days[0] += 1)
	host.sim.set_speed(GameClock.Speed.FASTEST)
	check(not host.sim.is_processing(), "the city clock is held")
	await _wait(func() -> bool: return false, 1.0)
	check_eq(days[0], 0, "no day passes while held")

	# Poses reach the Build device's minimap.
	check(await _wait(func() -> bool: return not link.last_pose().is_empty(), 10.0), "the explorer's position arrives")
	var explore := _last("explore")
	var pose := link.last_pose()
	check_lt((pose.position as Vector3).distance_to(Vector3(float(explore.x), float(explore.y), float(explore.z))), .5, "at the headset's walker")
	var marker := host.mini_map.explore_marker()
	check(not marker.is_empty() and bool(marker.get("remote", false)), "the minimap shows the headset explorer")

	# Live clock: real days and a Build edit reach the headset.
	link.live_clock = true
	check(host.sim.is_processing(), "the live clock releases the city")
	check(await _wait(func() -> bool: return days[0] >= 3, 20.0), "days pass on the Build device")
	host.sim.set_speed(GameClock.Speed.PAUSED)
	var site := _road_site(host.sim.city)
	check_eq(site.size(), 2, "a place for a road")
	if site.size() == 2:
		host.select_tool(Tools.Kind.ROAD)
		var built := host.handle_drag(site[0], site[1])
		check(bool(built.get("ok", false)) and bool(built.get("applied", false)), "the Build player builds a road: %s" % str(built.get("reason", "")))
		check_ne(host.sim.city.building.at(site[0].x, site[0].y), 0)
	# The link sends what changed within a second; then both cities must match.
	await _wait(func() -> bool: return false, 1.5)
	var seq := link.delta_seq()
	var host_hash := VrCompanion.city_hash(host.sim.city)
	check_gt(seq, 0, "changes were sent")
	check(await _wait(func() -> bool: return int(_last("city").get("seq", -1)) >= seq, 15.0), "the headset applied every change")
	check_eq(int(_last("city").get("seq", -1)), seq)
	check_eq(String(_last("city").get("hash", "")), host_hash, "after live days and a road the headset's city matches the Build device's")
	check_eq(int(_last("city").get("day", -1)), host.sim.city.day)

	# Hosting stops: the headset goes back to its lobby and quits cleanly.
	link.stop()
	check(await _wait(func() -> bool: return not _last("disconnected").is_empty(), 15.0), "the headset hears the host stop")
	check(String(_last("disconnected").get("reason", "")).contains("stopped hosting"), str(_last("disconnected")))
	check_eq(int(_last("disconnected").get("state", -1)), VrCompanion.State.LOBBY, "back in the lobby")
	check(await _wait(func() -> bool: return not OS.is_process_running(pid), 20.0), "the headset quit after reporting")
	if not OS.is_process_running(pid) and OS.has_method("get_process_exit_code"):
		check_eq(int(OS.call("get_process_exit_code", pid)), 0, "with a clean exit code")
	var log_text := FileAccess.get_file_as_string(LOG)
	check(log_text.length() > 0, "the headset wrote its log")
	var problems := RegEx.create_from_string(ENGINE_ERROR)
	var found := problems.search(log_text)
	check(found == null, "the headset's log has no engine errors: %s" % (log_text.substr(maxi(0, found.get_start()-200), 600) if found != null else ""))
	check(FileAccess.file_exists(HEADSET_PREFS), "the headset kept its settings in its own file")
