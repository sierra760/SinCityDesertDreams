# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
"""Storing the game's automatic station names in a shipped city file."""
from __future__ import annotations
import copy
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import build_bundled_cities as tool  # noqa: E402


def record(name: str, ids: list[str], suffix: str = "0") -> dict:
    shown = name if suffix == "0" else f"{name} {suffix}"
    return {"base_name": name, "display_name": shown, "source_street_ids": ids, "suffix": suffix}


def document() -> dict:
    return {"header": {"name": "Test"}, "city": {"facilities": {"9,9": {"name": "Depot"}}, "street_naming": {
        "links": {"a": "1", "b": "2"}, "next_street_id": "3", "schema": "1",
        "streets": {"1": "Palm Avenue", "2": "Fremont Street"},
        "station_auto": {"4,4": record("Palm Avenue", ["1"])}}}}


def test_new_station_names_are_stored_and_listed():
    shipped = document()
    naming = copy.deepcopy(shipped["city"]["street_naming"])
    naming["station_auto"]["7,2"] = record("Palm Avenue", ["1"], "2")
    assert tool.merge_station_names(shipped, naming) == ["7,2"]
    assert shipped["city"]["street_naming"]["station_auto"] == {
        "4,4": record("Palm Avenue", ["1"]), "7,2": record("Palm Avenue", ["1"], "2")}
    assert shipped["city"]["facilities"] == {"9,9": {"name": "Depot"}}
    assert shipped["header"] == {"name": "Test"}


def test_settled_names_leave_the_document_alone():
    shipped = document()
    before = copy.deepcopy(shipped)
    assert tool.merge_station_names(shipped, copy.deepcopy(shipped["city"]["street_naming"])) == []
    assert shipped == before


def test_a_station_that_lost_its_street_is_listed_too():
    shipped = document()
    naming = copy.deepcopy(shipped["city"]["street_naming"])
    naming["station_auto"] = {}
    assert tool.merge_station_names(shipped, naming) == ["4,4"]
    assert shipped["city"]["street_naming"]["station_auto"] == {}


@pytest.mark.parametrize("field,value", [("streets", {"1": "Palm Avenue"}), ("links", {"a": "1"}),
                                         ("next_street_id", "4"), ("schema", "2")])
def test_anything_but_station_names_stops_the_merge(field, value):
    shipped = document()
    before = copy.deepcopy(shipped)
    naming = copy.deepcopy(shipped["city"]["street_naming"])
    naming[field] = value
    naming["station_auto"]["7,2"] = record("Fremont Street", ["2"])
    with pytest.raises(ValueError):
        tool.merge_station_names(shipped, naming)
    assert shipped == before
