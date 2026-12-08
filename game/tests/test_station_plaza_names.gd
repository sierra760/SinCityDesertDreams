# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A subway entrance stands on a plaza that is open on every side. Its
## automatic name comes from the streets a pedestrian can reach from that
## plaza: through the tile the entrance faces first, and through the plaza's
## other sides when the facing tile leads to no named street.
extends "res://tests/exploration/async_test_case.gd"
const Fixtures := preload("res://tests/fixtures/street_names_fixtures.gd")
const Service := preload("res://scripts/core/naming/street_naming_service.gd")
const Access := preload("res://scripts/core/naming/station_street_access.gd")
const Resolver := preload("res://scripts/core/naming/station_name_resolver.gd")
const CITIES := "res://assets/cities"
const ANCHOR := Vector2i(10,10)
## An ordinary one-tile developed lot.
const LOT := 112

class SnapshotView extends CityView3D:
	var snapshot_chunks: Array[Dictionary] = []
	var snapshot_networks: Dictionary = {}
	func traversal_snapshot() -> Dictionary:
		return {"chunks":snapshot_chunks,"networks":snapshot_networks,"revision":_geometry_revision,"city":city}

## Bind naming as the game does when it opens a city: the decoder's own
## topology when a file supplied one, a fresh projection otherwise.
func _bound(city: City, topology: StreetTopology = null) -> Dictionary:
	if topology==null:
		topology = StreetTopology.new()
		topology.rebuild(city)
	var service := Service.new()
	service.set_station_allocator(Resolver.reconcile)
	var result := service.bind_city(city,topology)
	check(bool(result.ok),String(result.error))
	return {"city":city,"topology":topology,"service":service}

func _row(y: int, from: int = 8, to: int = 12) -> Array[String]:
	var keys: Array[String] = []
	for x: int in range(from,to): keys.append(StreetTopology.link_key(Vector2i(x,y),&"open",Vector2i(x+1,y),&"open"))
	return keys

func _column(x: int, from: int, to: int) -> Array[String]:
	var keys: Array[String] = []
	for y: int in range(from,to): keys.append(StreetTopology.link_key(Vector2i(x,y),&"open",Vector2i(x,y+1),&"open"))
	return keys

func _name(f: Dictionary, keys: Array[String], title: String) -> void:
	var result: Dictionary = f.service.assign(keys,title,f.topology.revision)
	check(bool(result.ok),String(result.error))

## A subway station with no tunnel faces south. North Road passes its north
## side and Front Street runs two tiles south of it; lots wall the two apart
## except through the facing tile, which `front_built` also builds over.
func _plaza_city(front_built: bool) -> City:
	var city := flat_city()
	Fixtures.station(city,ANCHOR,true)
	Fixtures.road(city,Vector2i(8,9),Vector2i(12,9))
	Fixtures.road(city,Vector2i(8,12),Vector2i(12,12))
	for x: int in [8,9,11,12]:
		city.stamp_building(x,10,LOT)
		city.stamp_building(x,11,LOT)
	if front_built: city.stamp_building(10,11,LOT)
	return city

func test_built_over_front_takes_the_street_on_another_side() -> void:
	check(Buildings.is_developed(LOT),"fixture lot is a developed building")
	var f := _bound(_plaza_city(true))
	var entrance: Dictionary = Access.surface_entrance(f.city,ANCHOR)
	check_eq(Vector2i(roundi(sin(float(entrance.yaw))),roundi(cos(float(entrance.yaw)))),Vector2i.DOWN,"the fixture entrance faces the built lot")
	_name(f,_row(9),"North Road")
	_name(f,_row(12),"Front Street")
	check_eq(Resolver.display_name(f.city,ANCHOR,true),"North Road","the plaza's open north side reaches the street beside it")
	check_eq(Resolver.name_mode(f.city,ANCHOR),&"automatic")
	var record: Dictionary = f.city.street_naming.station_auto.get(ANCHOR,{})
	check_eq(record.get("source_street_ids",[]),[1])
	check_eq(record.get("suffix",-1),0)

func test_facing_side_keeps_priority_when_it_reaches_a_street() -> void:
	var f := _bound(_plaza_city(false))
	_name(f,_row(9),"North Road")
	_name(f,_row(12),"Front Street")
	check_eq(Resolver.display_name(f.city,ANCHOR,true),"Front Street","a street reached through the facing tile wins over a nearer one on another side")
	# The facing tile is open ground that leads to no named street: the other
	# sides are used, and naming the facing street later takes the name back.
	var g := _bound(_plaza_city(false))
	_name(g,_row(9),"North Road")
	check_eq(Resolver.display_name(g.city,ANCHOR,true),"North Road","an open front with no named street falls back to the plaza's other sides")
	_name(g,_row(12),"Front Street")
	check_eq(Resolver.display_name(g.city,ANCHOR,true),"Front Street")

func test_other_sides_prefer_an_intersection_and_break_ties_the_same_way_each_time() -> void:
	# West Road and North Road cross beside the plaza's north-west corner.
	var city := flat_city()
	Fixtures.station(city,ANCHOR,true)
	Fixtures.road(city,Vector2i(8,9),Vector2i(12,9))
	Fixtures.road(city,Vector2i(9,8),Vector2i(9,12))
	city.stamp_building(10,11,LOT)
	var f := _bound(city)
	_name(f,_column(9,8,12),"West Road")
	_name(f,_row(9),"North Road")
	check_eq(Resolver.display_name(city,ANCHOR,true),"West Road & North Road","the reachable intersection names the station")
	# Two separate streets at the same distance on opposite flanks: the same
	# one is chosen whatever order the city's records happen to be stored in.
	var flanks := flat_city()
	Fixtures.station(flanks,ANCHOR,true)
	Fixtures.road(flanks,Vector2i(9,9),Vector2i(9,11))
	Fixtures.road(flanks,Vector2i(11,9),Vector2i(11,11))
	flanks.stamp_building(10,11,LOT)
	flanks.stamp_building(10,9,LOT)
	var g := _bound(flanks)
	_name(g,_column(11,9,11),"East Road")
	_name(g,_column(9,9,11),"West Road")
	var chosen: String = Resolver.display_name(flanks,ANCHOR,true)
	check(chosen in ["East Road","West Road"],"a flank street names the station: "+chosen)
	var metadata: Dictionary = flanks.street_naming.duplicate(true)
	metadata.station_auto.clear()
	var first: Dictionary = Resolver.reconcile(flanks,g.topology,metadata)
	for field: String in ["streets","links"]:
		var reversed: Dictionary = {}
		var keys: Array = metadata[field].keys()
		keys.reverse()
		for key: Variant in keys: reversed[key] = metadata[field][key]
		metadata[field] = reversed
	for field: String in ["_nodes","_links"]:
		var reversed: Dictionary = {}
		var keys: Array = g.topology.get(field).keys()
		keys.reverse()
		for key: Variant in keys: reversed[key] = g.topology.get(field)[key]
		g.topology.set(field,reversed)
	var second: Dictionary = Resolver.reconcile(flanks,g.topology,metadata)
	check_eq(first.station_auto,second.station_auto,"storage order cannot change the chosen street")
	check_eq(String(first.station_auto.get(ANCHOR,{}).get("display_name","")),chosen)

func test_no_reachable_street_keeps_the_coordinate_name() -> void:
	for obstruction: String in ["building","water","highway","grade"]:
		var city := flat_city()
		Fixtures.station(city,ANCHOR,true)
		# A named ring road two tiles out, with the obstruction on every tile
		# around the plaza.
		Fixtures.road(city,Vector2i(8,8),Vector2i(12,8))
		Fixtures.road(city,Vector2i(8,12),Vector2i(12,12))
		Fixtures.road(city,Vector2i(8,8),Vector2i(8,12))
		Fixtures.road(city,Vector2i(12,8),Vector2i(12,12))
		for y: int in range(9,12):
			for x: int in range(9,12):
				if Vector2i(x,y)==ANCHOR: continue
				match obstruction:
					"building": city.stamp_building(x,y,LOT)
					"water": city.terrain.put(x,y,Terrain.SURFACE); city.set_heights(x,y,4,6)
					"highway": city.building.put(x,y,NetworkShapes.HIGHWAY_EW)
					"grade": city.set_heights(x,y,12,0)
		var f := _bound(city)
		var selected: Array[String] = []
		for segment: Dictionary in f.topology.segments({}): selected.append_array(segment.links)
		check(not selected.is_empty(),"ring road exists")
		_name(f,selected,"Ring Road")
		check_eq(Resolver.display_name(city,ANCHOR,true),"Subway 10,10",obstruction+" on every side grants no access")
		check(not city.street_naming.station_auto.has(ANCHOR))
	# A street directly across water from the plaza is not reached either.
	var city := flat_city()
	Fixtures.station(city,ANCHOR,true)
	Fixtures.road(city,Vector2i(12,8),Vector2i(12,12))
	city.stamp_building(10,11,LOT)
	city.stamp_building(10,9,LOT)
	city.stamp_building(9,10,LOT)
	for y: int in range(8,13): city.terrain.put(11,y,Terrain.SURFACE); city.set_heights(11,y,4,6)
	var f := _bound(city)
	_name(f,_column(12,8,12),"Far Shore Road")
	check_eq(Resolver.display_name(city,ANCHOR,true),"Subway 10,10","a name never crosses water")

func test_custom_name_is_untouched_and_clearing_it_returns_the_street_name() -> void:
	var city := _plaza_city(true)
	city.facilities[ANCHOR]["name"] = "Union Square"
	var f := _bound(city)
	_name(f,_row(9),"North Road")
	check_eq(Resolver.display_name(city,ANCHOR,true),"Union Square")
	check_eq(Resolver.name_mode(city,ANCHOR),&"custom")
	check_eq(String(city.facilities[ANCHOR].name),"Union Square")
	check(not city.street_naming.station_auto.has(ANCHOR),"a custom station holds no automatic record")
	city.facilities[ANCHOR].erase("name")
	var renamed: Array[Vector2i] = [ANCHOR]
	check(bool(f.service.refresh_station_names(renamed).ok))
	check_eq(Resolver.display_name(city,ANCHOR,true),"North Road")

## An older save holds automatic records made when only the facing tile
## counted. Loading keeps those names and suffixes, gives newly named stations
## the next free suffix, follows a later street rename, and saves round-trip.
func test_older_records_keep_their_suffixes_and_new_names_take_the_next() -> void:
	var city := flat_city()
	var early := Vector2i(10,10)
	var late := Vector2i(14,10)
	Fixtures.station(city,early,true)
	Fixtures.station(city,late,true)
	Fixtures.road(city,Vector2i(8,9),Vector2i(16,9))
	# The earlier station's facing tile is built over; the later one's is open
	# and walks round to the same street.
	city.stamp_building(10,11,LOT)
	var f := _bound(city)
	_name(f,_row(9,8,16),"North Road")
	check(city.street_naming.station_auto.has(late),"fixture: the open-front station is named")
	# The records as the earlier rule left them: only the open-front station.
	city.street_naming.station_auto = {late:{"source_street_ids":[1],"base_name":"North Road","suffix":0,"display_name":"North Road"}}
	var wire: Variant = JSON.parse_string(JSON.stringify(SaveFormat.encode_city(city)))
	var decoded := SaveFormat.decode_city(wire)
	check(decoded.city!=null,String(decoded.get("error","")))
	if decoded.city==null: return
	var loaded: City = decoded.city
	check(not loaded.street_naming.station_auto.has(early),"the saved file still holds the older records")
	var g := _bound(loaded)
	check_eq(Resolver.display_name(loaded,late,true),"North Road","an existing automatic name keeps its name and suffix")
	check_eq(Resolver.display_name(loaded,early,true),"North Road 2","loading names the station and gives it the next free suffix")
	_name(g,_row(9,8,16),"Desert Rose Road")
	check_eq(Resolver.display_name(loaded,late,true),"Desert Rose Road")
	check_eq(Resolver.display_name(loaded,early,true),"Desert Rose Road 2")
	var again := SaveFormat.decode_city(JSON.parse_string(JSON.stringify(SaveFormat.encode_city(loaded))))
	check(again.city!=null,String(again.get("error","")))
	if again.city==null: return
	var before: Dictionary = loaded.street_naming.duplicate(true)
	check_eq(again.city.street_naming,before,"names and suffixes survive a save")
	_bound(again.city)
	check_eq(again.city.street_naming,before,"loading the saved names changes nothing")

func test_naming_draws_no_random_numbers_and_writes_no_city_data() -> void:
	var city := _plaza_city(true)
	var f := _bound(city)
	_name(f,_row(9),"North Road")
	var sim := Simulation.new()
	sim.setup(city,912)
	var snapshot := sim.snapshot()
	var encoded := SaveFormat.encode_city(city)
	var metadata: Dictionary = city.street_naming.duplicate(true)
	metadata.station_auto.clear()
	var result: Dictionary = Resolver.reconcile(city,f.topology,metadata)
	check(bool(result.ok))
	check_eq(String(result.station_auto.get(ANCHOR,{}).get("display_name","")),"North Road")
	check_eq(SaveFormat.encode_city(city),encoded,"reconciling reads the city only")
	check_eq(sim.snapshot(),snapshot,"simulation state and random streams are untouched")
	sim.free()

func _walk_to(walker: ExplorePedestrian, target: Vector2) -> void:
	for i: int in 900:
		var delta := target-Vector2(walker.global_position.x,walker.global_position.z)
		if delta.length()<.012 or walker._reported: break
		var frame := ExploreInputFrame.idle()
		frame.move = delta.normalized()*clampf(delta.length()/.03,0,1.0)
		walker.step(frame,0,1.0/60.0)
		await physics_frame

## The ground truth the naming follows, walked with the real capsule against
## the real pavilion and lot shells: the doorway lets out on the side opposite
## the facing tile, and the plaza can be left on its flanks while the facing
## tile is built over.
func test_walker_leaves_the_plaza_by_the_doorway_and_both_flanks() -> void:
	var city := flat_city()
	var anchor := Vector2i(24,24)
	city.building.putv(anchor,Buildings.SUBWAY_STATION)
	city.stamp_building(24,25,LOT)
	var entrance: Dictionary = Access.surface_entrance(city,anchor)
	var facing := Vector2i(roundi(sin(float(entrance.yaw))),roundi(cos(float(entrance.yaw))))
	check_eq(facing,Vector2i.DOWN,"the fixture faces the built lot")
	var view := SnapshotView.new()
	root.add_child(view)
	view.bind_city(city)
	view._geometry_revision = 1
	view.networks.rebuild(city)
	view.buildings.rebuild(city,view.catalog)
	view.snapshot_chunks = [CityGeometry3D.build_chunk(city,Rect2i(16,16,20,16))]
	view.snapshot_networks = view.networks.physical_data()
	var traversal := CityTraversalWorld3D.new()
	view.world.add_child(traversal)
	traversal.rebuild(city,view.snapshot_chunks,view.snapshot_networks,1)
	var walker := ExplorePedestrian.new()
	view.world.add_child(walker)
	walker.bind(traversal)
	await physics_frame
	await physics_frame
	var recoveries: Array = []
	walker.recovery_requested.connect(func(reason: String) -> void: recoveries.append(reason))
	var door := Access.subway_doorway(Rect2i(anchor,Vector2i.ONE),facing)
	var floor_height := float(entrance.position.y)+.006
	# From inside the pavilion hall, straight out through the doorway.
	walker.place(Transform3D(Basis.IDENTITY,Vector3(door.x,floor_height,door.y+.10)))
	await _walk_to(walker,door+Vector2(0,-.04))
	check_eq(Vector2i(floori(walker.global_position.x),floori(walker.global_position.z)),anchor+Vector2i.UP,"the doorway lets out opposite the facing tile")
	# Round the entry pier onto the open half of the plaza and off its west side.
	for point: Vector2 in [Vector2(24.30,23.96),Vector2(24.30,24.30),Vector2(23.88,24.30)]: await _walk_to(walker,point)
	check_eq(Vector2i(floori(walker.global_position.x),floori(walker.global_position.z)),anchor+Vector2i.LEFT,"the plaza's west side is open")
	# Back across the plaza, behind the pavilion, and off the east side.
	for point: Vector2 in [Vector2(24.30,24.30),Vector2(24.43,24.45),Vector2(24.43,24.90),Vector2(25.12,24.90)]: await _walk_to(walker,point)
	check_eq(Vector2i(floori(walker.global_position.x),floori(walker.global_position.z)),anchor+Vector2i.RIGHT,"the plaza's east side is open behind the pavilion")
	check(recoveries.is_empty(),"the walk stays on solid ground: "+str(recoveries))
	view.free()
	await physics_frame

## The naming doorway is where the lift lets riders out at street level, for
## each way a tunnel can meet the station.
func test_naming_doorway_is_the_lift_entrance() -> void:
	var city := flat_city()
	for x: int in range(20,27): city.underground.put(x,20,Underground.subway_code(10))
	for y: int in range(30,37): city.underground.put(40,y,Underground.subway_code(5))
	for x: int in range(51,58): city.underground.put(x,51,Underground.subway_code(10))
	var anchors: Array[Vector2i] = [Vector2i(20,20),Vector2i(26,20),Vector2i(40,30),Vector2i(40,36),Vector2i(50,50),Vector2i(57,51)]
	for anchor: Vector2i in anchors:
		city.building.putv(anchor,Buildings.SUBWAY_STATION)
		city.underground.putv(anchor,Underground.STATION_LINK)
	var graph := CityTrafficGraph.new()
	graph.bind_city(city)
	var network := ExploreTransitNetwork.new()
	network.rebuild(city,graph,1)
	check_eq(network.stations.size(),anchors.size(),"every fixture station has service")
	var world := ExploreTransitWorld3D.new()
	for station: Dictionary in network.stations:
		var anchor: Vector2i = station.anchor
		var entrance: Dictionary = Access.surface_entrance(city,anchor)
		var facing := Vector2i(roundi(sin(float(entrance.yaw))),roundi(cos(float(entrance.yaw))))
		var door := Access.subway_doorway(Rect2i(anchor,Vector2i.ONE),facing)
		var first: Vector3 = world.access_waypoints(station)[0]
		check_lt(door.distance_to(Vector2(first.x,first.z)),.03,"station %s doorway matches its lift entrance" % anchor)
		check_gt(Vector2(first.x,first.z).distance_to(Vector2(entrance.position.x,entrance.position.z)),.9,"station %s faces away from its doorway" % anchor)
	world.free()

func _blocked_by(code: int) -> String:
	if NetworkShapes.is_highway(code) or NetworkShapes.is_onramp(code): return "highway"
	if NetworkShapes.is_tunnel(code): return "tunnel mouth"
	if Buildings.is_developed(code): return "building"
	var open_ground := code==0 or (code>=Buildings.RUBBLE_1 and code<=Buildings.SMALL_PARK)
	return "steep ground" if open_ground or NetworkShapes.in_road_family(code) or NetworkShapes.in_rail_family(code) or NetworkShapes.in_power_family(code) else "building"

## The plaza's side tiles a pedestrian can step onto, and whether any named
## street lies within reach of them, worked out here from the ground rules
## alone: walkable tiles that meet within a step, inside the access radius.
func _plaza_reach(city: City, topology: StreetTopology, anchor: Vector2i) -> Dictionary:
	var surface := topology.flood_free(city)
	var rect := Rect2i(anchor,Vector2i.ONE)
	var floor_height: float = Access.surface_entrance(surface,anchor).position.y
	var bounds := rect.grow(Access.RADIUS)
	var reached := {}
	var queue: Array[Vector2i] = []
	var sides := PackedStringArray()
	for direction: Vector2i in Access.DIRS:
		var cell := anchor+direction
		var label := "%d,%d " % [cell.x,cell.y]
		if not city.in_bounds(cell.x,cell.y): sides.append(label+"off the map")
		elif surface.is_water(cell.x,cell.y): sides.append(label+"water")
		elif not Access._walkable(surface,cell,rect): sides.append(label+_blocked_by(surface.building.atv(cell)))
		elif absf(CityGeometry3D.point_on_ground(surface,cell,Vector2(.5,.5)-Vector2(direction)*.499).y-floor_height)>Access.STEP+.00001: sides.append(label+"on another level")
		else:
			sides.append(label+"open")
			reached[cell] = true
			queue.append(cell)
	var cursor := 0
	while cursor<queue.size():
		var cell := queue[cursor]
		cursor += 1
		for direction: Vector2i in Access.DIRS:
			var other := cell+direction
			if reached.has(other) or not bounds.has_point(other) or not Access._walkable(surface,other,rect): continue
			if not Access._passage(surface,cell,other): continue
			reached[other] = true
			queue.append(other)
	var named := 0
	for cell: Vector2i in reached:
		var node := topology.open_node(cell)
		if node.is_empty(): continue
		if absf(float(topology.node_point(node).y)-CityGeometry3D.ground_height(surface,node.cell))>Access.STEP+.00001: continue
		for key: String in node.links:
			var id := int(city.street_naming.links.get(key,0))
			if id!=0 and city.street_naming.streets.has(id): named += 1
	return {"sides":sides,"named":named,"open":queue.size()>0}

func test_included_cities_name_every_station_within_reach_of_a_named_street() -> void:
	var files: Array[String] = []
	for file: String in DirAccess.get_files_at(CITIES):
		if file.ends_with(".sc2d"): files.append(file)
	files.sort()
	check_gt(files.size(),0,"included cities are present")
	var stations := 0
	var named := 0
	for file: String in files:
		var loaded := SaveFormat.load(CITIES.path_join(file))
		check(bool(loaded.ok),file+" loads")
		if not bool(loaded.ok): continue
		var city: City = loaded.city
		var f := _bound(city,loaded.get("topology"))
		var sampling: Dictionary = CityGeometry3D.begin_ground_sampling(f.topology.flood_free(city))
		for anchor: Vector2i in Resolver._stations(city):
			stations += 1
			var subway := city.building.atv(anchor)==Buildings.SUBWAY_STATION
			var title: String = Resolver.display_name(city,anchor,subway)
			if Resolver.name_mode(city,anchor)==&"custom": continue
			var automatic: bool = city.street_naming.station_auto.has(anchor)
			if automatic:
				named += 1
				var record: Dictionary = city.street_naming.station_auto[anchor]
				for id: int in record.source_street_ids: check(city.street_naming.streets.has(id),"%s %s names a current street" % [file,title])
				check(title.begins_with(String(record.base_name)),"%s %s shows its street name" % [file,title])
				continue
			check_eq(title,Resolver._fallback(anchor,subway),file+" unnamed station shows its coordinates")
			if subway:
				var reach := _plaza_reach(city,f.topology,anchor)
				check_eq(int(reach.named),0,"%s %s stands within reach of a named street (%s)" % [file,title,", ".join(reach.sides)])
				print("  %s: %s keeps its coordinate name: %s; %s" % [file,title,", ".join(reach.sides),"no named street within reach" if bool(reach.open) else "no side of the plaza can be stepped onto"])
			else:
				check(Access.neighbors(city,f.topology,anchor,city.street_naming).is_empty(),"%s %s stands within reach of a named street" % [file,title])
				print("  %s: %s keeps its coordinate name: no named street reachable from its entrance" % [file,title])
		CityGeometry3D.end_ground_sampling(sampling)
		# Loading again changes nothing.
		var settled: Dictionary = city.street_naming.duplicate(true)
		check(bool(f.service.refresh_station_names().ok))
		check_eq(city.street_naming,settled,file+" names are settled after loading")
	check_gt(stations,0,"included cities have stations")
	print("  %d of %d stations in %d included cities take a street name" % [named,stations,files.size()])
