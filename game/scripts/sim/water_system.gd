# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Water supply, storage, treatment and distribution. See docs/simulation/water.md.
##
## Conduction bits are derived from the underground and building layers every
## time the system runs. Powered pumps and desalination plants, and towers that
## hold water, seed a flood fill that serves the consumers it reaches; surplus
## refills towers. Tower contents are recorded in the WATERED bit of tower tiles.
## Every pass walks the packed layers with a running index and classifies
## tiles through the per-id tables in UtilityParams.
class_name WaterSystem
extends SimSystem

const FrameBudget := preload("res://scripts/view/loading_frame_budget.gd")

const Params := preload("res://scripts/sim/data/utility_params.gd")

const W := City.WIDTH
const H := City.HEIGHT
const N := W * H

## Result of the last distribution, for the UI.
var _summary: Dictionary = {}
var _visitors := TourismUtilities.new()
var _baseline_demand := 0
var _has_supply_state := false
var _shortage := false
var _consumed := 0
var _treatment_adequate := true
## Rain the last scheduled pass pumped with; -1 until one has run (a loaded city).
var _rain := -1

## Scratch buffers reused by every pass.
## Units produced by the source anchored at each tile, 0 elsewhere.
var _output := PackedInt32Array()
## Fill marks and the fill queue; a network is a slice of the queue.
var _visited := PackedByteArray()
var _queue := PackedInt32Array()
## Source anchors and tower tiles, as column-major keys; only these can seed.
var _seeds := PackedInt32Array()
## Every tile of every tower, for the storage count.
var _tower_tiles := PackedInt32Array()
## Anchor tiles of consumer buildings.
var _consumers := PackedInt32Array()
## Stats of a city set up from a save, until load() completes the summary.
var _restored_stats: CityStats = null


func _init() -> void:
	key = &"water"
	_output.resize(N)
	_visited.resize(N)
	_queue.resize(N)


# ── Lifecycle ────────────────────────────────────────────────────────────

func setup(ctx: SimContext) -> void:
	_refresh_visitors(ctx)
	if ctx.city.restored_layers.has("flags"):
		# A saved city keeps the service and tower contents it was saved with
		# until the next scheduled pass; distributing now would use weather the
		# environment has not restored yet. Its network flags stay as saved too:
		# growth between passes leaves them for the next pass to refresh.
		_restored_stats = ctx.stats
		_summarize_saved(ctx.city, ctx.stats)
	else:
		_refresh_conduction(ctx.city, Rect2i(0, 0, W, H))
		_restored_stats = null
		_distribute(ctx)


func monthly(ctx: SimContext, _phase: int = 0) -> void:
	_refresh_conduction(ctx.city, Rect2i(0, 0, W, H))
	_distribute(ctx)


func monthly_paced(ctx: SimContext, budget: FrameBudget) -> void:
	_refresh_conduction(ctx.city, Rect2i(0, 0, W, H))
	if budget.due(): await budget.next_frame()
	await _distribute_paced(ctx, budget)


## Construction or destruction changed the map. Connectivity and service are
## recomputed with this month's established rain and the towers' current
## contents: nothing is drawn from the weather, and towers neither drain nor
## refill. A pump built or powered since the scheduled pass yields at once.
func networks_changed(ctx: SimContext, rect: Rect2i) -> void:
	_refresh_conduction(ctx.city, rect)
	_distribute(ctx, false, true)


func networks_changed_paced(ctx: SimContext, rect: Rect2i, budget: FrameBudget) -> void:
	if budget.due(): await budget.next_frame()
	_refresh_conduction(ctx.city, rect)
	if budget.due(): await budget.next_frame()
	await _distribute_paced(ctx, budget, false, true)


## Reallocate established sources and current storage without another storage
## tick. Only the scheduled monthly distribution drains/refills towers.
func reallocate_established(ctx: SimContext, rect: Rect2i) -> void:
	_refresh_conduction(ctx.city, rect)
	_distribute(ctx, true)


func save() -> Dictionary:
	return {"shortage": _shortage, "consumed": _consumed, "treatment_adequate": _treatment_adequate,
		"requested_demand": int(_summary.get("demand",0)), "visitor_demand": int(_summary.get("visitor_demand",0))}


func load(data: Dictionary) -> void:
	if reporting_problem(data) != "": return
	_shortage = bool(data.get("shortage", false))
	_consumed = int(data.get("consumed", 0))
	_treatment_adequate = bool(data.get("treatment_adequate", true))
	if _restored_stats != null and not _summary.is_empty():
		# The saved stats are restored before the systems load.
		var capacity := maxi(0, _restored_stats.water_capacity)
		_summary["capacity"] = capacity
		# Growth can occur after allocation. Keep that saved reporting baseline,
		# not a fresh world census, and replace only the accepted visitor portion.
		# Earlier saves never consumed visitor units, so their whole demand is baseline.
		_baseline_demand = int(data.get("requested_demand",_restored_stats.water_demand)) - int(data.get("visitor_demand",0))
		_summary["visitor_demand"] = _visitors.units
		_summary["demand"] = _baseline_demand + _visitors.units
		_summary["unwatered_buildings"] = _restored_stats.unwatered_buildings
		_summary["stored"] = _restored_stats.water_stored
		_summary["storage_capacity"] = _restored_stats.water_storage_capacity
		_summary["consumed"] = _consumed
		@warning_ignore("integer_division")
		_summary["usage_percent"] = mini(100, _consumed * 100 / capacity) if capacity > 0 else 100
		_summary["shortage"] = _shortage
		_summary["treatment_adequate"] = _treatment_adequate
	if not _summary.is_empty() and data.has("requested_demand"):
		_baseline_demand = int(data.requested_demand) - int(data.visitor_demand)
		_summary["visitor_demand"] = _visitors.units
		_summary["demand"] = _baseline_demand + _visitors.units
	_restored_stats = null


# ── Public getters ───────────────────────────────────────────────────────

## Last distribution: capacity, demand, consumed, usage_percent, shortage,
## stored, storage_capacity, treatment_adequate and a `facilities` array of
## {anchor, key, name, output, stored, powered}.
func network_summary() -> Dictionary:
	var result := _summary.duplicate(true)
	var available := int(result.get("capacity",0))
	result["available_capacity"] = available
	result["spare_capacity"] = maxi(0,available-int(result.get("demand",0)))
	return result


func is_shortage() -> bool:
	return _shortage


## Why the last distribution served nobody, read from its report without
## changing it: &"no_source" when buildings draw water and no pump,
## desalination plant or full tower supplied any, &"unconnected" when sources
## ran but reached none of them, &"" otherwise. Networks short of supply are
## is_shortage(), not this.
func unserved_cause() -> StringName:
	# An older save can still report demand for a now-exempt building.
	if _consumers.is_empty() and _visitors.units == 0:
		return &""
	if _consumed > 0 or int(_summary.get("demand", 0)) <= 0:
		return &""
	return &"no_source" if int(_summary.get("capacity", 0)) <= 0 else &"unconnected"


func consumed() -> int:
	return _consumed


## True when the treatment plants can clean what the city consumes; the
## environment system uses it to soften pollution.
func treatment_adequate() -> bool:
	return _treatment_adequate


func usage_percent() -> int:
	return int(_summary.get("usage_percent", 100))


## Predict full replacement service using the last established source outputs.
## This does not generate power, sample weather, drain towers or mutate City.
func can_supply_lot(city: City, rect: Rect2i, load_per_tile: int) -> bool:
	_visitors.accept(city,_visitors.rows,true)
	if load_per_tile == 0 and not Params.has_supplemental_load(_visitors.values,rect): return true
	return _has_supply_state and Params.can_supply_lot(city, rect, load_per_tile, true, false, _visitors.values)


# ── Conduction flags ─────────────────────────────────────────────────────

## Rule 1: the conduction bit follows the underground and building layers.
func _refresh_conduction(city: City, rect: Rect2i) -> void:
	var r := rect.intersection(Rect2i(0, 0, W, H))
	var flags := city.flags.data
	var bld := city.building.data
	var ug := city.underground.data
	var codes := Params.conducts_water_code_table()
	var conducts := Params.conducts_water_table()
	for y in range(r.position.y, r.end.y):
		var i := y * W + r.position.x
		for _x in r.size.x:
			if codes[ug[i]] != 0 or conducts[bld[i]] != 0:
				flags[i] |= TileFlags.CONDUCTS_WATER
			else:
				flags[i] &= ~TileFlags.CONDUCTS_WATER
			i += 1
	city.flags.data = flags


# ── Facility records ─────────────────────────────────────────────────────

## Rule 9: every water facility anchor has a record. Called in scan order.
func _register_facility(city: City, a: Vector2i, id: int) -> Dictionary:
	var k := Buildings.key(id)
	var rec: Dictionary = city.facility(a)
	if rec.is_empty() or rec.get("key", &"") != k:
		rec = {"key": k, "built_day": city.day, "output": 0, "stored": 0}
		city.add_facility(a, rec)
		return rec
	if not rec.has("built_day"):
		rec["built_day"] = city.day
	return rec


## Rule 9: stale facility records are dropped.
func _drop_stale_facilities(city: City) -> void:
	for a in city.facilities.keys():
		var rec: Dictionary = city.facilities[a]
		var id := Buildings.id_of(rec.get("key", &""))
		if Params.is_water_facility(id) and city.building_at(a.x, a.y) != id:
			city.facilities.erase(a)


# ── Sources (rule 3) ─────────────────────────────────────────────────────

func _pump_output(city: City, anchor: Vector2i, rain: int) -> int:
	var table := city.sea_level if city.sea_level >= 0 else Params.DEFAULT_WATER_TABLE
	@warning_ignore("integer_division")
	var out := Params.WATER_TABLE_FACTOR * table + rain / Params.RAIN_DIVISOR
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var x := anchor.x + dx
			var y := anchor.y + dy
			if city.in_bounds(x, y) and city.is_water(x, y) and not city.is_salt_water(x, y):
				out += Params.FRESH_NEIGHBOR_YIELD
	return out * Params.WATER_OUTPUT_MULTIPLIER


func _desalination_output(city: City, anchor: Vector2i, id: int) -> int:
	var s := Buildings.size(id)
	var out := 0
	for y in range(anchor.y - 1, anchor.y + s.y + 1):
		for x in range(anchor.x - 1, anchor.x + s.x + 1):
			var inside := x >= anchor.x and x < anchor.x + s.x and y >= anchor.y and y < anchor.y + s.y
			if inside or not city.in_bounds(x, y):
				continue
			if city.is_water(x, y) and city.is_salt_water(x, y):
				out += Params.SALT_NEIGHBOR_YIELD
	return out * Params.WATER_OUTPUT_MULTIPLIER


# ── Distribution ─────────────────────────────────────────────────────────

## `established` reallocates recorded output and touches no record. `edit` is
## the pass after a map change: records and outputs follow the map, but the
## month's rain is kept and tower contents stay where they are.
func _distribute(ctx: SimContext, established: bool = false, edit: bool = false) -> void:
	var distribute := _distribute_paced
	distribute.call(ctx, null, established, edit)


func _distribute_paced(ctx: SimContext, frame_budget: FrameBudget, established: bool = false, edit: bool = false) -> void:
	_refresh_visitors(ctx)
	_has_supply_state = true
	var city := ctx.city
	var flags := city.flags.data
	var bld := city.building.data
	var zn := city.zone.data
	var draws := Params.draws_water_table()
	var facility_tbl := Params.water_facility_table()
	var multi := Params.multi_tile_table()
	var loads := Params.water_load_table()
	var scheduled := not established and not edit
	var rain := Params.DEFAULT_RAIN
	if scheduled:
		rain = Params.weather(ctx, &"precipitation", Params.DEFAULT_RAIN)
		_rain = rain
	elif edit:
		rain = _rain

	# One pass over the map: drop last month's service (tower tiles keep their
	# WATERED bit, it is their contents), total the load, record facilities and
	# their output, and collect the tiles that may seed a network.
	_output.fill(0)
	_seeds.resize(0)
	_tower_tiles.resize(0)
	_consumers.resize(0)
	var total_demand := 0
	var treatment_plants := 0
	var storage_capacity := 0
	var i := 0
	for y in H:
		if frame_budget != null and (y & 7) == 0 and frame_budget.due(): await frame_budget.next_frame()
		for x in W:
			var id := bld[i]
			if id == Buildings.WATER_TOWER:
				storage_capacity += Params.TOWER_UNITS_PER_TILE
				_tower_tiles.append(i)
				_seeds.append(x * H + y)
			elif (flags[i] & TileFlags.WATERED) != 0:
				flags[i] &= ~TileFlags.WATERED
			if id == Buildings.NONE:
				i += 1
				continue
			if draws[id] != 0:
				total_demand += loads[id] + _visitors.values[i]
				if multi[id] == 0 or Params.is_anchor_tile(bld, zn, i):
					_consumers.append(i)
			elif facility_tbl[id] != 0 and (multi[id] == 0 or Params.is_anchor_tile(bld, zn, i)):
				var a := Vector2i(x, y)
				var rec := city.facility(a) if established else _register_facility(city, a, id)
				match id:
					Buildings.WATER_PUMP, Buildings.DESALINATION:
						var units := 0
						if (flags[i] & TileFlags.POWERED) != 0:
							if established:
								if rec.get("key", &"") == Buildings.key(id):
									units = maxi(0, int(rec.get("output", 0)))
							elif id == Buildings.DESALINATION:
								units = _desalination_output(city, a, id)
							elif rain < 0 and int(rec.get("output", 0)) > 0:
								# A loaded city: the month's rain is unknown, the pump's yield is not.
								units = int(rec.get("output", 0))
							else:
								units = _pump_output(city, a, rain if rain >= 0 else Params.weather(ctx, &"precipitation", Params.DEFAULT_RAIN))
						_output[i] = units
						if not established: rec["output"] = units
						_seeds.append(x * H + y)
					Buildings.WATER_TREATMENT:
						treatment_plants += 1
			i += 1
	if not established: _drop_stale_facilities(city)

	if frame_budget != null and frame_budget.due(): await frame_budget.next_frame()
	# Networks (rules 4 to 6): sources and full towers seed the fill of their
	# network once, column by column.
	_visited.fill(0)
	_seeds.sort()
	var tail := 0
	var total_capacity := 0
	var consumed := 0
	var short := false
	for k in _seeds:
		@warning_ignore("integer_division")
		var seed := (k % H) * W + k / H
		if _visited[seed] != 0 or (flags[seed] & TileFlags.CONDUCTS_WATER) == 0:
			continue
		var is_source := _output[seed] > 0
		var is_full_tower := bld[seed] == Buildings.WATER_TOWER \
			and (flags[seed] & TileFlags.WATERED) != 0
		if not is_source and not is_full_tower:
			continue
		var start := tail
		tail = _flood(seed, flags, tail)
		var capacity := 0
		var demand := 0
		var storage := 0
		for q in range(start, tail):
			var t := _queue[q]
			var id := bld[t]
			if id == Buildings.WATER_TOWER:
				storage += Params.TOWER_UNITS_PER_TILE
				if (flags[t] & TileFlags.WATERED) != 0:
					capacity += Params.TOWER_UNITS_PER_TILE
					if scheduled: flags[t] &= ~TileFlags.WATERED
			elif facility_tbl[id] != 0:
				capacity += _output[t]
			elif draws[id] != 0:
				demand += loads[id] + _visitors.values[t]
		if frame_budget != null and frame_budget.due(): await frame_budget.next_frame()
		var allocation := Params.allocate_network(_queue.slice(start, tail), bld, mini(demand, capacity), true, Rect2i(), -1, _visitors.values)
		if frame_budget != null and frame_budget.due(): await frame_budget.next_frame()
		var served: int = allocation.consumed
		if demand > capacity:
			short = true
		total_capacity += capacity
		consumed += served
		@warning_ignore("integer_division")
		var refill := (mini(capacity - served, storage) + Params.TOWER_UNITS_PER_TILE / 2) \
			/ Params.TOWER_UNITS_PER_TILE
		for q in range(start, tail):
			var t := _queue[q]
			var id := bld[t]
			if id == Buildings.WATER_TOWER:
				if scheduled and refill > 0 and (flags[t] & TileFlags.POWERED) != 0:
					flags[t] |= TileFlags.WATERED
					refill -= 1
			elif facility_tbl[id] != 0:
				if (flags[t] & TileFlags.POWERED) != 0:
					flags[t] |= TileFlags.WATERED
			elif allocation.supplied[q - start] != 0:
				flags[t] |= TileFlags.WATERED
	city.flags.data = flags
	if frame_budget != null and frame_budget.due(): await frame_budget.next_frame()

	# Reporting (rules 7 and 8).
	var stored := 0
	for t in _tower_tiles:
		if (flags[t] & TileFlags.WATERED) != 0:
			stored += Params.TOWER_UNITS_PER_TILE
	var unwatered := _count_unserved(city, bld, flags)
	_treatment_adequate = treatment_plants * Params.TREATMENT_COVERAGE >= consumed
	_consumed = consumed
	ctx.stats.water_capacity = total_capacity
	ctx.stats.water_demand = total_demand
	ctx.stats.unwatered_buildings = unwatered
	ctx.stats.water_stored = stored
	ctx.stats.water_storage_capacity = storage_capacity
	var usage := 100
	if total_capacity > 0:
		@warning_ignore("integer_division")
		usage = mini(100, consumed * 100 / total_capacity)
	var facilities: Array = []
	for a in city.facilities:
		var rec: Dictionary = city.facilities[a]
		var id := Buildings.id_of(rec.get("key", &""))
		if not Params.is_water_facility(id):
			continue
		var anchor: Vector2i = a
		var tower_units := 0
		if id == Buildings.WATER_TOWER:
			var s := Buildings.size(id)
			for dy in s.y:
				for dx in s.x:
					if (flags[(anchor.y + dy) * W + anchor.x + dx] & TileFlags.WATERED) != 0:
						tower_units += Params.TOWER_UNITS_PER_TILE
			if not established: rec["stored"] = tower_units
		facilities.append({"anchor": anchor, "key": rec.get("key", &""),
			"name": Buildings.display_name(id), "output": int(rec.get("output", 0)),
			"stored": tower_units,
			"powered": (flags[anchor.y * W + anchor.x] & TileFlags.POWERED) != 0})
	_baseline_demand = total_demand - _visitors.units
	_summary = {"visitor_demand": _visitors.units, "capacity": total_capacity, "demand": total_demand, "consumed": consumed,
		"usage_percent": usage, "shortage": short, "unwatered_buildings": unwatered,
		"stored": stored, "storage_capacity": storage_capacity,
		"treatment_adequate": _treatment_adequate, "facilities": facilities}
	if short and not _shortage:
		ctx.events.report(&"water_shortage", {"unwatered": unwatered, "demand": total_demand,
			"capacity": total_capacity})
	elif _shortage and not short:
		ctx.events.report(&"water_restored", {})
	_shortage = short


## Rebuild the summary of a saved city from its saved flags and facility
## records without serving, draining or refilling anything. load() then puts
## back the saved totals, which the last pass computed before later growth.
func _summarize_saved(city: City, stats: CityStats) -> void:
	_has_supply_state = true
	var flags := city.flags.data
	var bld := city.building.data
	var zn := city.zone.data
	var draws := Params.draws_water_table()
	var multi := Params.multi_tile_table()
	var loads := Params.water_load_table()
	_consumers.resize(0)
	var total_demand := 0
	var storage_capacity := 0
	var stored := 0
	var i := 0
	for y in H:
		for x in W:
			var id := bld[i]
			if id == Buildings.WATER_TOWER:
				storage_capacity += Params.TOWER_UNITS_PER_TILE
				if (flags[i] & TileFlags.WATERED) != 0:
					stored += Params.TOWER_UNITS_PER_TILE
			elif id != Buildings.NONE and draws[id] != 0:
				total_demand += loads[id] + _visitors.values[i]
				if multi[id] == 0 or Params.is_anchor_tile(bld, zn, i):
					_consumers.append(i)
			i += 1
	var unwatered := _count_unserved(city, bld, flags)
	var facilities: Array = []
	for a in city.facilities:
		var rec: Dictionary = city.facilities[a]
		var id := Buildings.id_of(rec.get("key", &""))
		if not Params.is_water_facility(id) or city.building_at(a.x, a.y) != id:
			continue
		var anchor: Vector2i = a
		var tower_units := 0
		if id == Buildings.WATER_TOWER:
			var s := Buildings.size(id)
			for dy in s.y:
				for dx in s.x:
					var t := (anchor.y + dy) * W + anchor.x + dx
					if t < N and (flags[t] & TileFlags.WATERED) != 0:
						tower_units += Params.TOWER_UNITS_PER_TILE
		facilities.append({"anchor": anchor, "key": rec.get("key", &""),
			"name": Buildings.display_name(id), "output": int(rec.get("output", 0)),
			"stored": tower_units,
			"powered": (flags[anchor.y * W + anchor.x] & TileFlags.POWERED) != 0})
	var capacity := maxi(0, stats.water_capacity)
	@warning_ignore("integer_division")
	var usage := mini(100, _consumed * 100 / capacity) if capacity > 0 else 100
	_baseline_demand = total_demand - _visitors.units
	_summary = {"visitor_demand": _visitors.units, "capacity": capacity, "demand": total_demand, "consumed": _consumed,
		"usage_percent": usage, "shortage": _shortage, "unwatered_buildings": unwatered,
		"stored": stored, "storage_capacity": storage_capacity,
		"treatment_adequate": _treatment_adequate, "facilities": facilities}


## Breadth-first fill through water-conducting tiles from `seed`, neighbours
## north, west, south, east. Appends the tiles reached to `_queue` from
## `tail` on, in fill order, and returns the new tail.
func _flood(seed: int, flags: PackedByteArray, tail: int) -> int:
	var tiles := Params.flood_tiles(seed, flags, TileFlags.CONDUCTS_WATER, _visited)
	for t in tiles:
		_visited[t] = 1
		_queue[tail] = t
		tail += 1
	return tail


## Legacy consumers with no watered tile; agriculture requires the full footprint.
func _count_unserved(city: City, bld: PackedInt32Array, flags: PackedByteArray) -> int:
	var widths := Params.footprint_width_table()
	var heights := Params.footprint_height_table()
	var unserved := 0
	var parcels := {}
	var owners := city.agricultural_parcels.owners()
	for a in _consumers:
		var owner := owners[a]
		if owner != 0:
			if parcels.has(owner): continue
			parcels[owner] = true
			var record := city.agricultural_parcels.record(owner)
			if not AgriculturalParcelService.all_members_served(city,record.members,TileFlags.WATERED):
				unserved += 1
			continue
		var id := bld[a]
		var w := widths[id]
		var h := heights[id]
		var agricultural := Buildings.is_agricultural(id)
		var served := agricultural
		var row := a
		for _dy in h:
			for dx in w:
				var t := row + dx
				if agricultural:
					if t >= N or (flags[t] & TileFlags.WATERED) == 0: served = false
				elif t < N and (flags[t] & TileFlags.WATERED) != 0:
					served = true
			row += W
		if not served:
			unserved += 1
	return unserved


## Update derived accepted demand only. Never allocate or change source/storage state.
func accept_visitor_rows(city: City, rows: Array) -> void:
	_visitors.accept(city,rows,true)
	if not _summary.is_empty() and int(_summary.get("visitor_demand",0)) != _visitors.units:
		_summary["visitor_demand"] = _visitors.units
		_summary["demand"] = _baseline_demand + _visitors.units

## Detached projections carry the current accepted load, not facility guest guesses.
func copy_visitor_load(other: WaterSystem) -> void:
	_visitors.rows = other._visitors.rows.duplicate(true)

func _refresh_visitors(ctx: SimContext) -> void:
	var tourism := ctx.system(&"tourism") as TourismSystem
	accept_visitor_rows(ctx.city,tourism.utility_rows() if tourism != null else _visitors.rows)


## Pipe tiles that hold water although nothing on them draws any: the network
## has a running source and everything attached to it is served. The stored
## flag stays off past the last building, which reads as dry to a mayor who has
## just laid a main. For drawing only; a 1 per tile.
@warning_ignore("integer_division")
static func charged_mains(city: City) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(N)
	var visited := out.duplicate()
	var under := city.underground.data
	var bld := city.building.data
	var flags := city.flags.data
	var pipes := Params.conducts_water_code_table()
	var facilities := Params.water_facility_table()
	var draws := Params.draws_water_table()
	var either := TileFlags.CONDUCTS_WATER | TileFlags.WATERED
	for seed in N:
		if pipes[under[seed]] == 0 or visited[seed] != 0 or (flags[seed] & either) != TileFlags.CONDUCTS_WATER:
			continue
		var tiles := Params.flood_tiles(seed, flags, TileFlags.CONDUCTS_WATER, visited)
		var running := false
		var served := true
		for t in tiles:
			visited[t] = 1
			if (flags[t] & TileFlags.WATERED) != 0:
				running = running or facilities[bld[t]] != 0
			elif draws[bld[t]] != 0:
				served = false
		if running and served:
			for t in tiles:
				if pipes[under[t]] != 0: out[t] = 1
	return out


## Optional derived reporting counters, never source/storage/admission authority.
## Both use whole allocator units; demand includes its nonnegative visitor part.
## Absent together identifies pre-visitor-consumption saves.
static func reporting_problem(data: Dictionary) -> String:
	if not data.has("requested_demand") and not data.has("visitor_demand"): return ""
	for field in ["requested_demand","visitor_demand"]:
		if not TourismState._integer(data.get(field),0,2147483647):
			return "Invalid water reporting units: " + field
	if int(data.visitor_demand) > int(data.requested_demand):
		return "Water visitor demand exceeds total requested demand"
	return ""


## Read-only exact established network budget; no RNG, storage or time tick.
func admission_budget(city: City) -> Dictionary:
	return Params.admission_budget(city,true)
