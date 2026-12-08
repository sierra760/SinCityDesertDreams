# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Some names stay in the place-name inventory but are never suggested for a
## city or given to a neighboring town, so they never reach a headline either.
extends "res://tests/test_case.gd"

## A sample from each group that must never be offered.
const NEVER: Array[String] = ["Sundown Town", "Dyke", "Shanty Town", "Mustang Ranch",
	"Nellis Air Force Base", "Schweer Housing Area", "Dixie", "Rebel Creek", "Flat Nose",
	"Jungletown", "Kodak", "Heinz", "Tonka", "Lucky Strike", "Shoshone", "Goshute", "Piute",
	"Reservation", "Owyhee", "Duckwater", "Fort McDermitt", "Moapa", "Original",
	"Number One Settlement"]


func test_the_inventory_itself_is_unchanged() -> void:
	check_eq(CityNames.count(), CityNames.INVENTED.size() + NevadaPlaceNames.NAMES.size())
	for name in NEVER:
		check(CityNames.all().has(name), "%s is still in the inventory" % name)


func test_every_withheld_name_is_a_real_inventory_entry() -> void:
	var seen := {}
	for name in CityNames.WITHHELD:
		check(CityNames.all().has(name), "%s is spelled as the inventory spells it" % name)
		check(not seen.has(name), "%s is listed once" % name)
		seen[name] = true
	for name in NEVER:
		check(seen.has(name), "%s is withheld" % name)
	check_eq(CityNames.offered().size(), CityNames.count() - CityNames.WITHHELD.size())
	var offered := CityNames.offered()
	var at := 0
	for name in CityNames.all():
		if at < offered.size() and offered[at] == name:
			at += 1
	check_eq(at, offered.size(), "offered names keep the inventory's order")


func test_suggested_city_names_skip_the_withheld_ones() -> void:
	var pool := CityNames.pool()
	for name in NEVER:
		check(not pool.has(name), "%s is not in the pool towns are named from" % name)
	var rng := SimRng.new(5)
	var offered := {}
	for _i in 60000:
		offered[CityNames.random_name(rng)] = true
	for name in NEVER:
		check(not offered.has(name), "%s is never suggested for a city" % name)
	for name in CityNames.WITHHELD:
		check(not offered.has(name), "%s is never suggested for a city" % name)
	check_gt(offered.size(), 1100, "the rest of the inventory is still suggested")
	for real in ["Las Vegas", "Reno", "Rhyolite", "Goldfield", "Tonopah", "Searchlight", "Winnemucca"]:
		check(offered.has(real), "%s is still suggested" % real)


func test_neighbors_are_never_given_a_withheld_name() -> void:
	var c := flat_city()
	c.name = "Dry Gulch"
	var seen := {}
	for seed_value in 4000:
		var ctx := make_context(c, seed_value)
		var n := NeighborSystem.new()
		ctx.systems[&"neighbors"] = n
		n.setup(ctx)
		for edge in NeighborParams.EDGE_COUNT:
			seen[n.neighbor_name(edge)] = true
	check_gt(seen.size(), 1100, "the sample covers nearly every name")
	for name in CityNames.WITHHELD:
		check(not seen.has(name), "%s never names a neighbor" % name)
	for name in NEVER:
		check(not seen.has(name), "%s never names a neighbor" % name)
