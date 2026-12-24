# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## When an emergency ends the city knows what it lost and where, tells the
## player once, and lets them step through the damaged places.
extends "res://tests/exploration/async_test_case.gd"

const MAIN := preload("res://scenes/main.tscn")
const HostFixture := preload("res://tests/helpers/host_fixture.gd")
const PREFERENCES := "user://test_disaster_damage_report.cfg"
const SAVE := "user://test_disaster_damage_report.sc2d"

var host: GameHost
var _contexts: Array[SimContext] = []


func after_each() -> void:
	for ctx: SimContext in _contexts:
		ctx.systems.clear()
	_contexts.clear()
	if is_instance_valid(host):
		host.sim._ctx.systems.clear()
		host.sim.systems.clear()
		host.free()
		host = null
	for path: String in [PREFERENCES, SAVE]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	await process_frame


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


func _finish(h: Dictionary) -> void:
	var sys: DisasterSystem = h["sys"]
	for day in 600:
		if not sys.is_emergency():
			return
		_advance(h, 1)
	check(false, "the emergency ends")


## Houses, a firehouse, a road, a railroad, a power line and a grove together.
func _mixed_city() -> City:
	var c := flat_city()
	for y in range(40, 60):
		for x in range(40, 60):
			c.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	c.stamp_building(34, 46, Buildings.FIRE_STATION)
	for x in range(30, 70):
		c.building.put(x, 38, Buildings.ROAD_FIRST)
		c.building.put(x, 61, Buildings.RAIL_FIRST)
		c.building.put(x, 36, Buildings.POWER_LINE_FIRST)
	for y in range(63, 69):
		for x in range(40, 60):
			c.building.put(x, y, Buildings.TREES_1 + 2)
	return c


## What stands in the city, counted the way a damage report counts it.
func _standing(c: City) -> Dictionary:
	var out := {"buildings": 0, "roads": 0, "rail": 0, "lines": 0, "farms": 0, "trees": 0}
	for y in City.HEIGHT:
		for x in City.WIDTH:
			var id := c.building_at(x, y)
			if id == Buildings.NONE or Buildings.is_rubble(id):
				continue
			if Buildings.category(id) == Buildings.Category.TREE:
				out["trees"] += 1
			elif Buildings.category(id) == Buildings.Category.POWER_LINE:
				out["lines"] += 1
			elif Buildings.is_road_like(id):
				out["roads"] += 1
			elif Buildings.is_rail_like(id):
				out["rail"] += 1
			elif Buildings.is_agricultural(id):
				out["farms"] += 1
			elif not Buildings.is_multi_tile(id) or c.anchor_of(x, y) == Vector2i(x, y):
				out["buildings"] += 1
	return out


func _check_report_matches(report: Dictionary, before: Dictionary, after: Dictionary, what: String) -> void:
	for count: String in before:
		check_eq(int(report.get(count, -1)), int(before[count]) - int(after[count]), "%s: %s lost" % [what, count])


func test_report_counts_what_an_earthquake_destroyed() -> void:
	var c := _mixed_city()
	var before := _standing(c)
	var h := _make(c, 5)
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	check(sys.request(ctx, &"earthquake", Vector2i(50, 48)))
	check(sys.damage_report().is_empty(), "nothing is reported while the ground shakes")
	_advance(h, 2)
	check(sys.is_emergency(), "the emergency is still running")
	check_gt(_standing(c)["buildings"], 0)
	check(sys.damage_report().is_empty(), "nothing is reported until the emergency is over")
	check_eq(sys.damage_sites_left(), 0)
	check_eq(sys.next_damage_site(), Vector2i(-1, -1), "there is nowhere to jump to yet")
	_finish(h)
	var report := sys.damage_report()
	check(not report.is_empty(), "the finished emergency leaves a report")
	if report.is_empty():
		return
	check_eq(report["kind"], &"earthquake")
	check(not bool(report["told"]), "the player has not been told yet")
	var after := _standing(c)
	_check_report_matches(report, before, after, "earthquake")
	check_gt(int(report["buildings"]), 10, "houses fell")
	check_gt(int(report["roads"]) + int(report["rail"]) + int(report["lines"]), 0, "so did some of the networks")
	check_gt(int(report["sites"]), 0)
	check_eq(int(report["left"]), int(report["sites"]), "no place has been shown yet")


func test_report_counts_burned_trees_and_whole_buildings_once() -> void:
	var c := flat_city()
	for y in range(20, 26):
		for x in range(20, 30):
			c.building.put(x, y, Buildings.TREES_1 + 2)
	c.stamp_building(80, 80, Buildings.FIRE_STATION)
	var station := c.footprint_tiles(80, 80)
	check_gt(station.size(), 1, "the firehouse covers several tiles")
	var before := _standing(c)
	var h := _make(c, 7)
	var sys: DisasterSystem = h["sys"]
	var fires := {"22,22": 12}
	for tile: Vector2i in station:
		fires["%d,%d" % [tile.x, tile.y]] = 12
	sys.load({"fires": fires})
	check(sys.is_emergency(), "a saved fire is an emergency")
	_finish(h)
	var report := sys.damage_report()
	check(not report.is_empty(), "a fire carried over from a save still leaves a report")
	if report.is_empty():
		return
	check_eq(report["kind"], &"fire")
	_check_report_matches(report, before, _standing(c), "fire")
	check_gt(int(report["trees"]), 0, "trees burned")
	check_eq(int(report["buildings"]), 1, "a building of several tiles is one building")
	check_eq(int(report["sites"]), 2, "the grove and the firehouse are two places")


## Two blocks of houses far apart, burned down. With `river`, a channel runs
## down the middle of the map, far from both.
func _two_burned_blocks(river := false) -> Dictionary:
	var c := flat_city()
	if river:
		for y in City.HEIGHT:
			c.terrain.put(64, y, Terrain.make(Terrain.FLAT, Terrain.SURFACE))
			c.set_heights(64, y, 2, 4)
	var fires := {}
	for y in range(20, 23):
		for x in range(20, 23):
			c.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
			fires["%d,%d" % [x, y]] = 12
	for y in range(90, 93):
		for x in range(100, 103):
			c.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
			fires["%d,%d" % [x, y]] = 12
	var h := _make(c, 7)
	(h["sys"] as DisasterSystem).load({"fires": fires})
	_finish(h)
	return h


func test_adjacent_damage_is_one_site_and_sites_are_stepped_in_turn() -> void:
	var h := _two_burned_blocks()
	var sys: DisasterSystem = h["sys"]
	var report := sys.damage_report()
	check_eq(int(report.get("sites", 0)), 2, "two blocks far apart are two places")
	check_eq(int(report.get("buildings", 0)), 18)
	check_eq(sys.damage_sites_left(), 2)
	var seen: Array[Vector2i] = [sys.next_damage_site(), sys.next_damage_site()]
	seen.sort()
	check(Rect2i(20, 20, 3, 3).has_point(seen[0]), "one stop is the middle of the first block: %s" % seen[0])
	check(Rect2i(100, 90, 3, 3).has_point(seen[1]), "the other is the middle of the second block: %s" % seen[1])
	check_eq(sys.damage_sites_left(), 0, "the list is exhausted")
	check_eq(sys.next_damage_site(), Vector2i(-1, -1), "there is nothing more to show")
	check_eq(int(sys.damage_report()["buildings"]), 18, "the counts stay until the next disaster")


func test_report_is_saved_with_the_city_and_old_saves_load_without_one() -> void:
	var h := _two_burned_blocks()
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	sys.mark_damage_report_told()
	var first := sys.next_damage_site()
	check_eq(SaveFormat.save(SAVE, ctx.city, {"systems": {"disasters": sys.save()}}), OK)
	var loaded := SaveFormat.load(SAVE)
	check(loaded.ok, "a city with a damage report saves and loads")
	if loaded.ok:
		var other := _make(loaded.city, 3)
		var sys2: DisasterSystem = other["sys"]
		sys2.load(loaded.snapshot.systems.disasters)
		check_eq(sys2.damage_report(), sys.damage_report(), "the report comes back as it was")
		check_eq(sys2.damage_sites_left(), 1, "with its place in the list")
		check_ne(sys2.next_damage_site(), first, "and carries on with the next place")
		check_eq(sys2.save(), (func() -> Dictionary:
			sys.next_damage_site()
			return sys.save()).call(), "both copies stay in step")
	var old := sys.save()
	old.erase("losses")
	var sys3: DisasterSystem = _make(flat_city(), 3)["sys"]
	sys3.load(JSON.parse_string(JSON.stringify(old)))
	check(sys3.damage_report().is_empty(), "a save from before damage reports has none")
	check_eq(sys3.damage_sites_left(), 0)
	for broken: Variant in [[], "x", {"sites": 4}, {"kind": 7, "sites": [[1, 2, 3, 4, 5]]},
			{"kind": "fire", "open": "no", "sites": [[1, 2], "x", [[], {}, 1, 2, 3]], "next": [9], "buildings": "many"}]:
		var odd := old.duplicate(true)
		odd["losses"] = broken
		sys3.load(odd)
		check(sys3.damage_report().get("buildings", 0) == 0, "a damaged record loses nothing it cannot read: %s" % str(broken))
		var at := sys3.next_damage_site()
		check(at == Vector2i(-1, -1) or Rect2i(0, 0, City.WIDTH, City.HEIGHT).has_point(at), "and never points off the map: %s" % str(broken))
	sys3.load(old)
	check(not sys3.save().has("losses"), "a city with no report saves no report field")


func test_dismissing_clears_the_list_and_the_next_disaster_keeps_unseen_places() -> void:
	var h := _two_burned_blocks()
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	var kept := sys.save()
	sys.dismiss_damage_report()
	check(sys.damage_report().is_empty(), "a dismissed report is gone")
	check_eq(sys.damage_sites_left(), 0)
	sys.load(kept)
	check_eq(sys.damage_sites_left(), 2)
	sys.mark_damage_report_told()
	for y in range(60, 64):
		for x in range(60, 64):
			ctx.city.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	check(sys.request(ctx, &"fire", Vector2i(61, 61)))
	check(sys.damage_report().is_empty(), "nothing is reported while the new emergency runs")
	check_eq(sys.damage_sites_left(), 0)
	_finish(h)
	var report := sys.damage_report()
	check_eq(int(report.get("sites", 0)), 1, "the new emergency damaged one place")
	check_lt(int(report.get("buildings", 99)), 17, "only the new losses are counted")
	check_gt(int(report.get("buildings", 0)), 0)
	check(not bool(report.get("told", true)), "the new losses have not been announced")
	check_eq(int(report.get("earlier", 0)), 2, "the two places never shown are still on the list")
	check_eq(sys.damage_sites_left(), 3)
	check(Rect2i(60, 60, 4, 4).has_point(sys.next_damage_site()), "the list leads to the new damage first")
	var seen: Array[Vector2i] = [sys.next_damage_site(), sys.next_damage_site()]
	seen.sort()
	check(Rect2i(20, 20, 3, 3).has_point(seen[0]), "then to the first block burned earlier: %s" % seen[0])
	check(Rect2i(100, 90, 3, 3).has_point(seen[1]), "and to the second: %s" % seen[1])
	check_eq(sys.damage_sites_left(), 0, "the list is exhausted")
	check_eq(sys.next_damage_site(), Vector2i(-1, -1))


func test_places_already_shown_are_not_kept_for_the_next_report() -> void:
	var h := _two_burned_blocks()
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	sys.mark_damage_report_told()
	var shown := sys.next_damage_site()
	ctx.city.stamp_building(61, 61, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	check(sys.request(ctx, &"fire", Vector2i(61, 61)))
	_finish(h)
	var report := sys.damage_report()
	check_eq(int(report.get("sites", 0)), 1)
	check_eq(int(report.get("earlier", 0)), 1, "only the block not yet shown is kept")
	check_eq(sys.damage_sites_left(), 2)
	check_eq(sys.next_damage_site(), Vector2i(61, 61))
	var other := sys.next_damage_site()
	check(Rect2i(20, 20, 3, 3).has_point(other) or Rect2i(100, 90, 3, 3).has_point(other), "the kept place is one of the blocks: %s" % other)
	check(_far(other, shown), "and not the one already shown: %s" % other)
	check_eq(sys.damage_sites_left(), 0)


func test_a_report_never_announced_is_told_together_with_the_next_emergency() -> void:
	var h := _two_burned_blocks()
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	var lost := int(sys.damage_report()["buildings"])
	check(not bool(sys.damage_report()["told"]))
	for y in range(60, 62):
		for x in range(60, 62):
			ctx.city.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	check(sys.request(ctx, &"fire", Vector2i(60, 60)))
	check(sys.damage_report().is_empty(), "the report waits for the new fire")
	_finish(h)
	var report := sys.damage_report()
	check_gt(int(report.get("buildings", 0)), lost, "the losses of both emergencies are counted together")
	check_eq(int(report.get("sites", 0)), 3, "in all three places")
	check_eq(int(report.get("earlier", -1)), 0)
	check(not bool(report.get("told", true)), "and are still to be announced")
	check_eq(sys.damage_sites_left(), 3)


## Burn one new house at `at` and wait for the fire to end. True if it fell.
func _burn_house(h: Dictionary, at: Vector2i) -> bool:
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	ctx.city.stamp_building(at.x, at.y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	check(sys.request(ctx, &"fire", at))
	_finish(h)
	return ctx.city.building_at(at.x, at.y) != Buildings.RES_1X1_FIRST


func test_places_seen_before_the_report_was_announced_are_not_shown_again() -> void:
	var h := _two_burned_blocks()
	var sys: DisasterSystem = h["sys"]
	sys.mark_damage_report_told()
	var first := Vector2i(60, 60)
	for attempt in 6:
		if _burn_house(h, first):
			break
		first += Vector2i(0, 2)
	check_eq(sys.damage_sites_left(), 3, "the house and both blocks are listed")
	check_eq(sys.next_damage_site(), first)
	var seen_block := sys.next_damage_site()
	# Never announced, and two of its three places were looked at.
	var second := Vector2i(60, 100)
	for attempt in 6:
		if _burn_house(h, second):
			break
		second += Vector2i(0, 2)
	var report := sys.damage_report()
	check_eq(int(report.get("sites", 0)), 1, "the new fire is its own report")
	check_eq(int(report.get("buildings", 0)), 1)
	check_eq(int(report.get("earlier", 0)), 1, "with the one block not yet seen")
	check_eq(sys.next_damage_site(), second, "the new damage comes first")
	var last := sys.next_damage_site()
	check(Rect2i(20, 20, 3, 3).has_point(last) or Rect2i(100, 90, 3, 3).has_point(last), "then the block not yet seen: %s" % last)
	check(_far(last, seen_block), "not the one already seen: %s" % last)
	check_eq(sys.next_damage_site(), Vector2i(-1, -1))


func test_clearing_the_list_during_a_new_emergency_drops_the_kept_places() -> void:
	var h := _two_burned_blocks()
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	sys.mark_damage_report_told()
	for y in range(60, 63):
		for x in range(60, 63):
			ctx.city.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	check(sys.request(ctx, &"fire", Vector2i(61, 61)))
	sys.dismiss_damage_report()
	check(sys.is_emergency(), "the fire is not put out by clearing the list")
	_finish(h)
	var report := sys.damage_report()
	check_eq(int(report.get("sites", 0)), 1, "the new fire still gets its report")
	check_gt(int(report.get("buildings", 0)), 0)
	check_eq(int(report.get("earlier", -1)), 0, "the places cleared from the list do not come back")
	check_eq(sys.damage_sites_left(), 1)


func _houses_in(c: City, area: Rect2i) -> int:
	var count := 0
	for y in range(area.position.y, area.end.y):
		for x in range(area.position.x, area.end.x):
			if c.building_at(x, y) == Buildings.RES_1X1_FIRST:
				count += 1
	return count


func _far(a: Vector2i, b: Vector2i) -> bool:
	return maxi(absi(a.x - b.x), absi(a.y - b.y)) > DisasterSystem.DAMAGE_SITE_REACH


func test_an_emergency_that_destroys_nothing_keeps_the_earlier_list_quietly() -> void:
	var h := _two_burned_blocks(true)
	var sys: DisasterSystem = h["sys"]
	check_eq(sys.damage_sites_left(), 2)
	sys.mark_damage_report_told()
	check(sys.request(h["ctx"], &"flood", Vector2i(63, 60)))
	check_eq(sys.damage_sites_left(), 0, "the list waits while the water is up")
	_finish(h)
	var report := sys.damage_report()
	check_eq(int(report.get("sites", -1)), 0, "the flood damaged nothing")
	check_eq(int(report.get("buildings", -1)), 0)
	check_eq(int(report.get("earlier", 0)), 2, "the houses burned earlier are still to be shown")
	check(bool(report.get("told", false)), "there is nothing new to announce")
	check_eq(sys.damage_sites_left(), 2)
	var seen: Array[Vector2i] = [sys.next_damage_site(), sys.next_damage_site()]
	seen.sort()
	check(Rect2i(20, 20, 3, 3).has_point(seen[0]) and Rect2i(100, 90, 3, 3).has_point(seen[1]), "both blocks are still shown: %s" % str(seen))
	check_eq(sys.next_damage_site(), Vector2i(-1, -1))


func test_kept_places_are_merged_saved_and_never_pile_up() -> void:
	var c := flat_city()
	var h := _make(c, 11)
	var sys: DisasterSystem = h["sys"]
	var areas: Array[Rect2i] = [Rect2i(40, 40, 7, 3), Rect2i(100, 100, 7, 3)]
	# One house after another burns in the same two neighborhoods, and the
	# player never looks at any of it.
	var kept := {}
	var left := 0
	for round in 8:
		var step := Vector2i(round % 4, round / 4) * 2
		var fires := {}
		for area in areas:
			var at := area.position + step
			c.stamp_building(at.x, at.y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
			fires["%d,%d" % [at.x, at.y]] = 12
		var before := [_houses_in(c, areas[0]), _houses_in(c, areas[1])]
		sys.load({"fires": fires, "losses": sys.save().get("losses", {})})
		_finish(h)
		sys.mark_damage_report_told()
		var burned := 0
		var places := 0
		for i in areas.size():
			var lost := int(before[i]) - _houses_in(c, areas[i])
			burned += lost
			places += 1 if lost > 0 else 0
		if places > 0:
			check_eq(int(sys.damage_report().get("sites", 0)), places, "round %d: each neighborhood that burned is one place" % round)
			check_eq(int(sys.damage_report().get("buildings", 0)), burned, "round %d: only this fire's houses are counted" % round)
			check_eq(int(sys.damage_report().get("earlier", 0)), kept.size(), "round %d: earlier damage in a neighborhood is one stop" % round)
			left = places + kept.size()
		check_eq(sys.damage_sites_left(), left, "round %d: nothing unseen is dropped and nothing piles up" % round)
		for i in areas.size():
			if int(before[i]) > _houses_in(c, areas[i]):
				kept[i] = true
	check_eq(kept.size(), 2, "both neighborhoods burned at some point")
	check_eq(left, 4, "the last fire's two places and the two kept from before")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(sys.save()))
	var sys2: DisasterSystem = _make(flat_city(), 3)["sys"]
	sys2.load(saved)
	check_eq(sys2.damage_report(), sys.damage_report(), "kept places are saved with the city")
	var stops: Array[Vector2i] = []
	var stops2: Array[Vector2i] = []
	for i in 4:
		stops.append(sys.next_damage_site())
		stops2.append(sys2.next_damage_site())
	check_eq(stops2, stops, "and lead to the same places after loading")
	for stop in stops:
		check(Rect2i(40, 40, 7, 3).has_point(stop) or Rect2i(100, 100, 7, 3).has_point(stop), "every stop is where something burned: %s" % stop)
	check_eq(sys.next_damage_site(), Vector2i(-1, -1))
	for broken: Variant in ["x", 4, [[5, 5, 1, 5, 5], [1], 7, [300, 300, 1, 300, 300]]]:
		var odd := saved.duplicate(true)
		odd["losses"]["earlier"] = broken
		odd["losses"]["next"] = 0
		sys2.load(odd)
		check_lt(sys2.damage_sites_left(), 5, "kept places that cannot be read are left out: %s" % str(broken))
		for i in 5:
			var at := sys2.next_damage_site()
			check(at == Vector2i(-1, -1) or Rect2i(0, 0, City.WIDTH, City.HEIGHT).has_point(at), "and none points off the map: %s" % str(broken))


func test_an_emergency_that_destroys_nothing_leaves_no_report() -> void:
	var c := flat_city()
	for y in City.HEIGHT:
		c.terrain.put(64, y, Terrain.make(Terrain.FLAT, Terrain.SURFACE))
		c.set_heights(64, y, 2, 4)
	var h := _make(c, 9)
	var sys: DisasterSystem = h["sys"]
	check(sys.request(h["ctx"], &"flood", Vector2i(63, 60)))
	_finish(h)
	check(sys.damage_report().is_empty(), "a flood over empty land has nothing to report")
	check_eq(sys.damage_sites_left(), 0)


## A plant on the left, a line, then twelve houses and a pumped, piped block on
## the right. Two more houses stand far away and never had power.
func _served_city() -> Dictionary:
	var c := flat_city()
	c.stamp_building(20, 50, Buildings.COAL_PLANT)
	c.stamp_building(30, 50, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	for x in range(24, 60):
		if x != 30: c.building.put(x, 50, Buildings.POWER_LINE_FIRST + NetworkShapes.SHAPE_EW)
	for y in range(49, 52):
		for x in range(60, 64):
			c.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	c.stamp_building(64, 50, Buildings.WATER_PUMP)
	for x in range(100, 102):
		c.stamp_building(x, 100, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	var h := _make(c, 5)
	var ctx: SimContext = h["ctx"]
	var power := PowerSystem.new()
	var water := WaterSystem.new()
	power.setup(ctx)
	water.setup(ctx)
	ctx.systems = {&"power": power, &"water": water, &"disasters": h["sys"]}
	power.monthly(ctx)
	water.monthly(ctx)
	return h


func test_report_counts_who_lost_service_and_leads_to_the_break() -> void:
	var h := _served_city()
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	var c := ctx.city
	check_eq(ctx.stats.unpowered_buildings, 2, "fixture: only the far houses are dark")
	check(c.is_powered(63, 51) and c.is_watered(63, 51), "fixture: the block is served")
	# The house in the line burns, and so does a grove elsewhere, first.
	c.building.put(90, 20, Buildings.TREES_1 + 2)
	sys.load({"fires": {"90,20": 1, "30,50": 4}})
	_finish(h)
	check(Buildings.is_rubble(c.building_at(30, 50)) and Buildings.is_rubble(c.building_at(90, 20)), "fixture: both burned")
	var report := sys.damage_report()
	check_eq(int(report.get("buildings", 0)), 1)
	check_eq(int(report.get("unpowered", -1)), 13, "the block and its pump went dark; the far houses always were")
	check_eq(int(report.get("unwatered", -1)), 12, "without its pump the block is dry")
	check_eq(sys.still_cut_off(), {&"power": 13, &"water": 12})
	var text := DisasterDamageReview.summary(report)
	check(text.contains("13 buildings lost power and 12 lost water. Reconnect them with power lines."), text)
	check(text.contains("Next Damaged Site starts where the supply was cut"), text)
	# Saved and loaded, the list still starts at the break.
	var saved: Dictionary = JSON.parse_string(JSON.stringify(sys.save()))
	sys.load(saved)
	check_eq(sys.damage_report(), report)
	check_eq(int(report["sites"]), 2)
	var stop := sys.next_damage_site()
	check_eq(stop, Vector2i(30, 50), "the first stop is where the line was cut")
	check_eq(sys.break_at(stop), &"power")
	check_eq(sys.next_damage_site(), Vector2i(90, 20))
	check_eq(sys.break_at(Vector2i(90, 20)), &"")
	# One power line tile mends it all.
	c.building.put(30, 50, Buildings.POWER_LINE_FIRST + NetworkShapes.SHAPE_EW)
	for key: StringName in [&"power", &"water", &"disasters"]:
		(ctx.systems[key] as SimSystem).networks_changed(ctx, Rect2i(30, 50, 1, 1))
	check_eq(sys.still_cut_off(), {&"power": 0, &"water": 0}, "reconnected buildings are no longer counted")
	check_eq(sys.break_at(stop), &"", "a mended break is not pointed out")
	sys.dismiss_damage_report()
	check(not sys.save().has("outage") and not sys.save().has("losses"), "a mended city saves nothing about it")


func test_a_break_bypassed_by_another_route_is_not_pointed_out() -> void:
	var h := _served_city()
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	sys.load({"fires": {"30,50": 1}})
	_finish(h)
	var stop := sys.next_damage_site()
	check_eq(sys.break_at(stop), &"power")
	# The player runs a line around the burned tile and leaves it as it is.
	for x in range(29, 32): ctx.city.building.put(x, 51, Buildings.POWER_LINE_FIRST + NetworkShapes.SHAPE_EW)
	for key: StringName in [&"power", &"water", &"disasters"]:
		(ctx.systems[key] as SimSystem).networks_changed(ctx, Rect2i(29, 51, 3, 1))
	check_eq(sys.still_cut_off(), {&"power": 0, &"water": 0}, "fixture: the detour serves everybody")
	check_eq(sys.break_at(stop), &"", "nothing is left to join there")


# A save made mid-emergency by a build that had the damage report but did not
# count outages yet.
func test_an_older_emergency_save_does_not_blame_it_for_dark_buildings() -> void:
	var h := _served_city()
	var sys: DisasterSystem = h["sys"]
	check(sys.request(h["ctx"], &"fire", Vector2i(30, 50)), "fixture: a fire starts")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(sys.save()))
	check(bool((saved["losses"] as Dictionary).get("open", false)), "fixture: the report is open")
	saved.erase("outage")
	sys.load(saved)
	_finish(h)
	check(int(sys.damage_report().get("unpowered", -1)) in [0, 13], "the two far houses were dark all along: %s" % sys.damage_report())


func test_a_later_disaster_counts_only_the_buildings_it_cut_off() -> void:
	var h := _served_city()
	var sys: DisasterSystem = h["sys"]
	var c: City = h["ctx"].city
	sys.load({"fires": {"30,50": 1}})
	_finish(h)
	check_eq(sys.still_cut_off()[&"power"], 13)
	sys.mark_damage_report_told()
	c.stamp_building(90, 20, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	check(sys.request(h["ctx"], &"fire", Vector2i(90, 20)))
	_finish(h)
	check_eq(int(sys.damage_report().get("unpowered", -1)), 0, "those were dark before this fire")
	check_eq(sys.still_cut_off()[&"power"], 13, "and they are still waiting for a line")
	for broken: Variant in ["x", [1], {"cut_off": 4}, {"cut_off": {"power": ["a", -5, 99999999], "water": {}}}]:
		var odd := sys.save()
		odd["outage"] = broken
		sys.load(odd)
		check_eq(sys.still_cut_off(), {&"power": 0, &"water": 0}, "an unreadable record counts nobody: %s" % str(broken))


func test_footer_warns_of_a_partial_cut_after_a_disaster() -> void:
	host = HostFixture.make_host(self, "disaster-damage-report-tests")
	await HostFixture.settle(self, 4)
	var c := flat_city(50000)
	c.founded_year = 2000
	host.start_new_city({"name": "Halfdark", "seed": 5, "founded_year": 2000}, c)
	host.found_city()
	await HostFixture.settle(self, 2)
	c = host.sim.city
	c.stamp_building(20, 50, Buildings.COAL_PLANT)
	for x in range(24, 60):
		c.building.put(x, 50, Buildings.POWER_LINE_FIRST + NetworkShapes.SHAPE_EW)
	for p: Vector2i in [Vector2i(30, 49), Vector2i(30, 51), Vector2i(60, 50), Vector2i(60, 51), Vector2i(61, 50)]:
		c.stamp_building(p.x, p.y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	host.sim.networks_changed()
	var before := StatusBar.alerts_for(host.sim)
	check(not ", ".join(before).contains("Power"), "fixture: everyone has power: " + str(before))
	var disasters := host.sim.get_system(&"disasters") as DisasterSystem
	disasters._wreck(host.sim._ctx, 45, 50)
	host.sim.advance_days(1)
	host.status_bar.refresh(host.sim)
	check(host.status_bar.alert_label.text.contains("Power cut: 3 buildings"), host.status_bar.alert_label.text)
	host.refresh_toolbar()
	check(host.notice_dialog.body_label.text.contains("3 buildings lost power."), host.notice_dialog.body_label.text)
	host.notice_dialog.dismiss(&"next")
	check(host.status_bar.message_label.text.contains("Damaged site 1 of 1: power cut here."), host.status_bar.message_label.text)
	host.save_path = SAVE
	check_eq(host.save_city(), OK)
	check(host.load_city(SAVE), "a city with a cut line opens again")
	await HostFixture.settle(self, 4)
	host.status_bar.refresh(host.sim)
	check(host.status_bar.alert_label.text.contains("Power cut: 3 buildings"), "the warning is still there after loading: " + host.status_bar.alert_label.text)
	host.select_tool(Tools.Kind.POWER_LINE)
	host.handle_drag(Vector2i(45, 50), Vector2i(45, 50))
	check(not host.status_bar.alert_label.text.contains("Power cut"), "the warning goes with the repair: " + host.status_bar.alert_label.text)


func test_summary_reads_in_plain_words() -> void:
	var text := DisasterDamageReview.summary({"sites": 16, "buildings": 1211, "roads": 235, "rail": 0, "lines": 1, "farms": 0, "trees": 7})
	check(text.begins_with("The emergency is over. The city lost 1,211 buildings, 235 road tiles, 1 power line tile and 7 tiles of trees, in 16 places."), text)
	check(not text.contains("rail") and not text.contains("farm"), "nothing is said about what was not lost")
	var one := DisasterDamageReview.summary({"sites": 1, "buildings": 1})
	check(one.begins_with("The emergency is over. The city lost 1 building, in 1 place."), one)
	check(one.contains("Next Damaged Site"), "the notice names the action that shows the damage")
	check(not one.contains("earlier"), "nothing is said about earlier damage when none is listed")
	var more := DisasterDamageReview.summary({"sites": 1, "buildings": 1, "earlier": 2})
	check(more.begins_with("The emergency is over. The city lost 1 building, in 1 place."), more)
	check(more.contains("then the 2 places from earlier damage that you have not seen"), more)
	check(DisasterDamageReview.summary({"sites": 3, "roads": 4, "earlier": 1}).contains("then the 1 place from earlier damage that you have not seen"),
		"one earlier place is one place")
	check(DisasterDamageReview.summary({"sites": 1, "buildings": 1, "unpowered": 1}).contains("1 building lost power. Check your power plants and water pumps."))
	check(DisasterDamageReview.summary({"sites": 1, "buildings": 1, "unwatered": 1393, "broken": [&"water"]}).contains("1,393 buildings lost water. Reconnect them with pipes."))
	check(not one.contains("lost power") and not one.contains("Reconnect"), "nothing is said about service nobody lost")


# ── In the game ──────────────────────────────────────────────────────────

func _open_city(phone := false) -> void:
	host = MAIN.instantiate()
	host.preferences_path = PREFERENCES
	root.add_child(host)
	if phone:
		root.size = Vector2i(390, 844)
		host.display_layout.refresh_with_mobile_metrics(root.size, 1, Rect2i(0, 47, 390, 763))
	var city := flat_city()
	for x in range(20, 110):
		city.building.put(x, 40, Buildings.ROAD_FIRST)
	for y in range(20, 23):
		for x in range(20, 23):
			city.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	for y in range(90, 93):
		for x in range(100, 103):
			city.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	city.stamp_building(60, 60, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	host.begin_city(city, {}, 17, null)
	host.sim.stats.disasters_enabled = false
	host.sim.set_process(false)
	host.set_process(false)
	host.notices.clear_pending()
	host.notice_dialog.dismiss()
	for i in 4: await process_frame


func _system() -> DisasterSystem:
	return host.sim.get_system(&"disasters") as DisasterSystem


## Burn both blocks down and let the days pass until the emergency is over.
func _burn_both_blocks() -> void:
	var fires := {}
	for y in range(20, 23):
		for x in range(20, 23):
			fires["%d,%d" % [x, y]] = 12
	for y in range(90, 93):
		for x in range(100, 103):
			fires["%d,%d" % [x, y]] = 12
	_system().load({"fires": fires})
	for day in 400:
		if not _system().is_emergency():
			break
		host.sim.advance_days(1)
		host.notices.clear_pending()
		if host.notice_dialog.is_open() and host.notice_dialog.title_label.text != DisasterDamageReview.TITLE:
			host.notice_dialog.dismiss()
	check(not _system().is_emergency(), "the fires burn out")
	for i in 2: await process_frame


func _center() -> Vector2i:
	return Vector2i(int(host.city_view_3d.center.x), int(host.city_view_3d.center.z))


func test_player_is_told_once_and_steps_through_the_damage() -> void:
	await _open_city()
	check(not host.menu_bar.is_enabled(&"next_damage_site"), "a quiet city has no damage to show")
	_system().load({"fires": {"21,21": 12}})
	host.refresh_toolbar()
	check(not host.menu_bar.is_enabled(&"next_damage_site"), "nor does one where the fire is still burning")
	check(not host.notice_dialog.is_open())
	await _burn_both_blocks()
	host.refresh_toolbar()
	check(host.notice_dialog.is_open(), "the report appears when the emergency is over")
	check_eq(host.notice_dialog.title_label.text, "Damage Report")
	var lost := int(_system().damage_report()["buildings"])
	check_gt(lost, 9, "most of both blocks burned down")
	check(host.notice_dialog.body_label.text.contains("%d buildings, in 2 places" % lost), host.notice_dialog.body_label.text)
	check(host.menu_bar.is_enabled(&"next_damage_site"), "the Disasters menu offers the damaged sites")
	var labels: Array[String] = []
	for button: Button in host.notice_dialog.choice_buttons:
		labels.append(button.text)
		check_ge(button.size.y, 44.0, "%s is a full-height target" % button.text)
		check(button.focus_mode != Control.FOCUS_NONE, "%s can be reached without a pointer" % button.text)
	check_eq(labels, ["Next Damaged Site", "Later", "Clear List"])
	host.city_view_3d.set_center_cell(Vector2i(64, 64))
	var city_before := SaveFormat.encode_city(host.sim.city)
	var random_before := host.sim.rng.state()
	host.notice_dialog.dismiss(&"next")
	var first := _center()
	check(Rect2i(20, 20, 3, 3).has_point(first) or Rect2i(100, 90, 3, 3).has_point(first), "the view jumps to a damaged block: %s" % first)
	check_eq(host.status_bar.message_label.text, "Damaged site 1 of 2.")
	check(host.menu_bar.is_enabled(&"next_damage_site"), "one place is left")
	host.refresh_toolbar()
	check(not host.notice_dialog.is_open(), "the report is announced only once")
	host._on_menu_action(&"next_damage_site", null)
	var second := _center()
	check_ne(second, first, "the menu entry moves on to the other block")
	check(Rect2i(20, 20, 3, 3).has_point(second) or Rect2i(100, 90, 3, 3).has_point(second), "which is damaged too: %s" % second)
	check_eq(host.status_bar.message_label.text, "Damaged site 2 of 2. That is the last one.")
	check(not host.menu_bar.is_enabled(&"next_damage_site"), "the entry goes away when every place was shown")
	host.city_view_3d.set_center_cell(Vector2i(64, 64))
	host._on_menu_action(&"next_damage_site", null)
	check_eq(_center(), Vector2i(64, 64), "a stale action moves nothing")
	check_eq(host.status_bar.message_label.text, "There are no damaged sites to show right now.", "and says why")
	check(SaveFormat.encode_city(host.sim.city) == city_before, "looking at the damage changes nothing in the city")
	check_eq(host.sim.rng.state(), random_before, "and draws no random numbers")


func test_later_keeps_the_list_and_clear_removes_it() -> void:
	await _open_city()
	await _burn_both_blocks()
	host.refresh_toolbar()
	check(host.notice_dialog.is_open())
	host.city_view_3d.set_center_cell(Vector2i(64, 64))
	host.notice_dialog.dismiss()
	check_eq(_center(), Vector2i(64, 64), "closing the report leaves the view alone")
	check(host.status_bar.message_label.text.contains("Disasters") and host.status_bar.message_label.text.contains("Next Damaged Site"),
		"the status line says where the list is kept: " + host.status_bar.message_label.text)
	check(host.menu_bar.is_enabled(&"next_damage_site"), "the list is still there")
	var saved := host.sim.snapshot()
	check_eq(int(saved["systems"]["disasters"]["losses"]["buildings"]), int(_system().damage_report()["buildings"]),
		"and is part of the saved city")
	_system().load(saved["systems"]["disasters"])
	host.refresh_toolbar()
	check(not host.notice_dialog.is_open(), "a reloaded city does not announce an old report again")
	check(host.menu_bar.is_enabled(&"next_damage_site"), "but still offers its list")
	var untold: Dictionary = saved["systems"]["disasters"].duplicate(true)
	untold["losses"]["told"] = false
	_system().load(untold)
	host.refresh_toolbar()
	check(host.notice_dialog.is_open(), "a report the player never saw is announced after loading")
	host.notice_dialog.dismiss(&"clear")
	check(not host.menu_bar.is_enabled(&"next_damage_site"), "Clear List removes the entry")
	check(_system().damage_report().is_empty(), "and the report")


func test_report_and_list_work_on_a_phone() -> void:
	await _open_city(true)
	check(host.shell.phone_layout, "the phone layout is in use")
	await _burn_both_blocks()
	host.refresh_toolbar()
	for i in 4: await process_frame
	check(host.notice_dialog.is_open(), "the report appears on a phone")
	var screen := Rect2(Vector2.ZERO, Vector2(root.size))
	for button: Button in host.notice_dialog.choice_buttons:
		check(screen.encloses(button.get_global_rect()), "%s is on screen: %s" % [button.text, button.get_global_rect()])
		check_ge(button.size.y, 44.0, "%s is a full-height target" % button.text)
	check(screen.encloses(host.notice_dialog.body_label.get_global_rect()), "the text is on screen")
	host.city_view_3d.set_center_cell(Vector2i(64, 64))
	host.notice_dialog.dismiss(&"next")
	check_ne(_center(), Vector2i(64, 64), "the view jumps to the damage")
	check(host.menu_bar.is_enabled(&"next_damage_site"), "the menu keeps the rest of the list")


func _wait_out_the_emergency() -> void:
	for day in 400:
		if not _system().is_emergency():
			break
		host.sim.advance_days(1)
		host.notices.clear_pending()
		if host.notice_dialog.is_open() and host.notice_dialog.title_label.text != DisasterDamageReview.TITLE:
			host.notice_dialog.dismiss()


func test_list_waits_out_a_new_emergency_and_is_hidden_outside_play() -> void:
	await _open_city()
	await _burn_both_blocks()
	host.refresh_toolbar()
	host.notice_dialog.dismiss()
	check(host.menu_bar.is_enabled(&"next_damage_site"))
	check(host.sim.request_disaster(&"fire", Vector2i(60, 60)), "the lone house catches fire")
	host.notices.clear_pending()
	host.notice_dialog.dismiss()
	host.refresh_toolbar()
	check(not host.menu_bar.is_enabled(&"next_damage_site"), "the list is not offered while a new emergency runs")
	check(not host.notice_dialog.is_open(), "and nothing is reported while it runs")
	_wait_out_the_emergency()
	host.refresh_toolbar()
	check(host.notice_dialog.is_open(), "the new emergency gets its own report")
	var body := host.notice_dialog.body_label.text
	check(body.contains("1 building, in 1 place"), body)
	check(body.contains("then the 2 places from earlier damage that you have not seen"), body)
	var saved := host.sim.snapshot()
	host.city_view_3d.set_center_cell(Vector2i(64, 64))
	host.notice_dialog.dismiss(&"next")
	check_eq(_center(), Vector2i(60, 60), "the new damage is shown first")
	check_eq(host.status_bar.message_label.text, "Damaged site 1 of 3.")
	var stops: Array[Vector2i] = []
	for i in 2:
		host._on_menu_action(&"next_damage_site", null)
		stops.append(_center())
	stops.sort()
	check(Rect2i(20, 20, 3, 3).has_point(stops[0]) and Rect2i(100, 90, 3, 3).has_point(stops[1]),
		"then both blocks burned in the earlier emergency: %s" % str(stops))
	check_eq(host.status_bar.message_label.text, "Damaged site 3 of 3. That is the last one.")
	check(not host.menu_bar.is_enabled(&"next_damage_site"), "every place has now been shown")
	_system().load(saved["systems"]["disasters"])
	host.refresh_toolbar()
	check(host.menu_bar.is_enabled(&"next_damage_site"), "a city saved with the list still has it")
	check(not host.notice_dialog.is_open())
	host.session.begin_editing(flat_city(), {})
	check(not host.menu_bar.is_enabled(&"next_damage_site"), "the terrain editor has no damage list")


func test_report_left_open_says_so_when_a_new_emergency_has_begun() -> void:
	await _open_city()
	await _burn_both_blocks()
	host.refresh_toolbar()
	check(host.notice_dialog.is_open(), "the report is on screen")
	check(host.sim.request_disaster(&"fire", Vector2i(60, 60)), "the lone house catches fire behind it")
	host.notices.clear_pending()
	host.city_view_3d.set_center_cell(Vector2i(64, 64))
	host.show_message("")
	host.notice_dialog.dismiss(&"next")
	host.notices.clear_pending()
	if host.notice_dialog.is_open():
		host.notice_dialog.dismiss()
	check_eq(_center(), Vector2i(64, 64), "there is nowhere to go while the new fire burns")
	check_eq(host.status_bar.message_label.text, "There are no damaged sites to show right now.", "and the player is told so")
	_wait_out_the_emergency()
	host.refresh_toolbar()
	check(host.notice_dialog.is_open(), "the new report arrives when the fire is out")
	check(host.notice_dialog.body_label.text.contains("then the 2 places from earlier damage that you have not seen"),
		host.notice_dialog.body_label.text)
	host.notice_dialog.dismiss()
	check_eq(_system().damage_sites_left(), 3, "nothing the player had not seen was dropped")
