#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.
"""Write game/data/places.bin, the terrain chooser's built-in place list.

The list holds the world's towns and cities from GeoNames (CC BY 4.0). The
game reads it with TerrainPlaceList to suggest places as the player types,
without a network request. Download these three files from
https://download.geonames.org/export/dump/ and pass their folder:

    cities1000.zip (extracted to cities1000.txt)
    admin1CodesASCII.txt
    countryInfo.txt

    python3 tools/build_place_index.py <folder>

File layout: 8-byte magic, uint32 unpacked size, then a zlib stream holding a
uint32 header length, a JSON header and 4-byte aligned little-endian sections.
Places are numbered from the largest population down. `keys` is every
searchable spelling, folded, one per line in byte order; `owners` holds each
line's place number times four plus how the line names it: 0 for its own name,
1 from a later word of it ("vegas" for Las Vegas), 2 for another spelling
("wien" for Vienna).
"""

from __future__ import annotations

import argparse
import json
import math
import re
import struct
import unicodedata
import zlib
from array import array
from dataclasses import dataclass, field
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "game" / "data" / "places.bin"
MAGIC = b"SCDDPLC1"
BLOCK = 64
# Former, abandoned and destroyed places are not useful suggestions.
SKIPPED = {"PPLH", "PPLQ", "PPLW", "PPLCH"}
# Other spellings are kept for places of at least this many people.
ALTERNATE_POPULATION = 50000
MAX_KEY = 60
OWN_NAME, LATER_WORD, OTHER_SPELLING = 0, 1, 2
SPECIAL = {
    "ß": "ss", "æ": "ae", "œ": "oe", "ø": "o", "đ": "d", "ð": "d", "þ": "th",
    "ł": "l", "ı": "i", "ħ": "h", "ŋ": "n", "ə": "e", "ς": "σ", "ŧ": "t",
}
DROPPED = "'’‘ʻʼʿʾ`´.\"“”"
SPACED = "-‐‑–—_,/()&;:"
ABBREVIATED = {"saint": "st", "fort": "ft", "mount": "mt"}
EXPANDED = {short: long for long, short in ABBREVIATED.items()}
COUNTRY_WORDS = {
    "US": "us usa america", "GB": "uk gb great britain", "AE": "uae",
    "CZ": "czech republic", "NL": "holland", "TR": "turkey",
}
CANADA = {
    "01": "ab", "02": "bc", "03": "mb", "04": "nb", "05": "nl", "07": "ns",
    "08": "on", "09": "pe pei", "10": "qc", "11": "sk", "12": "yt", "13": "nt",
    "14": "nu",
}
AUSTRALIA = {
    "01": "act", "02": "nsw", "03": "nt", "04": "qld", "05": "sa", "06": "tas",
    "07": "vic", "08": "wa",
}


def _fold_table() -> dict[str, str]:
    """Lower-case Latin letters with marks, mapped to their plain letters."""
    table = dict(SPECIAL)
    for code in [*range(0xC0, 0x250), *range(0x1E00, 0x1F00)]:
        letter = chr(code)
        if letter.lower() != letter or letter in table:
            continue
        plain = "".join(c for c in unicodedata.normalize("NFD", letter) if not 0x300 <= ord(c) <= 0x36F)
        if plain != letter:
            table[letter] = plain
    return table


FOLD = _fold_table()


def fold(text: str) -> str:
    """The spelling both the list and a typed query are compared in."""
    out = []
    for char in text:
        lower = char.lower()
        lower = lower if len(lower) == 1 else "i" if char == "İ" else char
        if 0x300 <= ord(lower) <= 0x36F or lower in DROPPED:
            continue
        out.append(" " if lower in SPACED else FOLD.get(lower, lower))
    return " ".join("".join(out).split())


@dataclass
class Place:
    name: str
    latitude: float
    longitude: float
    population: int
    region: str
    spellings: set[str] = field(default_factory=set)
    others: set[str] = field(default_factory=set)


def _rows(path: Path) -> list[list[str]]:
    lines = path.read_text(encoding="utf-8").split("\n")
    return [line.split("\t") for line in lines if line and not line.startswith("#")]


def read_regions(folder: Path) -> tuple[dict[str, tuple[str, str]], dict[str, str]]:
    countries = {row[0]: row[4] for row in _rows(folder / "countryInfo.txt")}
    regions = {row[0]: (row[1], row[2]) for row in _rows(folder / "admin1CodesASCII.txt")}
    return regions, countries


def _far(a: Place, b: Place) -> bool:
    north = (a.latitude - b.latitude) * 111.0
    east = (a.longitude - b.longitude) * 111.0 * math.cos(math.radians(a.latitude))
    return math.hypot(north, east) > 20.0


def read_places(folder: Path) -> list[Place]:
    places: list[Place] = []
    for row in _rows(folder / "cities1000.txt"):
        # "Zürich (Kreis 11)" and the like are city districts.
        if row[7] in SKIPPED or not row[1].strip() or (row[7] == "PPLX" and "(" in row[1]):
            continue
        population = int(row[14] or 0)
        place = Place(row[1].strip(), float(row[4]), float(row[5]), population, row[8] + "." + row[10])
        place.spellings = {key for key in (fold(row[1]), fold(row[2])) if 1 < len(key) <= MAX_KEY}
        if population >= ALTERNATE_POPULATION:
            place.others = {key for key in map(fold, row[3].split(",")) if 1 < len(key) <= MAX_KEY}
        places.append(place)
    places.sort(key=lambda p: (-p.population, p.name, p.region, p.latitude, p.longitude))
    kept: list[Place] = []
    seen: dict[tuple[str, str], list[Place]] = {}
    for place in places:
        same = seen.setdefault((fold(place.name), place.region), [])
        if all(_far(place, other) for other in same):
            same.append(place)
            kept.append(place)
    return kept


def place_keys(place: Place) -> dict[str, int]:
    """Every folded spelling → how it names the place."""
    keys = {key: OWN_NAME for key in place.spellings}
    words = fold(place.name).split(" ")
    for swap in (ABBREVIATED, EXPANDED):
        if any(word in swap for word in words):
            keys.setdefault(" ".join(swap.get(word, word) for word in words), OWN_NAME)
    for start in range(1, len(words)):
        tail = " ".join(words[start:])
        if len(tail) > 1:
            keys.setdefault(tail, LATER_WORD)
    for key in place.others:
        keys.setdefault(key, OTHER_SPELLING)
    return keys


def region_line(code: str, regions: dict[str, tuple[str, str]], countries: dict[str, str]) -> str:
    """Region name, country name and the folded words that select them."""
    country, _, part = code.partition(".")
    name, plain = (re.sub(r" \(.*\)$", "", text) for text in regions.get(code, ("", "")))
    nation = countries.get(country, country)
    extra = part.lower() if country == "US" else {"CA": CANADA, "AU": AUSTRALIA}.get(country, {}).get(part, "")
    words = " ".join([fold(name), fold(plain), extra, fold(nation), COUNTRY_WORDS.get(country, "")]).split()
    return "\t".join([name, nation, " " + " ".join(dict.fromkeys(words))])


def _block_starts(blob: bytes) -> array:
    starts = array("i", [0])
    count = 0
    for match in re.finditer(b"\n", blob):
        count += 1
        if count % BLOCK == 0:
            starts.append(match.end())
    return starts


def build(folder: Path) -> tuple[bytes, dict]:
    regions, countries = read_regions(folder)
    places = read_places(folder)
    codes = sorted({place.region for place in places})
    number = {code: index for index, code in enumerate(codes)}
    lines = sorted(
        (key.encode(), index * 4 + kind)
        for index, place in enumerate(places)
        for key, kind in place_keys(place).items()
    )
    names = "".join(place.name + "\n" for place in places).encode()
    keys = b"".join(key + b"\n" for key, _ in lines)
    sections = {
        "names": names,
        "name_blocks": _block_starts(names),
        "keys": keys,
        "key_blocks": _block_starts(keys),
        "owners": array("i", (owner for _, owner in lines)),
        "latitudes": array("i", (round(place.latitude * 1000) for place in places)),
        "longitudes": array("i", (round(place.longitude * 1000) for place in places)),
        "populations": array("i", (place.population for place in places)),
        "regions": array("i", (number[place.region] for place in places)),
        "region_lines": "\n".join(region_line(code, regions, countries) for code in codes).encode(),
    }
    offset, table, body = 0, {}, []
    for name, value in sections.items():
        raw = value if isinstance(value, bytes) else value.tobytes()
        table[name] = [offset, len(raw)]
        raw += b"\0" * (-len(raw) % 4)
        body.append(raw)
        offset += len(raw)
    header = {
        "places": len(places), "keys": len(lines), "block": BLOCK, "sections": table,
        "fold": FOLD, "dropped": DROPPED, "spaced": SPACED,
    }
    text = json.dumps(header, ensure_ascii=False, sort_keys=True).encode()
    text += b" " * (-len(text) % 4)
    payload = struct.pack("<I", len(text)) + text + b"".join(body)
    return MAGIC + struct.pack("<I", len(payload)) + zlib.compress(payload, 9), header


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("folder", type=Path, help="folder holding the three GeoNames files")
    parser.add_argument("--output", type=Path, default=OUT)
    options = parser.parse_args()
    data, header = build(options.folder)
    options.output.write_bytes(data)
    print(f"{options.output}: {header['places']} places, {header['keys']} spellings, {len(data) / 1e6:.1f} MB")
    print({name: size for name, (_, size) in header["sections"].items()})


if __name__ == "__main__":
    main()
