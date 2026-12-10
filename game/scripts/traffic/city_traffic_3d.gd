# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Ambient vehicles and pedestrians moving through the 3D city, up to fixed
## caps. They are presentation only: they read the city and never change its
## state or the simulation's random stream.
class_name CityTraffic3D
extends Node3D

const MAX_VEHICLES := 384
const MAX_PEDESTRIANS := 512
const MAX_EXTERNAL := 64
const FOLLOW_GAP := .48
const STEP := 1.0 / 30.0
## Junction control. Vehicles wait before STOP_LINE; past it they are in the
## box until BOX_CLEAR, after which crossing traffic may follow them in. Both
## directions of one axis share the box; it passes to the crossing axis once
## that axis has waited AXIS_HOLD seconds (or at once when the box is empty).
const STOP_LINE := .22
const BOX_CLEAR := .75
const AXIS_HOLD := 2.5
## A vehicle stopped this long is in a queue nothing will release (a saturated
## loop of junctions); it leaves and admission replaces it elsewhere.
const STUCK_LIMIT := 20.0
## An on-ramp vehicle waiting this long gets a gap: outer-lane traffic bound
## for its merge cell holds at mid-cell until it has joined.
const MERGE_PATIENCE := 2.0
var graph := CityTrafficGraph.new()
var actors: Array[Dictionary] = []
var statistics: Dictionary = {}
var riders: Dictionary = {}
var _next_id := 1
var _elapsed := 0.0
var _accumulator := 0.0
var _step_interval := STEP
var _render_delta := 0.0
var _render_serial := 0
var _refresh_left := 0.0
var _batches: Dictionary = {}
## Camera sampling is scoped to one synchronous render, never across frames.
var _camera_scope := false
var _render_camera: Camera3D
var _camera_position := Vector3.ZERO
var _camera_size := 0.0
var _camera_orthographic := false
var _camera_viewport_size := Vector2.ZERO
var _camera_bounds := Rect2()
var _render_paused := false
var _paused_render_state: Array = []
var _paused_camera_state: Array = []
var _paused_camera_ready := false
const _CULL_DOMAINS := {&"road": 0, &"highway": 1, &"rail": 2, &"water": 3}
var _cull_results := PackedByteArray()
var _cull_graph: CityTrafficGraph
var _cull_revision := -1
var _cull_camera_state: Array = []
var _route_graph: CityTrafficGraph
var _route_revision := -1
var _route_ramps := PackedByteArray()
var _route_degrees := PackedInt32Array()
var _route_neighbors: Array = []
var _claims: Dictionary = {}
var detail_manager: ExploreActorDetailManager
var _detail_clocks: Dictionary = {}
## Read-only per-tile curve data stays out of public actor/history records.
## Cap cold IDs as well, including arbitrary direct pose queries.
var _pose_paths: Dictionary = {}
const POSE_PATH_LIMIT := 2 * (MAX_VEHICLES + MAX_PEDESTRIANS)
var _external: Array[Dictionary] = []
var _external_states: Dictionary = {}
## Port planes and helicopters fly continuous paths through their daily points.
var _air := CityAirFlights.new()
## Airport helicopters are few enough to draw with their authored rotor rigs.
var _port_helicopters: Dictionary = {}
## Real seconds one simulated day takes at the current game speed.
var day_seconds := 0.8
## The simulation's clock is stopped (Explore holds the city, or it is paused):
## records it owns (crews, aircraft) stay put even while this layer's own
## traffic keeps moving.
var records_held := false
var _targets: Dictionary = {}
var _dirty := true
## Share of the ordinary road, highway and pedestrian targets and caps
## admitted (a headset draws fewer). 1.0 is the ordinary city; changing it
## re-plans.
var actor_share := 1.0:
	set(value):
		if value == actor_share: return
		actor_share = clampf(value, 0.0, 1.0)
		_dirty = true
## A headset keeps ambient actors around the player: only cells within this
## many tiles of the camera are counted, admitted and kept. 0 is the whole
## city (the ordinary behaviour).
var focus_radius := 0.0:
	set(value):
		if value == focus_radius: return
		focus_radius = maxf(value, 0.0)
		_focus = Vector2.INF
		_dirty = true
var _focus := Vector2.INF
## How often the nearby actors shown as detailed models are chosen again, in
## seconds; 0 chooses every frame. Between choices the chosen models still
## move and animate every frame. Only Explore enables the detail manager.
var detail_interval := 0.1
var _detail_wait := 0.0
var _detail_camera_id := 0
var _detail_camera_pose := Transform3D.IDENTITY
## Logic step for perspective (Explore) views; a headset steps less often and
## interpolates between steps as usual.
var explore_step := STEP
var _reserved_rail: Dictionary = {}
## Explore's physical actors as oriented boxes {"transform": box centre pose,
## "half": half extents}. Ambient traffic holds rather than drive into one.
## Empty outside Explore, so Build traffic never reads it.
var _explore_obstacles: Array[Dictionary] = []
## Clear space an ambient vehicle or pedestrian keeps before an Explore actor.
const YIELD_GAP := .06
## Cell-centre distance beyond which no actor can reach an obstacle this tick.
const YIELD_SCAN := 2.0
static var _body_bounds: Dictionary = {}
## Small stable integer ids for StringNames used in per-frame/per-tick keys.
static var _name_ids: Dictionary = {}

func bind_city(city: City) -> void:
	if graph.city == city: return
	if detail_manager != null: detail_manager.clear()
	_detail_wait = 0.0
	_detail_clocks.clear()
	_pose_paths.clear()
	_paused_render_state.clear()
	_paused_camera_ready = false
	_paused_camera_state.clear()
	graph.bind_city(city)
	actors.clear()
	_claims.clear()
	_explore_obstacles = []
	_external.clear()
	_external_states.clear()
	_air.clear()
	for visual: ExploreActorVisual in _port_helicopters.values(): visual.free()
	_port_helicopters.clear()
	_elapsed = 0
	_accumulator = 0
	_next_id = 1
	_dirty = true
	for batch: MultiMeshInstance3D in _batches.values(): batch.multimesh.visible_instance_count = 0

func set_reserved_rail_cells(cells: Array[Vector2i]) -> void:
	var reserved: Dictionary = {}
	for cell: Vector2i in cells: reserved[cell] = true
	if reserved == _reserved_rail: return
	_reserved_rail = reserved
	_dirty = true

func invalidate() -> void:
	_dirty = true
	_paused_render_state.clear()
	_paused_camera_ready = false
	_paused_camera_state.clear()

## Call once from Main, including in Explore. Pause freezes all ambient motion.
func advance(delta: float, paused: bool, records: Array = [], camera: Camera3D = null, enabled: bool = true,
		hold_graph_refresh: bool = false) -> void:
	var started := Time.get_ticks_usec()
	_render_delta = clampf(delta,0,.2) if not paused and enabled else 0.0
	_render_paused = paused
	if not paused or not enabled:
		_paused_render_state.clear()
		_paused_camera_ready = false
		_paused_camera_state.clear()
	visible = enabled
	if graph.city == null: return
	_refresh_left -= maxf(0, delta)
	if focus_radius > 0.0 and camera != null:
		# Re-plan once the camera has moved a quarter of the radius.
		var seen := Vector2(camera.global_position.x, camera.global_position.z)
		if not _focus.is_finite() or seen.distance_to(_focus) > focus_radius * .25:
			_focus = seen
			_dirty = true
	if not hold_graph_refresh and (_dirty or _refresh_left <= 0):
		graph.refresh()
		_reconcile()
		_refresh_left = .75
		_dirty = false
	_external.clear()
	var external_indices: Dictionary = {}
	var live_external: Dictionary = {}
	var air_records: Array[Dictionary] = []
	for raw: Variant in records:
		if _external.size() >= MAX_EXTERNAL: break
		var record := CityEntityRecords.normalize(raw, &"car")
		if record.is_empty(): continue
		var kind: StringName = record.kind
		if kind == &"fire_crew": kind = &"fire_engine"
		elif kind == &"police_crew": kind = &"police"
		elif kind == &"military_crew": kind = &"military"
		if not CityTrafficCatalog.is_vehicle_kind(kind): continue
		record.kind = kind
		var p: Vector2 = record.pos
		if not p.is_finite() or not graph.city.in_bounds(int(p.x),int(p.y)): continue
		var domain := CityTrafficCatalog.domain(kind)
		if domain == &"air":
			if is_finite(float(record.altitude)): air_records.append(record)
			continue
		var ordinal := int(external_indices.get(kind,0))
		external_indices[kind] = ordinal+1
		var key := str(kind)+":"+str(ordinal)
		var cell := Vector2i(p)
		var target := graph.point(cell,domain)
		var yaw := -float(record.heading)*PI/4.0
		var state: Dictionary = _external_states.get(key,{"position":target,"yaw":yaw})
		if not paused and not records_held:
			# Local interpolation only; reappearing/reordered source records snap.
			if state.position.distance_squared_to(target) > 36.0: state.position = target
			else: state.position = state.position.move_toward(target,clampf(delta,0,.2)*.8)
			state.yaw = lerp_angle(state.yaw,yaw,minf(1,delta*6))
		_external_states[key] = state
		live_external[key] = true
		record.presentation_position = state.position
		record.presentation_yaw = state.yaw
		record.presentation_id = -1 - CityTrafficCatalog.vehicle_kind_index(kind)*MAX_EXTERNAL-ordinal
		_external.append(record)
	for key: String in _external_states.keys():
		if not live_external.has(key): _external_states.erase(key)
	# Aircraft keep flying while vehicles are hidden, so showing them again
	# never sends one gliding from a stale place.
	_air.update(graph.city,air_records,0.0 if paused or records_held else clampf(delta,0,.2)/maxf(day_seconds,.01))
	for flight: CityAirFlights.Flight in _air.flights:
		if _external.size() >= MAX_EXTERNAL: break
		_external.append({"kind":flight.kind,"pos":Vector2(flight.source),"heading":flight.heading,
			"altitude":float(flight.altitude),"frame":flight.frame,"presentation_position":flight.position,
			"presentation_yaw":flight.yaw,"presentation_basis":CityAirFlights.basis_of(flight),
			"presentation_id":-1-CityTrafficCatalog.vehicle_kind_index(flight.kind)*MAX_EXTERNAL-posmod(flight.serial,MAX_EXTERNAL)})
	var interval := .1 if camera != null and camera.projection == Camera3D.PROJECTION_ORTHOGONAL and camera.size >= 32.0 else explore_step
	# Keep the displayed interpolation phase when switching Build/Explore cadence.
	if interval != _step_interval:
		for a: Dictionary in actors:
			if a.has("_render_pose") and a.get("_render_serial",-1) == _render_serial and a.get("_render_revision",-1) == graph.revision:
				a._cadence_pose = a._render_pose
				a._cadence_left = .2
				a._cadence_revision = graph.revision
		_accumulator *= interval / _step_interval
	_step_interval = interval
	if not paused and enabled:
		_accumulator += clampf(delta, 0, .2)
		var steps := 0
		while _accumulator+.000001 >= _step_interval and steps < 6:
			_elapsed += _step_interval
			_step(_step_interval)
			_accumulator = maxf(0,_accumulator-_step_interval)
			steps += 1
	if enabled:
		if not paused: _render_serial += 1
		_render(camera)
	statistics["simulation_hz"] = roundi(1.0/_step_interval)
	statistics["actors"] = actors.size()
	statistics["external"] = _external.size()
	statistics["batches"] = _batches.size()
	statistics["graph_revision"] = graph.revision
	statistics["last_update_ms"] = float(Time.get_ticks_usec() - started) / 1000.0

func _reconcile() -> void:
	for i: int in range(actors.size()-1,-1,-1):
		var a: Dictionary = actors[i]
		if a.domain == &"air" and a.has("mod_owner"): continue # Registry owns revision invalidation.
		# Explore holds a claimed actor (a driven car, a knocked pedestrian);
		# its owner releases it, and it is judged again once it is free.
		if _claims.has(a.id): continue
		if not (_choice_continues(a.cell,a.domain,a.previous,int(a.get(&"lane",0)),a.next) or _exit_choice(a.cell,a.domain,a.previous,int(a.get(&"lane",0))) == a.next) or not (_route_has(a.previous,a.domain) or (a.domain in [&"road",&"highway"] and _route_has(a.previous,&"road"))) or (a.domain == &"rail" and (_reserved_rail.has(a.cell) or _reserved_rail.has(a.next))): actors.remove_at(i)
		elif _focused_out(a.cell) and not a.has("mod_owner"): actors.remove_at(i)
	var demand_totals := graph.population_demand(_focus, focus_radius)
	var cars := float(demand_totals.cars)
	var people := float(demand_totals.people)
	var highway_cars := float(demand_totals.highway_cars)
	if actor_share < 1.0:
		cars *= actor_share
		highway_cars *= actor_share
		people *= actor_share
	var vehicle_cap := _cap(MAX_VEHICLES)
	var road_budget := mini(maxi(0,vehicle_cap-24),ceili(cars+highway_cars))
	var road_target := clampi(roundi(road_budget*cars/maxf(.001,cars+highway_cars)),0,road_budget)
	_targets = {&"road": road_target, &"highway":road_budget-road_target, &"pedestrian": mini(_cap(MAX_PEDESTRIANS), ceili(people)),
		&"rail": mini(12, ceili(float(riders.get(&"rail",0)) / 80.0)),
		&"water": mini(8, int(graph.facilities.get(Buildings.MARINA,0)))}
	# Each type's pass removes and admits only its own type, so every type's
	# count at the start of its pass equals its count before the first pass.
	var counts: Dictionary = {}
	var vehicle_total := 0
	for a: Dictionary in actors:
		counts[a.type] = int(counts.get(a.type,0))+1
		if a.type != &"pedestrian": vehicle_total += 1
	# Bounded, deterministic admission weighted by local development/congestion.
	for type: StringName in [&"road", &"highway", &"pedestrian", &"rail", &"water"]:
		var count := int(counts.get(type,0))
		var target: int = _targets[type]
		if count > target:
			for i: int in range(actors.size()-1,-1,-1):
				if count <= target: break
				if actors[i].type == type and not _claims.has(actors[i].id) and not actors[i].has("mod_owner"):
					actors.remove_at(i)
					count -= 1
					if type != &"pedestrian": vehicle_total -= 1
		if count >= target: continue
		var domain: StringName = &"road" if type == &"pedestrian" else type
		var choices := graph.cells(domain)
		if choices.is_empty(): continue
		var admission: Dictionary = {}
		for other: Dictionary in actors: admission[_admission_key(other.type,other.cell,other.next,other.get("lane",0))] = true
		var attempts := mini(2048, choices.size()*4)
		for attempt: int in attempts:
			if count >= target or (type != &"pedestrian" and vehicle_total >= vehicle_cap): break
			var cell: Vector2i = choices[posmod(_next_id*37 + attempt*17, choices.size())]
			if _focused_out(cell): continue
			if type == &"road" and _upper_road(cell): continue
			# Same predicate as graph.allows_pedestrians(cell).
			if type == &"pedestrian" and not (_route_has(cell,&"road") and not _upper_road(cell) and not _ramp(cell)): continue
			if domain == &"rail" and _reserved_rail.has(cell): continue
			var demand := graph.demand(cell)
			if type in [&"road", &"highway", &"pedestrian"] and float(demand.people if type == &"pedestrian" else demand.cars) <= 0: continue
			var adjacent := graph.neighbors(cell,domain)
			if adjacent.is_empty(): continue
			var lane := (_next_id >> 2) & 1 if type == &"highway" else 0
			var next: Vector2i = adjacent[posmod(_next_id,adjacent.size())]
			var previous: Vector2i = adjacent[posmod(_next_id+1,adjacent.size())]
			if domain == &"highway" and graph.highways.routes.has(cell):
				var segments: Array = graph.highways.segments(cell,CityTrafficGraph.INVALID,lane)
				if segments.is_empty(): continue
				var segment: Dictionary = segments[posmod(_next_id,segments.size())]
				next = segment.next
				previous = segment.previous
				if not adjacent.has(next) or not adjacent.has(previous): continue
			elif domain != &"rail" and domain != &"water" and not _ramp_way(previous,cell,next):
				# Ramps are one way: turn the vehicle round, or try elsewhere.
				if not _ramp_way(next,cell,previous): continue
				var swap := next
				next = previous
				previous = swap
			if domain == &"rail" and _reserved_rail.has(next): continue
			var admission_key: Variant = _admission_key(type,cell,next,lane)
			if admission.has(admission_key): continue
			admission[admission_key] = true
			var kind: StringName = _choose_kind(type,cell,_next_id)
			actors.append({"id":_next_id,"type":type,"kind":kind,"domain":domain,"cell":cell,"previous":previous,
				"next":next,"lane":lane,"t":float(_next_id%7)/9.0,"variant":_next_id%16,"turns":0,"side":1.0,
				"speed": (.075+float(_next_id%7)*.005) if type == &"pedestrian" else .6 if type == &"water" else 1.2 if type == &"rail" else 1.5 if type == &"highway" else 1.05,
				"length":CityTrafficCatalog.dimensions(kind).z,"stopped":false})
			_next_id += 1
			count += 1
			if type != &"pedestrian": vehicle_total += 1

## An ordinary cap, scaled by the actor share on a headset.
func _cap(maximum: int) -> int:
	return maximum if actor_share >= 1.0 else maxi(8, roundi(maximum * actor_share))

## True when a headset's focus leaves this cell out of the ambient traffic.
func _focused_out(cell: Vector2i) -> bool:
	return _focus.is_finite() and Vector2(cell).distance_squared_to(_focus) > focus_radius * focus_radius

## One admission slot per ramp cell, otherwise per type/cell/next/lane. Common
## values use an integer key; anything else keeps the equivalent string key.
func _admission_key(type: Variant, cell: Vector2i, next: Vector2i, lane: Variant) -> Variant:
	if _ramp(cell): return "ramp"+str(cell)
	if type is StringName and typeof(lane) == TYPE_INT and lane >= 0 and lane < 4 and graph.city.in_bounds(cell.x,cell.y) and graph.city.in_bounds(next.x,next.y):
		return ((_name_id(type)*City.WIDTH*City.HEIGHT+cell.y*City.WIDTH+cell.x)*City.WIDTH*City.HEIGHT+next.y*City.WIDTH+next.x)*4+int(lane)
	return str(type)+str(cell)+str(next)+str(lane)

func _choose_kind(type: StringName, cell: Vector2i, id: int) -> StringName:
	if type == &"pedestrian": return &"pedestrian"
	if type == &"water": return &"sailboat"
	if type == &"rail": return &"train"
	if id%19 == 0 and graph.facilities.has(Buildings.FIRE_STATION): return &"fire_engine"
	if id%17 == 0 and graph.facilities.has(Buildings.POLICE_STATION): return &"police"
	if id%23 == 0 and graph.facilities.has(Buildings.HOSPITAL): return &"ambulance"
	if id%29 == 0 and graph.facilities.has(Buildings.MILITARY_TOWER): return &"military"
	if id%7 == 0 and int(riders.get(&"bus",0)) > 0: return &"bus"
	var demand := graph.demand(cell)
	if int(demand.industrial) > 0 and id%3 == 0: return &"truck"
	if int(demand.commercial) > 0 and id%4 == 0: return &"taxi"
	return [&"car",&"compact",&"sedan",&"pickup",&"van"][id%5]

func _step(delta: float) -> void:
	_step_clock(delta,false)
	_advance_detail_clock(delta,false)
	if detail_manager!=null: detail_manager.advance(_detail_visual_states(null,true,0),delta)

func _step_clock(delta: float, explore_clock: bool) -> void:
	for i: int in range(actors.size()-1,-1,-1):
		var waiting_actor: Dictionary = actors[i]
		if _claims.has(waiting_actor.id) or waiting_actor.has("mod_owner") != explore_clock: continue
		waiting_actor.wait = float(waiting_actor.get(&"wait",0.0))+delta if waiting_actor.stopped else 0.0
		if not explore_clock and float(waiting_actor.wait) > STUCK_LIMIT and (waiting_actor.type == &"road" or waiting_actor.type == &"highway"): actors.remove_at(i)
	var occupied: Dictionary = {}
	var entries: Dictionary = {}
	var rail_crossings: Dictionary = {}
	var ramps: Dictionary = {}
	var boxes: Dictionary = {}
	var box_exits: Dictionary = {}
	var waiting: Dictionary = {}
	var merging: Dictionary = {}
	for a: Dictionary in actors:
		if _claims.has(a.id) or a.domain == &"air": continue
		if a.has("mod_owner") == explore_clock: _record_render_state(a)
		var cell: Vector2i = a.cell
		var ramp := _ramp(cell)
		if ramp: ramps[cell] = a.id
		if a.domain == &"rail":
			rail_crossings[cell] = true
			rail_crossings[a.next] = true
		var lane := int(a.get(&"lane",0)) if a.domain == &"highway" and not ramp else 0
		var key := _lane_key(a.type,a.domain,cell,a.next,lane)
		var occupants: Variant = occupied.get(key)
		if occupants == null: occupied[key] = [a]
		else: occupants.append(a)
		var entry_key := _lane_key(a.type,a.domain,cell,a.previous,lane)
		var entrants: Variant = entries.get(entry_key)
		if entrants == null: entries[entry_key] = [a]
		else: entrants.append(a)
		if a.domain == &"highway" and _ramp(a.previous):
			# A vehicle that merged from a ramp leads the carriageway behind it.
			var joined := graph.highway_segment(cell,a.previous,a.next,lane)
			if joined.has("previous") and joined.previous != a.previous:
				var behind := _lane_key(a.type,a.domain,cell,joined.previous,lane)
				var carriageway: Variant = entries.get(behind)
				if carriageway == null: entries[behind] = [a]
				else: carriageway.append(a)
		if ramp and a.domain == &"road" and float(a.get(&"wait",0.0)) >= MERGE_PATIENCE and graph.continuation_domain(cell,a.next,&"road") == &"highway":
			merging[a.next] = true
		# Pedestrians cross beside the box and never hold it for vehicles.
		if a.domain == &"road" and a.type != &"pedestrian" and _route_degree(cell,&"road") > 2:
			var junction := cell.y*City.WIDTH+cell.x
			if float(a.t) < STOP_LINE:
				var queue: Variant = waiting.get(junction)
				if queue == null: waiting[junction] = [a]
				else: queue.append(a)
			else:
				if float(a.t) < BOX_CLEAR: boxes[junction] = int(boxes.get(junction,0)) | _axis_bit(a)
				var exit := _lane_key(&"road",&"road",cell,a.next)
				box_exits[exit] = int(box_exits.get(exit,0))+1
	var grants: Dictionary = {}
	var ready: Dictionary = {}
	for junction: int in waiting:
		grants[junction] = _junction_grant(waiting[junction],int(boxes.get(junction,0)),entries,box_exits,ready)
	var leaving: Dictionary = {}
	for a: Dictionary in actors:
		if _claims.has(a.id) or a.has("mod_owner") != explore_clock: continue
		if a.domain == &"air":
			var prior_position: Vector3 = a.air_position
			ExploreAirWaypoints.step(a,delta,self)
			_record_detail_distance(a.id,prior_position.distance_to(a.air_position))
			continue
		if explore_clock and (a.get("mod_hold",true) or a.get("mod_failed",false)):
			a.stopped = true
			continue
		if explore_clock and a.domain == &"road": _plan_around_obstacles(a,delta)
		if a.domain == &"rail" and _reserved_rail.has(a.next):
			a.stopped = true
			continue
		a.stopped = false
		var speed := float(a.speed)
		if a.type == &"road" or a.type == &"highway": speed *= 1.0 - float(graph.demand(a.cell).congestion) * .6
		var occupants: Variant = occupied.get(_lane_key(a.type,a.domain,a.cell,a.next,int(a.get(&"lane",0)) if a.domain == &"highway" and not _ramp(a.cell) else 0))
		if occupants != null:
			for other: Dictionary in occupants:
				# Different approaches to one exit only share a lane past the stop line.
				if other.previous != a.previous and (float(a.t) < STOP_LINE or float(other.t) < STOP_LINE): continue
				if other.id != a.id and float(other.t) > float(a.t) and float(other.t)-float(a.t) < _following_gap(a,other): speed = 0
		var degree := _route_degree(a.cell,a.domain)
		if a.domain == &"road" and rail_crossings.has(a.cell) and float(a.t)<.22: speed = 0
		# Unpermitted arrivals creep up to the stop line and wait there.
		var limit := INF
		var junction := -1
		if degree > 2 and a.domain == &"road" and float(a.t) < STOP_LINE:
			junction = int(a.cell.y)*City.WIDTH+int(a.cell.x)
			var bit := _axis_bit(a)
			var granted := int(grants.get(junction,0))
			if a.type == &"pedestrian":
				if int(boxes.get(junction,0)) & (3^bit) or granted == 3^bit: limit = STOP_LINE-.001
			# Earlier actors may stop or advance after grants are chosen; exit
			# entries are live dictionaries, so recheck their current room.
			elif granted != bit or not _exit_ready(a,entries,box_exits): limit = STOP_LINE-.001
		if a.domain == &"highway" and int(a.get(&"lane",0)) == 1 and merging.has(a.next) and float(a.t) < .5: limit = .5
		if float(a.t) > .1:
			var entrants: Variant = entries.get(_lane_key(a.type,a.domain,a.next,a.cell,int(a.get(&"lane",0)) if a.domain == &"highway" and not _ramp(a.next) else 0))
			if entrants != null:
				for other: Dictionary in entrants:
					if other.id != a.id and 1.0-float(a.t)+float(other.t) < _following_gap(a,other): speed = 0; break
		# Slow terminal turns rather than advancing a narrow reversal at street speed.
		if a.previous == a.next and a.type != &"pedestrian": speed = minf(speed,.25)
		if explore_clock and a.cell == a.mod_destination: limit = minf(limit,.5)
		if speed > 0 and not _explore_obstacles.is_empty() and a.domain != &"air" and _yields_to_obstacle(a,speed,delta): speed = 0
		var prior_t := float(a.t)
		var segment := graph.highway_segment(a.cell,a.previous,a.next,int(a.get(&"lane",0))) if a.domain==&"highway" else {}
		a.t = maxf(prior_t,minf(prior_t + speed*delta / maxf(.12,float(segment.get("length",1.0))),limit))
		var advanced := (float(a.t)-prior_t)*maxf(.12,float(segment.get("length",1.0)))
		if detail_manager != null and a.domain == &"rail":
			if a.previous == a.next:
				# The terminal path doubles back while the body keeps facing the
				# same way. Any overshoot is already on the outbound track.
				var progress := float(a.t)
				advanced = _rail_terminal_offset(progress)-_rail_terminal_offset(prior_t)-maxf(0.0,progress-1.0)
			if a.get(&"reversed",false): advanced = -advanced
		a.stopped = float(a.t) == prior_t
		if explore_clock:
			a.mod_phase = float(a.get("mod_phase",0.0)) + (float(a.t)-prior_t)*16.0
			if a.cell == a.mod_destination and float(a.t) >= .5:
				a.mod_hold = true
				a.mod_arrived = true
				a.stopped = true
		if junction >= 0 and a.type != &"pedestrian" and float(a.t) >= STOP_LINE:
			boxes[junction] = int(boxes.get(junction,0)) | _axis_bit(a)
			var exit := _lane_key(&"road",&"road",a.cell,a.next)
			box_exits[exit] = int(box_exits.get(exit,0))+1
		if float(a.t) >= 1 and a.domain == &"highway" and not _neighbor_list(a.cell,&"highway").has(a.next):
			# Reached the end of a carriageway that leaves the map: drive off.
			leaving[a.id] = true
			continue
		if float(a.t) >= 1:
			var next_domain := graph.continuation_domain(a.cell,a.next,a.domain)
			var next_lane := 1 if _ramp(a.cell) and next_domain==&"highway" else int(a.get(&"lane",0))
			if _ramp(a.cell) and next_domain==&"highway" and graph.highways.routes.has(a.next):
				var blocked := false
				for merge: Dictionary in graph.highways.segments(a.next,CityTrafficGraph.INVALID,1):
					for ahead: Dictionary in occupied.get(_lane_key(&"highway",&"highway",a.next,merge.next,1),[]):
						if float(ahead.t) < _following_gap(a,ahead): blocked = true
					# Stopped traffic is not about to arrive; it follows the merged vehicle.
					for approaching: Dictionary in occupied.get(_lane_key(&"highway",&"highway",merge.previous,a.next,1),[]):
						if float(approaching.t)>.5 and not approaching.stopped: blocked = true
				if blocked:
					a.t=prior_t; a.stopped=true
					continue
			if next_domain==&"highway" and graph.highways.routes.has(a.next) and graph.traffic_choices(a.next,next_domain,a.cell,next_lane).is_empty() and _exit_choice(a.next,next_domain,a.cell,next_lane) == CityTrafficGraph.INVALID:
				a.t = prior_t
				a.stopped = true
				continue
			if _ramp(a.next):
				if ramps.has(a.next) and int(ramps[a.next]) != int(a.id):
					a.t = prior_t
					a.stopped = true
					continue
				ramps[a.next] = a.id
			var prior: Vector2i = a.cell
			var choices := graph.traffic_choices(a.next,next_domain,prior,next_lane)
			if a.type == &"pedestrian":
				choices = choices.filter(func(cell: Vector2i) -> bool: return graph.allows_pedestrians(cell))
			if next_domain == &"rail":
				choices = choices.filter(func(cell: Vector2i) -> bool: return not _reserved_rail.has(cell))
			if choices.size() > 1: choices.erase(prior)
			if choices.size() > 1 and next_domain == &"highway" and a.next-a.cell != a.cell-a.previous:
				# One turn per interchange: a vehicle that just turned continues
				# straight instead of circling the crossing's four cells.
				var straight: Vector2i = a.next+(a.next-a.cell)
				if choices.has(straight): choices.assign([straight])
			if choices.size() > 1 and not ramps.is_empty():
				# Leave a ramp that is in use for the vehicle already on it.
				var busy := false
				for choice: Vector2i in choices:
					if ramps.has(choice) and _ramp(choice): busy = true; break
				if busy:
					var open := choices.filter(func(cell: Vector2i) -> bool: return not (ramps.has(cell) and _ramp(cell)))
					if not open.is_empty(): choices.assign(open)
			if choices.is_empty() and next_domain == &"highway":
				var exit := _exit_choice(a.next,next_domain,prior,next_lane)
				if exit != CityTrafficGraph.INVALID: choices.append(exit)
			if explore_clock and int(a.mod_route_index)+1 < a.mod_route.size():
				var intended: Vector2i = a.mod_route[int(a.mod_route_index)+1]
				if not choices.has(intended):
					a.mod_failed = true
					a.stopped = true
					a.t = prior_t
					continue
				choices.assign([intended])
			if choices.is_empty():
				a.t = prior_t
				a.stopped = true
				continue
			if a.domain == &"rail" and a.previous == a.next:
				a.reversed = not bool(a.get("reversed",false))
			a.previous = prior
			a.lane = next_lane
			a.domain = next_domain
			if a.type in [&"road",&"highway"]: a.type = a.domain
			a.cell = a.next
			if explore_clock: a.mod_route_index = int(a.mod_route_index)+1
			a.turns = int(a.turns)+1
			a.next = choices[posmod(int(a.id)*11+int(a.turns)*7,choices.size())]
			var following_segment := graph.highway_segment(a.cell,a.previous,a.next,int(a.get(&"lane",0))) if a.domain==&"highway" else {}
			a.t = (float(a.t)-1)*maxf(.12,float(segment.get("length",1.0)))/maxf(.12,float(following_segment.get("length",1.0)))
		_record_detail_distance(a.id,advanced)
	if not leaving.is_empty():
		for i: int in range(actors.size()-1,-1,-1):
			if leaving.has(actors[i].id): actors.remove_at(i)

## 1 for travel along y, 2 along x: the approach's axis through a junction.
static func _axis_bit(a: Dictionary) -> int:
	return 1 if int(a.cell.x) == int(a.previous.x) else 2

## Don't block the box: a vehicle enters only when its exit lane can take it,
## counting vehicles already in the box bound for the same exit. One standard
## space for every vehicle keeps first-come order fair to buses and trucks.
func _exit_ready(a: Dictionary, entries: Dictionary, box_exits: Dictionary) -> bool:
	var gap := .6
	var room := 2.0
	var ahead: Variant = entries.get(_lane_key(&"road",&"road",a.next,a.cell))
	if ahead != null:
		for other: Dictionary in ahead:
			if other.id != a.id: room = minf(room,float(other.t)+(0.0 if other.stopped else .25))
	room -= float(box_exits.get(_lane_key(&"road",&"road",a.cell,a.next),0))*gap
	return room >= gap

## Reuse answers while choosing junction grants, before advancement changes
## the live entry dictionaries. Vehicle advancement calls _exit_ready anew.
func _ready_now(a: Dictionary, entries: Dictionary, box_exits: Dictionary, ready: Dictionary) -> bool:
	var count := int(box_exits.get(_lane_key(&"road",&"road",a.cell,a.next),0))
	var known: Variant = ready.get(a.id)
	if known != null and int(known.x) == count: return known.y != 0
	var result := _exit_ready(a,entries,box_exits)
	ready[a.id] = Vector2i(count,1 if result else 0)
	return result

## The axis bit allowed to enter this junction now, or 0 for none. Only
## arrivals whose exit has room compete; the longest wait wins an empty box.
func _junction_grant(queue: Array, occupied: int, entries: Dictionary, box_exits: Dictionary, ready: Dictionary = {}) -> int:
	if occupied == 3: return 0
	var best := 0
	var best_wait := -1.0
	var best_id := 0
	for a: Dictionary in queue:
		if not _ready_now(a,entries,box_exits,ready): continue
		var bit := _axis_bit(a)
		var wait := float(a.get(&"wait",0.0))
		if occupied != 0 and bit != occupied and wait >= AXIS_HOLD: return 0
		if wait > best_wait or (wait == best_wait and int(a.id) < best_id):
			best = bit
			best_wait = wait
			best_id = int(a.id)
	return occupied if occupied != 0 else best

## A carriageway segment out of `cell` that leads nowhere on the map (its edge
## or an unfinished end). Vehicles follow it to the edge of the cell and leave.
func _exit_choice(cell: Vector2i, domain: StringName, previous: Vector2i, lane: int) -> Vector2i:
	if domain != &"highway" or not graph.highways.routes.has(cell): return CityTrafficGraph.INVALID
	var connected := graph.neighbors(cell,domain)
	for segment: Dictionary in graph.highways.segments(cell,previous,lane):
		if not segment.has("radius") and not connected.has(segment.next): return segment.next
	return CityTrafficGraph.INVALID

## Capture every logic tick, including stopped/offscreen actors. Geometry is
## evaluated lazily for visible actors; multiple ticks retain only the last pair.
func _record_render_state(a: Dictionary) -> void:
	var previous: Variant = a.get(&"_render_previous")
	if previous == null: previous = {}
	previous.cell = a.cell
	previous.previous = a.previous
	previous.next = a.next
	previous.t = a.t
	previous.type = a.type
	previous.domain = a.domain
	previous.lane = a.get(&"lane",0)
	previous.side = a.side
	previous.reversed = a.get(&"reversed",false)
	# Reuse the already sampled current pose when it belongs to this state.
	# Offscreen/catch-up states still sample lazily when they next become visible.
	if _pose_cached(a):
		previous._cached_pose = a._pose
	else: previous.erase(&"_cached_pose")
	previous._recorded_revision = graph.revision
	a._render_previous = previous

func _lane_key(type: StringName, domain: StringName, from: Vector2i, to: Vector2i, lane: int = 0) -> int:
	return (((from.y*City.WIDTH+from.x)*City.WIDTH*City.HEIGHT+to.y*City.WIDTH+to.x)*5+(1 if type == &"pedestrian" else 2 if domain == &"rail" else 3 if domain == &"water" else 4 if domain == &"highway" else 0))*2+lane

func _following_gap(a: Dictionary, b: Dictionary) -> float:
	# Curves are shorter than the straight one-cell parameter. Include both
	# authored lengths and a buffer so buses/trucks cannot overlap compact cars.
	var length := .7
	if a.domain==&"highway":
		var segment := graph.highway_segment(a.cell,a.previous,a.next,int(a.get("lane",0)))
		length = minf(length,float(segment.get("length",length)))
	return maxf(FOLLOW_GAP,((float(a.get("length",.3))+float(b.get("length",.3)))*.5+.10)/maxf(.12,length))

## Pose-cache key for the presentation fields.
func _pose_style(a: Dictionary) -> int:
	return hash([a.type,a.domain,a.get(&"lane",0),a.side,a.get(&"reversed",false)])

func _pose_cached(a: Dictionary) -> bool:
	return a.get(&"_pose_t",-1.0) == a.t and a.get(&"_pose_revision",-1) == graph.revision and a.get(&"_pose_cell") == a.cell and a.get(&"_pose_previous") == a.previous and a.get(&"_pose_next") == a.next and a.get(&"_pose_style") == _pose_style(a)

func actor_pose(a: Dictionary) -> Transform3D:
	if a.domain == &"air": return Transform3D(Basis(Vector3.UP,float(a.air_yaw)),a.air_position)
	var style := hash([a.type,a.domain,a.get(&"lane",0),a.side,a.get(&"reversed",false)])
	if a.get(&"_pose_t",-1.0) == a.t and a.get(&"_pose_revision",-1) == graph.revision and a.get(&"_pose_cell") == a.cell and a.get(&"_pose_previous") == a.previous and a.get(&"_pose_next") == a.next and a.get(&"_pose_style") == style:
		return a._pose
	# A new interpolation phase does not change the tile's route geometry.
	# Retain the curve and its classification until a raw route/style input or
	# graph revision changes; heights are still sampled at the current phase.
	var pose_id: Variant = a.get("id")
	var saved_path: Variant = _pose_paths.get(pose_id) if pose_id != null else null
	if saved_path != null and saved_path.graph_id == graph.get_instance_id() and saved_path.revision == graph.revision and saved_path.style == style \
			and saved_path.cell == a.cell and saved_path.previous == a.previous and saved_path.next == a.next:
		return _sample_pose_path(a,saved_path,style)
	var segment := graph.highway_segment(a.cell,a.previous,a.next,int(a.get(&"lane",0))) if a.domain==&"highway" else {}
	if segment.has("radius"):
		var angle := lerpf(segment.start,segment.end,float(a.t))
		var p: Vector2 = graph.highways.curve_point(segment.anchor,segment.quarter,segment.radius,angle)
		var ahead: Vector2 = graph.highways.curve_point(segment.anchor,segment.quarter,segment.radius,angle+(.001 if segment.end>segment.start else -.001))
		var position := graph.point(a.cell,a.domain,p-Vector2(a.cell))
		var direction := graph.point(a.cell,a.domain,ahead-Vector2(a.cell))-position
		return _cache_pose(a,Transform3D(Basis.looking_at(direction.normalized(),Vector3.UP),position),style)
	var incoming := Vector2(a.cell-a.previous).normalized()
	var outgoing := Vector2(a.next-a.cell).normalized()
	var lane := .40 if a.type == &"pedestrian" else .13 if a.type in [&"road",&"highway"] else 0.0
	if a.domain==&"highway" and graph.highways.routes.has(a.cell): lane = -.22 if int(a.get(&"lane",0))==0 else .22
	if _ramp(a.cell): lane = 0.0
	# Two-edge road/rail tiles and incomplete highways are diagonal pieces. Junction turns,
	# pedestrians, boats and onramps keep their paths.
	var diagonal := false
	if a.type in [&"road",&"rail",&"highway"] and not _ramp(a.cell):
		var family := NetworkShapes.Family.HIGHWAY if a.domain==&"highway" else NetworkShapes.Family.RAIL if a.domain==&"rail" else NetworkShapes.Family.ROAD
		diagonal = CityNetworks3D.network_mask(graph.city.building.atv(a.cell),family) in [3,6,9,12]
	var side := float(a.side)
	if a.previous == a.next and a.type != &"pedestrian" and not _ramp(a.cell):
		var angle := PI * clampf(float(a.t),0,1)
		var entry := Vector2(.5,.5)-incoming*.5
		var perpendicular := Vector2(-incoming.y,incoming.x)*side
		var excursion := incoming
		if diagonal:
			var family := NetworkShapes.Family.HIGHWAY if a.domain==&"highway" else NetworkShapes.Family.RAIL if a.domain==&"rail" else NetworkShapes.Family.ROAD
			var mask := CityNetworks3D.network_mask(graph.city.building.atv(a.cell),family)
			var first: Vector2 = CityNetworks3D.PIVOTS[mask]+CityNetworks3D.BEND_START[mask]*.5
			var last: Vector2 = CityNetworks3D.PIVOTS[mask]+CityNetworks3D.BEND_END[mask]*.5
			excursion = (last-first).normalized() if entry.distance_squared_to(first)<entry.distance_squared_to(last) else (first-last).normalized()
		var offset: Vector2
		var direction: Vector2
		if a.domain == &"rail":
			# A locomotive backs out without rotating its body at a terminal.
			offset = entry+excursion*_rail_terminal_offset(float(a.t))
			direction = excursion * (-1.0 if a.get(&"reversed",false) else 1.0)
		elif a.domain == &"water":
			# A loop with distinct sides avoids the zero-tangent out-and-back cusp.
			offset = entry+incoming*(.4*sin(angle))+perpendicular*(.16*sin(2*angle)*sin(angle))
			direction = incoming*(.4*cos(angle))+perpendicular*(.16*(2*cos(2*angle)*sin(angle)+sin(2*angle)*cos(angle)))
		else:
			offset = entry+excursion*(.4*sin(angle))+perpendicular*(lane*cos(angle))
			direction = excursion*(.4*cos(angle))-perpendicular*(lane*sin(angle))
		var position := graph.point(a.cell,a.domain,offset)
		var tangent := graph.point(a.cell,a.domain,offset+direction.normalized()*.015)-position
		return _cache_pose(a,Transform3D(Basis.looking_at(tangent.normalized(),Vector3.UP),position),style)
	var start := Vector2(.5,.5)-incoming*.5 + Vector2(-incoming.y,incoming.x)*lane*side
	var end := Vector2(.5,.5)+outgoing*.5 + Vector2(-outgoing.y,outgoing.x)*lane*side
	if _ramp(a.previous): start = Vector2(.5,.5)-incoming*.5
	if _ramp(a.next): end = Vector2(.5,.5)+outgoing*.5
	var pivot := Vector2(.5,.5)+(Vector2(-incoming.y,incoming.x)+Vector2(-outgoing.y,outgoing.x))*lane*side*.5
	var path := {"graph_id":graph.get_instance_id(),"revision":graph.revision,"style":style,"cell":a.cell,"previous":a.previous,"next":a.next,
		"start":start,"end":end,"pivot":pivot,"diagonal":diagonal,"outgoing":outgoing}
	if pose_id != null:
		if not _pose_paths.has(pose_id) and _pose_paths.size() >= POSE_PATH_LIMIT: _pose_paths.clear()
		_pose_paths[pose_id] = path
	return _sample_pose_path(a,path,style)

static func _rail_terminal_offset(progress: float) -> float:
	return .35*sin(PI*clampf(progress,0,1))

func _sample_pose_path(a: Dictionary, path: Dictionary, style: int) -> Transform3D:
	var start: Vector2 = path.start
	var end: Vector2 = path.end
	var pivot: Vector2 = path.pivot
	var diagonal: bool = path.diagonal
	var outgoing: Vector2 = path.outgoing
	var t := float(a.t)
	var offset := start.lerp(end,t) if diagonal else start.lerp(pivot,t).lerp(pivot.lerp(end,t),t)
	var direction := end-start if diagonal else (pivot-start).lerp(end-pivot,t)
	if direction.length_squared() < .0001: direction = outgoing
	var position := graph.walk_point(a.cell,offset) if a.type==&"pedestrian" else graph.point(a.cell,a.domain,offset)
	var basis := Basis(Vector3.UP,atan2(-direction.x,-direction.y))
	if a.type != &"pedestrian":
		var sample_t := clampf(t+.015,0,1) if t<.985 else t-.015
		var sample_offset := start.lerp(end,sample_t) if diagonal else start.lerp(pivot,sample_t).lerp(pivot.lerp(end,sample_t),sample_t)
		var tangent := graph.point(a.cell,a.domain,sample_offset) - position
		if sample_t<t: tangent = -tangent
		if tangent.length_squared()>.000001: basis = Basis.looking_at(tangent.normalized(),Vector3.UP)
	if a.domain == &"rail" and a.get(&"reversed",false): basis = basis.rotated(basis.y,PI)
	return _cache_pose(a,Transform3D(basis,position),style)

func _cache_pose(a: Dictionary, pose: Transform3D, style: int) -> Transform3D:
	a._pose = pose
	a._pose_t = a.t
	a._pose_cell = a.cell
	a._pose_previous = a.previous
	a._pose_next = a.next
	a._pose_revision = graph.revision
	a._pose_style = style
	return pose

## On intervening frames only sample actors that already have detailed models.
## A camera jump of a tile or a turn of 30 degrees selects the new view at once.
func _select_detail(camera: Camera3D, prepared: Dictionary) -> Dictionary:
	_detail_wait -= _render_delta
	var camera_id := camera.get_instance_id() if camera != null else 0
	var pose := camera.global_transform if camera != null else Transform3D.IDENTITY
	var cut := camera_id != _detail_camera_id or pose.origin.distance_squared_to(_detail_camera_pose.origin) > 1.0 \
			or pose.basis.z.dot(_detail_camera_pose.basis.z) < cos(PI / 6.0)
	if _render_delta > 0.0 and _detail_wait > 0.000001 and detail_interval > 0.0 and not cut:
		var current := detail_manager.current()
		var states := _detail_visual_states(camera, true)
		# A selected actor may have been claimed, removed or replaced this tick.
		if states.size() == current.size():
			detail_manager.advance(states, _render_delta)
			return current
	_detail_camera_id = camera_id
	_detail_camera_pose = pose
	_detail_wait = detail_interval
	return detail_manager.update(_detail_visual_states(camera, false, -1, prepared), camera)

func _render(camera: Camera3D) -> void:
	var camera_state: Array = []
	var cache_allowed := false
	if _render_paused:
		camera_state = _camera_state(camera)
		cache_allowed = not _paused_camera_ready or camera_state == _paused_camera_state
		if not cache_allowed:
			# Panning already requires new uploads. Skip actor hashing/snapshotting
			# until a consecutive frame observes the same exact camera/display key.
			_paused_render_state.clear()
		elif not _paused_render_state.is_empty():
			# Public records may change without notification. Full equality is the
			# reuse criterion; it stops at the first difference on a change.
			if _render_state(camera) == _paused_render_state:
				statistics["render_cache_hits"] = int(statistics.get("render_cache_hits",0))+1
				return
	# Share exact target poses between detail preparation and batch rendering.
	# This table lives only for this invocation; raw edits stay live next frame.
	var prepared: Dictionary = {}
	var promoted := _select_detail(camera, prepared) if detail_manager != null else {}
	var groups: Dictionary = {}
	var visible_count := 0
	# Camera/display ownership may change between renders. Capture only for this
	# invocation; never retain projection or viewport data across input/resize.
	_render_camera = camera
	_camera_scope = camera != null
	if _camera_scope:
		_camera_position = camera.global_position
		_camera_size = camera.size
		_camera_orthographic = camera.projection == Camera3D.PROJECTION_ORTHOGONAL
		_camera_viewport_size = camera.get_viewport().get_visible_rect().size
		_camera_bounds = Rect2(Vector2(-24,-24),_camera_viewport_size+Vector2(48,48))
		_prepare_coarse_cull(camera_state if not camera_state.is_empty() else _camera_state(camera))
	var revision := graph.revision
	var weight := clampf(_accumulator/_step_interval,0,1)
	var promoted_ambient := _ambient_ids(promoted.keys())
	for a: Dictionary in actors:
		if _claims.has(a.id): continue
		if _camera_scope and _coarse_culled_cell(a.cell,a.domain,camera): continue
		var target: Transform3D = prepared[a.id] if prepared.has(a.id) else actor_pose(a)
		var previous: Variant = a.get(&"_render_previous")
		var previous_current: bool = previous != null and previous.get(&"_recorded_revision",-1) == revision
		var prior := target
		if previous_current:
			if not previous.has(&"_cached_pose"): previous._cached_pose = actor_pose(previous)
			prior = previous._cached_pose
		var from := prior if prior.origin.distance_squared_to(target.origin)<2.25 else target
		a._render_from = from
		a._render_target = target
		var pose: Transform3D = target if a.has("mod_owner") else from.interpolate_with(target,weight)
		# Different tick durations have different presentation latency. Catch up
		# from the displayed pose at a bounded rate rather than dropping that lag
		# in one frame. Pausing also pauses this brief handoff.
		var cadence: Variant = a.get(&"_cadence_pose")
		if cadence != null:
			if a.get(&"_cadence_revision",-1) == revision and a.get(&"_render_serial",-1) >= _render_serial-1 and previous_current:
				var displayed: Transform3D = cadence
				var forward := -displayed.basis.z * (-1.0 if a.domain == &"rail" and a.get(&"reversed",false) else 1.0)
				if a.domain == &"rail" and a.previous == a.next and float(a.t) > .5: forward = -forward
				var position := displayed.origin
				if (pose.origin-position).dot(forward) >= -.00001:
					position = position.move_toward(pose.origin,_render_delta*maxf(.05,float(a.speed)*1.5))
				var rotation := displayed.basis.get_rotation_quaternion()
				var target_rotation := pose.basis.get_rotation_quaternion()
				var angle := rotation.angle_to(target_rotation)
				var basis := Basis(rotation.slerp(target_rotation,minf(1.0,_render_delta*PI/maxf(.000001,angle))))
				a._cadence_pose = Transform3D(basis,position)
				a._cadence_left = maxf(0,float(a._cadence_left)-_render_delta)
				if a._cadence_left == 0 and position.distance_to(pose.origin)<.00001 and angle<.00001:
					a.erase(&"_cadence_pose")
				else: pose = a._cadence_pose
			else: a.erase(&"_cadence_pose")
		a._render_pose = pose
		a._render_serial = _render_serial
		a._render_revision = revision
		# Same predicate as _culled() inside this camera scope.
		if _camera_scope and (camera.is_position_behind(pose.origin) or not _camera_bounds.has_point(camera.unproject_position(pose.origin))): continue
		var low := _camera_scope and (_camera_size > 16.0 if _camera_orthographic else _camera_position.distance_squared_to(pose.origin) > 400.0)
		var variant := int(a.variant) if a.type == &"pedestrian" else 0
		if low: variant %= 4
		var group_key := Vector3i(_name_id(a.kind),variant,1 if low else 0)
		var group: Variant = groups.get(group_key)
		if group == null:
			group = {"name":str(a.kind)+":"+str(variant)+":"+str(low),"kind":a.kind,"variant":variant,"low":low,"poses":[],"custom":[]}
			groups[group_key] = group
		var detail_id := ""
		if a.has("mod_handle") or not a.id is int:
			detail_id = String(a.get("mod_handle","ambient:"+str(a.id)))
			if not promoted.has(detail_id): detail_id = ""
		elif promoted_ambient.has(a.id): detail_id = "ambient:"+str(a.id)
		if not detail_id.is_empty():
			promoted[detail_id].transform=pose
			# Keep the same batch slot/capacity; only this promoted slot is hidden.
			group.poses.append(Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO),pose.origin))
		else: group.poses.append(pose)
		group.custom.append(Color(float(a.get("mod_phase",_elapsed*float(a.speed)*16.0+float(a.id)*.173)),0.0 if a.stopped else 1.0,float(a.get("visual_gesture_time",0.0))/1.5,1.0 if a.get("visual_gesture","")=="wave" else 0.0))
		visible_count += 1
	var live_helicopters := {}
	for record: Dictionary in _external:
		var position: Vector3 = record.presentation_position
		var on_screen := not _claims.has(record.presentation_id) and not _culled(position,camera)
		if camera != null and record.kind == &"helicopter":
			_draw_port_helicopter(record,on_screen,live_helicopters)
			if on_screen: visible_count += 1
			continue
		if not on_screen: continue
		var low := camera != null and (_camera_size > 16.0 if _camera_orthographic else _camera_position.distance_squared_to(position) > 400)
		var group_key := Vector3i(_name_id(record.kind),0,1 if low else 0)
		var group: Variant = groups.get(group_key)
		if group == null:
			group = {"name":str(record.kind)+":0:"+str(low),"kind":record.kind,"variant":0,"low":low,"poses":[],"custom":[]}
			groups[group_key] = group
		var pose := Transform3D(record.get("presentation_basis",Basis(Vector3.UP,record.presentation_yaw)),position)
		var detail_id := "external:"+str(record.presentation_id)
		if promoted.has(detail_id):
			promoted[detail_id].transform=pose
			group.poses.append(Transform3D(Basis.IDENTITY.scaled(Vector3.ZERO),position))
		else: group.poses.append(pose)
		group.custom.append(Color(0,0,0,0))
		visible_count += 1
	for id: int in _port_helicopters.keys():
		if live_helicopters.has(id): continue
		_port_helicopters[id].free()
		_port_helicopters.erase(id)
	var drawn: Dictionary = {}
	for group: Dictionary in groups.values(): drawn[group.name] = true
	for key: String in _batches:
		if not drawn.has(key): _batches[key].multimesh.visible_instance_count = 0
	for group: Dictionary in groups.values():
		var key: String = group.name
		var instance: MultiMeshInstance3D = _batches.get(key)
		if instance == null:
			var mesh := CityTrafficCatalog.mesh_for(group.kind,group.variant,group.low)
			if mesh == null: continue
			instance = MultiMeshInstance3D.new()
			instance.name = "Traffic_"+key.replace(":","_")
			instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var batch := MultiMesh.new()
			batch.transform_format = MultiMesh.TRANSFORM_3D
			batch.use_custom_data = true
			batch.mesh = mesh
			instance.multimesh = batch
			add_child(instance)
			_batches[key] = instance
		var batch := instance.multimesh
		var poses: Array = group.poses
		var custom: Array = group.custom
		if batch.instance_count < poses.size(): batch.instance_count = maxi(16,ceili(float(poses.size())/16)*16)
		batch.visible_instance_count = poses.size()
		if detail_manager != null and not poses.is_empty():
			# Zero-scale promoted slots collapse the renderer's automatic bounds.
			# Supply bounds from all retained actor origins before visibility swaps,
			# so a restored batch slot is not culled for its first rendered frame.
			var bounds := AABB(poses[0].origin,Vector3.ZERO)
			for pose: Transform3D in poses: bounds=bounds.expand(pose.origin)
			var mesh_bounds := batch.mesh.get_aabb()
			instance.custom_aabb=bounds.grow(mesh_bounds.position.length()+mesh_bounds.size.length())
		else: instance.custom_aabb=AABB()
		for i: int in poses.size():
			batch.set_instance_transform(i,poses[i])
			batch.set_instance_custom_data(i,custom[i])
	_camera_scope = false
	_render_camera = null
	statistics["visible"] = visible_count
	if _render_paused:
		_paused_camera_ready = true
		_paused_camera_state = camera_state
		if cache_allowed:
			# Render mutates metadata/history: detach only its completed state.
			_paused_render_state = _render_state(camera).duplicate(true)

## Coarse culling depends only on a cell's constant route center for this graph
## revision and on the exact camera/display key, so each (domain, cell) verdict
## is evaluated once per key: 0 unknown, 1 kept, 2 culled.
func _prepare_coarse_cull(camera_state: Array) -> void:
	var size := _CULL_DOMAINS.size()*City.WIDTH*City.HEIGHT
	if _cull_results.size() == size and _cull_graph == graph and _cull_revision == graph.revision and camera_state == _cull_camera_state: return
	_cull_results.resize(size)
	_cull_results.fill(0)
	_cull_graph = graph
	_cull_revision = graph.revision
	_cull_camera_state = camera_state

func _coarse_culled_cell(cell: Vector2i, domain: Variant, camera: Camera3D) -> bool:
	var index: Variant = _CULL_DOMAINS.get(domain)
	if index == null or cell.x < 0 or cell.y < 0 or cell.x >= City.WIDTH or cell.y >= City.HEIGHT:
		return _coarse_culled(graph.center(cell,domain),camera)
	var slot: int = (int(index)*City.HEIGHT+cell.y)*City.WIDTH+cell.x
	var verdict := _cull_results[slot]
	if verdict == 0:
		verdict = 2 if _coarse_culled(graph.center(cell,domain),camera) else 1
		_cull_results[slot] = verdict
	return verdict == 2

## Route-structure answers are constant for one graph revision: nodes, ramps
## and neighbor lists change only together with a revision increment.
func _sync_route_cache() -> void:
	if _route_graph == graph and _route_revision == graph.revision and _route_ramps.size() == City.WIDTH*City.HEIGHT: return
	_route_graph = graph
	_route_revision = graph.revision
	_route_ramps.resize(City.WIDTH*City.HEIGHT)
	_route_ramps.fill(0)
	_route_degrees.resize(_CULL_DOMAINS.size()*City.WIDTH*City.HEIGHT)
	_route_degrees.fill(0)
	_route_neighbors.resize(_CULL_DOMAINS.size()*City.WIDTH*City.HEIGHT)
	_route_neighbors.fill(null)

## Per-cell road facts: bit 0 known, bit 1 ramp, bit 2 upper road.
func _road_facts(cell: Vector2i) -> int:
	_sync_route_cache()
	var slot := cell.y*City.WIDTH+cell.x
	var known := _route_ramps[slot]
	if known == 0:
		known = 1 | (2 if graph.is_ramp(cell) else 0) | (4 if graph.is_upper_road(cell) else 0)
		_route_ramps[slot] = known
	return known

## Whether passing previous → cell → next keeps to the one-way ramps.
func _ramp_way(previous: Vector2i, cell: Vector2i, next: Vector2i) -> bool:
	if not _ramp(previous) and not _ramp(cell) and not _ramp(next): return true
	return graph.ramp_allows(previous,cell) and graph.ramp_allows(cell,next)

func _ramp(cell: Vector2i) -> bool:
	if cell.x < 0 or cell.y < 0 or cell.x >= City.WIDTH or cell.y >= City.HEIGHT: return graph.is_ramp(cell)
	return _road_facts(cell) & 2 != 0

func _upper_road(cell: Vector2i) -> bool:
	if cell.x < 0 or cell.y < 0 or cell.x >= City.WIDTH or cell.y >= City.HEIGHT: return graph.is_upper_road(cell)
	return _road_facts(cell) & 4 != 0

## Per (domain, cell): 0 unknown, 1 absent, otherwise 2 + node degree.
func _route_node(cell: Vector2i, domain: Variant) -> int:
	var index: Variant = _CULL_DOMAINS.get(domain)
	if index == null or cell.x < 0 or cell.y < 0 or cell.x >= City.WIDTH or cell.y >= City.HEIGHT: return -1
	_sync_route_cache()
	var slot: int = (int(index)*City.HEIGHT+cell.y)*City.WIDTH+cell.x
	var known := _route_degrees[slot]
	if known == 0:
		known = 2+graph.degree(cell,domain) if graph.has_cell(cell,domain) else 1
		_route_degrees[slot] = known
	return known

func _route_degree(cell: Vector2i, domain: Variant) -> int:
	var node := _route_node(cell,domain)
	if node < 0: return graph.degree(cell,domain)
	return node-2 if node >= 2 else 0

func _route_has(cell: Vector2i, domain: Variant) -> bool:
	var node := _route_node(cell,domain)
	if node < 0: return graph.has_cell(cell,domain)
	return node >= 2

## Read-only membership test equal to traffic_choices(...).has(next). Ordinary
## cells reuse their revision's neighbor list instead of copying it per call.
func _choice_continues(cell: Vector2i, domain: Variant, previous: Vector2i, lane: int, next: Variant) -> bool:
	var index: Variant = _CULL_DOMAINS.get(domain)
	if index == null or domain == &"highway" or cell.x < 0 or cell.y < 0 or cell.x >= City.WIDTH or cell.y >= City.HEIGHT:
		return graph.traffic_choices(cell,domain,previous,lane).has(next)
	if not _neighbor_list(cell,domain).has(next): return false
	# Ramps carry traffic one way (CityTrafficGraph.ramp_flow).
	return (not _ramp(cell) and not _ramp(next)) or graph.ramp_allows(cell,next)

## graph.neighbors(cell, domain), shared for this revision. Read only.
func _neighbor_list(cell: Vector2i, domain: Variant) -> Array:
	var index: Variant = _CULL_DOMAINS.get(domain)
	if index == null or cell.x < 0 or cell.y < 0 or cell.x >= City.WIDTH or cell.y >= City.HEIGHT:
		return graph.neighbors(cell,domain)
	_sync_route_cache()
	var slot: int = (int(index)*City.HEIGHT+cell.y)*City.WIDTH+cell.x
	var list: Variant = _route_neighbors[slot]
	if list == null:
		list = graph.neighbors(cell,domain)
		_route_neighbors[slot] = list
	return list

## Stable small integer for a StringName, used in allocation-free group keys.
static func _name_id(value: StringName) -> int:
	var id: Variant = _name_ids.get(value)
	if id == null:
		id = _name_ids.size()
		_name_ids[value] = id
	return id

func _camera_state(camera: Camera3D) -> Array:
	if camera == null: return []
	return [camera.global_transform,camera.get_camera_transform(),camera.projection,
		camera.size,camera.fov,camera.near,camera.far,camera.keep_aspect,camera.frustum_offset,
		camera.h_offset,camera.v_offset,camera.get_viewport().get_instance_id(),
		camera.get_viewport().get_visible_rect()]

func _draw_port_helicopter(record: Dictionary, on_screen: bool, live: Dictionary) -> void:
	var id: int = record.presentation_id
	var visual: ExploreActorVisual = _port_helicopters.get(id)
	if visual == null:
		if not on_screen: return
		visual = CityTrafficCatalog.make_nearby_visual(&"helicopter")
		add_child(visual)
		_port_helicopters[id] = visual
	live[id] = true
	visual.visible = on_screen
	if on_screen:
		visual.transform = Transform3D(record.presentation_basis,record.presentation_position)
		visual.advance_visual(_render_delta)


func _render_state(camera: Camera3D) -> Array:
	return [actors,_external,_claims,graph.revision,_elapsed,_accumulator,_step_interval,
		_render_delta,_render_serial,_camera_state(camera)]

func _coarse_culled(point: Vector3, camera: Camera3D) -> bool:
	if camera == null: return false
	var distance := point.distance_to(_camera_position if _camera_scope and camera == _render_camera else camera.global_position)
	if distance<1.5: return false
	if camera.is_position_behind(point): return true
	var size: Vector2 = _camera_viewport_size if _camera_scope and camera == _render_camera else camera.get_viewport().get_visible_rect().size
	var orthographic: bool = _camera_orthographic if _camera_scope and camera == _render_camera else camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var radius := size.y*1.5/((_camera_size if _camera_scope and camera == _render_camera else camera.size) if orthographic else distance)
	var margin := Vector2.ONE*maxf(24,radius)
	return not Rect2(-margin,size+margin*2).has_point(camera.unproject_position(point))

func _culled(point: Vector3, camera: Camera3D) -> bool:
	if camera == null: return false
	if camera.is_position_behind(point): return true
	var screen := camera.unproject_position(point)
	var bounds: Rect2 = _camera_bounds if _camera_scope and camera == _render_camera else Rect2(Vector2(-24,-24),camera.get_viewport().get_visible_rect().size+Vector2(48,48))
	return not bounds.has_point(screen)

func claim_nearby_vehicle(position: Vector3, max_distance: float = 2.0) -> Dictionary:
	var best := nearest_drivable_vehicle(position,max_distance)
	if not best.is_empty(): _claims[best.id] = true
	return best

func nearest_drivable_vehicle(position: Vector3, max_distance: float = .65) -> Dictionary:
	var best: Dictionary = {}
	var distance := max_distance*max_distance
	for a: Dictionary in actors:
		if _claims.has(a.id) or not CityTrafficCatalog.is_drivable(a.kind): continue
		var pose := actor_pose(a)
		var d := pose.origin.distance_squared_to(position)
		if d <= distance:
			distance = d
			best = {"id":a.id,"kind":a.kind,"position":pose.origin,"yaw":pose.basis.get_euler().y}
	for record: Dictionary in _external:
		if _claims.has(record.presentation_id) or not CityTrafficCatalog.is_drivable(record.kind): continue
		var d: float = record.presentation_position.distance_squared_to(position)
		if d <= distance:
			distance = d
			best = {"id":record.presentation_id,"kind":record.kind,"position":record.presentation_position,"yaw":record.presentation_yaw}
	return best

## Claim one specific unclaimed drivable vehicle by its id, as returned by
## nearest_vehicle_by_body. Same record as claim_nearby_vehicle.
func claim_vehicle(id: int) -> Dictionary:
	if _claims.has(id): return {}
	for a: Dictionary in actors:
		if a.id != id or not CityTrafficCatalog.is_drivable(a.kind): continue
		var pose := actor_pose(a)
		_claims[id] = true
		return {"id":a.id,"kind":a.kind,"position":pose.origin,"yaw":pose.basis.get_euler().y}
	for record: Dictionary in _external:
		if record.presentation_id != id or not CityTrafficCatalog.is_drivable(record.kind): continue
		_claims[id] = true
		return {"id":record.presentation_id,"kind":record.kind,"position":record.presentation_position,"yaw":record.presentation_yaw}
	return {}

## The nearest unclaimed drivable vehicle a walker standing at `feet` can
## reach: the gap is measured to the vehicle's own body, not its centre (see
## ExploreActorProfile.reach_gap), so a bus and a compact are judged alike.
## Scripted vehicles that do not allow entry are skipped. {} when none is
## within `reach`; otherwise the claim fields plus "gap" and "mod".
func nearest_vehicle_by_body(feet: Vector3, reach: float) -> Dictionary:
	var best: Dictionary = {}
	if not feet.is_finite(): return best
	var gap := reach
	var scan := reach+1.5
	for a: Dictionary in actors:
		# The cheap tile bound first; it rejects nearly the whole city.
		if a.domain != &"air":
			var cell: Vector2i = a.cell
			if absf(cell.x+.5-feet.x) > scan or absf(cell.y+.5-feet.z) > scan: continue
		if _claims.has(a.id) or not CityTrafficCatalog.is_drivable(a.kind): continue
		if a.has("mod_owner") and not a.get("mod_enterable",false): continue
		var pose := actor_pose(a)
		var d := ExploreActorProfile.reach_gap(feet,pose,body_bounds(a.kind))
		if d <= gap:
			gap = d
			best = {"id":a.id,"kind":a.kind,"position":pose.origin,"yaw":pose.basis.get_euler().y,"gap":d,"mod":a.has("mod_owner")}
	for record: Dictionary in _external:
		if _claims.has(record.presentation_id) or not CityTrafficCatalog.is_drivable(record.kind): continue
		var pose := Transform3D(Basis(Vector3.UP,float(record.presentation_yaw)),record.presentation_position)
		var d := ExploreActorProfile.reach_gap(feet,pose,body_bounds(record.kind))
		if d <= gap:
			gap = d
			best = {"id":record.presentation_id,"kind":record.kind,"position":record.presentation_position,"yaw":record.presentation_yaw,"gap":d,"mod":false}
	return best

## Authored body envelope at feet/waterline for a traffic kind or pedestrian.
static func body_bounds(kind: StringName) -> AABB:
	var bounds: Variant = _body_bounds.get(kind)
	if bounds == null:
		bounds = CityTrafficCatalog.visual_bounds(kind)
		_body_bounds[kind] = bounds
	return bounds

## Ground actors near `center` that Explore gives physical bodies: every
## unclaimed vehicle, boat, train and pedestrian at its displayed pose,
## nearest first, at most `limit`. Aircraft fly above the streets and are
## left out. Entries are {"key", "kind", "pose"}.
func collision_candidates(center: Vector3, radius: float, limit: int) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if not center.is_finite(): return found
	var reach := radius*radius
	var bound := radius+1.5
	for a: Dictionary in actors:
		if a.domain == &"air": continue
		var cell: Vector2i = a.cell
		if absf(cell.x+.5-center.x) > bound or absf(cell.y+.5-center.z) > bound: continue
		if _claims.has(a.id): continue
		var pose := actor_pose(a)
		var d := Vector2(pose.origin.x-center.x,pose.origin.z-center.z).length_squared()
		if d <= reach: found.append({"key":"a:"+str(a.id),"kind":a.kind,"pose":pose,"distance":d})
	for record: Dictionary in _external:
		if _claims.has(record.presentation_id) or CityTrafficCatalog.domain(record.kind) == &"air": continue
		var at: Vector3 = record.presentation_position
		var d := Vector2(at.x-center.x,at.z-center.z).length_squared()
		if d <= reach: found.append({"key":"x:"+str(record.presentation_id),"kind":record.kind,"pose":Transform3D(Basis(Vector3.UP,float(record.presentation_yaw)),at),"distance":d})
	if found.size() > limit:
		found.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return float(x.distance) < float(y.distance))
		found.resize(limit)
	return found

## A scripted actor whose route runs through an Explore actor parked in its
## lane replans around it rather than waiting behind it. Route cells beyond the
## next one (which the actor is already committed to) are probed in the
## actor's own lane; ExploreActorRegistry turns the flag into a route query that
## leaves those cells out. With no other way round, the old route stands and the
## actor stops short as before. Retried at most every REROUTE_RETRY seconds.
const REROUTE_LOOKAHEAD := 3
const REROUTE_RETRY := 3.0
func _plan_around_obstacles(a: Dictionary, delta: float) -> void:
	a["mod_reroute_cooldown"] = maxf(0.0,float(a.get("mod_reroute_cooldown",0.0))-delta)
	if _explore_obstacles.is_empty() or a.has("mod_reroute_due") or a.get("mod_reroute_pending",false) or float(a.mod_reroute_cooldown) > 0: return
	var route: Array = a.get("mod_route",[])
	var first := int(a.get("mod_route_index",0))+1
	# The destination cell is never avoided: there is nowhere else to arrive.
	var last := mini(first+REROUTE_LOOKAHEAD,route.size()-1)
	if first >= last: return
	var center := Vector2(a.cell)+Vector2(.5,.5)
	var near := false
	for obstacle: Dictionary in _explore_obstacles:
		var at: Vector3 = obstacle.transform.origin
		if absf(at.x-center.x) <= REROUTE_LOOKAHEAD+2 and absf(at.z-center.y) <= REROUTE_LOOKAHEAD+2:
			near = true
			break
	if not near: return
	var bounds := body_bounds(a.kind)
	var half := bounds.size*.5+Vector3.ONE*YIELD_GAP
	var offset := Transform3D(Basis.IDENTITY,bounds.get_center())
	var blocked: Array[Vector2i] = []
	for k in range(first,last):
		if not graph.has_cell(route[k],a.domain): break
		var probe := a.duplicate()
		probe.cell = route[k]
		probe.previous = route[k-1]
		probe.next = route[k+1]
		var hit := false
		for t in [.2,.5,.8]:
			probe.t = t
			var pose := actor_pose(probe)*offset
			for obstacle: Dictionary in _explore_obstacles:
				if boxes_overlap(pose,half,obstacle.transform,obstacle.half):
					hit = true
					break
			if hit: break
		if hit: blocked.append(route[k])
	if blocked.is_empty(): return
	a["mod_reroute_due"] = blocked
	a["mod_reroute_cooldown"] = REROUTE_RETRY

func set_explore_obstacles(obstacles: Array[Dictionary]) -> void:
	_explore_obstacles = obstacles

## True when `a`, YIELD_GAP plus this tick's travel further along its path,
## would run into an Explore actor's box. An actor it already overlaps (one
## spawned or released on top of it) does not hold it, which could never
## clear; their solid bodies separate them instead.
func _yields_to_obstacle(a: Dictionary, speed: float, delta: float) -> bool:
	var center := Vector2(a.cell)+Vector2(.5,.5)
	var near := false
	for obstacle: Dictionary in _explore_obstacles:
		var at: Vector3 = obstacle.transform.origin
		if absf(at.x-center.x) <= YIELD_SCAN and absf(at.z-center.y) <= YIELD_SCAN:
			near = true
			break
	if not near: return false
	var bounds := body_bounds(a.kind)
	var half := bounds.size*.5
	var offset := Transform3D(Basis.IDENTITY,bounds.get_center())
	var current := actor_pose(a)*offset
	var length := 1.0
	if a.domain == &"highway":
		length = maxf(.12,float(graph.highway_segment(a.cell,a.previous,a.next,int(a.get(&"lane",0))).get("length",1.0)))
	var ahead_t := minf(float(a.t)+(YIELD_GAP+speed*delta)/length,1.0)
	if ahead_t <= float(a.t): return false
	var probe := a.duplicate()
	probe.t = ahead_t
	var ahead := actor_pose(probe)*offset
	for obstacle: Dictionary in _explore_obstacles:
		if boxes_overlap(ahead,half,obstacle.transform,obstacle.half) and not boxes_overlap(current,half,obstacle.transform,obstacle.half): return true
	return false

## Separating-axis test for two oriented boxes given their centre poses and
## half extents. Touching boxes count as overlapping.
static func boxes_overlap(a: Transform3D, a_half: Vector3, b: Transform3D, b_half: Vector3) -> bool:
	var axes_a: Array[Vector3] = [a.basis.x.normalized(),a.basis.y.normalized(),a.basis.z.normalized()]
	var axes_b: Array[Vector3] = [b.basis.x.normalized(),b.basis.y.normalized(),b.basis.z.normalized()]
	var axes: Array[Vector3] = axes_a+axes_b
	for i: int in 3:
		for j: int in 3:
			var cross := axes_a[i].cross(axes_b[j])
			if cross.length_squared() > .000001: axes.append(cross.normalized())
	var offset := b.origin-a.origin
	for axis: Vector3 in axes:
		var ra := a_half.x*absf(axis.dot(axes_a[0]))+a_half.y*absf(axis.dot(axes_a[1]))+a_half.z*absf(axis.dot(axes_a[2]))
		var rb := b_half.x*absf(axis.dot(axes_b[0]))+b_half.y*absf(axis.dot(axes_b[1]))+b_half.z*absf(axis.dot(axes_b[2]))
		if absf(offset.dot(axis)) > ra+rb: return false
	return true

## Return a claimed vehicle to traffic. With its heading, a vehicle left on
## one of the cell's traffic paths resumes exactly there; otherwise it joins
## the nearest path at the middle of the cell.
func release_vehicle(claim: Dictionary, position: Vector3, yaw: float = INF) -> void:
	var id := int(claim.get("id",-1))
	_detail_wait = 0.0
	_claims.erase(id)
	for i: int in actors.size():
		if actors[i].id != id: continue
		var a: Dictionary = actors[i]
		var cell := graph.nearest_cell(position,a.domain,1.5)
		if cell == CityTrafficGraph.INVALID: actors.remove_at(i); return
		var choices := graph.neighbors(cell,a.domain)
		if choices.is_empty(): actors.remove_at(i); return
		a.cell = cell
		a.previous = choices[0]
		a.next = choices.back()
		if a.domain != &"rail" and a.domain != &"water" and not _ramp_way(a.previous,cell,a.next) and _ramp_way(a.next,cell,a.previous):
			a.previous = choices.back()
			a.next = choices[0]
		if a.domain==&"highway" and graph.highways.routes.has(cell):
			var segments: Array = graph.highways.segments(cell,CityTrafficGraph.INVALID,int(a.get("lane",0)))
			var found := false
			for segment: Dictionary in segments:
				if choices.has(segment.previous) and choices.has(segment.next):
					a.previous = segment.previous
					a.next = segment.next
					found = true
					break
			if not found: actors.remove_at(i); return
		a.t = .5
		if a.domain!=&"highway" or not graph.highways.routes.has(cell): _fit_release(a,choices,position,yaw)
		a.erase("_render_previous")
		a.erase("_cadence_pose")
		a.erase("_render_pose")
		return

## Largest gap between a released vehicle and the fitted traffic path; further
## away (a car parked across the road, say) it joins the default path instead.
const RELEASE_FIT := .02

## Place a released record on the cell path and progress that reproduce its
## actual position and heading, keeping the default placement when none does.
func _fit_release(a: Dictionary, choices: Array, position: Vector3, yaw: float) -> void:
	if not is_finite(yaw) or not position.is_finite(): return
	var forward := Basis(Vector3.UP,yaw)*Vector3.FORWARD
	var fallback := [a.previous,a.next,a.t,a.get(&"reversed",false)]
	var best := [INF,a.previous,a.next,a.t]
	a.reversed = false
	for previous: Vector2i in choices:
		for next: Vector2i in choices:
			if previous == next and choices.size()>1: continue
			a.previous = previous
			a.next = next
			var low := 0.0
			var high := 1.0
			# A coarse scan, then a narrowing search around the closest sample.
			for pass_index: int in 3:
				var steps := 16
				var closest := INF
				var at := low
				for index: int in steps+1:
					var t := lerpf(low,high,float(index)/steps)
					a.t = t
					var pose := actor_pose(a)
					if (-pose.basis.z).dot(forward)<.9: continue
					var gap := Vector2(pose.origin.x-position.x,pose.origin.z-position.z).length()
					if gap<closest:
						closest = gap
						at = t
				if closest == INF: break
				var span := (high-low)/steps
				low = maxf(0,at-span)
				high = minf(1,at+span)
				if pass_index == 2 and closest<best[0]: best = [closest,previous,next,at]
	if best[0]<=RELEASE_FIT:
		a.previous = best[1]
		a.next = best[2]
		a.t = best[3]
		return
	a.previous = fallback[0]
	a.next = fallback[1]
	a.t = fallback[2]
	a.reversed = fallback[3]

## A route from the nearest cell. Given the vehicle's `forward` direction, the
## route instead starts at `near_position` itself and runs the way it faces.
func get_drive_route(kind: StringName, near_position: Vector3, forward: Vector3 = Vector3.ZERO) -> Dictionary:
	graph.refresh()
	var domain := CityTrafficCatalog.domain(kind)
	var cell := graph.nearest_cell(near_position,domain,8)
	if domain == &"road":
		var upper := graph.nearest_cell(near_position,&"highway",8)
		if upper != CityTrafficGraph.INVALID and (cell == CityTrafficGraph.INVALID or graph.point(upper,&"highway").distance_squared_to(near_position)<graph.point(cell,&"road").distance_squared_to(near_position)):
			domain = &"highway"
			cell = upper
	if cell == CityTrafficGraph.INVALID: return {}
	var points: Array[Vector3] = []
	var cells: Array[Vector2i] = []
	var previous := CityTrafficGraph.INVALID
	var heading := Vector2(forward.x,forward.z)
	if heading.length_squared()>.000001:
		heading = heading.normalized()
		var here := Vector2i(floori(near_position.x),floori(near_position.z))
		if not graph.has_cell(here,domain): return {}
		var ahead := CityTrafficGraph.INVALID
		var best := .3
		for next: Vector2i in graph.neighbors(here,domain):
			var along := Vector2(next-here).normalized().dot(heading)
			if along>best:
				best = along
				ahead = next
		if ahead == CityTrafficGraph.INVALID: return {}
		cells.append(here)
		points.append(near_position)
		var center := graph.point(here,domain)
		if Vector2(center.x-near_position.x,center.z-near_position.z).dot(heading)>.02: points.append(center)
		previous = here
		cell = ahead
	for i: int in 128:
		if cells.has(cell): break
		cells.append(cell)
		points.append(graph.point(cell,domain))
		var choices := graph.traffic_choices(cell,domain,previous,1 if graph.is_ramp(previous) else 0)
		choices.erase(previous)
		if choices.is_empty(): break
		previous = cell
		cell = choices[0]
	return {"points":points,"cells":cells,"domain":domain,"revision":graph.revision}

## Owned records share ambient geometry, occupancy and batching. Only this entry
## advances their separate active-Explore clock; ordinary advance never does.
func advance_owned(delta: float) -> void:
	# Empty scripted populations need no ambient occupancy/junction rebuild.
	# Keep clock pruning after removal; the paused render key tracks membership.
	var has_owned := false
	for actor: Dictionary in actors:
		if actor.has("mod_owner"):
			has_owned = true
			break
	var left := maxf(0,delta)
	while left > .000001:
		var amount := minf(STEP,left)
		if has_owned: _step_clock(amount,true)
		_advance_detail_clock(amount,true)
		left -= amount
	if not has_owned:
		var empty_states: Array[Dictionary] = []
		if detail_manager != null: detail_manager.advance(empty_states,delta)
		return
	if detail_manager!=null: detail_manager.advance(_detail_visual_states(null,true,1),delta)
	_render_serial += 1
	_paused_camera_ready = false
	_paused_render_state.clear()

## Free one shared slot for a scripted actor when the ambient crowd fills the
## pedestrian or vehicle budget: the unclaimed ambient pedestrian (or street
## vehicle) furthest from `near` leaves traffic. The total stays within the
## budget, and ambient admission does not refill a slot a scripted actor uses.
## False when no such ambient actor exists.
func make_room(pedestrian: bool, near: Vector3) -> bool:
	if not near.is_finite(): return false
	var center := Vector2(near.x,near.z)
	var farthest := -1
	var distance := -1.0
	for i: int in actors.size():
		var a: Dictionary = actors[i]
		if a.has("mod_owner") or _claims.has(a.id): continue
		if pedestrian != (a.type == &"pedestrian"): continue
		if not pedestrian and a.type != &"road" and a.type != &"highway": continue
		var d := (Vector2(a.cell)+Vector2(.5,.5)).distance_squared_to(center)
		if d >= distance:
			distance = d
			farthest = i
	if farthest < 0: return false
	actors.remove_at(farthest)
	return true

func owned_spawn(owner: String, kind: StringName, cell: Vector2i, variant: int, air_position: Vector3 = Vector3.INF, air_world: CityTraversalWorld3D = null) -> Dictionary:
	var domain := CityTrafficCatalog.domain(kind)
	if domain == &"air" and (not ExploreAirWaypoints.clear_segment(air_world,kind,air_position,air_position) or not ExploreAirWaypoints.separated(self,kind,-1,air_position,air_position)): return {}
	if domain != &"air" and (not graph.has_cell(cell,domain) or (kind == &"pedestrian" and not graph.allows_pedestrians(cell))): return {}
	var people := 0
	var vehicles := 0
	var owned := 0
	for actor in actors:
		if actor.type == &"pedestrian": people += 1
		else: vehicles += 1
		if actor.has("mod_owner"): owned += 1
	if owned >= 64 or (people >= MAX_PEDESTRIANS if kind == &"pedestrian" else vehicles >= MAX_VEHICLES): return {}
	var choices: Array[Vector2i] = []
	if domain == &"air": choices.append(cell)
	else: choices.assign(graph.neighbors(cell,domain))
	if kind == &"pedestrian": choices = choices.filter(func(next: Vector2i) -> bool: return graph.allows_pedestrians(next))
	if domain == &"rail": choices = choices.filter(func(next: Vector2i) -> bool: return not _reserved_rail.has(next))
	if choices.is_empty() or (domain == &"rail" and _reserved_rail.has(cell)): return {}
	var next: Vector2i = choices[0]
	var previous: Vector2i = choices.back()
	if domain in [&"road",&"highway"] and not _ramp_way(previous,cell,next) and _ramp_way(next,cell,previous):
		next = choices.back()
		previous = choices[0]
	for actor in actors:
		if domain != &"air" and actor.cell == cell and actor.type == (&"pedestrian" if kind == &"pedestrian" else domain) and absf(float(actor.t)-.5) < FOLLOW_GAP: return {}
	var record := {"id":_next_id,"type":&"pedestrian" if kind == &"pedestrian" else domain,"kind":kind,"domain":domain,"cell":cell,"previous":previous,"next":next,"lane":0,"t":.5,"variant":variant,"turns":0,"side":1.0,"speed":.09 if kind == &"pedestrian" else .6 if domain == &"water" else 1.2 if domain == &"rail" else 1.05,"length":CityTrafficCatalog.dimensions(kind).z,"stopped":true,"mod_owner":owner,"mod_hold":true,"mod_phase":0.0}
	if domain == &"air":
		record["air_position"] = air_position
		record["air_yaw"] = 0.0
		record["air_world"] = air_world
		record["air_revision"] = air_world.revision
	_next_id += 1
	actors.append(record)
	_detail_wait = 0.0
	return record

func owned_remove(id: int) -> void:
	for index in range(actors.size()-1,-1,-1):
		if actors[index].id == id and actors[index].has("mod_owner") and not _claims.has(id): actors.remove_at(index)

## Explore alone allocates nearby detail; the traffic owner keeps ambient time,
## and advance_owned keeps scripted time. Neither path changes motion rules.
func set_detail_enabled(enabled: bool) -> void:
	_detail_wait = 0.0
	_detail_clocks.clear()
	if detail_manager != null:
		detail_manager.clear()
		detail_manager=null
	if enabled:
		detail_manager=ExploreActorDetailManager.new()
		detail_manager.bind(self)
	_paused_render_state.clear()
	_paused_camera_ready=false

func _record_detail_distance(id: int, advanced: float) -> void:
	if detail_manager==null: return
	if not _detail_clocks.has(id):
		_detail_clocks[id]={"time":0.0,"distance":0.0}
	var clock: Dictionary=_detail_clocks[id]
	clock.distance+=advanced

func _advance_detail_clock(delta: float, owned: bool) -> void:
	if detail_manager==null: return
	var live: Dictionary={}
	for actor in actors:
		live[actor.id]=true
		if actor.has("mod_owner")!=owned or _claims.has(actor.id): continue
		if not _detail_clocks.has(actor.id):
			_detail_clocks[actor.id]={"time":0.0,"distance":0.0}
		var clock: Dictionary=_detail_clocks[actor.id]
		clock.time+=delta
	for id in _detail_clocks.keys():
		if not live.has(id): _detail_clocks.erase(id)

## Copied host-only records. No engine object crosses the Lua boundary.
func visual_states(owner_filter: int = -1) -> Array[Dictionary]:
	var result: Array[Dictionary]=[]
	for actor in actors:
		if _claims.has(actor.id): continue
		if owner_filter>=0 and actor.has("mod_owner")!=(owner_filter==1): continue
		result.append(_visual_state(actor))
	return result

## State sampling for the bounded detail pool only. Public visual_states remains
## exhaustive; owner clocks/distance still advance for every live actor.
func _detail_visual_states(camera: Camera3D, selected_only: bool = false, owner_filter: int = -1, prepared: Variant = null) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if selected_only and (detail_manager == null or detail_manager.is_empty()): return result
	if not selected_only and (not is_instance_valid(camera) or not is_visible_in_tree()): return result
	var camera_position := camera.global_position if not selected_only else Vector3.ZERO
	var radii: Dictionary = {}
	# Exact selection test for prepared poses: states update() would reject
	# under either radius are not built (most of a street's broad candidates).
	var frustum: Array[Plane] = []
	if not selected_only and prepared != null: frustum = camera.get_frustum()
	var selected_radii: Dictionary = {}
	# Selected ambient actors by number; no per-actor id string is built.
	var selected_ambient: Dictionary = _ambient_ids(detail_manager.selected_ids()) if selected_only else {}
	for actor: Dictionary in actors:
		if _claims.has(actor.id): continue
		if owner_filter>=0 and actor.has("mod_owner")!=(owner_filter==1): continue
		if selected_only:
			if actor.has("mod_handle") or not actor.id is int:
				if not detail_manager.contains(String(actor.get("mod_handle","ambient:"+str(actor.id)))): continue
			elif not selected_ambient.has(actor.id): continue
		else:
			if not radii.has(actor.kind): radii[actor.kind] = ExploreActorDetailManager.detail_radius(actor.kind,camera,true,true)
			if not _detail_may_be_near(actor,camera_position,radii[actor.kind]): continue
		if prepared == null:
			result.append(_visual_state(actor))
		else:
			var pose := actor_pose(actor)
			prepared[actor.id] = pose
			if not frustum.is_empty():
				var kind := StringName(String(actor.kind))
				if not selected_radii.has(kind): selected_radii[kind] = ExploreActorDetailManager.detail_radius(kind,camera,true)
				if not ExploreActorDetailManager.may_select(kind,pose.origin,pose.basis.get_euler().y,camera,frustum,selected_radii[kind]): continue
			result.append(_visual_state(actor,pose))
	if owner_filter == -1:
		for record: Dictionary in _external:
			if record.kind == &"helicopter" or _claims.has(record.presentation_id): continue
			var point: Vector3=record.presentation_position
			var kind := StringName(record.kind)
			var id := "external:"+str(record.presentation_id)
			if selected_only:
				if not detail_manager.contains(id): continue
			else:
				if not radii.has(kind): radii[kind] = ExploreActorDetailManager.detail_radius(kind,camera,true,true)
				var radius: float = radii[kind]
				if camera_position.distance_squared_to(point)>radius*radius: continue
			result.append({"id":id,"kind":String(record.kind),"variant":0,"position":point,"yaw":float(record.presentation_yaw),"speed":0.0,"steering":0.0,"airborne":CityTrafficCatalog.domain(record.kind)==&"air","phase":0.0,"visual_time":_elapsed})
	return result

## The actor numbers of "ambient:<id>" detail ids, written exactly as
## "ambient:"+str(id) writes them, so membership matches the string test.
static func _ambient_ids(detail_ids: Array) -> Dictionary:
	var ids: Dictionary = {}
	for id: String in detail_ids:
		if id.begins_with("ambient:"):
			var number := id.substr(8)
			if number.is_valid_int() and str(number.to_int()) == number: ids[number.to_int()] = true
	return ids

func _detail_may_be_near(actor: Dictionary, camera_position: Vector3, radius: float = -1.0) -> bool:
	if radius < 0.0: radius = ExploreActorDetailManager.EXIT if actor.kind==&"pedestrian" else ExploreActorDetailManager.VEHICLE_EXIT
	if actor.domain == &"air":
		return camera_position.distance_squared_to(actor.air_position) <= radius*radius
	# Highway curves use authored anchors/radii; unusual extrapolated records
	# retain exact evaluation too. Never assume they fit an ordinary tile.
	if actor.domain == &"highway" or not is_finite(float(actor.t)) or not is_finite(float(actor.side)) or float(actor.t)<0.0 or float(actor.t)>1.0: return true
	# Straight/turn/terminal and ramp ground poses stay within this square
	# around the cell center (including arbitrary public side values). Ignore
	# altitude here: a height/slope/bridge cannot create a false rejection.
	var margin := radius + 2.0 + .4*absf(float(actor.side))
	var center := Vector2(actor.cell) + Vector2(.5,.5)
	var camera_xz := Vector2(camera_position.x,camera_position.z)
	return absf(center.x-camera_xz.x)<=margin and absf(center.y-camera_xz.y)<=margin

func _visual_state(actor: Dictionary, prepared_pose: Variant = null) -> Dictionary:
	var pose: Transform3D = actor_pose(actor) if prepared_pose == null else prepared_pose
	return {"id":String(actor.get("mod_handle","ambient:"+str(actor.id))),"kind":String(actor.kind),"variant":int(actor.variant),"position":pose.origin,"yaw":pose.basis.get_euler().y,"speed":0.0 if actor.stopped else float(actor.speed),"steering":0.0,"airborne":actor.domain==&"air","phase":float(actor.get("mod_phase",_elapsed*float(actor.speed)*16.0+float(actor.id)*.173)),"visual_time":float(_detail_clocks.get(actor.id,{}).get("time",0.0)),"distance":float(_detail_clocks.get(actor.id,{}).get("distance",0.0)),"gesture":String(actor.get("visual_gesture","")),"gesture_time":float(actor.get("visual_gesture_time",0.0))}

## Ambient pedestrians within `radius` (horizontally) of `center` that
## Explore's slapstick weapons may strike: unclaimed and not scripted by a
## mod, at their displayed pose. Entries are {"id","variant","pose"}.
func pedestrian_targets(center: Vector3, radius: float) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if not center.is_finite() or not is_finite(radius): return found
	var reach := radius*radius
	for a: Dictionary in actors:
		if a.type != &"pedestrian" or _claims.has(a.id) or a.has("mod_owner"): continue
		var cell: Vector2i = a.cell
		if absf(cell.x+.5-center.x) > radius+1.0 or absf(cell.y+.5-center.z) > radius+1.0: continue
		var pose := actor_pose(a)
		if Vector2(pose.origin.x-center.x,pose.origin.z-center.z).length_squared() <= reach:
			found.append({"id":a.id,"variant":int(a.variant),"pose":pose})
	return found

## Hold an ambient pedestrian out of the crowd while Explore shows it in
## pieces: it stops where it stands and has no visual or physical body until
## restore_pedestrian. False when no such free pedestrian exists.
func knock_pedestrian(id: int) -> bool:
	if _claims.has(id): return false
	for a: Dictionary in actors:
		if a.id != id or a.type != &"pedestrian" or a.has("mod_owner"): continue
		_claims[id] = true
		return true
	return false

func is_knocked(id: int) -> bool:
	if not _claims.has(id): return false
	for a: Dictionary in actors:
		if a.id == id: return a.type == &"pedestrian"
	return false

## Where a knocked pedestrian stands, or a non-finite transform when it is gone.
func knocked_pose(id: int) -> Transform3D:
	for a: Dictionary in actors:
		if a.id == id and a.type == &"pedestrian": return actor_pose(a)
	return Transform3D(Basis.IDENTITY,Vector3.INF)

## Return a knocked pedestrian to the crowd exactly where it stopped.
## A vehicle claim with the same id is never released here.
func restore_pedestrian(id: int) -> void:
	if not _claims.has(id): return
	for a: Dictionary in actors:
		if a.id != id: continue
		if a.type != &"pedestrian": return
		_claims.erase(id)
		_detail_wait = 0.0
		a.erase("_render_previous")
		a.erase("_cadence_pose")
		a.erase("_render_pose")
		return
