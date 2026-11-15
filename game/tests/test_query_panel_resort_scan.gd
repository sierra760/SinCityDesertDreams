# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Inspect counts a resort's lots for its shared casino ledger. The open
## inspector is refreshed after every simulated day (every frame at Fastest),
## so the count must stay exact without walking the whole map in script.
extends "res://tests/test_case.gd"


## The reference count: every tile, one per footprint anchor.
static func _brute_count(city: City, code: int) -> int:
	var count := 0
	for y in City.HEIGHT:
		for x in City.WIDTH:
			if city.building_at(x, y) == code and city.anchor_of(x, y) == Vector2i(x, y): count += 1
	return count


func test_lot_count_matches_a_full_scan() -> void:
	var city := flat_city()
	var comstock := Buildings.ARCOLOGY_COMSTOCK
	check_eq(QueryPanel.resort_lot_count(city, comstock), 0, "no resort yet")
	for anchor: Vector2i in [Vector2i(10, 10), Vector2i(20, 10), Vector2i(0, 0), Vector2i(124, 124), Vector2i(60, 90)]:
		city.stamp_building(anchor.x, anchor.y, comstock)
		check_eq(QueryPanel.resort_lot_count(city, comstock), _brute_count(city, comstock), "after a lot at %s" % anchor)
	check_eq(QueryPanel.resort_lot_count(city, comstock), 5)
	check_eq(QueryPanel.resort_lot_count(city, 0), 0, "no code, no lots")
	var loaded := SaveFormat.load("res://assets/cities/La Presa.sc2d")
	var presa: City = loaded.get("city")
	check(presa != null, "fixture: La Presa loads")
	if presa == null: return
	for code: int in [Buildings.ARCOLOGY_COMSTOCK, 252, 253, 254, Buildings.id_of(&"com_corner_store")]:
		check_eq(QueryPanel.resort_lot_count(presa, code), _brute_count(presa, code), "La Presa code %d" % code)


func test_lot_count_is_cheap_enough_to_run_every_frame() -> void:
	var city := flat_city()
	city.stamp_building(10, 10, Buildings.ARCOLOGY_COMSTOCK)
	var started := Time.get_ticks_usec()
	for i in 20: QueryPanel.resort_lot_count(city, Buildings.ARCOLOGY_COMSTOCK)
	var each_ms := float(Time.get_ticks_usec() - started) / 20.0 / 1000.0
	check(each_ms < 1.0, "a count takes %.3f ms" % each_ms)
