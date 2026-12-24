# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The status bar warns when buildings need water or power and none reaches
## them, without changing what the utility passes compute or save.
extends "res://tests/test_case.gd"

const HOUSE := Buildings.RES_1X1_FIRST
const WATER := Terrain.FLAT | Terrain.SURFACE


func _sim(c: City) -> Simulation:
	var sim := make_simulation(c)
	sim.stats.disasters_enabled = false
	return sim


func _houses(c: City, x0: int, y0: int, count: int) -> void:
	for i in count:
		c.stamp_building(x0 + i, y0, HOUSE)


## A coal plant with a row of houses along its east side.
func _powered_street(c: City) -> void:
	c.stamp_building(10, 10, Buildings.COAL_PLANT)
	_houses(c, 14, 10, 12)


func _pipe(c: City, x0: int, x1: int, y: int) -> void:
	for x in range(x0, x1 + 1):
		c.underground.put(x, y, UtilityParams.pipe_code(UtilityParams.EW_MASK))


func test_roads_alone_raise_no_alert() -> void:
	var c := flat_city()
	for x in range(10, 30):
		c.building.put(x, 12, Buildings.ROAD_FIRST)
	var sim := _sim(c)
	check_eq(Array(StatusBar.alerts_for(sim)), [], "an empty city with roads has nothing to warn about")
	check_eq(sim.get_system(&"water").call("unserved_cause"), &"")
	check_eq(sim.get_system(&"power").call("unserved_cause"), &"")
	sim.free()


func test_building_a_monument_requires_no_utilities() -> void:
	var c := flat_city()
	var sim := _sim(c)
	var site := Vector2i(10, 10)
	sim.redeem_cheat("highroller")
	var builder := Builder.new(c, sim.stats, sim)
	check(bool(builder.apply(Tools.Kind.REWARD_MONUMENT, site).applied), "the monument is placed")
	check_eq(sim.stats.power_demand, 0)
	check_eq(sim.stats.water_demand, 0)
	check_eq(sim.stats.unpowered_buildings, 0)
	check_eq(sim.stats.unwatered_buildings, 0)
	check_eq(Array(StatusBar.alerts_for(sim)), [], "a monument alone raises no utility alerts")
	var feedback := CityFeedback3D.new()
	root.add_child(feedback)
	feedback.bind_city(c)
	check_eq(feedback.power_warning_count(), 0)
	var info := QueryPanel.presentation_info(QueryPanel.describe(c, sim, site))
	check_eq(info.get("Power"), "Not required")
	check_eq(info.get("Water"), "Not required")
	feedback.free()
	sim.free()


func test_a_monument_in_an_older_save_raises_no_utility_alerts() -> void:
	var c := flat_city()
	c.stamp_building(10, 10, Buildings.MONUMENT)
	var sim := _sim(c)
	var snapshot := sim.snapshot()
	# The only consumer in the old utility report was the monument.
	for key: String in ["power_demand", "water_demand", "unpowered_buildings", "unwatered_buildings"]:
		snapshot["stats"][key] = 1
	snapshot["systems"]["water"]["requested_demand"] = 1
	var loaded := SaveFormat.load_bytes(SaveFormat.to_bytes(c, snapshot))
	check(bool(loaded["ok"]), String(loaded.get("error", "")))
	var restored := Simulation.new()
	root.add_child(restored)
	restored.setup(loaded["city"], -1, null, loaded["snapshot"])
	check_eq(restored.restore(loaded["snapshot"]), OK)
	check_eq(Array(StatusBar.alerts_for(restored)), [], "the old demand raises no utility alerts")
	restored.free()
	sim.free()


func test_buildings_without_any_pump_show_no_water_supply() -> void:
	var c := flat_city()
	_powered_street(c)
	var sim := _sim(c)
	var water := sim.get_system(&"water")
	check(not bool(water.call("is_shortage")), "the saved shortage flag keeps its meaning")
	check_eq(water.call("unserved_cause"), &"no_source")
	var alerts := StatusBar.alerts_for(sim)
	check("No water supply" in alerts, "got %s" % [alerts])
	check(not ("Water shortage" in alerts), "one water warning at a time")
	check(not ("No power supply" in alerts), "the plant powers the street")
	var urgent_water := false
	for entry: Dictionary in sim.get_system(&"newspaper").call("advice"):
		if entry.kind == &"water_shortage":
			urgent_water = bool(entry.get("urgent", false))
	check(urgent_water, "the utilities advisor reports the same gap as urgent")
	var bar := StatusBar.new()
	root.add_child(bar)
	bar.refresh(sim)
	check(bar.alert_label.text.contains("No water supply"), "the footer shows it: " + bar.alert_label.text)
	check(bar.summary().contains("No water supply"))
	bar.free()
	sim.advance_days(40)
	check("No water supply" in StatusBar.alerts_for(sim), "the warning stays while nothing changes")
	sim.free()


func test_buildings_without_any_plant_show_no_power_supply() -> void:
	var c := flat_city()
	_houses(c, 14, 10, 12)
	var sim := _sim(c)
	var power := sim.get_system(&"power")
	check(not bool(power.call("is_shortage")))
	check_eq(power.call("unserved_cause"), &"no_source")
	var alerts := StatusBar.alerts_for(sim)
	check("No power supply" in alerts, "got %s" % [alerts])
	check(not ("Power shortage" in alerts))
	sim.free()


func test_a_working_pump_clears_the_warning() -> void:
	var c := flat_city()
	c.sea_level = 4
	_powered_street(c)
	c.stamp_building(26, 10, Buildings.WATER_PUMP)
	var sim := _sim(c)
	check(c.is_powered(26, 10), "the pump at the end of the street has power")
	check_eq(sim.get_system(&"water").call("unserved_cause"), &"")
	check_eq(Array(StatusBar.alerts_for(sim)), [], "a supplied city shows no utility warning")
	sim.free()


func test_sources_that_reach_no_building_show_not_connected() -> void:
	var c := flat_city()
	c.sea_level = 4
	_powered_street(c)
	# A power line keeps a distant pump running; no pipe joins it to the street.
	for x in range(26, 40):
		c.stamp_building(x, 10, Buildings.POWER_LINE_FIRST)
	c.stamp_building(40, 10, Buildings.WATER_PUMP)
	c.stamp_building(90, 90, Buildings.WATER_PUMP)
	var sim := _sim(c)
	var water := sim.get_system(&"water")
	check_gt(sim.stats.water_capacity, 0, "the far pump produces")
	check_eq(water.call("unserved_cause"), &"unconnected")
	var alerts := StatusBar.alerts_for(sim)
	check("Water not connected" in alerts, "got %s" % [alerts])
	check(not ("No water supply" in alerts))
	# The pump at (90, 90) has no power line: every consumer of power but it is served.
	check_eq(sim.get_system(&"power").call("unserved_cause"), &"")
	sim.free()


func test_a_short_network_still_reads_as_a_shortage() -> void:
	var c := flat_city()
	c.sea_level = 0
	c.stamp_building(10, 10, Buildings.COAL_PLANT)
	c.stamp_building(14, 10, Buildings.WATER_PUMP)
	for y in range(10, 14):
		_houses(c, 15, y, 60)
	var sim := _sim(c)
	var water := sim.get_system(&"water")
	check(bool(water.call("is_shortage")), "one pump cannot serve the district")
	check_eq(water.call("unserved_cause"), &"")
	var alerts := StatusBar.alerts_for(sim)
	check("Water shortage" in alerts, "got %s" % [alerts])
	check(not ("No water supply" in alerts))
	sim.free()


## The query reads the last pass; asking never changes the saved state or the city.
func test_asking_changes_nothing_that_is_saved() -> void:
	var c := flat_city()
	_powered_street(c)
	var sim := _sim(c)
	sim.advance_days(35)
	var before := var_to_bytes(sim.snapshot())
	var flags := sim.city.flags.data.duplicate()
	for _i in 3:
		StatusBar.alerts_for(sim)
	check(var_to_bytes(sim.snapshot()) == before)
	check(sim.city.flags.data == flags)
	sim.free()


func test_a_saved_city_without_pumps_shows_the_warning_after_loading() -> void:
	var c := flat_city()
	_powered_street(c)
	var sim := _sim(c)
	sim.advance_days(35)
	var snapshot := sim.snapshot()
	var water_saved: Dictionary = snapshot["systems"]["water"]
	check(not bool(water_saved.get("shortage", true)), "the save holds no shortage")
	check_eq(water_saved.keys().size(), 5, "and gains no new field")
	check_eq((snapshot["systems"]["power"] as Dictionary).keys().size(), 3)
	var bytes := SaveFormat.to_bytes(sim.city, snapshot)
	var loaded := SaveFormat.load_bytes(bytes)
	check(bool(loaded["ok"]), String(loaded.get("error", "")))
	var restored := Simulation.new()
	root.add_child(restored)
	restored.setup(loaded["city"], -1, null, loaded["snapshot"])
	check_eq(restored.restore(loaded["snapshot"]), OK)
	var before := var_to_bytes(restored.snapshot())
	var alerts := StatusBar.alerts_for(restored)
	check("No water supply" in alerts, "got %s" % [alerts])
	check(var_to_bytes(restored.snapshot()) == before, "asking leaves the loaded state as it was")
	restored.free()
	sim.free()


## No included city is saved without a water source: Valle del Mar was given
## one after it was built and Adaven was built with both utilities. The
## warning itself is covered by the saved city without pumps above.
func test_included_cities_open_without_the_missing_water_warning() -> void:
	for entry: Array in [["Valle del Mar", false], ["Adaven", false]]:
		var result := SaveFormat.load("res://assets/cities/%s.sc2d" % entry[0])
		check(bool(result["ok"]), "loads %s" % entry[0])
		var sim := Simulation.new()
		sim.setup(result["city"], -1, null, result["snapshot"])
		sim.restore(result["snapshot"])
		var alerts := StatusBar.alerts_for(sim)
		check_eq("No water supply" in alerts, bool(entry[1]), "%s shows %s" % [entry[0], alerts])
		sim.free()


func test_a_treasury_below_zero_stays_in_the_footer() -> void:
	var c := flat_city(-1)
	var sim := _sim(c)
	check("Treasury below zero" in StatusBar.alerts_for(sim))
	sim.stats.bankrupt = true
	check("Bankrupt" in StatusBar.alerts_for(sim))
	check(not "Treasury below zero" in StatusBar.alerts_for(sim), "one warning about money is enough")
	sim.stats.bankrupt = false
	c.funds = 0
	check(not "Treasury below zero" in StatusBar.alerts_for(sim))
	sim.free()
