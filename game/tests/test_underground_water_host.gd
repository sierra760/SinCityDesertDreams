# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

extends "res://tests/exploration/async_test_case.gd"
const MainScene := preload("res://scenes/main.tscn")
var host: GameHost

func after_each() -> void:
	if host != null:
		host.sim._ctx.systems.clear()
		host.sim.systems.clear()
		host.sim._system_index.clear()
		host.free()
		host = null
	await process_frame

func start_host(size: Vector2i) -> City:
	root.size = size
	host = MainScene.instantiate()
	host.preferences_path = "user://underground-water-host.cfg"
	root.add_child(host)
	host.display_layout.set_ui_scale(100)
	root.size = size
	if size.x < 600:
		host.display_layout.refresh_with_mobile_metrics(size,1.0,Rect2i(0,24,size.x,size.y-48))
	else:
		host.display_layout.refresh_with_metrics(size,1.0)
	var city := flat_city(100000)
	city.founded_year = 2000
	city.stamp_building(60,60,Buildings.COAL_PLANT)
	city.stamp_building(64,60,Buildings.WATER_PUMP)
	city.stamp_building(70,60,Buildings.RES_1X1_FIRST)
	city.building.put(67,60,Buildings.ROAD_FIRST)
	host.begin_city(city,{},7,null)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	return city

func test_pipe_drag_query_bulldoze_and_rejoin_through_the_game_host() -> void:
	var city := start_host(Vector2i(1280,800))
	host.select_tool(Tools.Kind.WATER_PIPE)
	check(host.presentation.is_underground())
	var built := host.handle_drag(Vector2i(65,60),Vector2i(69,60))
	check(built.applied)
	check(city.is_watered(70,60))
	for frame in 3: await process_frame
	var renderer := host.city_view_3d.underground
	check(renderer.visible and renderer.mesh_instance.mesh != null)
	var mesh := renderer.mesh_instance.mesh
	host.open_query(Vector2i(64,60))
	check(host.query_panel.info.get("Building","").contains("Pump"),"pump is identifiable underground")
	host.query_panel.close()
	host.select_tool(Tools.Kind.BULLDOZE)
	check(host.presentation.is_underground())
	check(host.handle_drag(Vector2i(67,60),Vector2i(67,60)).applied)
	check_eq(city.building_at(67,60),Buildings.ROAD_FIRST)
	check(not city.is_watered(70,60))
	for frame in 3: await process_frame
	check_ne(renderer.mesh_instance.mesh,mesh,"pipe removal refreshes visible service")
	host.select_tool(Tools.Kind.WATER_PIPE)
	check(host.handle_drag(Vector2i(67,60),Vector2i(67,60)).applied)
	check(city.is_watered(70,60))
	host.select_tool(Tools.Kind.ROAD)
	check(not host.presentation.is_underground())

func test_underground_key_is_visible_on_desktop_and_phone_without_blocking_map_input() -> void:
	start_host(Vector2i(390,844))
	host.select_tool(Tools.Kind.WATER_PIPE)
	for frame in 4: await process_frame
	var legend := host.city_view_3d.get_node_or_null("UndergroundLegend") as Label
	check(legend != null,"underground supplies an on-screen color and facility key")
	if legend == null: return
	check(legend.visible)
	check_eq(legend.mouse_filter,Control.MOUSE_FILTER_IGNORE,"legend cannot consume map gestures")
	check(legend.text.to_lower().contains("blue") and legend.text.to_lower().contains("dry"))
	var usable := host.display_layout.logical_rect()
	check(usable.encloses(legend.get_global_rect()),"legend fits phone usable area")
	host.presentation.set_view_mode(CityPresentationController.ViewMode.SURFACE)
	check(not legend.visible,"key disappears with underground view")
	root.size = Vector2i(1280,800)
	host.display_layout.refresh_with_metrics(root.size,1.0)
	host.presentation.set_view_mode(CityPresentationController.ViewMode.UNDERGROUND)
	for frame in 4: await process_frame
	check(host.display_layout.logical_rect().encloses(legend.get_global_rect()),"legend fits desktop usable area")

const OVERLAY_WORDS := {&"crime": ["Crime","Low","High"], &"police": ["Police Coverage","Low","High"],
	&"growth": ["Growth","Declining","Growing"], &"power": ["Power","Powered","Unpowered"],
	&"zones": ["Zones","Light Residential","Seaport"]}

## The metrics each kind of screen reports, desktop first.
func show_on(size: Vector2i, mobile: bool) -> void:
	root.size = size
	if mobile: host.display_layout.refresh_with_mobile_metrics(size,1.0,Rect2i(0,24,size.x,size.y-48))
	else: host.display_layout.refresh_with_metrics(size,1.0)
	for frame in 5: await process_frame

func ignores_input(node: Control) -> bool:
	if node.mouse_filter != Control.MOUSE_FILTER_IGNORE: return false
	for child: Node in node.get_children():
		if child is Control and not ignores_input(child): return false
	return true

func test_data_overlays_show_their_name_and_colour_key_clear_of_the_controls() -> void:
	start_host(Vector2i(1280,800))
	var key := host.city_view_3d.get_node_or_null("OverlayLegend") as Control
	check(key != null,"data overlays supply an on-screen key")
	if key == null: return
	check(not key.visible,"no key without an overlay")
	check(ignores_input(key),"the key cannot consume map clicks or touches")
	for screen: Array in [[Vector2i(1280,800),false],[Vector2i(1024,768),true],[Vector2i(390,844),true],[Vector2i(844,390),true]]:
		await show_on(screen[0],screen[1])
		check_eq(host.display_layout.logical_rect().size.x,float(screen[0].x),"laid out at the size under test")
		for kind: StringName in CityOverlaySampler.LAYERS:
			host.presentation.set_overlay(kind)
			for frame in 4: await process_frame
			var place := "%s at %s" % [kind,screen[0]]
			check(key.is_visible_in_tree(),"key shown for "+place)
			var words: String = key.text()
			for word: String in OVERLAY_WORDS.get(kind,[]): check(words.contains(word),"%s says %s: %s" % [place,word,words])
			var area := key.get_global_rect()
			check(host.display_layout.logical_rect().encloses(area),"key fits "+place)
			for label: Label in key.find_children("*","Label",true,false): check(area.encloses(label.get_global_rect()),"%s fits the key for %s: %s in %s" % [label.text,place,label.get_global_rect(),area])
			var others := {"toolbar":host.toolbar,"footer":host.status_bar,"menu":host.menu_bar,"city name":host.shell.city_name_button}
			for name: String in others:
				var other: Control = others[name]
				if other.is_visible_in_tree(): check(not area.intersects(other.get_global_rect()),"key clear of the %s for %s" % [name,place])
			if host.mini_map.visible: check(not area.intersects(host.mini_map.frame_rect()),"key clear of the minimap for "+place)
	# An open tools drawer leaves a portrait phone little room beside it.
	await show_on(Vector2i(390,844),true)
	host.shell.set_phone_tools_open(true)
	for kind: StringName in CityOverlaySampler.LAYERS:
		host.presentation.set_overlay(kind)
		for frame in 5: await process_frame
		check(host.toolbar.is_visible_in_tree() and not key.get_global_rect().intersects(host.toolbar.get_global_rect()),"%s key clear of the open drawer" % kind)
		check(host.display_layout.logical_rect().encloses(key.get_global_rect()),"%s key fits beside the open drawer: %s" % [kind,key.get_global_rect()])
	host.presentation.set_overlay(&"")
	check(not key.visible,"key leaves with the overlay")

func test_overlay_key_sits_below_the_underground_key() -> void:
	start_host(Vector2i(390,844))
	host.presentation.set_overlay(&"crime")
	host.presentation.set_view_mode(CityPresentationController.ViewMode.UNDERGROUND)
	for frame in 5: await process_frame
	var key := host.city_view_3d.get_node_or_null("OverlayLegend") as Control
	check(key != null,"data overlays supply an on-screen key")
	if key == null: return
	check(key.is_visible_in_tree(),"both keys show at once")
	check(host.city_view_3d.underground_legend.visible)
	check(not key.get_global_rect().intersects(host.city_view_3d.underground_legend.get_global_rect()),"both keys can be read")
	host.presentation.set_view_mode(CityPresentationController.ViewMode.SURFACE)
	for frame in 4: await process_frame
	check_eq(key.position,host.city_view_3d.underground_legend.position,"the key moves back up alone")


## Guards against: a colour key cut off by the screen edge or the footer, or
## hidden behind the list of first steps.
func test_keys_stay_whole_and_uncovered_on_every_screen() -> void:
	start_host(Vector2i(1280,800))
	host.start_new_city({"name":"Keys","seed":4123},flat_city())
	check(host.found_city(),"fixture: the city is founded")
	var key := host.city_view_3d.overlay_legend
	var water := host.city_view_3d.underground_legend
	var list := host.getting_started
	for screen: Array in [[Vector2i(1280,800),false],[Vector2i(1024,600),false],[Vector2i(1024,768),true],[Vector2i(320,568),true],
			[Vector2i(375,667),true],[Vector2i(440,956),true],[Vector2i(667,375),true],[Vector2i(844,390),true]]:
		await show_on(screen[0],screen[1])
		for underground: bool in [false,true]:
			host.presentation.set_view_mode(CityPresentationController.ViewMode.UNDERGROUND if underground else CityPresentationController.ViewMode.SURFACE)
			for kind: StringName in [&"crime",&"zones"]:
				host.presentation.set_overlay(&"")
				for frame in 3: await process_frame
				list.offer()
				for frame in 3: await process_frame
				host.presentation.set_overlay(kind)
				for frame in 8: await process_frame
				var place := "%s at %s%s" % [kind,screen[0]," underground" if underground else ""]
				var area := key.get_global_rect()
				check(list.is_visible_in_tree(),"fixture: the list shows for "+place)
				check(not area.intersects(list.get_global_rect()),"the list leaves the key clear for %s: %s and %s" % [place,area,list.get_global_rect()])
				check(host.display_layout.logical_rect().encloses(area),"the key fits the screen for %s: %s" % [place,area])
				check(not area.intersects(host.status_bar.get_global_rect()),"the key is clear of the footer for %s: %s" % [place,area])
				if underground: check(not area.intersects(water.get_global_rect()) or (area.encloses(water.get_global_rect()) and screen[0].x in [320,667]),"both keys can be read, or a tiny screen shows one, for "+place)
		host.presentation.set_view_mode(CityPresentationController.ViewMode.SURFACE)
	await show_on(Vector2i(440,956),true)
	host.shell.set_phone_tools_open(true)
	host.presentation.set_overlay(&"zones")
	for frame in 6: await process_frame
	check(host.display_layout.logical_rect().encloses(key.get_global_rect()),"the key fits beside the drawer: %s" % key.get_global_rect())
