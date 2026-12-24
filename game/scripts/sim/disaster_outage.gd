# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Which buildings an emergency cut off from power and water, and where the
## networks were broken. Buildings already dark when it began are left out.
## Everything is read from the city's service flags; nothing here changes it.
class_name DisasterOutage
extends RefCounted

const Params := preload("res://scripts/sim/data/utility_params.gd")
const POWER := 0
const WATER := 1
const KEYS: Array[String] = ["power", "water"]
const _SERVED: Array[int] = [TileFlags.POWERED, TileFlags.WATERED]
const _CONDUCTS: Array[int] = [TileFlags.CONDUCTS_POWER, TileFlags.CONDUCTS_WATER]
const _STEPS: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]

## Each list holds one set of tile indices for power and one for water.
## Buildings without service when the running emergency began.
var _dark_before: Array[Dictionary] = [{}, {}]
## Tiles that carried service until they were destroyed.
var _lost_links: Array[Dictionary] = [{}, {}]
## Buildings cut off by finished emergencies and not served since.
var _cut_off: Array[Dictionary] = [{}, {}]


## An emergency is about to destroy its first structure. `carry_on` keeps
## counting the losses of a last one that was never told.
func begin(city: City, carry_on: bool) -> void:
	for kind in 2:
		_dark_before[kind] = _dark_buildings(city, kind)
		if carry_on:
			for index: int in _cut_off[kind]: _dark_before[kind].erase(index)
		else:
			_lost_links[kind].clear()


## A tile with these service flags was destroyed.
func note_lost(index: int, flags: int) -> void:
	for kind in 2:
		if (flags & _CONDUCTS[kind]) != 0: _lost_links[kind][index] = true


## The emergency is over and service has been worked out again: how many
## buildings it cut off, as [power, water].
func finish(city: City) -> PackedInt32Array:
	var counts := PackedInt32Array([0, 0])
	prune(city)
	for kind in 2:
		for index: int in _dark_buildings(city, kind):
			if _dark_before[kind].has(index): continue
			_cut_off[kind][index] = true
			counts[kind] += 1
		_dark_before[kind].clear()
	return counts


## Forget buildings that have service again, or are gone.
func prune(city: City) -> void:
	for kind in 2:
		for index: int in _cut_off[kind].keys():
			if not _is_dark(city, index, kind): _cut_off[kind].erase(index)


## The destroyed tiles are no longer needed once their report has been told.
func forget_links() -> void:
	for kind in 2: _lost_links[kind].clear()


## How many buildings cut off by a disaster are still dark, as [power, water].
func still_cut(city: City) -> PackedInt32Array:
	var counts := PackedInt32Array([0, 0])
	for kind in 2:
		for index: int in _cut_off[kind]:
			if _is_dark(city, index, kind): counts[kind] += 1
	return counts


## Where a network was broken: destroyed tiles between a part that still has
## service and one that lost it, as [x, y, kind, buildings behind it], the
## break with the most buildings behind it first. Empty when what failed was
## the supply itself.
func breaks(city: City) -> Array:
	var out: Array = []
	for kind in 2: _find_breaks(city, kind, out)
	out.sort_custom(func(a: Array, b: Array) -> bool:
		if a[3] != b[3]: return a[3] > b[3]
		return [a[2], a[1], a[0]] < [b[2], b[1], b[0]])
	return out


## Walk out from the live network over destroyed tiles. The first time the
## walk reaches a dark part, the middle of the way there is that part's break.
func _find_breaks(city: City, kind: int, out: Array) -> void:
	var flags := city.flags.data
	var carries := _CONDUCTS[kind]
	var served := _SERVED[kind]
	var came_from := {}
	var queue: Array[int] = []
	for index: int in _lost_links[kind]:
		if (flags[index] & carries) != 0: continue
		for next in _neighbors(index):
			if (flags[next] & served) != 0 and (flags[next] & carries) != 0:
				came_from[index] = -1
				queue.append(index)
				break
	var reached := {}
	var head := 0
	while head < queue.size():
		var index := queue[head]
		head += 1
		for next in _neighbors(index):
			if (flags[next] & carries) == 0:
				if _lost_links[kind].has(next) and not came_from.has(next):
					came_from[next] = index
					queue.append(next)
				continue
			if (flags[next] & served) != 0 or reached.has(next): continue
			# A dark part: count its buildings, and carry on from its far edges.
			var part: Array[int] = [next]
			reached[next] = true
			var buildings := 0
			var at := 0
			while at < part.size():
				if _cut_off[kind].has(part[at]): buildings += 1
				for beside in _neighbors(part[at]):
					if (flags[beside] & carries) == 0:
						if _lost_links[kind].has(beside) and not came_from.has(beside):
							came_from[beside] = -1
							queue.append(beside)
					elif (flags[beside] & served) == 0 and not reached.has(beside):
						reached[beside] = true
						part.append(beside)
				at += 1
			if buildings == 0: continue
			var gap: Array[int] = []
			var step := index
			while step >= 0:
				gap.append(step)
				step = came_from[step]
			@warning_ignore("integer_division")
			var middle := gap[gap.size() / 2]
			@warning_ignore("integer_division")
			out.append([middle % City.WIDTH, middle / City.WIDTH, kind, buildings])


## Every building that draws this service and has none. Farm parcels are left
## out: they are cut into new parcels by the damage itself.
func _dark_buildings(city: City, kind: int) -> Dictionary:
	var out := {}
	var draws := Params.draws_water_table() if kind == WATER else Params.draws_power_table()
	var multi := Params.multi_tile_table()
	var cells := city.building.data
	var zones := city.zone.data
	for index: int in cells.size():
		var id := cells[index]
		if id == Buildings.NONE or draws[id] == 0 or Buildings.is_agricultural(id): continue
		if multi[id] != 0 and not Params.is_anchor_tile(cells, zones, index): continue
		if _is_dark(city, index, kind): out[index] = true
	return out


## True while a building anchored here draws the service and no tile of it has any.
func _is_dark(city: City, index: int, kind: int) -> bool:
	var id := city.building.data[index]
	var draws := Params.draws_water(id) if kind == WATER else Params.draws_power(id)
	if not draws or Buildings.is_agricultural(id): return false
	var size := Buildings.size(id)
	@warning_ignore("integer_division")
	var at := Vector2i(index % City.WIDTH, index / City.WIDTH)
	for y in range(at.y, mini(at.y + size.y, City.HEIGHT)):
		for x in range(at.x, mini(at.x + size.x, City.WIDTH)):
			if city.flags.has_bits(x, y, _SERVED[kind]): return false
	return true


static func _neighbors(index: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	@warning_ignore("integer_division")
	var at := Vector2i(index % City.WIDTH, index / City.WIDTH)
	for step in _STEPS:
		var next := at + step
		if next.x >= 0 and next.y >= 0 and next.x < City.WIDTH and next.y < City.HEIGHT:
			out.append(next.y * City.WIDTH + next.x)
	return out


## Empty when there is nothing to remember, so an undamaged city saves
## exactly what it did before outages were followed.
func save() -> Dictionary:
	var out := {}
	for part: Array in [["dark_before", _dark_before], ["lost_links", _lost_links], ["cut_off", _cut_off]]:
		var sets: Array[Dictionary] = part[1]
		if not sets[POWER].is_empty() or not sets[WATER].is_empty():
			out[part[0]] = {KEYS[POWER]: sets[POWER].keys(), KEYS[WATER]: sets[WATER].keys()}
	return out


## Whatever is missing or unreadable is forgotten.
func load(data: Variant) -> void:
	var saved: Dictionary = data if typeof(data) == TYPE_DICTIONARY else {}
	for part: Array in [["dark_before", _dark_before], ["lost_links", _lost_links], ["cut_off", _cut_off]]:
		var sets: Array[Dictionary] = part[1]
		var lists: Variant = saved.get(part[0])
		for kind in 2:
			sets[kind].clear()
			var list: Variant = (lists as Dictionary).get(KEYS[kind]) if typeof(lists) == TYPE_DICTIONARY else null
			if typeof(list) != TYPE_ARRAY: continue
			for value: Variant in list:
				if typeof(value) in [TYPE_INT, TYPE_FLOAT] and int(value) >= 0 and int(value) < City.WIDTH * City.HEIGHT:
					sets[kind][int(value)] = true
