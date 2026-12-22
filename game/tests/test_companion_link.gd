# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The VR headset link, with a Build host and a headset client in one process
## talking over the loopback interface.
extends "res://tests/test_case.gd"

## An included city with a shared terrain lattice, so terrain edits travel too.
const CITY_PATH := "res://assets/cities/Adaven.sc2d"
const RESORT := &"com_corner_store"
const GAME := &"slots"

## Stands in for GameHost's simulation holds.
class HoldOwner:
	extends RefCounted
	var sim: Simulation
	var holds: Dictionary = {}
	var before := true
	func acquire_sim_process_hold(owner: StringName) -> void:
		if holds.has(owner): return
		if holds.is_empty(): before = sim.is_processing()
		holds[owner] = true
		sim.set_process(false)
	func release_sim_process_hold(owner: StringName) -> void:
		if not holds.has(owner): return
		holds.erase(owner)
		if holds.is_empty(): sim.set_process(before)

var port := 0
var host_sim: Simulation
var link: CompanionLinkHost
var client: CompanionLinkClient
var headset_sim: Simulation
var holds: HoldOwner
var received: Array = []
var updates: Array = []
var reasons: Array = []
var starts: Array = []
var refusals: Array = []
var night := false


func before_each() -> void:
	port = 47400 + randi() % 400
	var loaded := SaveFormat.load(CITY_PATH)
	host_sim = Simulation.new()
	host_sim.setup(loaded.city, 11, null, loaded.snapshot)
	host_sim.restore(loaded.snapshot)
	host_sim.set_speed(GameClock.Speed.SLOW)
	# Outside the tree a Simulation is not processing until told; GameHost's
	# is, and the holds must restore what was there.
	host_sim.set_process(true)
	holds = HoldOwner.new()
	holds.sim = host_sim
	link = CompanionLinkHost.new()
	link.port = port
	link.bind_address = "127.0.0.1"
	link.beacon_enabled = false
	night = false
	link.night_mode_source = func() -> bool: return night
	client = CompanionLinkClient.new()
	received = []
	updates = []
	reasons = []
	starts = []
	refusals = []
	client.city_received.connect(func(doc: Dictionary) -> void: received.append(doc))
	client.city_updated.connect(func(summary: Dictionary) -> void: updates.append(summary))
	client.disconnected.connect(func(reason: String) -> void: reasons.append(reason))
	client.start_requested.connect(func(at_house: bool) -> void: starts.append(at_house))
	client.casino_refused.connect(func(reason: String) -> void: refusals.append(reason))
	headset_sim = null


func after_each() -> void:
	client.leave()
	client.stop_discovery()
	client.bind_simulation(null)
	link.stop()
	client.free()
	link.free()
	for s: Simulation in [host_sim, headset_sim]:
		if s != null: s.free()
	host_sim = null
	headset_sim = null


## Poll both ends until `done` holds or time runs out.
func _pump(done: Callable, limit_msec: int = 6000) -> bool:
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < limit_msec:
		link.poll()
		client.poll()
		if done.call(): return true
		OS.delay_msec(1)
	return bool(done.call())


func _start_host(live: bool = false) -> void:
	link.live_clock = live
	check_eq(link.start_for(host_sim, holds), OK, "the host starts listening")
	check_eq(link.pairing_code.length(), 6, "a six-digit code")


## Join with the right code, receive the city and set up the headset's own
## simulation from it, the way the companion does.
func _join() -> bool:
	_start_host()
	check_eq(client.join("127.0.0.1", port, link.pairing_code), OK)
	if not _pump(func() -> bool: return not received.is_empty() and not starts.is_empty()):
		check(false, "the headset receives the city")
		return false
	var doc: Dictionary = received[0]
	headset_sim = Simulation.new()
	headset_sim.setup(doc.city, 3, null, doc.snapshot)
	headset_sim.restore(doc.snapshot)
	client.bind_simulation(headset_sim)
	return true


## The city a fresh full send of the host's city would give the headset.
func _fresh_encode() -> String:
	var fresh := SaveFormat.load_bytes(SaveFormat.to_bytes(host_sim.city, host_sim.snapshot()))
	return JSON.stringify(SaveFormat.encode_city(fresh.city), "", false)


func _headset_encode() -> String:
	return JSON.stringify(SaveFormat.encode_city(headset_sim.city), "", false)


## Send what changed and wait until the headset applied every change set.
func _send_and_wait() -> bool:
	link.flush_delta()
	return _pump(func() -> bool: return client.delta_seq == link.delta_seq())


func test_in_memory_save_matches_the_file() -> void:
	var path := "user://companion_link_save.sc2d"
	check_eq(SaveFormat.save(path, host_sim.city, host_sim.snapshot()), OK)
	var from_file := SaveFormat.load(path)
	var bytes := SaveFormat.to_bytes(host_sim.city, host_sim.snapshot())
	check(not bytes.is_empty(), "the document encodes in memory")
	var from_memory := SaveFormat.load_bytes(bytes)
	check(from_file.ok and from_memory.ok)
	check_eq(JSON.stringify(SaveFormat.encode_city(from_memory.city)), JSON.stringify(SaveFormat.encode_city(from_file.city)), "memory and file give the same city")
	check_eq(JSON.stringify(from_memory.snapshot), JSON.stringify(from_file.snapshot), "and the same snapshot")
	check_eq(from_file.get("source_sha256", ""), FileAccess.get_sha256(path), "a file also reports which bytes were read")
	from_file.erase("source_sha256")
	check_eq(from_memory.keys(), from_file.keys(), "with the same result fields otherwise")
	var parsed: Dictionary = JSON.parse_string(bytes.get_string_from_utf8())
	check(SaveFormat.load_document(parsed).ok, "a parsed document loads too")
	check(not SaveFormat.load_bytes("[1, 2]".to_utf8_buffer()).ok, "other bytes are refused")
	check(SaveFormat.to_bytes(null).is_empty(), "no city, no document")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


func test_wrong_code_is_refused() -> void:
	_start_host()
	check_eq(client.join("127.0.0.1", port, "12345"), ERR_INVALID_PARAMETER, "a code must have six digits")
	var wrong := "000000" if link.pairing_code != "000000" else "111111"
	check_eq(client.join("127.0.0.1", port, wrong), OK)
	check(_pump(func() -> bool: return not reasons.is_empty()), "the host answers")
	check(not reasons.is_empty() and String(reasons[0]).contains("pairing code"), "the headset is told the code is wrong")
	check(received.is_empty(), "no city without the code")
	check(not link.has_headset(), "the host admits nobody")
	check(not client.is_joined())


func test_repeated_wrong_codes_change_the_code() -> void:
	_start_host()
	var first := link.pairing_code
	for attempt in CompanionLinkHost.MAX_FAILED_PROOFS:
		reasons.clear()
		var wrong := "%06d" % ((int(link.pairing_code) + 1 + attempt) % 1000000)
		check_eq(client.join("127.0.0.1", port, wrong), OK)
		_pump(func() -> bool: return not reasons.is_empty())
	check_ne(link.pairing_code, first, "guessing gets a fresh code")
	reasons.clear()
	check_eq(client.join("127.0.0.1", port, link.pairing_code), OK)
	_pump(func() -> bool: return not reasons.is_empty())
	check(not reasons.is_empty() and String(reasons[0]).contains("Too many"), "joining waits after repeated wrong codes")


func test_version_mismatch_is_refused() -> void:
	_start_host()
	client.version = "0.0-other"
	check_eq(client.join("127.0.0.1", port, link.pairing_code), OK)
	_pump(func() -> bool: return not reasons.is_empty())
	check(not reasons.is_empty() and String(reasons[0]).contains("same version"), "versions must match")
	check(received.is_empty())


func test_right_code_receives_the_whole_city() -> void:
	var joined := []
	link.headset_joined.connect(func(info: Dictionary) -> void: joined.append(info))
	if not _join(): return
	check(client.is_joined())
	check(link.has_headset())
	check_eq(joined.size(), 1, "the host reports the headset")
	var doc: Dictionary = received[0]
	check(doc.ok, "the document opens")
	check_eq(JSON.stringify(SaveFormat.encode_city(doc.city), "", false), _fresh_encode(), "the received city is the host's")
	check_eq(JSON.stringify(doc.snapshot), JSON.stringify(SaveFormat.load_bytes(SaveFormat.to_bytes(host_sim.city, host_sim.snapshot())).snapshot), "and so is its simulation")
	check(doc.has("view_center") and doc.has("at_house"), "the start the Build player picked comes along")
	check_eq(starts, [false], "the host sends the headset into Explore at the current view")
	check_eq(_headset_encode(), _fresh_encode(), "binding keeps the city identical")


func test_one_headset_at_a_time() -> void:
	if not _join(): return
	var second := CompanionLinkClient.new()
	var second_reasons := []
	second.disconnected.connect(func(reason: String) -> void: second_reasons.append(reason))
	check_eq(second.join("127.0.0.1", port, link.pairing_code), OK)
	var started := Time.get_ticks_msec()
	while second_reasons.is_empty() and Time.get_ticks_msec() - started < 6000:
		link.poll()
		client.poll()
		second.poll()
		OS.delay_msec(1)
	check(not second_reasons.is_empty() and String(second_reasons[0]).contains("Another headset"), "a second headset is turned away")
	check(client.is_joined(), "the first stays")
	second.free()


func test_deltas_over_a_year_rebuild_the_city_exactly() -> void:
	if not _join(): return
	var builder := Builder.new(host_sim.city, host_sim.stats, host_sim)
	var edits := 0
	var checks := 0
	for day in GameClock.DAYS_PER_YEAR:
		host_sim.advance_days(1)
		if day % 25 == 7:
			edits += _edit(builder, day)
		if day == 150:
			night = true
		if day == 100:
			check(_rename_a_street("Companion Way"), "a street is renamed on the Build device")
		check(_send_and_wait(), "day %d reaches the headset" % day)
		if day % 30 == 0 or day == GameClock.DAYS_PER_YEAR - 1:
			checks += 1
			var matches := _headset_encode() == _fresh_encode()
			check(matches, "after day %d the headset's city is the host's" % day)
			if not matches: break
	check_gt(edits, 4, "Build edits were made")
	var changed := {}
	# The first update is the full install when the headset bound its city.
	for summary: Dictionary in updates.slice(1):
		for key: Variant in summary.layers + summary.fields: changed[String(key)] = true
	for key: String in ["day", "funds", "signs", "facilities", "street_naming", "building", "zone", "traffic", "terrain_vertices", "altitude", "terrain"]:
		check(changed.has(key), "%s changes reached the headset" % key)
	check_gt(checks, 10)
	check_eq(headset_sim.city.day, host_sim.city.day, "the date follows")
	check_eq(headset_sim.clock.day, host_sim.city.day, "and the headset's clock shows it")
	check_eq(headset_sim.city.funds, host_sim.city.funds, "so does the treasury")
	check(client.night_mode, "night mode follows the Build view")
	var layers_now := CompanionCityDelta.layers_of(host_sim.city)
	var headset_layers := CompanionCityDelta.layers_of(headset_sim.city)
	for layer: String in layers_now:
		if layer == "altitude": continue
		check(layers_now[layer] == headset_layers[layer], "layer %s matches the host directly" % layer)


## One Build edit on open ground: a road, a sign, a demolition, a raised hill
## or new zoning.
func _edit(builder: Builder, day: int) -> int:
	var spot := _open_ground(day)
	if spot.x < 0: return 0
	var result: Dictionary
	match (day / 25) % 5:
		0: result = builder.apply(Tools.Kind.ROAD, spot, spot + Vector2i(3, 0))
		4:
			builder.apply(Tools.Kind.ROAD, spot + Vector2i(0, 1), spot + Vector2i(3, 1))
			result = builder.apply(Tools.Kind.ZONE_RES_LOW, spot, spot + Vector2i(3, 0))
		1: result = builder.place_sign(spot, "Day %d" % day)
		2:
			builder.apply(Tools.Kind.ROAD, spot, spot + Vector2i(2, 0))
			result = builder.apply(Tools.Kind.BULLDOZE, spot, spot + Vector2i(1, 0))
		3: result = builder.apply(Tools.Kind.RAISE_LAND, spot)
	return 1 if bool(result.get("ok", false)) else 0


## Name the first street the city's topology lists, as Street Names does.
func _rename_a_street(text: String) -> bool:
	var topology := StreetTopology.new()
	topology.rebuild(host_sim.city)
	var service := StreetNamingService.new()
	if not bool(service.bind_city(host_sim.city, topology).ok): return false
	var streets := topology.segments(host_sim.city.street_naming.links)
	if streets.is_empty(): return false
	var keys: Array[String] = []
	keys.assign(streets[0].links)
	return bool(service.assign(keys, text, topology.revision).ok)


func _open_ground(seed_value: int) -> Vector2i:
	var city := host_sim.city
	for i in City.WIDTH * City.HEIGHT:
		var index := (i * 7919 + seed_value * 131) % (City.WIDTH * City.HEIGHT)
		var x := index % City.WIDTH
		var y := index / City.WIDTH
		if x < 4 or y < 4 or x > City.WIDTH - 8 or y > City.HEIGHT - 4: continue
		var clear := true
		for dx in 4:
			if city.building_at(x + dx, y) != Buildings.NONE or city.is_water(x + dx, y) or not city.is_flat(x + dx, y) or city.zone_kind_at(x + dx, y) != Zones.NONE:
				clear = false
				break
		if clear: return Vector2i(x, y)
	return Vector2i(-1, -1)


## A running clock sends the date, treasury and the simulation's maps every
## day; only changes to what is built name an area for the headset to redraw,
## and only the rows around them.
func test_updates_name_only_the_area_that_was_built_on() -> void:
	if not _join(): return
	var city := host_sim.city
	city.day += 1
	city.funds += 25
	city.pollution.put(40, 40, (city.pollution.at(40, 40) + 17) % 256)
	city.traffic.put(41, 40, (city.traffic.at(41, 40) + 9) % 256)
	check(_send_and_wait(), "the day reaches the headset")
	var quiet: Dictionary = updates[-1]
	check(quiet.layers.has("pollution") and quiet.fields.has("day"), "the day's changes were sent")
	check(not (quiet.area as Rect2i).has_area(), "but nothing was built, so nothing is redrawn")
	var spot := _open_ground(3)
	check(spot.x >= 0, "open ground for a road")
	if spot.x < 0: return
	var builder := Builder.new(city, host_sim.stats, host_sim)
	check(bool(builder.apply(Tools.Kind.ROAD, spot, spot + Vector2i(3, 0)).get("ok", false)), "a road is built")
	check(_send_and_wait(), "the road reaches the headset")
	var area: Rect2i = updates[-1].area
	check(area.has_point(spot) and area.has_point(spot + Vector2i(3, 0)), "the road's cells are in the area %s" % area)
	check(area.size.y <= 8, "only the rows around the road, not the whole map: %s" % area)


func test_paused_clock_holds_the_city_until_the_headset_leaves() -> void:
	var pauses := []
	client.pause_changed.connect(func(value: bool) -> void: pauses.append(value))
	if not _join(): return
	check(not host_sim.is_processing(), "the city waits while the headset explores")
	check(link.city_paused())
	check(_pump(func() -> bool: return not pauses.is_empty()), "the headset hears the clock")
	check(client.paused, "and shows it as paused")
	client.report_explore_left("")
	check(_pump(func() -> bool: return host_sim.is_processing()), "leaving Explore releases the city")
	link.request_start(false)
	check(not host_sim.is_processing(), "starting again holds it again")
	check(_pump(func() -> bool: return starts.size() == 2))
	var built := Builder.new(host_sim.city, host_sim.stats, host_sim).apply(Tools.Kind.ROAD, _open_ground(3), _open_ground(3) + Vector2i(2, 0))
	check(bool(built.ok), "Build edits are still allowed while paused")
	check(_send_and_wait(), "and still sent")
	check_eq(_headset_encode(), _fresh_encode())
	link.live_clock = true
	check(host_sim.is_processing(), "switching to a running clock lets the city run")
	link.live_clock = false
	check(not host_sim.is_processing())
	client.leave()
	check(_pump(func() -> bool: return not link.has_headset()), "the host notices the headset left")
	check(host_sim.is_processing(), "a disconnected headset releases the city")
	check(holds.holds.is_empty())


func test_running_clock_never_holds() -> void:
	link.live_clock = true
	_start_host(true)
	check_eq(client.join("127.0.0.1", port, link.pairing_code), OK)
	check(_pump(func() -> bool: return not received.is_empty()))
	check(host_sim.is_processing(), "the city keeps running")
	check(holds.holds.is_empty())


func _headset_casino_ready() -> bool:
	host_sim.city.funds = 50000
	headset_sim.city.funds = 50000
	return true


func test_casino_play_is_forwarded_to_the_host() -> void:
	if not _join(): return
	_headset_casino_ready()
	headset_sim.casino_begin_visit(RESORT)
	check(headset_sim.casino_commit(RESORT, GAME, 100), "the headset takes the stake")
	check_eq(headset_sim.city.funds, 49900)
	check(_pump(func() -> bool: return host_sim.city.funds == 49900), "the host's treasury takes it too")
	headset_sim.casino_settle(RESORT, GAME, 100, 250)
	check(_pump(func() -> bool: return host_sim.city.funds == 50150), "the host pays the winnings")
	check_eq(host_sim.casino().ledger(RESORT).rounds, 1, "the host records the round")
	headset_sim.casino_end_visit()
	check(_send_and_wait())
	check_eq(headset_sim.city.funds, host_sim.city.funds, "the treasuries agree")
	check(refusals.is_empty())


func test_host_refuses_a_stake_its_treasury_cannot_cover() -> void:
	if not _join(): return
	_headset_casino_ready()
	host_sim.city.funds = 50
	headset_sim.casino_begin_visit(RESORT)
	check(headset_sim.casino_commit(RESORT, GAME, 500), "the headset's copy of the treasury allows it")
	check(_pump(func() -> bool: return not refusals.is_empty()), "the host refuses")
	check_eq(host_sim.city.funds, 50, "the host's treasury is untouched")
	check_eq(headset_sim.city.funds, 50000, "the headset gets its stake back")
	headset_sim.casino_settle(RESORT, GAME, 500, 5000)
	check(_pump(func() -> bool: return refusals.size() == 2), "a round on a refused stake is refused too")
	check_eq(host_sim.city.funds, 50, "and pays nothing")
	check_eq(host_sim.casino().ledger(RESORT).rounds, 0)


func test_disconnect_refunds_stakes_in_play() -> void:
	var left := []
	link.headset_left.connect(func(reason: String) -> void: left.append(reason))
	if not _join(): return
	_headset_casino_ready()
	headset_sim.casino_begin_visit(RESORT)
	headset_sim.casino_commit(RESORT, GAME, 300)
	check(_pump(func() -> bool: return host_sim.city.funds == 49700), "the stake reaches the host")
	client.leave()
	check(_pump(func() -> bool: return not left.is_empty()), "the host sees the headset go")
	check_eq(host_sim.city.funds, 50000, "the stake in play is returned")
	check(host_sim.is_processing(), "and the clock released")


func test_closing_the_city_returns_the_headset_to_its_lobby() -> void:
	if not _join(): return
	_headset_casino_ready()
	headset_sim.casino_commit(RESORT, GAME, 200)
	check(_pump(func() -> bool: return host_sim.city.funds == 49800))
	link.city_closing("The Build player closed the city.")
	check_eq(host_sim.city.funds, 50000, "stakes in play are refunded before the city goes")
	check(_pump(func() -> bool: return not reasons.is_empty()), "the headset is told")
	check(not reasons.is_empty() and String(reasons[0]).contains("closed the city"))
	check(link.is_hosting(), "hosting stays on for the next city")
	check(host_sim.is_processing())


func test_pose_reaches_the_build_map() -> void:
	var poses := []
	link.explorer_pose.connect(func(at: Vector3, heading: float, mode: int) -> void: poses.append([at, heading, mode]))
	if not _join(): return
	var marker := CompanionExplorerMarker.new()
	marker.link = link
	check(marker.minimap_marker().is_empty(), "no marker before a position arrives")
	client.send_pose(Vector3(40.5, 1.0, 22.25), PI / 2.0, 2)
	check(_pump(func() -> bool: return not poses.is_empty()), "the position arrives")
	if not poses.is_empty():
		check_eq(poses[0][0], Vector3(40.5, 1.0, 22.25))
		check_eq(poses[0][2], 2)
	var shown := marker.minimap_marker()
	check(not shown.is_empty() and shown.remote, "the Build minimap gets a headset marker")
	if not shown.is_empty():
		check_eq(shown.position, Vector2(40.5, 22.25))
		check_lt((shown.heading as Vector2).distance_to(Vector2(-1, 0)), 0.001, "facing follows the heading")
	client.report_explore_left("")
	check(_pump(func() -> bool: return not link.is_exploring()))
	check(marker.minimap_marker().is_empty(), "no marker once the headset leaves Explore")
	marker.free()


func test_concurrent_mission_writes_and_last_packet_on_leave() -> void:
	_start_host()
	link.mod_progress.commit("pack", 1, "1", {"counter": 1, "shared": 1})
	link.mod_progress.commit("reset_me", 1, "1", {"started": true})
	check_eq(client.join("127.0.0.1", port, link.pairing_code), OK)
	if not _pump(func() -> bool: return not received.is_empty()):
		check(false, "initial city arrives")
		return
	var remote := ExploreModProgress.new()
	check(bool(remote.restore(received[0].explore_mods).ok))
	link.mod_progress.commit("other", 1, "1", {"earned": true})
	link.mod_progress.commit("pack", 1, "1", {"host": true, "shared": 2})
	link.mod_progress.reset("reset_me")
	remote.commit("reset_me", 1, "1", {"done": true})
	remote.commit("pack", 1, "1", {"counter": 2, "shared": 3})
	client.send_mod_progress(remote.snapshot())
	check(_pump(func() -> bool: return link.mod_progress.get_state("pack", 1).data.counter == 2))
	check_eq(link.mod_progress.get_state("pack", 1).data, {"counter": 2, "shared": 2, "host": true}, "independent keys merge and the Build player's conflicting value wins")
	check_eq(link.mod_progress.get_state("other", 1).data, {"earned": true}, "another pack survives")
	check(link.mod_progress.get_state("reset_me", 1).data.is_empty(), "a Build reset stays reset")
	# Enough incompressible data to require more than the first ENet flight.
	var pages := {}
	for i in 8:
		var chunks: Array[String] = []
		for j in 160: chunks.append(("%d/%d" % [i, j]).sha256_text())
		pages["page%d" % i] = chunks
	for key: String in pages: remote.commit(key, 1, "1", {"chunks": pages[key]})
	client.send_mod_progress(remote.snapshot())
	client.leave()
	check(_pump(func() -> bool: return not link.has_headset()), "host saw the ordered goodbye")
	check(link.mod_progress.get_state("page7", 1).data.get("chunks", []) == pages.page7, "final fragmented update completes before leaving")


func test_largest_numeric_progress_fits_link_on_leave() -> void:
	if not _join(): return
	var progress := ExploreModProgress.new()
	var numbers: Array[int] = []
	numbers.resize(1024)
	numbers.fill(1)
	var pages := {"exact_integer": 9007199254740993}
	for i in 24: pages[str(i)] = numbers
	for i in 8: check(bool(progress.commit("pack%d" % i, 1, "1", pages).ok))
	var snapshot := progress.snapshot()
	check(var_to_bytes(snapshot).size() > 1024 * 1024)
	client.send_mod_progress(snapshot)
	client.leave()
	check(_pump(func() -> bool: return not link.has_headset()))
	check(link.mod_progress.snapshot() == snapshot, "every value survives graceful disconnect at a legal snapshot size")


func test_stop_hosting_accepts_the_headsets_final_mission_progress() -> void:
	if not _join(): return
	var progress := ExploreModProgress.new()
	progress.commit("delivery", 1, "1", {"delivered": true})
	client.send_mod_progress(progress.snapshot())
	client.host_stopping.connect(func() -> void:
		progress.commit("delivery", 1, "1", {"on_stop": true})
		client.send_mod_progress(progress.snapshot()))
	link.stop()
	check(_pump(func() -> bool: return not link.is_hosting() and not client.is_joined()), "both ends finish closing")
	check_eq(link.mod_progress.get_state("delivery", 1).data, {"delivered": true, "on_stop": true})


func test_city_replacement_rejects_progress_still_in_flight_while_stopping() -> void:
	if not _join(): return
	var progress := ExploreModProgress.new()
	progress.commit("old_city", 1, "1", {"done": true})
	client.send_mod_progress(progress.snapshot())
	link.stop()
	link.city_closing()
	host_sim.city = City.new()
	link.mod_progress.restore({})
	check(_pump(func() -> bool: return not link.is_hosting()))
	check(link.mod_progress.snapshot().is_empty(), "the replacement city never receives the old headset's writes")


func test_mission_progress_is_kept_on_the_host() -> void:
	if not _join(): return
	var progress := ExploreModProgress.new()
	check(progress.commit("desert_dispatch", 1, "2.0.1", {"deliveries": 3}).ok)
	client.send_mod_progress(progress.snapshot())
	check(_pump(func() -> bool: return not link.mod_progress.snapshot().is_empty()), "the host stores mission progress")
	check_eq(link.mod_progress.snapshot(), progress.snapshot(), "exactly as sent")


func test_beacon_lists_the_host() -> void:
	var lists := []
	client.hosts_changed.connect(func(found: Array) -> void: lists.append(found))
	link.beacon_enabled = true
	link.beacon_address = "127.0.0.1"
	link.beacon_port = port + 1
	client.beacon_port = port + 1
	client.start_discovery()
	_start_host()
	check(_pump(func() -> bool: return not lists.is_empty()), "the headset hears the beacon")
	if lists.is_empty(): return
	var found: Array = lists[-1]
	check_eq(found.size(), 1)
	if found.is_empty(): return
	check_eq(int(found[0].port), port)
	check_eq(found[0].city, host_sim.city.name)
	check_eq(found[0].version, CompanionLinkCodec.game_version())
	check_eq(found[0].address, "127.0.0.1")
	check_eq(found[0].name, link.device_name, "the device names itself")
	check(found[0].approval, "and says it takes requests")


func test_codec_refuses_strangers() -> void:
	check(CompanionLinkCodec.decode(PackedByteArray([7, 1, 2]), 1024).is_empty(), "unknown header")
	check(CompanionLinkCodec.decode(PackedByteArray(), 1024).is_empty(), "empty")
	var big := CompanionLinkCodec.encode(CompanionLinkCodec.Kind.DELTA, {"blob": PackedByteArray().duplicate()})
	check(not CompanionLinkCodec.decode(big, 1024).is_empty(), "a small message decodes")
	var packed := PackedByteArray()
	packed.resize(10000)
	var large := CompanionLinkCodec.encode(CompanionLinkCodec.Kind.CITY, {"document": packed})
	check_eq(large[0], 1, "large messages are compressed")
	check(CompanionLinkCodec.decode(large, 1024).is_empty(), "and refused above the size limit")
	check(not CompanionLinkCodec.decode(large, 20000).is_empty(), "and read within it")
	var a := CompanionLinkCodec.nonce()
	var b := CompanionLinkCodec.nonce()
	var proof := CompanionLinkCodec.proof("123456", a, b, "headset")
	check(CompanionLinkCodec.proof_matches(proof, CompanionLinkCodec.proof("123456", a, b, "headset")))
	check(not CompanionLinkCodec.proof_matches(proof, CompanionLinkCodec.proof("123457", a, b, "headset")), "another code proves nothing")
	check(not CompanionLinkCodec.proof_matches(proof, CompanionLinkCodec.proof("123456", b, a, "host")), "a host proof is not a headset proof")


func test_join_address_round_trips_and_refuses_strangers() -> void:
	var uri := CompanionLinkCodec.join_uri(PackedStringArray(["192.168.4.48", "10.0.0.5"]), 47240, "377003", "0.7", "Studio Mac")
	check_eq(uri, "scdd-vr://join?a=192.168.4.48,10.0.0.5&p=47240&c=377003&v=0.7&n=Studio%20Mac")
	var parsed := CompanionLinkCodec.parse_join_uri(uri)
	check(parsed.ok)
	check_eq(parsed.addresses, PackedStringArray(["192.168.4.48", "10.0.0.5"]))
	check_eq(parsed.port, 47240)
	check_eq(parsed.code, "377003")
	check_eq(parsed.version, "0.7")
	check_eq(parsed.name, "Studio Mac")
	for bad: String in ["https://example.org/join?a=1.2.3.4&p=1&c=123456&v=1",
			"scdd-vr://join?a=1.2.3.4&p=0&c=123456&v=1",
			"scdd-vr://join?a=1.2.3.4&p=70000&c=123456&v=1",
			"scdd-vr://join?a=1.2.3.4&p=47240&c=12345&v=1",
			"scdd-vr://join?a=1.2.3.4&p=47240&c=12345a&v=1",
			"scdd-vr://join?a=example.org&p=47240&c=123456&v=1",
			"scdd-vr://join?a=&p=47240&c=123456&v=1",
			"scdd-vr://join?a=1.2.3.4&p=47240&c=123456",
			"scdd-vr://join?a=1.2.3.4&a=5.6.7.8&p=47240&c=123456&v=1",
			"scdd-vr://join?a=1.2.3.4&p=047240&c=123456&v=1",
			"not a link"]:
		check(not CompanionLinkCodec.parse_join_uri(bad).ok, "refused: " + bad)
	# The address a host shows fits in a QR code.
	_start_host()
	var shown := link.join_uri(PackedStringArray(["192.168.4.48", "10.0.0.5", "172.16.0.9"]))
	check(CompanionLinkCodec.parse_join_uri(shown).ok)
	check_eq(CompanionLinkCodec.parse_join_uri(shown).code, link.pairing_code)
	check(not QrCodeEncoder.encode(shown).is_empty(), "the join address fits a QR code")


func test_join_any_tries_each_address() -> void:
	_start_host()
	# A documentation-only address nobody answers on, then this device.
	check_eq(client.join_any(PackedStringArray(["192.0.2.1", "127.0.0.1"]), port, link.pairing_code), OK)
	check(_pump(func() -> bool: return not received.is_empty(), 10000), "the second address answers")
	check(client.is_joined())
	check_eq(client.connected_address, "127.0.0.1", "the headset knows which address answered")
	check(reasons.is_empty(), "no failure is reported along the way")


func test_join_any_reports_when_no_address_answers() -> void:
	_start_host()
	check_eq(client.join_any(PackedStringArray(["192.0.2.1", "192.0.2.2"]), port, link.pairing_code), OK)
	check(_pump(func() -> bool: return not reasons.is_empty(), 10000))
	check(not reasons.is_empty() and String(reasons[0]).contains("could not be reached"))
	check_eq(client.join_any(PackedStringArray(), port, link.pairing_code), ERR_INVALID_PARAMETER)


## Ask to join without a code and wait until the host asks its player.
func _ask(asker: CompanionLinkClient, name: String) -> Array:
	var asked := []
	link.join_requested.connect(func(info: Dictionary) -> void: asked.append(info), CONNECT_ONE_SHOT)
	asker.device_name = name
	check_eq(asker.request_approval("127.0.0.1", port), OK)
	_pump(func() -> bool: return not asked.is_empty() and asker.is_waiting_for_approval())
	return asked


func test_approval_lets_a_headset_in_without_a_code() -> void:
	_start_host()
	var pending := []
	client.approval_pending.connect(func() -> void: pending.append(true))
	var asked := _ask(client, "Quest 2")
	check_eq(asked.size(), 1, "the Build player is asked")
	if asked.is_empty(): return
	check_eq(asked[0].name, "Quest 2", "with the headset's name")
	check_eq(asked[0].address, "127.0.0.1", "and address")
	check_eq(pending.size(), 1, "the headset knows it is waiting")
	check(received.is_empty(), "nothing is sent before the answer")
	check_eq(link.pending_request().name, "Quest 2")
	link.answer_join_request(true)
	check(_pump(func() -> bool: return not received.is_empty() and not starts.is_empty()), "allowed: the city arrives")
	check(client.is_joined())
	check(link.has_headset())
	check(link.pending_request().is_empty())
	check(not host_sim.is_processing(), "the clock rules are the same as for a code join")


func test_denied_request_is_told_why() -> void:
	_start_host()
	var denied := []
	client.approval_denied.connect(func(reason: String) -> void: denied.append(reason))
	var ended := []
	link.join_request_ended.connect(func() -> void: ended.append(true))
	_ask(client, "Quest Pro")
	link.answer_join_request(false)
	check(_pump(func() -> bool: return not denied.is_empty()), "the headset hears no")
	check(not denied.is_empty() and String(denied[0]).contains("did not allow"))
	check(reasons.is_empty(), "a denial is not a lost connection")
	check_eq(ended.size(), 1)
	check(not link.has_headset() and received.is_empty())


func test_unanswered_request_times_out() -> void:
	_start_host()
	link.approval_timeout_msec = 300
	var denied := []
	client.approval_denied.connect(func(reason: String) -> void: denied.append(reason))
	_ask(client, "Quest 2")
	check(_pump(func() -> bool: return not denied.is_empty()), "an unanswered request ends")
	check(not denied.is_empty() and String(denied[0]).contains("Nobody answered"))
	check(link.pending_request().is_empty())


func test_one_request_at_a_time() -> void:
	_start_host()
	_ask(client, "First")
	var second := CompanionLinkClient.new()
	var denied := []
	second.approval_denied.connect(func(reason: String) -> void: denied.append(reason))
	check_eq(second.request_approval("127.0.0.1", port), OK)
	var started := Time.get_ticks_msec()
	while denied.is_empty() and Time.get_ticks_msec() - started < 6000:
		link.poll()
		client.poll()
		second.poll()
		OS.delay_msec(1)
	check(not denied.is_empty() and String(denied[0]).contains("already asking"), "a second request waits its turn")
	check_eq(link.pending_request().name, "First", "the first request is still there")
	second.free()


func test_requests_can_be_switched_off_and_withdrawn() -> void:
	_start_host()
	link.accept_approval_requests = false
	var denied := []
	client.approval_denied.connect(func(reason: String) -> void: denied.append(reason))
	check_eq(client.request_approval("127.0.0.1", port), OK)
	check(_pump(func() -> bool: return not denied.is_empty()))
	check(not denied.is_empty() and String(denied[0]).contains("does not take requests"))
	link.accept_approval_requests = true
	var ended := []
	link.join_request_ended.connect(func() -> void: ended.append(true))
	_ask(client, "Quest 2")
	client.leave()
	check(_pump(func() -> bool: return not ended.is_empty()), "a headset that gives up withdraws its request")
	check(link.pending_request().is_empty())


func test_code_join_turns_away_a_waiting_request() -> void:
	_start_host()
	var asker := CompanionLinkClient.new()
	var denied := []
	asker.approval_denied.connect(func(reason: String) -> void: denied.append(reason))
	var asked := []
	link.join_requested.connect(func(info: Dictionary) -> void: asked.append(info))
	asker.request_approval("127.0.0.1", port)
	var started := Time.get_ticks_msec()
	while asked.is_empty() and Time.get_ticks_msec() - started < 6000:
		link.poll()
		asker.poll()
		OS.delay_msec(1)
	check_eq(client.join("127.0.0.1", port, link.pairing_code), OK)
	started = Time.get_ticks_msec()
	while (denied.is_empty() or received.is_empty()) and Time.get_ticks_msec() - started < 6000:
		link.poll()
		client.poll()
		asker.poll()
		OS.delay_msec(1)
	check(not received.is_empty(), "the headset with the code joins")
	check(not denied.is_empty() and String(denied[0]).contains("already exploring"), "the waiting one is told")
	asker.free()


func test_headset_names_itself() -> void:
	check(not CompanionLinkClient.headset_label().is_empty())
	check_eq(client.device_name, CompanionLinkClient.headset_label(), "the default name is the friendly one")

func test_the_real_network_is_listed_before_virtual_ones() -> void:
	check_eq(CompanionLinkHost.interface_rank("en0", "en0"), 0, "Mac Wi-Fi")
	check_eq(CompanionLinkHost.interface_rank("wlan0", "wlan0"), 0, "Android and Linux Wi-Fi")
	check_eq(CompanionLinkHost.interface_rank("wireless", "Wi-Fi"), 0, "Windows Wi-Fi")
	check_eq(CompanionLinkHost.interface_rank("wired", "Ethernet 2"), 0, "Windows Ethernet")
	check_eq(CompanionLinkHost.interface_rank("bridge100", "bridge100"), 2, "a virtual machine's bridge")
	check_eq(CompanionLinkHost.interface_rank("utun3", "utun3"), 2, "a VPN tunnel")
	check_eq(CompanionLinkHost.interface_rank("switch", "vEthernet (WSL)"), 2, "Windows virtual switch")
	check_eq(CompanionLinkHost.interface_rank("ap1", "ap1"), 1)
