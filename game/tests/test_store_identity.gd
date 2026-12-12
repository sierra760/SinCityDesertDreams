# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

## The game has one name wherever a player sees it, "Sin City: Desert Dreams",
## and file names stay free of the colon. About, the License window and the
## bundled notice state the same license terms: the App Store permission, who
## distributes the store builds, and where the source of this version is.
extends "res://tests/exploration/async_test_case.gd"

const MainScene := preload("res://scenes/main.tscn")
const NAME := "Sin City: Desert Dreams"
const PREFS := "user://test_store_identity.cfg"

var host: GameHost


func after_each() -> void:
	if host != null:
		host.free()
		host = null
		DirAccess.remove_absolute(ProjectSettings.globalize_path(PREFS))
		await process_frame


func _start_host() -> void:
	host = MainScene.instantiate()
	host.preferences_path = PREFS
	root.add_child(host)
	await process_frame


func _presets() -> ConfigFile:
	var presets := ConfigFile.new()
	check_eq(presets.load("res://export_presets.cfg"), OK)
	return presets


func _options(presets: ConfigFile, preset_name: String) -> String:
	for section: String in presets.get_sections():
		if not section.ends_with(".options") and presets.get_value(section, "name", "") == preset_name:
			return section + ".options"
	check(false, "preset %s exists" % preset_name)
	return ""


## Words on one line each, so hard-wrapped files compare with running text.
func _flat(text: String) -> String:
	return " ".join(text.replace("\n", " ").replace("\t", " ").split(" ", false))


## Every text file under `folder` whose name ends with one of `suffixes`.
func _files(folder: String, suffixes: Array[String], found: Array[String] = []) -> Array[String]:
	for file: String in DirAccess.get_files_at(folder):
		for suffix: String in suffixes:
			if file.ends_with(suffix): found.append(folder.path_join(file))
	for child: String in DirAccess.get_directories_at(folder):
		_files(folder.path_join(child), suffixes, found)
	return found


func test_project_name_has_the_colon_and_file_names_do_not() -> void:
	var project := ConfigFile.new()
	check_eq(project.load("res://project.godot"), OK)
	check_eq(project.get_value("application", "config/name", ""), NAME, "the window title and the name every platform shows")
	# Godot names the Mac app bundle and its executable after the project, and
	# a colon in a Mac file name shows as a slash in Finder.
	var mac := String(project.get_value("application", "config/name.macos", ""))
	check_eq(mac, "Sin City - Desert Dreams", "the Mac app file keeps its name")
	check_eq(mac.validate_filename(), mac, "which is a valid file name")
	check_eq(project.get_value("application", "config/name.ios", ""), "Sin City", "iOS keeps the short Home Screen name")
	check_eq(project.get_value("application", "config/use_custom_user_dir", false), true, "saves stay in their own folder, whatever the name")
	check(not String(project.get_value("application", "config/custom_user_dir_name", ":")).contains(":"))
	var presets := _presets()
	for section: String in presets.get_sections():
		if section.ends_with(".options"): continue
		var path := String(presets.get_value(section, "export_path", ""))
		check(not path.contains(":"), "%s exports to a file name without a colon" % presets.get_value(section, "name", section))


func test_presets_show_the_name() -> void:
	var presets := _presets()
	var windows := _options(presets, "Windows x64")
	check_eq(presets.get_value(windows, "application/product_name", ""), NAME)
	check_eq(presets.get_value(windows, "application/file_description", ""), NAME)
	check_eq(presets.get_value(_options(presets, "Android"), "package/name", ""), NAME)
	check_eq(presets.get_value(_options(presets, "Meta Quest"), "package/name", ""), NAME + " VR")
	check(String(presets.get_value(_options(presets, "iOS"), "privacy/microphone_usage_description", "")).begins_with(NAME + " "), "the microphone sentence names the game")
	for preset_name: String in ["macOS", "iOS", "macOS App Store"]:
		var fragment := String(presets.get_value(_options(presets, preset_name), "application/additional_plist_content", ""))
		check(fragment.contains("<string>%s City</string>" % NAME), "%s names its city files after the game" % preset_name)
		check_eq(fragment.contains("<key>LSHasLocalizedDisplayName</key><true/>"), preset_name != "iOS", "only Mac presets opt into the display name resource")
	var mac_strings := FileAccess.get_file_as_string("res://addons/apple_share/macos/InfoPlist.strings")
	for key in ["CFBundleDisplayName", "CFBundleName"]:
		check(mac_strings.contains('%s = "%s";' % [key, NAME]), "the Mac localization uses the full name")
	var text := FileAccess.get_file_as_string("res://export_presets.cfg")
	check(not text.contains("Sin City - Desert Dreams"), "no preset shows the old spelling")
	check(not text.contains("SinCity:") and not text.contains("SinCity "), "and none runs the two words together")


func test_shipped_text_uses_one_spelling() -> void:
	var sources := _files("res://scripts", [".gd"])
	sources.append_array(_files("res://legal", [".txt"]))
	sources.append_array(_files("res://addons", ["plugin.cfg"]))
	sources.append_array(_files("res://explore_mods", [".lua", ".json"]))
	check_gt(sources.size(), 300, "the game's scripts and notices were read")
	for path: String in sources:
		var text := FileAccess.get_file_as_string(path)
		check(not text.contains("Sin City - Desert Dreams"), path + " uses the old spelling")
		check(not text.contains("SIN CITY · DESERT DREAMS"), path + " separates the name with a dot")
		check(not text.contains("SinCity:") and not text.contains("SinCity "), path + " runs the two words together")
	check(FileAccess.get_file_as_string("res://legal/NOTICE.txt").begins_with(NAME + "\n"))
	check(FileAccess.get_file_as_string("res://legal/PRIVACY.txt").begins_with(NAME + " — Privacy\n"))
	check(SaveFormat.MESSAGE_NOT_A_CITY.contains(NAME))
	var shared: Dictionary = CityShare._success("user://shared-cities/a/Elko.sc2d", "Elko", "")
	check(String(shared.message).contains("in %s." % NAME), "the share message names the game")


func test_window_title_and_about_name_the_game() -> void:
	await _start_host()
	check_eq(host.get_window().title, NAME, "the window is titled with the game's name on every platform")
	host.open_about()
	await process_frame
	check(host.notice_dialog.is_open())
	check_eq(host.notice_dialog.title_label.text, "About " + NAME)
	host.notice_dialog.dismiss(&"ok")


func test_about_says_who_sells_the_store_build_and_where_the_source_is() -> void:
	await _start_host()
	host.open_about()
	await process_frame
	var body := host.notice_dialog.body_label.text
	var version := String(ProjectSettings.get_setting("application/config/version", ""))
	check(not version.is_empty())
	check(body.contains("Version " + version))
	check(body.contains("GPL-3.0-or-later") and body.contains("CC-BY-NC-SA-4.0"), "both licenses are still named")
	check(body.contains("additional permission"), "the App Store permission is mentioned")
	check(body.contains(LicenseWindow.PUBLISHER_RIGHTS), "the art license comes with who distributes the store builds")
	check(body.contains("https://github.com/sierra760/SinCityDesertDreams/tree/v" + version), "the source address carries this version's tag")
	check_eq(LicenseWindow.source_url("1.2.3"), "https://github.com/sierra760/SinCityDesertDreams/tree/v1.2.3", "built from the version, so it follows every release")
	host.notice_dialog.dismiss(&"ok")


func test_license_window_and_notice_carry_the_adopted_permission() -> void:
	var window := LicenseWindow.new()
	root.add_child(window)
	window.open()
	var shown := ""
	for label: Label in window.find_children("*", "Label", true, false):
		shown += label.text + "\n"
	check(shown.contains(LicenseWindow.PERMISSION_TITLE), "the permission has its own heading")
	check(shown.contains(LicenseWindow.PERMISSION), "and is shown in full")
	check(shown.contains(LicenseWindow.PUBLISHER_RIGHTS), "who distributes the store builds sits with the art license")
	check(shown.contains("non-commercially"), "the art terms others receive are still stated")
	check(shown.contains(LicenseWindow.source_url(String(ProjectSettings.get_setting("application/config/version", "")))), "with the source address for this version")
	check(not shown.to_lower().contains("proposed") and not shown.to_lower().contains("pending"), "nothing reads as a draft")
	var gpl := window.license_text.text
	check(gpl.begins_with("                    GNU GENERAL PUBLIC LICENSE\n                       Version 3, 29 June 2007"), "the license text is still the GPL itself")
	check(gpl.strip_edges().ends_with("<https://www.gnu.org/licenses/why-not-lgpl.html>."), "to its last line, with nothing added")
	window.close()
	window.free()
	check(LicenseWindow.PERMISSION.contains("section 7 of GNU GPL version 3") and LicenseWindow.PERMISSION.contains("Apple's App Store"))
	check(LicenseWindow.PERMISSION.contains(NAME))
	var notice := _flat(FileAccess.get_file_as_string("res://legal/NOTICE.txt"))
	check(notice.contains(LicenseWindow.PERMISSION_TITLE), "the bundled notice has the permission heading")
	for paragraph: String in LicenseWindow.PERMISSION.split("\n\n"):
		check(notice.contains(_flat(paragraph)), "the bundled notice has the permission word for word: " + paragraph.left(40))
	check(notice.contains(LicenseWindow.PUBLISHER_RIGHTS), "and says who distributes the store builds")
	check(notice.contains(LicenseWindow.SOURCE_REPOSITORY + "/tree/v<version>"), "and where each version's source is")
	check(not notice.to_lower().contains("proposed"))
