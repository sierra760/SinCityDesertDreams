# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.
"""The terrain chooser's place list: folding, choice of places and file layout."""

import importlib.util
import json
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("build_place_index", ROOT / "tools" / "build_place_index.py")
tool = importlib.util.module_from_spec(SPEC)
sys.modules["build_place_index"] = tool
SPEC.loader.exec_module(tool)


def _city(name, plain, others, lat, lon, kind, country, region, people):
    row = ["1", name, plain, others, str(lat), str(lon), "P", kind, country, "", region, "", "", "", str(people), "", "", "", ""]
    return "\t".join(row)


def _folder(tmp_path):
    (tmp_path / "cities1000.txt").write_text("\n".join([
        _city("Springfield", "Springfield", "Elsewhere", 39.8, -89.64, "PPLA", "US", "IL", 114394),
        _city("Springfield", "Springfield", "", 39.81, -89.65, "PPL", "US", "IL", 1200),
        _city("Las Vegas", "Las Vegas", "", 36.17, -115.14, "PPLA2", "US", "NV", 641903),
        _city("Vienna", "Vienna", "Wien,W", 48.2, 16.37, "PPLC", "AT", "09", 1691468),
        _city("Vienna (Kreis 1)", "Vienna", "", 48.2, 16.37, "PPLX", "AT", "09", 20000),
        _city("Ghost Town", "Ghost Town", "", 38.0, -117.0, "PPLH", "US", "NV", 0),
    ]) + "\n", encoding="utf-8")
    (tmp_path / "admin1CodesASCII.txt").write_text("US.IL\tIllinois\tIllinois\t1\nUS.NV\tNevada\tNevada\t2\nAT.09\tVienna\tVienna\t3\n", encoding="utf-8")
    (tmp_path / "countryInfo.txt").write_text("#ISO\nUS\tUSA\t840\tUS\tUnited States\nAT\tAUT\t040\tAU\tAustria\n", encoding="utf-8")
    return tmp_path


def _unpack(data):
    assert data[:8] == tool.MAGIC
    payload = zlib.decompress(data[12:])
    assert struct.unpack("<I", data[8:12])[0] == len(payload)
    size = struct.unpack("<I", payload[:4])[0]
    header = json.loads(payload[4:4 + size])
    body = payload[4 + size:]
    return header, {name: body[start:start + length] for name, (start, length) in header["sections"].items()}


def test_fold_ignores_case_accents_and_punctuation():
    assert tool.fold("  São  PAULO ") == "sao paulo"
    assert tool.fold("Coeur d’Alene") == tool.fold("coeur d'alene") == "coeur dalene"
    assert tool.fold("Saint-Louis") == "saint louis"
    assert tool.fold("İstanbul") == "istanbul"
    assert tool.fold("Łódź") == "lodz"
    assert tool.fold("東京") == "東京"


def test_list_keeps_useful_places_and_marks_how_they_are_named(tmp_path):
    header, sections = _unpack(tool.build(_folder(tmp_path))[0])
    assert sections["names"].decode().split() == ["Vienna", "Las", "Vegas", "Springfield"]
    owners = struct.unpack(f"<{header['keys']}i", sections["owners"])
    keys = sections["keys"].decode().splitlines()
    assert keys == sorted(keys, key=str.encode)
    spelled = dict(zip(keys, owners))
    assert spelled["vienna"] == 0 * 4 + tool.OWN_NAME
    assert spelled["wien"] == 0 * 4 + tool.OTHER_SPELLING
    assert spelled["vegas"] == 1 * 4 + tool.LATER_WORD
    assert "w" not in spelled and "ghost town" not in spelled
    assert "Nevada\tUnited States\t nevada nv united states us usa america" in sections["region_lines"].decode()


def test_shipped_list_is_whole_and_credited():
    header, sections = _unpack(tool.OUT.read_bytes())
    assert header["places"] > 150000 and header["fold"] == tool.FOLD
    assert sections["names"].count(b"\n") == header["places"]
    assert sections["keys"].count(b"\n") == header["keys"] == len(sections["owners"]) // 4
    assert "© GeoNames" in (ROOT / "game" / "data" / "real_world_terrain_notices.txt").read_text(encoding="utf-8")
