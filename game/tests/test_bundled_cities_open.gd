# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Opening an included city shows it as it is: its population counted, a real
## settlement class, and no backlog of technology news from before today.
extends "res://tests/test_case.gd"

const WaterTool := preload("res://tools/bundled_city_water.gd")

const NAMES := ["Adaven", "Aliso Niguel", "Bonanza Gap", "Foothills Ranch", "Grant Pass - Soledad", "Harbor Palms", "Juniper Basin", "La Presa", "Oro Canyon", "Salton Shores", "Silver Ridge", "Valle del Mar"]


func _open(city_name: String) -> Simulation:
	var result := SaveFormat.load("res://assets/cities/%s.sc2d" % city_name)
	check(bool(result["ok"]), "loads " + city_name)
	var sim := Simulation.new()
	sim.setup(result["city"], -1, null, result["snapshot"])
	sim.restore(result["snapshot"])
	return sim


func test_every_included_city_opens_with_its_people_and_class() -> void:
	for city_name: String in NAMES:
		var sim := _open(city_name)
		var people := sim.stats.total_population()
		check_gt(people, 0, city_name + " opens with its population")
		check_gt(sim.stats.jobs, 0, city_name + " opens with its jobs")
		check_between(sim.city.status, 0, PopulationParams.STATUS_NAMES.size() - 1, city_name + " class")
		check_eq(sim.city.status, PopulationSystem.derived_status(people),
			"%s (%d people) is no %s" % [city_name, people, PopulationParams.status_name(sim.city.status)])
		var water := (sim.get_system(&"water") as WaterSystem).network_summary()
		check_eq(int(water.get("capacity", -1)), sim.stats.water_capacity, city_name + " water window matches the saved stats")
		sim.free()


func test_opening_an_included_city_prints_no_old_inventions() -> void:
	for city_name: String in ["Oro Canyon", "Aliso Niguel", "Salton Shores"]:
		var sim := _open(city_name)
		var year := sim.clock.year()
		var invented: Array[Dictionary] = []
		sim.news_published.connect(func(story: Dictionary) -> void:
			if story.get("kind", &"") == &"invention":
				invented.append(story))
		var opened := sim.stats.population
		sim.advance_days(75)
		for story in invented:
			check_ge(int(story["args"]["year"]), year, "%s: %s is not news" % [city_name, str(story["args"])])
		check_between(sim.stats.population, opened / 2, opened * 2, city_name + ": no month-one influx")
		sim.free()


## The classic cities that were built without a water system, or with one too
## small for them, carry a full one: provenance records what was added, every
## pump is powered, and the city opens, before a day passes, with its water
## running and treated.
func test_cities_given_a_water_supply_open_with_water_running() -> void:
	var provenance: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/cities/provenance.json"))
	var recorded: Array[String] = []
	for record: Dictionary in provenance.get("cities", []):
		if record.has("water_supply"):
			recorded.append(String(record["name"]))
			var supply: Dictionary = record["water_supply"]
			for field: String in ["date", "tool", "recipe", "added", "where", "changes"]:
				check(not String(supply.get(field, "")).is_empty(), "%s records %s" % [record["name"], field])
	recorded.sort()
	var treated: Array[String] = ["Aliso Niguel", "Foothills Ranch", "Grant Pass - Soledad", "Harbor Palms", "La Presa", "Oro Canyon", "Salton Shores", "Silver Ridge", "Valle del Mar"]
	# Built with pumps and mains of their own and given only the mains they
	# lacked: every building has water, and none of it is treated.
	var mains_only: Array[String] = ["Adaven", "Bonanza Gap", "Juniper Basin"]
	var expected: Array[String] = treated + mains_only
	expected.sort()
	check_eq(recorded, expected)
	for record: Dictionary in provenance.get("cities", []):
		if not String(record["name"]) in mains_only or not record.has("water_supply"): continue
		var supply: Dictionary = record["water_supply"]
		check(String(supply["added"]).ends_with("tiles of water pipe") and not String(supply["added"]).contains(","),
			"%s is recorded as given mains alone: %s" % [record["name"], supply["added"]])
		check(String(supply["changes"]).contains("No pump, tower or treatment plant was added, and the city still has no treatment plant."),
			"%s is recorded as untreated" % record["name"])
	for city_name: String in recorded:
		var sim := _open(city_name)
		var day := sim.city.day
		check_eq(_water_alerts(sim), PackedStringArray(), city_name + " opens without a water warning")
		check_gt(sim.stats.water_capacity, sim.stats.water_demand, city_name + " pumps more than it drinks")
		check_lt(sim.stats.unwatered_buildings, 2, city_name + " reaches its buildings")
		var pumps := 0
		for y in City.HEIGHT:
			for x in City.WIDTH:
				if sim.city.building_at(x, y) != Buildings.WATER_PUMP: continue
				pumps += 1
				check(sim.city.flags.at(x, y) & TileFlags.POWERED != 0, "%s pump at %d,%d has power" % [city_name, x, y])
		check_gt(pumps, 0, city_name + " has pumps")
		if city_name in treated:
			check((sim.get_system(&"water") as WaterSystem).treatment_adequate(), city_name + " treats its water")
		else:
			check(not (sim.get_system(&"water") as WaterSystem).treatment_adequate(), city_name + " has no treatment plant, as recorded")
		check_eq(sim.clock.day, day, city_name + " opens on its saved day")
		# The supply holds through the dry months of the year that follows.
		sim.stats.disasters_enabled = false
		for month in GameClock.MONTHS_PER_YEAR:
			sim.advance_days(GameClock.DAYS_PER_MONTH)
			check_eq(_water_alerts(sim), PackedStringArray(), "%s in %s" % [city_name, sim.date_text()])
		sim.free()


func _water_alerts(sim: Simulation) -> PackedStringArray:
	var out := PackedStringArray()
	for alert: String in StatusBar.alerts_for(sim):
		if alert in ["No water supply", "Water shortage", "Water not connected"]: out.append(alert)
	return out


## A city file holds the yield of each pump as it was saved, and the game
## reads that figure until the city's first month passes. Every included city
## holds the yields its map gives, so the water capacity it opens with is the
## capacity it keeps.
func test_every_included_city_holds_the_pump_yields_its_map_gives() -> void:
	for city_name: String in NAMES:
		var sim := _open(city_name)
		var capacity := sim.stats.water_capacity
		check_eq(WaterTool._refresh_yields(sim), 0, city_name + ": pumps saved with another yield")
		check_eq(sim.stats.water_capacity, capacity, city_name + " opens with the capacity its pumps give")
		sim.free()
