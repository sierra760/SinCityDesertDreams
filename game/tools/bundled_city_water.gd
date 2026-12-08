# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Give an included city the water supply its recipe lists, or check one.
##   -- apply <recipes.json> <output directory> <native city paths...>
##   -- yields <output directory> <native city paths...>
##   -- same <output directory> <native city paths...>
##   -- check <native city paths...>
##
## `apply` loads each city as the game does, places the recipe's facilities,
## power lines and pipes with the player's construction tools, and writes the
## city document before and after as `<name>.before.json` and
## `<name>.after.json`. tools/build_bundled_cities.py copies only the
## differences into the shipped file. The treasury is put back as saved, no day
## passes, and facilities and power lines may take only open ground, empty
## zoned lots and flat ground under natural trees, which the construction
## tools clear. A flat pocket park gives way only when the recipe names it
## under `remove_parks`, and only to something the recipe builds there. A
## recipe that would replace anything else is refused. Streets, tunnels and
## mains keep their saved pieces beside new pipes, and the newspaper keeps the
## stories it was saved with. Whatever a city already holds of its recipe is
## left as it stands and only the rest is built; a city that holds all of it
## is reported and left alone. Pumps a city was built with stay where they
## are, and their saved yields are worked out again with the new ones. A
## recipe may list mains alone, for a city whose own pumps are enough.
##
## `yields` builds nothing. It works out again the yield of every pump in each
## city, as for a pump just built, refreshes the water status and writes the
## same two documents. A city whose pumps already hold the yields its map
## gives is reported and left alone.
##
## `same` requires that each city opens as the document `apply` wrote for it
## as `<name>.after.json`. Only a figure the game works out afresh whenever the
## city opens may differ, and each such figure is printed.
##
## `check` loads each city, requires that it opens without a water warning,
## then runs a private copy forward one year with disasters off and requires
## that no month ends short of water. Nothing is written.
extends SceneTree

const BUILDING_TOOLS := {
	"pumps": Tools.Kind.WATER_PUMP,
	"treatment": Tools.Kind.WATER_TREATMENT,
	"desalination": Tools.Kind.DESALINATION,
	"towers": Tools.Kind.WATER_TOWER,
}
const LINE_TOOLS := {
	"pipes": Tools.Kind.WATER_PIPE,
	"power_lines": Tools.Kind.POWER_LINE,
}
const WATER_ALERTS := ["No water supply", "Water shortage", "Water not connected"]

var failures: Array[String] = []
var passed := 0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() >= 4 and args[0] == "apply":
		var recipes: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
		if not recipes is Dictionary or not (recipes as Dictionary).get("cities") is Dictionary:
			push_error("Cannot read water recipes " + args[1])
			quit(1)
			return
		DirAccess.make_dir_recursive_absolute(args[2])
		for index: int in range(3, args.size()):
			var city_name := String(args[index]).get_file().get_basename()
			if not recipes.cities.has(city_name):
				_fail(city_name, "has no water recipe")
			elif _apply(String(args[index]), recipes.cities[city_name], String(args[2]).path_join(city_name)):
				passed += 1
	elif args.size() >= 3 and args[0] == "yields":
		DirAccess.make_dir_recursive_absolute(args[1])
		for index: int in range(2, args.size()):
			if _yields(String(args[index]), String(args[1]).path_join(String(args[index]).get_file().get_basename())): passed += 1
	elif args.size() >= 3 and args[0] == "same":
		for index: int in range(2, args.size()):
			if _same(String(args[index]), String(args[1])): passed += 1
	elif args.size() >= 2 and args[0] == "check":
		for index: int in range(1, args.size()):
			if _check(String(args[index])): passed += 1
	else:
		push_error("Expected apply <recipes> <output directory> <cities...>, yields <output directory> <cities...>, same <output directory> <cities...> or check <cities...>")
		quit(1)
		return
	print("Results: %d passed, %d failed" % [passed, failures.size()])
	quit(0 if failures.is_empty() else 1)


func _fail(city_name: String, message: String) -> bool:
	failures.append(city_name + ": " + message)
	print("FAIL: %s: %s" % [city_name, message])
	return false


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


static func _points(recipe: Dictionary, key: String) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for entry: Array in recipe.get(key, []):
		out.append(Vector2i(int(entry[0]), int(entry[1])))
	return out


func _water_alerts(sim: Simulation) -> PackedStringArray:
	var out := PackedStringArray()
	for alert: String in StatusBar.alerts_for(sim):
		if alert in WATER_ALERTS: out.append(alert)
	return out


func _report(sim: Simulation) -> String:
	var stats := sim.stats
	var water := sim.get_system(&"water") as WaterSystem
	return "capacity %d demand %d unwatered %d unpowered %d treatment %s" % [stats.water_capacity,
		stats.water_demand, stats.unwatered_buildings, stats.unpowered_buildings,
		"adequate" if water.treatment_adequate() else "short"]


func _apply(path: String, recipe: Dictionary, target: String) -> bool:
	var city_name := path.get_file().get_basename()
	var sim := _open(path)
	if sim == null:
		return _fail(city_name, "does not load")
	var city := sim.city
	if _held(city, recipe):
		print("%s already has its water supply: %s" % [city_name, _report(sim)])
		sim.free()
		return true
	if not _write(target + ".before.json", _document(sim)):
		sim.free()
		return _fail(city_name, "cannot write " + target)
	var funds := city.funds
	var day := city.day
	# Half-built mains would otherwise leave shortage stories waiting in the paper.
	var paper := sim.get_system(&"newspaper")
	var stories: Dictionary = (paper.call("save") as Dictionary).duplicate(true)
	var surface := city.building.data.duplicate()
	var below := city.underground.data.duplicate()
	var zones := city.zone.data.duplicate()
	var terrain := city.terrain.data.duplicate()
	var heights := city.altitude.to_bytes()
	var old_pumps: Array[Vector2i] = []
	for y in City.HEIGHT:
		for x in City.WIDTH:
			if city.building_at(x, y) == Buildings.WATER_PUMP: old_pumps.append(Vector2i(x, y))
	var builder := Builder.new(city, sim.stats, sim)
	var parks := {}
	for at in _points(recipe, "remove_parks"): parks[at] = true
	var placed := {}
	var problem := ""
	for key: String in ["pipes", "treatment", "towers", "desalination", "pumps", "power_lines"]:
		if not problem.is_empty(): break
		if LINE_TOOLS.has(key):
			for run: Array in recipe.get(key, []):
				if int(run[0]) != int(run[2]) and int(run[1]) != int(run[3]):
					problem = "%s run %s is not straight" % [key, run]
					break
				for stretch: Array in _unlaid(city, key, run):
					var from: Vector2i = stretch[0]
					var to: Vector2i = stretch[1]
					var tiles: Array[Vector2i] = []
					for y in range(from.y, to.y + 1):
						for x in range(from.x, to.x + 1):
							tiles.append(Vector2i(x, y))
					if key == "power_lines":
						problem = _site_problem(city, tiles, parks)
						if problem.is_empty(): problem = _remove_parks(city, builder, tiles, parks)
						if not problem.is_empty(): break
						for t in tiles: placed[t] = true
					var result := builder.apply(LINE_TOOLS[key], from, to)
					for t in tiles:
						if not _laid(city, key, t):
							problem = "%s run %s stops at %s: %s" % [key, run, t, result.get("reason", result.get("stop_reason", ""))]
							break
					if not problem.is_empty(): break
				if not problem.is_empty(): break
		else:
			var tool: int = BUILDING_TOOLS[key]
			for at in _points(recipe, key):
				if city.building_at(at.x, at.y) == Tools.building_id(tool): continue
				var tiles: Array[Vector2i] = []
				for dy in Tools.footprint(tool).y:
					for dx in Tools.footprint(tool).x:
						tiles.append(at + Vector2i(dx, dy))
				problem = _site_problem(city, tiles, parks)
				if problem.is_empty(): problem = _remove_parks(city, builder, tiles, parks)
				if not problem.is_empty(): break
				# The answer a mayor gives when neighbors object; no draw is made.
				var result := builder.apply(tool, at, at, {"proceed": true})
				if not bool(result.get("applied", false)):
					problem = "%s at %s refused: %s" % [key, at, result.get("reason", "")]
					break
				for t in tiles: placed[t] = true
	for at: Vector2i in parks:
		# A named park makes way for the recipe and for nothing else.
		if problem.is_empty() and not placed.has(at) and not _recipe_stands(city, at):
			problem = "park at %s is named but the recipe builds nothing there" % at
	if problem.is_empty():
		# Laying a pipe or line redraws the pieces beside it. Streets, rails,
		# lines, tunnels and mains that were already there keep the pieces they
		# were saved with.
		var kept := _keep_underground(city, below)
		for y in City.HEIGHT:
			for x in City.WIDTH:
				var before := surface[y * City.WIDTH + x]
				if city.building_at(x, y) != before and not placed.has(Vector2i(x, y)):
					city.building.put(x, y, before)
					kept += 1
		city.funds = funds
		# The pumps the city already had are valued with the new ones.
		_forget_yields(city, old_pumps)
		sim.networks_changed()
		paper.call("load", stories)
		for y in City.HEIGHT:
			for x in City.WIDTH:
				var i := y * City.WIDTH + x
				if not placed.has(Vector2i(x, y)) and (city.building.data[i] != surface[i] or city.zone.data[i] != zones[i]):
					problem = "changed existing ground at %s" % Vector2i(x, y)
		if city.terrain.data != terrain or city.altitude.to_bytes() != heights:
			problem = "changed the terrain"
		elif city.funds != funds or city.day != day or sim.clock.day != day:
			problem = "changed the treasury or the date"
		elif not _water_alerts(sim).is_empty():
			problem = "still warns: %s (%s)" % [", ".join(_water_alerts(sim)), _report(sim)]
		if problem.is_empty():
			print("watered %s: %s; %d saved pieces kept" % [city_name, _report(sim), kept])
	if problem.is_empty() and not _write(target + ".after.json", _document(sim)):
		problem = "cannot write " + target
	sim.free()
	return true if problem.is_empty() else _fail(city_name, problem)


## Puts back the underground pieces that laying pipes beside them redrew, and
## returns how many. A subway tunnel keeps the piece it was saved with. A main
## that was already there keeps every arm it had and gains the arms that join
## it to the new mains.
static func _keep_underground(city: City, saved: PackedByteArray) -> int:
	var kept := 0
	for y in City.HEIGHT:
		for x in City.WIDTH:
			var before := saved[y * City.WIDTH + x]
			var now := city.underground.at(x, y)
			var keep := now
			if Underground.is_subway(before) and Underground.is_subway(now):
				keep = before
			elif Underground.is_pipe(before) and Underground.is_pipe(now):
				keep = before | now
			if keep != now:
				city.underground.put(x, y, keep)
				kept += 1
	return kept


## Sets aside the saved yield of the pumps at `anchors` and returns how many
## it found. The next refresh of the water status works each out from the map,
## as it does for a pump just built; a file saved under earlier rules holds
## yields those rules gave.
static func _forget_yields(city: City, anchors: Array[Vector2i]) -> int:
	var cleared := 0
	for at in anchors:
		var record := city.facility(at)
		if record.get("key", &"") == Buildings.key(Buildings.WATER_PUMP) and int(record.get("output", 0)) != 0:
			record["output"] = 0
			cleared += 1
	return cleared


## Works out again the yield of every pump in the city, as for a pump just
## built, refreshes the water status, and returns how many pumps had been
## saved with another yield.
static func _refresh_yields(sim: Simulation) -> int:
	var city := sim.city
	var pumps: Array[Vector2i] = []
	var saved := {}
	for y in City.HEIGHT:
		for x in City.WIDTH:
			if city.building_at(x, y) != Buildings.WATER_PUMP: continue
			var at := Vector2i(x, y)
			pumps.append(at)
			saved[at] = int(city.facility(at).get("output", 0))
	_forget_yields(city, pumps)
	sim.networks_changed()
	var changed := 0
	for at in pumps:
		if int(city.facility(at).get("output", 0)) != int(saved[at]): changed += 1
	return changed


func _yields(path: String, target: String) -> bool:
	var city_name := path.get_file().get_basename()
	var sim := _open(path)
	if sim == null:
		return _fail(city_name, "does not load")
	var before := _document(sim)
	var alerts := _water_alerts(sim)
	var changed := _refresh_yields(sim)
	var problem := ""
	if changed == 0:
		print("%s already holds the pump yields its map gives: %s" % [city_name, _report(sim)])
	elif _water_alerts(sim) != alerts:
		problem = "water warnings changed to %s (%s)" % [", ".join(_water_alerts(sim)), _report(sim)]
	elif not _write(target + ".before.json", before) or not _write(target + ".after.json", _document(sim)):
		problem = "cannot write " + target
	else:
		print("%s: %d pump yields worked out again: %s" % [city_name, changed, _report(sim)])
	sim.free()
	return true if problem.is_empty() else _fail(city_name, problem)


## True when the city already holds everything the recipe lists: every
## facility, and every tile of every main and power line. A recipe may list
## mains alone.
static func _held(city: City, recipe: Dictionary) -> bool:
	var listed := 0
	for key: String in BUILDING_TOOLS:
		listed += _points(recipe, key).size()
	var runs := 0
	var to_lay := 0
	for key: String in LINE_TOOLS:
		for run: Array in recipe.get(key, []):
			runs += 1
			to_lay += _unlaid(city, key, run).size()
	return listed + runs > 0 and _standing(city, recipe) == listed and to_lay == 0


## How many of the recipe's facilities already stand where it lists them.
static func _standing(city: City, recipe: Dictionary) -> int:
	var count := 0
	for key: String in BUILDING_TOOLS:
		for at in _points(recipe, key):
			if city.building_at(at.x, at.y) == Tools.building_id(BUILDING_TOOLS[key]): count += 1
	return count


## True when the tile already carries the main or power line a run asks for.
static func _laid(city: City, key: String, t: Vector2i) -> bool:
	if key == "pipes":
		return UtilityParams.conducts_water_code(city.underground.at(t.x, t.y))
	return NetworkShapes.is_plain_power(city.building_at(t.x, t.y))


## The stretches of a straight run that are still to be laid, each as its two
## end tiles, read from the run's low end.
static func _unlaid(city: City, key: String, run: Array) -> Array:
	var low := Vector2i(mini(int(run[0]), int(run[2])), mini(int(run[1]), int(run[3])))
	var high := Vector2i(maxi(int(run[0]), int(run[2])), maxi(int(run[1]), int(run[3])))
	var step := Vector2i(1, 0) if low.y == high.y else Vector2i(0, 1)
	var out := []
	var start := low
	var open := false
	var t := low
	while true:
		if not _laid(city, key, t):
			if not open:
				start = t
				open = true
		elif open:
			out.append([start, t - step])
			open = false
		if t == high: break
		t += step
	if open: out.append([start, high])
	return out


## True when the tile holds a facility or power line of the kind recipes build.
static func _recipe_stands(city: City, at: Vector2i) -> bool:
	var held := city.building_at(at.x, at.y)
	for key: String in BUILDING_TOOLS:
		if held == Tools.building_id(BUILDING_TOOLS[key]): return true
	return NetworkShapes.is_plain_power(held)


## Why a facility or line may not take these tiles; empty when every tile is
## dry ground that holds nothing, zoned or not, or flat, unzoned ground under
## natural trees, which the construction tool clears, or a flat pocket park
## that `parks` names. A building, street, rail, power line or any other park
## makes a tile taken, and so do trees on a slope or on a zoned lot. The
## construction tool itself checks that the ground is level.
static func _site_problem(city: City, tiles: Array[Vector2i], parks: Dictionary = {}) -> String:
	for t in tiles:
		if not city.in_bounds(t.x, t.y):
			return "%s is outside the city" % t
		var held := city.building_at(t.x, t.y)
		if Buildings.is_tree(held) or (held == Buildings.SMALL_PARK and parks.has(t)):
			if not city.is_flat(t.x, t.y):
				return "%s holds %s on a slope" % [t, Buildings.display_name(held)]
			if Buildings.is_tree(held) and city.zone_kind_at(t.x, t.y) != Zones.NONE:
				return "%s holds %s on a zoned lot" % [t, Buildings.display_name(held)]
		elif held != Buildings.NONE:
			return "%s holds %s" % [t, Buildings.display_name(held)]
		if city.is_water(t.x, t.y):
			return "%s is water" % t
	return ""


## Bulldoze the named pocket parks among these tiles, as a mayor would before
## building there. Returns why one could not be removed, or nothing.
static func _remove_parks(city: City, builder: Builder, tiles: Array[Vector2i], parks: Dictionary) -> String:
	for t in tiles:
		if city.building_at(t.x, t.y) != Buildings.SMALL_PARK: continue
		if not parks.has(t):
			return "%s holds a pocket park the recipe does not name" % t
		var result := builder.apply(Tools.Kind.BULLDOZE, t, t)
		if city.building_at(t.x, t.y) != Buildings.NONE:
			return "park at %s is not removed: %s" % [t, result.get("reason", "")]
	return ""


func _same(path: String, directory: String) -> bool:
	var city_name := path.get_file().get_basename()
	var sim := _open(path)
	if sim == null:
		return _fail(city_name, "does not load")
	var opened: Variant = JSON.parse_string(_document(sim))
	sim.free()
	var built: Variant = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join(city_name + ".after.json")))
	var first: Variant = JSON.parse_string(FileAccess.get_file_as_string(directory.path_join(city_name + ".before.json")))
	var stored: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var differences := PackedStringArray()
	_differences(built, opened, "", differences)
	var wrong := PackedStringArray()
	for place in differences:
		# A figure the game works out afresh whenever the city opens (the file
		# holds another value, and placing the recipe did not touch it) may
		# follow the new supply.
		var was: Variant = _at(first, place)
		if was != null and _same_value(was, _at(built, place)) and not _same_value(was, _at(stored, place)):
			print("%s: %s is worked out on opening, %s with the new supply (%s without)" % [city_name,
				place.trim_prefix("/"), _at(opened, place), was])
		else:
			wrong.append(place)
	if wrong.is_empty():
		print("%s opens as it was built" % city_name)
		return true
	return _fail(city_name, "opens differently at %s" % ", ".join(wrong))


## The value at a slash-separated place in a parsed document, or null.
static func _at(document: Variant, place: String) -> Variant:
	var here: Variant = document
	for key in place.trim_prefix("/").split("/"):
		if here is Dictionary and (here as Dictionary).has(key):
			here = here[key]
		elif here is Array and key.is_valid_int() and int(key) < (here as Array).size():
			here = here[int(key)]
		else:
			return null
	return here


static func _same_value(a: Variant, b: Variant) -> bool:
	return typeof(a) == typeof(b) and a == b


## The first few places where two parsed documents differ.
static func _differences(a: Variant, b: Variant, path: String, out: PackedStringArray) -> void:
	if out.size() >= 8:
		return
	if a is Dictionary and b is Dictionary:
		for key: Variant in a:
			if not b.has(key): out.append("%s/%s" % [path, key])
			else: _differences(a[key], b[key], "%s/%s" % [path, key], out)
		for key: Variant in b:
			if not a.has(key): out.append("%s/%s" % [path, key])
	elif a is Array and b is Array and a.size() == b.size():
		for index: int in a.size():
			_differences(a[index], b[index], "%s/%d" % [path, index], out)
	elif typeof(a) != typeof(b) or a != b:
		out.append(path)


func _check(path: String) -> bool:
	var city_name := path.get_file().get_basename()
	var sim := _open(path)
	if sim == null:
		return _fail(city_name, "does not load")
	var problem := ""
	if not _water_alerts(sim).is_empty():
		problem = "opens with %s" % ", ".join(_water_alerts(sim))
	print("%s opens: %s" % [city_name, _report(sim)])
	sim.stats.disasters_enabled = false
	var environment := sim.get_system(&"environment")
	for month in GameClock.MONTHS_PER_YEAR:
		sim.advance_days(GameClock.DAYS_PER_MONTH)
		print("  %s rain %d: %s%s" % [sim.date_text(), int(environment.call("precipitation")), _report(sim),
			"" if _water_alerts(sim).is_empty() else " " + ", ".join(_water_alerts(sim))])
		if problem.is_empty() and not _water_alerts(sim).is_empty():
			problem = "%s in %s" % [", ".join(_water_alerts(sim)), sim.date_text()]
	sim.free()
	return true if problem.is_empty() else _fail(city_name, problem)
