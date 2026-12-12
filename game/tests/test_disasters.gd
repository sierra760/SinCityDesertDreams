# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends "res://tests/test_case.gd"

## Most tests drive the disaster system alone through a hand-built context so
## the other systems cannot repopulate or redevelop the synthetic city. The
## Simulation round trips at the end prove the real wiring.

var _contexts: Array[SimContext] = []
var _news: Array[Dictionary] = []
var _notices: Array[StringName] = []


func before_each() -> void:
	_news.clear()
	_notices.clear()


func after_each() -> void:
	# Hand-built fixtures own the context table without a Simulation Node.
	for ctx: SimContext in _contexts:
		ctx.systems.clear()
	_contexts.clear()


func _make(c: City, seed_value: int) -> Dictionary:
	var ctx := make_context(c, seed_value)
	_contexts.append(ctx)
	ctx.clock.day = c.day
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
		if ctx.clock.day_of_month() == 20:
			sys.monthly(ctx)
		if ctx.clock.is_year_end():
			sys.yearly(ctx)
		_collect(ctx)
		ctx.clock.advance()
		ctx.city.day = ctx.clock.day


func _collect(ctx: SimContext) -> void:
	for n in ctx.events.news:
		_news.append(n)
	for n in ctx.events.notices:
		_notices.append(n["kind"])


func _request(h: Dictionary, kind: StringName, at: Vector2i = Vector2i(-1, -1)) -> bool:
	var sys: DisasterSystem = h["sys"]
	var ctx: SimContext = h["ctx"]
	ctx.events.clear()
	var ok := sys.request(ctx, kind, at)
	_collect(ctx)
	return ok


func _stats(h: Dictionary) -> CityStats:
	var ctx: SimContext = h["ctx"]
	return ctx.stats


func _news_count(kind: StringName) -> int:
	var n := 0
	for s in _news:
		if s["kind"] == kind:
			n += 1
	return n


func _fill_houses(c: City, x0: int, y0: int, w: int, h: int) -> void:
	for y in range(y0, y0 + h):
		for x in range(x0, x0 + w):
			c.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)


func _fill_trees(c: City, x0: int, y0: int, w: int, h: int) -> void:
	for y in range(y0, y0 + h):
		for x in range(x0, x0 + w):
			c.building.put(x, y, Buildings.TREES_1 + 2)


func _water_columns(c: City, x0: int, x1: int) -> void:
	for y in City.HEIGHT:
		for x in range(x0, x1 + 1):
			c.terrain.put(x, y, Terrain.make(Terrain.FLAT, Terrain.SURFACE))
			c.set_heights(x, y, 2, 4)


func _count_in(c: City, x0: int, y0: int, w: int, h: int, test: Callable) -> int:
	var n := 0
	for y in range(y0, y0 + h):
		for x in range(x0, x0 + w):
			if test.call(c.building_at(x, y)):
				n += 1
	return n


func _is_rubble(id: int) -> bool:
	return Buildings.is_rubble(id)


func test_fire_spreads_across_trees_and_stops_at_water() -> void:
	var c := flat_city()
	_fill_trees(c, 10, 10, 15, 11)
	_water_columns(c, 25, 27)
	_fill_trees(c, 28, 10, 13, 11)
	var h := _make(c, 7)
	var sys: DisasterSystem = h["sys"]
	check(_request(h, &"fire", Vector2i(12, 15)), "fire request accepted")
	check_gt(_stats(h).active_fires, 0, "a fire is burning")
	check_eq(_stats(h).active_disaster, &"fire")
	check_eq(_news_count(&"fire_reported"), 1)
	check_eq(_news_count(&"disaster_started"), 1)
	check(_notices.has(&"disaster"))
	_advance(h, 40)
	var far_side := _count_in(c, 20, 10, 5, 11, _is_rubble)
	for t in sys.fires():
		if t.x >= 20 and t.x <= 24:
			far_side += 1
	check_gt(far_side, 0, "fire reached the water's edge")
	var beyond := _count_in(c, 28, 10, 13, 11, _is_rubble)
	for t in sys.fires():
		if t.x >= 28:
			beyond += 1
	check_eq(beyond, 0, "nothing burned past the water")
	check(c.is_water(26, 15), "water untouched")
	check_eq(c.building_at(26, 15), Buildings.NONE)


func test_unplaced_fire_starts_where_there_is_something_to_burn() -> void:
	# A lone palm in the open would burn out on its own; a fire called down
	# from the menu goes for a built-up lot when the town has one.
	var c := flat_city()
	c.stamp_building(90, 90, Buildings.TREES_1)
	for x in range(20, 30):
		for y in range(20, 24):
			c.stamp_building(x, y, Buildings.RES_1X1_FIRST, Zones.RES_LOW)
	var h := _make(c, 11)
	var sys: DisasterSystem = h["sys"]
	check(_request(h, &"fire", Vector2i(-1, -1)), "fire request accepted")
	var first: Vector2i = sys.fires()[0]
	check(first.x >= 20 and first.x < 30 and first.y >= 20 and first.y < 24, "fire started on the built-up block, not on the lone palm")
	_advance(h, 6)
	check_gt(sys.fires().size() + _count_in(c, 20, 20, 10, 4, _is_rubble), 1, "the fire spread or burned a lot")


func test_fire_crews_put_it_out() -> void:
	var with_crew := _burn_grove(true)
	var without_crew := _burn_grove(false)
	check_eq(with_crew["fires"], 0, "crew extinguished every fire")
	check_lt(with_crew["rubble"], without_crew["rubble"], "crew saved trees")
	check_eq(with_crew["crews_after"], 0, "crews released after the emergency")


func test_fastest_fire_leaves_time_to_dispatch_a_crew() -> void:
	var city := flat_city()
	var house := Vector2i(32, 32)
	city.stamp_building(house.x, house.y, Buildings.RES_1X1_FIRST)
	city.stamp_building(9, 9, Buildings.FIRE_STATION)
	var sim := make_simulation(city, 17)
	var disasters := sim.get_system(&"disasters") as DisasterSystem
	check(sim.request_disaster(&"fire", house))
	sim.set_speed(GameClock.Speed.FASTEST)
	var first_day := city.day
	sim._process(0.0)
	check_eq(city.day, first_day, "Fastest leaves the emergency open for input before running a day")
	for frame in 16: sim._process(0.25)
	check_eq(city.building_at(house.x, house.y), Buildings.RES_1X1_FIRST, "the house survives four seconds at Fastest")
	check(disasters.fires().has(house), "response crews still have a fire to fight")
	check(disasters.dispatch(&"fire", house))
	for frame in 8: sim._process(0.25)
	check_eq(city.building_at(house.x, house.y), Buildings.RES_1X1_FIRST, "a dispatched crew can save the house")
	check(disasters.fires().is_empty(), "the crew extinguishes the fire")
	sim.free()


func test_a_crew_can_extinguish_a_saved_fire_on_its_last_day() -> void:
	var city := flat_city()
	city.stamp_building(32, 32, Buildings.RES_1X1_FIRST)
	city.stamp_building(9, 9, Buildings.FIRE_STATION)
	var h := _make(city, 11)
	var disasters: DisasterSystem = h["sys"]
	disasters.load({"fires": {"32,32": 1}})
	check(disasters.dispatch(&"fire", Vector2i(32, 32)))
	_advance(h, 1)
	check_eq(city.building_at(32, 32), Buildings.RES_1X1_FIRST)
	check(disasters.fires().is_empty())


func test_one_fire_crew_works_one_nearby_lot_at_a_time() -> void:
	var city := flat_city()
	city.stamp_building(10, 10, Buildings.FIRE_STATION)
	city.stamp_building(41, 40, Buildings.RES_2X2_FIRST)
	city.stamp_building(39, 41, Buildings.RES_1X1_FIRST)
	city.stamp_building(38, 40, Buildings.RES_1X1_FIRST)
	var h := _make(city, 11)
	var disasters: DisasterSystem = h["sys"]
	disasters.load({"fires": {"39,41": 12, "38,40": 12, "42,40": 12, "42,41": 12}})
	check(disasters.dispatch(&"fire", Vector2i(40, 40)))
	_advance(h, 1)
	check_eq(disasters.fires(), [Vector2i(39, 41), Vector2i(38, 40)], "only the nearest building is saved, including its far side")
	_advance(h, 1)
	check_eq(disasters.fires(), [Vector2i(38, 40)], "the crew then handles the other fire beside its posting")
	check(disasters.dispatch(&"fire", Vector2i(39, 40)), "the same crew can be moved along the fire line")
	_advance(h, 1)
	check(disasters.fires().is_empty(), "the distant fire is reachable after redeployment")


func test_multiple_fire_crews_can_attack_separate_fires_on_the_same_day() -> void:
	var city := flat_city()
	city.stamp_building(10, 10, Buildings.FIRE_STATION)
	city.stamp_building(15, 10, Buildings.FIRE_STATION)
	_fill_houses(city, 40, 40, 3, 1)
	var h := _make(city, 11)
	var disasters: DisasterSystem = h["sys"]
	disasters.load({"fires": {"40,40": 12, "41,40": 12, "42,40": 12}})
	check(disasters.dispatch(&"fire", Vector2i(40, 41)))
	check(disasters.dispatch(&"fire", Vector2i(40, 39)))
	_advance(h, 1)
	check_eq(disasters.fires(), [Vector2i(42, 40)], "two nearby crews save two lots and the third remains alight")


func test_a_posted_crew_blocks_fire_spread_at_its_tile() -> void:
	for defended: bool in [false, true]:
		var city := flat_city()
		city.stamp_building(10, 10, Buildings.FIRE_STATION)
		for tile: Vector2i in [Vector2i(40, 39), Vector2i(40, 40), Vector2i(41, 40), Vector2i(39, 39)]:
			city.stamp_building(tile.x, tile.y, Buildings.RES_1X1_FIRST)
		var h := _make(city, 5)
		var disasters: DisasterSystem = h["sys"]
		disasters.load({"fires": {"40,39": 13, "41,40": 12}})
		if defended: check(disasters.dispatch(&"fire", Vector2i(40, 40)))
		_advance(h, 1)
		check(disasters.fires().has(Vector2i(40, 39)), "the north fire is still burning")
		check(disasters.fires().has(Vector2i(39, 39)), "the north fire spreads across an unguarded edge")
		check_eq(disasters.fires().has(Vector2i(40, 40)), not defended, "only the posted tile is defended")


func _burn_grove(dispatch: bool) -> Dictionary:
	var c := flat_city()
	_fill_trees(c, 30, 30, 5, 5)
	c.stamp_building(10, 10, Buildings.FIRE_STATION)
	var h := _make(c, 11)
	var sys: DisasterSystem = h["sys"]
	check(_request(h, &"fire", Vector2i(32, 32)))
	if dispatch:
		check(sys.dispatch(&"fire", Vector2i(32, 32)), "crew placed")
		check_eq(sys.crews().size(), 1)
	_advance(h, 20)
	var rubble := _count_in(c, 30, 30, 5, 5, _is_rubble)
	return {"fires": _stats(h).active_fires, "rubble": rubble, "crews_after": sys.crews().size()}


func test_fire_coverage_slows_the_burn() -> void:
	var covered := _burn_houses(255)
	var bare := _burn_houses(0)
	check_lt(covered, bare, "coverage saves houses")


func _burn_houses(cover: int) -> int:
	var c := flat_city()
	_fill_houses(c, 40, 40, 12, 12)
	c.fire_cover.fill(cover)
	var h := _make(c, 61)
	check(_request(h, &"fire", Vector2i(45, 45)))
	_advance(h, 30)
	return _count_in(c, 40, 40, 12, 12, _is_rubble)


func test_tornado_moves_and_leaves_rubble() -> void:
	var c := flat_city()
	_fill_houses(c, 40, 40, 20, 20)
	var h := _make(c, 3)
	var sys: DisasterSystem = h["sys"]
	check(_request(h, &"tornado", Vector2i(50, 50)))
	check_eq(_stats(h).active_disaster, &"tornado")
	var start := sys.entities()
	check_eq(start.size(), 1)
	check_eq(start[0]["kind"], &"tornado")
	check_eq(Vector2i(start[0]["x"], start[0]["y"]), Vector2i(50, 50))
	_advance(h, 2)
	var later := sys.entities()
	check_eq(later.size(), 1, "tornado still on the map")
	check_ne(Vector2i(later[0]["x"], later[0]["y"]), Vector2i(50, 50), "tornado moved")
	check_gt(_count_in(c, 40, 40, 20, 20, _is_rubble), 0, "houses wrecked along its path")
	_advance(h, 60)
	check(sys.active().is_empty(), "tornado over")
	check_eq(sys.entities().size(), 0)
	check_eq(_stats(h).active_disaster, &"" if _stats(h).active_fires == 0 else &"fire")
	check_eq(_news_count(&"disaster_ended"), 1)


func test_earthquake_clears_buildings() -> void:
	var c := flat_city()
	_fill_houses(c, 30, 30, 30, 30)
	var h := _make(c, 5)
	var sys: DisasterSystem = h["sys"]
	check(_request(h, &"earthquake", Vector2i(45, 45)))
	check_eq(_count_in(c, 30, 30, 30, 30, _is_rubble), 0, "shaking starts before the first damage")
	_advance(h, 1)
	var houses := _count_in(c, 30, 30, 30, 30, func(id: int) -> bool: return id == Buildings.RES_1X1_FIRST)
	check_lt(houses, 900, "some houses fell")
	var rubble := _count_in(c, 30, 30, 30, 30, _is_rubble)
	check_gt(rubble, 0)
	check_gt(rubble + _stats(h).active_fires, 50, "a real quake, not a tremor")
	_advance(h, 10)
	check(sys.active().is_empty(), "the emergency ends")


func test_quake_damage_and_shake_follow_the_selected_speed() -> void:
	var city := flat_city()
	_fill_houses(city, 40, 40, 48, 48)
	var sim := make_simulation(city)
	sim.rng.set_state(SimRng.new(5).state())
	var quake := sim.get_system(&"disasters") as DisasterSystem
	check(sim.request_disaster(&"earthquake", Vector2i(64, 64)))
	var buildings := city.building.data.duplicate()
	sim._process(0.25)
	sim._process(0.25)
	check_eq(quake.earthquake_elapsed(), 0.0, "a paused quake makes no progress")
	check(city.building.data == buildings, "paused shake causes no damage")
	sim.set_speed(GameClock.Speed.SLOW)
	sim._process(0.2)
	var slow := quake.earthquake_elapsed()
	check(absf(slow - 0.2) < 0.00001, "Slow plays the authored rate")
	sim.set_speed(GameClock.Speed.FASTEST)
	sim._process(0.2)
	check_gt(quake.earthquake_elapsed() - slow, slow, "Fastest advances more shake in the same time")
	check(city.building.data != buildings, "damage pulses advance with the shake")
	sim.free()


func test_a_running_disaster_uses_each_city_speed() -> void:
	var speeds := [GameClock.Speed.PAUSED, GameClock.Speed.SLOW, GameClock.Speed.MEDIUM, GameClock.Speed.FAST, GameClock.Speed.FASTEST]
	var days := [0, 2, 3, 4, 5]
	for i in speeds.size():
		var city := flat_city()
		_water_columns(city, 20, 25)
		var sim := make_simulation(city, 11)
		var disaster := sim.get_system(&"disasters") as DisasterSystem
		check(sim.request_disaster(&"hurricane", Vector2i(26, 40)))
		var remaining := int(disaster.active().get("remaining", 0))
		var first_day := city.day
		sim.set_speed(speeds[i])
		for frame in 9: sim._process(0.2)
		check_eq(city.day - first_day, days[i], "city days during a hurricane at %s" % GameClock.SPEED_NAMES[speeds[i]])
		check_eq(int(disaster.active().get("remaining", 0)), remaining - days[i], "hurricane and city advance together")
		sim.free()


func test_stronger_quakes_shake_longer_and_damage_more() -> void:
	var city := flat_city()
	_fill_houses(city, 20, 20, 88, 88)
	var damaged: Array[int] = []
	for seed_value: int in [1, 5]:
		var sim := make_simulation(city.duplicate_city())
		sim.rng.set_state(SimRng.new(seed_value).state())
		var disasters := sim.get_system(&"disasters") as DisasterSystem
		check(sim.request_disaster(&"earthquake", Vector2i(64, 64)))
		var expected_severity := 1 if seed_value == 1 else 3
		check_eq(disasters.active().get("quake_severity"), expected_severity)
		var day := sim.city.day
		sim.set_speed(GameClock.Speed.SLOW)
		for frame in 6:
			sim._process(0.25)
		if expected_severity == 3:
			check_eq(sim.city.day, day, "the calendar holds during the initial shock")
		var halfway := _count_in(sim.city, 20, 20, 88, 88, _is_rubble)
		check_gt(halfway, 0, "each severity causes damage during the shake")
		for frame in 8:
			sim._process(0.25)
		var total := _count_in(sim.city, 20, 20, 88, 88, _is_rubble)
		if expected_severity == 1:
			check_eq(total, halfway, "a mild quake has already settled")
		else:
			check_gt(total, halfway, "a severe quake is still causing damage after a mild one would have settled")
		damaged.append(total)
		sim.free()
	check_gt(damaged[1], damaged[0])


func test_saved_earthquake_resumes_the_remaining_damage_pulses() -> void:
	var city := flat_city()
	_fill_houses(city, 40, 40, 48, 48)
	var sim := make_simulation(city)
	sim.rng.set_state(SimRng.new(5).state())
	check(sim.request_disaster(&"earthquake", Vector2i(64, 64)))
	sim.set_speed(GameClock.Speed.SLOW)
	for frame in 4:
		sim._process(0.2)
	var partial := _count_in(city, 40, 40, 48, 48, _is_rubble)
	check_gt(partial, 0, "the first pulses are already visible")
	var path := "user://test_mid_earthquake.sc2d"
	check_eq(SaveFormat.save(path, city, sim.snapshot()), OK)
	var loaded := SaveFormat.load(path)
	check(loaded.ok, "a city can be saved mid-shake")
	if loaded.ok:
		var restored := make_simulation(loaded.city)
		check_eq(restored.restore(loaded.snapshot), OK)
		for frame in 30:
			restored._process(0.1)
		for frame in 12:
			sim._process(0.25)
		check_gt(_count_in(restored.city, 40, 40, 48, 48, _is_rubble), partial, "the pending pulses still happen")
		check(SaveFormat.encode_city(restored.city) == SaveFormat.encode_city(city), "the same lots are damaged")
		check_eq(restored.rng.state(), sim.rng.state(), "frame pacing and reloading give the same damage rolls")
		restored.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	sim.free()


func test_flood_raises_overlay_then_recedes() -> void:
	var c := flat_city()
	_water_columns(c, 60, 63)
	_fill_houses(c, 50, 30, 10, 20)
	var h := _make(c, 9)
	var sys: DisasterSystem = h["sys"]
	check(_request(h, &"flood", Vector2i(58, 40)))
	check_gt(c.flood_overlay.size(), 0, "shoreline flooded at once")
	_advance(h, 8)
	check_gt(c.flood_overlay.size(), 4, "flood spread inland")
	check_eq(sys.flooded().size(), c.flood_overlay.size())
	for t in sys.flooded():
		check(c.is_water(t.x, t.y), "flooded tile reads as water")
	_advance(h, 60)
	check_eq(c.flood_overlay.size(), 0, "flood receded")
	check(sys.active().is_empty(), "flood over")
	check_eq(c.building_at(61, 40), Buildings.NONE)
	check(c.is_water(61, 40), "real water stays")


func test_floods_and_storm_surge_do_not_start_on_high_banks() -> void:
	for kind: StringName in [&"flood", &"major_flood", &"hurricane"]:
		var c := flat_city()
		_water_columns(c, 60, 60)
		for y in City.HEIGHT:
			c.set_heights(61, y, 8)
		var h := _make(c, 71)
		check(_request(h, kind, Vector2i(61, 64)))
		_advance(h, 10)
		check(not c.flood_overlay.is_empty(), "%s reaches the low bank" % kind)
		var crossed := false
		for tile: Vector2i in c.flood_overlay:
			crossed = crossed or tile.x >= 61
		check(not crossed, "%s leaves the high bank dry" % kind)


func test_flood_does_not_cross_a_ridge_between_equal_base_heights() -> void:
	var c := flat_city()
	var surface := TerrainSurface.new(8)
	for y: int in [40, 41]:
		for x: int in range(40, 44):
			surface.set_vertex(x, y, [3, 4, 5, 4][x - 40])
	surface.set_water(40, 40, 4)
	surface.project(c)
	var slope := Vector2i(41, 40)
	var beyond := Vector2i(42, 40)
	check_eq(c.ground_height(slope.x, slope.y), c.ground_height(beyond.x, beyond.y))
	var h := _make(c, 71)
	check(_request(h, &"major_flood", slope))
	check(c.flood_overlay.has(slope), "flood reaches the low side of the slope")
	_advance(h, 30)
	check(not c.flood_overlay.has(beyond), "the raised shared edge holds back the flood")


func test_meltdown_needs_a_nuclear_plant() -> void:
	var c := flat_city()
	_fill_houses(c, 40, 40, 20, 20)
	var h := _make(c, 13)
	var sys: DisasterSystem = h["sys"]
	check(not _request(h, &"meltdown"), "no plant, no meltdown")
	c.stamp_building(60, 60, Buildings.NUCLEAR_PLANT)
	check(_request(h, &"meltdown"), "plant melts down")
	check_eq(_stats(h).active_disaster, &"meltdown")
	check_ne(c.building_at(61, 61), Buildings.NUCLEAR_PLANT, "plant destroyed")
	var contaminated := _count_in(c, 40, 40, 30, 30, func(id: int) -> bool: return id == Buildings.CONTAMINATION)
	check_ge(contaminated, 16, "footprint contaminated")
	_advance(h, 40)
	check(sys.active().is_empty(), "meltdown over")
	var later := _count_in(c, 40, 40, 30, 30, func(id: int) -> bool: return id == Buildings.CONTAMINATION)
	check_gt(later, contaminated, "contamination spread")


func test_no_disasters_roll_when_disabled() -> void:
	check_eq(_natural_starts(false), 0, "nothing while disabled")
	check_gt(_natural_starts(true), 0, "nature strikes when enabled")


func _natural_starts(enabled: bool) -> int:
	var c := flat_city()
	_fill_houses(c, 30, 30, 30, 30)
	c.difficulty = City.Difficulty.HARD
	c.day = 800
	var h := _make(c, 21)
	_stats(h).disasters_enabled = enabled
	_stats(h).population = 400000
	_advance(h, 40 * GameClock.DAYS_PER_MONTH)
	return _news_count(&"disaster_started")


func test_natural_roll_waits_for_the_grace_period() -> void:
	var c := flat_city()
	_fill_houses(c, 30, 30, 30, 30)
	c.difficulty = City.Difficulty.EASY
	var h := _make(c, 21)
	_stats(h).population = 400000
	_advance(h, 24 * GameClock.DAYS_PER_MONTH)
	check_eq(_news_count(&"disaster_started"), 0, "young cities are spared")


func test_only_one_major_disaster_at_a_time() -> void:
	var c := flat_city()
	_fill_houses(c, 30, 30, 30, 30)
	var h := _make(c, 23)
	check(_request(h, &"earthquake", Vector2i(45, 45)))
	check(not _request(h, &"tornado", Vector2i(45, 45)), "second major refused")
	check(_request(h, &"fire", Vector2i(31, 31)), "fires may overlap")
	check_eq(_stats(h).active_disaster, &"earthquake")
	check(not _request(h, &"typhoon"), "unknown kind refused")


func test_dispatch_needs_an_emergency_and_respects_limits() -> void:
	var c := flat_city()
	_fill_trees(c, 30, 30, 10, 10)
	c.stamp_building(10, 10, Buildings.FIRE_STATION)
	c.stamp_building(20, 10, Buildings.FIRE_STATION)
	var h := _make(c, 29)
	var sys: DisasterSystem = h["sys"]
	check(not sys.dispatch(&"fire", Vector2i(32, 32)), "no emergency yet")
	check(_request(h, &"fire", Vector2i(32, 32)))
	check_eq(sys.crews_available(&"fire"), 2)
	check_eq(sys.crews_available(&"police"), 0)
	check_eq(sys.crews_available(&"military"), 0)
	check(sys.dispatch(&"fire", Vector2i(31, 31)))
	check(sys.dispatch(&"fire", Vector2i(33, 33)))
	check(sys.dispatch(&"fire", Vector2i(35, 35)), "third placement moves the oldest crew")
	check_eq(sys.crews().size(), 2)
	check_eq(Vector2i(sys.crews()[0]["x"], sys.crews()[0]["y"]), Vector2i(33, 33))
	check(not sys.dispatch(&"police", Vector2i(32, 32)), "no police station")
	check(not sys.dispatch(&"fire", Vector2i(-1, 5)), "off the map")


func test_crews_summary_matches_per_kind_counts() -> void:
	var c := flat_city()
	_fill_trees(c, 30, 30, 10, 10)
	var h := _make(c, 29)
	var sys: DisasterSystem = h["sys"]
	check_eq(sys.crews_summary(), {&"fire": 0, &"police": 0, &"military": 1}, "guard only")
	for i in 7:
		c.stamp_building(4 + i * 4, 4, Buildings.FIRE_STATION)
	for i in 3:
		c.stamp_building(4 + i * 4, 70, Buildings.POLICE_STATION)
	var summary := sys.crews_summary()
	check_eq(summary[&"fire"], mini(7, DisasterParams.MAX_CREWS))
	check_eq(summary[&"police"], mini(3, DisasterParams.MAX_CREWS))
	check_eq(summary[&"military"], 0)
	c.stamp_building(90, 90, Buildings.PARKING_MILITARY)
	summary = sys.crews_summary()
	check_eq(summary[&"military"], DisasterParams.MILITARY_CREWS)
	for kind in DisasterSystem.CREW_KINDS:
		check_eq(sys.crews_available(kind), int(summary[kind]), String(kind))
	check_eq(sys.crews_available(&"unknown"), 0)


func test_national_guard_when_city_has_no_crews() -> void:
	var c := flat_city()
	_fill_houses(c, 30, 30, 10, 10)
	var h := _make(c, 31)
	var sys: DisasterSystem = h["sys"]
	check(_request(h, &"earthquake", Vector2i(35, 35)))
	check(_notices.has(&"disaster"), "disaster notice raised")
	check(_notices.has(&"national_guard"), "guard offered")
	check_eq(sys.crews_available(&"military"), 1)
	check(sys.dispatch(&"military", Vector2i(35, 35)))
	check_eq(sys.crews()[0]["kind"], &"military")


func test_riot_needs_roads_and_walks_them() -> void:
	var c := flat_city()
	_fill_houses(c, 30, 30, 20, 20)
	var h := _make(c, 37)
	var sys: DisasterSystem = h["sys"]
	check(not _request(h, &"riot", Vector2i(40, 40)), "no road to riot on")
	for x in range(30, 50):
		c.building.put(x, 40, Buildings.ROAD_FIRST)
	check(_request(h, &"riot", Vector2i(40, 40)))
	check_eq(_stats(h).active_disaster, &"riot")
	check(not sys.active().is_empty())
	_advance(h, 60)
	check(sys.active().is_empty(), "riot over")
	check_eq(_news_count(&"disaster_ended"), 1)
	check(_request(h, &"mass_riots", Vector2i(40, 40)))
	_advance(h, 20)
	var damage := _count_in(c, 30, 30, 20, 20, _is_rubble) + _stats(h).active_fires
	check_gt(damage, 0, "rioters wreck and burn what they pass")


func test_police_disperse_riots() -> void:
	var c := flat_city()
	_fill_houses(c, 30, 30, 20, 20)
	for x in range(30, 50):
		c.building.put(x, 40, Buildings.ROAD_FIRST)
	for i in 4:
		c.stamp_building(10 + i * 4, 10, Buildings.POLICE_STATION)
	var h := _make(c, 67)
	var sys: DisasterSystem = h["sys"]
	check(_request(h, &"mass_riots", Vector2i(40, 40)))
	check_eq(_stats(h).active_disaster, &"mass_riots")
	check_eq(sys.crews_available(&"police"), 4)
	for i in 4:
		check(sys.dispatch(&"police", Vector2i(32 + i * 6, 40)))
	_advance(h, 12)
	check(sys.active().is_empty(), "police crews broke up the riot")
	c.police.fill(255)
	check(_request(h, &"mass_riots", Vector2i(40, 40)))
	_advance(h, 20)
	check(sys.active().is_empty(), "strong police coverage disperses riots on its own")


func test_plane_crash_hits_its_target() -> void:
	var c := flat_city()
	_fill_houses(c, 30, 30, 40, 40)
	var h := _make(c, 41)
	var sys: DisasterSystem = h["sys"]
	check(_request(h, &"plane_crash", Vector2i(50, 50)))
	check_eq(sys.entities()[0]["kind"], &"plane")
	_advance(h, 30)
	check(Buildings.is_rubble(c.building_at(50, 50)), "impact site wrecked")
	check(Buildings.is_rubble(c.building_at(51, 51)))
	check_eq(sys.entities().size(), 0)
	check(sys.active().is_empty())


func test_volcano_raises_a_cone() -> void:
	var c := flat_city()
	_fill_houses(c, 50, 50, 20, 20)
	var h := _make(c, 43)
	check(_request(h, &"volcano", Vector2i(60, 60)))
	check_eq(c.ground_height(60, 60), 9)
	check_eq(c.ground_height(63, 60), 6)
	check_eq(c.ground_height(70, 60), 4)
	check_eq(c.building_at(60, 60), Buildings.NONE, "vent cleared")
	check_eq(c.building_at(62, 62), Buildings.NONE, "slope cleared")
	check_eq(c.building_at(53, 53), Buildings.RES_1X1_FIRST, "beyond the foot of the cone untouched")
	check(not c.is_flat(61, 60), "slopes recomputed")
	_advance(h, 15)
	check(h["sys"].active().is_empty())


func test_volcano_keeps_a_lattice_city_in_sync() -> void:
	var c := flat_city()
	TerrainEditor.new(c)
	_fill_houses(c, 50, 50, 20, 20)
	var h := _make(c, 43)
	check(_request(h, &"volcano", Vector2i(60, 60)))
	var s: TerrainSurface = c.terrain_surface
	check_eq(c.ground_height(60, 60), 9)
	check_eq(s.tile_base(60, 60), 9, "the lattice rose with the vent")
	check_gt(c.ground_height(63, 60), 4, "the cone spreads around the vent")
	check_eq(c.building_at(60, 60), Buildings.NONE, "vent cleared")
	check_eq(c.building_at(53, 53), Buildings.RES_1X1_FIRST, "beyond the foot of the cone untouched")
	var mismatched := 0
	for y in City.HEIGHT:
		for x in City.WIDTH:
			if s.tile_base(x, y) != c.ground_height(x, y) or s.tile_code(x, y) != c.terrain.at(x, y):
				mismatched += 1
			elif c.building_at(x, y) == Buildings.RES_1X1_FIRST and not s.is_tile_flat(x, y):
				mismatched += 1
	check_eq(mismatched, 0, "every tile matches the lattice, and no house stands on moved ground")
	var loaded: City = SaveFormat.decode_city(SaveFormat.encode_city(c))["city"]
	check(loaded != null)
	if loaded == null:
		return
	check_eq(loaded.altitude.data, c.altitude.data, "the cone survives a save")
	check_eq(loaded.terrain.data, c.terrain.data)
	check_eq((loaded.terrain_surface as TerrainSurface).vertices, s.vertices, "saved vertices carry the cone")


func test_untargeted_volcano_raises_terrain_below_a_capped_summit() -> void:
	var city := flat_city(20000, City.ALT_MASK - DisasterParams.VOLCANO_RISE)
	var surface := TerrainSurface.from_city(city)
	var summit := Vector2i(60, 60)
	var pins := {}
	for vertex: Vector2i in TerrainSurface.tile_vertices(summit.x, summit.y):
		surface.set_vertex(vertex.x, vertex.y, City.ALT_MASK)
		pins[vertex] = true
	surface.normalize(Rect2i(summit, Vector2i.ONE), pins)
	surface.project(city)
	check_eq(city.ground_height(summit.x, summit.y), City.ALT_MASK)
	var before := city.altitude.data.duplicate()
	var sim := make_simulation(city)
	var dirty: Array[Rect2i] = []
	sim.map_changed.connect(func(rect: Rect2i) -> void: dirty.append(rect))
	check(sim.request_disaster(&"volcano"), "the menu request starts an eruption")
	var disasters := sim.get_system(&"disasters") as DisasterSystem
	var vent := disasters.emergency_target()
	check(vent != summit and city.in_bounds(vent.x, vent.y), "the vent has room to rise")
	if city.in_bounds(vent.x, vent.y):
		var old_height := before[vent.y * City.WIDTH + vent.x] & City.ALT_MASK
		check_eq(surface.tile_base(vent.x, vent.y) - old_height, DisasterParams.VOLCANO_RISE)
		check_eq(city.ground_height(vent.x, vent.y), surface.tile_base(vent.x, vent.y))
		check(not dirty.is_empty() and dirty[0].has_point(vent), "the view is notified of the raised terrain")
	sim.free()


func test_volcano_refuses_a_site_without_room_to_rise() -> void:
	var city := flat_city(20000, City.ALT_MASK)
	var h := _make(city, 43)
	var before := city.altitude.data.duplicate()
	check(not _request(h, &"volcano", Vector2i(60, 60)))
	check(not _request(h, &"volcano"), "there is no alternate vent on this map")
	check_eq(city.altitude.data, before)
	check(h.sys.active().is_empty())
	check_eq(_news_count(&"disaster_started"), 0)


func test_plant_and_industry_preconditions() -> void:
	var c := flat_city()
	_fill_houses(c, 30, 30, 10, 10)
	var h := _make(c, 47)
	var sys: DisasterSystem = h["sys"]
	check(not _request(h, &"microwave"))
	check(not _request(h, &"chemical_spill"))
	check(not _request(h, &"hazard"), "no pollution, no accident")
	check(not _request(h, &"flood"), "no shoreline, no flood")
	c.stamp_building(60, 60, Buildings.MICROWAVE_PLANT)
	check(_request(h, &"microwave"))
	check_eq(sys.entities()[0]["kind"], &"beam")
	_advance(h, 20)
	check(sys.active().is_empty())
	c.stamp_building(20, 20, Buildings.IND_1X1_FIRST, Zones.IND_LOW)
	check(_request(h, &"chemical_spill"))
	check_eq(c.building_at(20, 20), Buildings.CONTAMINATION)
	_advance(h, 20)
	check(_request(h, &"hazard", Vector2i(35, 35)), "a requested point is enough")
	check_eq(c.building_at(35, 35), Buildings.CONTAMINATION)
	_advance(h, 5)
	check(_request(h, &"monster", Vector2i(35, 35)))
	check_eq(sys.entities()[0]["kind"], &"monster")
	_advance(h, 80)
	check(sys.active().is_empty(), "monster left")


func test_hurricane_brings_wind_then_flood() -> void:
	var c := flat_city()
	_water_columns(c, 70, 73)
	_fill_houses(c, 40, 30, 30, 30)
	var h := _make(c, 71)
	var sys: DisasterSystem = h["sys"]
	check(_request(h, &"hurricane", Vector2i(69, 45)))
	check_eq(sys.entities().size(), 1, "the storm has an eye")
	var start: Vector2i = sys.entities()[0].pos
	_advance(h, 10)
	check_eq(sys.entities().size(), 1, "the eye is still crossing the map")
	check_ne(sys.entities()[0].pos, start, "the eye moves as days advance")
	check_gt(c.flood_overlay.size(), 0, "storm surge floods the shore")
	check_gt(_count_in(c, 40, 30, 30, 30, _is_rubble), 0, "wind damage")
	_advance(h, 80)
	check(sys.active().is_empty(), "storm over")
	check(sys.entities().is_empty(), "the eye is gone")
	check_eq(c.flood_overlay.size(), 0)


func test_hurricane_can_make_landfall_where_surge_cannot_reach() -> void:
	var c := flat_city(20000, 8)
	_water_columns(c, 63, 64)
	var h := _make(c, 71)
	check(_request(h, &"hurricane", Vector2i(62, 64)), "the storm can make landfall on high ground")
	_advance(h, 10)
	check(h.sys.is_emergency(), "the storm is still crossing the map")
	check(c.flood_overlay.is_empty(), "the high banks keep the surge out")


func test_hurricane_spares_neighborhoods_far_from_its_track() -> void:
	var c := flat_city()
	_water_columns(c, 63, 64)
	var neighborhoods := [Vector2i(8, 8), Vector2i(108, 8), Vector2i(8, 108), Vector2i(108, 108)]
	for at: Vector2i in neighborhoods:
		_fill_houses(c, at.x, at.y, 10, 10)
	_fill_houses(c, 50, 59, 10, 10)
	var h := _make(c, 71)
	check(_request(h, &"hurricane", Vector2i(62, 64)))
	_advance(h, 20)
	for at: Vector2i in neighborhoods:
		check_eq(_count_in(c, at.x, at.y, 10, 10, _is_rubble), 0, "the storm passes the neighborhood at %s by" % at)
	var damage := _count_in(c, 50, 59, 10, 10, _is_rubble)
	check_gt(damage, 0, "wind wrecks the neighborhood under the storm's path")
	check_lt(damage, 100, "some homes survive even there")


func test_hurricane_surge_stays_with_the_storm() -> void:
	var c := flat_city()
	_water_columns(c, 63, 64)
	var h := _make(c, 71)
	check(_request(h, &"hurricane", Vector2i(62, 64)))
	_advance(h, 10)
	check_gt(c.flood_overlay.size(), 0, "the shore floods where the storm crosses it")
	var north := false
	var south := false
	for tile: Vector2i in c.flood_overlay:
		north = north or tile.y < 24
		south = south or tile.y >= 104
	check(not north, "the northern shore stays dry far from the storm")
	check(not south, "the southern shore stays dry far from the storm")


func test_hurricane_damage_depends_on_where_it_lands() -> void:
	var c := flat_city()
	_water_columns(c, 63, 64)
	_fill_houses(c, 20, 5, 40, 35)
	_fill_houses(c, 20, 85, 40, 35)
	var other := c.duplicate_city()
	var north := _make(c, 71)
	var middle := _make(other, 71)
	check(_request(north, &"hurricane", Vector2i(62, 8)))
	check(_request(middle, &"hurricane", Vector2i(62, 64)))
	_advance(north, 10)
	_advance(middle, 10)
	check(c.building.data != other.building.data, "wind damage follows the storm")
	check(c.flood_overlay != other.flood_overlay, "the surge follows the storm")


func test_saved_hurricane_keeps_its_older_eye_and_keeps_flooding() -> void:
	var c := flat_city()
	_water_columns(c, 63, 64)
	var h := _make(c, 71)
	var sys: DisasterSystem = h.sys
	check(_request(h, &"hurricane", Vector2i(62, 64)))
	var legacy := sys.save()
	legacy.entities = [{"kind": "hurricane", "x": 59, "y": 64, "frame": 3,
		"heading": 6, "tx": 50, "ty": 64}]
	sys.load(legacy)
	check_eq(sys.entities().size(), 1, "loading an older storm restores its eye")
	check_eq(sys.entities()[0].pos, Vector2i(59, 64))
	_advance(h, 10)
	check(sys.is_emergency(), "the loaded storm continues")
	check_gt(c.flood_overlay.size(), 0, "the storm produces surge after reloading")
	_advance(h, 100)
	check(not sys.is_emergency(), "the loaded storm ends")
	check(sys.entities().is_empty(), "its eye is gone")


func test_advisor_reports_needs() -> void:
	var c := flat_city()
	_fill_houses(c, 30, 30, 10, 10)
	var h := _make(c, 53)
	var sys: DisasterSystem = h["sys"]
	_stats(h).population = 5000
	_stats(h).power_demand = 100
	_stats(h).power_capacity = 0
	_advance(h, GameClock.DAYS_PER_MONTH)
	var advice := sys.advice()
	check_eq(advice[0], &"needs_power")
	check(advice.has(&"needs_police"))
	check(advice.has(&"needs_fire_protection"))
	check(advice.has(&"needs_hospital"))
	check(not advice.has(&"needs_seaport"), "too small for a seaport")
	check_eq(_news_count(&"advisor_need"), 1)
	check_eq(_news[0]["args"]["need"], "needs_power")
	c.stamp_building(10, 10, Buildings.POLICE_STATION)
	_stats(h).power_capacity = 1000
	_advance(h, GameClock.DAYS_PER_MONTH)
	advice = sys.advice()
	check(not advice.has(&"needs_power"))
	check(not advice.has(&"needs_police"))


func test_contamination_clears_over_years() -> void:
	var c := flat_city()
	for y in range(40, 50):
		for x in range(40, 50):
			c.building.put(x, y, Buildings.CONTAMINATION)
	var h := _make(c, 59)
	_advance(h, GameClock.DAYS_PER_YEAR * 3)
	var left := _count_in(c, 40, 40, 10, 10, func(id: int) -> bool: return id == Buildings.CONTAMINATION)
	check_lt(left, 100, "some ground recovered")
	check_gt(left, 20, "but it lingers for years")


func test_save_load_round_trip_mid_disaster() -> void:
	var c := flat_city()
	_fill_houses(c, 30, 30, 40, 40)
	_water_columns(c, 80, 83)
	c.stamp_building(10, 10, Buildings.FIRE_STATION)
	var sim := make_simulation(c, 17)
	var sys := sim.get_system(&"disasters") as DisasterSystem
	check(sim.request_disaster(&"tornado", Vector2i(50, 50)))
	check(sim.request_disaster(&"fire", Vector2i(35, 35)))
	sim.advance_days(2)
	check(sys.dispatch(&"fire", Vector2i(36, 36)))
	var snapshot := sim.snapshot()
	var c2 := c.duplicate_city()
	var sim2 := make_simulation(c2, 1)
	sim2.restore(snapshot)
	var sys2 := sim2.get_system(&"disasters") as DisasterSystem
	check_eq(sys2.save(), sys.save(), "state restored")
	check_eq(sys2.fires(), sys.fires())
	check_eq(sys2.entities(), sys.entities())
	check_eq(sys2.crews(), sys.crews())
	check_eq(sim2.stats.active_disaster, &"tornado")
	check_eq(sim2.stats.active_fires, sim.stats.active_fires)
	sim.advance_days(6)
	sim2.advance_days(6)
	check(c.building.data == c2.building.data, "both cities evolve the same way")
	check_eq(sys2.save(), sys.save(), "state stays in step")


func test_requested_fire_makes_the_paper_after_the_last_flame() -> void:
	var c := flat_city()
	var at := Vector2i(20, 20)
	_fill_houses(c, at.x, at.y, 1, 1)
	var sim := make_simulation(c, 17)
	var notices: Array[StringName] = []
	sim.notice_raised.connect(func(kind: StringName, _payload: Dictionary) -> void: notices.append(kind))
	check(sim.request_disaster(&"fire", at))
	check(notices.has(&"disaster"), "the fire raises the emergency alert immediately")
	check(not notices.has(&"newspaper"), "the paper waits while the fire is burning")
	for day in 15:
		if sim.stats.active_fires == 0:
			break
		sim.advance_day()
	check_eq(sim.stats.active_fires, 0)
	check_eq(notices.count(&"newspaper"), 1)
	var issue: Dictionary = sim.get_system(&"newspaper").call("latest_issue")
	check(not issue.is_empty(), "the fire has an extra edition after it ends")
	if issue.is_empty():
		return
	check_eq(issue["stories"][0]["kind"], "disaster_ended")
	var body: String = issue["stories"][0]["body"]
	check(body.contains("the northwest corner"), body)
	check(body.contains("1 tile") if _is_rubble(c.building_at(at.x, at.y)) else body.contains("no destruction"), body)


func test_flood_survives_save_and_load() -> void:
	var c := flat_city()
	_water_columns(c, 60, 63)
	var sim := make_simulation(c, 19)
	check(sim.request_disaster(&"flood", Vector2i(58, 40)))
	sim.advance_days(5)
	var snapshot := sim.snapshot()
	var c2 := c.duplicate_city()
	c2.flood_overlay.clear()
	var sim2 := make_simulation(c2, 1)
	sim2.restore(snapshot)
	check_eq(c2.flood_overlay, c.flood_overlay, "overlay rebuilt on load")
	sim.advance_days(70)
	sim2.advance_days(70)
	check_eq(c.flood_overlay.size(), 0)
	check_eq(c2.flood_overlay.size(), 0)
	var flood_recaps: Array[Dictionary] = []
	for issue: Dictionary in sim2.stats.newspaper_archive:
		for story: Dictionary in issue.stories:
			if story.kind == "disaster_ended":
				flood_recaps.append(story)
	check_eq(flood_recaps.size(), 1, "the restored flood gets one recap")
	if flood_recaps.size() == 1:
		check(String(flood_recaps[0].body).contains("Floodwater reached"), "the recap describes the flood's reach")


## Every menu kind must start with its physical ingredients, change state,
## survive JSON restoration and terminate without leaving crews or entities.
func test_all_sixteen_kinds_progress_restore_and_finish() -> void:
	for kind: StringName in DisasterParams.KINDS:
		var city := flat_city()
		_fill_houses(city, 35, 35, 24, 24)
		for x in range(32, 64): city.building.put(x, 40, Buildings.ROAD_FIRST)
		_water_columns(city, 65, 68)
		city.stamp_building(15, 15, Buildings.NUCLEAR_PLANT)
		city.stamp_building(22, 15, Buildings.MICROWAVE_PLANT)
		city.stamp_building(45, 45, Buildings.IND_1X1_FIRST, Zones.IND_LOW)
		city.pollution.fill(200)
		var fixture := _make(city, 17)
		_news.clear()
		_stats(fixture).disasters_enabled = false
		var sys: DisasterSystem = fixture.sys
		var at := Vector2i(48, 48)
		if kind in [&"riot", &"mass_riots"]: at = Vector2i(48, 40)
		check(_request(fixture, kind, at), "%s starts" % kind)
		check(sys.is_emergency(), "%s enters emergency state" % kind)
		var started := sys.save()
		_advance(fixture, 3)
		check_ne(sys.save(), started, "%s advances" % kind)
		var path := "user://test_disaster_continuation.sc2d"
		check_eq(SaveFormat.save(path, city, {"systems": {"disasters": sys.save()}}), OK)
		var native := SaveFormat.load(path)
		check(native.ok, "native disaster fixture reloads")
		var restored := _make(native.city, 17)
		var ctx: SimContext = fixture.ctx
		var other: SimContext = restored.ctx
		other.rng.set_state(ctx.rng.state())
		other.clock.day = ctx.clock.day
		other.stats.disasters_enabled = false
		var sys2: DisasterSystem = restored.sys
		sys2.load(native.snapshot.systems.disasters)
		var pre_restore_news := _news.duplicate()
		_advance(fixture, 5)
		var original_news := _news.duplicate()
		_news = pre_restore_news
		_advance(restored, 5)
		check_eq(_news, original_news, "%s restored reports match" % kind)
		check_eq(sys2.save(), sys.save(), "%s restored continuation matches" % kind)
		check_eq(SaveFormat.encode_city(other.city), SaveFormat.encode_city(city), "%s damage continuation matches" % kind)
		_advance(restored, 300)
		check(not sys2.is_emergency(), "%s ends" % kind)
		check(sys2.entities().is_empty() and sys2.crews().is_empty(), "%s releases transient records" % kind)
		var recaps := _news.filter(func(story: Dictionary) -> bool:
			return story.kind == &"disaster_ended" and story.args.kind == String(kind))
		check_eq(recaps.size(), 1, "%s has one completion report" % kind)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


## Tsawhawbitts walks: one tile a day, never turning more than an eighth-turn
## at a time, into the city, around it, and back out toward the desert.
func test_tsawhawbitts_walks_in_steady_strides_and_walks_away() -> void:
	var c := flat_city()
	_fill_houses(c, 50, 50, 28, 28)
	var h := _make(c, 23)
	var sys: DisasterSystem = h["sys"]
	_stats(h).disasters_enabled = false
	var target := Vector2i(64, 64)
	check(_request(h, &"monster", target))
	var e: Dictionary = sys.entities()[0]
	var pos := Vector2i(int(e.x), int(e.y))
	var heading := int(e.heading)
	check(maxi(absi(pos.x - target.x), absi(pos.y - target.y)) <= DisasterParams.MONSTER_APPROACH_DISTANCE,
		"walks in from the desert nearby rather than from across the map")
	var arrived := false
	var days := 0
	while not sys.entities().is_empty() and days < 200:
		_advance(h, 1)
		days += 1
		if sys.entities().is_empty():
			break
		e = sys.entities()[0]
		var next := Vector2i(int(e.x), int(e.y))
		check(maxi(absi(next.x - pos.x), absi(next.y - pos.y)) == 1, "one steady stride a day")
		check(posmod(int(e.heading) - heading, 8) in [0, 1, 7], "turns at most an eighth-turn a day")
		if maxi(absi(next.x - target.x), absi(next.y - target.y)) <= DisasterParams.MONSTER_HOVER_RADIUS:
			arrived = true
		pos = next
		heading = int(e.heading)
	check(arrived, "reaches the city")
	check(sys.entities().is_empty(), "walks away in the end")
	check_lt(days, DisasterParams.MONSTER_DAYS + DisasterParams.MONSTER_LEAVE_DAYS + 2, "does not linger forever")
	check(sys.active().is_empty(), "the disaster is over once it has gone")
	check_gt(_count_in(c, 50, 50, 28, 28, _is_rubble), 0, "it leaves a trail of wreckage")


func test_fire_dispatch_is_free_while_treasury_is_in_deficit() -> void:
	var city := flat_city(-1)
	city.stamp_building(40, 40, Buildings.FIRE_STATION)
	city.stamp_building(50, 50, Buildings.RES_1X1_FIRST)
	var sim := make_simulation(city)
	var target := Vector2i(50, 50)
	check(sim.request_disaster(&"fire", target))
	var builder := Builder.new(city, sim.stats, sim)
	check(builder.apply(Tools.Kind.DISPATCH_FIRE, target).applied)
	check_eq(sim.get_system(&"disasters").crews().size(), 1)
	check_eq(city.funds, -1)
	check_eq(builder.apply(Tools.Kind.ROAD, Vector2i(64, 64)).reason, Builder.REASON_FUNDS)
	sim.free()


func test_flooded_station_can_be_rebuilt_after_water_recedes() -> void:
	var city := flat_city()
	city.founded_year = 2000
	var h := _make(city, 12345)
	var builder := Builder.new(city, h.ctx.stats)
	var station := Vector2i(45, 45)
	check(builder.apply(Tools.Kind.SUBWAY_STATION, station).applied)
	city.terrain.put(45, 46, Terrain.SURFACE)
	check(_request(h, &"flood", station))
	for day in 31:
		h.sys.daily(h.ctx)
	check_eq(city.building_at(45, 45), Buildings.NONE)
	check_eq(city.underground.atv(station), Underground.NONE)
	check(builder.apply(Tools.Kind.SUBWAY_STATION, station).applied)


func test_stranded_station_links_can_be_dug_up_or_reused() -> void:
	var city := flat_city()
	city.founded_year = 2000
	var builder := Builder.new(city, CityStats.new())
	var tile := Vector2i(45, 45)
	city.underground.put(tile.x, tile.y, Underground.STATION_LINK)
	check(QueryPanel.describe(city, null, tile, true)._demolishable)
	check(builder.apply(Tools.Kind.BULLDOZE, tile, tile, {"underground":true}).applied)
	check_eq(city.underground.atv(tile), Underground.NONE)
	city.underground.put(tile.x, tile.y, Underground.STATION_LINK)
	check(builder.apply(Tools.Kind.SUBWAY_STATION, tile).applied)
	check(not QueryPanel.describe(city, null, tile, true)._demolishable)
	check(not builder.apply(Tools.Kind.BULLDOZE, tile, tile, {"underground":true}).applied)


func test_wreck_only_damages_members_and_preserves_buried_networks() -> void:
	var city := flat_city()
	var h := _make(city, 12345)
	city.stamp_building(60, 60, Buildings.FIRE_STATION)
	city.building.put(61, 61, Buildings.ROAD_FIRST)
	city.flags.put(61, 61, TileFlags.POWERED)
	city.underground.put(60, 60, Underground.PIPE_FIRST)
	city.underground.put(61, 60, Underground.SUBWAY_FIRST)
	check_eq(city.footprint_tiles(60, 60).size(), 8)
	check_eq(h.sys._wreck(h.ctx, 60, 60), 8)
	check_eq(city.building_at(61, 61), Buildings.ROAD_FIRST)
	check_eq(city.flags.at(61, 61), TileFlags.POWERED)
	check_eq(city.underground.at(60, 60), Underground.PIPE_FIRST)
	check_eq(city.underground.at(61, 60), Underground.SUBWAY_FIRST)
