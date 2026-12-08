# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends "res://tests/test_case.gd"

## Taxes, ordinance fees and service budgets are booked for the settings in
## force on every day of the month, and what residents, shops, industry and
## farms feel follows the same days. Changing a setting for a day or two never
## does better than holding the month's average all month.

const MONTHS := 3
const TAX_KEYS: Array[StringName] = [&"taxes_residential", &"taxes_commercial", &"taxes_industrial"]

var _sims: Array[Simulation] = []


func after_each() -> void:
	for sim: Simulation in _sims:
		sim.free()
	_sims.clear()


## Developed lots on unzoned land: they are assessed and counted, and nothing
## grows or declines, so every policy is taxed on the same property.
func _town() -> City:
	var c := flat_city(20000)
	for i in 200:
		c.stamp_building(i % 50, 10 + i / 50, Buildings.RES_1X1_LAST)
	for i in 60:
		c.stamp_building(i % 50, 20 + i / 50, Buildings.COM_1X1_LAST)
	for i in 60:
		c.stamp_building(i % 50, 30 + i / 50, Buildings.IND_1X1_LAST)
	return c


func _simulation() -> Simulation:
	var sim := Simulation.new()
	sim.setup(_town(), 11)
	sim.stats.disasters_enabled = false
	_sims.append(sim)
	return sim


func _set_rates(sim: Simulation, rate: int) -> void:
	sim.stats.tax_residential = rate
	sim.stats.tax_commercial = rate
	sim.stats.tax_industrial = rate
	(sim.get_system(&"economy") as EconomySystem).industrial_rate_written()


## Run whole months with `rate_on_day` choosing the rate for each day of the
## month, then report what was booked and how far demand moved. Months of
## `warm_up` run first and are left out, so a comparison starts from a city
## that has already lived a month under the policy.
func _run(rate_on_day: Callable, months: int = MONTHS, warm_up: int = 0) -> Dictionary:
	var sim := _simulation()
	var zones := sim.get_system(&"zones") as ZoneSystem
	var income := 0
	var demand: Array[int] = [0, 0, 0]
	for month in warm_up + months:
		if month == warm_up:
			for k in TAX_KEYS:
				income -= int(sim.stats.ledger[k])
			for family in 3:
				demand[family] -= zones._raw_demand[family]
		for _day in GameClock.DAYS_PER_MONTH:
			_set_rates(sim, int(rate_on_day.call(sim.clock.day_of_month())))
			sim.advance_day()
	for k in TAX_KEYS:
		income += int(sim.stats.ledger[k])
	for family in 3:
		demand[family] += zones._raw_demand[family]
	return {"income": income, "demand": demand, "sim": sim}


func _steady(rate: int) -> Callable:
	return func(_dom: int) -> int: return rate


func _check_not_better(policy: Dictionary, steady: Dictionary, label: String) -> void:
	check(int(policy.income) <= int(steady.income), "%s collects no more tax than the steady rate (%d against %d)" % [label, policy.income, steady.income])
	for family in 3:
		check(int(policy.demand[family]) <= int(steady.demand[family]),
			"%s leaves family %d no keener to build than the steady rate (%d against %d)" % [label, family, policy.demand[family], steady.demand[family]])


func test_a_rate_raised_only_on_the_booking_day_does_not_beat_a_steady_rate() -> void:
	# 20% on the 18th and nothing otherwise averages 0.8% over the month.
	var toggle := _run(func(dom: int) -> int: return 20 if dom == 18 else 0, MONTHS, 1)
	var steady := _run(_steady(1), MONTHS, 1)
	check_gt(int(steady.income), 0, "the town pays tax at a steady 1%")
	_check_not_better(toggle, steady, "one day at 20%")
	check(int(toggle.demand[1]) < int(steady.demand[1]), "shops feel the day at 20%")
	check_gt(int(toggle.income), 0, "the day at 20% is still paid for")


func test_a_rate_dropped_only_on_the_days_it_is_felt_does_not_beat_a_steady_rate() -> void:
	# 5% on the days zones, voters and industry look, 12% otherwise: 10.88%.
	var dodge := _run(func(dom: int) -> int: return 5 if dom in [5, 6, 14, 16] else 12, MONTHS, 1)
	var steady := _run(_steady(11), MONTHS, 1)
	_check_not_better(dodge, steady, "four days at 5%")
	check(int(dodge.demand[1]) < int(steady.demand[1]), "shops feel the twenty-one days at 12%")


func test_a_steady_rate_books_and_feels_exactly_its_own_rate() -> void:
	var town := _town()
	var steady := _run(_steady(9))
	var sim: Simulation = steady.sim
	var budget := sim.get_system(&"budget") as BudgetSystem
	var assessed: PackedInt32Array = budget._survey(sim.city)["assessed"]
	# Whole months of yearly cents at 9%, shown as dollars.
	var expected := 0
	for family in [1, 2, 3]:
		expected += assessed[family] * 9 * MONTHS / BudgetSystem.TWELFTH_CENTS_PER_DOLLAR
	check_eq(int(steady.income), expected, "three months at 9% of the assessed value")
	check(town.building.data == sim.city.building.data, "the fixture's lots neither grow nor decline")


func test_a_half_month_at_each_rate_books_the_average() -> void:
	# Days 19 to 25 and 1 to 5 at 4%, days 6 to 18 at 10%: twelve and thirteen days.
	var split := _run(func(dom: int) -> int: return 10 if dom >= 6 and dom <= 18 else 4, 2)
	var sim: Simulation = split.sim
	var budget := sim.get_system(&"budget") as BudgetSystem
	var assessed: PackedInt32Array = budget._survey(sim.city)["assessed"]
	# First booking: days 1 to 18 as run, the days before the city began at the
	# opening 4%. Second booking: 12 days at 4% and 13 at 10%.
	var expected := 0
	for family in [1, 2, 3]:
		var twelfths := assessed[family] * (12 * 4 + 13 * 10) / GameClock.DAYS_PER_MONTH * 2
		expected += twelfths / BudgetSystem.TWELFTH_CENTS_PER_DOLLAR
	check_eq(int(split.income), expected, "each booking is the month's average rate")


func test_the_march_vote_hears_the_whole_month() -> void:
	var sim := _simulation()
	var budget := sim.get_system(&"budget")
	check(budget.has_method("month_vote_tax_weight"), "the budget keeps the month's felt rates")
	if not budget.has_method("month_vote_tax_weight"):
		return
	# One easy day when the vote is counted, 20% for the rest of the month.
	for _day in GameClock.DAYS_PER_MONTH + 14:
		var dom := sim.clock.day_of_month()
		_set_rates(sim, 0 if dom == 14 else 20)
		if dom == 14:
			break
		sim.advance_day()
	sim.get_system(&"budget").call("daily", sim._ctx)
	var month_weight := int(budget.call("month_vote_tax_weight"))
	# Called by name so this file also loads where the vote takes no month weight.
	var population: Script = PopulationSystem
	var heard: Dictionary = population.call("vote_weights", sim.stats, month_weight)
	var tax_index := PopulationParams.COMPLAINT_KEYS.find(&"taxes")
	check_eq(int(heard["complaints"][tax_index]), (24 * 20 * PopulationParams.VOTE_TAX_WEIGHT + GameClock.DAYS_PER_MONTH - 1) / GameClock.DAYS_PER_MONTH,
		"voters complain about the month's rate, not one easy day")
	_set_rates(sim, 20)
	var steady := PopulationSystem.vote_weights(sim.stats)
	check(int(heard["complaints"][tax_index]) <= int(steady["complaints"][tax_index]), "and no more than a steady 20% would earn")


func test_an_old_save_books_the_month_at_its_current_rates() -> void:
	var sim := _simulation()
	_set_rates(sim, 12)
	var budget := sim.get_system(&"budget") as BudgetSystem
	# A save from before each day's settings were kept has no record of the month.
	budget.load({})
	var assessed: PackedInt32Array = budget._survey(sim.city)["assessed"]
	for _day in 18:
		sim.advance_day()
	check_eq(int(sim.stats.ledger[&"taxes_residential"]), assessed[1] * 12 / BudgetSystem.TWELFTH_CENTS_PER_DOLLAR,
		"the first booking treats the current rate as the whole month's")


func test_the_month_is_saved_only_when_settings_changed_in_it() -> void:
	var sim := _simulation()
	for _day in 10:
		sim.advance_day()
	var budget := sim.get_system(&"budget") as BudgetSystem
	check(not budget.save().has("month_days"), "a month at unchanged settings adds nothing to the save")
	_set_rates(sim, 20)
	check(budget.save().has("month_days"), "a rate changed since the last day is kept: reloading cannot backdate it")
	for _day in 3:
		sim.advance_day()
	var saved: Dictionary = JSON.parse_string(JSON.stringify(budget.save()))
	check(saved.has("month_days"), "a month with a change in it is saved")
	# Reloading mid-month and finishing it books the same as playing straight through.
	var twin := _simulation()
	var twin_budget := twin.get_system(&"budget") as BudgetSystem
	for _day in 13:
		twin.advance_day()
	_set_rates(twin, 20)
	twin_budget.load(saved)
	for _day in 5:
		sim.advance_day()
		twin.advance_day()
	check_gt(int(sim.stats.ledger[&"taxes_residential"]), 0)
	check_eq(int(twin.stats.ledger[&"taxes_residential"]), int(sim.stats.ledger[&"taxes_residential"]), "a reload keeps the month's days")
	var assessed: PackedInt32Array = budget._survey(sim.city)["assessed"]
	check_eq(int(sim.stats.ledger[&"taxes_residential"]),
		assessed[1] * (17 * 7 + 8 * 20) / GameClock.DAYS_PER_MONTH / BudgetSystem.TWELFTH_CENTS_PER_DOLLAR,
		"seventeen days at 7% and eight at 20%")


func _service_town() -> Simulation:
	var sim := _simulation()
	for i in 4:
		sim.city.stamp_building(60 + 4 * i, 10, Buildings.POLICE_STATION)
		sim.city.stamp_building(60 + 4 * i, 20, Buildings.FIRE_STATION)
	sim.networks_changed()
	return sim


func test_a_service_budget_cut_only_on_the_booking_day_is_still_paid() -> void:
	var cut := _service_town()
	var full := _service_town()
	for _day in GameClock.DAYS_PER_MONTH:
		cut.stats.set_funding(&"police", 0 if cut.clock.day_of_month() == 18 else 100)
		cut.advance_day()
		full.advance_day()
	var paid := int(cut.stats.ledger[&"police"])
	var steady := int(full.stats.ledger[&"police"])
	check_gt(steady, 0, "four stations cost money")
	check(paid * GameClock.DAYS_PER_MONTH >= steady * (GameClock.DAYS_PER_MONTH - 1) - GameClock.DAYS_PER_MONTH,
		"one day unfunded saves one day's upkeep, not the month's (%d against %d)" % [paid, steady])


func test_a_service_budget_paid_only_on_the_day_it_is_counted_buys_little() -> void:
	var sim := _service_town()
	var budget := sim.get_system(&"budget")
	check(budget.has_method("month_funding"), "the budget keeps the month's funding")
	if not budget.has_method("month_funding"):
		return
	# Coverage is drawn on the 12th: fund the stations that day only.
	for _day in GameClock.DAYS_PER_MONTH + 12:
		sim.stats.set_funding(&"police", 100 if sim.clock.day_of_month() == 12 else 0)
		sim.advance_day()
	check_eq(int(budget.call("month_funding", &"police")), 4, "one funded day in twenty-five")
	var covered := 0
	for v in sim.city.police.data:
		covered += v
	var steady := _service_town()
	steady.stats.set_funding(&"police", 4)
	for _day in GameClock.DAYS_PER_MONTH + 12:
		steady.advance_day()
	var steady_cover := 0
	for v in steady.city.police.data:
		steady_cover += v
	check_eq(covered, steady_cover, "the stations cover what 4% funding buys")


func test_an_ordinance_switched_for_the_booking_day_is_billed_for_its_days() -> void:
	var dodge := _simulation()
	var steady := _simulation()
	var earn := _simulation()
	for sim: Simulation in [dodge, steady, earn]:
		sim.stats.population = 50000
	for _day in GameClock.DAYS_PER_MONTH:
		var dom := dodge.clock.day_of_month()
		for sim: Simulation in [dodge, steady, earn]:
			# The census would recount the unpowered fixture; hold the headcount.
			sim.stats.population = 50000
		(dodge.get_system(&"ordinances") as OrdinanceSystem).set_enabled(&"free_clinics", dom != 18)
		(steady.get_system(&"ordinances") as OrdinanceSystem).set_enabled(&"free_clinics", true)
		(earn.get_system(&"ordinances") as OrdinanceSystem).set_enabled(&"income_tax", dom == 18)
		for sim: Simulation in [dodge, steady, earn]:
			sim.advance_day()
	var full_cost := int(steady.stats.ledger[&"ordinance_cost"])
	check_gt(full_cost, 0, "free clinics cost money")
	check(int(dodge.stats.ledger[&"ordinance_cost"]) * GameClock.DAYS_PER_MONTH >= full_cost * (GameClock.DAYS_PER_MONTH - 1) - GameClock.DAYS_PER_MONTH,
		"an ordinance off for the booking day is billed for the days it ran (%d against %d)" % [dodge.stats.ledger[&"ordinance_cost"], full_cost])
	# 50,000 residents pay 665 a year in income tax: about 55 a month, 2 a day.
	check(int(earn.stats.ledger[&"ordinance_income"]) <= 3, "an ordinance on for the booking day earns one day's fees (%d)" % int(earn.stats.ledger[&"ordinance_income"]))


## Save `sim` and open the save as the player would.
func _reloaded(sim: Simulation) -> Simulation:
	var loaded: Dictionary = SaveFormat.load_bytes(SaveFormat.to_bytes(sim.city, sim.snapshot()))
	var next := Simulation.new()
	var snapshot: Dictionary = loaded["snapshot"]
	next.setup(loaded["city"], 1, null, snapshot)
	check_eq(next.restore(snapshot), OK, "the save loads")
	_sims.append(next)
	return next


## One quiet month, then a month in which `change` is in force for the
## booking day only and `usual` on every other day. With `reloads` the game
## is saved and loaded just before the change and again just after that day.
## Returns the simulation at the end of the second month.
func _one_day_change(sim: Simulation, apply: Callable, usual: int, change: int, reloads: bool) -> Simulation:
	apply.call(sim, usual)
	for _day in GameClock.DAYS_PER_MONTH:
		sim.advance_day()
	for _day in GameClock.DAYS_PER_MONTH:
		if sim.clock.day_of_month() == 18:
			if reloads:
				sim = _reloaded(sim)
			apply.call(sim, change)
			sim.advance_day()
			if reloads:
				sim = _reloaded(sim)
			apply.call(sim, usual)
		else:
			sim.advance_day()
	return sim


func test_a_rate_changed_right_after_a_load_counts_from_its_own_day() -> void:
	# Hold 0% all month; save and load just before the booking day, set 20%,
	# run the day, save and load again, set 0%.
	var set_rates := func(sim: Simulation, rate: int) -> void: _set_rates(sim, rate)
	var steady := _one_day_change(_simulation(), set_rates, 20, 20, false)
	var played := _one_day_change(_simulation(), set_rates, 0, 20, false)
	var loaded := _one_day_change(_simulation(), set_rates, 0, 20, true)
	var assessed: PackedInt32Array = (played.get_system(&"budget") as BudgetSystem)._survey(played.city)["assessed"]
	for k in TAX_KEYS:
		check_gt(int(steady.stats.ledger[k]), 0, "%s: the town pays at a steady 20%%" % k)
		check_eq(int(loaded.stats.ledger[k]), int(played.stats.ledger[k]),
			"%s: saving and loading around the day books what playing straight through books" % k)
	check_eq(int(played.stats.ledger[&"taxes_residential"]),
		assessed[1] * 20 / GameClock.DAYS_PER_MONTH / BudgetSystem.TWELFTH_CENTS_PER_DOLLAR, "one day at 20% in twenty-five")
	check(int(loaded.stats.ledger[&"taxes_residential"]) * 10 < int(steady.stats.ledger[&"taxes_residential"]),
		"a day at 20%% between two loads is not a month at 20%% (%d against %d)" % [loaded.stats.ledger[&"taxes_residential"], steady.stats.ledger[&"taxes_residential"]])
	var zones_loaded := loaded.get_system(&"zones") as ZoneSystem
	var zones_played := played.get_system(&"zones") as ZoneSystem
	check_eq(zones_loaded._raw_demand, zones_played._raw_demand, "and builders feel the same month either way")


func test_a_service_budget_cut_right_after_a_load_is_still_paid_for_its_days() -> void:
	# The reverse: fund the police all month, save and load just before the
	# booking day, cut to nothing for the day, save and load, restore.
	var set_police := func(sim: Simulation, percent: int) -> void: sim.stats.set_funding(&"police", percent)
	var steady := _one_day_change(_service_town(), set_police, 100, 100, false)
	var played := _one_day_change(_service_town(), set_police, 100, 0, false)
	var loaded := _one_day_change(_service_town(), set_police, 100, 0, true)
	var full := int(steady.stats.ledger[&"police"])
	check_gt(full, 0, "four stations cost money")
	check_eq(int(loaded.stats.ledger[&"police"]), int(played.stats.ledger[&"police"]),
		"saving and loading around the day pays what playing straight through pays")
	check(int(loaded.stats.ledger[&"police"]) * GameClock.DAYS_PER_MONTH >= full * (GameClock.DAYS_PER_MONTH - 1) - 2 * GameClock.DAYS_PER_MONTH,
		"a day unfunded between two loads saves a day's upkeep, not a month's (%d against %d)" % [loaded.stats.ledger[&"police"], full])


func test_a_save_without_a_kept_month_stands_for_a_month_at_its_saved_settings() -> void:
	var sim := _simulation()
	_set_rates(sim, 12)
	for _day in 5:
		sim.advance_day()
	var budget := sim.get_system(&"budget") as BudgetSystem
	var saved: Dictionary = JSON.parse_string(JSON.stringify(budget.save()))
	check(not saved.has("month_days"), "a steady month still adds nothing to the save")
	budget.load(saved)
	var at_twelve := budget.month_tax_pressure(0)
	check_eq(at_twelve, ZoneParams.tax_pressure(12), "the loaded month presses as a month at the saved rate")
	_set_rates(sim, 0)
	check_eq(budget.month_tax_pressure(0), at_twelve, "a rate set after the load has not been in force for a day yet")
	sim.advance_day()
	check_eq(budget.month_tax_pressure(0),
		BudgetSystem._floor_div(ZoneParams.tax_pressure(12) * (GameClock.DAYS_PER_MONTH - 1) + ZoneParams.tax_pressure(0), GameClock.DAYS_PER_MONTH),
		"and after one day it is one day among the month's")
	check(budget.save().has("month_days"), "which is kept in the next save")


## Run `months` whole months with `on_day` (day of month -> bool) deciding
## each day whether ordinance `k` is in force. Returns the simulation.
func _ordinance_months(k: StringName, on_day: Callable, months: int) -> Simulation:
	var sim := _simulation()
	var ordinances := sim.get_system(&"ordinances") as OrdinanceSystem
	for _day in GameClock.DAYS_PER_MONTH * months:
		ordinances.set_enabled(k, bool(on_day.call(sim.clock.day_of_month())))
		sim.advance_day()
	return sim


func _grid_sum(grid: Grid8) -> int:
	var total := 0
	for v in grid.data:
		total += v
	return total


func test_an_ordinance_works_in_a_month_it_ran_for_most_of() -> void:
	var sim := _simulation()
	var budget := sim.get_system(&"budget")
	var ordinances := sim.get_system(&"ordinances") as OrdinanceSystem
	check(budget.has_method("month_ordinance"), "the budget answers whether an ordinance ran this month")
	if not budget.has_method("month_ordinance"):
		return
	for _day in 3:
		sim.advance_day()
	check(not bool(budget.call("month_ordinance", &"pollution_controls")), "an ordinance that never ran is not in force")
	ordinances.set_enabled(&"pollution_controls", true)
	check(not bool(budget.call("month_ordinance", &"pollution_controls")), "switching one on is not a day in force yet")
	for _day in 12:
		sim.advance_day()
	check(not bool(budget.call("month_ordinance", &"pollution_controls")), "twelve days in twenty-five are not most of the month")
	sim.advance_day()
	check(bool(budget.call("month_ordinance", &"pollution_controls")), "thirteen days are")
	ordinances.set_enabled(&"pollution_controls", false)
	for _day in 12:
		sim.advance_day()
	check(bool(budget.call("month_ordinance", &"pollution_controls")), "and it stays in force until it has been off for most of a month")
	sim.advance_day()
	check(not bool(budget.call("month_ordinance", &"pollution_controls")), "after which it is not")
	# An ordinance in force from the first day of a city counts from the start.
	var fresh := _simulation()
	(fresh.get_system(&"ordinances") as OrdinanceSystem).set_enabled(&"tree_planting", true)
	fresh.advance_day()
	check(bool(fresh.get_system(&"budget").call("month_ordinance", &"tree_planting")), "a setting a new city starts with stands for its first month")


func test_pollution_controls_on_for_the_day_the_air_is_measured_clean_nothing() -> void:
	# Emissions are worked out on the 10th. Controls switched on for that day
	# alone cost a day's bill; they must not clean a month's air.
	const MONTHS_RUN := 6
	var never := _ordinance_months(&"pollution_controls", func(_dom: int) -> bool: return false, MONTHS_RUN)
	var always := _ordinance_months(&"pollution_controls", func(_dom: int) -> bool: return true, MONTHS_RUN)
	var one_day := _ordinance_months(&"pollution_controls", func(dom: int) -> bool: return dom == 10, MONTHS_RUN)
	var dirty := _grid_sum(never.city.pollution)
	var clean := _grid_sum(always.city.pollution)
	check_gt(dirty, clean, "controls held all month clean the air (%d against %d)" % [clean, dirty])
	check_eq(_grid_sum(one_day.city.pollution), dirty, "controls held for the measuring day alone clean nothing")
	var most := _ordinance_months(&"pollution_controls", func(dom: int) -> bool: return dom != 10, MONTHS_RUN)
	check_eq(_grid_sum(most.city.pollution), clean, "and controls dropped for that day alone still work")


func test_a_volunteer_fire_department_called_up_for_one_day_covers_nothing() -> void:
	# Fire cover is drawn on the 12th.
	const MONTHS_RUN := 3
	var never := _ordinance_months(&"volunteer_fire", func(_dom: int) -> bool: return false, MONTHS_RUN)
	var always := _ordinance_months(&"volunteer_fire", func(_dom: int) -> bool: return true, MONTHS_RUN)
	var one_day := _ordinance_months(&"volunteer_fire", func(dom: int) -> bool: return dom == 12, MONTHS_RUN)
	var bare := _grid_sum(never.city.fire_cover)
	var covered := _grid_sum(always.city.fire_cover)
	check_gt(covered, bare, "volunteers held all month cover the city (%d against %d)" % [covered, bare])
	check_eq(_grid_sum(one_day.city.fire_cover), bare, "volunteers called up for the day cover is drawn cover nothing")
	check(int(one_day.stats.ledger[&"ordinance_cost"]) * 5 < int(always.stats.ledger[&"ordinance_cost"]) + 5,
		"and were paid for their days only (%d against %d)" % [one_day.stats.ledger[&"ordinance_cost"], always.stats.ledger[&"ordinance_cost"]])
