# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The city's identity stays reachable without crowding the mobile shell.
extends "res://tests/exploration/async_test_case.gd"
const HostFixture := preload("res://tests/helpers/host_fixture.gd")
var host: GameHost

func before_each() -> void:
	host = HostFixture.make_host(self,"city-name-control-tests")
	host.sim.city.name = "Silver Springs"
	host.shell.set_chrome_visible(true)
	await HostFixture.settle(self,6)

func after_each() -> void:
	host.free()
	await process_frame

func name_button() -> Button:
	var button := host.ui_layer.get_node_or_null("CityName") as Button
	check(button != null,"gameplay offers a tappable city name")
	return button

func display(size_px: Vector2i, safe: Rect2i, mobile := true) -> void:
	root.size = size_px
	if mobile: host.display_layout.refresh_with_mobile_metrics(size_px,1.0,safe,0,"iOS")
	else: host.display_layout.refresh_with_metrics(size_px,1.0,safe)
	await HostFixture.settle(self,8)

func test_tapping_name_renames_and_round_trips_without_moving_save_slot() -> void:
	var button := name_button()
	if button == null: return
	check_eq(button.text,"Silver Springs")
	host.save_path = "user://existing-city.sc2d"
	host.sim.set_speed(GameClock.Speed.FAST)
	button.pressed.emit()
	check(host.notice_dialog.is_open())
	check_eq(host.notice_dialog.line_edit.text,"Silver Springs")
	check_eq(host.sim.speed,GameClock.Speed.PAUSED)
	host.notice_dialog.line_edit.text = "  Las Luciérnagas  "
	host.notice_dialog.line_edit.text_submitted.emit(host.notice_dialog.line_edit.text)
	await HostFixture.settle(self,6)
	check_eq(host.sim.city.name,"Las Luciérnagas")
	check_eq(button.text,"Las Luciérnagas")
	check_eq(host.save_path,"user://existing-city.sc2d","renaming preserves the chosen file")
	check_eq(host.sim.speed,GameClock.Speed.FAST)
	host.sim.set_speed(GameClock.Speed.PAUSED)
	var path := "user://city-name-roundtrip.sc2d"
	check_eq(SaveFormat.save(path,host.sim.city,host.sim.snapshot()),OK)
	var loaded := SaveFormat.load(path)
	check(loaded.ok)
	check_eq(loaded.city.name,"Las Luciérnagas")
	check(host.begin_city(loaded.city,loaded.snapshot,-1,null,loaded.topology))
	await HostFixture.settle(self,6)
	check_eq(button.text,"Las Luciérnagas","loading refreshes the city name")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))

func test_cancel_and_blank_keep_name_and_release_the_modal() -> void:
	var button := name_button()
	if button == null: return
	for cancel: bool in [true,false]:
		button.pressed.emit()
		host.notice_dialog.line_edit.text = "Other City" if cancel else "   "
		if cancel: host.escape()
		else: host.notice_dialog.dismiss(&"submit")
		check_eq(host.sim.city.name,"Silver Springs")
		check_eq(host.modal_depth,0)
		check(not host.notice_dialog.is_open())
		check_eq(button.text,"Silver Springs")

func test_name_follows_city_and_disappears_at_title() -> void:
	var button := name_button()
	if button == null: return
	var city := flat_city()
	city.name = "La Presa"
	check(host.begin_city(city,{},34,null))
	await HostFixture.settle(self,6)
	check_eq(button.text,"La Presa")
	host._show_title()
	await HostFixture.settle(self,6)
	check(not button.is_visible_in_tree())

func test_editing_name_survives_regenerating_and_founding() -> void:
	var button := name_button()
	if button == null: return
	var city := flat_city()
	city.name = "New City"
	check(host.session.begin_editing(city,{"name":"New City","seed":45}))
	button.pressed.emit()
	host.notice_dialog.line_edit.text = "Reborn Junction"
	host.notice_dialog.dismiss(&"submit")
	check_eq(host.editing_params.name,"Reborn Junction")
	check_eq(host.status_bar.population_label.text,"Reborn Junction")
	var regenerated := host.regenerate(46)
	check(regenerated != null)
	check_eq(regenerated.name,"Reborn Junction")
	check(host.found_city())
	check_eq(host.sim.city.name,"Reborn Junction")

## Follow the same submenu and signal as tapping the item.
func choose_rename_from_city_menu() -> void:
	var menu: PopupMenu = host.menu_bar._menus["City"]
	if host.shell.phone_layout:
		check_eq(menu.get_parent(), host.menu_bar._phone_menu.get_popup(), "Menu contains City on iPhone")
	else:
		check_eq(menu.get_parent(), host.menu_bar, "City is a top-level iPad menu")
	for index in menu.item_count:
		if menu.get_item_text(index) == "Rename City…":
			check(not menu.is_item_disabled(index))
			menu.id_pressed.emit(menu.get_item_id(index))
			return
	check(false, "City offers Rename City…")


func test_ios_menu_renames_without_a_badge_or_new_save_slot() -> void:
	var button := name_button()
	host.save_path = "user://existing-city.sc2d"
	for profile: Array in [
		[Vector2i(320,568), Rect2i(0,20,320,548)],
		[Vector2i(440,956), Rect2i(0,62,440,860)],
		[Vector2i(956,440), Rect2i(62,0,832,420)],
		[Vector2i(1194,834), Rect2i(0,24,1194,790)]]:
		await display(profile[0], profile[1])
		check(not button.is_visible_in_tree())
		choose_rename_from_city_menu()
		check(host.notice_dialog.is_open())
		check_eq(host.notice_dialog.line_edit.text, host.sim.city.name)
		host.notice_dialog.line_edit.text = "City %d" % profile[0].x
		host.notice_dialog.dismiss(&"submit")
		check_eq(host.sim.city.name, "City %d" % profile[0].x)
		check_eq(host.save_path, "user://existing-city.sc2d")
	await display(Vector2i(1280,800),Rect2i(0,0,1280,800),false)
	check(button.is_visible_in_tree())
	check_eq(button.text, "City 1194")
	check(not host.menu_bar.is_shown(&"city_rename"), "desktop retains the name button")
	await display(Vector2i(440,956),Rect2i(0,62,440,860))
	host._show_title()
	check(not host.menu_bar.is_enabled(&"city_rename"))


func test_ios_explore_reclaims_the_name_area_and_can_rename_while_paused() -> void:
	await display(Vector2i(402,874),Rect2i(0,62,402,778))
	var city := host.sim.city
	for x in range(50,80): city.building.put(x,61,Buildings.ROAD_FIRST+NetworkShapes.SHAPE_EW)
	host.begin_city(city,{},123,null)
	host.exploration.set_touch_controls_enabled(true)
	check(host.enter_explore(),"flat city enters Explore")
	host.exploration.set_physics_process(false)
	await HostFixture.settle(self,8)
	check(not host.shell.city_name_button.visible)
	check_eq(host.explore_hud.city_name_height, 0.0)
	check_eq(host.explore_hud._usable_rect(),host.display_layout.logical_rect())
	host.exploration.suspend()
	await HostFixture.settle(self,8)
	check(host.menu_bar.is_visible_in_tree())
	choose_rename_from_city_menu()
	check(host.notice_dialog.is_open())
	check_eq(host.modal_depth,1)
	host.menu_bar.press(&"city_rename")
	check_eq(host.notices.pending(),0,"one rename prompt at a time")
	host.escape()
	check_eq(host.modal_depth,0)
	check_eq(host.sim.city.name,"Silver Springs")
	check(host.exploration.is_suspended())
	host.return_to_build()

func test_loaded_long_name_is_not_silently_shortened_by_the_prompt() -> void:
	var button := name_button()
	if button == null: return
	var long_name := "The Very Long City of Silver Springs"
	host.sim.city.name = long_name
	host.shell.refresh_city_name()
	host.files.mark_saved()
	check(not host.files.has_unsaved_changes())
	button.pressed.emit()
	check_eq(host.notice_dialog.line_edit.text,long_name)
	host.notice_dialog.dismiss(&"submit")
	check_eq(host.sim.city.name,long_name)
	check(not host.files.has_unsaved_changes(),"accepting an unchanged name is not an edit")
	button.pressed.emit()
	host.notice_dialog.line_edit.text = "Silver Springs"
	host.notice_dialog.dismiss(&"submit")
	check(host.files.has_unsaved_changes(),"renaming counts as unsaved work")
	host.notices.queue("Other Prompt","Text",[["OK",&"ok"]],Callable(),true,"Text")
	check_eq(host.notice_dialog.line_edit.max_length,Builder.SIGN_TEXT_MAX,"name editing restores other prompts' limit")
	host.notice_dialog.dismiss()
