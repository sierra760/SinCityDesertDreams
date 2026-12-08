# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.
"""Offline contracts of the water-supply step: only what a recipe changed reaches the shipped file."""
import copy
import json
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import build_bundled_cities as builder


def document(version, building, wide, underground, facilities, stats, zone=None):
    layers = {"building": builder.pack_layer(building, wide),
              "underground": builder.pack_layer(underground, False)}
    if zone is not None:
        layers["zone"] = builder.pack_layer(zone, False)
    return {"version": version,
            "city": {"funds": 500, "day": 40, "facilities": facilities, "layers": layers},
            "snapshot": {"stats": stats, "systems": {"water": {"consumed": 0}}}}


class WaterMergeTests(unittest.TestCase):
    def test_layers_round_trip_in_both_widths(self):
        cells = [0, 29, 220, 255]
        self.assertEqual(builder.unpack_layer(builder.pack_layer(cells, False), False), cells)
        wide = cells + [262]
        self.assertEqual(builder.unpack_layer(builder.pack_layer(wide, True), True), wide)

    def test_only_recipe_changes_reach_a_shipped_file_in_its_own_layout(self):
        # The shipped file is an older layout: one byte a building, a stale
        # figure the game recounts on opening, and no tourism block.
        shipped = document(1, [0, 29, 0, 130], False, [0, 0, 0, 0], {"3,0": {"key": "old"}},
                           {"population": 0, "water_capacity": 0, "life_expectancy": 50})
        before = document(1, [0, 29, 0, 130], True, [0, 0, 0, 0], {"3,0": {"key": "old", "built_year": 1950}},
                          {"population": 900, "water_capacity": 0, "life_expectancy": 58})
        before["snapshot"]["systems"]["tourism"] = {"served": 0}
        after = copy.deepcopy(before)
        after["city"]["layers"]["building"] = builder.pack_layer([220, 29, 0, 130], True)
        after["city"]["layers"]["underground"] = builder.pack_layer([0, 5, 5, 0], False)
        after["city"]["facilities"]["0,0"] = {"key": "water_pump", "output": 160}
        after["snapshot"]["stats"]["water_capacity"] = 160
        after["snapshot"]["systems"]["water"]["consumed"] = 12
        after["snapshot"]["systems"]["tourism"] = {"served": 3}
        skipped = builder.merge_water(shipped, before, after, "Test")
        self.assertEqual(builder.unpack_layer(shipped["city"]["layers"]["building"], False), [220, 29, 0, 130])
        self.assertEqual(builder.unpack_layer(shipped["city"]["layers"]["underground"], False), [0, 5, 5, 0])
        self.assertEqual(shipped["city"]["facilities"], {"3,0": {"key": "old"}, "0,0": {"key": "water_pump", "output": 160}})
        self.assertEqual(shipped["snapshot"]["stats"], {"population": 0, "water_capacity": 160, "life_expectancy": 50})
        self.assertEqual(shipped["snapshot"]["systems"], {"water": {"consumed": 12}})
        self.assertEqual(skipped, ["snapshot/systems/tourism"])
        self.assertEqual((shipped["city"]["funds"], shipped["city"]["day"]), (500, 40))

    def test_new_records_keep_the_order_the_game_wrote_them_in(self):
        before = document(2, [0, 0], True, [0, 0], {}, {})
        after = copy.deepcopy(before)
        names = [f"{x},{x}" for x in range(40, 0, -1)]
        for name in names:
            after["city"]["facilities"][name] = {"key": "water_pump"}
        shipped = copy.deepcopy(before)
        builder.merge_water(shipped, before, after, "Test")
        self.assertEqual(list(shipped["city"]["facilities"]), names)

    def test_a_cell_the_game_loads_differently_stops_the_merge(self):
        shipped = document(1, [7, 0], False, [0, 0], {}, {})
        before = document(1, [0, 0], True, [0, 0], {}, {})
        after = document(1, [220, 0], True, [0, 0], {}, {})
        with self.assertRaises(SystemExit):
            builder.merge_water(shipped, before, after, "Test")

    def test_a_building_the_old_layout_cannot_hold_stops_the_merge(self):
        shipped = document(1, [0, 0], False, [0, 0], {}, {})
        before = document(1, [0, 0], True, [0, 0], {}, {})
        after = document(1, [262, 0], True, [0, 0], {}, {})
        with self.assertRaises(SystemExit):
            builder.merge_water(shipped, before, after, "Test")

    def test_ground_given_up_to_the_waterworks_is_counted_by_kind(self):
        # Cells: palms under a pump, a grove under a power line, a pocket park
        # under a pump, an empty lot under a pump, open ground under a pump,
        # then trees, a park, a lot and a house that all stay as they are.
        zone = [0, 0, 0, 0x12, 0, 0, 0, 0x11, 0x11]
        before = document(2, [6, 12, 13, 0, 0, 9, 13, 0, 130], True, [0] * 9, {}, {}, zone)
        after = document(2, [220, 15, 220, 220, 220, 9, 13, 0, 130], True, [0] * 9, {}, {},
                         [0xF0, 0, 0xF0, 0xF0, 0xF0, 0, 0, 0x11, 0x11])
        self.assertEqual(builder.ground_used(before, after), {"trees": 2, "parks": 1, "lots": 1})
        self.assertEqual(builder.ground_used(before, before), {"trees": 0, "parks": 0, "lots": 0})

    def test_the_record_says_what_ground_was_given_up(self):
        plain = builder.changes_text({"trees": 0, "parks": 0, "lots": 0})
        self.assertIn("on open, unzoned ground, with pipes", plain)
        self.assertIn("Nothing was removed or replaced;", plain)
        mixed = builder.changes_text({"trees": 29, "parks": 1, "lots": 2})
        self.assertIn("29 flat tiles of natural trees, which were cleared", mixed)
        self.assertIn("1 pocket park tile, which was removed", mixed)
        self.assertIn("2 empty zoned lots", mixed)
        self.assertIn("on open ground, on 29 flat tiles of natural trees, which were cleared, on 1 pocket "
                      "park tile, which was removed, and on 2 empty zoned lots, with pipes", mixed)
        self.assertIn("on open ground and on 6 flat tiles of natural trees, which were cleared, with pipes",
                      builder.changes_text({"trees": 6, "parks": 0, "lots": 0}))
        self.assertNotIn("unzoned", mixed)
        self.assertIn("Nothing else was removed or replaced;", mixed)
        self.assertNotIn("pocket park", builder.changes_text({"trees": 6, "parks": 0, "lots": 0}))

    def test_the_record_says_what_water_system_the_city_was_built_with(self):
        none = {"trees": 0, "parks": 0, "lots": 0}
        self.assertTrue(builder.changes_text(none).startswith("The city was built without a water supply. The listed"))
        had = "The city was built with eight pumps and no treatment plant."
        text = builder.changes_text(none, had)
        self.assertTrue(text.startswith(had + " The listed facilities were placed"))
        self.assertNotIn("without a water supply", text)
        self.assertIn("are as before, the yields of the pumps it already had were worked out again, and the saved", text)
        self.assertNotIn("already had", builder.changes_text(none))

    def test_a_recipe_of_mains_alone_is_recorded_as_mains_and_nothing_else(self):
        none = {"trees": 0, "parks": 0, "lots": 0}
        had = "The city was built with fifteen pumps and no treatment plant."
        recipe = {"had": had, "pipes": [[10, 20, 19, 20], [19, 21, 19, 24]]}
        self.assertTrue(builder.mains_only(recipe))
        self.assertFalse(builder.mains_only({"treatment": [[5, 5]], "pipes": [[1, 1, 2, 1]]}))
        self.assertFalse(builder.mains_only({"power_lines": [[5, 5, 6, 5]], "pipes": [[1, 1, 2, 1]]}))
        self.assertFalse(builder.mains_only({}))
        self.assertEqual(builder.described(recipe), "14 tiles of water pipe")
        text = builder.changes_text(none, had, mains=True, untreated=True, refreshed=False)
        self.assertTrue(text.startswith(had + " Mains were laid with the game's water pipe tool under existing "
                                        "streets, lots and open ground"))
        self.assertIn("No pump, tower or treatment plant was added, and the city still has no treatment plant.", text)
        self.assertIn("Nothing was removed or replaced; the date, treasury, population, names and history are as "
                      "before, and the saved water status was refreshed without a day passing.", text)
        self.assertNotIn("facilities were placed", text)
        self.assertNotIn("worked out again", text)
        treated = builder.changes_text(none, had, mains=True, untreated=False, refreshed=True)
        self.assertIn("No pump, tower or treatment plant was added.", treated)
        self.assertIn("are as before, the yields of the pumps it already had were worked out again, and the saved", treated)
        # Facilities placed in a city whose old pumps already held current yields.
        self.assertNotIn("worked out again", builder.changes_text(none, had, refreshed=False))

    def test_the_record_follows_what_the_step_did_to_treatment_and_old_yields(self):
        pump = {"key": "water_pump", "output": 48}
        before = document(2, [220, 0, 0, 0], True, [0] * 4, {"0,0": dict(pump)}, {})
        after = copy.deepcopy(before)
        self.assertFalse(builder.yields_refreshed(before, after))
        self.assertTrue(builder.untreated(after))
        after["city"]["facilities"]["0,0"]["output"] = 384
        after["city"]["facilities"]["1,0"] = {"key": "water_pump", "output": 160}
        self.assertTrue(builder.yields_refreshed(before, after))
        new_only = copy.deepcopy(before)
        new_only["city"]["facilities"]["1,0"] = {"key": "water_pump", "output": 160}
        self.assertFalse(builder.yields_refreshed(before, new_only), "a new pump is not an old yield")
        plant = document(2, [220, 244, 244, 0], True, [0] * 4, {}, {})
        self.assertFalse(builder.untreated(plant))

    def test_counts_carry_over_only_when_the_city_already_held_part_of_its_recipe(self):
        recipe = {"pumps": [[0, 0]], "treatment": [[1, 0]]}
        earlier = {"trees_cleared": 3, "lots_used": 1}
        fresh = document(2, [6, 6, 6, 0], True, [0] * 4, {}, {}, [0] * 4)
        self.assertEqual(builder.ground_record(fresh, recipe, earlier, {"trees": 2, "parks": 0, "lots": 0}),
                         {"trees": 2, "parks": 0, "lots": 0})
        partly = document(2, [220, 6, 6, 0], True, [0] * 4, {}, {}, [0] * 4)
        self.assertEqual(builder.ground_record(partly, recipe, earlier, {"trees": 2, "parks": 1, "lots": 0}),
                         {"trees": 5, "parks": 1, "lots": 1})
        self.assertEqual(builder.ground_record(partly, recipe, None, {"trees": 2, "parks": 0, "lots": 0}),
                         {"trees": 2, "parks": 0, "lots": 0})

    def test_a_yield_refresh_may_change_pump_yields_and_water_capacity_only(self):
        before = document(2, [220, 0], True, [0, 0], {"3,4": {"key": "water_pump", "output": 48}},
                          {"water_capacity": 48, "population": 9})
        after = copy.deepcopy(before)
        after["city"]["facilities"]["3,4"]["output"] = 384
        after["snapshot"]["stats"]["water_capacity"] = 384
        places = builder.changed_places(before, after)
        self.assertEqual(places, ["/city/facilities/3,4/output", "/snapshot/stats/water_capacity"])
        self.assertTrue(all(builder.YIELD_PLACE.fullmatch(place) for place in places))
        after["city"]["funds"] = 501
        after["city"]["facilities"]["3,4"]["key"] = "water_tower"
        after["snapshot"]["stats"]["population"] = 9.0
        after["snapshot"]["systems"]["water"]["stored"] = 1
        other = [place for place in builder.changed_places(before, after) if not builder.YIELD_PLACE.fullmatch(place)]
        self.assertEqual(other, ["/city/facilities/3,4/key", "/city/funds", "/snapshot/stats/population",
                                 "/snapshot/systems/water/stored"])
        self.assertEqual(builder.changed_places([1, 2], [1, 2, 3], "/list"), ["/list"])

    def test_cities_listed_for_a_yield_refresh_have_no_recipe_and_a_record(self):
        record = json.loads(builder.WATER.read_text())
        self.assertRegex(record["yields"]["date"], r"^\d{4}-\d{2}-\d{2}$")
        names = record["yields"]["cities"]
        self.assertEqual(len(names), len(set(names)))
        self.assertFalse(set(names) & set(record["cities"]), "a city with a recipe has its yields refreshed by it")
        for name in names:
            self.assertTrue((builder.CITIES / f"{name}.sc2d").is_file(), name)
        entry = builder.yields_record("2026-12-07", 15)
        self.assertEqual((entry["date"], entry["pumps"], entry["tool"]), ("2026-12-07", 15, "tools/build_bundled_cities.py"))
        self.assertIn("Nothing was built, removed or replaced, and nothing else in the file changed.", entry["changes"])

    def test_every_recipe_is_described_and_keeps_to_straight_runs(self):
        record = json.loads(builder.WATER.read_text())
        self.assertRegex(record["date"], r"^\d{4}-\d{2}-\d{2}$")
        for name, recipe in record["cities"].items():
            self.assertTrue(recipe["where"].strip(), name)
            # Only a city that was built with pumps of its own may go without new ones.
            self.assertTrue(recipe.get("pumps") or recipe.get("had", "").strip(), name)
            self.assertTrue(recipe.get("had", "The city").startswith("The city"), name)
            self.assertRegex(recipe.get("date", record["date"]), r"^\d{4}-\d{2}-\d{2}$", name)
            self.assertIn("tiles of water pipe", builder.described(recipe))
            # A park is named only where the recipe builds on it.
            built = set()
            for key, (wide, high) in builder.FOOTPRINTS.items():
                for x, y in recipe.get(key, []):
                    built.update((x + dx, y + dy) for dx in range(wide) for dy in range(high))
            for x1, y1, x2, y2 in recipe.get("power_lines", []):
                built.update((x, y) for x in range(min(x1, x2), max(x1, x2) + 1)
                             for y in range(min(y1, y2), max(y1, y2) + 1))
            parks = [tuple(at) for at in recipe.get("remove_parks", [])]
            self.assertEqual(len(parks), len(set(parks)), name)
            for at in parks:
                self.assertIn(at, built, f"{name} names a park at {at} and builds nothing there")
            for key in ("pipes", "power_lines"):
                for x1, y1, x2, y2 in recipe.get(key, []):
                    self.assertTrue(x1 == x2 or y1 == y2, f"{name} {key} {x1},{y1} to {x2},{y2}")
                    # Nothing may be laid on the city limit.
                    self.assertTrue(all(0 < value < 127 for value in (x1, y1, x2, y2)), f"{name} {key}")


if __name__ == "__main__":
    unittest.main()
