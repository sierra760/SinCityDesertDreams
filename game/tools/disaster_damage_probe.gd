# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Headless damage run: start each disaster on a saved city with no player
## response and print what stood before, when the emergency ended and one year
## later. Use it to size a disaster before touching its parameters.
##
##   godot --headless --path game -s res://tools/disaster_damage_probe.gd -- "<city res path>" [kind ...] [--seeds=1,2,3]
##
## Without --seeds each kind runs once from the city's saved random state.
## With it each kind runs once per seed, which shows how much the outcome
## depends on where the disaster lands.
extends SceneTree

func _init() -> void:
	call_deferred("_run")


func _make(path: String) -> Simulation:
	var loaded: Dictionary = SaveFormat.load(path)
	var sim := Simulation.new()
	root.add_child(sim)
	sim.set_process(false)
	var snap: Dictionary = loaded["snapshot"]
	sim.setup(loaded["city"], 1, null, snap)
	sim.restore(snap)
	return sim


func _count(city: City) -> Dictionary:
	var out := {"road": 0, "line": 0, "zone": 0, "rubble": 0, "other": 0, "plants": 0, "buildings": 0}
	for y in City.HEIGHT:
		for x in City.WIDTH:
			var id := city.building_at(x, y)
			if id == Buildings.NONE:
				continue
			if _is_building(id) and (not Buildings.is_multi_tile(id) or city.anchor_of(x, y) == Vector2i(x, y)):
				out["buildings"] += 1
			if Buildings.is_rubble(id):
				out["rubble"] += 1
			elif Buildings.is_road_like(id):
				out["road"] += 1
			elif Buildings.is_zone_building(id):
				out["zone"] += 1
			elif Buildings.is_power_plant(id):
				out["plants"] += 1
			elif Buildings.category(id) == Buildings.Category.POWER_LINE:
				out["line"] += 1
			else:
				out["other"] += 1
	return out


## Whole buildings, counted the way the game's damage report counts them:
## not roads, rail, power lines, farmland, trees or rubble.
func _is_building(id: int) -> bool:
	if Buildings.is_rubble(id) or Buildings.is_road_like(id) or Buildings.is_rail_like(id) or Buildings.is_agricultural(id):
		return false
	var category := Buildings.category(id)
	return category != Buildings.Category.TREE and category != Buildings.Category.POWER_LINE


func _run() -> void:
	var path := ""
	var kinds: Array[StringName] = []
	var seeds: Array[int] = []
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--seeds="):
			for text: String in arg.trim_prefix("--seeds=").split(",", false):
				seeds.append(int(text))
		elif path.is_empty():
			path = arg
		else:
			kinds.append(StringName(arg))
	if kinds.is_empty():
		kinds = DisasterParams.KINDS.duplicate()
	for kind in kinds:
		if seeds.is_empty():
			_trial(path, kind, -1)
		for seed_value: int in seeds:
			_trial(path, kind, seed_value)
	quit(0)


func _trial(path: String, kind: StringName, seed_value: int) -> void:
	var sim := _make(path)
	sim.stats.disasters_enabled = false
	sim.advance_days(2)
	if seed_value >= 0:
		sim.rng.set_state(SimRng.new(seed_value).state())
	var d := sim.get_system(&"disasters") as DisasterSystem
	var before := _count(sim.city)
	var pop0 := sim.stats.total_population()
	var notices: Array[String] = []
	sim.notice_raised.connect(func(k: StringName, _p: Dictionary) -> void:
		if k != &"newspaper":
			notices.append(String(k)))
	var ok := sim.request_disaster(kind)
	if not ok:
		print("%-14s refused: %s" % [kind, d.unavailable_reason(sim.city, kind)])
		sim.queue_free()
		return
	var started := d.active()
	var label := String(kind)
	if seed_value >= 0:
		label += " seed %d" % seed_value
	if started.has("quake_severity"):
		label += " severity %d" % int(started["quake_severity"])
	label += " at %d,%d" % [int(started.get("x", -1)), int(started.get("y", -1))]
	var days := 0
	var peak_fires := 0
	while d.is_emergency() and days < 600:
		sim.advance_days(1)
		days += 1
		peak_fires = maxi(peak_fires, sim.stats.active_fires)
	var after := _count(sim.city)
	var pop_end := sim.stats.total_population()
	var lost := ""
	if d.has_method("damage_report"):
		var report: Dictionary = d.call("damage_report")
		if not report.is_empty():
			lost = "  report: %d of %d buildings, %d road, %d rail, %d line, %d farm, %d tree tiles at %d sites" % [
				int(report["buildings"]), before["buildings"], int(report["roads"]), int(report["rail"]),
				int(report["lines"]), int(report["farms"]), int(report["trees"]), int(report["sites"])]
	sim.advance_days(300)
	print("%-14s emergency %3d days%s  peak fires %4d  roads %d->%d  lines %d->%d  zone tiles %d->%d  plants %d->%d  other %d->%d  rubble +%d  pop %d -> %d -> %d (1 yr later)  unpowered %d%s  notices %s" % [
		label, days, " (STILL RUNNING)" if d.is_emergency() else "", peak_fires,
		before["road"], after["road"], before["line"], after["line"], before["zone"], after["zone"],
		before["plants"], after["plants"], before["other"], after["other"], after["rubble"] - before["rubble"],
		pop0, pop_end, sim.stats.total_population(), sim.stats.unpowered_buildings, lost, str(notices)])
	sim.queue_free()
