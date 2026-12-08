# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.
extends "res://tests/test_case.gd"

## The ground the included cities' water recipes may build on: open ground,
## empty zoned lots and flat ground under natural trees, and nothing else.

const WaterTool := preload("res://tools/bundled_city_water.gd")


func _modern_city() -> City:
	var city := flat_city()
	city.founded_year = 2000
	return city


static func _problem(city: City, at: Vector2i, size: Vector2i = Vector2i.ONE) -> String:
	var tiles: Array[Vector2i] = []
	for dy in size.y:
		for dx in size.x:
			tiles.append(at + Vector2i(dx, dy))
	return WaterTool._site_problem(city, tiles)


func test_waterworks_may_stand_on_open_ground_and_on_empty_zoned_lots() -> void:
	var city := _modern_city()
	check_eq(_problem(city, Vector2i(10, 10)), "", "open ground")
	var x := 20
	for kind: int in [Zones.RES_LOW, Zones.RES_HIGH, Zones.COM_LOW, Zones.COM_HIGH, Zones.IND_HIGH, Zones.AIRPORT]:
		city.zone.put(x, 20, Zones.make(kind))
		check_eq(_problem(city, Vector2i(x, 20)), "", "empty %s lot" % Zones.NAMES[kind])
		x += 2
	for at: Vector2i in [Vector2i(40, 40), Vector2i(41, 40), Vector2i(40, 41), Vector2i(41, 41)]:
		city.zone.put(at.x, at.y, Zones.make(Zones.COM_LOW))
	check_eq(_problem(city, Vector2i(40, 40), Vector2i(2, 2)), "", "a block of empty lots")
	city.zone.put(60, 60, Zones.make(Zones.RES_LOW))
	check_eq(_problem(city, Vector2i(59, 60), Vector2i(2, 1)), "", "open ground beside an empty lot")


func test_the_construction_tools_build_on_an_empty_lot() -> void:
	var city := _modern_city()
	var builder := Builder.new(city, CityStats.new())
	city.zone.put(30, 30, Zones.make(Zones.RES_LOW))
	check_eq(_problem(city, Vector2i(30, 30)), "", "the empty lot is offered")
	var pump: Dictionary = builder.apply(Tools.Kind.WATER_PUMP, Vector2i(30, 30), Vector2i(30, 30), {"proceed": true})
	check(bool(pump.get("applied", false)), "a pump is built on the empty lot: %s" % pump.get("reason", ""))
	check_eq(city.building_at(30, 30), Buildings.WATER_PUMP, "the pump stands on the lot")
	check_ne(_problem(city, Vector2i(30, 30)), "", "the lot is taken once the pump stands on it")
	for at: Vector2i in [Vector2i(50, 50), Vector2i(51, 50), Vector2i(50, 51), Vector2i(51, 51)]:
		city.zone.put(at.x, at.y, Zones.make(Zones.COM_LOW))
	var plant: Dictionary = builder.apply(Tools.Kind.WATER_TREATMENT, Vector2i(50, 50), Vector2i(50, 50), {"proceed": true})
	check(bool(plant.get("applied", false)), "a treatment plant is built on four empty lots: %s" % plant.get("reason", ""))
	check_eq(city.building_at(51, 51), Buildings.WATER_TREATMENT, "the plant covers the block")


func test_waterworks_may_not_take_ground_that_holds_anything() -> void:
	var city := _modern_city()
	var builder := Builder.new(city, CityStats.new())
	city.zone.put(10, 10, Zones.make(Zones.RES_LOW))
	city.building.put(10, 10, Buildings.RES_1X1_FIRST)
	check(_problem(city, Vector2i(10, 10)).contains("holds"), "a developed lot")
	city.building.put(12, 10, Buildings.RES_1X1_FIRST)
	check(_problem(city, Vector2i(12, 10)).contains("holds"), "a building on unzoned ground")
	city.zone.put(14, 10, Zones.make(Zones.COM_LOW))
	city.building.put(14, 10, Buildings.TREES_1)
	check(_problem(city, Vector2i(14, 10)).contains("holds"), "a tree on a zoned lot")
	city.building.put(16, 10, Buildings.SMALL_PARK)
	check(_problem(city, Vector2i(16, 10)).contains("holds"), "a pocket park")
	check(bool(builder.apply(Tools.Kind.ROAD, Vector2i(20, 20), Vector2i(24, 20)).get("applied", false)), "a street is laid")
	check(_problem(city, Vector2i(22, 20)).contains("holds"), "a street")
	check(bool(builder.apply(Tools.Kind.RAIL, Vector2i(20, 24), Vector2i(24, 24)).get("applied", false)), "a railroad is laid")
	check(_problem(city, Vector2i(22, 24)).contains("holds"), "a railroad")
	check(bool(builder.apply(Tools.Kind.POWER_LINE, Vector2i(20, 28), Vector2i(24, 28)).get("applied", false)), "a power line is laid")
	check(_problem(city, Vector2i(22, 28)).contains("holds"), "a power line")
	for at: Vector2i in [Vector2i(40, 40), Vector2i(41, 40), Vector2i(40, 41), Vector2i(41, 41)]:
		city.zone.put(at.x, at.y, Zones.make(Zones.IND_HIGH))
	city.building.put(41, 41, Buildings.RES_1X1_FIRST)
	check(_problem(city, Vector2i(40, 40), Vector2i(2, 2)).contains("holds"), "a block with one developed lot")
	check(bool(builder.apply(Tools.Kind.PLACE_WATER, Vector2i(50, 50)).get("applied", false)), "water is placed")
	check(city.is_water(50, 50), "the tile is water")
	check(_problem(city, Vector2i(50, 50)).contains("water"), "open water")
	city.zone.put(50, 50, Zones.make(Zones.SEAPORT))
	check(_problem(city, Vector2i(50, 50)).contains("water"), "zoned water")
	check(_problem(city, Vector2i(City.WIDTH, 5)).contains("outside"), "a tile outside the city")


func test_waterworks_may_stand_on_flat_ground_under_natural_trees() -> void:
	var city := _modern_city()
	var x := 10
	for trees: int in range(Buildings.TREES_1, Buildings.TREES_7 + 1):
		city.building.put(x, 10, trees)
		check_eq(_problem(city, Vector2i(x, 10)), "", Buildings.display_name(trees))
		x += 2
	for at: Vector2i in [Vector2i(40, 40), Vector2i(41, 40), Vector2i(40, 41)]:
		city.building.put(at.x, at.y, Buildings.TREES_1 + 3)
	check_eq(_problem(city, Vector2i(40, 40), Vector2i(2, 2)), "", "a block of trees and open ground")
	city.zone.put(41, 41, Zones.make(Zones.RES_LOW))
	check_eq(_problem(city, Vector2i(40, 40), Vector2i(2, 2)), "", "a block of trees and an empty lot")


func test_the_construction_tools_clear_natural_trees_and_build() -> void:
	var city := _modern_city()
	var builder := Builder.new(city, CityStats.new())
	city.building.put(30, 30, Buildings.TREES_1)
	var pump: Dictionary = builder.apply(Tools.Kind.WATER_PUMP, Vector2i(30, 30), Vector2i(30, 30), {"proceed": true})
	check(bool(pump.get("applied", false)), "a pump is built where a palm stood: %s" % pump.get("reason", ""))
	check_eq(city.building_at(30, 30), Buildings.WATER_PUMP, "the pump replaces the palm")
	for at: Vector2i in [Vector2i(50, 50), Vector2i(51, 50), Vector2i(50, 51), Vector2i(51, 51)]:
		city.building.put(at.x, at.y, Buildings.TREES_7)
	var plant: Dictionary = builder.apply(Tools.Kind.WATER_TREATMENT, Vector2i(50, 50), Vector2i(50, 50), {"proceed": true})
	check(bool(plant.get("applied", false)), "a treatment plant is built in a grove: %s" % plant.get("reason", ""))
	check_eq(city.building_at(51, 51), Buildings.WATER_TREATMENT, "the plant covers the block")
	for line_x in range(60, 64):
		city.building.put(line_x, 60, Buildings.TREES_1 + 1)
	check(bool(builder.apply(Tools.Kind.POWER_LINE, Vector2i(60, 60), Vector2i(63, 60)).get("applied", false)), "a power line is run through trees")
	check(NetworkShapes.is_plain_power(city.building_at(62, 60)), "the line replaces the trees")
	city.building.put(70, 70, Buildings.SMALL_PARK)
	var park: Dictionary = builder.apply(Tools.Kind.WATER_PUMP, Vector2i(70, 70), Vector2i(70, 70), {"proceed": true})
	check(not bool(park.get("applied", false)), "the construction tools leave a pocket park alone")
	check_eq(city.building_at(70, 70), Buildings.SMALL_PARK, "the pocket park stands")


func test_waterworks_may_not_take_parks_sloped_trees_or_trees_on_lots() -> void:
	var city := _modern_city()
	city.building.put(10, 10, Buildings.SMALL_PARK)
	check(_problem(city, Vector2i(10, 10)).contains("holds Pocket Park"), "a pocket park")
	city.building.put(12, 10, Buildings.LARGE_PARK)
	check(_problem(city, Vector2i(12, 10)).contains("holds"), "a large park")
	for slope: int in [Terrain.SLOPE_W, Terrain.SLOPE_N, Terrain.SLOPE_E, Terrain.SLOPE_S, Terrain.CORNER_NW, Terrain.VALLEY_SE]:
		city.terrain.put(20, 20, slope)
		city.building.put(20, 20, Buildings.TREES_1 + 2)
		check(_problem(city, Vector2i(20, 20)).contains("slope"), "trees on sloped ground (%d)" % slope)
	city.building.put(30, 30, Buildings.TREES_1)
	city.building.put(31, 30, Buildings.TREES_1)
	city.terrain.put(31, 30, Terrain.SLOPE_E)
	check(_problem(city, Vector2i(30, 30), Vector2i(2, 1)).contains("slope"), "a run of trees that ends on a slope")
	city.zone.put(40, 40, Zones.make(Zones.COM_LOW))
	city.building.put(40, 40, Buildings.TREES_1)
	check(_problem(city, Vector2i(40, 40)).contains("holds"), "trees on a zoned lot")
	for at: Vector2i in [Vector2i(50, 50), Vector2i(51, 50), Vector2i(50, 51)]:
		city.building.put(at.x, at.y, Buildings.TREES_7)
	city.building.put(51, 51, Buildings.SMALL_PARK)
	check(_problem(city, Vector2i(50, 50), Vector2i(2, 2)).contains("holds Pocket Park"), "a grove with a pocket park in it")


func test_a_recipe_is_completed_from_what_the_city_already_holds() -> void:
	var city := _modern_city()
	var builder := Builder.new(city, CityStats.new())
	var pipe_run := [10, 20, 19, 20]
	check_eq(WaterTool._unlaid(city, "pipes", pipe_run), [[Vector2i(10, 20), Vector2i(19, 20)]], "nothing laid yet")
	check(bool(builder.apply(Tools.Kind.WATER_PIPE, Vector2i(13, 20), Vector2i(15, 20)).get("applied", false)), "part of the main is laid")
	check_eq(WaterTool._unlaid(city, "pipes", pipe_run),
		[[Vector2i(10, 20), Vector2i(12, 20)], [Vector2i(16, 20), Vector2i(19, 20)]], "the laid stretch is left out")
	check(bool(builder.apply(Tools.Kind.WATER_PIPE, Vector2i(10, 20), Vector2i(19, 20)).get("applied", false)), "the main is finished")
	check_eq(WaterTool._unlaid(city, "pipes", pipe_run), [], "a finished main needs nothing")
	var line_run := [30, 40, 30, 34]
	check_eq(WaterTool._unlaid(city, "power_lines", line_run), [[Vector2i(30, 34), Vector2i(30, 40)]], "a run is read from its low end")
	check(bool(builder.apply(Tools.Kind.POWER_LINE, Vector2i(30, 34), Vector2i(30, 36)).get("applied", false)), "part of the line is run")
	check_eq(WaterTool._unlaid(city, "power_lines", line_run), [[Vector2i(30, 37), Vector2i(30, 40)]], "the standing line is left out")
	check_eq(WaterTool._unlaid(city, "pipes", line_run), [[Vector2i(30, 34), Vector2i(30, 40)]], "a power line is not a main")
	var recipe := {"pumps": [[50, 50], [52, 50]], "treatment": [[60, 60]]}
	check_eq(WaterTool._standing(city, recipe), 0, "no facility stands yet")
	check(bool(builder.apply(Tools.Kind.WATER_PUMP, Vector2i(50, 50), Vector2i(50, 50), {"proceed": true}).get("applied", false)), "a pump is built")
	check(bool(builder.apply(Tools.Kind.WATER_TREATMENT, Vector2i(60, 60), Vector2i(60, 60), {"proceed": true}).get("applied", false)), "a plant is built")
	check_eq(WaterTool._standing(city, recipe), 2, "two of the three facilities stand")


func test_a_recipe_of_mains_alone_is_held_once_its_mains_are_laid() -> void:
	var city := _modern_city()
	var builder := Builder.new(city, CityStats.new())
	var mains := {"pipes": [[10, 20, 19, 20], [19, 21, 19, 24]]}
	check(not WaterTool._held(city, mains), "nothing is laid yet")
	check(bool(builder.apply(Tools.Kind.WATER_PIPE, Vector2i(10, 20), Vector2i(19, 20)).get("applied", false)), "the first main is laid")
	check(not WaterTool._held(city, mains), "one main is still to lay")
	check(bool(builder.apply(Tools.Kind.WATER_PIPE, Vector2i(19, 21), Vector2i(19, 24)).get("applied", false)), "the second main is laid")
	check(WaterTool._held(city, mains), "a city that holds every listed main is left alone")
	var with_pump := {"pumps": [[30, 30]], "pipes": [[10, 20, 19, 20]]}
	check(not WaterTool._held(city, with_pump), "a listed pump is still to build")
	check(bool(builder.apply(Tools.Kind.WATER_PUMP, Vector2i(30, 30), Vector2i(30, 30), {"proceed": true}).get("applied", false)), "the pump is built")
	check(WaterTool._held(city, with_pump), "pump and main both stand")
	check(not WaterTool._held(city, {}), "a recipe that lists nothing is never held")


static func _named(at: Array[Vector2i]) -> Dictionary:
	var out := {}
	for t in at: out[t] = true
	return out


func test_a_pocket_park_may_be_taken_only_when_the_recipe_names_it() -> void:
	var city := _modern_city()
	city.building.put(10, 10, Buildings.SMALL_PARK)
	city.building.put(11, 10, Buildings.SMALL_PARK)
	var one: Array[Vector2i] = [Vector2i(10, 10)]
	var both: Array[Vector2i] = [Vector2i(10, 10), Vector2i(11, 10)]
	check(WaterTool._site_problem(city, one).contains("holds Pocket Park"), "a park no recipe names")
	check_eq(WaterTool._site_problem(city, one, _named(one)), "", "the park the recipe names")
	check(WaterTool._site_problem(city, both, _named(one)).contains("(11, 10) holds Pocket Park"), "the park beside the named one")
	check_eq(WaterTool._site_problem(city, both, _named(both)), "", "both parks named")
	city.terrain.put(10, 10, Terrain.SLOPE_N)
	check(WaterTool._site_problem(city, one, _named(one)).contains("slope"), "a named park on a slope")
	for other: int in [Buildings.LARGE_PARK, Buildings.MONUMENT, Buildings.RES_1X1_FIRST, Buildings.ROAD_FIRST, Buildings.WATER_PUMP]:
		city.building.put(20, 20, other)
		var named: Array[Vector2i] = [Vector2i(20, 20)]
		check(WaterTool._site_problem(city, named, _named(named)).contains("holds"), "naming %s does not free it" % Buildings.display_name(other))


func test_named_parks_are_removed_by_the_bulldozer_before_building() -> void:
	var city := _modern_city()
	var builder := Builder.new(city, CityStats.new())
	for at: Vector2i in [Vector2i(30, 30), Vector2i(31, 30), Vector2i(30, 31)]:
		city.building.put(at.x, at.y, Buildings.SMALL_PARK)
	city.building.put(31, 31, Buildings.TREES_1)
	city.building.put(33, 30, Buildings.SMALL_PARK)
	var block: Array[Vector2i] = [Vector2i(30, 30), Vector2i(31, 30), Vector2i(30, 31), Vector2i(31, 31)]
	var named := _named([Vector2i(30, 30), Vector2i(31, 30), Vector2i(30, 31)] as Array[Vector2i])
	check_eq(WaterTool._site_problem(city, block, named), "", "the block is offered")
	check_eq(WaterTool._remove_parks(city, builder, block, named), "", "the parks are removed")
	check_eq(city.building_at(30, 30), Buildings.NONE, "a removed park leaves open ground")
	check_eq(city.building_at(31, 31), Buildings.TREES_1, "the trees wait for the construction tool")
	check_eq(city.building_at(33, 30), Buildings.SMALL_PARK, "a park outside the block stands")
	var plant: Dictionary = builder.apply(Tools.Kind.WATER_TREATMENT, Vector2i(30, 30), Vector2i(30, 30), {"proceed": true})
	check(bool(plant.get("applied", false)), "the plant is built where the parks stood: %s" % plant.get("reason", ""))
	var unnamed: Array[Vector2i] = [Vector2i(33, 30)]
	check_ne(WaterTool._remove_parks(city, builder, unnamed, named), "", "a park the recipe does not name is not removed")
	check_eq(city.building_at(33, 30), Buildings.SMALL_PARK, "and it stands")


## Laying a pipe redraws the tunnel and main pieces beside it from what
## touches them now, which drops the loose arms classic cities are drawn with.
func test_tunnels_and_mains_beside_new_pipes_keep_what_they_were_saved_with() -> void:
	var city := _modern_city()
	var builder := Builder.new(city, CityStats.new())
	var east_west := Underground.EAST | Underground.WEST
	city.underground.put(39, 40, Underground.subway_code(east_west))
	city.underground.put(40, 40, Underground.subway_code(east_west))
	city.underground.put(50, 40, Underground.pipe_code(east_west))
	city.underground.put(60, 40, Underground.pipe_code(east_west))
	var saved := city.underground.data.duplicate()
	check(bool(builder.apply(Tools.Kind.WATER_PIPE, Vector2i(41, 38), Vector2i(41, 42)).get("applied", false)), "a main passes the end of a tunnel")
	check(bool(builder.apply(Tools.Kind.WATER_PIPE, Vector2i(50, 41), Vector2i(50, 43)).get("applied", false)), "a main meets an old one from the south")
	check(bool(builder.apply(Tools.Kind.WATER_PIPE, Vector2i(61, 38), Vector2i(61, 42)).get("applied", false)), "a main passes the end of an old one")
	check_ne(city.underground.at(40, 40), Underground.subway_code(east_west), "the construction tools redraw the tunnel")
	check_ne(city.underground.at(50, 40), Underground.pipe_code(east_west | Underground.SOUTH), "and drop the old main's loose arms")
	check_eq(WaterTool._keep_underground(city, saved), 3, "three pieces are put back")
	check_eq(city.underground.at(39, 40), Underground.subway_code(east_west), "the tunnel further on was never touched")
	check_eq(city.underground.at(40, 40), Underground.subway_code(east_west), "the tunnel keeps its saved piece")
	check_eq(city.underground.at(50, 40), Underground.pipe_code(east_west | Underground.SOUTH), "the old main keeps its arms and gains the join")
	check_eq(city.underground.at(60, 40), Underground.pipe_code(east_west), "an old main that already pointed at the new one is as saved")
	check_eq(city.underground.at(41, 40), Underground.pipe_code(Underground.NORTH | Underground.SOUTH), "the new main beside the tunnel is as laid")
	check_eq(city.underground.at(61, 40), Underground.pipe_code(Underground.NORTH | Underground.SOUTH | Underground.WEST), "the new main joins the old one")
	check_eq(city.underground.at(50, 41), Underground.pipe_code(Underground.NORTH | Underground.SOUTH), "and the one from the south runs up to it")
	check_eq(WaterTool._keep_underground(city, saved), 0, "nothing is left to put back")


## A city file holds each pump's yield as it was saved. A pump built now gets
## its yield from the map, so the pumps a city already had are worked out the
## same way before the water status is refreshed.
func test_pumps_the_city_already_had_are_valued_with_the_new_ones() -> void:
	var city := _modern_city()
	city.stamp_building(10, 10, Buildings.COAL_PLANT)
	for x in range(14, 20):
		city.stamp_building(x, 10, Buildings.RES_1X1_FIRST)
	var old := Vector2i(14, 11)
	var added := Vector2i(16, 11)
	city.stamp_building(old.x, old.y, Buildings.WATER_PUMP)
	var first := make_simulation(city)
	var saved := SaveFormat.load_bytes(SaveFormat.to_bytes(city, first.snapshot()))
	first.free()
	check(bool(saved["ok"]), String(saved.get("error", "")))
	city = saved["city"]
	city.facility(old)["output"] = 27
	var sim := Simulation.new()
	root.add_child(sim)
	sim.setup(city, -1, null, saved["snapshot"])
	check_eq(sim.restore(saved["snapshot"]), OK)
	check_eq(int(city.facility(old).get("output", 0)), 27, "an opened city keeps the yield it was saved with")
	var builder := Builder.new(city, sim.stats, sim)
	check(bool(builder.apply(Tools.Kind.WATER_PUMP, added, added, {"proceed": true}).get("applied", false)), "a pump is built beside it")
	sim.networks_changed()
	var fresh := int(city.facility(added).get("output", 0))
	check_gt(fresh, 27, "the new pump yields what the map gives it")
	check_eq(int(city.facility(old).get("output", 0)), 27, "the old pump is still read from its record")
	var pumps: Array[Vector2i] = [old, Vector2i(30, 30)]
	check_eq(WaterTool._forget_yields(city, pumps), 1, "one saved yield is set aside")
	sim.networks_changed()
	check_eq(int(city.facility(old).get("output", 0)), fresh, "both pumps are valued alike")
	check_eq(int(city.facility(added).get("output", 0)), fresh, "and the new one is as it was")
	check_eq(WaterTool._forget_yields(city, [Vector2i(10, 10)] as Array[Vector2i]), 0, "another facility's record is left alone")
	sim.free()
