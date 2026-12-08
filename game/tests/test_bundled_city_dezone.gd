# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.
extends "res://tests/test_case.gd"

## The included cities hold no unbuilt zoned land: every zoned tile carries a
## building or belongs to a farm parcel. The build step that takes the zoning
## off uses the De-zone tool and leaves what stands on a tile as it was.

const DezoneTool := preload("res://tools/bundled_city_dezone.gd")

const NAMES := ["Adaven", "Aliso Niguel", "Bonanza Gap", "Foothills Ranch", "Grant Pass - Soledad", "Harbor Palms", "Juniper Basin", "La Presa", "Oro Canyon", "Salton Shores", "Silver Ridge", "Valle del Mar"]


func _modern_city() -> City:
	var city := flat_city()
	city.founded_year = 2000
	return city


static func _lot(city: City, at: Vector2i, kind: int, held: int = Buildings.NONE) -> void:
	city.zone.put(at.x, at.y, Zones.make(kind))
	city.building.put(at.x, at.y, held)


func test_unbuilt_land_is_zoned_ground_that_holds_nothing_developed() -> void:
	var city := _modern_city()
	var x := 10
	for held: int in [Buildings.NONE, Buildings.RUBBLE_1, Buildings.RUBBLE_4, Buildings.TREES_1, Buildings.TREES_7,
			Buildings.POWER_LINE_FIRST, Buildings.POWER_LINE_LAST]:
		_lot(city, Vector2i(x, 10), Zones.RES_LOW, held)
		check(DezoneTool.is_unbuilt(city, Vector2i(x, 10)), "a lot under %s is unbuilt" % Buildings.display_name(held))
		check(ZoneParams.is_open_ground(held), "growth may build over %s" % Buildings.display_name(held))
		x += 2
	for held: int in [Buildings.CONTAMINATION, Buildings.SMALL_PARK, Buildings.RES_1X1_FIRST, Buildings.WATER_PUMP,
			Buildings.ROAD_FIRST, Buildings.CROSSING_FIRST]:
		_lot(city, Vector2i(x, 10), Zones.RES_LOW, held)
		check(not DezoneTool.is_unbuilt(city, Vector2i(x, 10)), "a lot under %s is built" % Buildings.display_name(held))
		x += 2
	x = 10
	for kind: int in [Zones.RES_HIGH, Zones.COM_LOW, Zones.COM_HIGH, Zones.IND_LOW, Zones.IND_HIGH, Zones.AIRPORT,
			Zones.SEAPORT, Zones.AGR_LOW, Zones.AGR_HIGH]:
		_lot(city, Vector2i(x, 20), kind)
		check(DezoneTool.is_unbuilt(city, Vector2i(x, 20)), "empty %s land is unbuilt" % Zones.NAMES[kind])
		x += 2
	check(not DezoneTool.is_unbuilt(city, Vector2i(60, 60)), "unzoned ground is not zoned land")
	_lot(city, Vector2i(70, 70), Zones.MILITARY)
	check(not DezoneTool.is_unbuilt(city, Vector2i(70, 70)), "military land is left to the base")
	check_eq(DezoneTool.unbuilt_tiles(city).size(), 16, "seven grounds and nine zones")


func test_dezoning_clears_the_zoning_and_leaves_what_stands_there() -> void:
	var city := _modern_city()
	var builder := Builder.new(city, CityStats.new())
	# A row of light residential lots under a power line, with rubble, trees
	# and bare ground beside it, a house, a pump on a lot, and a base.
	check(bool(builder.apply(Tools.Kind.POWER_LINE, Vector2i(20, 30), Vector2i(26, 30)).get("applied", false)), "a line is run")
	for lx in range(21, 26):
		city.zone.put(lx, 30, Zones.make(Zones.RES_LOW))
	_lot(city, Vector2i(22, 31), Zones.RES_LOW, Buildings.RUBBLE_1 + 1)
	_lot(city, Vector2i(23, 31), Zones.COM_HIGH, Buildings.TREES_1 + 2)
	_lot(city, Vector2i(24, 31), Zones.AIRPORT)
	_lot(city, Vector2i(25, 31), Zones.RES_LOW, Buildings.RES_1X1_FIRST)
	city.zone.put(40, 40, Zones.make(Zones.IND_HIGH))
	check(bool(builder.apply(Tools.Kind.WATER_PUMP, Vector2i(40, 40), Vector2i(40, 40), {"proceed": true}).get("applied", false)), "a pump takes a lot")
	city.zone.put(41, 40, Zones.make(Zones.IND_HIGH))
	_lot(city, Vector2i(50, 50), Zones.MILITARY)
	var funds := city.funds
	var surface := city.building.data.duplicate()
	var zones := city.zone.data.duplicate()
	var result := DezoneTool.dezone(city, builder)
	check_eq(String(result["problem"]), "", "every tile is cleared")
	check_eq((result["cleared"] as Array).size(), 9, "five lots under the line, rubble, trees, bare ground and the lot beside the pump")
	check_eq(city.building.data, surface, "the line, the rubble and the trees stand as they did")
	check_eq(city.funds, funds, "the treasury is put back")
	for at: Vector2i in result["cleared"]:
		check_eq(city.zone.at(at.x, at.y), 0, "%s is unzoned" % at)
	check_eq(city.zone.at(25, 31), zones[31 * City.WIDTH + 25], "the house keeps its lot")
	check_eq(city.zone.at(40, 40), zones[40 * City.WIDTH + 40], "the pump's tile is as it was")
	check_eq(city.zone_kind_at(50, 50), Zones.MILITARY, "the base keeps its land")
	check(DezoneTool.unbuilt_tiles(city).is_empty(), "no unbuilt zoned land is left")
	var again := DezoneTool.dezone(city, builder)
	check_eq((again["cleared"] as Array).size(), 0, "a second run finds nothing")
	check_eq(int(again["kept"]), 0, "and puts nothing back")
	check_eq(DezoneTool.ground_name(Buildings.NONE), "bare")
	check_eq(DezoneTool.ground_name(Buildings.RUBBLE_4), "rubble")
	check_eq(DezoneTool.ground_name(Buildings.TREES_7), "trees")
	check_eq(DezoneTool.ground_name(Buildings.POWER_LINE_LAST), "power_line")


func test_the_dezone_tool_itself_sweeps_rubble_and_passes_over_buildings() -> void:
	var city := _modern_city()
	var builder := Builder.new(city, CityStats.new())
	_lot(city, Vector2i(22, 31), Zones.RES_LOW, Buildings.RUBBLE_1)
	_lot(city, Vector2i(23, 31), Zones.RES_LOW, Buildings.RES_1X1_FIRST)
	_lot(city, Vector2i(24, 31), Zones.MILITARY)
	builder.apply(Tools.Kind.DEZONE, Vector2i(22, 31), Vector2i(24, 31))
	check_eq(city.zone_kind_at(22, 31), Zones.NONE, "the rubble lot is dezoned")
	check_eq(city.building_at(22, 31), Buildings.NONE, "and the tool clears its rubble, which the build step puts back")
	check_eq(city.zone_kind_at(23, 31), Zones.RES_LOW, "a house keeps its zoning")
	check_eq(city.zone_kind_at(24, 31), Zones.MILITARY, "military land is not the tool's to clear")


func test_tiles_of_farm_parcels_are_built() -> void:
	for city_name: String in ["Bonanza Gap", "Juniper Basin"]:
		var loaded := SaveFormat.load("res://assets/cities/%s.sc2d" % city_name)
		check(bool(loaded["ok"]), "loads " + city_name)
		var city: City = loaded["city"]
		var members := 0
		var probed := false
		for record: Dictionary in city.agricultural_parcels.records():
			for cell: int in record["members"]:
				var at := AgriculturalParcels.tile(cell)
				members += 1
				check(not DezoneTool.is_unbuilt(city, at), "%s parcel tile %s is built" % [city_name, at])
				check(city.zone_kind_at(at.x, at.y) in [Zones.AGR_LOW, Zones.AGR_HIGH], "%s parcel tile %s keeps its farm zoning" % [city_name, at])
				if not probed:
					# Membership decides, not what is drawn on the tile.
					probed = true
					var held := city.building_at(at.x, at.y)
					city.building.put(at.x, at.y, Buildings.NONE)
					check(not DezoneTool.is_unbuilt(city, at), "%s parcel tile %s is built even when it shows bare ground" % [city_name, at])
					city.building.put(at.x, at.y, held)
		check_gt(members, 0, city_name + " has farm parcels")


func test_no_included_city_holds_unbuilt_zoned_land() -> void:
	var provenance: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/cities/provenance.json"))
	var records := {}
	for record: Dictionary in provenance.get("cities", []):
		records[String(record["name"])] = record
	for city_name: String in NAMES:
		var loaded := SaveFormat.load("res://assets/cities/%s.sc2d" % city_name)
		check(bool(loaded["ok"]), "loads " + city_name)
		var city: City = loaded["city"]
		var unbuilt := DezoneTool.unbuilt_tiles(city)
		check_eq(unbuilt.size(), 0, "%s holds unbuilt zoned land, first at %s" % [city_name, unbuilt[0] if not unbuilt.is_empty() else Vector2i(-1, -1)])
		var record: Dictionary = (records.get(city_name, {}) as Dictionary).get("dezoned", {})
		check(not record.is_empty(), city_name + " records its dezoning")
		if record.is_empty(): continue
		for field: String in ["date", "tool", "changes"]:
			check(not String(record.get(field, "")).is_empty(), "%s records %s" % [city_name, field])
		var by_zone := 0
		for kind: String in record["by_zone"]:
			check(kind in Zones.NAMES.values() and kind != Zones.NAMES[Zones.MILITARY], "%s names a zone the tool clears: %s" % [city_name, kind])
			by_zone += int(record["by_zone"][kind])
		var by_ground := 0
		for ground: String in record["by_ground"]:
			check(ground in ["bare ground", "rubble", "natural trees", "power line"], "%s names open ground: %s" % [city_name, ground])
			by_ground += int(record["by_ground"][ground])
		check_gt(int(record["tiles"]), 0, city_name + " lists the tiles dezoned")
		check_eq(by_zone, int(record["tiles"]), city_name + " counts every tile by zone")
		check_eq(by_ground, int(record["tiles"]), city_name + " counts every tile by what stood on it")
