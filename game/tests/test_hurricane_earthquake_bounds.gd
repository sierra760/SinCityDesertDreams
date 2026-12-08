# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A hurricane damages a band along the path of its eye and an earthquake
## damages the ground around its epicenter. Neither reaches the whole map.
extends "res://tests/test_case.gd"

var _contexts: Array[SimContext] = []


func after_each() -> void:
	for ctx: SimContext in _contexts:
		ctx.systems.clear()
	_contexts.clear()


func _make(c: City, seed_value: int) -> Dictionary:
	var ctx := make_context(c, seed_value)
	_contexts.append(ctx)
	ctx.clock.day = c.day
	ctx.stats.disasters_enabled = false
	var sys := DisasterSystem.new()
	ctx.systems = {&"disasters": sys}
	sys.setup(ctx)
	return {"sys": sys, "ctx": ctx}


func _advance(h: Dictionary, days: int) -> void:
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	for i in days:
		ctx.events.clear()
		sys.daily(ctx)
		ctx.clock.advance()
		ctx.city.day = ctx.clock.day


## A river down the middle of the map with houses on a rise to its west, where
## the surge cannot climb: whatever falls there fell to the wind.
func _river_city() -> City:
	var c := flat_city()
	for y in City.HEIGHT:
		for x in range(63, 65):
			c.terrain.put(x, y, Terrain.make(Terrain.FLAT, Terrain.SURFACE))
			c.set_heights(x, y, 2, 4)
	for y in range(4, 124):
		for x in range(4, 56):
			c.set_heights(x, y, 5, 0)
			c.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	return c


func _houses_everywhere() -> City:
	var c := flat_city()
	for y in City.HEIGHT:
		for x in City.WIDTH:
			c.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	return c


func _eye(sys: DisasterSystem) -> Vector2i:
	for e: Dictionary in sys.entities():
		if e["kind"] == &"hurricane":
			return e["pos"]
	return Vector2i(-1, -1)


func _rubble(c: City) -> Dictionary:
	var out := {}
	for y in City.HEIGHT:
		for x in City.WIDTH:
			if Buildings.is_rubble(c.building_at(x, y)):
				out[Vector2i(x, y)] = true
	return out


func _to_stretch(p: Vector2i, from: Vector2i, to: Vector2i) -> float:
	var a := Vector2(from)
	var b := Vector2(to)
	var along := b - a
	if along.length_squared() == 0.0:
		return Vector2(p).distance_to(a)
	var t := clampf((Vector2(p) - a).dot(along) / along.length_squared(), 0.0, 1.0)
	return Vector2(p).distance_to(a + along * t)


func _to_track(p: Vector2i, track: Array[Vector2i]) -> float:
	var best := INF
	for i in range(1, track.size()):
		best = minf(best, _to_stretch(p, track[i - 1], track[i]))
	return best


## Runs one storm over the river city and returns the eye's position at the
## start and after each day it was still on the map.
func _run_storm(h: Dictionary, daily: Callable = Callable()) -> Array[Vector2i]:
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	var track: Array[Vector2i] = []
	check(sys.request(ctx, &"hurricane", Vector2i(62, 64)))
	if _eye(sys).x < 0:
		return track
	track.append(_eye(sys))
	for day in DisasterParams.HURRICANE_DAYS:
		var saved: Dictionary = sys.save()
		var from := track.back() as Vector2i
		_advance(h, 1)
		var to := _eye(sys)
		if to.x < 0:
			# The eye is gone: it went to the end of its track.
			for e: Dictionary in saved["entities"]:
				if String(e["kind"]) == "hurricane":
					to = Vector2i(int(e["tx"]), int(e["ty"]))
		if daily.is_valid():
			daily.call(from, to)
		track.append(to)
		if _eye(sys).x < 0:
			break
	return track


func test_hurricane_has_an_eye_that_crosses_the_map_and_leaves() -> void:
	var c := _river_city()
	var h := _make(c, 71)
	var sys: DisasterSystem = h["sys"]
	var track := _run_storm(h)
	check_gt(track.size(), 2, "the storm has an eye that moves")
	if track.size() < 3:
		return
	for i in range(1, track.size()):
		check_ne(track[i], track[i - 1], "the eye moves every day")
		check_lt(maxi(absi(track[i].x - track[i - 1].x), absi(track[i].y - track[i - 1].y)), 12,
			"the eye moves at a pace the view can follow")
	var first: Vector2i = track.front()
	var last: Vector2i = track.back()
	check(first.x == 0 or first.y == 0 or first.x == City.WIDTH - 1 or first.y == City.HEIGHT - 1,
		"the storm comes in from the edge of the map")
	check(last.x == 0 or last.y == 0 or last.x == City.WIDTH - 1 or last.y == City.HEIGHT - 1,
		"the storm leaves over the far edge")
	check_lt(_to_track(Vector2i(62, 64), track), 1.5, "the eye passes over its landfall")
	check_eq(_eye(sys).x, -1, "the eye is gone when the storm is over")
	_advance(h, 80)
	check(not sys.is_emergency(), "the storm ends")
	check_eq(c.flood_overlay.size(), 0, "the water goes down")


func test_hurricane_track_is_long_from_any_landfall() -> void:
	var h := _make(flat_city(), 1)
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	var far := City.WIDTH - 1
	# Every corner, tiles beside and near the corners, the edges and the middle.
	var landfalls: Array[Vector2i] = [Vector2i(0, 0), Vector2i(far, 0), Vector2i(0, far), Vector2i(far, far),
		Vector2i(125, 0), Vector2i(120, 5), Vector2i(2, 125), Vector2i(5, 7), Vector2i(122, 120), Vector2i(1, 1),
		Vector2i(0, 10), Vector2i(117, far), Vector2i(far, 20), Vector2i(64, 0), Vector2i(0, 64), Vector2i(62, 64),
		Vector2i(30, 90), Vector2i(100, 40)]
	check_ge(DisasterParams.HURRICANE_MIN_TRACK, 96, "the shortest track allowed is most of the way across the map")
	var map := Rect2i(0, 0, City.WIDTH, City.HEIGHT)
	for landfall in landfalls:
		var shortest := City.WIDTH * 2
		var shortest_track: Array[Vector2i] = []
		var off_map := 0
		var missed := 0
		var leans := {}
		for seed_value in 80:
			ctx.rng = SimRng.new(seed_value)
			var track := sys._hurricane_track(ctx, landfall)
			var length := maxi(absi(track[1].x - track[0].x), absi(track[1].y - track[0].y))
			if length < shortest:
				shortest = length
				shortest_track = track
			if not map.has_point(track[0]) or not map.has_point(track[1]):
				off_map += 1
			if _to_track(landfall, track) > 1.5:
				missed += 1
			leans[track[1] - track[0]] = true
		check_ge(shortest, DisasterParams.HURRICANE_MIN_TRACK,
			"landfall %s: the shortest of 80 tracks, %s, is %d tiles long" % [landfall, shortest_track, shortest])
		check_eq(off_map, 0, "landfall %s: every track starts and ends on the map" % landfall)
		check_eq(missed, 0, "landfall %s: every track passes over the landfall" % landfall)
		check_gt(leans.size(), 3, "landfall %s: storms still take different courses" % landfall)


## A bay in the map's corner: the storm comes ashore two tiles from two edges.
func test_hurricane_in_a_corner_bay_still_crosses_the_map() -> void:
	for seed_value in 24:
		var c := flat_city()
		for y in range(0, 2):
			for x in range(City.WIDTH - 2, City.WIDTH):
				c.terrain.put(x, y, Terrain.make(Terrain.FLAT, Terrain.SURFACE))
				c.set_heights(x, y, 2, 4)
		var h := _make(c, seed_value)
		var sys: DisasterSystem = h["sys"]
		check(sys.request(h["ctx"], &"hurricane", Vector2i(City.WIDTH - 2, 2)))
		var start := _eye(sys)
		var days_moved := 0
		var at := start
		for day in DisasterParams.HURRICANE_DAYS - 1:
			_advance(h, 1)
			if _eye(sys).x < 0:
				break
			if _eye(sys) != at:
				days_moved += 1
			at = _eye(sys)
		check_ge(maxi(absi(at.x - start.x), absi(at.y - start.y)), DisasterParams.HURRICANE_MIN_TRACK * 9 / 10,
			"seed %d: the eye goes most of the way across before its last day: %s to %s" % [seed_value, start, at])
		check_ge(days_moved, DisasterParams.HURRICANE_DAYS - 2, "seed %d: the eye moves every day" % seed_value)


func test_hurricane_wind_falls_only_near_the_eye_each_day() -> void:
	var c := _river_city()
	var h := _make(c, 71)
	var reach := 0.0
	var seen := {}
	var strays: Array[int] = [0]
	var track := _run_storm(h, func(from: Vector2i, to: Vector2i) -> void:
		var now := _rubble(c)
		for tile: Vector2i in now:
			if not seen.has(tile) and _to_stretch(tile, from, to) > 8.0:
				strays[0] += 1
		seen.merge(now))
	check_gt(track.size(), 2, "the storm has an eye that moves")
	if track.size() < 3:
		return
	check_eq(strays[0], 0, "each day's damage lies around that day's stretch of the path")
	var near := 0
	var near_fallen := 0
	var far := 0
	var far_fallen := 0
	for y in range(4, 124):
		for x in range(4, 56):
			var away := _to_track(Vector2i(x, y), track)
			reach = maxf(reach, away)
			var fallen := seen.has(Vector2i(x, y))
			if away <= 6.0:
				near += 1
				near_fallen += int(fallen)
			elif away > 8.0:
				far += 1
				far_fallen += int(fallen)
	check_gt(far, 3000, "most of the houses stand away from the path")
	check_eq(far_fallen, 0, "houses away from the path are untouched")
	check_gt(near_fallen * 4, near, "the band along the path is badly damaged")
	check_lt(near_fallen, near, "some houses survive even in the band")
	check_gt(reach, 40.0, "the map is much wider than the band")


func test_hurricane_is_worst_along_the_middle_of_its_track() -> void:
	var c := _river_city()
	var h := _make(c, 71)
	var track := _run_storm(h)
	check_gt(track.size(), 2, "the storm has an eye that moves")
	if track.size() < 3:
		return
	var total: Array[int] = [0, 0, 0]
	var fallen: Array[int] = [0, 0, 0]
	for y in range(4, 124):
		for x in range(4, 56):
			var away := _to_track(Vector2i(x, y), track)
			if away > 6.0:
				continue
			var ring := 0 if away <= 1.5 else (1 if away <= 3.5 else 2)
			total[ring] += 1
			fallen[ring] += int(Buildings.is_rubble(c.building_at(x, y)))
	check_gt(fallen[0] * 2, total[0], "most of what stood on the path itself is gone")
	check_gt(fallen[0] * total[1], fallen[1] * total[0], "the middle is hit harder than its shoulders")
	check_gt(fallen[1] * total[2], fallen[2] * total[1], "the shoulders are hit harder than the edges")
	check_gt(fallen[2], 0, "the edges of the band are still damaged")


func test_hurricane_breaks_roads_in_one_stretch() -> void:
	var c := flat_city()
	for y in City.HEIGHT:
		for x in range(63, 65):
			c.terrain.put(x, y, Terrain.make(Terrain.FLAT, Terrain.SURFACE))
			c.set_heights(x, y, 2, 4)
	for y in range(4, 124):
		c.set_heights(30, y, 5, 0)
		c.building.put(30, y, Buildings.ROAD_FIRST)
	var h := _make(c, 71)
	var track := _run_storm(h)
	check_gt(track.size(), 2, "the storm has an eye that moves")
	if track.size() < 3:
		return
	var lowest := City.HEIGHT
	var highest := -1
	var broken := 0
	for y in range(4, 124):
		if not Buildings.is_road_like(c.building_at(30, y)):
			broken += 1
			lowest = mini(lowest, y)
			highest = maxi(highest, y)
	check_gt(broken, 3, "the road is cut where the storm crosses it")
	check_lt(highest - lowest, 20, "the breaks lie together inside the band")


func test_hurricane_surge_floods_only_the_coast_the_eye_passes() -> void:
	var c := _river_city()
	var h := _make(c, 71)
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	check(sys.request(ctx, &"hurricane", Vector2i(62, 64)))
	_advance(h, 12)
	check_gt(c.flood_overlay.size(), 0, "storm surge floods the shore")
	var stray := 0
	for tile: Vector2i in c.flood_overlay:
		if tile.y < 30 or tile.y > 98:
			stray += 1
	check_eq(stray, 0, "shores far from the eye stay dry")


func test_saved_hurricane_reloads_to_the_same_remaining_storm() -> void:
	var c := _river_city()
	var sim := make_simulation(c, 71)
	sim.stats.disasters_enabled = false
	var sys := sim.get_system(&"disasters") as DisasterSystem
	check(sim.request_disaster(&"hurricane", Vector2i(62, 64)))
	sim.advance_days(6)
	check_gt(_eye(sys).x, -1, "the storm is saved with its eye on the map")
	var path := "user://test_mid_hurricane.sc2d"
	check_eq(SaveFormat.save(path, c, sim.snapshot()), OK)
	var loaded := SaveFormat.load(path)
	check(loaded.ok, "a city can be saved in the middle of a hurricane")
	if loaded.ok:
		var restored := make_simulation(loaded.city, 3)
		check_eq(restored.restore(loaded.snapshot), OK)
		var sys2 := restored.get_system(&"disasters") as DisasterSystem
		check_eq(_eye(sys2), _eye(sys), "the eye is where it was")
		for day in 60:
			sim.advance_days(1)
			restored.advance_days(1)
			if day == 4:
				check_eq(_eye(sys2), _eye(sys), "the eye keeps to the same path")
		check(c.building.data == restored.city.building.data, "the same things are destroyed")
		check_eq(restored.city.flood_overlay, c.flood_overlay, "the same ground floods")
		check_eq(sys2.save(), sys.save(), "both storms end in the same state")
		check(not sys2.is_emergency(), "the reloaded storm ends")
		restored.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	sim.free()


## Storms saved by earlier versions: one kind carries an eye heading for the
## middle of the city, the other has no eye at all.
func test_hurricanes_from_older_saves_continue_and_end() -> void:
	var c := _river_city()
	var h := _make(c, 71)
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	check(sys.request(ctx, &"hurricane", Vector2i(62, 64)))
	var saved := sys.save()
	saved.erase("losses")
	var with_eye: Dictionary = saved.duplicate(true)
	with_eye["entities"] = [{"kind": "hurricane", "x": 59.0, "y": 64.0, "frame": 3.0,
		"heading": 6.0, "tx": 30.0, "ty": 64.0}]
	sys.load(JSON.parse_string(JSON.stringify(with_eye)))
	check_eq(_eye(sys), Vector2i(59, 64), "an older storm keeps its eye")
	_advance(h, 5)
	check_gt(_eye(sys).x, -1, "the eye is still traveling")
	check_lt(_eye(sys).x, 59, "the eye heads for the place it was saved with")
	_advance(h, 100)
	check(not sys.is_emergency(), "the older storm ends")
	check_eq(_eye(sys).x, -1, "its eye is gone")
	check_gt(_rubble(c).size(), 0, "it did its damage on the way")

	var c2 := _river_city()
	var h2 := _make(c2, 71)
	var sys2: DisasterSystem = h2["sys"]
	var without_eye: Dictionary = saved.duplicate(true)
	without_eye["entities"] = []
	sys2.load(JSON.parse_string(JSON.stringify(without_eye)))
	check(sys2.is_emergency(), "a storm saved without an eye is still running")
	_advance(h2, 10)
	check_eq(_eye(sys2).x, -1, "it gains no eye")
	check_gt(c2.flood_overlay.size(), 0, "its surge carries on")
	check_eq(_rubble(c2).size(), 0, "it has no wind left for the houses on the rise")
	_advance(h2, 100)
	check(not sys2.is_emergency(), "it ends")


## One earthquake of each severity at `center` over a map full of houses.
## Returns, per severity, the tiles damaged (rubble or burning) after the shake.
func _shake(center: Vector2i) -> Dictionary:
	var out := {}
	for seed_value in range(1, 60):
		var c := _houses_everywhere()
		var h := _make(c, seed_value)
		var sys: DisasterSystem = h["sys"]
		var ctx: SimContext = h["ctx"]
		if not sys.request(ctx, &"earthquake", center):
			continue
		var severity := sys.earthquake_severity()
		if out.has(severity):
			continue
		_advance(h, 1)
		var hit := _rubble(c)
		for tile: Vector2i in sys.fires():
			hit[tile] = true
		out[severity] = hit
		if out.size() == 3:
			break
	return out


func _share_hit(hit: Dictionary, center: Vector2i, inner: float, outer: float) -> float:
	var tiles := 0
	var struck := 0
	for y in City.HEIGHT:
		for x in City.WIDTH:
			var away := Vector2(x, y).distance_to(Vector2(center))
			if away < inner or away >= outer:
				continue
			tiles += 1
			struck += int(hit.has(Vector2i(x, y)))
	return float(struck) / maxf(1.0, float(tiles))


func test_earthquake_damage_falls_off_with_distance() -> void:
	var center := Vector2i(64, 64)
	var quakes := _shake(center)
	check_eq(quakes.size(), 3, "every severity was tried")
	for severity: int in quakes:
		var hit: Dictionary = quakes[severity]
		var core := _share_hit(hit, center, 0.0, 6.0)
		var middle := _share_hit(hit, center, 6.0, 14.0)
		var rim := _share_hit(hit, center, 14.0, 22.0)
		check_gt(core, 0.15, "severity %d wrecks the ground at its epicenter" % severity)
		check_gt(core, middle * 1.4, "severity %d is worst at its epicenter" % severity)
		check_gt(middle, rim * 1.4, "severity %d fades with distance" % severity)


func test_earthquake_reach_and_strength_grow_with_severity() -> void:
	var center := Vector2i(64, 64)
	var quakes := _shake(center)
	check_eq(quakes.size(), 3, "every severity was tried")
	if quakes.size() < 3:
		return
	var totals: Array[int] = []
	var farthest: Array[float] = []
	for severity in [1, 2, 3]:
		var hit: Dictionary = quakes[severity]
		totals.append(hit.size())
		var reach := 0.0
		for tile: Vector2i in hit:
			reach = maxf(reach, Vector2(tile).distance_to(Vector2(center)))
		farthest.append(reach)
		check_lt(reach, DisasterParams.EARTHQUAKE_RADII[severity - 1] + 2.0,
			"severity %d stays inside its radius" % severity)
	check_gt(totals[1], totals[0], "a moderate quake does more than a mild one")
	check_gt(totals[2], totals[1], "a severe quake does more than a moderate one")
	check_gt(farthest[2], farthest[0], "a severe quake reaches farther than a mild one")
	check_lt(float(totals[2]), 0.08 * City.WIDTH * City.HEIGHT, "even the worst quake leaves most of a full map standing")


func test_far_side_of_the_map_is_spared_except_lightly_by_the_worst_quake() -> void:
	var center := Vector2i(24, 24)
	var quakes := _shake(center)
	check_eq(quakes.size(), 3, "every severity was tried")
	if quakes.size() < 3:
		return
	for severity in [1, 2]:
		check_eq(_share_hit(quakes[severity], center, 36.0, 400.0), 0.0,
			"severity %d leaves the far side of the map untouched" % severity)
	var far := _share_hit(quakes[3], center, 36.0, 400.0)
	check_lt(far, 0.01, "the worst quake only brushes the far side")
	check_eq(_share_hit(quakes[3], center, 60.0, 400.0), 0.0, "and nothing at all beyond its radius")
	check_gt(_share_hit(quakes[3], center, 0.0, 10.0), 0.2, "while its epicenter is hit hard")


func test_unplaced_earthquake_centers_near_the_city() -> void:
	var near := 0
	var beside := 0
	for seed_value in range(1, 25):
		var c := flat_city()
		for y in range(100, 112):
			for x in range(100, 112):
				c.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
		var h := _make(c, seed_value)
		var sys: DisasterSystem = h["sys"]
		var ctx: SimContext = h["ctx"]
		check(sys.request(ctx, &"earthquake"))
		var at := Vector2i(int(sys.active()["x"]), int(sys.active()["y"]))
		check(c.in_bounds(at.x, at.y), "the epicenter is on the map")
		var away := maxi(maxi(100 - at.x, at.x - 111), maxi(100 - at.y, at.y - 111))
		near += int(away <= 16)
		beside += int(away > 0)
	check_eq(near, 24, "the fault always lies near the town")
	check_gt(beside, 0, "but not always beneath it")
