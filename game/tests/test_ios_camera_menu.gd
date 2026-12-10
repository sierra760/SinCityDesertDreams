# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.
extends "res://tests/exploration/async_test_case.gd"
const Fixture := preload("res://tests/helpers/host_fixture.gd")
var host: GameHost
func before_each() -> void:
	host = Fixture.make_host(self,"ios-camera-menu")
func after_each() -> void:
	host.free()
	await process_frame
func phone(dimensions: Vector2i, safe: Rect2i, backing: float = 1.0) -> void:
	root.size = dimensions
	host.display_layout.refresh_with_mobile_metrics(dimensions,backing,safe,0,"iOS")
	await Fixture.settle(self,8)
func check_safe_row(controls: Array[Control]) -> void:
	var safe := host.display_layout.logical_rect()
	var visible_rects: Array[Rect2] = []
	for control: Control in controls:
		if not control.is_visible_in_tree(): continue
		var rect := control.get_global_rect()
		check(safe.grow(.1).encloses(rect), "%s fits the safe rectangle" % control.name)
		check_eq(rect.position.y, safe.position.y, "%s shares the first usable row" % control.name)
		check_ge(rect.size.x, 44.0)
		check_ge(rect.size.y, 44.0)
		check(host.touch_ui_owned(rect.get_center()), "%s owns its touch" % control.name)
		for other: Rect2 in visible_rects: check(not rect.intersects(other), "separate touch targets")
		visible_rects.append(rect)


func test_portrait_build_controls_share_one_safe_row() -> void:
	for profile: Array in [
		[Vector2i(375,812),Rect2i(0,44,375,734),1.0],
		[Vector2i(440,956),Rect2i(0,62,440,860),1.0],
		[Vector2i(1170,2532),Rect2i(0,141,1170,2289),3.0],
		[Vector2i(1320,2868),Rect2i(0,186,1320,2580),3.0]]:
		await phone(profile[0],profile[1],profile[2])
		for tool: int in [GameHost.NO_TOOL, Tools.Kind.ROAD]:
			host.select_tool(tool)
			await Fixture.settle(self,6)
			var controls := host.menu_bar.phone_controls()
			controls.append_array([host.shell.city_name_button, host.toolbar.touch_selection])
			check_safe_row(controls)
			check_eq(host.menu_bar.size.y, 44.0)
			check_eq(host.menu_bar.phone_inspect_button.visible, tool == GameHost.NO_TOOL)
			host.shell.set_phone_tools_open(true)
			await Fixture.settle(self,6)
			check_eq(host.toolbar.position.y, host.menu_bar.get_global_rect().end.y, "drawer starts just below the safe row")
			check(host.display_layout.logical_rect().grow(.1).encloses(host.toolbar.get_global_rect()))
			host.shell.set_phone_tools_open(false)


func test_landscape_build_uses_either_safe_edge_and_asymmetric_insets() -> void:
	for profile: Array in [
		[Vector2i(2868,1320),Rect2i(186,0,2496,1260),3.0],
		[Vector2i(844,390),Rect2i(47,0,750,369),1.0],
		[Vector2i(844,390),Rect2i(47,0,797,369),1.0],
		[Vector2i(844,390),Rect2i(0,0,797,369),1.0],
		[Vector2i(844,390),Rect2i(54,6,768,361),1.0]]:
		await phone(profile[0],profile[1],profile[2])
		var safe: Rect2 = Rect2(profile[1])
		check_eq(host.menu_bar.position,safe.position / float(profile[2]))
		check_eq(host.menu_bar.size,Vector2(safe.size.x / float(profile[2]),44))
		host.select_tool(Tools.Kind.ROAD)
		await Fixture.settle(self,6)
		var controls := host.menu_bar.phone_controls()
		controls.append_array([host.shell.city_name_button,host.toolbar.touch_selection])
		check_safe_row(controls)


func tap(at: Vector2) -> void:
	for pressed: bool in [true,false]:
		var mouse := InputEventMouseButton.new()
		mouse.position = at
		mouse.global_position = at
		mouse.button_index = MOUSE_BUTTON_LEFT
		mouse.pressed = pressed
		mouse.device = InputEvent.DEVICE_ID_EMULATION
		root.push_input(mouse,true)
		var finger := InputEventScreenTouch.new()
		finger.position = at
		finger.pressed = pressed
		root.push_input(finger,true)

func test_safe_tools_receive_taps_and_menu_inspect_respects_stage() -> void:
	await phone(Vector2i(390,844),Rect2i(0,47,390,763))
	host.select_tool(Tools.Kind.ROAD)
	await Fixture.settle(self,6)
	var original := SaveFormat.encode_city(host.sim.city)
	tap(host.menu_bar.phone_tools_button.get_global_rect().get_center())
	await Fixture.settle(self,6)
	check(host.toolbar.is_visible_in_tree(),"tap opens Tools exactly once")
	tap(host.menu_bar.phone_tools_button.get_global_rect().get_center())
	await Fixture.settle(self,6)
	check(not host.toolbar.visible,"same target closes Tools")
	var popup: PopupMenu = host.menu_bar.get("_phone_menu").get_popup()
	var index := popup.get_item_index(GameMenuBar.PHONE_INSPECT_ID)
	check_ge(index,0,"Menu retains Inspect")
	if index<0: return
	check(not popup.is_item_disabled(index))
	popup.id_pressed.emit(GameMenuBar.PHONE_INSPECT_ID)
	check_eq(host.tool,Tools.Kind.QUERY,"Menu Inspect selects the original query tool")
	check_eq(SaveFormat.encode_city(host.sim.city),original,"menu taps cannot construct on the map")
	host.session.begin_editing(flat_city(),{})
	await Fixture.settle(self,6)
	check(host.menu_bar.phone_inspect_button.disabled,"Inspect stays unavailable during terrain editing")
	host.select_tool(Tools.Kind.RAISE_LAND)
	index = popup.get_item_index(GameMenuBar.PHONE_INSPECT_ID)
	check_ge(index, 0)
	if index < 0: return
	check(popup.is_item_disabled(index),"the compact menu keeps the same stage gate")
	popup.id_pressed.emit(GameMenuBar.PHONE_INSPECT_ID)
	check(host.tool!=Tools.Kind.QUERY,"disabled Menu Inspect cannot bypass stage gating")

func test_rotation_scale_and_ipad_restore_original_actions() -> void:
	await phone(Vector2i(390,844),Rect2i(0,47,390,763))
	host.display_layout.set_ui_scale(200)
	await Fixture.settle(self,8)
	var safe := host.display_layout.logical_rect()
	for button: Button in [host.menu_bar.phone_tools_button,host.menu_bar.get("_phone_menu")]:
		check(safe.grow(.1).encloses(button.get_global_rect()),"large UI keeps targets inside the safe area")
		check_ge(button.size.y*float(host.display_layout.metrics.effective_percent)/100.0,44.0)
	host.display_layout.set_ui_scale(100)
	await phone(Vector2i(320,700),Rect2i(0,47,320,619))
	var narrow_controls := host.menu_bar.phone_controls()
	narrow_controls.append(host.toolbar.touch_selection)
	check_safe_row(narrow_controls)
	await phone(Vector2i(844,390),Rect2i(47,0,750,369))
	check(host.menu_bar.phone_inspect_button.visible,"landscape restores direct Inspect")
	check_eq(host.menu_bar.get("_phone_menu").get_popup().get_item_index(GameMenuBar.PHONE_INSPECT_ID),-1,"no duplicate Inspect in landscape")
	await phone(Vector2i(1194,834),Rect2i(0,24,1194,790))
	check_eq(host.menu_bar.position,host.display_layout.logical_rect().position,"iPad keeps safe-area menu geometry")
	check_ge(host.menu_bar.get_menu_count(),6,"iPad restores the original menus")
	await phone(Vector2i(320,568),Rect2i(0,20,320,548))
	host.select_tool(GameHost.NO_TOOL)
	await Fixture.settle(self,6)
	check(host.display_layout.logical_rect().grow(.1).encloses(host.menu_bar.phone_inspect_button.get_global_rect()),"small non-notched phone keeps direct Inspect")

func test_ios_explore_pause_and_inspector_use_the_recovered_inset() -> void:
	var city := flat_city()
	for x in range(50,80): city.building.put(x,61,Buildings.ROAD_FIRST+NetworkShapes.SHAPE_EW)
	host.begin_city(city,{},123,null)
	await phone(Vector2i(390,844),Rect2i(0,47,390,763))
	host.open_query(Vector2i(64,64))
	await Fixture.settle(self,6)
	var badge := host.shell.city_name_button.get_global_rect()
	check(host.shell.city_name_button.is_visible_in_tree(),"inspector retains the city name control")
	check_eq(badge.position.y, host.display_layout.logical_rect().position.y)
	check_eq(host.query_panel.position.y,badge.end.y+8.0,"inspector clears the badge with one margin")
	host.query_panel.close()
	host.city_view_3d.set_camera_state(Vector3(64,2.4,61),0,48)
	host.exploration.set_touch_controls_enabled(true)
	check(host.enter_explore())
	host.exploration.set_physics_process(false)
	await Fixture.settle(self,8)
	check(not host.menu_bar.visible,"active Explore remains immersive")
	check_eq(host.explore_hud._usable_rect(),host.display_layout.logical_rect())
	host.exploration.suspend()
	await Fixture.settle(self,8)
	check(host.menu_bar.visible,"pause restores the safe menu row")
	check_eq(host.menu_bar.position,host.display_layout.logical_rect().position)
	check(host.shell.city_name_button.is_visible_in_tree(),"pause retains the city name control")
	check_eq(host.explore_hud._usable_rect().position.y,host.shell.city_name_button.get_global_rect().end.y,"pause reserves the actual city-name row end once")

func test_street_names_panel_uses_actual_chrome_end() -> void:
	await phone(Vector2i(390,844),Rect2i(0,47,390,763))
	check(host.street_names.enter())
	await Fixture.settle(self,6)
	var safe := host.display_layout.logical_rect()
	var height := safe.end.y-host.status_bar.size.y-maxf(safe.position.y,host.menu_bar.get_global_rect().end.y)
	check(absf(host.street_names.panel.size.y-height*.56)<.1,"Street Names retains recovered camera-row space")
	check(safe.grow(.1).encloses(host.street_names.panel.get_global_rect()))
