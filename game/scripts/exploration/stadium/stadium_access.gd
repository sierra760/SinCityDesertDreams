# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Zorvek is available across the stadium lot and its walk-up apron.
extends RefCounted

const APRON_REACH := 0.40
const GROUND_TOLERANCE := 0.10
# The arena's circulation decks and stands are above the terrain. The highest
# authored seating rows are roughly nine metres above the base of the lot.
const STANDS_REACH := 0.63


static func exists(city: City, anchor: Vector2i) -> bool:
	return city != null and city.in_bounds(anchor.x, anchor.y) \
		and city.building.atv(anchor) == Buildings.STADIUM and city.anchor_of(anchor.x, anchor.y) == anchor


static func nearby(city: City, feet: Vector3) -> Dictionary:
	if city == null or not feet.is_finite(): return {}
	var point := Vector2(feet.x, feet.z)
	var cell := Vector2i(floori(point.x), floori(point.y))
	if not city.in_bounds(cell.x, cell.y): return {}
	var here := city.building.atv(cell)
	if here >= Buildings.RES_1X1_FIRST and here != Buildings.STADIUM: return {}
	var seen: Dictionary = {}
	var closest: Dictionary = {}
	var best := APRON_REACH * APRON_REACH
	var nearest_center := INF
	for y in range(cell.y - 1, cell.y + 2):
		for x in range(cell.x - 1, cell.x + 2):
			if not city.in_bounds(x, y) or city.building.atv(Vector2i(x, y)) != Buildings.STADIUM: continue
			var anchor := city.anchor_of(x, y)
			if seen.has(anchor) or not exists(city, anchor): continue
			seen[anchor] = true
			var lot := Rect2i(anchor, Buildings.size(Buildings.STADIUM))
			var distance := point.distance_squared_to(point.clamp(Vector2(lot.position), Vector2(lot.end)))
			var center_gap := point.distance_squared_to(Vector2(lot.position) + Vector2(lot.size) * 0.5)
			if distance > best or (distance == best and center_gap >= nearest_center): continue
			var ground := CityGeometry3D.visible_ground_height(city, cell, point - Vector2(cell))
			if absf(feet.y - ground) > GROUND_TOLERANCE:
				var base := CityBuildings3D.base_height(city, lot, Buildings.STADIUM)
				if feet.y < base - GROUND_TOLERANCE or feet.y > base + STANDS_REACH: continue
			best = distance
			nearest_center = center_gap
			closest = {"anchor": anchor}
	return closest
