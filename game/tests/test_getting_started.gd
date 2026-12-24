# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## A newly founded city waits paused and shows a short list of first steps
## that ticks itself from the city, stays out of the way and can be put away.
extends "res://tests/exploration/async_test_case.gd"
const HostFixture := preload("res://tests/helpers/host_fixture.gd")
const PREFS := "user://getting-started-tests.cfg"
const SAVE := "user://getting-started-tests.sc2d"
var host: GameHost
var list: GettingStarted

func before_each() -> void:
	ViewPreferences.write({}, PREFS)
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	root.size = Vector2i(1280, 800)
	host = HostFixture.make_host(self, "getting-started-tests")
	host.display_layout.refresh_with_metrics(Vector2i(1280, 800), 1.0, Rect2i(0, 0, 1280, 800))
	list = host.getting_started
	await HostFixture.settle(self, 4)

func after_each() -> void:
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	host.free()
	await process_frame
	for path: String in [PREFS, SAVE]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func _found(settings: Dictionary = {}) -> void:
	var params := {"name": "First Hour", "seed": 4123}
	params.merge(settings, true)
	host.start_new_city(params, flat_city())
	check(host.found_city(), "fixture: the city is founded")
	await HostFixture.settle(self, 8)

func _build(tool: int, from: Vector2i, to: Vector2i) -> void:
	host.select_tool(tool)
	var result := host.handle_drag(from, to)
	check(bool(result.get("ok", false)), "fixture: %s builds: %s" % [Tools.display_name(tool), result.get("reason", "")])
	await HostFixture.settle(self, 3)

func _display(size_px: Vector2i, safe: Rect2i, mobile: bool) -> void:
	root.size = size_px
	if mobile: host.display_layout.refresh_with_mobile_metrics(size_px, 1.0, safe, 0, "iOS")
	else: host.display_layout.refresh_with_metrics(size_px, 1.0, safe)
	await HostFixture.settle(self, 10)


# Guards against: Found City starting the clock at once, so the first months
# pass while a new player is still reading the toolbar.
func test_founded_city_waits_paused_and_resume_starts_at_the_chosen_speed() -> void:
	await _found()
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "a founded city waits paused")
	check_eq(host.status_bar.speed_label.text, "Paused")
	check(host.status_bar.message_label.text.contains("paused"), "the welcome says the city is paused: " + host.status_bar.message_label.text)
	await HostFixture.settle(self, 30)
	check_eq(host.sim.city.day, 0, "no day passes until the player starts the clock")
	host.toggle_pause()
	check_eq(host.sim.speed, GameClock.Speed.SLOW, "one press of resume runs the city at Slow")
	host.toggle_pause()
	check_eq(host.sim.speed, GameClock.Speed.PAUSED)
	await _found({"speed": GameClock.Speed.FAST})
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "a chosen speed still waits for the player")
	host.toggle_pause()
	check_eq(host.sim.speed, GameClock.Speed.FAST, "resume returns to the speed chosen for the city")
	host.sim.set_speed(GameClock.Speed.PAUSED)
	# A dialog opened and closed over the paused city leaves it paused.
	host.push_modal()
	host.pop_modal()
	check_eq(host.sim.speed, GameClock.Speed.PAUSED)


func test_list_shows_for_a_founded_city_and_never_for_a_loaded_one() -> void:
	check(not list.is_offered() and not list.visible, "a city that was not founded here has no list")
	await _found()
	check(list.is_offered() and list.is_visible_in_tree(), "founding shows the list")
	check_eq(list.steps_done(), 0, "nothing is ticked on bare land")
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "showing the list does not start the clock")
	host.save_path = SAVE
	check_eq(host.save_city(), OK, "fixture: the founded city saves")
	check(host.load_city(SAVE), "fixture: the saved city loads")
	await HostFixture.settle(self, 4)
	check(not list.is_offered() and not list.visible, "a loaded city opens without the list")
	await _found()
	check(list.is_visible_in_tree())
	host._show_title()
	await HostFixture.settle(self, 4)
	check(not list.visible, "the title has no list")
	host.start_new_city({"name": "Second", "seed": 77}, flat_city())
	await HostFixture.settle(self, 4)
	check(not list.visible, "shaping the land has no list")


func test_steps_tick_from_the_city_and_change_nothing() -> void:
	await _found()
	var funds := host.sim.city.funds
	await _build(Tools.Kind.COAL_PLANT, Vector2i(20, 20), Vector2i(20, 20))
	check(list.is_step_done(GettingStarted.Step.PLANT), "a power plant ticks the first step")
	check(not list.is_step_done(GettingStarted.Step.PUMP) and not list.is_step_done(GettingStarted.Step.CONNECT))
	# The list only reads: a whole-map look leaves a paused city as it was.
	var before := [host.sim.city.building.data.duplicate(), host.sim.city.zone.data.duplicate(), host.sim.city.flags.data.duplicate(), host.sim.city.funds, host.sim.city.day, host.sim.speed]
	host.sim.map_changed.emit(Rect2i(0, 0, City.WIDTH, City.HEIGHT))
	check(list._dirty.has_area(), "fixture: an unfinished list collects changed land")
	await HostFixture.settle(self, 3)
	check(not list._dirty.has_area(), "fixture: the list has read the whole map")
	check_eq([host.sim.city.building.data, host.sim.city.zone.data, host.sim.city.flags.data, host.sim.city.funds, host.sim.city.day, host.sim.speed], before, "reading the map changes nothing")
	await _build(Tools.Kind.WATER_PUMP, Vector2i(30, 20), Vector2i(30, 20))
	check(list.is_step_done(GettingStarted.Step.PUMP), "a water pump ticks the second step")
	check(not list.is_step_done(GettingStarted.Step.CONNECT), "a pump without power is not connected")
	await _build(Tools.Kind.POWER_LINE, Vector2i(24, 20), Vector2i(29, 20))
	check(list.is_step_done(GettingStarted.Step.CONNECT), "a power line from the plant to the pump ticks the third step")
	await _build(Tools.Kind.ZONE_RES_LOW, Vector2i(60, 60), Vector2i(62, 62))
	check(not list.is_step_done(GettingStarted.Step.ZONE), "zoned land far from any road does not count")
	check(not list.is_step_done(GettingStarted.Step.ROAD))
	await _build(Tools.Kind.ROAD, Vector2i(34, 30), Vector2i(40, 30))
	check(list.is_step_done(GettingStarted.Step.ROAD), "a road ticks the fourth step")
	check(not list.is_step_done(GettingStarted.Step.ZONE), "the road is nowhere near the zoned land")
	await _build(Tools.Kind.ZONE_COM_LOW, Vector2i(34, 31), Vector2i(36, 33))
	check(list.is_step_done(GettingStarted.Step.ZONE), "zoned land beside the road ticks the fifth step")
	check(not list.is_step_done(GettingStarted.Step.POWER_ZONES), "zoned land without power is not ready")
	await _build(Tools.Kind.POWER_LINE, Vector2i(30, 21), Vector2i(34, 32))
	check(list.is_step_done(GettingStarted.Step.POWER_ZONES), "a power line to the zones ticks the sixth step")
	check(not list.is_step_done(GettingStarted.Step.CLOCK), "the clock is still paused")
	check_eq(list.steps_done(), 6)
	check(funds > host.sim.city.funds, "fixture: construction was paid for")
	host.toggle_pause()
	await HostFixture.settle(self, 2)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	await HostFixture.settle(self, 2)
	check(list.is_step_done(GettingStarted.Step.CLOCK), "starting the clock ticks the last step")
	check_eq(list.steps_done(), 7)
	check(list.title_label.text.contains("7/7"), list.title_label.text)
	check(list._finish_label.is_visible_in_tree(), "a finished list says so")
	# The list only reads: a paused city is the same after it has looked.
	var buildings := host.sim.city.building.data.duplicate()
	var zones := host.sim.city.zone.data.duplicate()
	var flags := host.sim.city.flags.data.duplicate()
	var state := [host.sim.city.funds, host.sim.city.day, host.sim.speed]
	list.dismiss()
	check(list.offer(), "fixture: the list comes back")
	await HostFixture.settle(self, 6)
	check(buildings == host.sim.city.building.data and zones == host.sim.city.zone.data and flags == host.sim.city.flags.data, "the list leaves the map alone")
	check_eq([host.sim.city.funds, host.sim.city.day, host.sim.speed], state, "the list leaves the treasury and the clock alone")
	check_eq(list.steps_done(), 7, "a list brought back reads the same steps from the city")
	# Bulldozing afterwards never sends the player back a step.
	await _build(Tools.Kind.BULLDOZE, Vector2i(30, 20), Vector2i(30, 20))
	check(list.is_step_done(GettingStarted.Step.PUMP) and list.is_step_done(GettingStarted.Step.CONNECT), "finished steps stay ticked")


# Guards against: a list that closes with "A working start" over a town whose
# zones have a road but no power, where nobody can ever move in.
func test_list_waits_for_power_in_every_kind_of_zone() -> void:
	await _found()
	await _build(Tools.Kind.COAL_PLANT, Vector2i(20, 20), Vector2i(20, 20))
	await _build(Tools.Kind.WATER_PUMP, Vector2i(30, 20), Vector2i(30, 20))
	await _build(Tools.Kind.POWER_LINE, Vector2i(24, 20), Vector2i(29, 20))
	await _build(Tools.Kind.ROAD, Vector2i(34, 40), Vector2i(50, 40))
	await _build(Tools.Kind.ZONE_RES_LOW, Vector2i(34, 38), Vector2i(50, 39))
	await _build(Tools.Kind.ZONE_COM_LOW, Vector2i(34, 41), Vector2i(41, 42))
	await _build(Tools.Kind.ZONE_IND_LOW, Vector2i(43, 41), Vector2i(50, 42))
	host.toggle_pause()
	await HostFixture.settle(self, 2)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	await HostFixture.settle(self, 2)
	check_eq(list.steps_done(), 6)
	check(not list._finish_label.visible, "a town in the dark is not a working start")
	check(list._lines[GettingStarted.Step.POWER_ZONES].text.contains("power line"), "the open step says what is missing")
	await _build(Tools.Kind.POWER_LINE, Vector2i(31, 20), Vector2i(33, 38))
	check(host.sim.city.is_powered(40, 38), "fixture: the homes have power")
	check(not list.is_step_done(GettingStarted.Step.POWER_ZONES), "shops and industry across the road are still dark")
	await _build(Tools.Kind.POWER_LINE, Vector2i(33, 39), Vector2i(33, 42))
	check(not list.is_step_done(GettingStarted.Step.POWER_ZONES), "industry is still dark")
	await _build(Tools.Kind.POWER_LINE, Vector2i(42, 41), Vector2i(42, 41))
	check(list.is_step_done(GettingStarted.Step.POWER_ZONES))
	check(list._finish_label.visible, "now the town can grow")
	host.sim.advance_days(300)
	check(host.sim.stats.population > 0, "and people move in")


# Guards against: a finished list that still walks every changed part of the
# map each frame, and stays on screen, until the player presses Close.
func test_finished_list_stops_reading_the_map_and_puts_itself_away() -> void:
	await _found()
	await _build(Tools.Kind.COAL_PLANT, Vector2i(20, 20), Vector2i(20, 20))
	await _build(Tools.Kind.WATER_PUMP, Vector2i(30, 20), Vector2i(30, 20))
	await _build(Tools.Kind.POWER_LINE, Vector2i(24, 20), Vector2i(29, 20))
	await _build(Tools.Kind.ROAD, Vector2i(34, 30), Vector2i(40, 30))
	await _build(Tools.Kind.ZONE_COM_LOW, Vector2i(34, 31), Vector2i(36, 33))
	await _build(Tools.Kind.POWER_LINE, Vector2i(30, 21), Vector2i(34, 32))
	check_eq(list.steps_done(), 6, "fixture: every step the map can tick is ticked")
	check_eq(list._pumps.size(), 1, "fixture: the list found the one pump")
	# Nothing on the map is left to look for, even before the clock starts.
	await _build(Tools.Kind.WATER_PUMP, Vector2i(30, 26), Vector2i(30, 26))
	check_eq(list._pumps.size(), 1, "with every map step ticked, changed land is no longer read")
	host.sim.map_changed.emit(Rect2i(0, 0, City.WIDTH, City.HEIGHT))
	check(not list._dirty.has_area(), "and no longer collected")
	host.toggle_pause()
	await HostFixture.settle(self, 2)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	await HostFixture.settle(self, 2)
	check_eq(list.steps_done(), 7, "fixture: the clock has run")
	await _build(Tools.Kind.WATER_PUMP, Vector2i(30, 28), Vector2i(30, 28))
	host.sim.map_changed.emit(Rect2i(0, 0, City.WIDTH, City.HEIGHT))
	check(list._pumps.size() == 1 and not list._dirty.has_area(), "after the last step no changed land is read")
	check(list.is_offered() and list.is_visible_in_tree() and list._finish_label.is_visible_in_tree(), "the finished list stays up to be read")
	list._process(5.0)
	check(list.is_offered() and list.is_visible_in_tree(), "a few seconds is not long enough to put it away")
	# Ten minutes stands in for any wait longer than the list lingers.
	list._process(600.0)
	check(not list.is_offered() and not list.visible, "a finished list puts itself away")
	check(host.menu_bar.is_enabled(&"getting_started"), "Help still offers it while the city is young")
	host.menu_bar.press(&"getting_started")
	await HostFixture.settle(self, 3)
	check(list.is_visible_in_tree() and list.title_label.text.contains("7/7"), "Help brings the finished list back as it was")
	list._process(5.0)
	check(list.is_offered(), "it lingers again when brought back")
	list._process(600.0)
	check(not list.is_offered() and not list.visible, "and puts itself away again")


# Guards against: steps taken while the list was closed staying unticked when
# Help brings the list back.
func test_list_brought_back_ticks_what_was_built_while_it_was_closed() -> void:
	await _found()
	list.close_button.pressed.emit()
	await HostFixture.settle(self, 2)
	await _build(Tools.Kind.COAL_PLANT, Vector2i(20, 20), Vector2i(20, 20))
	check(not list._dirty.has_area() and not list.is_step_done(GettingStarted.Step.PLANT), "a closed list reads nothing")
	host.menu_bar.press(&"getting_started")
	await HostFixture.settle(self, 3)
	check(list.is_step_done(GettingStarted.Step.PLANT), "the list brought back shows what was built meanwhile")
	check(not list._dirty.has_area(), "fixture: one look at the whole map, then nothing pending")


# Guards against: an established city still paying for a list of first steps.
func test_city_past_its_first_years_loses_the_list_and_is_not_read() -> void:
	await _found()
	check(list.is_offered() and list.is_visible_in_tree())
	host.sim.city.day = GettingStarted.YOUNG_DAYS + 1
	await HostFixture.settle(self, 2)
	check(not list.is_offered() and not list.visible, "the list closes itself once the city is past its first years")
	await _build(Tools.Kind.COAL_PLANT, Vector2i(20, 20), Vector2i(20, 20))
	check(not list.is_step_done(GettingStarted.Step.PLANT), "an established city's map is no longer read")
	host.sim.map_changed.emit(Rect2i(0, 0, City.WIDTH, City.HEIGHT))
	check(not list._dirty.has_area(), "and its changed land is no longer collected")
	check(not host.menu_bar.is_enabled(&"getting_started") and not list.offer(), "Help no longer offers it")


func test_list_folds_closes_and_comes_back_from_help_while_the_city_is_young() -> void:
	await _found()
	var open_height := list.size.y
	list.collapse_button.pressed.emit()
	await HostFixture.settle(self, 4)
	check(list.collapsed and list.is_visible_in_tree(), "a folded list keeps its title")
	check_lt(list.size.y, open_height - 40.0, "folding gives the map back")
	check_ge(list.size.y, 44.0)
	list.collapse_button.pressed.emit()
	await HostFixture.settle(self, 4)
	check(not list.collapsed and absf(list.size.y - open_height) < 1.0, "unfolding restores the steps")
	check(host.menu_bar.has_action(&"getting_started") and host.menu_bar.is_enabled(&"getting_started"), "Help offers the list for a young city")
	list.close_button.pressed.emit()
	await HostFixture.settle(self, 2)
	check(not list.visible and not list.is_offered(), "Close puts the list away")
	host.menu_bar.press(&"getting_started")
	await HostFixture.settle(self, 3)
	check(list.is_visible_in_tree() and not list.collapsed, "Help → Getting Started brings it back")
	list.dismiss()
	var help := host.open_window("help") as HelpWindow
	check(help.getting_started_button.is_visible_in_tree(), "the Help window offers the list too")
	help.getting_started_button.pressed.emit()
	await HostFixture.settle(self, 3)
	check(not help.visible and list.is_visible_in_tree(), "the Help window's button shows the list")
	# An established city no longer needs it.
	host.sim.city.day = GettingStarted.YOUNG_DAYS + 1
	await HostFixture.settle(self, 2)
	check(not host.menu_bar.is_enabled(&"getting_started"), "Help stops offering the list to an established city")
	list.dismiss()
	check(not list.offer(), "an established city cannot bring it back")
	help = host.open_window("help") as HelpWindow
	check(not help.getting_started_button.visible)
	help.close()


func test_dont_show_choice_is_stored_and_respected() -> void:
	await _found()
	check(not list.never_check.button_pressed, "the list is on for new cities by default")
	list.never_check.button_pressed = true
	check_eq(host.preferences.get("getting_started"), false)
	check_eq(ViewPreferences.read(PREFS)["getting_started"], false, "the choice is written with the other preferences")
	check(list.is_visible_in_tree(), "the list stays until it is closed")
	await _found()
	check(not list.is_offered() and not list.visible, "the next new city starts without the list")
	check_eq(host.sim.speed, GameClock.Speed.PAUSED, "it still starts paused")
	check(host.menu_bar.is_enabled(&"getting_started"), "Help still offers it")
	host.menu_bar.press(&"getting_started")
	await HostFixture.settle(self, 3)
	check(list.is_visible_in_tree() and list.never_check.button_pressed, "the list shows its stored choice")
	list.never_check.button_pressed = false
	check_eq(ViewPreferences.read(PREFS)["getting_started"], true, "the choice can be taken back")
	check_eq(ViewPreferences.sanitize({"getting_started": "no"})["getting_started"], true, "a damaged value falls back to showing the list")


func test_list_fits_phone_tablet_and_desktop_without_covering_the_controls() -> void:
	await _found()
	for item: Array in [
		[Vector2i(375, 667), Rect2i(0, 20, 375, 647), true],
		[Vector2i(390, 844), Rect2i(0, 47, 390, 763), true],
		[Vector2i(667, 375), Rect2i(0, 0, 667, 375), true],
		[Vector2i(844, 390), Rect2i(47, 0, 750, 369), true],
		[Vector2i(820, 1180), Rect2i(0, 24, 820, 1136), true],
		[Vector2i(1180, 820), Rect2i(0, 24, 1180, 776), true],
		[Vector2i(1280, 800), Rect2i(0, 0, 1280, 800), false],
		[Vector2i(640, 400), Rect2i(0, 0, 640, 400), false]]:
		await _display(item[0], item[1], item[2])
		var label := "%s" % [item[0]]
		check(list.is_visible_in_tree(), "the list shows at " + label)
		var rect := list.get_global_rect()
		var bounds := host.display_layout.logical_rect()
		check(bounds.grow(0.1).encloses(rect), "inside the safe area at %s: %s in %s" % [label, rect, bounds])
		check(not rect.intersects(host.status_bar.get_global_rect()), "clear of the footer at " + label)
		if host.toolbar.is_visible_in_tree(): check(not rect.intersects(host.toolbar.get_global_rect()), "clear of the tools at " + label)
		if host.shell.city_name_button.visible: check(not rect.intersects(host.shell.city_name_button.get_global_rect()), "clear of the city name at " + label)
		for control: Control in host.menu_bar.phone_controls():
			if control.is_visible_in_tree(): check(not rect.intersects(control.get_global_rect()), "clear of the phone buttons at " + label)
		if not host.shell.phone_layout: check(not rect.intersects(host.menu_bar.get_global_rect()), "clear of the menu bar at " + label)
		if host.mini_map.visible and bounds.size.x >= 900.0: check(not rect.intersects(host.mini_map.frame_rect()), "clear of the minimap at " + label)
		check_lt(rect.size.x, GettingStarted.WIDTH + 0.1, "the list stays narrow at " + label)
		for button: Button in [list.collapse_button, list.close_button]:
			check_ge(button.get_global_rect().size.y, 44.0, "full touch targets at " + label)
			check_ge(button.get_global_rect().size.x, 44.0)
			check(rect.grow(0.1).encloses(button.get_global_rect()), "buttons stay on the list at " + label)
		check(host.touch_ui_owned(rect.get_center()), "a touch on the list never builds at " + label)
		if item[0] == Vector2i(1280, 800): check(not host.touch_ui_owned(Vector2(rect.end.x + 24.0, rect.get_center().y)), "the map beside the list still takes touches")
		if host.shell.phone_layout:
			host.shell.set_phone_tools_open(true)
			await HostFixture.settle(self, 4)
			check(not list.visible, "the phone's Tools drawer has the screen to itself at " + label)
			host.shell.set_phone_tools_open(false)
			await HostFixture.settle(self, 4)
			check(list.is_visible_in_tree(), "the list returns when the drawer closes at " + label)
			check(list.collapsed, "opening Tools folds the list so the map is clear for building at " + label)
			check_lt(list.get_global_rect().size.y, 70.0, "a folded list is one row at " + label)
			check(not list.get_global_rect().intersects(host.status_bar.get_global_rect()) and bounds.grow(0.1).encloses(list.get_global_rect()), "a folded list stays above the footer at " + label)
			list.set_collapsed(false)


func test_touch_tool_folds_first_steps_to_one_button() -> void:
	for size_px: Vector2i in [Vector2i(375,667), Vector2i(820,1180)]:
		await _display(size_px, Rect2i(Vector2i.ZERO, size_px), true)
		await _found()
		check(not list.collapsed)
		if host.shell.phone_layout: host.shell.set_phone_tools_open(true)
		host.toolbar.button_for(Tools.Kind.ROAD).pressed.emit()
		await HostFixture.settle(self, 8)
		check(list.collapsed and list.is_visible_in_tree())
		check(list.collapse_button.text.contains("Getting started") and list.collapse_button.text.contains("0/7"))
		check_eq(list.size.y, 44.0)
		check_lt(list.size.x, 160.0)
		check(not list.close_button.is_visible_in_tree())
		list.collapse_button.pressed.emit()
		await HostFixture.settle(self, 4)
		check(not list.collapsed and list.close_button.is_visible_in_tree(), "the player can reread or close it while building")


func _press(action: StringName) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	root.push_input(event)
	await process_frame
	event = event.duplicate()
	event.pressed = false
	root.push_input(event)
	await process_frame


# Guards against: a list that only a mouse or a finger can reach. Each of the
# city's controls keeps its own focus loop, so the list joins the tools' loop.
func test_keyboard_and_controller_focus_reach_the_list() -> void:
	await _found()
	check(host.toolbar.focus_tools(), "fixture: the tools take focus")
	var control := root.gui_get_focus_owner()
	var last := control
	for step: int in 400:
		var next := last.find_next_valid_focus()
		if next == null or last.is_greater_than(next): break
		last = next
	check(host.toolbar.is_ancestor_of(last), "fixture: the last tool in Tab order")
	last.grab_focus()
	await _press(&"ui_focus_next")
	check(root.gui_get_focus_owner() == list.collapse_button, "Tab past the last tool lands on the list: %s" % root.gui_get_focus_owner())
	check(host._is_city_chrome(root.gui_get_focus_owner()), "the list is one of the city's own controls")
	await _press(&"ui_focus_next")
	check(root.gui_get_focus_owner() == list.close_button, "Tab moves along the list")
	await _press(&"ui_focus_next")
	check(root.gui_get_focus_owner() == list.never_check)
	await _press(&"ui_focus_next")
	check(host.toolbar.is_ancestor_of(root.gui_get_focus_owner()), "Tab past the end of the list returns to the tools")
	var first := root.gui_get_focus_owner()
	for step: int in 400:
		var previous := first.find_prev_valid_focus()
		if previous == null or previous.is_greater_than(first): break
		first = previous
	first.grab_focus()
	await _press(&"ui_focus_prev")
	check(root.gui_get_focus_owner() == list.never_check, "Shift+Tab before the first tool steps back onto the list: %s" % root.gui_get_focus_owner())
	# A controller's D-pad (or the arrow keys) pushed right from the tools.
	check(host.toolbar.focus_tools())
	var tool := root.gui_get_focus_owner()
	while tool.find_valid_focus_neighbor(SIDE_RIGHT) != null: tool = tool.find_valid_focus_neighbor(SIDE_RIGHT)
	tool.grab_focus()
	await _press(&"ui_right")
	check(list.is_ancestor_of(root.gui_get_focus_owner()), "a push right from the tools lands on the list")
	await _press(&"ui_right")
	check(root.gui_get_focus_owner() == list.close_button, "the D-pad moves along the list")
	list.collapse_button.grab_focus()
	await _press(&"ui_left")
	check(host.toolbar.is_ancestor_of(root.gui_get_focus_owner()), "a push left from the list returns to the tools")
	list.collapse_button.grab_focus()
	await _press(&"ui_accept")
	check(list.collapsed, "the focused button answers the keyboard and a controller")
	list.dismiss()
	check(root.gui_get_focus_owner() == null or not list.is_ancestor_of(root.gui_get_focus_owner()), "a closed list gives focus back")
	check(host.toolbar.focus_tools())
	await _press(&"ui_right")
	await _press(&"ui_right")
	check(host.toolbar.is_ancestor_of(root.gui_get_focus_owner()), "with the list closed the tools keep their own loop")


func test_last_step_names_the_control_on_the_device_in_use() -> void:
	check(GettingStarted.clock_step_text(InputDevice.Kind.GAMEPAD, false, "P").contains("press Start"))
	check(GettingStarted.clock_step_text(InputDevice.Kind.TOUCH, true, "P").contains("tap the Play button in the footer"))
	check(GettingStarted.clock_step_text(InputDevice.Kind.TOUCH, false, "P").contains("tap the speed readout in the footer"))
	var keys := GettingStarted.clock_step_text(InputDevice.Kind.KEYBOARD_MOUSE, false, "K")
	check(keys.contains("click the speed readout in the footer") and keys.contains("press K"), keys)
	await _found()
	var line := list._lines[GettingStarted.Step.CLOCK]
	check(line.text.contains("press P"), "the keyboard wording names the bound key: " + line.text)
	InputDevice.last = InputDevice.Kind.GAMEPAD
	await HostFixture.settle(self, 2)
	check(line.text.contains("press Start"), "a controller is told to press Start: " + line.text)
	InputDevice.last = InputDevice.Kind.TOUCH
	await HostFixture.settle(self, 2)
	check(line.text.contains("tap the speed readout"), "a touch screen is told to tap: " + line.text)
	InputDevice.last = InputDevice.Kind.KEYBOARD_MOUSE
	host.menu_bar.key_hint_environment = {"os_name": "iOS", "hardware_keyboard": false}
	await _display(Vector2i(390, 844), Rect2i(0, 47, 390, 763), true)
	check(line.text.contains("tap the Play button"), "a phone that has not been touched yet still gets touch wording: " + line.text)
	host.menu_bar.key_hint_environment = {"os_name": "iOS", "hardware_keyboard": true}
	await HostFixture.settle(self, 2)
	check(line.text.contains("press P"), "a keyboard attached to a tablet is named: " + line.text)
	for text: String in GettingStarted.STEP_TEXT:
		check(not text.contains("{"))
