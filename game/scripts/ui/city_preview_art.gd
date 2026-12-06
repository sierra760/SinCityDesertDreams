# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

class_name CityPreviewArt
extends RefCounted

enum Mode { BUILD, EXPLORE }

## The title browses these in order. Loading screens draw from the matching
## mode. Paths let each screen keep only the textures it is drawing.
const VIEWS := [
	{ "city": "Bonanza Gap", "mode": Mode.EXPLORE, "light": "Night",
		"path": "res://assets/ui/city-previews/bonanza-gap.webp" },
	{ "city": "Salton Shores", "mode": Mode.EXPLORE, "light": "Day",
		"path": "res://assets/ui/city-previews/salton-shores.webp" },
	{ "city": "Juniper Basin", "mode": Mode.BUILD, "light": "Day",
		"path": "res://assets/ui/city-previews/juniper-basin.webp" },
	{ "city": "Silver Ridge", "mode": Mode.EXPLORE, "light": "Day",
		"path": "res://assets/ui/city-previews/silver-ridge.webp" },
	{ "city": "Oro Canyon", "mode": Mode.BUILD, "light": "Day",
		"path": "res://assets/ui/city-previews/oro-canyon-bridge.webp" },
	{ "city": "Adaven", "mode": Mode.EXPLORE, "light": "Night",
		"path": "res://assets/ui/city-previews/adaven.webp" },
	{ "city": "Foothills Ranch", "mode": Mode.BUILD, "light": "Day",
		"path": "res://assets/ui/city-previews/foothills-ranch.webp" },
]

static func texture(index: int) -> Texture2D:
	return load(VIEWS[index].path) as Texture2D

static func pick_loading_view(mode: Mode, previous: int, rng: RandomNumberGenerator) -> int:
	var candidates: Array[int] = []
	for index in VIEWS.size():
		if VIEWS[index].mode == mode and index != previous:
			candidates.append(index)
	return candidates[rng.randi_range(0, candidates.size() - 1)]
