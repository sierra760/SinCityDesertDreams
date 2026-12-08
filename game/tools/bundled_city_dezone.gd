# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Take the zoning off the unbuilt zoned land of an included city.
##   -- apply <output directory> <native city paths...>
##
## A zoned tile is unbuilt when it holds only ground a lot may develop over,
## as the growth rules define it: nothing, rubble, natural trees or a
## standalone power line. A tile that belongs to a farm parcel is built, and
## so is one under any building, facility, street or park. Military land is
## left alone: the De-zone tool does not act on it.
##
## `apply` loads each city as the game does and uses the player's De-zone
## tool on every unbuilt zoned tile, one tile at a time, so nothing beside it
## is touched. Trees and power lines stay; rubble, which the tool would clear
## with the zoning, is put back, and every power line and main keeps the piece
## it was saved with. The treasury is put back as saved, no day passes, and
## the newspaper keeps the stories it was saved with. The city document is
## written before and after as `<name>.before.json` and `<name>.after.json`,
## and tools/build_bundled_cities.py copies only the differences into the
## shipped file. A city with no unbuilt zoned land is reported and left alone.
extends SceneTree

var failures: Array[String] = []
var passed := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 3 or args[0] != "apply":
		push_error("Expected apply <output directory> <cities...>")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(args[1])
	for index: int in range(2, args.size()):
		var path := String(args[index])
		if _apply(path, String(args[1]).path_join(path.get_file().get_basename())): passed += 1
	print("Results: %d passed, %d failed" % [passed, failures.size()])
	quit(0 if failures.is_empty() else 1)


func _fail(city_name: String, message: String) -> bool:
	failures.append(city_name + ": " + message)
	print("FAIL: %s: %s" % [city_name, message])
	return false


## True when the tile is zoned and nothing developed stands on it.
static func is_unbuilt(city: City, at: Vector2i) -> bool:
	var kind := city.zone_kind_at(at.x, at.y)
	if kind == Zones.NONE or kind == Zones.MILITARY:
		return false
	if city.agricultural_parcels.id_at(at) != 0:
		return false
	return ZoneParams.is_open_ground(city.building_at(at.x, at.y))


## Every unbuilt zoned tile of the city, row by row.
static func unbuilt_tiles(city: City) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for y in City.HEIGHT:
		for x in City.WIDTH:
			if is_unbuilt(city, Vector2i(x, y)): out.append(Vector2i(x, y))
	return out


## What stands on an unbuilt tile: "bare", "rubble", "trees" or "power_line".
static func ground_name(id: int) -> String:
	if id == Buildings.NONE: return "bare"
	if Buildings.is_tree(id): return "trees"
	if NetworkShapes.is_plain_power(id): return "power_line"
	return "rubble"


## Takes the zoning off every unbuilt zoned tile with the De-zone tool and
## leaves what stands on and under the ground as it was. The tool sweeps
## rubble away with the zoning and redraws the power lines and mains on and
## beside a tile; the rubble is put back and every line and main keeps the
## piece it was saved with. Returns the tiles cleared, how many pieces were
## put back, and the reason a tile could not be cleared, if one could not.
static func dezone(city: City, builder: Builder) -> Dictionary:
	var funds := city.funds
	var surface := city.building.data.duplicate()
	var below := city.underground.data.duplicate()
	var cleared: Array[Vector2i] = []
	var problem := ""
	for at in unbuilt_tiles(city):
		var result := builder.apply(Tools.Kind.DEZONE, at, at)
		if city.zone.at(at.x, at.y) != 0:
			problem = "%s keeps its zoning: %s" % [at, result.get("reason", "")]
			break
		cleared.append(at)
	var kept := 0
	for y in City.HEIGHT:
		for x in City.WIDTH:
			var saved := surface[y * City.WIDTH + x]
			if city.building_at(x, y) != saved:
				city.building.put(x, y, saved)
				kept += 1
			var piece := below[y * City.WIDTH + x]
			if city.underground.at(x, y) != piece:
				city.underground.put(x, y, piece)
				kept += 1
	city.funds = funds
	return {"cleared": cleared, "kept": kept, "problem": problem}


## The simulation of a saved city, set up and restored as the game opens it.
func _open(path: String) -> Simulation:
	var loaded := SaveFormat.load(path)
	if not bool(loaded.ok):
		return null
	var sim := Simulation.new()
	root.add_child(sim)
	sim.set_process(false)
	sim.setup(loaded.city, -1, null, loaded.snapshot)
	if sim.restore(loaded.snapshot) != OK:
		sim.free()
		return null
	return sim


func _document(sim: Simulation) -> String:
	return JSON.stringify({"city": SaveFormat.encode_city(sim.city), "snapshot": sim.snapshot()})


func _write(path: String, text: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(text)
	file.close()
	return true


func _apply(path: String, target: String) -> bool:
	var city_name := path.get_file().get_basename()
	var sim := _open(path)
	if sim == null:
		return _fail(city_name, "does not load")
	var city := sim.city
	var tiles := unbuilt_tiles(city)
	if tiles.is_empty():
		print("%s has no unbuilt zoned land" % city_name)
		sim.free()
		return true
	var before := _document(sim)
	var day := city.day
	var funds := city.funds
	var paper := sim.get_system(&"newspaper")
	var stories: Dictionary = (paper.call("save") as Dictionary).duplicate(true)
	var surface := city.building.data.duplicate()
	var below := city.underground.data.duplicate()
	var zones := city.zone.data.duplicate()
	var terrain := city.terrain.data.duplicate()
	var heights := city.altitude.to_bytes()
	var kinds := {}
	var grounds := {}
	for at in tiles:
		var kind: String = Zones.NAMES[city.zone_kind_at(at.x, at.y)]
		kinds[kind] = int(kinds.get(kind, 0)) + 1
		var ground := ground_name(city.building_at(at.x, at.y))
		grounds[ground] = int(grounds.get(ground, 0)) + 1
	var unpowered := sim.stats.unpowered_buildings
	var unwatered := sim.stats.unwatered_buildings
	var result := dezone(city, Builder.new(city, sim.stats, sim))
	var problem := String(result["problem"])
	sim.networks_changed()
	paper.call("load", stories)
	var wanted := {}
	for at in tiles: wanted[at.y * City.WIDTH + at.x] = true
	if problem.is_empty():
		for i in zones.size():
			if city.zone.data[i] != (0 if wanted.has(i) else zones[i]):
				problem = "zoning changed at %s" % AgriculturalParcels.tile(i)
				break
	if problem.is_empty():
		if city.building.data != surface or city.underground.data != below:
			problem = "changed what stands on or under the ground"
		elif city.terrain.data != terrain or city.altitude.to_bytes() != heights:
			problem = "changed the terrain"
		elif city.funds != funds or city.day != day or sim.clock.day != day:
			problem = "changed the treasury or the date"
		elif not unbuilt_tiles(city).is_empty():
			problem = "still holds unbuilt zoned land"
	if problem.is_empty():
		print("dezoned %s: %d tiles; by zone %s; by ground %s; %d saved pieces kept; unpowered buildings %d (%d before), unwatered %d (%d before)" % [
			city_name, tiles.size(), JSON.stringify(kinds), JSON.stringify(grounds), int(result["kept"]),
			sim.stats.unpowered_buildings, unpowered, sim.stats.unwatered_buildings, unwatered])
		if not _write(target + ".before.json", before) or not _write(target + ".after.json", _document(sim)):
			problem = "cannot write " + target
	sim.free()
	return true if problem.is_empty() else _fail(city_name, problem)
