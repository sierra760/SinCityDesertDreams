# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.
"""Offline contracts of the dezoning step: only unbuilt zoned tiles lose their zoning."""
from __future__ import annotations
import copy
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import build_bundled_cities as tool  # noqa: E402

POWER = 0xC0  # conducts power, powered
WATER = 0x30  # conducts water, watered


def document(building: list[int], zone: list[int], flags: list[int]) -> dict:
    return {"city": {"funds": 500, "day": 40, "facilities": {"0,0": {"key": "water_pump", "output": 160}},
                     "layers": {"building": tool.pack_layer(building, True), "zone": tool.pack_layer(zone, False),
                                "flags": tool.pack_layer(flags, False),
                                "underground": tool.pack_layer([0] * len(building), False)}},
            "snapshot": {"stats": {"unpowered_buildings": 0, "water_capacity": 160}}}


def pair() -> tuple[dict, dict]:
    # Cells: a bare lot, rubble on a lot, trees on a lot, a power line on a
    # lot over a main, a house, open ground.
    building = [0, 2, 9, 15, 130, 0]
    before = document(building, [0xF1, 0x02, 0x04, 0xF8, 0xF1, 0], [POWER, POWER, 0x80, POWER | WATER, POWER, 0])
    after = document(building, [0, 0, 0, 0, 0xF1, 0], [0, 0, 0, POWER | WATER, POWER, 0])
    return before, after


def test_dezoned_tiles_are_counted_by_zone_and_by_what_stands_on_them():
    before, after = pair()
    assert tool.dezone_problems(before, after) == []
    assert tool.dezoned(before, after) == {
        "tiles": 4,
        "by_zone": {"Light Residential": 1, "Dense Residential": 1, "Dense Commercial": 1, "Airport": 1},
        "by_ground": {"bare ground": 1, "rubble": 1, "natural trees": 1, "power line": 1}}
    assert tool.dezoned(before, before) == {"tiles": 0, "by_zone": {}, "by_ground": {}}
    # Counts are listed in the game's order of zones, whatever the map's.
    mixed = document([0, 9, 0], [0x08, 0x01, 0x01], [0, 0, 0])
    counts = tool.dezoned(mixed, document([0, 9, 0], [0, 0, 0], [0, 0, 0]))
    assert list(counts["by_zone"].items()) == [("Light Residential", 2), ("Airport", 1)]
    assert list(counts["by_ground"].items()) == [("bare ground", 2), ("natural trees", 1)]


def test_only_zoning_and_the_power_status_of_the_dezoned_tiles_may_change():
    before, after = pair()
    built = copy.deepcopy(after)
    built["city"]["layers"]["zone"] = tool.pack_layer([0, 0, 0, 0, 0, 0], False)
    assert tool.dezone_problems(before, built) == ["zone cell 4 holds a building and lost its zoning"]
    rezoned = copy.deepcopy(after)
    rezoned["city"]["layers"]["zone"] = tool.pack_layer([0x03, 0, 0, 0, 0xF1, 0], False)
    assert tool.dezone_problems(before, rezoned) == ["zone cell 0 changed to 3, not to unzoned"]
    dark = copy.deepcopy(after)
    dark["city"]["layers"]["flags"] = tool.pack_layer([0, 0, 0, POWER | WATER, 0, 0], False)
    assert tool.dezone_problems(before, dark) == ["flags cell 4 changed away from a dezoned tile"]
    dry = copy.deepcopy(after)
    dry["city"]["layers"]["flags"] = tool.pack_layer([0, 0, 0, POWER, POWER, 0], False)
    assert tool.dezone_problems(before, dry) == ["flags cell 3 changed more than its power status"]
    swept = copy.deepcopy(after)
    swept["city"]["layers"]["building"] = tool.pack_layer([0, 0, 9, 15, 130, 0], True)
    assert tool.dezone_problems(before, swept) == ["/city/layers/building changed"]
    farm, farmed = copy.deepcopy(before), copy.deepcopy(after)
    for doc in (farm, farmed):
        doc["city"]["agricultural_parcels"] = {"records": [{"id": 1, "members": [2, 5]}]}
    assert tool.dezone_problems(farm, farmed) == ["zone cell 2 belongs to a farm parcel and lost its zoning"]
    other = copy.deepcopy(after)
    other["city"]["funds"] = 496
    other["city"]["facilities"]["0,0"]["output"] = 0
    other["snapshot"]["stats"]["unpowered_buildings"] = 1
    assert tool.dezone_problems(before, other) == ["/city/facilities/0,0/output changed", "/city/funds changed",
                                                   "/snapshot/stats/unpowered_buildings changed"]


def test_the_record_lists_what_was_dezoned():
    before, after = pair()
    record = tool.dezone_record("2026-12-07", tool.dezoned(before, after))
    assert (record["date"], record["tool"], record["tiles"]) == ("2026-12-07", "tools/build_bundled_cities.py", 4)
    assert record["by_zone"] == {"Light Residential": 1, "Dense Residential": 1, "Dense Commercial": 1, "Airport": 1}
    assert record["by_ground"] == {"bare ground": 1, "rubble": 1, "natural trees": 1, "power line": 1}
    assert "De-zone tool" in record["changes"]
    assert "Trees, rubble and power lines stand as they did" in record["changes"]
    assert re.fullmatch(r"\d{4}-\d{2}-\d{2}", tool.DEZONE_DATE)


def test_a_later_run_adds_to_the_record_it_finds():
    earlier = {"date": "2026-12-07", "tool": "tools/build_bundled_cities.py", "tiles": 3,
               "by_zone": {"Airport": 2, "Seaport": 1}, "by_ground": {"bare ground": 3}, "changes": "x"}
    record = tool.dezone_record("2027-01-02", {"tiles": 2, "by_zone": {"Airport": 1, "Light Residential": 1},
                                               "by_ground": {"natural trees": 2}}, earlier)
    assert (record["date"], record["tiles"]) == ("2027-01-02", 5)
    assert record["by_zone"] == {"Airport": 3, "Seaport": 1, "Light Residential": 1}
    assert record["by_ground"] == {"bare ground": 3, "natural trees": 2}
    assert list(record["by_zone"]) == ["Light Residential", "Airport", "Seaport"]


def test_zone_names_and_open_ground_follow_the_game():
    zones = (tool.ROOT / "game/scripts/core/zones.gd").read_text()
    numbers = {name: int(value) for name, value in re.findall(r"^const (\w+) := (\d+)$", zones, re.M)}
    names = dict(re.findall(r"^\t(\w+): \"([^\"]+)\",$", zones.split("const NAMES := {")[1].split("}")[0], re.M))
    game = {numbers[key]: text for key, text in names.items() if key != "NONE"}
    assert tool.ZONE_NAMES == game
    assert tool.MILITARY_ZONE == numbers["MILITARY"]
    buildings = (tool.ROOT / "game/scripts/core/buildings.gd").read_text()
    ids = {name: int(value) for name, value in re.findall(r"^const (\w+) := (\d+)$", buildings, re.M)}
    assert tool.RUBBLE == (ids["RUBBLE_1"], ids["RUBBLE_4"])
    assert tool.TREES == (ids["TREES_1"], ids["TREES_7"])
    assert tool.POWER_LINES == (ids["POWER_LINE_FIRST"], ids["POWER_LINE_LAST"])
    assert [tool.open_ground(code) for code in (0, 1, 4, 5, 6, 12, 13, 14, 28, 29, 130)] == [
        "bare ground", "rubble", "rubble", None, "natural trees", "natural trees", None, "power line",
        "power line", None, None]
