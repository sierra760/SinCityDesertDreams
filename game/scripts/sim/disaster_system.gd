# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Disasters: natural selection, menu requests, daily progression, damage,
## fires, floods, contamination, emergency crews and the advisor need line.
##
## Rules are written out in docs/simulation/disasters.md; every number comes
## from DisasterParams. Fires, riots, hot contamination and flood water are
## tile sets the system owns; the running major disaster is one record with a
## kind, a point and a day count, plus moving entities for tornado, monster,
## hurricane eye, plane and microwave beam. What an emergency destroys is kept
## as a damage report until the next one starts.
class_name DisasterSystem
extends SimSystem

const FrameBudget := preload("res://scripts/view/loading_frame_budget.gd")

const ScanTables := preload("res://scripts/sim/data/public_scan_tables.gd")

const DIRS_4: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]
const DIRS_8: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, -1), Vector2i(1, 0), Vector2i(1, 1),
	Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(-1, -1)]
const CREW_KINDS: Array[StringName] = [&"fire", &"police", &"military"]
const SERVICE_BITS := TileFlags.CONDUCTS_POWER | TileFlags.POWERED | TileFlags.CONDUCTS_WATER | TileFlags.WATERED
## Days a plane may spend flying in before the crash gives up.
const PLANE_MAX_DAYS := 40
## Search radius for the nearest road when seeding a riot.
const ROAD_SEARCH_RADIUS := 24
## Search radius for the nearest burnable tile when a fire is requested on bare ground.
const FUEL_SEARCH_RADIUS := 10
## Damage within this many tiles of a damaged site's first tile joins that site.
const DAMAGE_SITE_REACH := 10
## What the damage report counts, in the order it lists them.
const DAMAGE_COUNTS: Array[String] = ["buildings", "roads", "rail", "lines", "farms", "trees"]
## Standing buildings the emergency left without a service.
const OUTAGE_COUNTS: Array[String] = ["unpowered", "unwatered"]

var _city: City
var _ctx: SimContext
var _fires: Dictionary = {}       ## Vector2i -> days of fuel left
var _riots: Dictionary = {}       ## Vector2i -> heading 0..3
var _hot: Dictionary = {}         ## Vector2i -> days the contamination keeps spreading
var _flooded: Dictionary = {}     ## Vector2i -> depth
var _flood_remaining := 0
var _flood_total := 0
var _active: Dictionary = {}      ## the running major disaster, or empty
var _fire_recap: Dictionary = {}  ## Standalone fires that share a burning period.
var _entities: Array[Dictionary] = []
var _crews: Array[Dictionary] = []
var _advice: Array[StringName] = []
## The top need last given to the newspaper, and months since then.
var _reported_need := &""
var _need_months := 0
var _outbreak_reported := false
## Destruction removed a served or conducting tile since utilities last ran.
var _utilities_stale := false
## What the current or latest emergency destroyed: {kind, open, told, next,
## sites, earlier, and one count for each of DAMAGE_COUNTS}. Each site is
## [first x, first y, tiles, sum of x, sum of y] in the order damage reached
## it. `earlier` holds sites of reports before this one that the player has
## not been shown; they are stepped through after `sites`. Empty when there is
## nothing to report. A finished report may also hold `unpowered` and
## `unwatered`, the buildings the emergency cut off, and `breaks`, where the
## networks were broken: [site's first x, first y, x, y, network].
var _losses: Dictionary = {}
var _outage := DisasterOutage.new()


func _init() -> void:
	key = &"disasters"


# ── Lifecycle ────────────────────────────────────────────────────────────

func setup(ctx: SimContext) -> void:
	_city = ctx.city
	_ctx = ctx
	_rebuild_overlay()


func daily(ctx: SimContext) -> void:
	var run := _daily
	run.call(ctx, null)


func daily_paced(ctx: SimContext, budget: FrameBudget) -> void:
	await _daily(ctx, budget)


func _daily(ctx: SimContext, budget: FrameBudget) -> void:
	_ctx = ctx
	# Tools can step a day directly. Apply the pending pulses before that day.
	if is_earthquake_shaking():
		advance_earthquake(ctx, DisasterParams.earthquake_duration(earthquake_severity()))
	if not _active.is_empty():
		_step_active(ctx)
	_step_fires(ctx)
	_step_riots(ctx)
	_step_hot(ctx)
	_step_flood(ctx)
	_finish_if_done(ctx)
	if not is_emergency():
		_crews.clear()
	if budget == null:
		_refresh_utilities(ctx)
	else:
		await _refresh_utilities_paced(ctx, budget)
	_sync_stats(ctx)


func monthly(ctx: SimContext, _phase: int = 0) -> void:
	_ctx = ctx
	_advice = _compute_advice(ctx)
	_need_months += 1
	var need: StringName = _advice[0] if not _advice.is_empty() else &""
	if need != &"" and (need != _reported_need or _need_months >= DisasterParams.ADVICE_NEWS_REPEAT_MONTHS):
		ctx.events.report(&"advisor_need", {"need": String(need)}, 0)
		_need_months = 0
	_reported_need = need
	_natural_roll(ctx)
	_refresh_utilities(ctx)
	_sync_stats(ctx)


func yearly(ctx: SimContext) -> void:
	var city := ctx.city
	for y in City.HEIGHT:
		for x in City.WIDTH:
			if city.building_at(x, y) != Buildings.CONTAMINATION:
				continue
			if _hot.has(Vector2i(x, y)):
				continue
			if ctx.rng.chance(1, DisasterParams.CONTAMINATION_CLEAR_ODDS):
				city.building.put(x, y, Buildings.NONE)
				ctx.events.mark_tile(x, y)


func networks_changed(ctx: SimContext, rect: Rect2i) -> void:
	var city := ctx.city
	for key_tile in _fires.keys():
		var t: Vector2i = key_tile
		if not rect.has_point(t):
			continue
		if city.is_water(t.x, t.y) or _spread_odds(city.building_at(t.x, t.y)) <= 0:
			_fires.erase(t)
	for key_tile in _riots.keys():
		var t: Vector2i = key_tile
		if rect.has_point(t) and not _walkable(city, t):
			_riots.erase(t)
	_sync_stats(ctx)


# ── Public interface ─────────────────────────────────────────────────────

## Start a disaster now. `at` may be (-1,-1) to let the system choose a place.
func request(ctx: SimContext, kind: StringName, at: Vector2i = Vector2i(-1, -1)) -> bool:
	_ctx = ctx
	if not DisasterParams.KINDS.has(kind):
		return false
	if not _is_fire_only(kind) and not _active.is_empty():
		return false
	var survey := _survey(ctx.city)
	if not _precondition(ctx.stats, survey, kind, false):
		return false
	var started := _start(ctx, kind, at, survey)
	_refresh_utilities(ctx)
	return started


## Why `request` refused `kind` in `city`, as a short sentence for the player.
## Call it after a refused request. Reads the map only: no random draws and no
## state change.
func unavailable_reason(city: City, kind: StringName) -> String:
	if not DisasterParams.KINDS.has(kind):
		return "That disaster is not available."
	if not _is_fire_only(kind) and not _active.is_empty():
		return "Another disaster is still under way."
	if city == null:
		return ""
	var survey := _survey(city)
	match kind:
		&"fire", &"firestorm":
			if not survey["has_flammable"]: return "Needs something that can burn."
		&"flood", &"major_flood":
			if not survey["has_flood_shore"]: return "Needs low ground beside water."
		&"hurricane":
			if not survey["has_shore"]: return "Needs shoreline."
		&"riot", &"mass_riots":
			if not survey["has_road"]: return "Needs a road."
			return "Needs a road near developed land."
		&"hazard":
			if int(survey["max_pollution"]) < DisasterParams.HAZARD_POLLUTION:
				return "Needs heavily polluted ground."
		&"meltdown":
			if not survey["has_nuclear"]:
				return "Needs a %s." % Buildings.display_name(Buildings.NUCLEAR_PLANT)
		&"microwave":
			if not survey["has_microwave"]:
				return "Needs a %s." % Buildings.display_name(Buildings.MICROWAVE_PLANT)
		&"chemical_spill":
			if not survey["has_industrial"]: return "Needs industry."
		&"volcano":
			if survey["volcano_vent"].x < 0: return "Needs land with room to rise."
	return "There is no suitable place for it right now."


## Place an emergency crew. Only possible during an emergency.
func dispatch(kind: StringName, at: Vector2i) -> bool:
	if _ctx == null or _city == null or not is_emergency():
		return false
	if not CREW_KINDS.has(kind):
		return false
	if not _city.in_bounds(at.x, at.y) or _city.is_water(at.x, at.y):
		return false
	var limit := crews_available(kind)
	if limit <= 0:
		return false
	var same := 0
	var oldest := -1
	for i in _crews.size():
		if StringName(_crews[i]["kind"]) == kind:
			same += 1
			if oldest < 0:
				oldest = i
	if same >= limit and oldest >= 0:
		_crews.remove_at(oldest)
	_crews.append({"kind": String(kind), "x": at.x, "y": at.y, "day": _ctx.clock.day})
	_ctx.events.mark_tile(at.x, at.y)
	return true


## Crews the city can field of one kind.
func crews_available(kind: StringName) -> int:
	return int(crews_summary().get(kind, 0))


## Crews the city can field of every kind, keyed by crew kind, from one
## inexpensive look at the building grid. The toolbar asks this whenever it
## refreshes during an emergency.
func crews_summary() -> Dictionary:
	if _city == null:
		return {&"fire": 0, &"police": 0, &"military": 0}
	var fire := mini(_fast_count_anchors(_city, Buildings.FIRE_STATION), DisasterParams.MAX_CREWS)
	var police := mini(_fast_count_anchors(_city, Buildings.POLICE_STATION), DisasterParams.MAX_CREWS)
	var military := 0
	var cells := _city.building.data
	for id in _military_ids():
		if cells.has(id):
			military = DisasterParams.MILITARY_CREWS
			break
	if fire == 0 and police == 0 and military == 0:
		military = 1
	return {&"fire": fire, &"police": police, &"military": military}


## Same count as _count_anchors, searching the backing bytes natively.
func _fast_count_anchors(city: City, id: int) -> int:
	var cells := city.building.data
	if not Buildings.is_multi_tile(id):
		return cells.count(id)
	var n := 0
	var width := city.building.width
	var i := cells.find(id)
	while i >= 0:
		if Zones.corners(city.zone.at(i % width, i / width)) & Zones.CORNER_NW:
			n += 1
		i = cells.find(id, i + 1)
	return n


static var _military_cache: PackedInt32Array = PackedInt32Array()
static var _military_cached := false


static func _military_ids() -> PackedInt32Array:
	if not _military_cached:
		for id in Buildings.COUNT:
			if Buildings.category(id) == Buildings.Category.MILITARY:
				_military_cache.append(id)
		_military_cached = true
	return _military_cache


func crews() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in _crews:
		out.append({"kind": StringName(c["kind"]), "x": int(c["x"]), "y": int(c["y"]),
			"pos": Vector2i(int(c["x"]), int(c["y"]))})
	return out


## Moving things for the renderer: tornado, monster, hurricane eye, plane, beam.
func entities() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e in _entities:
		var record := {"kind": StringName(e["kind"]), "x": int(e["x"]), "y": int(e["y"]),
			"pos": Vector2i(int(e["x"]), int(e["y"])), "heading": int(e.get("heading", 0)),
			"frame": int(e["frame"])}
		if record.kind == &"plane":
			record.crash_site = Vector2i(int(e.get("tx", _active.get("x", -1))), int(e.get("ty", _active.get("y", -1))))
		out.append(record)
	return out


func fires() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for t in _fires:
		out.append(t)
	return out


func flooded() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for t in _flooded:
		out.append(t)
	return out


func advice() -> Array[StringName]:
	return _advice.duplicate()


func is_emergency() -> bool:
	return not _active.is_empty() or not _fires.is_empty() or not _riots.is_empty()


## Current incident position for navigation, without changing state or RNG.
## Moving hazards take precedence; remaining tile hazards precede the epicenter.
func emergency_target() -> Vector2i:
	if _city == null or not is_emergency():
		return Vector2i(-1, -1)
	for entity: Dictionary in _entities:
		var point := Vector2i(int(entity.get("x", -1)), int(entity.get("y", -1)))
		if _city.in_bounds(point.x, point.y): return point
	for tiles: Dictionary in [_riots, _fires, _flooded, _hot]:
		for point: Vector2i in tiles:
			if _city.in_bounds(point.x, point.y): return point
	if _active.get("kind", "") == "hurricane":
		return Vector2i(-1, -1)
	var origin := Vector2i(int(_active.get("x", -1)), int(_active.get("y", -1)))
	return origin if _city.in_bounds(origin.x, origin.y) else Vector2i(-1, -1)


## What the latest emergency destroyed, once it is over: {kind, sites,
## earlier, left, told, and one count for each of DAMAGE_COUNTS}. `sites` and
## the counts are this emergency's; `earlier` is how many places from reports
## before it are still on the list, and `left` how many places of both kinds
## have not been shown. Empty while an emergency is still under way and when
## there is nothing to show or the report was dismissed.
func damage_report() -> Dictionary:
	if _losses.is_empty() or bool(_losses.get("open", false)):
		return {}
	var sites: Array = _losses["sites"]
	var earlier: Array = _losses["earlier"]
	var out := {"kind": StringName(String(_losses["kind"])), "sites": sites.size(), "earlier": earlier.size(),
		"left": sites.size() + earlier.size() - int(_losses["next"]), "told": bool(_losses["told"])}
	for count: String in DAMAGE_COUNTS:
		out[count] = int(_losses[count])
	for count: String in OUTAGE_COUNTS:
		out[count] = int(_losses.get(count, 0))
	# The networks that were broken in one of the damaged places.
	out["broken"] = [] as Array[StringName]
	for entry: Array in _losses.get("breaks", []):
		var network := &"water" if int(entry[4]) == DisasterOutage.WATER else &"power"
		if not out["broken"].has(network):
			out["broken"].append(network)
	return out


## Buildings that a disaster cut off from a network and that are still
## without it, as {power, water}.
func still_cut_off() -> Dictionary:
	var counts := _outage.still_cut(_city) if _city != null else PackedInt32Array([0, 0])
	return {&"power": counts[DisasterOutage.POWER], &"water": counts[DisasterOutage.WATER]}


## The network broken at `at` (&"power" or &"water") when that is one of the
## breaks in the report, nothing carries the service there yet and buildings
## are still without it, or empty.
func break_at(at: Vector2i) -> StringName:
	var still_cut := still_cut_off()
	for entry: Array in _losses.get("breaks", []):
		if Vector2i(int(entry[2]), int(entry[3])) != at:
			continue
		var water := int(entry[4]) == DisasterOutage.WATER
		if int(still_cut[&"water" if water else &"power"]) == 0:
			continue
		if not _city.flags.has_bits(at.x, at.y, TileFlags.CONDUCTS_WATER if water else TileFlags.CONDUCTS_POWER):
			return &"water" if water else &"power"
	return &""


## Damaged places the player has not been shown yet.
func damage_sites_left() -> int:
	return int(damage_report().get("left", 0))


## The next damaged place, stepping past it: where a network was broken there,
## else its middle; (-1,-1) when the report has no more to show.
func next_damage_site() -> Vector2i:
	if damage_sites_left() <= 0:
		return Vector2i(-1, -1)
	var site: Array = _unseen_sites()[0]
	_losses["next"] = int(_losses["next"]) + 1
	for entry: Array in _losses.get("breaks", []):
		if entry[0] == site[0] and entry[1] == site[1]:
			return Vector2i(int(entry[2]), int(entry[3]))
	var tiles := maxi(1, int(site[2]))
	return Vector2i(clampi(int(site[3]) / tiles, 0, City.WIDTH - 1), clampi(int(site[4]) / tiles, 0, City.HEIGHT - 1))


## The player has seen the summary; it is not announced again.
func mark_damage_report_told() -> void:
	if not _losses.is_empty():
		_losses["told"] = true
		_outage.forget_links()


## Forget the finished report and the earlier places listed with it. A report
## still being gathered stays, without the earlier places.
func dismiss_damage_report() -> void:
	if not bool(_losses.get("open", false)):
		_outage.forget_links()
	if bool(_losses.get("open", false)):
		_losses["earlier"] = []
	else:
		_losses = {}


## Live crowd tiles for the read-only incident renderer.
func riots() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for point: Vector2i in _riots: out.append(point)
	return out


func active() -> Dictionary:
	return _active.duplicate(true)


func has_active_tornado() -> bool:
	return _active.get("kind", "") == "tornado"


func earthquake_severity() -> int:
	return int(_active.get("quake_severity", 0))


func earthquake_elapsed() -> float:
	return float(_active.get("quake_elapsed", 0.0))


func is_earthquake_shaking() -> bool:
	var severity := earthquake_severity()
	return severity > 0 and earthquake_elapsed() < DisasterParams.earthquake_duration(severity)


## Advance the initial shock in seconds at the authored Slow rate.
## True if a pulse changed tiles or started a fire.
func advance_earthquake(ctx: SimContext, seconds: float) -> bool:
	var severity := earthquake_severity()
	var elapsed := earthquake_elapsed()
	var duration := DisasterParams.earthquake_duration(severity)
	var next_elapsed := minf(elapsed + seconds, duration)
	var interval := DisasterParams.EARTHQUAKE_PULSE_SECONDS
	# Frame and save rounding can leave an exact boundary a fraction short.
	const TIME_EPSILON := 0.000001
	if duration - next_elapsed < TIME_EPSILON:
		next_elapsed = duration
	_active["quake_elapsed"] = next_elapsed
	var pulses := DisasterParams.EARTHQUAKE_PULSES[severity - 1]
	var first := floori((elapsed + TIME_EPSILON) / interval) + 1
	var last := mini(pulses, floori((next_elapsed + TIME_EPSILON) / interval))
	if last < first:
		return false
	var center := Vector2i(int(_active["x"]), int(_active["y"]))
	for pulse in range(first, last + 1):
		_earthquake_pulse(ctx, center, severity, pulse)
	_refresh_utilities(ctx)
	_sync_stats(ctx)
	return ctx.events.map_dirty.has_area()


# ── Save state ───────────────────────────────────────────────────────────

func save() -> Dictionary:
	var out := {
		"fires": _tiles_to_json(_fires),
		"riots": _tiles_to_json(_riots),
		"hot": _tiles_to_json(_hot),
		"flood": _tiles_to_json(_flooded),
		"flood_remaining": _flood_remaining,
		"flood_total": _flood_total,
		"active": _active.duplicate(true),
		"fire_recap": _fire_recap.duplicate(true),
		"entities": _entities.duplicate(true),
		"crews": _crews.duplicate(true),
		"advice": _advice_to_json(),
		"reported_need": String(_reported_need),
		"need_months": _need_months,
		"outbreak_reported": _outbreak_reported,
	}
	# A city with no damage report saves exactly what it saved before reports.
	if not _losses.is_empty():
		out["losses"] = _losses.duplicate(true)
	var outage := _outage.save()
	if not outage.is_empty():
		out["outage"] = outage
	return out


func load(data: Dictionary) -> void:
	_fires = _tiles_from_json(data.get("fires", {}))
	_riots = _tiles_from_json(data.get("riots", {}))
	_hot = _tiles_from_json(data.get("hot", {}))
	_flooded = _tiles_from_json(data.get("flood", {}))
	_flood_remaining = int(data.get("flood_remaining", 0))
	_flood_total = int(data.get("flood_total", 0))
	var active_in: Dictionary = data.get("active", {})
	_active = {}
	for k in active_in:
		var v: Variant = active_in[k]
		if k == "quake_elapsed":
			_active["quake_elapsed"] = float(v)
		else:
			_active[String(k)] = int(v) if typeof(v) == TYPE_FLOAT else v
	_fire_recap = _ints(data.get("fire_recap", {}))
	if not data.has("fire_recap") and _active.is_empty() and not _fires.is_empty():
		# Older saves kept the flames but have no record of earlier fire damage.
		var tile: Vector2i = _fires.keys()[0]
		_fire_recap = {"kind": "fire", "x": tile.x, "y": tile.y}
	_entities.clear()
	var entities_in: Array = data.get("entities", [])
	for e in entities_in:
		_entities.append(_ints(e))
	_crews.clear()
	var crews_in: Array = data.get("crews", [])
	for c in crews_in:
		_crews.append(_ints(c))
	_advice.clear()
	var advice_in: Array = data.get("advice", [])
	for a in advice_in:
		_advice.append(StringName(String(a)))
	_reported_need = StringName(String(data.get("reported_need", "")))
	_need_months = int(data.get("need_months", 0))
	_outbreak_reported = bool(data.get("outbreak_reported", false))
	_losses = _losses_from_json(data.get("losses", {}))
	_outage.load(data.get("outage"))
	if not data.has("outage") and bool(_losses.get("open", false)) and _city != null:
		# Saved mid-emergency before outages were counted: start counting here,
		# so buildings that were already dark are not blamed on it.
		_outage.begin(_city, false)
	_rebuild_overlay()


func _tiles_to_json(tiles: Dictionary) -> Dictionary:
	var out := {}
	for t in tiles:
		out[tile_key(t)] = int(tiles[t])
	return out


func _tiles_from_json(data: Dictionary) -> Dictionary:
	var out := {}
	for k in data:
		var t := parse_tile_key(String(k))
		if t.x >= 0:
			out[t] = int(data[k])
	return out


func _advice_to_json() -> Array:
	var out: Array = []
	for a in _advice:
		out.append(String(a))
	return out


## A saved damage report with whole numbers, or none when it is not one.
## Whatever is missing or of the wrong kind reads as nothing lost.
func _losses_from_json(data: Variant) -> Dictionary:
	if typeof(data) != TYPE_DICTIONARY or typeof((data as Dictionary).get("kind")) not in [TYPE_STRING, TYPE_STRING_NAME]:
		return {}
	var saved: Dictionary = data
	var out := {"kind": String(saved["kind"]), "open": typeof(saved.get("open")) == TYPE_BOOL and bool(saved["open"]),
		"told": typeof(saved.get("told")) == TYPE_BOOL and bool(saved["told"]), "next": 0, "sites": [], "earlier": []}
	for count: String in DAMAGE_COUNTS:
		out[count] = _whole(saved.get(count))
	var listed := 0
	for list: String in ["sites", "earlier"]:
		var sites: Array = out[list]
		var sites_in: Variant = saved.get(list)
		if typeof(sites_in) == TYPE_ARRAY:
			for entry: Variant in sites_in:
				if typeof(entry) != TYPE_ARRAY or (entry as Array).size() != 5:
					continue
				var site: Array = []
				for value: Variant in entry:
					site.append(_whole(value))
				sites.append(site)
		listed += sites.size()
	out["next"] = clampi(_whole(saved.get("next")), 0, listed)
	for count: String in OUTAGE_COUNTS:
		if saved.has(count):
			out[count] = _whole(saved[count])
	var breaks: Array = []
	if typeof(saved.get("breaks")) == TYPE_ARRAY:
		for entry: Variant in saved["breaks"]:
			if typeof(entry) != TYPE_ARRAY or (entry as Array).size() != 5:
				continue
			var numbers: Array = (entry as Array).map(_whole)
			if numbers[2] >= 0 and numbers[2] < City.WIDTH and numbers[3] >= 0 and numbers[3] < City.HEIGHT:
				breaks.append(numbers)
	if not breaks.is_empty():
		out["breaks"] = breaks
	return out


func _whole(value: Variant) -> int:
	return int(value) if typeof(value) in [TYPE_INT, TYPE_FLOAT] else 0


## Numbers come back from JSON as floats; keep every record integral.
func _ints(record: Dictionary) -> Dictionary:
	var out := {}
	for k in record:
		var v: Variant = record[k]
		out[String(k)] = int(v) if typeof(v) == TYPE_FLOAT else v
	return out


func _rebuild_overlay() -> void:
	if _city == null:
		return
	_city.flood_overlay.clear()
	for t in _flooded:
		_city.flood_overlay[t] = int(_flooded[t])


# ── Natural selection ────────────────────────────────────────────────────

func _natural_roll(ctx: SimContext) -> void:
	if not ctx.stats.disasters_enabled or not _active.is_empty():
		return
	var odds: int = DisasterParams.NATURAL_ODDS_BY_DIFFICULTY.get(ctx.city.difficulty, 60)
	if ctx.clock.day / GameClock.DAYS_PER_MONTH < odds:
		return
	var chance := 1 + ctx.stats.population / DisasterParams.POPULATION_PER_EXTRA_CHANCE
	if not ctx.rng.chance(chance, odds):
		return
	var survey := _survey(ctx.city)
	var pool: Array[StringName] = []
	var weights: Array[int] = []
	var total := 0
	for kind in DisasterParams.KINDS:
		if not _precondition(ctx.stats, survey, kind, true):
			continue
		var w: int = DisasterParams.NATURAL_WEIGHTS.get(kind, 0)
		if w <= 0:
			continue
		pool.append(kind)
		weights.append(w)
		total += w
	if total <= 0:
		return
	var pick := ctx.rng.below(total)
	for i in pool.size():
		pick -= weights[i]
		if pick < 0:
			_start(ctx, pool[i], Vector2i(-1, -1), survey)
			return


## What the map must offer for a kind to happen. The city-condition gates
## (crime, population, pollution, high ground) apply only to natural rolls;
## a request from the menu needs only the physical ingredients.
func _precondition(stats: CityStats, survey: Dictionary, kind: StringName, natural: bool) -> bool:
	var riot_ok: bool = not natural or stats.average_crime >= DisasterParams.RIOT_CRIME \
		or stats.approval <= DisasterParams.RIOT_APPROVAL
	match kind:
		&"fire", &"firestorm": return survey["has_flammable"]
		&"flood", &"major_flood": return survey["has_flood_shore"]
		&"hurricane": return survey["has_shore"]
		&"riot": return riot_ok and survey["has_road"]
		&"mass_riots": return riot_ok and survey["has_road"] \
			and (not natural or stats.population >= DisasterParams.MASS_RIOT_POPULATION)
		&"hazard": return not natural or int(survey["max_pollution"]) >= DisasterParams.HAZARD_POLLUTION
		&"earthquake", &"tornado": return true
		&"monster": return not natural or stats.population >= DisasterParams.MONSTER_POPULATION
		&"meltdown": return survey["has_nuclear"]
		&"microwave": return survey["has_microwave"]
		&"volcano":
			return not natural or (survey["volcano_vent"].x >= 0 and int(survey["max_ground"]) >= DisasterParams.VOLCANO_MIN_PEAK)
		&"chemical_spill": return survey["has_industrial"]
		&"plane_crash": return not natural or survey["has_runway"] \
			or stats.population >= DisasterParams.PLANE_CRASH_POPULATION
	return false


## One pass over the map collecting everything the preconditions need.
func _survey(city: City) -> Dictionary:
	var terrain := city.terrain.data
	var s := {
		"has_flammable": false, "has_shore": false, "has_flood_shore": false, "has_road": false, "has_nuclear": false,
		"has_microwave": false, "has_industrial": false, "has_runway": false,
		"max_ground": 0, "volcano_vent": Vector2i(-1, -1),
		"max_pollution": 0, "polluted": Vector2i(-1, -1),
	}
	var max_ground := 0
	var best_vent_score := -1
	for y in City.HEIGHT:
		for x in City.WIDTH:
			var id := city.building_at(x, y)
			if not s["has_flammable"] and _spread_odds(id) > 0 and not city.is_water(x, y):
				s["has_flammable"] = true
			if not s["has_road"] and Buildings.is_road_like(id):
				s["has_road"] = true
			match id:
				Buildings.NUCLEAR_PLANT: s["has_nuclear"] = true
				Buildings.MICROWAVE_PLANT: s["has_microwave"] = true
				Buildings.RUNWAY, Buildings.RUNWAY_CROSS: s["has_runway"] = true
			if Buildings.category(id) == Buildings.Category.INDUSTRIAL:
				s["has_industrial"] = true
			if not city.is_water(x, y):
				var h := city.ground_height(x, y)
				max_ground = maxi(max_ground, h)
				var rise := mini(DisasterParams.VOLCANO_RISE, City.ALT_MASK - h)
				# Prefer the full rise, then the highest ground among equal rises.
				var vent_score := rise * (City.ALT_MASK + 1) + h
				if rise > 0 and vent_score > best_vent_score:
					best_vent_score = vent_score
					s["volcano_vent"] = Vector2i(x, y)
				if not s["has_flood_shore"] and _touches_water(terrain, x, y):
					s["has_shore"] = true
					s["has_flood_shore"] = _can_flood_from_shore(city, Vector2i(x, y))
	s["max_ground"] = max_ground
	for cy in City.HALF:
		for cx in City.HALF:
			var p := city.pollution.at(cx, cy)
			if p > int(s["max_pollution"]):
				s["max_pollution"] = p
				s["polluted"] = Vector2i(cx * 2, cy * 2)
	return s


# ── Starting a disaster ──────────────────────────────────────────────────

func _start(ctx: SimContext, kind: StringName, at: Vector2i, survey: Dictionary) -> bool:
	var point := _pick_point(ctx, kind, at, survey)
	if point.x < 0:
		return false
	var major := not _is_fire_only(kind)
	# A new emergency starts a new damage report, which keeps the places of
	# the last one that were never shown; a report already under way keeps
	# gathering and takes the name of the larger disaster.
	var losses_before := _losses.duplicate(true)
	if not bool(_losses.get("open", false)):
		_open_losses(String(kind))
	elif major:
		_losses["kind"] = String(kind)
	if major:
		_active = {"kind": String(kind), "x": point.x, "y": point.y, "remaining": 1, "wrecked": 0, "burned": 0}
		if kind in [&"flood", &"major_flood", &"hurricane"]:
			_active["flooded"] = 0
	var ok := true
	match kind:
		&"fire":
			ok = _ignite(ctx, point.x, point.y)
		&"firestorm":
			ok = _ignite_spiral(ctx, point, DisasterParams.FIRESTORM_FIRES) > 0
		&"flood":
			_begin_flood(ctx, point, DisasterParams.FLOOD_SEEDS, DisasterParams.FLOOD_DAYS)
		&"major_flood":
			_begin_flood(ctx, point, DisasterParams.MAJOR_FLOOD_SEEDS, DisasterParams.MAJOR_FLOOD_DAYS)
		&"riot":
			_riots[point] = ctx.rng.below(4)
			_active["remaining"] = DisasterParams.RIOT_DAYS
		&"mass_riots":
			ok = _begin_mass_riots(ctx, point)
			_active["remaining"] = DisasterParams.MASS_RIOT_DAYS
		&"hazard":
			_begin_hazard(ctx, point)
		&"earthquake":
			_active["quake_severity"] = ctx.rng.range_int(1, DisasterParams.EARTHQUAKE_PULSES.size())
			_active["quake_elapsed"] = 0.0
			_active["remaining"] = DisasterParams.EARTHQUAKE_AFTERMATH_DAYS
		&"tornado":
			_entities.append({"kind": "tornado", "x": point.x, "y": point.y, "frame": 0,
				"heading": ctx.rng.below(8)})
			_active["remaining"] = DisasterParams.TORNADO_DAYS
		&"monster":
			var entry := _monster_entry(point)
			_entities.append({"kind": "monster", "x": entry.x, "y": entry.y, "frame": 0,
				"heading": _heading_toward(entry, point), "tx": point.x, "ty": point.y,
				"arrived": false, "leaving": false})
			_active["remaining"] = DisasterParams.MONSTER_DAYS
		&"meltdown":
			_begin_meltdown(ctx, point)
			_active["remaining"] = DisasterParams.MELTDOWN_DAYS
		&"microwave":
			_entities.append({"kind": "beam", "x": point.x + 1, "y": point.y + 1, "frame": 0,
				"heading": ctx.rng.below(8)})
			_active["remaining"] = DisasterParams.BEAM_DAYS
		&"volcano":
			ok = _raise_cone(ctx, point)
			_active["remaining"] = DisasterParams.VOLCANO_DAYS
		&"chemical_spill":
			_begin_spill(ctx, point)
			_active["remaining"] = DisasterParams.CONTAMINATION_SPREAD_DAYS
		&"hurricane":
			var track := _hurricane_track(ctx, point)
			_entities.append({"kind": "hurricane", "x": track[0].x, "y": track[0].y, "frame": 0,
				"heading": _heading_toward(track[0], track[1]), "tx": track[1].x, "ty": track[1].y})
			_flood_remaining = DisasterParams.HURRICANE_FLOOD_DAYS
			_active["remaining"] = DisasterParams.HURRICANE_DAYS
		&"plane_crash":
			var edge := _edge_point(ctx)
			_entities.append({"kind": "plane", "x": edge.x, "y": edge.y, "frame": 0,
				"heading": _heading_toward(edge, point), "tx": point.x, "ty": point.y})
			_active["remaining"] = PLANE_MAX_DAYS
	if not ok:
		if major:
			_active = {}
			_entities.clear()
		_losses = losses_before
		return false
	var args := {"kind": String(kind), "x": point.x, "y": point.y}
	if not major:
		if _fire_recap.is_empty():
			_fire_recap = args.duplicate()
			_fire_recap["wrecked"] = 0
		elif kind == &"firestorm" and _fire_recap["kind"] == "fire":
			_fire_recap.merge(args, true)
	ctx.events.report(&"disaster_started", args, 3)
	ctx.events.notify(&"disaster", args)
	if major and _count_anchors(ctx.city, Buildings.FIRE_STATION) == 0 \
			and _count_anchors(ctx.city, Buildings.POLICE_STATION) == 0 \
			and not _has_category(ctx.city, Buildings.Category.MILITARY):
		ctx.events.notify(&"national_guard", {})
	_sync_stats(ctx)
	return true


func _pick_point(ctx: SimContext, kind: StringName, at: Vector2i, survey: Dictionary) -> Vector2i:
	var city := ctx.city
	var given := city.in_bounds(at.x, at.y)
	match kind:
		&"fire":
			if given:
				return _spiral_find(city, at, FUEL_SEARCH_RADIUS, func(p: Vector2i) -> bool:
					return not city.is_water(p.x, p.y) and _spread_odds(city.building_at(p.x, p.y)) > 0)
			# An unplaced fire breaks out where there is something to burn
			# together: a built-up lot first, a thicket of trees otherwise.
			var built := _random_tile_where(ctx, func(p: Vector2i) -> bool:
				return Buildings.is_developed(city.building_at(p.x, p.y)) and _spread_odds(city.building_at(p.x, p.y)) > 0)
			if built.x >= 0:
				return built
			var thicket := _random_tile_where(ctx, func(p: Vector2i) -> bool:
				if city.is_water(p.x, p.y) or _spread_odds(city.building_at(p.x, p.y)) <= 0:
					return false
				var burnable := 0
				for d in DIRS_4:
					if _spread_odds(city.building_at(p.x + d.x, p.y + d.y)) > 0:
						burnable += 1
				return burnable >= 2)
			if thicket.x >= 0:
				return thicket
			return _random_tile_where(ctx, func(p: Vector2i) -> bool:
				return not city.is_water(p.x, p.y) and _spread_odds(city.building_at(p.x, p.y)) > 0)
		&"flood", &"major_flood", &"hurricane":
			var shore := _shoreline(city, kind != &"hurricane")
			if shore.is_empty():
				return Vector2i(-1, -1)
			if given:
				return _nearest_of(shore, at)
			return ctx.rng.pick(shore)
		&"riot", &"mass_riots":
			var center := at if given else _random_developed_tile(ctx)
			return _spiral_find(city, center, ROAD_SEARCH_RADIUS, func(p: Vector2i) -> bool:
				return Buildings.is_road_like(city.building_at(p.x, p.y)))
		&"hazard":
			if given:
				return at
			if int(survey["max_pollution"]) < DisasterParams.HAZARD_POLLUTION:
				return Vector2i(-1, -1)
			return survey["polluted"]
		&"meltdown":
			return _plant_anchor(ctx, Buildings.NUCLEAR_PLANT, at)
		&"microwave":
			return _plant_anchor(ctx, Buildings.MICROWAVE_PLANT, at)
		&"volcano":
			return at if given else survey["volcano_vent"]
		&"chemical_spill":
			if given and Buildings.category(city.building_at(at.x, at.y)) == Buildings.Category.INDUSTRIAL:
				return city.anchor_of(at.x, at.y)
			var found := _random_tile_where(ctx, func(p: Vector2i) -> bool:
				return Buildings.category(city.building_at(p.x, p.y)) == Buildings.Category.INDUSTRIAL)
			return city.anchor_of(found.x, found.y) if found.x >= 0 else found
		&"monster":
			return at if given else _developed_centroid(city)
		&"earthquake":
			if given:
				return at
			# The fault lies near the city, not always beneath it.
			var near := _random_developed_tile(ctx)
			var scatter := DisasterParams.EARTHQUAKE_EPICENTER_SCATTER
			return Vector2i(clampi(near.x + ctx.rng.below(scatter * 2 + 1) - scatter, 0, City.WIDTH - 1),
				clampi(near.y + ctx.rng.below(scatter * 2 + 1) - scatter, 0, City.HEIGHT - 1))
	if given:
		return at
	return _random_developed_tile(ctx)


func _plant_anchor(ctx: SimContext, plant_id: int, at: Vector2i) -> Vector2i:
	var city := ctx.city
	if city.in_bounds(at.x, at.y) and city.building_at(at.x, at.y) == plant_id:
		return city.anchor_of(at.x, at.y)
	var found := _random_tile_where(ctx, func(p: Vector2i) -> bool:
		return city.building_at(p.x, p.y) == plant_id)
	return city.anchor_of(found.x, found.y) if found.x >= 0 else found


# ── Onsets ───────────────────────────────────────────────────────────────

func _begin_flood(ctx: SimContext, point: Vector2i, seeds: int, days: int) -> void:
	var shore := _shoreline(ctx.city)
	shore.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _chebyshev(a, point) < _chebyshev(b, point))
	for i in mini(seeds, shore.size()):
		_flood_tile(ctx, shore[i])
	_flood_remaining = days


func _begin_mass_riots(ctx: SimContext, center: Vector2i) -> bool:
	var city := ctx.city
	var placed := 0
	for i in DisasterParams.MASS_RIOT_SEEDS:
		var spread := DisasterParams.MASS_RIOT_SPREAD
		var probe := center + Vector2i(ctx.rng.below(spread * 2 + 1) - spread, ctx.rng.below(spread * 2 + 1) - spread)
		var road := _spiral_find(city, probe, 8, func(p: Vector2i) -> bool:
			return Buildings.is_road_like(city.building_at(p.x, p.y)))
		if road.x < 0:
			continue
		_riots[road] = ctx.rng.below(4)
		ctx.events.mark_tile(road.x, road.y)
		placed += 1
	return placed > 0


func _begin_hazard(ctx: SimContext, point: Vector2i) -> void:
	_contaminate(ctx, point, 0)
	for d in DIRS_4:
		var n := point + d
		_ignite(ctx, n.x, n.y)


func _begin_meltdown(ctx: SimContext, anchor: Vector2i) -> void:
	var city := ctx.city
	var size := Buildings.size(Buildings.NUCLEAR_PLANT)
	_wreck(ctx, anchor.x, anchor.y)
	for dy in size.y:
		for dx in size.x:
			_contaminate(ctx, anchor + Vector2i(dx, dy), DisasterParams.CONTAMINATION_SPREAD_DAYS)
	var center := anchor + size / 2
	var r := DisasterParams.MELTDOWN_RADIUS
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var p := center + Vector2i(dx, dy)
			if not city.in_bounds(p.x, p.y) or not ctx.rng.chance(1, DisasterParams.MELTDOWN_HIT_ODDS):
				continue
			if ctx.rng.chance(1, DisasterParams.MELTDOWN_FIRE_ODDS):
				_ignite(ctx, p.x, p.y)
			elif _wreck(ctx, p.x, p.y) > 0 and ctx.rng.chance(1, 2):
				_contaminate(ctx, p, 0)


func _begin_spill(ctx: SimContext, anchor: Vector2i) -> void:
	var city := ctx.city
	var id := city.building_at(anchor.x, anchor.y)
	var size := Buildings.size(id)
	_wreck(ctx, anchor.x, anchor.y)
	for dy in size.y:
		for dx in size.x:
			_contaminate(ctx, anchor + Vector2i(dx, dy), DisasterParams.CONTAMINATION_SPREAD_DAYS)
	var r := DisasterParams.SPILL_RADIUS
	for i in DisasterParams.SPILL_SCATTER:
		var p := anchor + Vector2i(ctx.rng.below(r * 2 + 1) - r, ctx.rng.below(r * 2 + 1) - r)
		if city.in_bounds(p.x, p.y) and not city.is_water(p.x, p.y):
			_contaminate(ctx, p, 0)


## Each pulse visits a wider ring around the epicenter. Square-root spacing
## gives each ring a similar area. A built tile is struck most often at the
## epicenter; the chance falls with the cube of the distance still to go to
## the quake's radius, so the far part of the last rings is barely touched.
func _earthquake_pulse(ctx: SimContext, center: Vector2i, severity: int, pulse: int) -> void:
	var city := ctx.city
	var radius := DisasterParams.EARTHQUAKE_RADII[severity - 1]
	var pulses := DisasterParams.EARTHQUAKE_PULSES[severity - 1]
	var peak := DisasterParams.EARTHQUAKE_PEAK_PERCENT[severity - 1]
	var inner := -1 if pulse == 1 else floori(radius * sqrt(float(pulse - 1) / pulses))
	var outer := floori(radius * sqrt(float(pulse) / pulses))
	var certain := 100 * radius * radius * radius
	for y in range(maxi(0, center.y - outer), mini(City.HEIGHT, center.y + outer + 1)):
		for x in range(maxi(0, center.x - outer), mini(City.WIDTH, center.x + outer + 1)):
			var away := (x - center.x) * (x - center.x) + (y - center.y) * (y - center.y)
			if away > outer * outer or (inner >= 0 and away <= inner * inner):
				continue
			if not _is_built(city.building_at(x, y)):
				continue
			var left := radius - int(sqrt(float(away)))
			if not ctx.rng.chance(peak * left * left * left, certain):
				continue
			if ctx.rng.chance(1, DisasterParams.EARTHQUAKE_FIRE_ODDS):
				_ignite(ctx, x, y)
			else:
				_wreck(ctx, x, y)


## Lift the vent by VOLCANO_RISE; the ground around it is pulled up into a
## cone one level per ring and every tile the cone touches is cleared.
func _raise_cone(ctx: SimContext, vent: Vector2i) -> bool:
	var city := ctx.city
	var ground := city.ground_height(vent.x, vent.y)
	var peak := mini(ground + DisasterParams.VOLCANO_RISE, City.ALT_MASK)
	if peak == ground:
		return false
	var before := city.duplicate_city()
	before.imported_power_links=city.imported_power_links.duplicate()
	if city.terrain_surface is TerrainSurface: before.terrain_surface=city.terrain_surface.duplicate_surface()
	var candidate := before.duplicate_city()
	if before.terrain_surface is TerrainSurface: candidate.terrain_surface=before.terrain_surface.duplicate_surface()
	var proposed := _cone_tiles(candidate,vent,peak)
	var cells := PackedInt32Array()
	for p in proposed: cells.append(AgriculturalParcels.cell(p))
	if not _preflight_agriculture(ctx,cells,candidate): return false
	var fires_before := _fires.duplicate()
	var active_before := _active.duplicate(true)
	var losses_before := _losses.duplicate(true)
	var utilities_stale_before := _utilities_stale
	var changed := _cone_tiles(city,vent,peak)
	var rect := Rect2i(vent,Vector2i.ONE)
	for p in changed:
		rect=rect.expand(p)
		var id := city.building_at(p.x,p.y)
		if id == Buildings.NONE or city.is_water(p.x,p.y): continue
		_wreck(ctx,p.x,p.y,false,false)
		city.building.put(p.x,p.y,Buildings.NONE)
	var change := _repair_agriculture(ctx,PackedInt32Array())
	if not change.get("ok",false):
		city.terrain=before.terrain;city.altitude=before.altitude;city.terrain_surface=before.terrain_surface
		city.building=before.building;city.zone=before.zone;city.flags=before.flags
		city.underground = before.underground
		city.facilities=before.facilities;city.imported_power_links=before.imported_power_links
		_fires=fires_before;_active=active_before;_losses=losses_before
		_utilities_stale = utilities_stale_before
		return false
	var repaired := AgriculturalParcels.change_bounds(change,city.agricultural_parcels)
	if repaired.has_area(): rect=rect.merge(repaired)
	ctx.events.mark_dirty(rect)
	return true


static func _cone_tiles(city: City, vent: Vector2i, peak: int) -> Array[Vector2i]:
	if city.terrain_surface is TerrainSurface:
		return _raise_lattice_cone(city,city.terrain_surface as TerrainSurface,vent,peak)
	return Builder.set_ground_height(city,vent.x,vent.y,peak)


## Raise the vent on a city's ground lattice, the editable truth its 3D ground
## and saves follow: pin the vent's corners at `peak`, let the lattice pull
## its neighbours into a cone, drain water the ground rose through and
## re-project. Unlike TerrainEditor the eruption does not stop for buildings;
## the caller clears them. Returns the tiles whose terrain or height changed,
## in map order.
static func _raise_lattice_cone(city: City, lattice: TerrainSurface, vent: Vector2i, peak: int) -> Array[Vector2i]:
	var terrain := city.terrain.data.duplicate()
	var altitude := city.altitude.data.duplicate()
	var pins: Dictionary = {}
	for v in TerrainSurface.tile_vertices(vent.x, vent.y):
		lattice.set_vertex(v.x, v.y, peak)
		pins[v] = true
	var repair := lattice.normalize(Rect2i(vent, Vector2i.ONE), pins)
	# The ring around the vent shares its corners and changes shape with it.
	var rect := TerrainSurface.clamp_rect(Rect2i(vent - Vector2i.ONE, Vector2i(3, 3)))
	var ripple: Rect2i = repair["rect"]
	if ripple.size.x > 0:
		rect = TerrainSurface.clamp_rect(rect.merge(ripple))
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var w := lattice.water_level(x, y)
			if w != TerrainSurface.NO_WATER and w <= lattice.tile_base(x, y):
				lattice.clear_water(x, y)
	lattice.project(city, rect)
	var out: Array[Vector2i] = []
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var i := y * City.WIDTH + x
			if city.terrain.data[i] != terrain[i] or city.altitude.data[i] != altitude[i]:
				out.append(Vector2i(x, y))
	return out


# ── Daily progression of the running disaster ────────────────────────────

func _step_active(ctx: SimContext) -> void:
	match String(_active["kind"]):
		"tornado":
			_step_tornado(ctx)
		"monster":
			_step_monster(ctx)
		"hurricane":
			_step_hurricane(ctx)
		"plane_crash":
			_step_plane(ctx)
		"microwave":
			_step_beam(ctx)
		"volcano":
			_step_volcano(ctx)
	_active["remaining"] = int(_active["remaining"]) - 1


func _step_tornado(ctx: SimContext) -> void:
	var e := _entity("tornado")
	if e.is_empty():
		return
	var pos := Vector2i(int(e["x"]), int(e["y"]))
	_wreck_wind(ctx, pos)
	var heading := int(e["heading"])
	if ctx.rng.chance(1, 3):
		heading = posmod(heading + ctx.rng.below(3) - 1, 8)
	for i in DisasterParams.TORNADO_STEP:
		pos += DIRS_8[heading]
		if not ctx.city.in_bounds(pos.x, pos.y):
			_remove_entity("tornado")
			return
		_wreck_wind(ctx, pos)
	e["x"] = pos.x
	e["y"] = pos.y
	e["heading"] = heading
	e["frame"] = int(e["frame"]) + 1
	if ctx.rng.chance(1, DisasterParams.TORNADO_VANISH_ODDS):
		_remove_entity("tornado")


func _step_monster(ctx: SimContext) -> void:
	var e := _entity("monster")
	if e.is_empty():
		return
	var pos := Vector2i(int(e["x"]), int(e["y"]))
	var target := Vector2i(int(e["tx"]), int(e["ty"]))
	var heading := int(e["heading"])
	var leaving := bool(e.get("leaving", false))
	if not leaving and int(_active["remaining"]) <= 1:
		leaving = true
	if not leaving and not bool(e["arrived"]) and _chebyshev(pos, target) <= DisasterParams.MONSTER_HOVER_RADIUS:
		e["arrived"] = true
	if leaving:
		heading = _turn_toward(heading, _heading_toward(pos, _nearest_edge(pos)))
	elif bool(e["arrived"]):
		# Wander the streets in long, gently curving walks, turning back
		# toward the heart of the city when it strays too far.
		if _chebyshev(pos + DIRS_8[heading], target) > DisasterParams.MONSTER_WANDER_RADIUS:
			heading = _turn_toward(heading, _heading_toward(pos, target))
		elif ctx.rng.chance(1, DisasterParams.MONSTER_TURN_ODDS):
			heading = posmod(heading + (1 if ctx.rng.chance(1, 2) else -1), 8)
	else:
		heading = _turn_toward(heading, _heading_toward(pos, target))
		if ctx.rng.chance(1, DisasterParams.MONSTER_TURN_ODDS * 2):
			heading = posmod(heading + (1 if ctx.rng.chance(1, 2) else -1), 8)
	pos += DIRS_8[heading] * DisasterParams.MONSTER_STEP
	e["heading"] = heading
	e["frame"] = int(e["frame"]) + 1
	if leaving:
		e["leaving"] = true
		e["leave_days"] = int(e.get("leave_days", 0)) + 1
		if not ctx.city.in_bounds(pos.x, pos.y) or int(e["leave_days"]) > DisasterParams.MONSTER_LEAVE_DAYS:
			_remove_entity("monster")
			return
	pos = Vector2i(clampi(pos.x, 0, City.WIDTH - 1), clampi(pos.y, 0, City.HEIGHT - 1))
	e["x"] = pos.x
	e["y"] = pos.y
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var p := pos + Vector2i(dx, dy)
			if not ctx.city.in_bounds(p.x, p.y):
				continue
			var id := ctx.city.building_at(p.x, p.y)
			if id == Buildings.NONE or Buildings.is_rubble(id):
				continue
			if ctx.rng.chance(1, DisasterParams.MONSTER_WRECK_ODDS):
				_wreck_wind(ctx, p)
			elif ctx.rng.chance(1, DisasterParams.MONSTER_IGNITE_ODDS):
				_ignite(ctx, p.x, p.y)
	if bool(e["arrived"]) and not leaving and ctx.rng.chance(1, DisasterParams.MONSTER_LEAVE_ODDS):
		e["leaving"] = true


## Where Tsawhawbitts walks in: the map edge nearest its target, or a point
## on that line no farther than MONSTER_APPROACH_DISTANCE from it.
func _monster_entry(target: Vector2i) -> Vector2i:
	var edge := _nearest_edge(target)
	var d := edge - target
	var reach := DisasterParams.MONSTER_APPROACH_DISTANCE
	return target + Vector2i(clampi(d.x, -reach, reach), clampi(d.y, -reach, reach))


func _nearest_edge(p: Vector2i) -> Vector2i:
	var options: Array[Vector2i] = [Vector2i(p.x, 0), Vector2i(City.WIDTH - 1, p.y),
		Vector2i(p.x, City.HEIGHT - 1), Vector2i(0, p.y)]
	var best := options[0]
	for o in options:
		if _chebyshev(p, o) < _chebyshev(p, best):
			best = o
	return best


## One eighth-turn from `heading` toward `desired`, the shorter way round.
func _turn_toward(heading: int, desired: int) -> int:
	var diff := posmod(desired - heading, 8)
	if diff == 0:
		return heading
	return posmod(heading + (1 if diff <= 4 else -1), 8)


func _step_hurricane(ctx: SimContext) -> void:
	var remaining := int(_active["remaining"])
	if remaining <= 0:
		return
	var shore := _shoreline(ctx.city)
	var e := _entity("hurricane")
	if not e.is_empty():
		var from := Vector2i(int(e["x"]), int(e["y"]))
		var target := Vector2i(int(e.get("tx", from.x)), int(e.get("ty", from.y)))
		# The eye paces itself to reach the end of its track on the storm's
		# last day, and the storm blows itself out there.
		var last := remaining <= 1
		var gap := target - from
		var to := target if last else from + Vector2i(
			signi(gap.x) * ((2 * absi(gap.x) + remaining) / (2 * remaining)),
			signi(gap.y) * ((2 * absi(gap.y) + remaining) / (2 * remaining)))
		_hurricane_wind(ctx, from, to, int(e["frame"]) == 0, last)
		# The sea comes ashore only along the coast the eye passes today.
		var reach := DisasterParams.HURRICANE_SURGE_REACH * DisasterParams.HURRICANE_SURGE_REACH
		var near: Array[Vector2i] = []
		for p in shore:
			if _away_from_stretch(p, from, to) <= reach:
				near.append(p)
		shore = near
		if last:
			_remove_entity("hurricane")
		else:
			e["x"] = to.x
			e["y"] = to.y
			if to != from:
				e["heading"] = _heading_toward(from, to)
			e["frame"] = int(e["frame"]) + 1
	# A storm saved without an eye has no wind left, and its surge can come
	# ashore anywhere.
	for i in mini(DisasterParams.HURRICANE_FLOOD_SEEDS, shore.size()):
		var pick := ctx.rng.below(shore.size())
		_flood_tile(ctx, shore[pick])
		shore[pick] = shore.back()
		shore.pop_back()


## Where the eye comes onto the map and where it leaves: a straight course
## through `landfall`, heading inland from the nearest map edge and leaning to
## one side by a random amount. Near a corner a lean toward it would take the
## eye off the map after a few tiles, so a course shorter than
## HURRICANE_MIN_TRACK leans the other way instead, or not at all.
func _hurricane_track(ctx: SimContext, landfall: Vector2i) -> Array[Vector2i]:
	var gaps: Array[int] = [landfall.y, City.WIDTH - 1 - landfall.x, City.HEIGHT - 1 - landfall.y, landfall.x]
	var inland: Array[Vector2i] = [Vector2i(0, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, 0)]
	var side := 0
	for i in gaps.size():
		if gaps[i] < gaps[side]:
			side = i
	var lean := ctx.rng.range_int(-DisasterParams.HURRICANE_LEAN, DisasterParams.HURRICANE_LEAN)
	var track: Array[Vector2i] = []
	for sideways: int in [lean, -lean, 0]:
		var course := inland[side] * DisasterParams.HURRICANE_LEAN_RUN \
			+ Vector2i(absi(inland[side].y), absi(inland[side].x)) * sideways
		track = [_map_edge_along(landfall, -course), _map_edge_along(landfall, course)]
		if _chebyshev(track[0], track[1]) >= DisasterParams.HURRICANE_MIN_TRACK:
			break
	return track


## The last tile on the map traveling from `from` along `course`.
func _map_edge_along(from: Vector2i, course: Vector2i) -> Vector2i:
	var room_x := City.WIDTH - 1 - from.x if course.x > 0 else from.x
	var room_y := City.HEIGHT - 1 - from.y if course.y > 0 else from.y
	var run_x := absi(course.x)
	var run_y := absi(course.y)
	if run_y == 0 or (run_x != 0 and room_x * run_y <= room_y * run_x):
		return Vector2i(from.x + signi(course.x) * room_x, from.y + course.y * room_x / run_x)
	return Vector2i(from.x + course.x * room_y / run_y, from.y + signi(course.y) * room_y)


## Squared distance in tiles from `p` to the straight stretch `from`..`to`.
func _away_from_stretch(p: Vector2i, from: Vector2i, to: Vector2i) -> int:
	var along := to - from
	var off := p - from
	var length := along.x * along.x + along.y * along.y
	var ahead := off.x * along.x + off.y * along.y
	if length == 0 or ahead <= 0:
		return off.x * off.x + off.y * off.y
	if ahead >= length:
		return (p - to).length_squared()
	var side := off.x * along.y - off.y * along.x
	return side * side / length


## Wind damage for one day of the eye's travel from `from` to `to`. Whatever
## stands within reach of that stretch of the path is tried once, with the
## chance set by its distance from the path: the storm leaves a track that is
## worst down the middle. The ground ahead of `to` belongs to the next day,
## unless the storm ends here (`last`); the ground behind `from` belongs to
## the day before, unless the storm starts here (`first`).
func _hurricane_wind(ctx: SimContext, from: Vector2i, to: Vector2i, first: bool, last: bool) -> void:
	var city := ctx.city
	var buildings := city.building
	var odds := DisasterParams.HURRICANE_WRECK_PERCENT
	var reach := odds.size() - 1
	var along := to - from
	var length := along.x * along.x + along.y * along.y
	for y in range(maxi(0, mini(from.y, to.y) - reach), mini(City.HEIGHT, maxi(from.y, to.y) + reach + 1)):
		var row := y * City.WIDTH
		for x in range(maxi(0, mini(from.x, to.x) - reach), mini(City.WIDTH, maxi(from.x, to.x) + reach + 1)):
			var id := buildings.data[row + x]
			if id == Buildings.NONE or Buildings.is_rubble(id):
				continue
			var p := Vector2i(x, y)
			var off := p - from
			var ahead := off.x * along.x + off.y * along.y
			var away := 0
			if length == 0:
				# A day the eye stands still adds nothing between its two ends.
				if not (first or last):
					continue
				away = off.x * off.x + off.y * off.y
			elif ahead <= 0:
				if not first:
					continue
				away = off.x * off.x + off.y * off.y
			elif ahead > length:
				if not last:
					continue
				away = (p - to).length_squared()
			else:
				var side := off.x * along.y - off.y * along.x
				away = side * side / length
			var distance := int(sqrt(float(away)))
			if distance > reach:
				continue
			# Each building gets one try, regardless of footprint size.
			if Buildings.is_multi_tile(id) and city.anchor_of(x, y) != p:
				continue
			if ctx.rng.chance(odds[distance], 100):
				_wreck_wind(ctx, p)


func _step_plane(ctx: SimContext) -> void:
	var e := _entity("plane")
	if e.is_empty():
		return
	var pos := Vector2i(int(e["x"]), int(e["y"]))
	var target := Vector2i(int(e["tx"]), int(e["ty"]))
	e["frame"] = int(e["frame"]) + 1
	if _chebyshev(pos, target) > DisasterParams.PLANE_STEP:
		var diff := target - pos
		pos += Vector2i(clampi(diff.x, -DisasterParams.PLANE_STEP, DisasterParams.PLANE_STEP),
			clampi(diff.y, -DisasterParams.PLANE_STEP, DisasterParams.PLANE_STEP))
		e["x"] = pos.x
		e["y"] = pos.y
		e["heading"] = _heading_toward(pos, target)
		return
	for dy in range(-1, 3):
		for dx in range(-1, 3):
			var p := target + Vector2i(dx, dy)
			if dx >= 0 and dx <= 1 and dy >= 0 and dy <= 1:
				_wreck(ctx, p.x, p.y)
			else:
				_ignite(ctx, p.x, p.y)
	_remove_entity("plane")
	_active["remaining"] = 1


func _step_beam(ctx: SimContext) -> void:
	var e := _entity("beam")
	if e.is_empty():
		return
	var city := ctx.city
	var pos := Vector2i(int(e["x"]), int(e["y"]))
	var heading := posmod(int(e["heading"]) + ctx.rng.below(3) - 1, 8)
	for i in DisasterParams.BEAM_STEP:
		pos += DIRS_8[heading]
		if not city.in_bounds(pos.x, pos.y):
			_remove_entity("beam")
			return
		if not _ignite(ctx, pos.x, pos.y) and _is_built(city.building_at(pos.x, pos.y)):
			_wreck(ctx, pos.x, pos.y)
	e["x"] = pos.x
	e["y"] = pos.y
	e["heading"] = heading
	e["frame"] = int(e["frame"]) + 1


func _step_volcano(ctx: SimContext) -> void:
	var vent := Vector2i(int(_active["x"]), int(_active["y"]))
	var r := DisasterParams.VOLCANO_EMBER_RADIUS
	for i in DisasterParams.VOLCANO_FIRES_PER_DAY:
		var p := vent + Vector2i(ctx.rng.below(r * 2 + 1) - r, ctx.rng.below(r * 2 + 1) - r)
		_ignite(ctx, p.x, p.y)


func _finish_if_done(ctx: SimContext) -> void:
	if _active.is_empty():
		return
	var remaining := int(_active["remaining"])
	var going := remaining > 0
	match String(_active["kind"]):
		"flood", "major_flood":
			going = _flood_remaining > 0 or not _flooded.is_empty()
		"hurricane":
			going = remaining > 0 or _flood_remaining > 0 or not _flooded.is_empty()
		"riot", "mass_riots":
			going = remaining > 0 and not _riots.is_empty()
		"tornado":
			going = remaining > 0 and not _entity("tornado").is_empty()
		"monster":
			# Tsawhawbitts finishes once it has walked away, not when its days run out.
			going = not _entity("monster").is_empty()
		"plane_crash":
			going = remaining > 0 and not _entity("plane").is_empty()
		"microwave":
			going = remaining > 0 and not _entity("beam").is_empty()
		"meltdown", "chemical_spill":
			going = remaining > 0 or not _hot.is_empty()
	if going:
		return
	var args := {"kind": String(_active["kind"]), "x": int(_active["x"]), "y": int(_active["y"]),
		"wrecked": int(_active["wrecked"]), "burned": int(_active["burned"])}
	if _active.has("flooded"):
		args["flooded"] = int(_active["flooded"])
	ctx.events.report(&"disaster_ended", args, 2)
	_active = {}
	_entities.clear()
	for t in _riots.keys():
		var p: Vector2i = t
		ctx.events.mark_tile(p.x, p.y)
	_riots.clear()


# ── Fires ────────────────────────────────────────────────────────────────

func _step_fires(ctx: SimContext) -> void:
	if _fires.is_empty():
		return
	var defended := _work_fire_crews(ctx)
	var burning: Array = _fires.keys()
	for key_tile in burning:
		var t: Vector2i = key_tile
		if not _fires.has(t):
			continue
		var out_chance := DisasterParams.FIRE_SELF_EXTINGUISH \
			+ _fire_strength(ctx, t) / DisasterParams.FIRE_COVER_DIVISOR + _crew_odds(t, true)
		if ctx.rng.below(256) < out_chance:
			_fires.erase(t)
			ctx.events.mark_tile(t.x, t.y)
			continue
		var fuel := int(_fires[t]) - 1
		if fuel <= 0:
			_fires.erase(t)
			var wrecked := _wreck(ctx, t.x, t.y)
			if wrecked > 0:
				if not _active.is_empty():
					_active["burned"] = int(_active["burned"]) + 1
				if _fire_recap.has("wrecked"):
					_fire_recap["wrecked"] = int(_fire_recap["wrecked"]) + wrecked
			ctx.events.mark_tile(t.x, t.y)
			continue
		_fires[t] = fuel
		if fuel % DisasterParams.FIRE_SPREAD_INTERVAL != 0: continue
		for d in DIRS_4:
			var n := t + d
			if not ctx.city.in_bounds(n.x, n.y) or _fires.has(n) or defended.has(n) or ctx.city.is_water(n.x, n.y):
				continue
			var id := ctx.city.building_at(n.x, n.y)
			var odds := _spread_odds(id)
			if odds > 0 and ctx.rng.below(DisasterParams.SPREAD_DENOMINATOR) < odds:
				_ignite(ctx, n.x, n.y)


## Each crew takes one lot in dispatch order. Removing that lot's fires first
## lets the next crew pick a different target. Posts and treated lots hold
## against neighboring spread for this day's step.
func _work_fire_crews(ctx: SimContext) -> Dictionary[Vector2i, bool]:
	var defended: Dictionary[Vector2i, bool] = {}
	for crew: Dictionary in _crews:
		if String(crew["kind"]) != "fire": continue
		var post := Vector2i(int(crew["x"]), int(crew["y"]))
		defended[post] = true
		var target := _nearest_burning_lot(ctx.city, post)
		if target.x < 0: continue
		for tile: Vector2i in ctx.city.footprint_tiles(target.x, target.y):
			defended[tile] = true
			if _fires.erase(tile):
				ctx.events.mark_tile(tile.x, tile.y)
	return defended


func _nearest_burning_lot(city: City, post: Vector2i) -> Vector2i:
	var reach := DisasterParams.FIRE_CREW_REACH
	var target := Vector2i(-1, -1)
	var nearest := reach * 2 + 1
	var least_fuel := 0
	for dy: int in range(-reach, reach + 1):
		for dx: int in range(-reach, reach + 1):
			var cell := post + Vector2i(dx, dy)
			var distance := absi(dx) + absi(dy)
			if distance > nearest or not city.in_bounds(cell.x, cell.y): continue
			# A crew can reach a burning building from any side of its lot.
			var fuel := 0
			for tile: Vector2i in city.footprint_tiles(cell.x, cell.y):
				var left := int(_fires.get(tile, 0))
				if left > 0 and (fuel == 0 or left < fuel): fuel = left
			if fuel == 0: continue
			if distance < nearest or (distance == nearest and fuel < least_fuel):
				target = cell
				nearest = distance
				least_fuel = fuel
	return target


func _ignite(ctx: SimContext, x: int, y: int) -> bool:
	var city := ctx.city
	if not city.in_bounds(x, y):
		return false
	var t := Vector2i(x, y)
	if _fires.has(t) or city.is_water(x, y):
		return false
	var id := city.building_at(x, y)
	if _spread_odds(id) <= 0:
		return false
	_fires[t] = _fuel_days(id)
	ctx.events.mark_tile(x, y)
	if not _outbreak_reported:
		_outbreak_reported = true
		ctx.events.report(&"fire_reported", {"x": x, "y": y}, 2)
	return true


## Ignite up to `count` tiles in rings around `center`. Returns how many caught.
func _ignite_spiral(ctx: SimContext, center: Vector2i, count: int) -> int:
	var lit := 0
	for r in range(0, 13):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				if _ignite(ctx, center.x + dx, center.y + dy):
					lit += 1
					if lit >= count:
						return lit
	return lit


func _spread_odds(id: int) -> int:
	var cat := Buildings.category(id)
	var base: int = DisasterParams.SPREAD_ODDS_BY_CATEGORY.get(cat, 0)
	if base <= 0:
		return 0
	if cat == Buildings.Category.TREE:
		return base / 2 if id == Buildings.SMALL_PARK else base
	var width := Buildings.size(id).x
	return maxi(1, base - (width - 1) * DisasterParams.SPREAD_FOOTPRINT_PENALTY)


func _fuel_days(id: int) -> int:
	if Buildings.category(id) == Buildings.Category.TREE:
		return DisasterParams.FUEL_DAYS_TREES
	return DisasterParams.FUEL_DAYS_BY_FOOTPRINT[clampi(Buildings.size(id).x, 1, 4)]


func _fire_strength(ctx: SimContext, t: Vector2i) -> int:
	var services := ctx.system(&"services")
	if services != null and services.has_method("fire_strength_at"):
		return int(services.call("fire_strength_at", t.x, t.y))
	return ctx.city.fire_cover_at(t.x, t.y)


func _police_strength(ctx: SimContext, t: Vector2i) -> int:
	var services := ctx.system(&"services")
	if services != null and services.has_method("police_strength_at"):
		return int(services.call("police_strength_at", t.x, t.y))
	return ctx.city.police_at(t.x, t.y)


## Best police or military effect on a tile, out of 256.
func _crew_odds(t: Vector2i, for_fire: bool) -> int:
	var best := 0
	for c in _crews:
		if _chebyshev(Vector2i(int(c["x"]), int(c["y"])), t) > DisasterParams.CREW_RADIUS:
			continue
		match String(c["kind"]):
			"police":
				if not for_fire:
					best = maxi(best, DisasterParams.CREW_POLICE_ODDS)
			"military":
				best = maxi(best, DisasterParams.CREW_MILITARY_ODDS)
	return best


# ── Riots ────────────────────────────────────────────────────────────────

func _step_riots(ctx: SimContext) -> void:
	if _riots.is_empty():
		return
	var city := ctx.city
	var rioting: Array = _riots.keys()
	for key_tile in rioting:
		var t: Vector2i = key_tile
		if not _riots.has(t):
			continue
		var heading := int(_riots[t])
		var disperse := 0
		if _police_strength(ctx, t) >= DisasterParams.RIOT_POLICE_SUPPRESS:
			disperse = DisasterParams.RIOT_DISPERSE_ODDS
		disperse = maxi(disperse, _crew_odds(t, false))
		if disperse > 0 and ctx.rng.below(256) < disperse:
			_riots.erase(t)
			ctx.events.mark_tile(t.x, t.y)
			continue
		if ctx.rng.chance(1, DisasterParams.RIOT_FADE_ODDS):
			_riots.erase(t)
			ctx.events.mark_tile(t.x, t.y)
			continue
		if ctx.rng.chance(1, DisasterParams.RIOT_WRECK_ODDS):
			var victim := t + DIRS_4[ctx.rng.below(4)]
			if city.in_bounds(victim.x, victim.y) and Buildings.is_zone_building(city.building_at(victim.x, victim.y)):
				_wreck(ctx, victim.x, victim.y)
				continue
		if ctx.rng.chance(1, DisasterParams.RIOT_IGNITE_ODDS):
			var victim := t + DIRS_4[ctx.rng.below(4)]
			if _ignite(ctx, victim.x, victim.y):
				continue
		var options: Array[Vector2i] = []
		for d in DIRS_4:
			var n := t + d
			if city.in_bounds(n.x, n.y) and _walkable(city, n) and not _riots.has(n):
				options.append(n)
		if options.is_empty():
			continue
		var next := t + DIRS_4[heading]
		if not options.has(next):
			next = options[ctx.rng.below(options.size())]
		if not ctx.rng.chance(1, DisasterParams.RIOT_SPLIT_ODDS):
			_riots.erase(t)
		_riots[next] = heading
		ctx.events.mark_tile(t.x, t.y)
		ctx.events.mark_tile(next.x, next.y)


func _walkable(city: City, t: Vector2i) -> bool:
	var id := city.building_at(t.x, t.y)
	return (Buildings.is_road_like(id) or Buildings.is_rubble(id)) and not city.is_water(t.x, t.y)


# ── Contamination ────────────────────────────────────────────────────────

func _step_hot(ctx: SimContext) -> void:
	if _hot.is_empty():
		return
	var hot: Array = _hot.keys()
	for key_tile in hot:
		var t: Vector2i = key_tile
		if not _hot.has(t):
			continue
		var days := int(_hot[t])
		if ctx.rng.chance(1, 2):
			var target := _lowest_neighbor(ctx, t)
			if target.x >= 0:
				_contaminate(ctx, target, days - 1)
		days -= 1
		if days <= 0:
			_hot.erase(t)
		else:
			_hot[t] = days


## Lowest cardinal land neighbor that is not yet contaminated, or (-1,-1).
func _lowest_neighbor(ctx: SimContext, t: Vector2i) -> Vector2i:
	var city := ctx.city
	var best := Vector2i(-1, -1)
	var best_h := 1 << 8
	var start := ctx.rng.below(4)
	for i in 4:
		var n := t + DIRS_4[(start + i) % 4]
		if not city.in_bounds(n.x, n.y) or city.is_water(n.x, n.y):
			continue
		if city.building_at(n.x, n.y) == Buildings.CONTAMINATION:
			continue
		var h := city.ground_height(n.x, n.y)
		if h < best_h:
			best_h = h
			best = n
	return best


## Turn a tile into contaminated ground, wrecking whatever stood there.
func _contaminate(ctx: SimContext, t: Vector2i, hot_days: int) -> void:
	var city := ctx.city
	if not city.in_bounds(t.x, t.y) or city.is_water(t.x, t.y):
		return
	var id := city.building_at(t.x, t.y)
	if id != Buildings.NONE and not Buildings.is_rubble(id):
		if _wreck(ctx, t.x, t.y, false) == 0: return
	city.building.put(t.x, t.y, Buildings.CONTAMINATION)
	var services := city.flags.atv(t) & SERVICE_BITS
	if services != 0:
		# Zoned land that carried power is a link in the network too.
		_utilities_stale = true
		_outage.note_lost(AgriculturalParcels.cell(t), services)
	city.set_flag(t.x, t.y, SERVICE_BITS, false)
	_fires.erase(t)
	if hot_days > 0:
		_hot[t] = maxi(int(_hot.get(t, 0)), hot_days)
	ctx.events.mark_tile(t.x, t.y)


# ── Floods ───────────────────────────────────────────────────────────────

func _step_flood(ctx: SimContext) -> void:
	if _flooded.is_empty() and _flood_remaining <= 0:
		return
	var city := ctx.city
	var wet: Array = _flooded.keys()
	if _flood_remaining > DisasterParams.FLOOD_RECEDE_DAYS:
		for key_tile in wet:
			var t: Vector2i = key_tile
			if ctx.rng.chance(1, DisasterParams.FLOOD_SPREAD_ODDS):
				var edge := ctx.rng.below(4)
				var n := t + DIRS_4[edge]
				var level := city.ground_height(t.x, t.y)
				if city.in_bounds(n.x, n.y) and not city.is_water(n.x, n.y) \
						and _flood_edge_height(city, t, edge) <= level \
						and _flood_edge_height(city, n, (edge + 2) % 4) <= level:
					_flood_tile(ctx, n)
			var id := city.building_at(t.x, t.y)
			if Buildings.is_developed(id) and ctx.rng.chance(1, DisasterParams.FLOOD_WRECK_ODDS):
				_wreck(ctx, t.x, t.y)
	elif _flood_remaining > 0:
		for key_tile in wet:
			var t: Vector2i = key_tile
			if ctx.rng.chance(1, DisasterParams.FLOOD_DRAIN_ODDS):
				_drain_tile(ctx, t)
	else:
		for key_tile in wet:
			var t: Vector2i = key_tile
			_drain_tile(ctx, t)
	_flood_remaining = maxi(0, _flood_remaining - 1)


func _flood_tile(ctx: SimContext, t: Vector2i) -> void:
	if _flooded.has(t):
		return
	# Farm parcels must stand on dry ground. Cut a flooded cell from its parcel
	# in the same step, so the city never holds (or tries to save) a parcel
	# with a member under water. A cell that cannot be cut stays dry.
	var cells := PackedInt32Array([AgriculturalParcels.cell(t)])
	var owned := ctx.city.agricultural_parcels.id_at(t) != 0
	if owned and not _preflight_agriculture(ctx, cells):
		return
	_flooded[t] = 1
	ctx.city.flood_overlay[t] = 1
	if owned and not _repair_agriculture(ctx, cells).get("ok", false):
		_flooded.erase(t)
		ctx.city.flood_overlay.erase(t)
		return
	_fires.erase(t)
	_flood_total += 1
	if _active.has("flooded"):
		_active["flooded"] = int(_active["flooded"]) + 1
	ctx.events.mark_tile(t.x, t.y)


func _drain_tile(ctx: SimContext, t: Vector2i) -> void:
	_flooded.erase(t)
	ctx.city.flood_overlay.erase(t)
	ctx.events.mark_tile(t.x, t.y)


# ── Damage ───────────────────────────────────────────────────────────────

## Clear the footprint under (x, y) and leave rubble on its dry tiles.
## Returns the number of tiles cleared.
func _wreck(ctx: SimContext, x: int, y: int, rubble: bool = true, reconcile: bool = true) -> int:
	var city := ctx.city
	if not city.in_bounds(x, y): return 0
	var id := city.building_at(x, y)
	if id == Buildings.NONE or Buildings.is_rubble(id): return 0
	var parcel := city.agricultural_parcels.record(city.agricultural_parcels.id_at(Vector2i(x,y)))
	var owned := not parcel.is_empty()
	var cells := PackedInt32Array([y*City.WIDTH+x])
	if owned and parcel.mode == &"legacy": cells = parcel.members
	if reconcile and not _preflight_agriculture(ctx,cells): return 0
	# A wrecked portal takes its tunnel with it: the bore closes and the far
	# mouth falls in, as when the tunnel is demolished.
	var far_portal := city.close_tunnel(city.tunnel_cells(x, y))
	# Only owned damage needs rollback: ordinary structures retain their old
	# path. The store itself publishes nothing when validation fails.
	var old_building := city.building.data.duplicate() if owned and reconcile else PackedInt32Array()
	var old_flags := city.flags.data.duplicate() if owned and reconcile else PackedByteArray()
	var old_zone := city.zone.data.duplicate() if owned and reconcile else PackedByteArray()
	var random_state := ctx.rng.state()
	var rect := AgriculturalParcels.bounds(cells)
	if not owned:
		var tiles := city.footprint_tiles(x, y)
		rect = city.clear_building_tiles(city.anchor_of(x, y), tiles)
		if tiles.size() > 1:
			cells.clear()
			for tile in tiles:
				cells.append(AgriculturalParcels.cell(tile))
			# Preserve the existing row-major order of rubble variations.
			cells.sort()
	if id == Buildings.SUBWAY_STATION and city.underground.at(x, y) == Underground.STATION_LINK:
		city.underground.put(x, y, Underground.NONE)
	var n := cells.size()
	var damaged_utilities := false
	var services := PackedInt32Array()
	for index in cells:
		var tile := AgriculturalParcels.tile(index)
		services.append(city.flags.atv(tile) & SERVICE_BITS)
		if services[services.size() - 1] != 0: damaged_utilities = true
		city.set_flag(tile.x, tile.y, SERVICE_BITS, false)
		if owned:
			city.building.put(tile.x, tile.y, Buildings.NONE)
			var kind := city.zone_kind_at(tile.x, tile.y)
			city.zone.put(tile.x, tile.y, Zones.make(kind, Zones.ALL_CORNERS if kind != Zones.NONE else 0))
		if rubble and not city.is_water(tile.x, tile.y):
			city.building.put(tile.x, tile.y, Buildings.RUBBLE_1 + ctx.rng.below(4))
	if owned and reconcile:
		var change := _repair_agriculture(ctx,cells)
		if not change.get("ok",false):
			city.building.data=old_building;city.flags.data=old_flags;city.zone.data=old_zone
			ctx.rng.set_state(random_state)
			return 0
		var dirty := AgriculturalParcels.change_bounds(change,city.agricultural_parcels)
		if dirty.has_area(): rect=rect.merge(dirty)
	# No disaster state or events publish until ownership repair succeeds.
	if damaged_utilities: _utilities_stale = true
	_note_loss(id, cells)
	for i in cells.size():
		_outage.note_lost(cells[i], services[i])
	for index in cells:
		_fires.erase(AgriculturalParcels.tile(index))
	if reconcile: ctx.events.mark_dirty(rect)
	if not _active.is_empty(): _active["wrecked"] = int(_active["wrecked"])+n
	if far_portal.x >= 0: n += _wreck(ctx, far_portal.x, far_portal.y, rubble, reconcile)
	return n


## Add one destroyed structure to the damage report: count it under what it
## was, and add its tiles to the damaged site they belong to.
func _note_loss(id: int, cells: PackedInt32Array) -> void:
	if not bool(_losses.get("open", false)):
		_open_losses(String(_active.get("kind", "fire")))
	var count := "buildings"
	var amount := 1
	if Buildings.category(id) == Buildings.Category.TREE:
		count = "trees"
		amount = cells.size()
	elif Buildings.category(id) == Buildings.Category.POWER_LINE:
		count = "lines"
		amount = cells.size()
	elif Buildings.is_road_like(id):
		count = "roads"
		amount = cells.size()
	elif Buildings.is_rail_like(id):
		count = "rail"
		amount = cells.size()
	elif Buildings.is_agricultural(id):
		count = "farms"
		amount = cells.size()
	_losses[count] = int(_losses[count]) + amount
	var sites: Array = _losses["sites"]
	for index in cells:
		var tile := AgriculturalParcels.tile(index)
		var site: Array = []
		for known: Array in sites:
			if _chebyshev(Vector2i(int(known[0]), int(known[1])), tile) <= DAMAGE_SITE_REACH:
				site = known
				break
		if site.is_empty():
			sites.append([tile.x, tile.y, 1, tile.x, tile.y])
			continue
		site[2] = int(site[2]) + 1
		site[3] = int(site[3]) + tile.x
		site[4] = int(site[4]) + tile.y


## Start the report of a new emergency. Places of the last report that the
## player was not shown stay on the list as earlier damage; those within reach
## of one another become one place, so the list stays as short as a single
## report's however many emergencies pass unseen. A last report that was never
## announced, and none of it shown, is carried on with instead, so its losses
## are told with the new ones.
func _open_losses(kind: String) -> void:
	if not _losses.is_empty() and not bool(_losses["told"]) and int(_losses["next"]) == 0:
		_losses["open"] = true
		_losses["kind"] = kind
		_losses.erase("breaks")
		_outage.begin(_city, true)
		return
	_outage.begin(_city, false)
	var earlier: Array = []
	for site: Array in _unseen_sites():
		var place: Array = []
		for known: Array in earlier:
			if _chebyshev(Vector2i(int(known[0]), int(known[1])), Vector2i(int(site[0]), int(site[1]))) <= DAMAGE_SITE_REACH:
				place = known
				break
		if place.is_empty():
			earlier.append(site.duplicate())
			continue
		for part in range(2, 5):
			place[part] = int(place[part]) + int(site[part])
	_losses = {"kind": kind, "open": true, "told": false, "next": 0, "sites": [], "earlier": earlier}
	for count: String in DAMAGE_COUNTS:
		_losses[count] = 0


## The places of the report that have not been shown, in the order they are
## stepped through: this emergency's, then the earlier ones.
func _unseen_sites() -> Array:
	if _losses.is_empty():
		return []
	var listed: Array = (_losses["sites"] as Array) + (_losses["earlier"] as Array)
	return listed.slice(int(_losses["next"]))


## Recompute who is served after tiles were destroyed, from the month's
## established supply: no weather, no random draw, towers left as they are.
func _refresh_utilities(ctx: SimContext) -> void:
	var refresh := _refresh_utilities_paced
	refresh.call(ctx, null)


func _refresh_utilities_paced(ctx: SimContext, budget: FrameBudget) -> void:
	if not _utilities_stale: return
	_utilities_stale = false
	var everywhere := Rect2i(0, 0, City.WIDTH, City.HEIGHT)
	for system_key: StringName in [&"power", &"water"]:
		var utility := ctx.system(system_key)
		if budget != null and utility is PowerSystem:
			await (utility as PowerSystem).networks_changed_paced(ctx, everywhere, budget)
		elif budget != null and utility is WaterSystem:
			await (utility as WaterSystem).networks_changed_paced(ctx, everywhere, budget)
		elif utility != null:
			utility.networks_changed(ctx, everywhere)



func _preflight_agriculture(ctx: SimContext, cells: PackedInt32Array, candidate: City = null) -> bool:
	var city := candidate if candidate != null else ctx.city
	var owned := false
	for i in cells:
		if city.agricultural_parcels.id_at(AgriculturalParcels.tile(i)) != 0: owned=true;break
	if not owned: return true
	var ag := ctx.system(&"agriculture") as AgricultureSystem
	if ag != null and ag.migration_error() != OK: return false
	return city.agricultural_parcels.preflight_removal(city,cells).get("ok",false)


func _repair_agriculture(ctx: SimContext, cells: PackedInt32Array) -> Dictionary:
	var ag := ctx.system(&"agriculture") as AgricultureSystem
	return ag.repair_parcels(cells) if ag != null else ctx.city.agricultural_parcels.repair_changed_cells(ctx.city,cells)


## Wind damage: trees are blown away, everything else becomes rubble.
func _wreck_wind(ctx: SimContext, p: Vector2i) -> void:
	var id := ctx.city.building_at(p.x, p.y)
	if id == Buildings.NONE or Buildings.is_rubble(id):
		return
	_wreck(ctx, p.x, p.y, Buildings.category(id) != Buildings.Category.TREE)


## Anything constructed: networks and buildings, not ground cover or rubble.
func _is_built(id: int) -> bool:
	return id > Buildings.SMALL_PARK


# ── Advisor ──────────────────────────────────────────────────────────────

func _compute_advice(ctx: SimContext) -> Array[StringName]:
	var out: Array[StringName] = []
	var stats := ctx.stats
	var city := ctx.city
	var pop := stats.population
	var anchors := PackedInt32Array()
	anchors.resize(Buildings.COUNT)
	var industrial_tiles := 0
	var commercial_tiles := 0
	var has_water := false
	var buildings := city.building.data
	var zones := city.zone.data
	var terrain := city.terrain.data
	var multi := UtilityParams.multi_tile_table()
	var categories := ScanTables.categories()
	for i: int in buildings.size():
		var id := buildings[i]
		if id != Buildings.NONE and (not multi[id] or (zones[i] & Zones.CORNER_NW)):
			anchors[id] += 1
		var cat := categories[id]
		if cat == Buildings.Category.INDUSTRIAL:
			industrial_tiles += 1
		elif cat == Buildings.Category.COMMERCIAL:
			commercial_tiles += 1
		if not has_water and (Terrain.is_water(terrain[i]) or city.flood_overlay.has(Vector2i(i % City.WIDTH, i / City.WIDTH))):
			has_water = true
	if _usage_high(stats.power_demand, stats.power_capacity) or stats.unpowered_buildings > 0:
		out.append(&"needs_power")
	var transit := anchors[Buildings.BUS_DEPOT] + anchors[Buildings.RAIL_STATION] + anchors[Buildings.SUBWAY_STATION]
	if transit < pop / DisasterParams.TRANSIT_PER_RESIDENT:
		out.append(&"needs_transit")
	if pop < DisasterParams.ADVICE_POPULATION_1:
		return out
	if anchors[Buildings.POLICE_STATION] + anchors[Buildings.PRISON] <= pop / DisasterParams.POLICE_PER_RESIDENT:
		out.append(&"needs_police")
	if anchors[Buildings.FIRE_STATION] <= pop / DisasterParams.FIRE_PER_RESIDENT:
		out.append(&"needs_fire_protection")
	if _usage_high(stats.water_demand, stats.water_capacity) or stats.unwatered_buildings > 0:
		out.append(&"needs_water")
	if pop < DisasterParams.ADVICE_POPULATION_2:
		return out
	if anchors[Buildings.HOSPITAL] <= pop / DisasterParams.HOSPITAL_PER_RESIDENT:
		out.append(&"needs_hospital")
	if anchors[Buildings.SCHOOL] <= pop / DisasterParams.SCHOOL_PER_RESIDENT:
		out.append(&"needs_school")
	if pop < DisasterParams.ADVICE_POPULATION_3:
		return out
	if industrial_tiles >= DisasterParams.SEAPORT_INDUSTRY_TILES and anchors[Buildings.CRANE] == 0:
		if has_water:
			out.append(&"needs_seaport")
		elif _neighbor_links(ctx) == 0:
			# A dry map's industry trades by road or rail with the neighbors.
			out.append(&"needs_industry_connections")
	if commercial_tiles >= DisasterParams.AIRPORT_COMMERCE_TILES \
			and anchors[Buildings.RUNWAY] + anchors[Buildings.RUNWAY_CROSS] == 0:
		out.append(&"needs_airport")
	# The same venues that raise the residential cap (ZoneParams.RECREATION_KEYS).
	var recreation := 0
	for k in ZoneParams.RECREATION_KEYS:
		recreation += anchors[Buildings.id_of(k)]
	if recreation < pop / DisasterParams.RECREATION_PER_RESIDENT:
		out.append(&"needs_recreation")
	return out


## Road and rail links to the neighbors, from the neighbor system.
func _neighbor_links(ctx: SimContext) -> int:
	var neighbors := ctx.system(&"neighbors")
	if neighbors != null and neighbors.has_method("link_count"):
		return int(neighbors.call("link_count"))
	return 0


func _usage_high(demand: int, capacity: int) -> bool:
	if demand <= 0:
		return false
	if capacity <= 0:
		return true
	return demand * 100 / capacity > DisasterParams.USAGE_WARNING_PERCENT


# ── Helpers ──────────────────────────────────────────────────────────────

func _sync_stats(ctx: SimContext) -> void:
	ctx.stats.active_fires = _fires.size()
	if _fires.is_empty():
		_outbreak_reported = false
		if not _fire_recap.is_empty():
			ctx.events.report(&"disaster_ended", _fire_recap, 2)
			_fire_recap = {}
	if not _active.is_empty():
		ctx.stats.active_disaster = StringName(String(_active["kind"]))
	elif not _fires.is_empty():
		ctx.stats.active_disaster = &"fire"
	else:
		ctx.stats.active_disaster = &""
	if _city != null:
		_outage.prune(_city)
	# The damage report is complete once nothing is burning, rioting or running.
	# One with no losses has nothing to announce: it is dropped, or kept
	# unannounced for the earlier places still to be shown.
	if bool(_losses.get("open", false)) and not is_emergency():
		_losses["open"] = false
		_close_outage()
		if (_losses["sites"] as Array).is_empty():
			if (_losses["earlier"] as Array).is_empty():
				_losses = {}
			else:
				_losses["told"] = true


## Record what the finished emergency cut off, and put the places where a
## network was broken first in the list.
func _close_outage() -> void:
	var counts := _outage.finish(_city)
	for i in OUTAGE_COUNTS.size():
		if counts[i] > 0:
			_losses[OUTAGE_COUNTS[i]] = counts[i]
		else:
			_losses.erase(OUTAGE_COUNTS[i])
	var sites: Array = _losses["sites"]
	var breaks: Array = []
	var first: Array = []
	for found: Array in _outage.breaks(_city):
		for site: Array in sites:
			if _chebyshev(Vector2i(int(site[0]), int(site[1])), Vector2i(int(found[0]), int(found[1]))) > DAMAGE_SITE_REACH:
				continue
			if not first.has(site):
				first.append(site)
				breaks.append([site[0], site[1], found[0], found[1], found[2]])
			break
	if breaks.is_empty():
		return
	for site: Array in sites:
		if not first.has(site):
			first.append(site)
	_losses["sites"] = first
	_losses["breaks"] = breaks


func _is_fire_only(kind: StringName) -> bool:
	return DisasterParams.FIRE_ONLY_KINDS.has(kind)


func _entity(kind: String) -> Dictionary:
	for e in _entities:
		if String(e["kind"]) == kind:
			return e
	return {}


func _remove_entity(kind: String) -> void:
	for i in range(_entities.size() - 1, -1, -1):
		if String(_entities[i]["kind"]) == kind:
			_entities.remove_at(i)


func _chebyshev(a: Vector2i, b: Vector2i) -> int:
	return maxi(absi(a.x - b.x), absi(a.y - b.y))


func _heading_toward(from: Vector2i, to: Vector2i) -> int:
	var d := to - from
	var step := Vector2i(signi(d.x), signi(d.y))
	for i in DIRS_8.size():
		if DIRS_8[i] == step:
			return i
	return 0


func _touches_water(terrain: PackedByteArray, x: int, y: int) -> bool:
	var i := y * City.WIDTH + x
	return (y > 0 and Terrain.is_water(terrain[i - City.WIDTH])) \
		or (x < City.WIDTH - 1 and Terrain.is_water(terrain[i + 1])) \
		or (y < City.HEIGHT - 1 and Terrain.is_water(terrain[i + City.WIDTH])) \
		or (x > 0 and Terrain.is_water(terrain[i - 1]))


## Lowest point on a tile edge in N/E/S/W order. A tile's stored base can be
## lower than both corners on the edge, such as where two slopes meet at a ridge.
func _flood_edge_height(city: City, tile: Vector2i, edge: int) -> int:
	if city.terrain_surface is TerrainSurface:
		const CORNERS := [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.ONE, Vector2i.DOWN]
		var surface: TerrainSurface = city.terrain_surface
		var a: Vector2i = tile + CORNERS[edge]
		var b: Vector2i = tile + CORNERS[(edge + 1) % 4]
		return mini(surface.vertex(a.x, a.y), surface.vertex(b.x, b.y))
	const EDGE_MASKS := [9, 3, 6, 12] # NE=1, SE=2, SW=4, NW=8.
	var raised := Terrain.raised_corners(Terrain.slope(city.terrain.atv(tile)))
	var mask: int = EDGE_MASKS[edge]
	return city.ground_height(tile.x, tile.y) + int((raised & mask) == mask)


func _can_flood_from_shore(city: City, tile: Vector2i) -> bool:
	for edge in DIRS_4.size():
		var water := tile + DIRS_4[edge]
		if not city.in_bounds(water.x, water.y) or not Terrain.is_water(city.terrain.atv(water)):
			continue
		# Legacy wet tiles can carry a water word at or below their ground.
		var level := maxi(city.water_height(water.x, water.y), city.ground_height(water.x, water.y))
		if _flood_edge_height(city, tile, edge) <= level:
			return true
	return false


## Dry tiles touching permanent water. Only the low banks can seed floods.
func _shoreline(city: City, require_low_bank: bool = true) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var terrain := city.terrain.data
	for y in City.HEIGHT:
		var row := y * City.WIDTH
		for x in City.WIDTH:
			if Terrain.is_water(terrain[row + x]) or not _touches_water(terrain, x, y):
				continue
			var p := Vector2i(x, y)
			if not city.flood_overlay.has(p) and (not require_low_bank or _can_flood_from_shore(city, p)):
				out.append(p)
	return out


func _nearest_of(tiles: Array[Vector2i], to: Vector2i) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_d := 1 << 20
	for t in tiles:
		var d := _chebyshev(t, to)
		if d < best_d:
			best_d = d
			best = t
	return best


## First tile in growing square rings around `center` that satisfies `test`.
func _spiral_find(city: City, center: Vector2i, max_radius: int, test: Callable) -> Vector2i:
	for r in range(0, max_radius + 1):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if maxi(absi(dx), absi(dy)) != r:
					continue
				var p := center + Vector2i(dx, dy)
				if city.in_bounds(p.x, p.y) and test.call(p):
					return p
	return Vector2i(-1, -1)


## A random tile satisfying `test`: sampled first, then a full scan.
func _random_tile_where(ctx: SimContext, test: Callable) -> Vector2i:
	for i in 48:
		var p := Vector2i(ctx.rng.below(City.WIDTH), ctx.rng.below(City.HEIGHT))
		if test.call(p):
			return p
	var all: Array[Vector2i] = []
	for y in City.HEIGHT:
		for x in City.WIDTH:
			var p := Vector2i(x, y)
			if test.call(p):
				all.append(p)
	if all.is_empty():
		return Vector2i(-1, -1)
	return all[ctx.rng.below(all.size())]


## A random developed tile, or any tile when nothing is built.
func _random_developed_tile(ctx: SimContext) -> Vector2i:
	var city := ctx.city
	var found := _random_tile_where(ctx, func(p: Vector2i) -> bool:
		return Buildings.is_developed(city.building_at(p.x, p.y)))
	if found.x >= 0:
		return found
	return Vector2i(ctx.rng.below(City.WIDTH), ctx.rng.below(City.HEIGHT))


## Average position of developed tiles, or the map centre.
func _developed_centroid(city: City) -> Vector2i:
	var sx := 0
	var sy := 0
	var n := 0
	for y in City.HEIGHT:
		for x in City.WIDTH:
			if Buildings.is_developed(city.building_at(x, y)):
				sx += x
				sy += y
				n += 1
	if n == 0:
		return Vector2i(City.WIDTH / 2, City.HEIGHT / 2)
	return Vector2i(sx / n, sy / n)


func _edge_point(ctx: SimContext) -> Vector2i:
	match ctx.rng.below(4):
		0: return Vector2i(ctx.rng.below(City.WIDTH), 0)
		1: return Vector2i(City.WIDTH - 1, ctx.rng.below(City.HEIGHT))
		2: return Vector2i(ctx.rng.below(City.WIDTH), City.HEIGHT - 1)
	return Vector2i(0, ctx.rng.below(City.HEIGHT))


func _count_anchors(city: City, id: int) -> int:
	var n := 0
	for y in City.HEIGHT:
		for x in City.WIDTH:
			if city.building_at(x, y) != id:
				continue
			if Buildings.is_multi_tile(id) and not (Zones.corners(city.zone.at(x, y)) & Zones.CORNER_NW):
				continue
			n += 1
	return n


func _has_category(city: City, cat: int) -> bool:
	for y in City.HEIGHT:
		for x in City.WIDTH:
			if Buildings.category(city.building_at(x, y)) == cat:
				return true
	return false
