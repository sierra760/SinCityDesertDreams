# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## Explore in VR is in a build only when it is run from the editor or exported
## with the "vr_host" feature. The store presets leave the feature out, so
## their builds have no menu item, cannot start hosting, and declare nothing
## that exists only for the headset link.
extends "res://tests/exploration/async_test_case.gd"

const MainScene := preload("res://scenes/main.tscn")
const PREFS := "user://test_vr_store_builds.cfg"
const STORE_PRESETS: Array[String] = ["macOS", "Windows x64", "Linux", "iOS", "macOS App Store"]
const STORE_BUILD := {"web": false, "editor": false, "vr_host": false}

var host: GameHost


func after_each() -> void:
	CompanionLinkHost.environment = {}
	if host != null:
		if host.sim._ctx != null: host.sim._ctx.systems.clear()
		host.sim.systems.clear()
		host.free()
		host = null
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFS))
		await process_frame


func _start_host() -> void:
	host = MainScene.instantiate()
	host.preferences_path = PREFS
	root.add_child(host)
	await process_frame


func _found_city() -> void:
	var city := flat_city()
	city.building.put(10, 10, 30)
	host.begin_city(city, {}, 4242, CityStats.new())
	await process_frame


func _presets() -> ConfigFile:
	var presets := ConfigFile.new()
	check_eq(presets.load("res://export_presets.cfg"), OK)
	return presets


func _section(presets: ConfigFile, preset_name: String) -> String:
	for section: String in presets.get_sections():
		if not section.ends_with(".options") and presets.get_value(section, "name", "") == preset_name: return section
	check(false, "preset %s exists" % preset_name)
	return ""


func _features(presets: ConfigFile, preset_name: String) -> PackedStringArray:
	var features := PackedStringArray()
	for feature: String in String(presets.get_value(_section(presets, preset_name), "custom_features", "")).split(",", false):
		features.append(feature.strip_edges())
	return features


func test_only_the_editor_and_opted_in_builds_offer_vr() -> void:
	check_eq(CompanionLinkHost.HOST_FEATURE, "vr_host")
	check(CompanionLinkHost.supported(), "the editor, where the VR suites run, hosts")
	CompanionLinkHost.environment = STORE_BUILD
	check(not CompanionLinkHost.supported(), "a store build does not")
	CompanionLinkHost.environment = {"web": false, "editor": false, "vr_host": true}
	check(CompanionLinkHost.supported(), "a build exported with the feature does")
	CompanionLinkHost.environment = {"web": true, "editor": false, "vr_host": true}
	check(not CompanionLinkHost.supported(), "a browser cannot accept the headset's connection")
	CompanionLinkHost.environment = {"web": true, "editor": true, "vr_host": false}
	check(not CompanionLinkHost.supported())


func test_store_presets_leave_the_feature_out() -> void:
	var presets := _presets()
	for preset_name: String in STORE_PRESETS:
		check(not _features(presets, preset_name).has(CompanionLinkHost.HOST_FEATURE), "%s has no Explore in VR" % preset_name)
	check(not _features(presets, "Web").has(CompanionLinkHost.HOST_FEATURE))
	check(_features(presets, "Android").has(CompanionLinkHost.HOST_FEATURE), "the Android build still hosts a headset")
	check(_features(presets, "Meta Quest").has("vr"), "the headset build is still the VR companion")


func test_store_presets_declare_nothing_for_the_headset_link() -> void:
	var presets := _presets()
	for preset_name: String in ["macOS", "iOS", "macOS App Store"]:
		var options := _section(presets, preset_name) + ".options"
		var fragment := String(presets.get_value(options, "application/additional_plist_content", ""))
		check(not fragment.contains("NSLocalNetworkUsageDescription"), "%s asks for no local-network access" % preset_name)
		check(not fragment.contains("NSBonjourServices"), "%s announces no service" % preset_name)
		check(not fragment.to_lower().contains("headset"), "%s promises no headset" % preset_name)
	var store := _section(presets, "macOS App Store") + ".options"
	check_eq(presets.get_value(store, "codesign/entitlements/app_sandbox/enabled", false), true)
	check_eq(presets.get_value(store, "codesign/entitlements/app_sandbox/network_server", true), false, "the sandboxed build accepts no incoming connections")
	check_eq(presets.get_value(store, "codesign/entitlements/app_sandbox/network_client", false), true, "it still downloads real-world terrain")
	check_eq(presets.get_value(_section(presets, "macOS") + ".options", "codesign/entitlements/app_sandbox/network_server", true), false)
	check_eq(presets.get_value(_section(presets, "iOS") + ".options", "capabilities/access_wifi", true), false)


func test_a_store_build_has_no_vr_item_and_cannot_start_hosting() -> void:
	CompanionLinkHost.environment = STORE_BUILD
	await _start_host()
	check(not host.menu_bar.has_action(&"explore_vr"), "View has no Explore in VR")
	var view: PopupMenu = host.menu_bar._menus["View"]
	for index in view.item_count:
		check(not view.get_item_text(index).contains("VR"), "no View item mentions VR: " + view.get_item_text(index))
		if view.get_item_text(index) == "Explore at Street Level":
			check(view.is_item_separator(index + 1), "the Explore group ends after the street-level item")
	await _found_city()
	check(host.menu_bar.has_action(&"explore"), "street-level Explore is still offered")
	host._on_menu_action(&"explore_vr", null)
	await process_frame
	check(host.open_vr_host_panel() == null, "the window cannot be opened another way")
	check(not host.window_manager.is_open("vr_host"))
	check(not is_instance_valid(host.companion_link), "no link was created, so nothing listens or announces")
	check(host.get_node_or_null("CompanionLink") == null)


func test_an_opted_in_build_still_hosts() -> void:
	CompanionLinkHost.environment = {"web": false, "editor": false, "vr_host": true}
	await _start_host()
	check(host.menu_bar.has_action(&"explore_vr"), "View has Explore in VR")
	await _found_city()
	var link := host.companion_host()
	link.port = 47300 + randi() % 400
	link.bind_address = "127.0.0.1"
	link.beacon_enabled = false
	host._on_menu_action(&"explore_vr", null)
	await process_frame
	var panel := host.window_manager.windows.get("vr_host") as VrHostPanel
	check(panel != null and panel.visible, "the menu opens the Explore in VR window")
	check(link.is_hosting(), "and hosting starts")
	if panel != null:
		panel.host_button.pressed.emit()
		check(not link.is_hosting())
		panel.close()
