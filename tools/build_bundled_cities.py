#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.
"""Build the included cities as native `.sc2d` saves.

Classic `.sc2` sources in game/assets/cities are imported by the game host
inside an isolated project copy (with its own user data) and saved exactly as a
player's Import Classic City → Save would write them. Already-native sources
are copied before the curation pass. Street naming and resort variety are
applied to every output. Only `.sc2d` files and provenance.json are exported;
the classic sources stay in the repository as conversion inputs and fixtures.

    python3 tools/build_bundled_cities.py --native "Adaven=/path/to/Adaven.sc2d"
    python3 tools/build_bundled_cities.py --city "Oro Canyon"
    python3 tools/build_bundled_cities.py --water-only
    python3 tools/build_bundled_cities.py --yields-only
    python3 tools/build_bundled_cities.py --dezone-only
    python3 tools/build_bundled_cities.py --stations-only

Classic cities are saved under their catalog name. Without --city every classic
city is rebuilt; existing provenance entries for cities not rebuilt are kept.

--stations-only stores, in the files as they stand, the automatic station names
the game works out on opening each city (rail and subway stations named after
the streets they open onto). Stations a player named are left alone. Run it
last, after any step that changes what stands beside a station.

The water step gives the cities listed in bundled_city_water.json a water supply.
Several classic cities were built without one. Each recipe names where pumps,
treatment plants, power lines and pipe runs go; the game's own construction
tools place them on open ground or empty zoned lots and under existing streets,
clearing flat ground under natural trees and removing the flat pocket parks a
recipe names, with the treasury left as saved and without a day passing, and
only what that changes is written into the shipped file. --water-only runs just
this step on the files as they stand; a city that already holds its recipe is
left alone, and one that holds part of it gets the rest. A city that was built
with pumps and mains of its own may have a recipe of mains alone, for the
buildings its own mains did not reach. With TEST_GAME_PATH set the step runs
in that project (which must name its own user-data directory) instead of a
temporary copy.

--yields-only builds nothing. A city file holds the yield of each pump as it
was saved, and the game reads that figure until the city's first month passes.
For the cities listed under `yields` in bundled_city_water.json the step works
each pump's yield out again from the map and stores it with the water capacity
that follows; a city that already holds those yields is left alone, and the
step stops if anything else in a file would change. A city with a water recipe
is not listed: the water step works out its old pumps' yields itself.

--dezone-only takes the zoning off the unbuilt zoned land of every included
city, with the player's De-zone tool: zoned tiles that hold only bare ground,
rubble, natural trees or a standalone power line. Whatever stands on a tile
stays. Tiles of farm parcels and everything built keep their zoning, and
military land is not the tool's to clear. The step stops if anything would
change in a file other than that zoning and the power status of the same
tiles, and a city with no unbuilt zoned land is left alone. It runs after the
water step, which may stand a power line on an empty lot; a full build runs
both in that order.
"""

from __future__ import annotations

import argparse
import base64
import contextlib
import hashlib
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import run_tests  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
CITIES = ROOT / "game" / "assets" / "cities"
WATER = Path(__file__).with_name("bundled_city_water.json")
WIDE_LAYERS = ("altitude", "building")  # two bytes a cell, low byte first
FOOTPRINTS = {"pumps": (1, 1), "treatment": (2, 2), "desalination": (3, 3), "towers": (2, 2)}
FACILITY_IDS = {"pumps": 220, "treatment": 244, "desalination": 250, "towers": 235}  # building codes
RUBBLE = (1, 4)
TREES = (6, 12)  # natural trees, lone palm to woodland
POCKET_PARK = 13
POWER_LINES = (14, 28)  # standalone lines
ZONE_NAMES = {1: "Light Residential", 2: "Dense Residential", 3: "Light Commercial", 4: "Dense Commercial",
              5: "Light Industrial", 6: "Dense Industrial", 7: "Military", 8: "Airport", 9: "Seaport",
              10: "Low-density Agriculture", 11: "High-density Agriculture"}
MILITARY_ZONE = 7
POWER_STATUS = 0xC0  # tile flags: conducts power, powered
GROUNDS = ("bare ground", "rubble", "natural trees", "power line", "a building")
DEZONE_DATE = "2026-12-07"
FACILITY_WORDS = {"pumps": "water pump", "treatment": "water treatment plant", "desalination": "desalination plant",
                  "towers": "water tower"}
YIELD_PLACE = re.compile(r"/city/facilities/[^/]+/output|/snapshot/stats/water_capacity")
CLASSIC = ["Aliso Niguel", "Foothills Ranch", "Grant Pass - Soledad", "La Presa",
           "Lawndale", "Magnolia Township", "Oro Canyon", "Salton Shores", "Valle del Mar"]


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def engine_version(godot: str) -> str:
    return subprocess.run([godot, "--version"], capture_output=True, text=True).stdout.strip()


def convert(godot: str, names: list[str], output: Path) -> None:
    with run_tests.isolated_test_project(ROOT / "game") as project:
        subprocess.run([godot, "--headless", "--audio-driver", "Dummy", "--path", str(project), "--import"],
                       check=False, capture_output=True)
        proc = subprocess.run([godot, "--headless", "--audio-driver", "Dummy", "--path", str(project),
                               "-s", "res://tools/build_bundled_cities.gd", "--", str(output)] + names,
                              capture_output=True, text=True, timeout=1800)
        print(proc.stdout + proc.stderr)
        ok, reason = run_tests.classify_output(proc.returncode, proc.stdout + proc.stderr)
        if not ok:
            sys.exit(f"conversion failed: {reason}")


@contextlib.contextmanager
def engine_project():
    override = os.environ.get("TEST_GAME_PATH")
    if override:
        yield Path(override).resolve()
        return
    with run_tests.isolated_test_project(ROOT / "game") as project:
        subprocess.run([run_tests.find_godot(), "--headless", "--audio-driver", "Dummy", "--path", str(project), "--import"],
                       check=False, capture_output=True)
        yield project


def water_step(godot: str, project: Path, args: list, script: str = "bundled_city_water.gd",
               what: str = "water supply") -> str:
    proc = subprocess.run([godot, "--headless", "--audio-driver", "Dummy", "--path", str(project),
                           "-s", "res://tools/" + script, "--"] + [str(arg) for arg in args],
                          capture_output=True, text=True, timeout=3600)
    output = proc.stdout + proc.stderr
    print(output)
    ok, reason = run_tests.classify_output(proc.returncode, output)
    if not ok:
        sys.exit(f"{what} step failed: {reason}")
    return output


def unpack_layer(text: str, wide: bool) -> list[int]:
    raw = zlib.decompress(base64.b64decode(text))
    if not wide:
        return list(raw)
    return [raw[i] | (raw[i + 1] << 8) for i in range(0, len(raw), 2)]


def pack_layer(cells: list[int], wide: bool) -> str:
    raw = bytes(cells) if not wide else b"".join(cell.to_bytes(2, "little") for cell in cells)
    return base64.b64encode(zlib.compress(raw)).decode("ascii")


def carry(target, before, after, path: str, skipped: list[str]) -> None:
    """Copy into `target` every value that differs between `before` and `after`."""
    for key in [key for key in before if key not in after] + list(after):
        here = f"{path}/{key}"
        if key not in after:
            target.pop(key, None)
        elif key not in before:
            target[key] = after[key]
        elif before[key] != after[key]:
            old, new = before[key], after[key]
            if key not in target:
                # The game derives this block when it opens the file as shipped.
                skipped.append(here)
            elif isinstance(old, dict) and isinstance(new, dict) and isinstance(target[key], dict):
                carry(target[key], old, new, here, skipped)
            elif (isinstance(old, list) and isinstance(new, list) and isinstance(target[key], list)
                  and len(old) == len(new) == len(target[key])):
                for index, (a, b) in enumerate(zip(old, new)):
                    if a == b:
                        continue
                    if isinstance(a, dict) and isinstance(b, dict) and isinstance(target[key][index], dict):
                        carry(target[key][index], a, b, f"{here}/{index}", skipped)
                    else:
                        target[key][index] = b
            else:
                target[key] = new


def merge_water(shipped: dict, before: dict, after: dict, name: str) -> list[str]:
    """Write what the recipe changed into the shipped document, in its own layout."""
    version = int(shipped["version"])
    layers = shipped["city"]["layers"]
    for layer, text in after["city"]["layers"].items():
        if text == before["city"]["layers"][layer]:
            continue
        wide = layer in WIDE_LAYERS
        old, new = unpack_layer(before["city"]["layers"][layer], wide), unpack_layer(text, wide)
        mine_wide = wide and not (layer == "building" and version == 1)
        mine = unpack_layer(layers[layer], mine_wide)
        for index, (a, b) in enumerate(zip(old, new)):
            if a == b:
                continue
            if mine[index] != a:
                sys.exit(f"{name}: {layer} cell {index} is not as the game loads it")
            if not mine_wide and b > 255:
                sys.exit(f"{name}: {layer} cell {index} does not fit the file's format")
            mine[index] = b
        layers[layer] = pack_layer(mine, mine_wide)
    skipped: list[str] = []
    city_before = {key: value for key, value in before["city"].items() if key != "layers"}
    city_after = {key: value for key, value in after["city"].items() if key != "layers"}
    carry(shipped["city"], city_before, city_after, "city", skipped)
    carry(shipped["snapshot"], before["snapshot"], after["snapshot"], "snapshot", skipped)
    return skipped


def described(recipe: dict) -> str:
    parts = []
    for key, word in FACILITY_WORDS.items():
        count = len(recipe.get(key, []))
        if count:
            parts.append(f"{count} {word}{'s' if count != 1 else ''}")
    tiles = {"pipes": 0, "power_lines": 0}
    for key in tiles:
        for x1, y1, x2, y2 in recipe.get(key, []):
            tiles[key] += (abs(x2 - x1) + 1) * (abs(y2 - y1) + 1)
    if tiles["power_lines"]:
        parts.append(f"{tiles['power_lines']} power line tile{'s' if tiles['power_lines'] != 1 else ''}")
    parts.append(f"{tiles['pipes']} tiles of water pipe")
    return ", ".join(parts)


def ground_used(before: dict, after: dict) -> dict:
    """Count the tree tiles, pocket park tiles and empty zoned lots a recipe built on."""
    was = unpack_layer(before["city"]["layers"]["building"], True)
    now = unpack_layer(after["city"]["layers"]["building"], True)
    zone = unpack_layer(before["city"]["layers"]["zone"], False)
    used = {"trees": 0, "parks": 0, "lots": 0}
    for index, (old, new) in enumerate(zip(was, now)):
        if old == new:
            continue
        if TREES[0] <= old <= TREES[1]:
            used["trees"] += 1
        elif old == POCKET_PARK:
            used["parks"] += 1
        elif old == 0 and zone[index] & 0x0F:
            used["lots"] += 1
    return used


def ground_record(before: dict, recipe: dict, earlier: dict | None, used: dict) -> dict:
    """Totals for the city's record: this step's counts, added to the earlier
    record's when the city already held part of its recipe."""
    held = unpack_layer(before["city"]["layers"]["building"], True)
    width = math.isqrt(len(held))
    standing = any(held[y * width + x] == FACILITY_IDS[key] for key in FACILITY_IDS for x, y in recipe.get(key, []))
    total = dict(used)
    if standing and earlier:
        total["trees"] += int(earlier.get("trees_cleared", 0))
        total["parks"] += int(earlier.get("parks_removed", 0))
        total["lots"] += int(earlier.get("lots_used", 0))
    return total


def mains_only(recipe: dict) -> bool:
    """True for a recipe that lays mains and builds nothing on the surface."""
    surface = any(recipe.get(key) for key in (*FACILITY_IDS, "power_lines"))
    return bool(recipe.get("pipes")) and not surface


def untreated(document: dict) -> bool:
    """True when the city holds no water treatment plant."""
    return FACILITY_IDS["treatment"] not in unpack_layer(document["city"]["layers"]["building"], True)


def yields_refreshed(before: dict, after: dict) -> bool:
    """True when the step changed the saved yield of a pump the city already had."""
    now = after["city"]["facilities"]
    return any(record.get("key") == "water_pump" and place in now and now[place].get("output") != record.get("output")
               for place, record in before["city"]["facilities"].items())


def changes_text(used: dict, had: str | None = None, *, mains: bool = False, untreated: bool = False,
                 refreshed: bool = True) -> str:
    """What the record says was done. `had` describes the water system of a
    city that was built with one; without it the city had none. `mains` marks
    a recipe that only lays mains, `untreated` a city left without a treatment
    plant, and `refreshed` whether the yields of pumps the city already had
    changed."""
    def count(number: int, one: str, many: str) -> str:
        return f"{number} {one if number == 1 else many}"

    ground = []
    if used["trees"]:
        ground.append(count(used["trees"], "flat tile of natural trees, which was cleared",
                            "flat tiles of natural trees, which were cleared"))
    if used["parks"]:
        ground.append(count(used["parks"], "pocket park tile, which was removed",
                            "pocket park tiles, which were removed"))
    if used["lots"]:
        ground.append(count(used["lots"], "empty zoned lot", "empty zoned lots"))
    if not ground:
        where = "on open, unzoned ground"
    elif len(ground) == 1:
        where = f"on open ground and on {ground[0]}"
    else:
        where = "on open ground, on " + ", on ".join(ground[:-1]) + f", and on {ground[-1]}"
    kept = "Nothing was removed or replaced" if not (used["trees"] or used["parks"]) else \
        "Nothing else was removed or replaced"
    built = had or "The city was built without a water supply."
    yields = "the yields of the pumps it already had were worked out again, " if had and refreshed else ""
    if mains:
        plant = ", and the city still has no treatment plant" if untreated else ""
        done = ("Mains were laid with the game's water pipe tool under existing streets, lots and open ground, "
                f"to the buildings the city's own mains did not reach. No pump, tower or treatment plant was added{plant}.")
    else:
        done = (f"The listed facilities were placed with the game's construction tools {where}, with pipes "
                "under existing streets, lots and open ground.")
    return (f"{built} {done} {kept}; the date, treasury, population, names and history "
            f"are as before, {yields}and the saved water status was refreshed without a day passing.")


def merged_candidate(name: str, output: Path) -> tuple[Path, dict, dict] | None:
    """Write what an engine step changed for a city into a copy of its shipped
    file. Returns the copy with the documents from before and after the step,
    or None when the step left the city alone."""
    after_path = output / f"{name}.after.json"
    if not after_path.is_file():
        return None
    path = CITIES / f"{name}.sc2d"
    text = path.read_text()
    shipped = json.loads(text)
    if json.dumps(shipped, ensure_ascii=False, separators=(",", ":")) + "\n" != text:
        sys.exit(f"{name}: the shipped file is not in the layout this tool writes")
    header = dict(shipped["header"])
    before = json.loads((output / f"{name}.before.json").read_text())
    after = json.loads(after_path.read_text())
    skipped = merge_water(shipped, before, after, name)
    if shipped["header"] != header:
        sys.exit(f"{name}: the header changed")
    for item in skipped:
        print(f"{name}: {item} is left for the game to derive on opening")
    candidate = output / path.name
    candidate.write_text(json.dumps(shipped, ensure_ascii=False, separators=(",", ":")) + "\n")
    return candidate, before, after


def water(godot: str, only: list[str] | None = None) -> list[str]:
    """Give every listed city that still lacks it the water supply in its recipe."""
    record = json.loads(WATER.read_text())
    names = [name for name in record["cities"] if not only or name in only]
    if not names:
        return []
    done = []
    with engine_project() as project, tempfile.TemporaryDirectory(prefix="sincity-water-") as temporary:
        output = Path(temporary)
        water_step(godot, project, ["apply", WATER, output] + [CITIES / f"{name}.sc2d" for name in names])
        candidates = []
        grounds = {}
        for name in names:
            merged = merged_candidate(name, output)
            if merged is None:
                continue  # already holds its recipe
            candidate, before, after = merged
            candidates.append((name, candidate))
            grounds[name] = (before, ground_used(before, after), untreated(after), yields_refreshed(before, after))
        if candidates:
            # Each candidate must open as the city the game built, without a
            # water warning, and stay supplied through a year that is not saved.
            water_step(godot, project, ["same", output] + [path for _, path in candidates])
            water_step(godot, project, ["check"] + [path for _, path in candidates])
        provenance_path = CITIES / "provenance.json"
        provenance = json.loads(provenance_path.read_text())
        entries = {entry["name"]: entry for entry in provenance["cities"]}
        for name, candidate in candidates:
            shutil.copyfile(candidate, CITIES / candidate.name)
            recipe = record["cities"][name]
            entries[name].update(bytes=candidate.stat().st_size, sha256=sha256(CITIES / candidate.name))
            before, used, no_plant, refreshed = grounds[name]
            used = ground_record(before, recipe, entries[name].get("water_supply"), used)
            entries[name]["water_supply"] = {
                "date": recipe.get("date", record["date"]), "tool": "tools/build_bundled_cities.py",
                "recipe": "tools/" + WATER.name, "added": described(recipe), "where": recipe["where"]}
            for key, field in (("trees", "trees_cleared"), ("parks", "parks_removed"), ("lots", "lots_used")):
                if used[key]:
                    entries[name]["water_supply"][field] = used[key]
            entries[name]["water_supply"]["changes"] = changes_text(
                used, recipe.get("had"), mains=mains_only(recipe), untreated=no_plant, refreshed=refreshed)
            done.append(name)
        if candidates:
            provenance_path.write_text(json.dumps(provenance, ensure_ascii=False, indent=2) + "\n")
    return done


def changed_places(before, after, here: str = "") -> list[str]:
    """Every place where two documents differ, as slash-separated paths."""
    if isinstance(before, dict) and isinstance(after, dict):
        places = []
        for key in sorted(set(before) | set(after)):
            if key in before and key in after:
                places += changed_places(before[key], after[key], f"{here}/{key}")
            else:
                places.append(f"{here}/{key}")
        return places
    if isinstance(before, list) and isinstance(after, list) and len(before) == len(after):
        return [place for index, (a, b) in enumerate(zip(before, after))
                for place in changed_places(a, b, f"{here}/{index}")]
    return [] if type(before) is type(after) and before == after else [here]


def yields_record(date: str, pumps: int) -> dict:
    """What provenance says of a city whose saved pump yields were worked out again."""
    return {"date": date, "tool": "tools/build_bundled_cities.py", "pumps": pumps,
            "changes": "The file held pump yields from earlier rules of the game, when a pump gave about an "
                       "eighth of what it gives now, and the game reads a saved yield until the city's first "
                       "month passes. The yield of each pump was worked out again from the map, as for a pump "
                       "just built, and the saved water capacity with it. Nothing was built, removed or "
                       "replaced, and nothing else in the file changed."}


def yields(godot: str, only: list[str] | None = None) -> dict[str, int]:
    """Work out again the pump yields saved in the cities listed under `yields`.

    Returns how many pumps changed in each city that was written."""
    listed = json.loads(WATER.read_text())["yields"]
    names = [name for name in listed["cities"] if not only or name in only]
    done: dict[str, int] = {}
    if not names:
        return done
    with engine_project() as project, tempfile.TemporaryDirectory(prefix="sincity-yields-") as temporary:
        output = Path(temporary)
        water_step(godot, project, ["yields", output] + [CITIES / f"{name}.sc2d" for name in names])
        candidates = []
        for name in names:
            merged = merged_candidate(name, output)
            if merged is None:
                continue  # already holds the yields its map gives
            candidate, before, after = merged
            places = changed_places(before, after)
            other = [place for place in places if not YIELD_PLACE.fullmatch(place)]
            if other:
                sys.exit(f"{name}: more than the pump yields would change: {', '.join(other[:10])}")
            done[name] = sum(place.endswith("/output") for place in places)
            candidates.append(candidate)
        if candidates:
            water_step(godot, project, ["same", output] + candidates)
        provenance_path = CITIES / "provenance.json"
        provenance = json.loads(provenance_path.read_text())
        entries = {entry["name"]: entry for entry in provenance["cities"]}
        for candidate in candidates:
            shutil.copyfile(candidate, CITIES / candidate.name)
            entries[candidate.stem].update(bytes=candidate.stat().st_size, sha256=sha256(CITIES / candidate.name))
            entries[candidate.stem]["pump_yields"] = yields_record(listed["date"], done[candidate.stem])
        if candidates:
            provenance_path.write_text(json.dumps(provenance, ensure_ascii=False, indent=2) + "\n")
    return done


def open_ground(code: int) -> str | None:
    """What a zoned lot may develop over, named; None for anything built."""
    if code == 0:
        return "bare ground"
    if RUBBLE[0] <= code <= RUBBLE[1]:
        return "rubble"
    if TREES[0] <= code <= TREES[1]:
        return "natural trees"
    if POWER_LINES[0] <= code <= POWER_LINES[1]:
        return "power line"
    return None


def dezoned(before: dict, after: dict) -> dict:
    """Count the tiles that lost their zoning, by zone and by what stands on them."""
    was = unpack_layer(before["city"]["layers"]["zone"], False)
    now = unpack_layer(after["city"]["layers"]["zone"], False)
    held = unpack_layer(before["city"]["layers"]["building"], True)
    tiles, zones, grounds = 0, {}, {}
    for old, new, code in zip(was, now, held):
        if old == new:
            continue
        tiles += 1
        zone, ground = ZONE_NAMES[old & 0x0F], open_ground(code) or "a building"
        zones[zone] = zones.get(zone, 0) + 1
        grounds[ground] = grounds.get(ground, 0) + 1
    return {"tiles": tiles, "by_zone": in_order(zones, ZONE_NAMES.values()), "by_ground": in_order(grounds, GROUNDS)}


def in_order(counts: dict, order) -> dict:
    """The counts listed in a fixed order of names."""
    return {name: counts[name] for name in order if name in counts}


def dezone_problems(before: dict, after: dict) -> list[str]:
    """Everything the dezoning step changed that it may not: anything but the
    zoning of unbuilt tiles outside farm parcels and the power status of those
    same tiles."""
    problems = []
    layers = ("/city/layers/zone", "/city/layers/flags")
    was = unpack_layer(before["city"]["layers"]["zone"], False)
    now = unpack_layer(after["city"]["layers"]["zone"], False)
    held = unpack_layer(before["city"]["layers"]["building"], True)
    farmed = {cell for record in before["city"].get("agricultural_parcels", {}).get("records", [])
              for cell in record["members"]}
    cleared = set()
    for index, (old, new) in enumerate(zip(was, now)):
        if old == new:
            continue
        cleared.add(index)
        if new != 0:
            problems.append(f"zone cell {index} changed to {new}, not to unzoned")
        elif old & 0x0F == MILITARY_ZONE:
            problems.append(f"zone cell {index} is military land and lost its zoning")
        elif index in farmed:
            problems.append(f"zone cell {index} belongs to a farm parcel and lost its zoning")
        elif open_ground(held[index]) is None:
            problems.append(f"zone cell {index} holds a building and lost its zoning")
    lit = unpack_layer(before["city"]["layers"]["flags"], False)
    for index, (old, new) in enumerate(zip(lit, unpack_layer(after["city"]["layers"]["flags"], False))):
        if old == new:
            continue
        if index not in cleared:
            problems.append(f"flags cell {index} changed away from a dezoned tile")
        elif old & ~POWER_STATUS != new & ~POWER_STATUS:
            problems.append(f"flags cell {index} changed more than its power status")
    return problems + [f"{place} changed" for place in changed_places(before, after) if place not in layers]


def dezone_record(date: str, counts: dict, earlier: dict | None = None) -> dict:
    """What provenance says of a city whose unbuilt zoned land was dezoned.
    A later run that finds more adds its counts to the record it finds."""
    total = {"tiles": counts["tiles"], "by_zone": dict(counts["by_zone"]), "by_ground": dict(counts["by_ground"])}
    if earlier:
        total["tiles"] += int(earlier["tiles"])
        for field in ("by_zone", "by_ground"):
            merged = dict(earlier[field])
            for key, number in counts[field].items():
                merged[key] = merged.get(key, 0) + number
            total[field] = in_order(merged, ZONE_NAMES.values() if field == "by_zone" else GROUNDS)
    return {"date": date, "tool": "tools/build_bundled_cities.py", **total,
            "changes": "The zoning was taken off every zoned tile that held nothing developed: bare ground, rubble, "
                       "natural trees or a standalone power line. The player's De-zone tool was used on each "
                       "tile. Trees, rubble and power lines stand as they did, the tiles of farm parcels and "
                       "everything built kept their zoning, the treasury was put back and no day passed. "
                       "Nothing else in the file changed but the power status of the dezoned tiles: one "
                       "without a power line no longer carries power between its neighbors."}


def dezone(godot: str, only: list[str] | None = None) -> dict[str, dict]:
    """Take the zoning off the unbuilt zoned land of every included city.

    Returns the counts for each city that was written."""
    provenance_path = CITIES / "provenance.json"
    provenance = json.loads(provenance_path.read_text())
    entries = {entry["name"]: entry for entry in provenance["cities"]}
    names = [name for name in entries if not only or name in only]
    done: dict[str, dict] = {}
    if not names:
        return done
    with engine_project() as project, tempfile.TemporaryDirectory(prefix="sincity-dezone-") as temporary:
        output = Path(temporary)
        water_step(godot, project, ["apply", output] + [CITIES / entries[name]["file"] for name in names],
                   script="bundled_city_dezone.gd", what="dezoning")
        candidates = []
        for name in names:
            merged = merged_candidate(name, output)
            if merged is None:
                continue  # holds no unbuilt zoned land
            candidate, before, after = merged
            problems = dezone_problems(before, after)
            if problems:
                sys.exit(f"{name}: more than the zoning of unbuilt land would change: {', '.join(problems[:10])}")
            done[name] = dezoned(before, after)
            candidates.append(candidate)
        if candidates:
            water_step(godot, project, ["same", output] + candidates)
        for candidate in candidates:
            name = candidate.stem
            shutil.copyfile(candidate, CITIES / candidate.name)
            entries[name].update(bytes=candidate.stat().st_size, sha256=sha256(CITIES / candidate.name))
            entries[name]["dezoned"] = dezone_record(DEZONE_DATE, done[name], entries[name].get("dezoned"))
        if candidates:
            provenance_path.write_text(json.dumps(provenance, ensure_ascii=False, indent=2) + "\n")
    return done


def merge_station_names(document: dict, naming: dict) -> list[str]:
    """Store the automatic station names the game works out for a city.

    `naming` is the street naming the game holds after opening the city.
    Streets and their connections must be exactly as shipped: only the
    stations' automatic records may differ. Returns the stations that changed.
    """
    stored = document["city"]["street_naming"]
    for key in sorted(set(stored) | set(naming)):
        if key != "station_auto" and stored.get(key) != naming.get(key):
            raise ValueError(f"street naming differs outside the station names: {key}")
    before, after = stored.get("station_auto", {}), naming.get("station_auto", {})
    changed = sorted(anchor for anchor in set(before) | set(after) if before.get(anchor) != after.get(anchor))
    if changed:
        document["city"]["street_naming"] = naming
    return changed


def stations(godot: str, only: list[str] | None = None) -> dict[str, list[str]]:
    """Bring each shipped city's stored station names up to the game's naming rule.

    A station the player named keeps its name; the game never gives it an
    automatic record. Nothing but the automatic station records is written.
    """
    import curate_bundled_cities
    provenance_path = CITIES / "provenance.json"
    provenance = json.loads(provenance_path.read_text())
    entries = {entry["name"]: entry for entry in provenance["cities"]}
    names = [name for name in entries if not only or name in only]
    done = {}
    with engine_project() as project, tempfile.TemporaryDirectory(prefix="sincity-stations-") as temporary:
        output = Path(temporary)
        paths = [CITIES / entries[name]["file"] for name in names]
        curate_bundled_cities.engine_step(godot, project, ["stations", output] + paths)
        candidates = []
        for name, path in zip(names, paths):
            text = path.read_text()
            shipped = json.loads(text)
            if json.dumps(shipped, ensure_ascii=False, separators=(",", ":")) + "\n" != text:
                sys.exit(f"{name}: the shipped file is not in the layout this tool writes")
            changed = merge_station_names(shipped, json.loads((output / (path.name + ".naming.json")).read_text()))
            if not changed:
                continue
            candidate = output / path.name
            candidate.write_text(json.dumps(shipped, ensure_ascii=False, separators=(",", ":")) + "\n")
            candidates.append((name, candidate, changed))
        if candidates:
            # Each candidate must open with every street named and its station
            # names settled.
            curate_bundled_cities.engine_step(godot, project, ["validate", output] + [path for _, path, _ in candidates])
        for name, candidate, changed in candidates:
            shutil.copyfile(candidate, CITIES / candidate.name)
            entries[name].update(bytes=candidate.stat().st_size, sha256=sha256(CITIES / candidate.name))
            done[name] = changed
        if candidates:
            provenance_path.write_text(json.dumps(provenance, ensure_ascii=False, indent=2) + "\n")
    return done


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--native", action="append", default=[], metavar="NAME=PATH",
                        help="include an existing native save before applying bundled-city curation")
    parser.add_argument("--city", action="append", default=[], metavar="NAME",
                        help="rebuild only this classic city (repeatable)")
    parser.add_argument("--water-only", action="store_true",
                        help="only give the cities in bundled_city_water.json their water supply")
    parser.add_argument("--yields-only", action="store_true",
                        help="only work out again the pump yields saved in the cities bundled_city_water.json lists")
    parser.add_argument("--dezone-only", action="store_true",
                        help="only take the zoning off the unbuilt zoned land of the included cities")
    parser.add_argument("--stations-only", action="store_true",
                        help="only bring the stored station names up to the game's naming rule")
    args = parser.parse_args(argv)
    if args.stations_only:
        done = stations(run_tests.find_godot(), args.city)
        for name, changed in done.items():
            print(f"{name}: {len(changed)} station names stored ({', '.join(changed)})")
        print(f"Station names stored in {len(done)} included cities")
        return 0
    if args.dezone_only:
        done = dezone(run_tests.find_godot(), args.city)
        for name, counts in done.items():
            print(f"{name}: {counts['tiles']} tiles dezoned ({counts['by_zone']}; {counts['by_ground']})")
        print(f"Unbuilt zoned land dezoned in {len(done)} included cities")
        return 0
    if args.yields_only:
        done = yields(run_tests.find_godot(), args.city)
        for name, pumps in done.items():
            print(f"{name}: the yields of {pumps} pumps worked out again")
        print(f"Pump yields refreshed in {len(done)} included cities")
        return 0
    if args.water_only:
        done = water(run_tests.find_godot(), args.city)
        print(f"Water supply added to {len(done)} included cities" + (": " + ", ".join(done) if done else ""))
        return 0
    classic = args.city or CLASSIC
    unknown = [name for name in classic if name not in CLASSIC]
    if unknown:
        sys.exit(f"not a classic included city: {', '.join(unknown)}")
    native = {}
    for item in args.native:
        name, _, path = item.partition("=")
        source = Path(path).expanduser()
        if not name or not source.is_file() or source.suffix != ".sc2d":
            sys.exit(f"--native needs NAME=existing .sc2d path: {item}")
        native[name] = source

    godot = run_tests.find_godot()
    entries = []
    with tempfile.TemporaryDirectory(prefix="sincity-bundled-") as temporary:
        output = Path(temporary)
        convert(godot, classic, output)
        for name in classic:
            built = output / f"{name}.sc2d"
            if not built.is_file():
                sys.exit(f"missing converted city: {name}")
            shutil.copyfile(built, CITIES / built.name)
            source = CITIES / f"{name}.sc2"
            entries.append({"name": name, "file": built.name, "bytes": built.stat().st_size,
                            "sha256": sha256(CITIES / built.name),
                            "source": {"file": source.name, "bytes": source.stat().st_size, "sha256": sha256(source),
                                       "conversion": "imported with GameHost.import_city, given its catalog city name, "
                                                     "then saved paused with SaveFormat.save"}})
    for name, source in native.items():
        target = CITIES / f"{name}.sc2d"
        shutil.copyfile(source, target)
        if sha256(target) != sha256(source):
            sys.exit(f"copy of {name} differs from its source")
        entries.append({"name": name, "file": target.name, "bytes": target.stat().st_size, "sha256": sha256(target),
                        "source": {"file": source.name, "conversion": "native save copied byte-for-byte"}})
    provenance_path = CITIES / "provenance.json"
    provenance = json.loads(provenance_path.read_text())
    rebuilt = {entry["name"] for entry in entries}
    entries += [entry for entry in provenance.get("cities", [])
                if entry["name"] not in rebuilt and entry.get("file", "").endswith(".sc2d")]
    entries.sort(key=lambda entry: entry["name"].lower())
    provenance["format"] = "sc2d"
    provenance["engine"] = engine_version(godot)
    provenance["inclusion_authorization"] = (
        "Supplied for inclusion by the project owner: the eight classic .sc2 cities on 2026-10-05 and "
        "the owner's own city Adaven on 2026-10-06, Bonanza Gap and Old Bottle on 2026-11-07, "
        "and Magnolia Township on 2026-11-08. "
        "Every included city ships as a fully imported "
        "native .sc2d save.")
    provenance["sources_note"] = ("Classic .sc2 sources remain in this directory as conversion inputs and test "
                                  "fixtures; export presets include only the .sc2d files and this provenance.")
    provenance["license"] = "CC-BY-NC-SA-4.0; see LICENSING.md"
    provenance["cities"] = entries
    provenance_path.write_text(json.dumps(provenance, indent=2) + "\n")
    import curate_bundled_cities
    curate_bundled_cities.main()
    water(godot)
    dezone(godot)
    print("Imported and curated the included cities")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
