# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The simulation driver.
##
## Owns the city, the stats, the clock and the systems, advances time and turns
## queued events into signals. The UI talks to this node and nothing below it.
class_name Simulation
extends Node

signal day_advanced(year: int, month: int, day: int)
signal month_ended(year: int, month: int)
signal year_ended(year: int)
signal funds_changed(funds: int)
signal population_changed(population: int)
signal tourists_changed(tourists: int)
signal budget_review_due(year: int)
signal news_published(story: Dictionary)
signal notice_raised(kind: StringName, payload: Dictionary)
signal disaster_started(kind: StringName, center: Vector2i)
signal disaster_ended(kind: StringName)
signal earthquake_shake_changed(severity: int, elapsed: float)
signal map_changed(rect: Rect2i)
signal speed_changed(speed: int)
## Interactive processing admitted one or more days this frame. Listeners may
## defer per-day presentation work to it while `batching` is true.
signal days_batch_finished

## Which systems run their monthly job on which day of the month. A key listed
## more than once gets a later phase number each time.
const SCHEDULE := {
	1: [&"power"],
	3: [&"water"],
	5: [&"zones", &"agriculture"],
	6: [&"zones", &"agriculture"],
	8: [&"transport"],
	10: [&"environment"],
	12: [&"services"],
	14: [&"population"],
	16: [&"economy"],
	17: [&"tourism"],
	18: [&"budget", &"ordinances", &"wear"],
	20: [&"disasters"],
	22: [&"statistics", &"casino", &"newspaper"],
	24: [&"neighbors"],
	25: [&"rewards", &"ports"],
}

## Registration order also decides the daily() call order.
const SYSTEM_SCRIPTS := [
	"res://scripts/sim/power_system.gd",
	"res://scripts/sim/water_system.gd",
	"res://scripts/sim/tourism_system.gd",
	"res://scripts/sim/agriculture_system.gd",
	"res://scripts/sim/zone_system.gd",
	"res://scripts/sim/transport_system.gd",
	"res://scripts/sim/environment_system.gd",
	"res://scripts/sim/services_system.gd",
	"res://scripts/sim/population_system.gd",
	"res://scripts/sim/economy_system.gd",
	"res://scripts/sim/budget_system.gd",
	"res://scripts/sim/ordinance_system.gd",
	"res://scripts/sim/wear_system.gd",
	"res://scripts/sim/disaster_system.gd",
	"res://scripts/sim/statistics_system.gd",
	"res://scripts/sim/newspaper_system.gd",
	"res://scripts/sim/neighbor_system.gd",
	"res://scripts/sim/reward_system.gd",
	"res://scripts/sim/casino_system.gd",
	"res://scripts/sim/port_system.gd",
]

var city: City
var stats := CityStats.new()
var rng := SimRng.new()
var clock := GameClock.new()
var events := CityEvents.new()
var systems: Array[SimSystem] = []
var speed: int = GameClock.Speed.PAUSED:
	set(value):
		if value != speed:
			speed = value
			clock.speed = value
			speed_changed.emit(speed)

const FrameBudget := preload("res://scripts/view/loading_frame_budget.gd")
## Admission between ordinary days and work slices within a tornado day.
const INTERACTIVE_BUDGET_USEC := 4000
const MAX_DAYS_PER_FRAME := 8

var budget_review_pending := false
## Called as (op, args, result) after each casino_* call below, when valid:
## op is &"begin_visit", &"end_visit", &"commit", &"settle" or &"refund", args
## the call's arguments and result what it returned (null for none). A VR
## headset uses it to forward its casino play to the Build device.
var casino_observer: Callable
## True from interactive admission through publication; direct calls are never batched.
var batching := false
var _day_budget: FrameBudget
var _system_index: Dictionary = {}
var _ctx := SimContext.new()
var _accumulator := 0.0
var _ready_to_run := false
var _last_population := -1
var _last_tourists := -1
var _last_funds := -1


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		# Systems hold the context and the context holds the systems. Break the
		# cycle when this Node is freed so a replaced city can be released.
		_ctx.systems.clear()


func _process(delta: float) -> void:
	if not _ready_to_run or not is_finite(delta) or delta < 0.0 or is_mayor_dismissed():
		return
	if speed == GameClock.Speed.PAUSED or budget_review_pending:
		return
	var frame_seconds := minf(delta, 0.25)
	if day_in_progress():
		_accumulator = minf(_accumulator + frame_seconds, GameClock.seconds_per_day(speed, true))
		return
	var disasters := get_system(&"disasters") as DisasterSystem
	if disasters != null and disasters.is_earthquake_shaking():
		var shake_seconds := frame_seconds * GameClock.SECONDS_PER_DAY[GameClock.Speed.SLOW] / GameClock.seconds_per_day(speed, true)
		var changed := disasters.advance_earthquake(_ctx, shake_seconds)
		earthquake_shake_changed.emit(disasters.earthquake_severity(), disasters.earthquake_elapsed())
		if changed:
			_publish_disaster_changes()
		return
	# During an emergency, old frame debt must not run through the response window.
	var emergency := _is_emergency()
	if emergency:
		_accumulator = minf(_accumulator, GameClock.seconds_per_day(speed, true)) + frame_seconds
	elif speed != GameClock.Speed.FASTEST:
		_accumulator += frame_seconds
	var started := Time.get_ticks_usec()
	var guard := 0
	batching = true
	while guard < MAX_DAYS_PER_FRAME:
		# Signals emitted by a day can pause, change speed, or open a modal.
		if not _ready_to_run or speed == GameClock.Speed.PAUSED or budget_review_pending or is_mayor_dismissed():
			break
		var per_day := GameClock.seconds_per_day(speed, emergency)
		var paced := emergency or speed != GameClock.Speed.FASTEST
		if paced and _accumulator < per_day:
			break
		if guard > 0 and Time.get_ticks_usec() - started >= INTERACTIVE_BUDGET_USEC:
			break
		if paced:
			_accumulator -= per_day
		if disasters != null and disasters.has_active_tornado() and is_inside_tree():
			_advance_interactive_tornado_day()
			return
		advance_day()
		guard += 1
		# Publish every emergency day to the player, including its onset during
		# an otherwise unpaced batch.
		if emergency or _is_emergency():
			break
	batching = false
	if guard > 0:
		days_batch_finished.emit()


# ── Lifecycle ────────────────────────────────────────────────────────────

func setup(new_city: City, seed_value: int = -1, restored_stats: CityStats = null, restored_snapshot: Dictionary = {}) -> void:
	finish_pending_day()
	_ready_to_run = false
	_accumulator = 0.0
	budget_review_pending = false
	city = new_city
	stats = restored_stats if restored_stats else CityStats.new()
	rng = SimRng.new(seed_value)
	clock = GameClock.new()
	clock.founded_year = city.founded_year
	clock.day = city.day
	clock.speed = speed
	events = CityEvents.new()
	_ctx = SimContext.new()
	_ctx.city = city
	_ctx.stats = stats
	_ctx.rng = rng
	_ctx.clock = clock
	_ctx.events = events
	_load_systems()
	var saved_systems: Dictionary = restored_snapshot.get("systems", {})
	for s in systems:
		if s is PowerSystem and saved_systems.has("power"):
			(s as PowerSystem).setup_from_save(_ctx, saved_systems["power"])
		elif s is AgricultureSystem and not restored_snapshot.is_empty():
			(s as AgricultureSystem).setup_from_save(_ctx,saved_systems.get("agriculture",{}))
		else:
			s.setup(_ctx)
	_last_population = -1
	_last_tourists = -1
	_last_funds = -1
	if restored_snapshot.is_empty():
		tourism().finish_restore({})
		# What the systems report while a city is set up is not news.
		events.clear()
		_ready_to_run = true
		_emit_scalars()


func _load_systems() -> void:
	systems.clear()
	_system_index.clear()
	for path in SYSTEM_SCRIPTS:
		if not ResourceLoader.exists(path):
			continue
		var script: Script = load(path)
		var instance: SimSystem = script.new()
		systems.append(instance)
		_system_index[instance.key] = instance
	_ctx.systems = _system_index


func get_system(system_key: StringName) -> SimSystem:
	return _system_index.get(system_key, null)


func set_speed(value: int) -> void:
	speed = GameClock.Speed.PAUSED if is_mayor_dismissed() else clampi(value, GameClock.Speed.PAUSED, GameClock.Speed.FASTEST)


func toggle_pause() -> void:
	if speed == GameClock.Speed.PAUSED:
		set_speed(GameClock.Speed.SLOW)
	else:
		set_speed(GameClock.Speed.PAUSED)


# ── Time ─────────────────────────────────────────────────────────────────

func seconds_per_day() -> float:
	return GameClock.seconds_per_day(speed, _is_emergency())


## Run one simulated day. Safe to call directly from tests and tools.
func advance_day() -> void:
	finish_pending_day()
	var run := _advance_day
	run.call(null)


## The day owns the simulation until its work and events are ready to publish.
func day_in_progress() -> bool:
	return _day_budget != null


## An explicit command or snapshot needs a consistent simulation immediately.
func finish_pending_day() -> void:
	if _day_budget != null:
		_day_budget.finish_now()


func _advance_interactive_tornado_day() -> void:
	_day_budget = FrameBudget.new(get_tree(), Callable(), INTERACTIVE_BUDGET_USEC, true)
	await _advance_day(_day_budget)
	_day_budget = null
	batching = false
	days_batch_finished.emit()


func _advance_day(budget: FrameBudget) -> void:
	if city == null or not _ready_to_run or budget_review_pending or is_mayor_dismissed():
		return
	# Reports and notices raised since the last day (a bond issued, a neighbor
	# link accepted, a shortage caused by construction) stay queued and are
	# published with this day's.
	var emergency := _is_emergency()
	for s in systems:
		if budget != null and s is DisasterSystem:
			await budget.next_frame()
			await (s as DisasterSystem).daily_paced(_ctx, budget)
		elif budget != null and s is TourismSystem:
			await (s as TourismSystem).reconcile_paced(budget)
		else:
			s.daily(_ctx)
	# Later daily systems can change fire/service state before scheduled consumers.
	if budget != null:
		await tourism().reconcile_paced(budget)
	else:
		tourism().reconcile_now()
	var dom := clock.day_of_month()
	var scheduled: Array = SCHEDULE.get(dom, [])
	for k in scheduled:
		var s: SimSystem = _system_index.get(k, null)
		if s == null:
			continue
		if budget != null:
			if budget.due(): await budget.next_frame()
			if s is PowerSystem:
				await (s as PowerSystem).monthly_paced(_ctx, budget)
			elif s is WaterSystem:
				await (s as WaterSystem).monthly_paced(_ctx, budget)
			else:
				s.monthly(_ctx, _phase_of(k, dom))
			await tourism().reconcile_paced(budget)
		else:
			s.monthly(_ctx, _phase_of(k, dom))
			tourism().reconcile_now()
	if budget != null and budget.due(): await budget.next_frame()
	if clock.is_year_end():
		# The books close first: what the other yearly jobs spend (a worn-out
		# plant replaced while disasters are off) comes out of a treasury that
		# already holds the year's income.
		var treasury: SimSystem = _system_index.get(&"budget", null)
		if treasury != null:
			treasury.yearly(_ctx)
		for s in systems:
			if s != treasury:
				s.yearly(_ctx)
	if casino() != null: casino().recall.advance(_ctx)
	if is_mayor_dismissed(): set_speed(GameClock.Speed.PAUSED)
	if emergency or _is_emergency():
		_refresh_farm_census()
	if budget != null and budget.due(): await budget.next_frame()
	_drain_events()
	var y := clock.year()
	var m := clock.month()
	var d := clock.day_of_month()
	day_advanced.emit(y, m, d)
	if clock.is_month_end():
		month_ended.emit(y, m)
	if clock.is_year_end() and not is_mayor_dismissed():
		year_ended.emit(y)
		budget_review_pending = true
		budget_review_due.emit(y)
	clock.advance()
	city.day = clock.day
	_emit_scalars()


## The UI calls this when the player closes the January budget window.
func finish_budget_review() -> void:
	budget_review_pending = false


func advance_days(n: int) -> void:
	for _i in n:
		if budget_review_pending:
			finish_budget_review()
		advance_day()


func advance_months(n: int) -> void:
	advance_days(n * GameClock.DAYS_PER_MONTH)


func _phase_of(system_key: StringName, day_of_month: int) -> int:
	var phase := 0
	for d in SCHEDULE:
		if d >= day_of_month:
			break
		if system_key in SCHEDULE[d]:
			phase += 1
	return phase


# ── Player-driven changes ────────────────────────────────────────────────

## Tell the systems that construction changed the map inside `rect`.
func networks_changed(rect: Rect2i = Rect2i(0, 0, City.WIDTH, City.HEIGHT)) -> void:
	finish_pending_day()
	if city == null:
		return
	for s in systems:
		s.networks_changed(_ctx, rect)
	# Utilities and other systems have now finished their network refresh.
	tourism().reconcile_now()
	map_changed.emit(rect)
	_emit_scalars()


func request_disaster(kind: StringName, at: Vector2i = Vector2i(-1, -1)) -> bool:
	finish_pending_day()
	var d := get_system(&"disasters")
	if d == null or not d.has_method("request"):
		return false
	var ok: bool = d.call("request", _ctx, kind, at)
	_publish_disaster_changes()
	return ok


func _publish_disaster_changes() -> void:
	tourism().reconcile_now()
	_refresh_farm_census()
	_emit_scalars()
	_drain_events()


## Apply a deliberately entered secret code, publish effects immediately even
## while paused, and leave the clock and ordinary simulation rules alone.
func redeem_cheat(code: String) -> Dictionary:
	finish_pending_day()
	var cheats := preload("res://scripts/core/cheat_codes.gd")
	var result: Dictionary = cheats.redeem(_ctx, code)
	if city != null:
		_refresh_farm_census()
		_emit_scalars()
		_drain_events()
	return result


func tourism() -> TourismSystem:
	return get_system(&"tourism") as TourismSystem


## The casino system (treasury transactions and the play ledger).
func casino() -> CasinoSystem:
	return get_system(&"casino") as CasinoSystem


## True after a passed recall, until a different city snapshot is loaded.
func is_mayor_dismissed() -> bool:
	return casino() != null and casino().recall.dismissed


func casino_begin_visit(resort: StringName) -> void:
	if city != null and casino() != null:
		casino().recall.begin_visit(_ctx, resort)
		_drain_events()
	_observe_casino(&"begin_visit", [resort], null)


func casino_end_visit() -> void:
	if city != null and casino() != null:
		casino().recall.end_visit(_ctx)
		_drain_events()
	_observe_casino(&"end_visit", [], null)


## Debit a casino round's stake from the treasury. Publishes the new balance
## immediately, even while paused. False when the system refuses it.
func casino_commit(resort: StringName, game: StringName, staked: int) -> bool:
	var system := casino()
	if system == null or city == null or is_mayor_dismissed():
		_observe_casino(&"commit", [resort, game, staked], false)
		return false
	var ok := system.commit_round(_ctx, resort, game, staked)
	_emit_scalars()
	_drain_events()
	_observe_casino(&"commit", [resort, game, staked], ok)
	return ok


## Credit what a settled round returned and record it in the ledger.
func casino_settle(resort: StringName, game: StringName, staked: int, returned: int) -> void:
	var system := casino()
	if system != null and city != null:
		system.settle_round(_ctx, resort, game, staked, returned)
		_emit_scalars()
		_drain_events()
	_observe_casino(&"settle", [resort, game, staked, returned], null)


## Return a committed stake whose round was abandoned (the city is closing).
func casino_refund(resort: StringName, game: StringName, staked: int) -> void:
	var system := casino()
	if system != null and city != null:
		system.refund_round(_ctx, resort, game, staked)
		_emit_scalars()
		_drain_events()
	_observe_casino(&"refund", [resort, game, staked], null)


func _observe_casino(op: StringName, args: Array, result: Variant) -> void:
	if casino_observer.is_valid():
		casino_observer.call(op, args, result)


func adjust_funds(delta: int) -> void:
	city.funds += delta
	funds_changed.emit(city.funds)


# ── Events ───────────────────────────────────────────────────────────────

func _is_emergency() -> bool:
	var d := get_system(&"disasters")
	return d != null and d.has_method("is_emergency") and bool(d.call("is_emergency"))


## Disaster damage can remove farms between their monthly passes. When the map
## changed, bring the published farm jobs and farm count up to date.
func _refresh_farm_census() -> void:
	if events.map_dirty.size == Vector2i.ZERO:
		return
	var farms := get_system(&"agriculture") as AgricultureSystem
	if farms != null:
		farms.refresh_census()


func _drain_events() -> void:
	var paper: SimSystem = _system_index.get(&"newspaper", null)
	if paper != null and paper.has_method("absorb"):
		paper.call("absorb", _ctx)
	for n in events.notices:
		notice_raised.emit(n.kind, n.payload)
	for story in events.news:
		news_published.emit(story)
		var kind: StringName = story.get("kind", &"")
		var args: Dictionary = story.get("args", {})
		if kind == &"disaster_started":
			disaster_started.emit(StringName(String(args.get("kind", ""))),
				Vector2i(int(args.get("x", -1)), int(args.get("y", -1))))
		elif kind == &"disaster_ended":
			disaster_ended.emit(StringName(String(args.get("kind", ""))))
	if events.map_dirty.size != Vector2i.ZERO:
		map_changed.emit(events.map_dirty)
	events.clear()


func _emit_scalars() -> void:
	if city == null or not _ready_to_run:
		return
	if city.funds != _last_funds:
		_last_funds = city.funds
		funds_changed.emit(city.funds)
	var p := stats.total_population()
	if p != _last_population:
		_last_population = p
		population_changed.emit(p)
	if stats.tourists != _last_tourists:
		_last_tourists = stats.tourists
		tourists_changed.emit(stats.tourists)


# ── Persistence ──────────────────────────────────────────────────────────

func snapshot() -> Dictionary:
	finish_pending_day()
	var sys := {}
	for s in systems:
		sys[String(s.key)] = s.save()
	return {
		"clock_day": clock.day,
		"speed": speed,
		# 64-bit values go through JSON as strings; doubles would round them.
		"rng_seed": str(rng.seed_value()),
		"rng_state": str(rng.state()),
		"budget_review_pending": budget_review_pending,
		"accumulator": _accumulator,
		"stats": stats.to_dict(),
		"systems": sys,
	}


func restore(data: Dictionary) -> Error:
	finish_pending_day()
	# Validate before touching the active clock, RNG, stats or any system.
	if SaveFormat.validate_snapshot(data) != "" or TourismSaveCodec.problem(data, city) != "":
		return ERR_INVALID_DATA
	_ready_to_run = false
	var pending_seconds := float(data.get("accumulator", 0.0))
	_accumulator = pending_seconds if is_finite(pending_seconds) and pending_seconds >= 0.0 else 0.0
	clock.day = int(data.get("clock_day", city.day))
	city.day = clock.day
	rng = SimRng.from_saved_seed(int(String(str(data.get("rng_seed", "0")))))
	rng.set_state(int(String(str(data.get("rng_state", str(rng.state()))))))
	_ctx.rng = rng
	budget_review_pending = bool(data.get("budget_review_pending", false))
	if budget_review_pending and clock.is_year_end():
		# The automatic backup is written while the year-end day is still being
		# reported, before the clock moves on. That day has already run.
		clock.advance()
		city.day = clock.day
	if data.has("stats"):
		stats.from_dict(data["stats"])
	var sys: Dictionary = data.get("systems", {})
	for s in systems:
		if sys.has(String(s.key)):
			s.load(sys[String(s.key)])
		elif s.key == &"agriculture":
			s.load({})
	var power := get_system(&"power") as PowerSystem
	if power != null:
		power.finish_restore(_ctx, sys.get("power", {}))
	if casino() != null and not _has_recall_draw(sys):
		# A city saved before recall elections kept their own draw takes it
		# from the restored seed, so every load plays out the same way.
		casino().recall.setup(_ctx)
	var normalized := tourism().finish_restore(data)
	if normalized != OK:
		return normalized
	# What the systems report while a city is loaded is not news.
	events.clear()
	_ready_to_run = true
	set_speed(int(data.get("speed", GameClock.Speed.PAUSED)))
	_emit_scalars()
	return OK


static func _has_recall_draw(saved_systems: Dictionary) -> bool:
	var saved_casino: Variant = saved_systems.get("casino", {})
	if typeof(saved_casino) != TYPE_DICTIONARY:
		return false
	var saved_recall: Variant = (saved_casino as Dictionary).get("recall", {})
	return typeof(saved_recall) == TYPE_DICTIONARY and (saved_recall as Dictionary).has("rng_state")


func date_text() -> String:
	return clock.date_text()
